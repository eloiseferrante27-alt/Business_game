"""Business games simulés : génération par paramètres (instantanée, sans modèle ni texte libre), relecture,
import et export de la spec (docs/decisions/0006). Un formateur ne voit que ses business games, l'admin les voit
tous (docs/roles.md)."""

import secrets
import uuid
from datetime import datetime
from typing import Annotated, Any

from fastapi import APIRouter, Body, HTTPException, Request, status
from pydantic import BaseModel, ConfigDict, Field, ValidationError
from sqlalchemy import delete, func, select

from gmix.api.auth import Session, Staff
from gmix.api.deps import publish
from gmix.api.routes.documents import owned_document
from gmix.assets_catalog import load_assets_catalog
from gmix.db.models import (
    BusinessGame,
    DocStatus,
    GameDocument,
    GameStatus,
    GenerationJob,
    JobStatus,
    Lobby,
    LobbyStatus,
    TrainerDocument,
    TrainerDocumentExcerpt,
    User,
    UserRole,
)
from gmix.domains import load_domains
from gmix.game import generation
from gmix.game.engine import GameRuleError
from gmix.game.generation import autopilot_check, generate
from gmix.game.layout import check_placement, pack_coverage, recompile_layout, site_label
from gmix.game.spec import (
    FACTORY_SECTIONS,
    DesignRequest,
    GameParams,
    LayoutEdit,
    RegenerateRequest,
    SimSpec,
    load_pack,
)
from gmix.messaging.envelope import Actor, Envelope
from gmix.messaging.topics import AUDIT, GENERATION_COMMANDS
from gmix.settings import get_settings

router = APIRouter(prefix="/api/v1/games", tags=["business games"])
# [min, max, défaut], comme `limits` d'un pack ; ai/simulation.yaml n'en déclare pas
ATELIER_RANGES = {"weeks": [4, 12, 8], "products": [2, 4, 3]}
ATELIER_INFO = {  # ai/simulation.yaml n'a pas ces clés ; un pack de ai/packs/ les déclare lui-même
    "label": "Atelier de production",
    "description": "Simulation hebdomadaire de chaîne logistique : achats, lignes agrégées, qualité, ventes.",
    "domain": "supply-chain",
    "engine": "weekly",
}
SpecBody = Annotated[dict[str, Any], Body(description="spec complète (gmix.game.spec.SimSpec)")]


class GameSummary(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    title: str
    domain_slug: str
    status: GameStatus
    created_at: datetime


class GameDetail(GameSummary):
    brief: str
    params: dict[str, Any]
    review: dict[str, Any]
    spec_version: int
    spec: dict[str, Any] | None
    document_ids: list[uuid.UUID] = Field(default_factory=list)  # documents du formateur liés (ADR 0013 §5 bis)


async def excerpt_errors(
    session: Session, game_id: uuid.UUID | None, spec: dict[str, Any], published: bool = False
) -> list[str]:
    """Compare chaque passage cité (`spec.trainer_excerpts`) à la base ; à la publication, il doit aussi être validé."""
    linked: set[uuid.UUID] = set()
    if game_id is not None:
        linked = set(await session.scalars(select(GameDocument.document_id).where(GameDocument.game_id == game_id)))
    errors: list[str] = []
    for cited in spec.get("trainer_excerpts") or []:
        doc_id, n = uuid.UUID(cited["document_id"]), int(cited["id"].partition("#")[2])
        if doc_id not in linked:
            errors.append(f"passage {cited['id']} : document non lié à ce jeu")
            continue
        row = await session.get(TrainerDocumentExcerpt, (doc_id, n))
        doc = await session.get(TrainerDocument, doc_id)
        if row is None or doc is None:
            errors.append(f"passage {cited['id']} inconnu")
        elif row.text != cited["text"] or doc.title != cited["title"] or row.page != cited.get("page"):
            errors.append(f"passage {cited['id']} : texte, titre ou page différent du document")
        elif published and not row.validated:
            errors.append(f"passage {cited['id']} non validé par le formateur")
    return errors


async def owned_game(session: Session, game_id: uuid.UUID, user: User) -> BusinessGame:
    game = await session.get(BusinessGame, game_id)
    if game is None or (user.role != UserRole.ADMIN and game.created_by != user.id):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Business game introuvable")
    return game


def _choices(pack: dict[str, Any]) -> dict[str, Any]:
    """Les choix d'un pack (secteurs, modules, agents, caractère, difficulté, aléas), tels que lus par le client."""
    return {
        "themes": [
            {"id": key, "label": t["label"], "description": t["description"],
             "products": [p["name"] for p in t["products"]]}
            for key, t in pack["themes"].items()
        ],
        "modules": [
            {"id": key, "title": m["title"], "description": m["description"]} for key, m in pack["modules"].items()
        ],
        "extra_agents": [
            {"id": key, "title": a["title"], "description": a["description"]}
            for key, a in pack["extra_agents"].items()
        ],
        "tones": [{"id": key, "label": t["label"]} for key, t in pack["agent_tones"].items()],
        "difficulties": [
            {"id": key, "label": d["label"], "detail": d["detail"]} for key, d in pack["difficulties"].items()
        ],
        "events": [{"id": key, "label": e["label"]} for key, e in pack["events_levels"].items()],
    }  # fmt: skip


def _world(pack: dict[str, Any]) -> dict[str, Any]:
    """Schéma du monde avant conception : blocs opérationnels (départements, leur agent et leurs équipements),
    sites du réseau et archétypes de bâtiments. Vide pour un pack sans départements (atelier)."""
    extras = {a.get("department"): {"id": k, "name": a["name"]} for k, a in pack.get("extra_agents", {}).items()}
    blocks = [
        {"id": d["id"], "label": d["label"], "external": bool(d.get("external")), "site": d.get("site"),
         "agent": {k: d["agent"][k] for k in ("name", "job")} if d.get("agent") else None,
         "extra_agent": extras.get(d["id"]),
         "elements": [e["label"] for e in d.get("elements", [])]}
        for d in pack.get("departments", [])
    ]  # fmt: skip
    sites = [
        {"id": k, "label": site_label(k, s), "kind": s["kind"], "distances": s["distances"], "default": s["default"]}
        for k, s in pack.get("network", {}).get("sites", {}).items()
    ]
    archetypes = [{"id": k, "label": a["label"]} for k, a in pack.get("building_archetypes", {}).items()]
    classes = {k: c["label"] for k, c in pack.get("network", {}).get("distance_classes", {}).items()}
    ambiances = [{"id": k, "label": a["label"], "palette": a.get("palette", "reference")}
                 for k, a in pack.get("ambiances", {}).items()]  # fmt: skip
    return {"blocks": blocks, "sites": sites, "archetypes": archetypes, "distance_classes": classes,
            "ambiances": ambiances}  # fmt: skip


def _pack_ids() -> list[str]:
    return sorted(p.stem for p in (get_settings().gmix_ai_dir / "packs").glob("*.yaml"))


def _is_factory(pack_id: str) -> bool:
    try:
        return load_pack(pack_id).get("engine") == "factory"
    except (ValueError, OSError):  # pack inconnu : _uncovered donnera le 422
        return False


def _pack_audit(pack_id: str) -> str | None:
    """`audit` du domaine du pack (ai/domains.yaml) : `a_signer`, `signe` ou None (domaine antérieur)."""
    slug = load_pack(pack_id).get("domain", ATELIER_INFO["domain"])
    return next((d.audit for d in load_domains() if d.slug == slug), None)


def _pack_entry(pack_id: str) -> dict[str, Any]:
    pack = load_pack(pack_id)
    entry = ATELIER_INFO | {k: pack[k] for k in ATELIER_INFO if k in pack}
    cover = pack_coverage(pack_id, load_assets_catalog())
    audit = _pack_audit(pack_id)
    return {"id": pack_id, **entry, "params": pack.get("params", []), **_choices(pack),
            "limits": pack.get("limits", ATELIER_RANGES), "world": _world(pack), "audit": audit,
            "coverage": cover, "available": cover["ratio"] >= 1.0 and audit != "a_signer"}  # fmt: skip


@router.get("/options")
async def generation_options(actor: Staff) -> dict[str, Any]:
    """Choix proposés au formateur pour générer un business game : clés de premier niveau = pack « atelier »
    (ai/simulation.yaml, inchangé) ; `packs` liste tous les packs (ai/packs/*.yaml), `limits` au format `ranges`.
    Pack dont le domaine est `a_signer` : `available: false` ; absent de la liste du formateur, listé pour l'admin."""
    packs = ["atelier", *_pack_ids()]
    entries = [_pack_entry(p) for p in packs]
    if actor.role != UserRole.ADMIN:
        entries = [e for e in entries if e["audit"] != "a_signer"]
    return _choices(load_pack("atelier")) | {"ranges": ATELIER_RANGES, "packs": entries}


@router.post("", status_code=status.HTTP_201_CREATED)
async def create_game(
    params: GameParams, actor: Staff, session: Session, request: Request, force: bool = False
) -> GameDetail:
    """Génère le business game à partir des seuls paramètres (pack et options compris), puis le vérifie par une
    partie en pilote automatique. Pack dont les assets manquent : 422, sauf `force=true` pour l'admin (audité)."""
    missing = _uncovered(params.pack, actor, force)
    spec = _generate(params)
    game = BusinessGame(domain_slug=spec["meta"]["domain"], created_by=actor.id)
    session.add(game)
    await _store(session, request, game, spec, actor, "game.generated")
    await _audit_forced(request, actor, game, missing)
    return await get_game(game.id, actor, session)


def _generate(params: GameParams) -> dict[str, Any]:
    try:
        return generate(params)
    except GameRuleError as exc:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, str(exc)) from None


def _uncovered(pack_id: str, actor: User, force: bool) -> list[str]:
    """Assets manquants du pack ; lève 422 si le pack n'est pas couvert, sauf admin avec `force`. Domaine `a_signer` :
    403 au formateur, 422 à l'admin sans `force` ; avec `force` la raison s'ajoute à `missing` (audit `game.forced`)."""
    try:
        missing = pack_coverage(pack_id, load_assets_catalog())["missing"]
        unsigned = _pack_audit(pack_id) == "a_signer"
    except ValueError as exc:  # pack inconnu
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, str(exc)) from None
    if unsigned and actor.role != UserRole.ADMIN:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Pack réservé à l'administrateur jusqu'à son audit")
    if unsigned:
        missing = [*missing, "audit a_signer"]
    if missing and not (force and actor.role == UserRole.ADMIN):
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            {"message": f"Le pack « {pack_id} » n'est pas couvert par les assets ou pas audité", "missing": missing},
        )
    return missing


async def _audit_forced(request: Request, actor: User, game: BusinessGame, missing: list[str]) -> None:
    if missing:
        payload = {"game_id": str(game.id), "forced": True, "missing": missing}
        actor_info = Actor(user_id=actor.id, role=actor.role.value)
        await publish(request, AUDIT, Envelope(type="game.forced", source="api", actor=actor_info, payload=payload))


@router.get("")
async def list_games(actor: Staff, session: Session) -> list[GameSummary]:
    query = select(BusinessGame).where(BusinessGame.status != GameStatus.ARCHIVED)
    if actor.role != UserRole.ADMIN:
        query = query.where(BusinessGame.created_by == actor.id)
    return [
        GameSummary.model_validate(g) for g in await session.scalars(query.order_by(BusinessGame.created_at.desc()))
    ]


@router.post("/designs", status_code=status.HTTP_202_ACCEPTED)
async def create_design(
    body: DesignRequest, actor: Staff, session: Session, request: Request, force: bool = False
) -> dict[str, str]:
    """Demande de conception par l'IA (annexe 0013 §5 ter), packs du moteur factory. Le jeu passe en `generating` ;
    le worker le fait passer en `draft` (succès ou repli déterministe) ou `failed`. `packs` = les packs que l'étape 1
    peut choisir : `[pack]` si `domain` est imposé, sinon `pack` puis les autres packs factory permis à l'acteur."""
    if not _is_factory(body.pack):
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            {"message": "La conception par l'IA concerne les packs du moteur factory", "missing": []},
        )
    missing = _uncovered(body.pack, actor, force)
    packs = [body.pack]
    for other in () if body.domain else _pack_ids():
        if other != body.pack and _is_factory(other):
            try:
                _uncovered(other, actor, force)
            except HTTPException:  # non couvert, finance avant D3 pour un formateur : pas proposé à l'étape 1
                continue
            packs.append(other)
    active = await session.scalar(
        select(GenerationJob.id)
        .where(GenerationJob.requested_by == actor.id, GenerationJob.status.in_([JobStatus.QUEUED, JobStatus.RUNNING]))
        .limit(1)
    )
    if active:
        raise HTTPException(status.HTTP_409_CONFLICT, "Une conception est déjà en cours")
    for doc_id in body.document_ids:
        if (await owned_document(session, doc_id, actor)).status != DocStatus.INGESTED:
            raise HTTPException(status.HTTP_409_CONFLICT, "Document pas encore indexé")
    seed = body.seed if body.seed is not None else secrets.randbelow(2**31)
    game = BusinessGame(
        domain_slug=load_pack(body.pack).get("domain", ATELIER_INFO["domain"]), created_by=actor.id,
        title=f"Conception en cours : {body.brief[:60]}", brief=body.brief, status=GameStatus.GENERATING,
        params=body.model_dump(mode="json"),
    )  # fmt: skip
    session.add(game)
    await session.flush()
    session.add_all(GameDocument(game_id=game.id, document_id=d) for d in body.document_ids)
    plan = {"sections": list(FACTORY_SECTIONS), "seed": seed, "note": None, "packs": packs}
    job = GenerationJob(business_game_id=game.id, kind="design", requested_by=actor.id, request=plan)
    session.add(job)
    await session.commit()
    envelope = Envelope(
        type="generation.requested", source="api", correlation_id=game.id, client_id=str(actor.id),
        actor=Actor(user_id=actor.id, role=actor.role.value),
        payload={"job_id": str(job.id), "game_id": str(game.id), **plan},
    )  # fmt: skip
    try:
        await publish(request, GENERATION_COMMANDS, envelope, required=True)
    except HTTPException:  # rien n'est gardé si la demande ne part pas
        await session.execute(delete(GenerationJob).where(GenerationJob.id == job.id))
        await session.execute(delete(BusinessGame).where(BusinessGame.id == game.id))
        await session.commit()
        raise
    audit = {"game_id": str(game.id), "job_id": str(job.id), "seed": seed}
    await publish(
        request, AUDIT, Envelope(type="game.design_requested", source="api", actor=envelope.actor, payload=audit)
    )
    await _audit_forced(request, actor, game, missing)
    return {"game_id": str(game.id), "job_id": str(job.id)}


@router.get("/{game_id}/job")
async def get_job(game_id: uuid.UUID, actor: Staff, session: Session) -> dict[str, Any]:
    """Dernier job du jeu, avec sa place dans la file (jobs `queued` plus anciens)."""
    await owned_game(session, game_id, actor)
    job = await session.scalar(
        select(GenerationJob)
        .where(GenerationJob.business_game_id == game_id)
        .order_by(GenerationJob.created_at.desc())
        .limit(1)
    )
    if job is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Aucune conception pour ce business game")
    ahead = await session.scalar(
        select(func.count()).where(GenerationJob.status == JobStatus.QUEUED, GenerationJob.created_at < job.created_at)
    )
    return {
        "id": str(job.id), "kind": job.kind, "status": job.status, "stage": job.stage, "progress": job.progress,
        "error": job.error, "usage": job.usage, "queue_position": ahead or 0,
        "created_at": job.created_at, "updated_at": job.updated_at,
    }  # fmt: skip


@router.get("/{game_id}")
async def get_game(game_id: uuid.UUID, actor: Staff, session: Session) -> GameDetail:
    detail = GameDetail.model_validate(await owned_game(session, game_id, actor))
    detail.document_ids = list(
        await session.scalars(select(GameDocument.document_id).where(GameDocument.game_id == game_id))
    )
    return detail


async def _check_excerpts(session: Session, game_id: uuid.UUID | None, spec: dict[str, Any]) -> None:
    if errors := await excerpt_errors(session, game_id, spec):
        raise _plan_error(errors, "Passages du formateur refusés", status.HTTP_422_UNPROCESSABLE_CONTENT)


@router.post("/import", status_code=status.HTTP_201_CREATED)
async def import_game(actor: Staff, session: Session, request: Request, spec: SpecBody) -> GameDetail:
    """Crée un business game depuis une spec JSON (export d'un collègue, spec retouchée hors ligne)."""
    valid = _validated(spec)
    await _check_excerpts(session, None, valid)  # aucun lien : un import qui cite un passage est refusé
    game = BusinessGame(domain_slug=valid["meta"]["domain"], created_by=actor.id)
    session.add(game)
    await _store(session, request, game, valid, actor, "game.imported", GameStatus.DRAFT)
    return await get_game(game.id, actor, session)


@router.put("/{game_id}/spec")
async def update_spec(
    game_id: uuid.UUID, actor: Staff, session: Session, request: Request, spec: SpecBody
) -> GameDetail:
    """Spec retouchée par le formateur (les lobbies déjà créés gardent leur copie)."""
    game = await owned_game(session, game_id, actor)
    valid = _validated(spec)
    await _check_excerpts(session, game.id, valid)
    await _store(session, request, game, valid, actor, "game.spec_saved", GameStatus.DRAFT)
    return await get_game(game_id, actor, session)


def _validated(spec: dict[str, Any]) -> dict[str, Any]:
    try:
        return SimSpec.model_validate(spec).model_dump(mode="json")
    except ValidationError as exc:
        errors = [f"{'/'.join(map(str, e['loc']))} : {e['msg']}" for e in exc.errors()[:20]]
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, {"message": "Spec invalide", "errors": errors}
        ) from None


async def _store(
    session: Session,
    request: Request,
    game: BusinessGame,
    spec: dict[str, Any],
    actor: User,
    event_type: str,
    status: GameStatus = GameStatus.READY,
    review_extra: dict[str, Any] | None = None,
) -> None:
    meta = spec["meta"]
    modules = ", ".join(m["title"].lower() for m in spec["modules"])
    old_review = game.review or {}
    game.spec, game.title, game.status = spec, meta["title"][:200], status
    if "attempts" not in old_review:  # le brief d'un jeu conçu par l'IA est celui du formateur (ADR 0012 §1)
        game.brief = f"{meta['theme_label']} · {meta['difficulty_label']} · {meta['weeks']} semaines · {modules}"
    game.params = spec["params"]
    game.spec_version = (game.spec_version or 0) + 1  # None sur un objet pas encore inséré
    game.review = old_review | {"autopilot": autopilot_check(spec), "unsourced": generation.unsourced(spec),
                                "edited_by": str(actor.id)} | (review_extra or {})  # fmt: skip
    await session.commit()
    payload = {"game_id": str(game.id), "spec_version": game.spec_version, "seed": spec["seed"]}
    actor_info = Actor(user_id=actor.id, role=actor.role.value)
    await publish(request, AUDIT, Envelope(type=event_type, source="api", actor=actor_info, payload=payload))


# --- éditeur de grille et paramètres (ADR 0009, point 8) ; `ready` = publié ------------------------------------


class LayoutBody(BaseModel):
    layout_edits: list[LayoutEdit] = Field(max_length=200)


async def _editable(session: Session, game_id: uuid.UUID, actor: User) -> BusinessGame:
    """Business game du formateur, modifiable : ni en génération, ni joué par un lobby en cours (409)."""
    game = await owned_game(session, game_id, actor)
    if game.status == GameStatus.GENERATING:
        raise HTTPException(status.HTTP_409_CONFLICT, "Le business game est en cours de génération")
    running = await session.scalar(
        select(Lobby.id).where(Lobby.business_game_id == game.id, Lobby.status == LobbyStatus.RUNNING).limit(1)
    )
    if running:
        raise HTTPException(status.HTTP_409_CONFLICT, "Un lobby de ce business game est en cours de partie")
    return game


def _with_edits(spec: dict[str, Any], edits: list[dict[str, Any]]) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Spec dont le plan est recalculé puis retouché ; retourne aussi les retouches refusées par `apply_edits`."""
    return recompile_layout(spec, load_pack(spec["meta"]["pack"]), edits)


def _plan_error(errors: list[str], message: str, code: int) -> HTTPException:
    return HTTPException(code, {"message": message, "errors": errors})


@router.put("/{game_id}/layout")
async def update_layout(
    game_id: uuid.UUID, body: LayoutBody, actor: Staff, session: Session, request: Request
) -> GameDetail:
    """Enregistre la liste entière des retouches (idempotent). 422 avec les raisons si une retouche est refusée ou
    si le plan viole une règle du pack ; la partie repasse en `draft`."""
    game = await _editable(session, game_id, actor)
    if not game.spec or not game.spec.get("departments"):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Ce business game n'a pas de plan modifiable")
    edits = [e.model_dump(mode="json") for e in body.layout_edits]
    spec, rejected = _with_edits(game.spec, edits)
    if rejected:
        reasons = [f"retouche {r['index'] + 1} : {r['message']}" for r in rejected]
        raise _plan_error(reasons, "Retouches refusées", status.HTTP_422_UNPROCESSABLE_CONTENT)
    spec = _validated(spec)
    if errors := check_placement(spec, load_pack(spec["meta"]["pack"])):
        raise _plan_error(errors, "Plan non conforme aux règles du pack", status.HTTP_422_UNPROCESSABLE_CONTENT)
    await _store(session, request, game, spec, actor, "game.layout_saved", GameStatus.DRAFT)
    return await get_game(game_id, actor, session)


@router.put("/{game_id}/params")
async def update_params(
    game_id: uuid.UUID, params: GameParams, actor: Staff, session: Session, request: Request, force: bool = False
) -> GameDetail:
    """Refait la génération avec la même graine et rejoue les retouches de plan (celles qui ne tiennent plus sont
    retirées et listées dans `review.dropped`) ; la partie repasse en `draft`."""
    game = await _editable(session, game_id, actor)
    missing = _uncovered(params.pack, actor, force)
    old = game.spec or {}
    spec = _generate(params.model_copy(update={"seed": old.get("seed", params.seed)}))
    dropped: list[dict[str, Any]] = []
    if old.get("layout_edits") and spec.get("departments"):
        spec, dropped = _with_edits(spec, old["layout_edits"])
        gone = {r["index"] for r in dropped}
        spec["layout_edits"] = [e for i, e in enumerate(old["layout_edits"]) if i not in gone]
    if old.get("design"):  # passages cités, personnages, objectifs et titre conçus survivent au nouveau calcul
        from gmix.game.design_pipeline import carry_over  # noqa: PLC0415  (écrit en parallèle : T9.2a)

        spec, _warnings = carry_over(old, spec, load_pack(spec["meta"]["pack"]))
    await _store(session, request, game, spec, actor, "game.params_saved", GameStatus.DRAFT, {"dropped": dropped})
    await _audit_forced(request, actor, game, missing)
    return await get_game(game_id, actor, session)


@router.post("/{game_id}/publish")
async def publish_game(game_id: uuid.UUID, actor: Staff, session: Session, request: Request) -> GameDetail:
    """Refait les contrôles (spec, règles de placement) puis publie (`ready`) ; 409 si un contrôle échoue."""
    game = await _editable(session, game_id, actor)
    if game.spec is None:
        raise HTTPException(status.HTTP_409_CONFLICT, "Business game sans spec")
    try:
        spec = _validated(game.spec)
    except HTTPException as exc:
        raise _plan_error(exc.detail["errors"], "Spec invalide", status.HTTP_409_CONFLICT) from None
    if spec.get("departments") and (errors := check_placement(spec, load_pack(spec["meta"]["pack"]))):
        raise _plan_error(errors, "Plan non conforme aux règles du pack", status.HTTP_409_CONFLICT)
    if errors := await excerpt_errors(session, game.id, spec, published=True):
        raise _plan_error(errors, "Passages du formateur à valider", status.HTTP_409_CONFLICT)
    for cited in spec.get("trainer_excerpts") or []:
        cited["validated"] = True  # contrôlé ci-dessus contre la base
    await _store(session, request, game, spec, actor, "game.published")
    return await get_game(game_id, actor, session)


@router.post("/{game_id}/design/regenerate", status_code=status.HTTP_202_ACCEPTED)
async def regenerate_design(
    game_id: uuid.UUID, body: RegenerateRequest, actor: Staff, session: Session, request: Request
) -> dict[str, str]:
    """Régénère une section d'un jeu conçu par l'IA (ADR 0012 §1). Le jeu passe en `generating`, puis le worker le
    repasse en `draft` : il faut le republier. Suivi par `GET /{id}` (statut) et `GET /{id}/job` (progression)."""
    game = await _editable(session, game_id, actor)
    if "attempts" not in (game.review or {}):
        raise HTTPException(status.HTTP_409_CONFLICT, "Ce jeu n'a pas été conçu par l'IA : modifiez ses paramètres")
    active = await session.scalar(
        select(GenerationJob.id)
        .where(
            (GenerationJob.requested_by == actor.id) | (GenerationJob.business_game_id == game.id),
            GenerationJob.status.in_([JobStatus.QUEUED, JobStatus.RUNNING]),
        )
        .limit(1)
    )
    if active:
        raise HTTPException(status.HTTP_409_CONFLICT, "Une conception est déjà en cours")
    pack_id = game.spec["meta"]["pack"]
    if body.section == "monde" and (load_pack(pack_id).get("limits", {}).get("buildings") or [1, 1])[1] <= 1:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Ce pack n'a qu'un bâtiment")
    seed = body.seed if body.seed is not None else secrets.randbelow(2**31)
    plan = {"sections": [body.section], "seed": seed, "note": body.note, "packs": [pack_id]}
    previous = game.status
    job = GenerationJob(
        business_game_id=game.id, kind=f"regenerate_{body.section}", requested_by=actor.id, request=plan
    )
    session.add(job)
    game.status = GameStatus.GENERATING
    await session.commit()
    envelope = Envelope(
        type="generation.requested", source="api", correlation_id=game.id, client_id=str(actor.id),
        actor=Actor(user_id=actor.id, role=actor.role.value),
        payload={"job_id": str(job.id), "game_id": str(game.id), **plan},
    )  # fmt: skip
    try:
        await publish(request, GENERATION_COMMANDS, envelope, required=True)
    except HTTPException:  # la demande ne part pas : le jeu reprend son état
        await session.execute(delete(GenerationJob).where(GenerationJob.id == job.id))
        game.status = previous
        await session.commit()
        raise
    audit = {"game_id": str(game.id), "job_id": str(job.id), "seed": seed, "section": body.section}
    await publish(
        request, AUDIT, Envelope(type="game.design_requested", source="api", actor=envelope.actor, payload=audit)
    )
    return {"job_id": str(job.id)}
