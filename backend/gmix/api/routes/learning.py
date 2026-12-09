"""Routes pédagogiques (cahier d'exigences G-MIX v1.0, API-01 à API-07) : vue d'apprentissage, preuves et révisions,
appréciations du formateur, feuilles personnelles, prise en charge des crises, tentatives du mode guidé, dashboard de
groupe et export du bilan.

Droits : `lobbies._access` (membre, formateur du lobby, admin ; 404 pour les autres). Les mutations de l'état partagé
passent sous le verrou de ligne du lobby. Les appréciations ne sont jamais dans `lobbies.state` ni dans un événement
diffusé ; seules les progressions publiques (statut de mission ou de crise) le sont. Aucune de ces routes ne recalcule
un KPI : les décisions restent sur POST /lobbies/{id}/actions (API-01).
"""

import asyncio
import csv
import hashlib
import io
import json
import uuid
from datetime import UTC, datetime
from typing import Annotated, Any

from fastapi import APIRouter, HTTPException, Query, Request, status
from fastapi.responses import Response
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, select

from gmix.api.auth import CurrentUser, Session, Staff
from gmix.api.routes import groups as groups_routes
from gmix.api.routes.lobbies import _access, _apply, _broadcast_state, _manages, _members, _round, sync_status
from gmix.db.models import BusinessGame, Evaluation, Evidence, EvidenceDraft, GameStatus, Lobby, User, Worksheet
from gmix.game import engine, learning
from gmix.game.generation import autopilot_check
from gmix.game.spec import load_pack

router = APIRouter(prefix="/api/v1", tags=["learning"])
EXTRACT_ROWS, EXTRACT_COLS = 20, 6  # extrait de feuille déposé (EVA-01) : convention produit
SHEET_ROWS, SHEET_COLS = 200, 26  # feuille personnelle : pas de troncature muette (TAB-07), refus au-delà
CELL_CHARS = 200
AXES = ("diagnostic", "analyse", "decision", "reflexion")
IdemKey = Annotated[str, Field(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9_.:-]+$")]


def _grid(rows: list[list[str]], max_rows: int, max_cols: int, what: str) -> list[list[str]]:
    if len(rows) > max_rows or any(len(r) > max_cols for r in rows):
        raise ValueError(f"{what} : {max_rows} lignes et {max_cols} colonnes au plus (rien n'est tronqué)")
    if any(len(str(c)) > CELL_CHARS for r in rows for c in r):
        raise ValueError(f"{what} : {CELL_CHARS} caractères au plus par cellule")
    return [[str(c) for c in r] for r in rows]


class ActionRef(BaseModel):
    """Décision citée : recopiée d'une entrée `decision` du journal public (semaine, action, résumé). Le serveur la
    retrouve dans le journal complet ; un index ne serait pas stable (journal public = 15 dernières entrées)."""

    week: int = Field(ge=1, le=60)
    action: str = Field(min_length=1, max_length=40)
    summary: str = Field(min_length=1, max_length=300)


class EvidenceBody(BaseModel):
    objective_id: str = Field(min_length=1, max_length=40)
    mission_id: str | None = Field(default=None, max_length=40)
    diagnostic: str = Field(min_length=1, max_length=500)
    justification: str = Field(min_length=1, max_length=1000)
    action_refs: list[ActionRef] = Field(default_factory=list, max_length=10)
    sheet_extract: list[list[str]] | None = None
    shared: bool = False
    parent_id: uuid.UUID | None = None  # correction : nouvelle révision de cette preuve
    draft_key: str | None = Field(default=None, max_length=64)  # brouillon supprimé au dépôt
    expected_revision: int | None = Field(default=None, ge=1)
    idempotency_key: IdemKey

    @field_validator("sheet_extract")
    @classmethod
    def _extract(cls, rows: list[list[str]] | None) -> list[list[str]] | None:
        return None if rows is None else _grid(rows, EXTRACT_ROWS, EXTRACT_COLS, "extrait")


class EvaluationBody(BaseModel):
    diagnostic: int | None = Field(default=None, ge=0, le=2)  # None : non évalué (différent de 0, EVA-03)
    analyse: int | None = Field(default=None, ge=0, le=2)
    decision: int | None = Field(default=None, ge=0, le=2)
    reflexion: int | None = Field(default=None, ge=0, le=2)
    scores: dict[str, int | None] | None = None  # grille configurable : axe -> niveau (None : non évalué)
    comment: str = Field(default="", max_length=1000)
    published: bool = False
    expected_revision: int = Field(default=0, ge=0)  # 0 : création


class WorksheetBody(BaseModel):
    cells: list[list[str]]
    mission_id: str | None = Field(default=None, max_length=40)
    expected_revision: int = Field(default=0, ge=0)  # 0 : création
    idempotency_key: IdemKey

    @field_validator("cells")
    @classmethod
    def _cells(cls, rows: list[list[str]]) -> list[list[str]]:
        return _grid(rows, SHEET_ROWS, SHEET_COLS, "feuille")


class AckBody(BaseModel):
    note: str = Field(default="", max_length=300)
    decision_ref: ActionRef | None = None
    expected_revision: int | None = Field(default=None, ge=1)  # révision de la crise lue (409 si elle a changé)
    idempotency_key: IdemKey


# --- aides ---------------------------------------------------------------------------------------------------------


def _require_learning(lobby: Lobby) -> None:
    if not (lobby.spec or {}).get("learning"):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Cette partie n'a pas de suivi pédagogique")


def _attempt(lobby: Lobby) -> str:
    return ((lobby.state or {}).get("learning") or {}).get("attempt_id") or "historique"


def _decision(lobby: Lobby, ref: ActionRef) -> dict[str, Any]:
    """Décision réelle du journal complet correspondant à `ref` (422 sinon) ; seules les actions jouées comptent."""
    for entry in lobby.state.get("log") or []:
        if (entry.get("kind") == "decision" and entry.get("action") and entry.get("week") == ref.week
                and entry.get("action") == ref.action and entry.get("summary") == ref.summary):  # fmt: skip
            return {"week": entry["week"], "module": entry.get("module"), "action": entry["action"],
                    "by": entry.get("name"), "summary": entry["summary"]}  # fmt: skip
    raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, f"Décision introuvable : {ref.action} (S{ref.week})")


_FORMULA_START = ("=", "+", "-", "@", "\t", "\r")


def _cell(value: Any) -> Any:
    """Cellule CSV inerte : un texte de joueur commençant comme une formule est préfixé (injection de tableur)."""
    return f"'{value}" if isinstance(value, str) and value.startswith(_FORMULA_START) else value


def _evidence_view(row: Evidence, author: str, evaluation: Evaluation | None, *, manager: bool, me: uuid.UUID) -> dict:
    view = {
        "id": str(row.id),
        "objective_id": row.objective_id,
        "mission_id": row.mission_id,
        "author": author,
        "author_id": str(row.author_id),
        "role_id": row.role_id,
        "week": row.week,
        "step": row.step,
        "attempt_id": row.attempt_id,
        "revision": row.revision,
        "parent_id": str(row.parent_id) if row.parent_id else None,
        "diagnostic": row.diagnostic,
        "justification": row.justification,
        "action_refs": row.action_refs,
        "sheet_extract": row.sheet_extract,
        "shared": row.shared,
        "created_at": row.created_at.isoformat(),
    }
    if evaluation is not None and (manager or (evaluation.published and row.author_id == me)):
        view["evaluation"] = {a: getattr(evaluation, a) for a in AXES} | {
            "scores": evaluation.scores or {a: getattr(evaluation, a) for a in AXES},
            "grid_revision": evaluation.grid_revision,
            "comment": evaluation.comment,
            "published": evaluation.published,
            "revision": evaluation.revision,
        }
    return view


def _content_hash(body: EvidenceBody) -> str:
    data = body.model_dump(mode="json", exclude={"idempotency_key", "expected_revision", "draft_key"})
    return hashlib.sha256(json.dumps(data, sort_keys=True, ensure_ascii=False).encode()).hexdigest()


async def _visible_evidence(session: Session, lobby: Lobby, user: User, manager: bool, **filters: Any) -> Any:
    """Requête des preuves que l'acteur a le droit de lire (EVA-04) : les siennes, celles partagées de son équipe ;
    toutes pour le formateur du lobby et l'admin."""
    query = (
        select(Evidence, User.display_name, Evaluation)
        .join(User, User.id == Evidence.author_id)
        .outerjoin(Evaluation, Evaluation.evidence_id == Evidence.id)
        .where(Evidence.lobby_id == lobby.id)
    )
    if not manager:
        query = query.where((Evidence.author_id == user.id) | Evidence.shared)
    for key, value in filters.items():
        if value is not None:
            query = query.where(getattr(Evidence, key) == value)
    return query.order_by(Evidence.created_at, Evidence.revision)


# --- vue d'apprentissage --------------------------------------------------------------------------------------------


@router.get("/lobbies/{lobby_id}/learning")
async def get_learning(lobby_id: uuid.UUID, user: CurrentUser, session: Session) -> dict[str, Any]:
    """Missions, progression et crises (publiques), plus le compte de mes preuves ; le formateur voit en plus le
    nombre de preuves à évaluer. Aucun corrigé anticipé (le scénario guidé reste filtré par engine.public_state)."""
    lobby, member = await _access(session, lobby_id, user)
    _require_learning(lobby)
    manager = _manages(user, lobby)
    view = engine.public_state(lobby.spec, lobby.state)["learning"]
    mine = await session.scalar(
        select(func.count())
        .select_from(Evidence)
        .where(Evidence.lobby_id == lobby.id, Evidence.author_id == user.id, Evidence.attempt_id == _attempt(lobby))
    )
    view |= {"my_evidence": mine, "my_role": member.game_role if member else None, "is_manager": manager}
    if manager:
        view["to_evaluate"] = await _to_evaluate(session, lobby.id)
    return view


async def _to_evaluate(session: Session, lobby_id: uuid.UUID) -> int:
    """Dernières révisions sans appréciation (une révision remplacée n'est plus à évaluer)."""
    newer = Evidence.__table__.alias("newer")
    replaced = select(newer.c.id).where(newer.c.parent_id == Evidence.id).exists()
    query = (
        select(func.count())
        .select_from(Evidence)
        .outerjoin(Evaluation, Evaluation.evidence_id == Evidence.id)
        .where(Evidence.lobby_id == lobby_id, Evaluation.evidence_id.is_(None), ~replaced)
    )
    return await session.scalar(query) or 0


# --- preuves --------------------------------------------------------------------------------------------------------


@router.post("/lobbies/{lobby_id}/evidence", status_code=status.HTTP_201_CREATED)
async def submit_evidence(
    lobby_id: uuid.UUID, body: EvidenceBody, user: CurrentUser, session: Session, request: Request
) -> dict[str, Any]:
    """Dépôt (immuable) d'une preuve pour un objectif ; une correction (`parent_id`) crée une révision liée. Même clé
    d'idempotence et même contenu : la preuve déjà déposée est rendue ; contenu différent : 409. Auteur, rôle et
    semaine (ou étape) sont fixés par le serveur. Aucun calcul opérationnel, aucune avance bloquée."""
    lobby, member = await _access(session, lobby_id, user, lock=True)
    _require_learning(lobby)
    if member is None:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Seul un membre de l'équipe dépose une preuve")
    objectives = {o["id"] for o in lobby.spec["learning"]["objectives"]}
    missions = {m["id"]: m for m in lobby.spec["learning"]["missions"]}
    if body.objective_id not in objectives:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Objectif inconnu dans cette partie")
    if body.mission_id and (
        body.mission_id not in missions or body.objective_id not in missions[body.mission_id]["objective_ids"]
    ):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Mission inconnue ou sans cet objectif")
    digest = _content_hash(body)
    previous = await session.scalar(
        select(Evidence).where(
            Evidence.lobby_id == lobby.id,
            Evidence.author_id == user.id,
            Evidence.idempotency_key == body.idempotency_key,
        )
    )
    if previous is not None:
        if previous.content_sha256 != digest:
            raise HTTPException(status.HTTP_409_CONFLICT, "Clé d'idempotence déjà utilisée pour un autre contenu")
        return _evidence_view(previous, user.display_name, None, manager=False, me=user.id) | {"replayed": True}
    revision, parent = 1, None
    if body.parent_id is not None:
        parent = await session.get(Evidence, body.parent_id)
        if parent is None or parent.lobby_id != lobby.id or parent.author_id != user.id:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Preuve à corriger introuvable")
        if (parent.objective_id, parent.mission_id) != (body.objective_id, body.mission_id):
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Une correction garde l'objectif et la mission")
        if parent.attempt_id != _attempt(lobby):
            raise HTTPException(status.HTTP_409_CONFLICT, "Preuve d'une tentative close : déposez-en une nouvelle")
        child = await session.scalar(select(Evidence.id).where(Evidence.parent_id == parent.id))
        if child is not None or (body.expected_revision is not None and body.expected_revision != parent.revision):
            raise HTTPException(status.HTTP_409_CONFLICT, "Révision périmée : rechargez vos preuves")
        revision = parent.revision + 1
    refs = [_decision(lobby, i) for i in body.action_refs]
    sc = lobby.state.get("scenario") or {}
    row = Evidence(
        lobby_id=lobby.id,
        attempt_id=_attempt(lobby),
        objective_id=body.objective_id,
        mission_id=body.mission_id,
        author_id=user.id,
        role_id=member.game_role,
        week=lobby.state.get("week"),
        step=sc.get("step") if lobby.spec.get("scenario") else None,
        revision=revision,
        parent_id=parent.id if parent else None,
        diagnostic=body.diagnostic,
        justification=body.justification,
        action_refs=refs,
        sheet_extract=body.sheet_extract,
        shared=body.shared,
        idempotency_key=body.idempotency_key,
        content_sha256=digest,
    )
    session.add(row)
    if body.draft_key:
        draft = await session.scalar(_draft_query(lobby, user, body.draft_key))
        if draft is not None:
            await session.delete(draft)
    state = dict(lobby.state)
    if body.mission_id and state.get("learning"):
        state = json.loads(json.dumps(state))  # copie : la colonne JSONB est réécrite en entier
        if learning.set_mission(state["learning"], body.mission_id, "preuve_deposee", state.get("week")):
            lobby.state = state
    await session.commit()
    await session.refresh(row)
    if lobby.state is state:  # progression publique seulement (le contenu reste privé)
        await _broadcast_state(request, lobby, user, {"type": "evidence", "mission_id": body.mission_id})
    return _evidence_view(row, user.display_name, None, manager=False, me=user.id)


@router.get("/lobbies/{lobby_id}/evidence")
async def list_evidence(
    lobby_id: uuid.UUID,
    user: CurrentUser,
    session: Session,
    objective_id: str | None = None,
    mission_id: str | None = None,
    offset: Annotated[int, Query(ge=0)] = 0,
    limit: Annotated[int, Query(ge=1, le=100)] = 50,
) -> dict[str, Any]:
    lobby, _ = await _access(session, lobby_id, user)
    _require_learning(lobby)
    manager = _manages(user, lobby)
    query = await _visible_evidence(session, lobby, user, manager, objective_id=objective_id, mission_id=mission_id)
    rows = (await session.execute(query.offset(offset).limit(limit))).all()
    items = [_evidence_view(e, name, ev, manager=manager, me=user.id) for e, name, ev in rows]
    return {"items": items, "offset": offset, "limit": limit}


@router.put("/lobbies/{lobby_id}/evaluations/{evidence_id}")
async def put_evaluation(
    lobby_id: uuid.UUID,
    evidence_id: uuid.UUID,
    body: EvaluationBody,
    user: CurrentUser,
    session: Session,
    request: Request,
) -> dict[str, Any]:
    """Appréciation du formateur du lobby ou de l'admin (EVA-03) ; révision optimiste. Rien de son contenu n'est
    diffusé : seul le statut « évalué » de la mission l'est, à la publication."""
    lobby, _ = await _access(session, lobby_id, user, lock=True)
    if not _manages(user, lobby):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Seul le formateur du lobby évalue")
    evidence = await session.get(Evidence, evidence_id)
    if evidence is None or evidence.lobby_id != lobby.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Preuve introuvable")
    row = await session.get(Evaluation, evidence_id)
    current = row.revision if row else 0
    if body.expected_revision != current:
        raise HTTPException(status.HTTP_409_CONFLICT, f"Révision périmée (actuelle : {current})")
    if row is None:
        row = Evaluation(evidence_id=evidence_id, evaluator_id=user.id, revision=1)
        session.add(row)
    else:
        row.revision = current + 1
        row.evaluator_id = user.id
    axes = learning.grid(lobby.settings)
    levels = {a["id"]: len(a["levels"]) for a in axes["axes"]}
    scores = {a: getattr(body, a) for a in AXES if getattr(body, a) is not None} | (body.scores or {})
    unknown = [a for a in scores if a not in levels]
    out_of_range = [a for a, v in scores.items() if a in levels and v is not None and not 0 <= v < levels[a]]
    if unknown or out_of_range:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, f"Axes hors grille : {', '.join(unknown + out_of_range)}"
        )
    row.scores = {a: scores.get(a) for a in levels}  # axe absent : non évalué
    row.grid_revision = axes["revision"]
    for key in AXES:  # colonnes historiques : grille par défaut
        setattr(row, key, row.scores.get(key))
    row.comment, row.published = body.comment, body.published
    publish_progress = False
    current_attempt = evidence.attempt_id == _attempt(lobby)  # une tentative close ne touche pas la courante
    if body.published and evidence.mission_id and current_attempt and lobby.state.get("learning"):
        state = json.loads(json.dumps(lobby.state))
        if learning.set_mission(state["learning"], evidence.mission_id, "evaluee", state.get("week")):
            lobby.state, publish_progress = state, True
    await session.commit()
    if publish_progress:
        await _broadcast_state(request, lobby, user, {"type": "evaluated", "mission_id": evidence.mission_id})
    return {a: getattr(row, a) for a in AXES} | {
        "scores": row.scores,
        "grid_revision": row.grid_revision,
        "comment": row.comment,
        "published": row.published,
        "revision": row.revision,
        "evidence_id": str(evidence_id),
    }


# --- feuilles personnelles ------------------------------------------------------------------------------------------


@router.get("/lobbies/{lobby_id}/worksheets")
async def list_worksheets(
    lobby_id: uuid.UUID, user: CurrentUser, session: Session, attempt_id: str | None = None
) -> list[dict[str, Any]]:
    """Mes feuilles de la tentative courante, ou d'une tentative close (`attempt_id`, lecture, MOD-03)."""
    lobby, _ = await _access(session, lobby_id, user)
    rows = await session.scalars(
        select(Worksheet)
        .where(
            Worksheet.lobby_id == lobby.id,
            Worksheet.author_id == user.id,
            Worksheet.attempt_id == (attempt_id or _attempt(lobby)),
        )  # fmt: skip
        .order_by(Worksheet.sheet_key)
    )
    return [_sheet_view(w) for w in rows]


def _sheet_view(w: Worksheet) -> dict[str, Any]:
    return {
        "sheet_id": w.sheet_key,
        "mission_id": w.mission_id,
        "cells": w.cells,
        "revision": w.revision,
        "attempt_id": w.attempt_id,
        "updated_at": w.updated_at.isoformat() if w.updated_at else None,
    }


@router.get("/lobbies/{lobby_id}/worksheets/{sheet_id}")
async def get_worksheet(lobby_id: uuid.UUID, sheet_id: str, user: CurrentUser, session: Session) -> dict[str, Any]:
    lobby, _ = await _access(session, lobby_id, user)
    row = await session.scalar(_sheet_query(lobby, user, sheet_id))
    if row is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Feuille introuvable")
    return _sheet_view(row)


def _sheet_query(lobby: Lobby, user: User, sheet_id: str) -> Any:
    return select(Worksheet).where(
        Worksheet.lobby_id == lobby.id,
        Worksheet.author_id == user.id,
        Worksheet.attempt_id == _attempt(lobby),
        Worksheet.sheet_key == sheet_id,
    )


@router.put("/lobbies/{lobby_id}/worksheets/{sheet_id}")
async def put_worksheet(
    lobby_id: uuid.UUID, sheet_id: str, body: WorksheetBody, user: CurrentUser, session: Session
) -> dict[str, Any]:
    """Enregistre ma feuille (formules et saisies telles quelles) ; 409 si `expected_revision` est périmée, sauf
    rejeu de la même clé. Seul l'auteur la lit ; une preuve en dépose une copie."""
    if not sheet_id.replace("_", "").replace("-", "").isalnum() or len(sheet_id) > 64:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Identifiant de feuille invalide")
    lobby, member = await _access(session, lobby_id, user)
    if member is None:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Seul un membre de l'équipe a des feuilles")
    row = await session.scalar(_sheet_query(lobby, user, sheet_id).with_for_update())
    if row is not None and row.last_key == body.idempotency_key:
        if row.cells != body.cells:
            raise HTTPException(status.HTTP_409_CONFLICT, "Clé d'idempotence déjà utilisée pour un autre contenu")
        return _sheet_view(row)
    current = row.revision if row else 0
    if body.expected_revision != current:
        raise HTTPException(status.HTTP_409_CONFLICT, f"Feuille modifiée ailleurs (révision {current})")
    if row is None:
        row = Worksheet(
            lobby_id=lobby.id, attempt_id=_attempt(lobby), author_id=user.id, sheet_key=sheet_id, revision=1
        )
        session.add(row)
    else:
        row.revision = current + 1
    row.cells, row.mission_id, row.last_key = body.cells, body.mission_id, body.idempotency_key
    row.updated_at = datetime.now(UTC)
    await session.commit()
    await session.refresh(row)
    return _sheet_view(row)


# --- crises ---------------------------------------------------------------------------------------------------------


@router.post("/lobbies/{lobby_id}/crises/{crisis_id}/ack")
async def ack_crisis(
    lobby_id: uuid.UUID, crisis_id: str, body: AckBody, user: CurrentUser, session: Session, request: Request
) -> dict[str, Any]:
    """Prise en charge (CRI-04) par un rôle habilité ou le formateur : statut « en traitement », aucun effet
    physique ; la résolution reste au moteur. Rejouer la même clé ne change rien."""
    lobby, member = await _access(session, lobby_id, user, lock=True)
    _require_learning(lobby)
    crisis = next((c for c in (lobby.state.get("learning") or {}).get("crises", []) if c["id"] == crisis_id), None)
    if crisis is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Crise introuvable")
    manager = _manages(user, lobby)
    role = member.game_role if member else None
    if not manager and crisis["role_ids"] and role not in crisis["role_ids"]:
        titles = {r["id"]: r["title"] for r in lobby.spec["roles"]}
        habilites = ", ".join(titles.get(r, r) for r in crisis["role_ids"])
        raise HTTPException(status.HTTP_403_FORBIDDEN, f"Prise en charge réservée à : {habilites}")
    ref = None
    if body.decision_ref is not None:
        ref = _decision(lobby, body.decision_ref)["summary"]
    try:
        state, created = learning.ack(
            lobby.spec,
            lobby.state,
            crisis_id,
            user_id=str(user.id),
            name=user.display_name,
            role=role,
            decision_ref=ref,
            note=body.note,
            key=body.idempotency_key,
            expected_revision=body.expected_revision,
        )
    except ValueError as exc:
        raise HTTPException(status.HTTP_409_CONFLICT, str(exc)) from None
    if created:
        lobby.state = state
        await session.commit()
        view = await _broadcast_state(request, lobby, user, {"type": "crisis_ack", "crisis_id": crisis_id})
    else:
        view = engine.public_state(lobby.spec, lobby.state)
    return {"created": created, "state": view}


# --- tentatives du mode guidé (MOD-03) ------------------------------------------------------------------------------


@router.post("/lobbies/{lobby_id}/attempts")
async def new_attempt(lobby_id: uuid.UUID, user: CurrentUser, session: Session, request: Request) -> dict[str, Any]:
    """Nouvelle tentative (formateur) : ancien bilan archivé, scénario et missions vierges ; preuves, feuilles et
    appréciations restent attachées à l'ancienne tentative."""
    lobby, _ = await _access(session, lobby_id, user, lock=True)
    if not _manages(user, lobby):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Seul le formateur ouvre une nouvelle tentative")
    if lobby.state.get("status") == "waiting":
        raise HTTPException(status.HTTP_409_CONFLICT, "La partie n'a pas commencé")
    lobby.state = _apply(engine.new_attempt, lobby.spec, lobby.state, user.display_name)
    sync_status(lobby, request)
    await session.commit()
    return {"state": await _broadcast_state(request, lobby, user, {"type": "attempt"})}


@router.post("/lobbies/{lobby_id}/attempts/request")
async def request_attempt(lobby_id: uuid.UUID, user: CurrentUser, session: Session, request: Request) -> dict:
    """Le joueur demande à rejouer (MOD-03) ; le formateur décide."""
    lobby, member = await _access(session, lobby_id, user, lock=True)
    if member is None or not engine.guided(lobby.spec):
        raise HTTPException(status.HTTP_409_CONFLICT, "Demande réservée aux membres d'une partie guidée")
    state = json.loads(json.dumps(lobby.state))
    state["learning"]["replay_requested"] = user.display_name
    state["learning"]["revision"] = state["learning"].get("revision", 0) + 1
    lobby.state = state
    await session.commit()
    return {"state": await _broadcast_state(request, lobby, user, {"type": "attempt_request"})}


# --- débrief par objectif et export (EVA-06/07) ---------------------------------------------------------------------


async def objective_debrief(session: Session, lobby: Lobby, user: User) -> list[dict[str, Any]] | None:
    """Section par objectif du débrief : situation, décisions humaines et automatiques liées, preuves lisibles par
    l'acteur, question et notions. Aucune causalité affirmée : les décisions sont rapprochées, pas imputées."""
    spec = lobby.spec
    if not spec.get("learning"):
        return None
    manager = _manages(user, lobby)
    rows = (await session.execute(await _visible_evidence(session, lobby, user, manager))).all()
    notions = {n["id"]: n for n in spec.get("notions", [])}
    view = engine.public_state(spec, lobby.state).get("learning") or {}
    sections = []
    for objective in spec["learning"]["objectives"]:
        actions = set(objective["action_ids"])
        own = [m for m in spec["learning"]["missions"] if objective["id"] in m["objective_ids"]]
        steps = {m["step"] for m in own if m.get("step")}  # guidé : décisions de l'étape de l'objectif seulement
        decisions = [
            {"week": e.get("week"), "by": e.get("by"), "name": e.get("name"), "summary": e.get("summary")}
            for e in lobby.state.get("log", [])
            if e.get("kind") == "decision" and e.get("action") in actions and (not steps or e.get("ref") in steps)
        ]
        sections.append(
            {
                "objective": objective,
                "question": objective["question"],
                "missions": [m for m in view.get("missions", []) if objective["id"] in m["objective_ids"]],
                "decisions": decisions,
                "evidence": [
                    _evidence_view(e, n, ev, manager=manager, me=user.id)
                    for e, n, ev in rows
                    if e.objective_id == objective["id"]
                ],
                "notions": [notions[n] for n in objective["notion_ids"] if n in notions],
                "caution": "Les décisions sont rapprochées des résultats sans affirmer qu'elles les ont causés seules.",
            }
        )
    return sections


@router.get("/lobbies/{lobby_id}/debrief/export")
async def export_debrief(
    lobby_id: uuid.UUID,
    user: CurrentUser,
    session: Session,
    fmt: Annotated[str, Query(pattern="^(json|csv)$")] = "json",
) -> Response:
    """Bilan exporté (formateur du lobby ou admin) : JSON complet, ou CSV d'une ligne par preuve."""
    lobby, _ = await _access(session, lobby_id, user)
    if not _manages(user, lobby):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Export réservé au formateur")
    report = engine.debrief(lobby.spec, lobby.state)
    report["objectives"] = await objective_debrief(session, lobby, user)
    if fmt == "json":
        body = json.dumps(report, ensure_ascii=False, default=str)
        return Response(
            body,
            media_type="application/json",
            headers={"Content-Disposition": f'attachment; filename="bilan-{lobby.id}.json"'},
        )
    out = io.StringIO()
    writer = csv.writer(out, delimiter=";")
    writer.writerow(
        [
            "objectif",
            "auteur",
            "role",
            "semaine",
            "etape",
            "revision",
            "diagnostic",
            "justification",
            *AXES,
            "commentaire",
            "publie",
        ]
    )
    for section in report["objectives"] or []:
        for e in section["evidence"]:
            ev = e.get("evaluation") or {}
            writer.writerow(
                [
                    _cell(v)
                    for v in (
                        section["objective"]["id"],
                        e["author"],
                        e["role_id"],
                        e["week"],
                        e["step"],
                        e["revision"],
                        e["diagnostic"],
                        e["justification"],
                        *(ev.get(a) for a in AXES),
                        ev.get("comment"),
                        ev.get("published"),
                    )
                ]
            )
    return Response(
        out.getvalue(),
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="bilan-{lobby.id}.csv"'},
    )


# --- dashboard de groupe (FOR-01, FOR-03, FOR-05) -------------------------------------------------------------------


@router.get("/groups/{group_id}/dashboard")
async def group_dashboard(group_id: uuid.UUID, user: CurrentUser, session: Session, request: Request) -> dict:
    """Agrégat des équipes du groupe pour son formateur ou l'admin : mode, progression, participants, KPI de la
    dernière semaine calculée (None = non mesuré), crises actives, preuves à évaluer. Rien n'est recalculé."""
    group = await groups_routes._access(session, group_id, user)
    if not groups_routes._manages(user, group):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Tableau de bord réservé au formateur du groupe")
    rows = []
    for lobby in await groups_routes._teams(session, group):
        members = await _members(session, lobby.id)
        rnd = _round(lobby, members, request.app.state.hub)
        view = engine.public_state(lobby.spec, lobby.state)
        learn = view.get("learning") or {}
        sc = view.get("scenario")
        counts = (
            await session.execute(
                select(func.count(Evidence.id), func.count(Evaluation.evidence_id))
                .select_from(Evidence)
                .outerjoin(Evaluation, Evaluation.evidence_id == Evidence.id)
                .where(Evidence.lobby_id == lobby.id)
            )
        ).one()
        measured = bool(view.get("history"))
        conditions = comparison_conditions(lobby.spec, lobby.state)
        reference = await asyncio.to_thread(_reference, lobby.spec)
        rows.append(
            {
                "lobby_id": str(lobby.id),
                "name": lobby.name,
                "status": lobby.status,
                "mode": learn.get("mode") or ("guided" if sc else "weekly"),
                "progress": (f"mission {sc['done']}/4" if sc else f"semaine {view.get('week')}/{view.get('weeks')}"),
                "game_status": view.get("status"),
                "participants": {
                    "connected": len(rnd["connected"]),
                    "absent": len(rnd["absent"]),
                    "roles": sorted(m["game_role"] for m in members if m["game_role"]),
                    "ready": rnd["ready_count"],
                    "expected": rnd["expected_count"],
                },
                "kpis": (
                    (view.get("kpis") or {})
                    | {"stockouts_total": sum(h.get("stockouts") or 0 for h in view["history"])}
                    if measured
                    else None
                )
                if not sc
                else {k: sc["results"].get(k) for k in ("production", "otif", "total_cost")},
                "history": [
                    {k: h.get(k) for k in ("week", "otif", "trs", "cash", "stockouts")} for h in view.get("history", [])
                ]
                if not sc
                else [],
                "crises_active": sum(
                    c["status"] in ("annoncee", "active", "en_traitement") for c in learn.get("crises", [])
                ),
                "crises_critical": sum(
                    c["status"] in ("active", "en_traitement") and c["severity"] == "critical"
                    for c in learn.get("crises", [])
                ),
                "evidence": counts[0],
                "to_evaluate": await _to_evaluate(session, lobby.id),
                "updated_at": lobby.updated_at.isoformat() if lobby.updated_at else None,
                "conditions": conditions,
                "reference": reference,
                "gaps": _gaps(view, reference) if measured and not sc else None,
                "missions": [{"id": m["id"], "status": m["status"]} for m in learn.get("missions", [])],
            }
        )
    signatures = {r["conditions"]["signature"] for r in rows}
    comparable = len(signatures) == 1 and not any(r["conditions"]["forced_events"] for r in rows)
    first = (await groups_routes._teams(session, group))[0].spec if rows else {}
    return {
        "group_id": str(group.id),
        "name": group.name,
        "refreshed_at": datetime.now(UTC).isoformat(),
        "refresh_s": 5,
        "kpi_meta": engine.kpi_meta(first) if first else [],
        # KPI-04/05 : classement direct seulement sur la même spec figée, sans aléa imposé différent ; sinon écarts à
        # la propre référence (pilote automatique) de chaque équipe.
        "comparison": {
            "mode": "direct" if comparable else "ecarts_a_la_reference",
            "ranking_allowed": comparable,
            "reason": None if comparable else "spécifications ou aléas imposés différents : comparer les écarts",
        },
        "teams": rows,
    }


# --- comparaison équitable (KPI-04/05) -----------------------------------------------------------------------------


def comparison_conditions(spec: dict[str, Any], state: dict[str, Any]) -> dict[str, Any]:
    """Ce qui rend deux équipes comparables : graine, difficulté, aléas (plan et imposés), politique, empreinte de la
    spec figée, et part des décisions laissées au pilote automatique."""
    params = spec.get("params", {})
    log = state.get("log") or []
    figee = {k: v for k, v in spec.items() if k not in ("design", "layout_edits")}
    return {
        "seed": spec.get("seed"),
        "difficulty": params.get("difficulty"),
        "weeks": params.get("weeks"),
        "events": params.get("events"),
        "event_plan": params.get("event_plan") or [],
        "event_policy": (spec.get("learning") or {}).get("event_policy", "random"),
        "forced_events": [
            {"week": e.get("week"), "event_id": e.get("ref"), "summary": e.get("summary")}
            for e in log
            if e.get("kind") == "alea" and e.get("by") == "formateur"
        ],
        "pilot_actions": sum(e.get("kind") == "auto" for e in log),
        "player_actions": sum(e.get("kind") == "decision" for e in log),
        "signature": hashlib.sha256(json.dumps(figee, sort_keys=True, default=str).encode()).hexdigest()[:16],
    }


def _reference(spec: dict[str, Any]) -> dict[str, Any] | None:
    """Partie de référence du pilote automatique sur la même spec (mise en cache par le générateur)."""
    if engine.guided(spec):
        return None
    from gmix.game.generation import autopilot_check  # import tardif : CPU, appelé hors boucle

    check = autopilot_check(spec)
    return {
        "otif": check["otif_mean"],
        "trs": check["trs_mean"],
        "cash": check["final_cash"],
        "stockout_weeks": check["stockout_weeks"],
    }


def _gaps(view: dict[str, Any], reference: dict[str, Any] | None) -> dict[str, float | None] | None:
    """Écart de l'équipe à sa référence, sur les moyennes de partie (même définition que le bilan, REC-09)."""
    if not reference:
        return None
    history = view.get("history") or []

    def mean(key: str) -> float | None:
        values = [h[key] for h in history if h.get(key) is not None]
        return round(sum(values) / len(values), 1) if values else None

    otif, trs = mean("otif"), mean("trs")
    return {
        "otif": None if otif is None or reference["otif"] is None else round(otif - reference["otif"], 1),
        "trs": None if trs is None or reference["trs"] is None else round(trs - reference["trs"], 1),
    }


# --- détail d'usine du formateur (FOR-02) --------------------------------------------------------------------------


@router.get("/lobbies/{lobby_id}/factory")
async def factory_detail(lobby_id: uuid.UUID, user: CurrentUser, session: Session) -> dict[str, Any]:
    """Détail d'une usine pour le formateur : état courant (stocks, en route, seuils, ordres, machines) séparé des
    résultats de la dernière semaine calculée (flux par service, débits attendus et réels, goulot). Lecture de la
    vue publique du moteur : rien n'est recalculé."""
    lobby, _ = await _access(session, lobby_id, user)
    if not _manages(user, lobby):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Détail d'usine réservé au formateur")
    view = engine.public_state(lobby.spec, lobby.state)
    factory = view.get("factory")
    if not factory:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Cette partie n'a pas d'usine simulée")
    edges = factory["flow"]["edges"]
    services = []
    for node in factory["flow"]["nodes"]:
        services.append(
            {
                "id": node["id"],
                "label": node["label"],
                "inputs": sum(e["count"] for e in edges if e["to"] == node["id"]),
                "outputs": sum(e["count"] for e in edges if e["from"] == node["id"]),
            }
        )
    lines = []
    for line in factory["lines"]:
        machines = [m for m in factory["machines"] if m["line_id"] == line["id"]]
        bottleneck = next((m for m in machines if m["id"] == line["bottleneck_id"]), None)
        lines.append(line | {"bottleneck": bottleneck, "machines": machines})
    stocks = factory["stocks"]
    names = {c["component_id"]: c["name"] for c in factory["stocks"]["mp"]}
    offers = {o["id"]: o for o in lobby.spec.get("offers", [])}
    pending = [  # commandes de matière en route du moteur usine (état brut `fs.pending`, ce que la vue agrège)
        {
            "id": po["id"],
            "component": names.get(po["component_id"], po["component_id"]),
            "pallets": po["pallets"],
            "offer_id": po["offer_id"],
            "supplier": offers.get(po["offer_id"], {}).get("supplier_id"),
            "ordered_day": po["ordered_day"],
            "due_day": po["due_day"],
            "reliability": po.get("reliability"),
        }
        for po in (lobby.state.get("fs") or {}).get("pending", [])
    ] or (view.get("pending") or [])
    return {
        "week": view["week"],
        "weeks": view["weeks"],
        "status": view["status"],
        "day": factory.get("day"),
        "current": {
            "mp": stocks["mp"],
            "pf": stocks["pf"],
            "quarantine": stocks.get("quarantine"),
            "spares": stocks.get("spares"),
            "pending_orders": pending,
            "production_orders": [o for o in factory["orders"]["production"] if o.get("status") != "terminee"],
            "customer_orders": factory["orders"]["customer"],
            "settings": view.get("settings"),
        },
        "last_week": {
            "measured": bool(view.get("history")),
            "report": (view.get("history") or [None])[-1],
            "services": services,
            "edges": edges,
            "lines": lines,
            "kpis": view.get("kpis"),
        },
        "kpi_meta": engine.kpi_meta(lobby.spec),
    }


# --- grille d'appréciation configurable (EVA-03) -------------------------------------------------------------------


class GridAxis(BaseModel):
    id: str = Field(pattern=r"^[a-z][a-z0-9_]{1,29}$")
    label: str = Field(min_length=2, max_length=40)
    levels: list[str] = Field(min_length=2, max_length=5)


class GridBody(BaseModel):
    axes: list[GridAxis] = Field(min_length=1, max_length=8)
    expected_revision: int = Field(ge=0)


@router.get("/lobbies/{lobby_id}/evaluation-grid")
async def get_grid(lobby_id: uuid.UUID, user: CurrentUser, session: Session) -> dict[str, Any]:
    lobby, _ = await _access(session, lobby_id, user)
    return learning.grid(lobby.settings)


@router.put("/lobbies/{lobby_id}/evaluation-grid")
async def put_grid(lobby_id: uuid.UUID, body: GridBody, user: CurrentUser, session: Session) -> dict[str, Any]:
    """Grille du formateur pour ce lobby (facultative, modifiable) ; aucune pondération ni note globale. Les
    appréciations déjà faites gardent leur révision de grille."""
    lobby, _ = await _access(session, lobby_id, user, lock=True)
    if not _manages(user, lobby):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Seul le formateur règle la grille")
    current = learning.grid(lobby.settings)
    if body.expected_revision != current["revision"]:
        raise HTTPException(status.HTTP_409_CONFLICT, f"Grille modifiée ailleurs (révision {current['revision']})")
    if len({a.id for a in body.axes}) != len(body.axes):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Deux axes portent le même identifiant")
    grid = {"revision": current["revision"] + 1, "axes": [a.model_dump() for a in body.axes]}
    lobby.settings = (lobby.settings or {}) | {"evaluation_grid": grid}
    await session.commit()
    return grid


# --- brouillons de preuve (EVA-02) ---------------------------------------------------------------------------------


class DraftBody(BaseModel):
    objective_id: str = Field(min_length=1, max_length=40)
    mission_id: str | None = Field(default=None, max_length=40)
    diagnostic: str = Field(default="", max_length=500)
    justification: str = Field(default="", max_length=1000)
    action_refs: list[ActionRef] = Field(default_factory=list, max_length=10)
    shared: bool = False
    expected_revision: int = Field(default=0, ge=0)
    idempotency_key: IdemKey


def _draft_query(lobby: Lobby, user: User, key: str) -> Any:
    return select(EvidenceDraft).where(
        EvidenceDraft.lobby_id == lobby.id,
        EvidenceDraft.author_id == user.id,
        EvidenceDraft.attempt_id == _attempt(lobby),
        EvidenceDraft.draft_key == key,
    )


def _draft_view(d: EvidenceDraft) -> dict[str, Any]:
    return {
        "draft_key": d.draft_key,
        "content": d.content,
        "revision": d.revision,
        "attempt_id": d.attempt_id,
        "updated_at": d.updated_at.isoformat() if d.updated_at else None,
    }


@router.get("/lobbies/{lobby_id}/drafts")
async def list_drafts(lobby_id: uuid.UUID, user: CurrentUser, session: Session) -> list[dict[str, Any]]:
    """Mes brouillons de la tentative courante ; personne d'autre ne les lit, formateur compris."""
    lobby, _ = await _access(session, lobby_id, user)
    rows = await session.scalars(
        select(EvidenceDraft)
        .where(
            EvidenceDraft.lobby_id == lobby.id,
            EvidenceDraft.author_id == user.id,
            EvidenceDraft.attempt_id == _attempt(lobby),
        )
        .order_by(EvidenceDraft.draft_key)
    )
    return [_draft_view(d) for d in rows]


@router.put("/lobbies/{lobby_id}/drafts/{draft_key}")
async def put_draft(lobby_id: uuid.UUID, draft_key: str, body: DraftBody, user: CurrentUser, session: Session) -> dict:
    if not draft_key.replace("_", "").replace("-", "").isalnum() or len(draft_key) > 64:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Identifiant de brouillon invalide")
    lobby, member = await _access(session, lobby_id, user)
    if member is None:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Seul un membre de l'équipe a des brouillons")
    content = body.model_dump(mode="json", exclude={"expected_revision", "idempotency_key"})
    row = await session.scalar(_draft_query(lobby, user, draft_key).with_for_update())
    if row is not None and row.last_key == body.idempotency_key:
        if row.content != content:
            raise HTTPException(status.HTTP_409_CONFLICT, "Clé d'idempotence déjà utilisée pour un autre contenu")
        return _draft_view(row)
    current = row.revision if row else 0
    if body.expected_revision != current:
        raise HTTPException(status.HTTP_409_CONFLICT, f"Brouillon modifié ailleurs (révision {current})")
    if row is None:
        row = EvidenceDraft(
            lobby_id=lobby.id, attempt_id=_attempt(lobby), author_id=user.id, draft_key=draft_key, revision=1
        )
        session.add(row)
    else:
        row.revision = current + 1
    row.content, row.last_key, row.updated_at = content, body.idempotency_key, datetime.now(UTC)
    await session.commit()
    await session.refresh(row)
    return _draft_view(row)


@router.delete("/lobbies/{lobby_id}/drafts/{draft_key}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_draft(lobby_id: uuid.UUID, draft_key: str, user: CurrentUser, session: Session) -> None:
    lobby, _ = await _access(session, lobby_id, user)
    row = await session.scalar(_draft_query(lobby, user, draft_key))
    if row is not None:
        await session.delete(row)
        await session.commit()


@router.get("/scenario-templates")
async def scenario_templates(user: Staff) -> list[dict[str, Any]]:
    """Scénarios prêts à jouer : le catalogue est partagé avec le générateur et le CLI."""
    return [
        {
            "id": key,
            "title": item["title"],
            "description": item["description"].strip(),
            "mode": item["mode"],
            "weeks": item.get("params", {}).get("weeks"),
            "objectives": item.get("objectives", []),
        }
        for key, item in learning.catalog()["scenarios"].items()
    ]


@router.post("/scenario-templates/{template_id}/games", status_code=status.HTTP_201_CREATED)
async def create_template_game(template_id: str, user: Staff, session: Session) -> dict[str, Any]:
    if template_id not in learning.catalog()["scenarios"]:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Scénario introuvable")
    spec, warnings = await asyncio.to_thread(learning.template_spec, template_id)
    guided = spec["learning"]["mode"] == "guided"
    reference = None if guided else await asyncio.to_thread(autopilot_check, spec)
    item = learning.catalog()["scenarios"][template_id]
    game = BusinessGame(
        domain_slug=load_pack(spec["params"]["pack"]).get("domain", "supply-chain"),
        created_by=user.id,
        title=spec["meta"]["title"][:200],
        brief=item["description"].strip(),
        status=GameStatus.READY,
        spec=spec,
        spec_version=1,
        params=spec["params"],
        review={"autopilot": reference, "scenario": template_id, "warnings": warnings},
    )
    session.add(game)
    await session.commit()
    return {"id": str(game.id), "title": game.title, "warnings": warnings}
