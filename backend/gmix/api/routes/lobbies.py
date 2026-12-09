"""Lobbies : création par le formateur, entrée des joueurs par code, actions par module, semaines simulées,
dialogues avec les agents PNJ (mémorisés) et débrief.

L'état de partie vit dans lobbies.state. Chaque action relit le lobby sous verrou de ligne (SELECT … FOR UPDATE),
applique gmix.game.engine puis diffuse l'état public au lobby (Kafka gmix.game.events -> relais WebSocket).
"""

import asyncio
import secrets
import uuid
from collections.abc import Callable
from typing import Annotated, Any, Literal

import httpx
from fastapi import APIRouter, HTTPException, Path, Request, status
from pydantic import BaseModel, Field
from sqlalchemy import func, select, update

from gmix.api.auth import CurrentUser, Session, Staff, create_presence_ticket
from gmix.api.deps import LLM, publish
from gmix.api.routes.games import owned_game
from gmix.api.ws import WebSocketHub
from gmix.db.models import (
    BusinessGame,
    GameStatus,
    Lobby,
    LobbyGroup,
    LobbyMember,
    LobbyStatus,
    LobbyTimeline,
    NpcMemory,
    User,
    UserRole,
)
from gmix.game import engine
from gmix.game.engine import GameRuleError
from gmix.game.npc import MEMORY_TURNS, agent_reply
from gmix.game.spec import Timeline
from gmix.llm.ollama import OllamaError
from gmix.llm.service import ModelUnavailable
from gmix.messaging.envelope import Actor, Envelope
from gmix.messaging.topics import AUDIT, GAME_EVENTS, NPC_TRANSCRIPTS

router = APIRouter(prefix="/api/v1/lobbies", tags=["lobbies"])
CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # sans 0/O ni 1/I : le code se dicte à l'oral


class LobbyCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    business_game_id: uuid.UUID
    advance_mode: Literal["auto", "manual"] = "auto"  # rangé dans lobbies.settings (annexe 0010 §1)


class ReadyBody(BaseModel):
    ready: bool
    absent: Literal["ignore", "wait"] | None = None  # bulletin sur les joueurs déconnectés


class PauseBody(BaseModel):
    paused: bool


class AdvanceBody(BaseModel):
    ignore_absent: bool = False


class EventBody(BaseModel):
    event_id: str = Field(min_length=1, max_length=64)


class JoinRequest(BaseModel):
    code: str = Field(min_length=4, max_length=12)


class RoleChoice(BaseModel):
    game_role: str = Field(min_length=1, max_length=64)


class ActionRequest(BaseModel):
    module: str = Field(min_length=1, max_length=40)
    action: str = Field(min_length=1, max_length=40)
    values: dict[str, str | int] = Field(default_factory=dict, max_length=10)


class TalkRequest(BaseModel):
    message: str = Field(min_length=1, max_length=300)


def _manages(user: User, lobby: Lobby) -> bool:
    return user.role == UserRole.ADMIN or lobby.trainer_id == user.id


async def _access(
    session: Session, lobby_id: uuid.UUID, user: User, *, lock: bool = False
) -> tuple[Lobby, LobbyMember | None]:
    """Lobby visible par ses membres, son formateur et l'admin ; 404 pour les autres (pas d'énumération)."""
    query = select(Lobby).where(Lobby.id == lobby_id)
    lobby = await session.scalar(query.with_for_update() if lock else query)
    member = await session.get(LobbyMember, (lobby_id, user.id)) if lobby else None
    if lobby is None or (member is None and not _manages(user, lobby)):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Lobby introuvable")
    if (lobby.spec or {}).get("kind") != "simulation":  # créé avant l'ADR 0006 (migration 5b1d2e7a9c40)
        raise HTTPException(status.HTTP_410_GONE, "Partie créée avec l'ancien modèle de jeu : elle n'est plus jouable")
    return lobby, member


def _require_manager(user: User, lobby: Lobby) -> None:
    if not _manages(user, lobby):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Seul le formateur du lobby pilote la partie")


def _apply(rule: Callable[..., Any], *args: Any, **kwargs: Any) -> Any:
    try:
        return rule(*args, **kwargs)
    except GameRuleError as exc:
        raise HTTPException(status.HTTP_409_CONFLICT, str(exc)) from None


async def _members(session: Session, lobby_id: uuid.UUID) -> list[dict[str, Any]]:
    rows = await session.execute(
        select(LobbyMember, User.display_name)
        .join(User, User.id == LobbyMember.user_id)
        .where(LobbyMember.lobby_id == lobby_id)
        .order_by(LobbyMember.joined_at)
    )
    return [{"user_id": str(m.user_id), "display_name": name, "game_role": m.game_role} for m, name in rows]


def _seats(lobby: Lobby, members: list[dict[str, Any]]) -> int:
    """Joueurs hors formateur : suivis jusqu'au lancement, puis figés dans settings["seats"] (ADR 0013, U1)."""
    frozen = (lobby.settings or {}).get("seats")
    return frozen if frozen is not None else sum(m["user_id"] != str(lobby.trainer_id) for m in members)


def _roles_view(lobby: Lobby, members: list[dict[str, Any]]) -> dict[str, Any]:
    players = _seats(lobby, members)
    plan = engine.role_plan(lobby.spec, players)
    owners = engine.action_owners(lobby.spec, plan if lobby.spec.get("role_plans") else None)
    return {"seats": {"players": players, "roles": plan, "owners": owners}}


async def _members_event(session: Session, lobby: Lobby) -> dict[str, Any]:
    members = await _members(session, lobby.id)
    return {"members": members} | _roles_view(lobby, members)


def _round(lobby: Lobby, members: list[dict[str, Any]], hub: WebSocketHub) -> dict[str, Any]:
    """Avancée de la semaine : qui est prêt, qui est connecté, vote sur les absents (annexe 0010 §1). Pure : tout
    se recalcule de lobbies.settings, des membres et du hub, donc une avance remet appel et vote à zéro."""
    settings = lobby.settings or {}
    week = lobby.state.get("week")
    saved = settings.get("ready") or {}
    current = saved if saved.get("week") == week else {}
    expected = [m["user_id"] for m in members if m["game_role"]]
    watching = hub.watchers(str(lobby.id))
    connected = [u for u in expected if u in watching]
    absent = [u for u in expected if u not in watching]
    ready = [u for u in current.get("users", []) if u in expected]
    ballots = {u: c for u, c in current.get("ballots", {}).items() if u in connected}
    auto, paused = settings.get("advance_mode", "auto") == "auto", bool(settings.get("paused"))
    is_open = (
        lobby.state.get("status") == "running" and auto and not paused and bool(connected)
        and set(connected) <= set(ready) and any(u not in ready for u in absent)
    )  # fmt: skip
    voters, ignore = len(connected), sum(c == "ignore" for c in ballots.values())
    wait = sum(c == "wait" for c in ballots.values())
    decision = None
    if is_open:  # majorité stricte pour ignorer ; l'égalité vaut « attendre »
        decision = "ignore" if ignore * 2 > voters else "wait" if wait and wait * 2 >= voters else None
    return {
        "advance_mode": "auto" if auto else "manual", "paused": paused, "week": week,
        "ready": ready, "expected": expected, "ready_count": len(ready), "expected_count": len(expected),
        "connected": connected, "absent": absent,
        "vote": {"open": is_open, "voters": voters, "ignore": ignore, "wait": wait, "ballots": ballots,
                 "decision": decision},
    }  # fmt: skip


async def _view(
    session: Session, lobby: Lobby, user: User, member: LobbyMember | None, request: Request
) -> dict[str, Any]:
    """Vue complète d'un lobby : spec (une simulation n'a pas de réponse cachée) et état public."""
    manager = _manages(user, lobby)
    members = await _members(session, lobby.id)
    return {
        "id": str(lobby.id),
        "name": lobby.name,
        "status": lobby.status,
        "join_code": lobby.join_code if manager else None,
        "is_manager": manager,
        "group_id": str(lobby.group_id) if lobby.group_id else None,
        "my_role": member.game_role if member else None,
        "members": members,
        **_roles_view(lobby, members),
        "round": _round(lobby, members, request.app.state.hub),
        "spec": lobby.spec,
        "kpi_meta": engine.kpi_meta(lobby.spec),  # KPI-01 : une définition par indicateur
        "state": engine.public_state(lobby.spec, lobby.state),
    }


async def _broadcast(request: Request, lobby: Lobby, user: User, event_type: str, payload: dict[str, Any]) -> None:
    event = Envelope(
        type=event_type,
        source="api",
        lobby_id=lobby.id,
        actor=Actor(user_id=user.id, role=user.role.value),
        payload=payload,
    )
    await publish(request, GAME_EVENTS, event)


async def _broadcast_state(request: Request, lobby: Lobby, user: User, action: dict[str, Any]) -> dict[str, Any]:
    state = engine.public_state(lobby.spec, lobby.state)
    await _broadcast(
        request,
        lobby,
        user,
        "lobby.state",
        {"lobby_status": lobby.status, "state": state, "action": action | {"by": user.display_name}},
    )
    return state


def sync_status(lobby: Lobby, request: Request) -> None:
    """Statut du lobby aligné sur le moteur (MOD-02), seule règle pour toutes les routes : partie finie -> lobby
    fermé et serveur de présence arrêté ; nouvelle tentative guidée -> lobby rouvert."""
    if lobby.state.get("status") == "finished" and lobby.status != LobbyStatus.CLOSED:
        lobby.status = LobbyStatus.CLOSED
        request.app.state.game_servers.stop(str(lobby.id))
    elif lobby.state.get("status") == "running" and lobby.status == LobbyStatus.CLOSED:
        lobby.status = LobbyStatus.RUNNING


async def ready_game(session: Session, game_id: uuid.UUID, actor: User) -> BusinessGame:
    game = await owned_game(session, game_id, actor)
    if game.status != GameStatus.READY or game.spec is None:
        raise HTTPException(status.HTTP_409_CONFLICT, "Ce business game n'est pas prêt")
    return game


async def new_code(session: Session, column: Any) -> str:
    """Code d'accès libre dans `column` (Lobby.join_code ou LobbyGroup.join_code)."""
    for _ in range(5):
        code = "".join(secrets.choice(CODE_ALPHABET) for _ in range(6))
        if not await session.scalar(select(column).where(column == code)):
            break
    return code


async def new_lobby(
    session: Session, game: BusinessGame, actor: User, name: str, advance_mode: str, group_id: uuid.UUID | None = None
) -> Lobby:
    """Lobby prêt sur la spec figée du jeu, ajouté à la session (le commit revient à l'appelant)."""
    lobby = Lobby(
        name=name,
        join_code=await new_code(session, Lobby.join_code),
        trainer_id=actor.id,
        business_game_id=game.id,
        group_id=group_id,
        status=LobbyStatus.READY,
        spec=game.spec,
        state=engine.initial_state(game.spec),
        settings={"advance_mode": advance_mode},
    )
    session.add(lobby)
    await session.flush()  # le code suivant voit celui-ci
    return lobby


async def audit_created(request: Request, actor: User, lobby: Lobby, game: BusinessGame) -> None:
    audit = {"lobby_id": str(lobby.id), "game_id": str(game.id), "spec_version": game.spec_version}
    await publish(
        request, AUDIT, Envelope(type="lobby.created", source="api", actor=Actor(user_id=actor.id), payload=audit)
    )


async def other_team(session: Session, lobby: Lobby, user: User) -> uuid.UUID | None:
    """Équipe du même groupe que tient déjà `user` (un joueur, une équipe par groupe, ADR 0011). Verrouille la ligne
    du groupe : deux entrées simultanées dans deux équipes passent l'une après l'autre (ordre : lobby, puis groupe)."""
    if lobby.group_id is None:
        return None
    await session.scalar(select(LobbyGroup.id).where(LobbyGroup.id == lobby.group_id).with_for_update())
    return await session.scalar(
        select(Lobby.id)
        .join(LobbyMember, LobbyMember.lobby_id == Lobby.id)
        .where(Lobby.group_id == lobby.group_id, Lobby.id != lobby.id, LobbyMember.user_id == user.id)
    )


async def join(session: Session, lobby: Lobby, user: User, request: Request) -> LobbyMember:
    """Entrée d'un compte dans un lobby verrouillé (idempotente) ; 404 si fermé, 409 si complet ou autre équipe."""
    if lobby.status not in (LobbyStatus.READY, LobbyStatus.RUNNING):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Code inconnu ou partie terminée")
    member = await session.get(LobbyMember, (lobby.id, user.id))
    if member is None:
        if await other_team(session, lobby, user):
            raise HTTPException(status.HTTP_409_CONFLICT, "Vous êtes déjà dans une autre équipe de ce groupe")
        count = await session.scalar(select(func.count()).where(LobbyMember.lobby_id == lobby.id))
        if count >= lobby.spec["meta"]["players"]["max"]:
            raise HTTPException(status.HTTP_409_CONFLICT, "Lobby complet")
        member = LobbyMember(lobby_id=lobby.id, user_id=user.id)
        if lobby.state["status"] == "waiting" and user.id != lobby.trainer_id:
            before = await session.scalar(
                select(func.count()).where(LobbyMember.lobby_id == lobby.id, LobbyMember.user_id != lobby.trainer_id)
            )
            if engine.role_plan(lobby.spec, before) != engine.role_plan(
                lobby.spec, before + 1
            ):  # plan changé : à refaire
                await session.execute(
                    update(LobbyMember).where(LobbyMember.lobby_id == lobby.id).values(game_role=None)
                )
        session.add(member)
        await session.commit()
        await _broadcast(request, lobby, user, "lobby.members", await _members_event(session, lobby))
    return member


@router.post("", status_code=status.HTTP_201_CREATED)
async def create_lobby(body: LobbyCreate, actor: Staff, session: Session, request: Request) -> dict[str, Any]:
    game = await ready_game(session, body.business_game_id, actor)
    lobby = await new_lobby(session, game, actor, body.name, body.advance_mode)
    await session.commit()
    await audit_created(request, actor, lobby, game)
    return await _view(session, lobby, actor, None, request)


@router.get("")
async def list_lobbies(user: CurrentUser, session: Session) -> list[dict[str, Any]]:
    """Formateur : ses lobbies ; joueur : ceux qu'il a rejoints ; admin : tous."""
    query = select(Lobby).order_by(Lobby.created_at.desc()).limit(100)
    if user.role == UserRole.TRAINER:
        query = query.where(Lobby.trainer_id == user.id)
    elif user.role == UserRole.PLAYER:
        query = query.join(LobbyMember, LobbyMember.lobby_id == Lobby.id).where(LobbyMember.user_id == user.id)
    return [
        {
            "id": str(lobby.id),
            "name": lobby.name,
            "status": lobby.status,
            "game_title": (lobby.spec or {}).get("meta", {}).get("title"),
            "join_code": lobby.join_code if _manages(user, lobby) else None,
            "week": lobby.state.get("week"),
            "weeks": (lobby.spec or {}).get("meta", {}).get("weeks"),
            "game_status": lobby.state.get("status"),
        }
        for lobby in await session.scalars(query)
    ]


@router.post("/join")
async def join_lobby(body: JoinRequest, user: CurrentUser, session: Session, request: Request) -> dict[str, Any]:
    code = body.code.strip().upper()
    lobby = await session.scalar(select(Lobby).where(Lobby.join_code == code).with_for_update())
    if lobby is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Code inconnu ou partie terminée")
    member = await join(session, lobby, user, request)
    return await _view(session, lobby, user, member, request)


@router.post("/{lobby_id}/leave", status_code=status.HTTP_204_NO_CONTENT)
async def leave_lobby(lobby_id: uuid.UUID, user: CurrentUser, session: Session, request: Request) -> None:
    """Un membre se retire lui-même, avant le lancement seulement (ADR 0013, annexe §3 ter, reste de T7)."""
    lobby, member = await _access(session, lobby_id, user, lock=True)
    if member is None:
        raise HTTPException(status.HTTP_409_CONFLICT, "Vous n'êtes pas dans ce lobby")
    if lobby.state["status"] != "waiting":
        raise HTTPException(status.HTTP_409_CONFLICT, "La partie est lancée : vous ne pouvez plus quitter le lobby")
    if user.id != lobby.trainer_id:
        before = await session.scalar(
            select(func.count()).where(LobbyMember.lobby_id == lobby.id, LobbyMember.user_id != lobby.trainer_id)
        )
        if engine.role_plan(lobby.spec, before) != engine.role_plan(lobby.spec, before - 1):  # plan changé : à refaire
            await session.execute(update(LobbyMember).where(LobbyMember.lobby_id == lobby.id).values(game_role=None))
    await session.delete(member)
    await session.commit()
    # le hub ne contrôle l'appartenance qu'à l'abonnement : on ferme celui du partant
    request.app.state.hub.unsubscribe(str(user.id), str(lobby.id))
    await _broadcast(request, lobby, user, "lobby.members", await _members_event(session, lobby))


@router.get("/{lobby_id}")
async def get_lobby(lobby_id: uuid.UUID, user: CurrentUser, session: Session, request: Request) -> dict[str, Any]:
    lobby, member = await _access(session, lobby_id, user)
    return await _view(session, lobby, user, member, request)


@router.put("/{lobby_id}/role")
async def choose_role(
    lobby_id: uuid.UUID, body: RoleChoice, user: CurrentUser, session: Session, request: Request
) -> dict[str, Any]:
    lobby, member = await _access(session, lobby_id, user, lock=True)
    if member is None:
        raise HTTPException(status.HTTP_409_CONFLICT, "Rejoignez le lobby avant de choisir un rôle")
    if body.game_role not in {r["id"] for r in lobby.spec["roles"]}:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Rôle inconnu dans ce business game")
    members = await _members(session, lobby.id)
    seats = _seats(lobby, members)
    plan = engine.role_plan(lobby.spec, seats)
    if body.game_role not in plan:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, f"Ce rôle n'est pas proposé à {seats} joueurs")
    if member.game_role and lobby.state["status"] != "waiting":
        raise HTTPException(status.HTTP_409_CONFLICT, "Le rôle ne change plus une fois la partie lancée")
    taken = {m["game_role"] for m in members if m["game_role"] and m["user_id"] != str(user.id)}
    if body.game_role in taken and any(r not in taken for r in plan):  # un rôle libre avant un doublon
        raise HTTPException(status.HTTP_409_CONFLICT, "Ce rôle est déjà pris : un rôle du plan est encore libre")
    member.game_role = body.game_role
    await session.commit()
    await _broadcast(request, lobby, user, "lobby.members", await _members_event(session, lobby))
    return await _view(session, lobby, user, member, request)


@router.post("/{lobby_id}/start")
async def start_game(lobby_id: uuid.UUID, user: Staff, session: Session, request: Request) -> dict[str, Any]:
    lobby, _ = await _access(session, lobby_id, user, lock=True)
    _require_manager(user, lobby)
    lobby.state = _apply(engine.start, lobby.spec, lobby.state)
    lobby.status = LobbyStatus.RUNNING
    players = [m for m in await _members(session, lobby.id) if m["user_id"] != str(lobby.trainer_id)]
    seats = engine.assign_seats(
        engine.role_plan(lobby.spec, len(players)), [(m["user_id"], m["game_role"]) for m in players]
    )
    for uid, role in seats.items():
        await session.execute(
            update(LobbyMember)
            .where(LobbyMember.lobby_id == lobby.id, LobbyMember.user_id == uuid.UUID(uid))
            .values(game_role=role)
        )
    lobby.settings = (lobby.settings or {}) | {"seats": len(players)}
    await session.commit()
    await _broadcast(request, lobby, user, "lobby.members", await _members_event(session, lobby))
    return {"state": await _broadcast_state(request, lobby, user, {"type": "start"})}


async def _audit(request: Request, user: User, lobby: Lobby, event_type: str, **extra: Any) -> None:
    actor = Actor(user_id=user.id, role=user.role.value)
    payload = {"lobby_id": str(lobby.id)} | extra
    await publish(request, AUDIT, Envelope(type=event_type, source="api", actor=actor, payload=payload))


async def _advance(
    request: Request, session: Session, lobby: Lobby, user: User, members: list[dict[str, Any]],
    rnd: dict[str, Any], ignored: set[str], *, auto: bool,
) -> dict[str, Any]:  # fmt: skip
    """Seule porte d'avance (forçage et fin d'appel) : simule la semaine, range la chronologie, ferme la partie
    si c'est la dernière. Les rôles des absents ignorés passent en pilote automatique (`held_roles`)."""
    held = {m["game_role"] for m in members if m["game_role"] and m["user_id"] not in ignored}
    lost = {m["game_role"] for m in members if m["game_role"] and m["user_id"] in ignored} - held
    week = lobby.state["week"]
    state = _apply(engine.advance, lobby.spec, lobby.state, held_roles=held)
    # La chronologie (pack usine) est trop lourde pour lobbies.state et pour lobby.state : table à part (ADR 0007)
    timeline = state["last"].pop("timeline", None)
    lobby.state = state
    if timeline is not None:
        session.add(LobbyTimeline(lobby_id=lobby.id, week=week, timeline=timeline))
    sync_status(lobby, request)
    await session.commit()
    action = {"type": "advance", "auto": auto, "ready": f"{rnd['ready_count']}/{rnd['expected_count']}",
              "ignored": sorted(lost)}  # fmt: skip
    return await _broadcast_state(request, lobby, user, action)


@router.post("/{lobby_id}/advance")
async def advance_week(
    lobby_id: uuid.UUID, user: Staff, session: Session, request: Request, body: AdvanceBody | None = None
) -> dict[str, Any]:
    """Forçage du formateur : simule la semaine en cours (livraisons, production, demande, coûts) et ouvre la
    suivante, en pause, en mode manuel et contre le vote. `ignore_absent` met les absents en pilote automatique."""
    lobby, _ = await _access(session, lobby_id, user, lock=True)
    _require_manager(user, lobby)
    members = await _members(session, lobby.id)
    rnd = _round(lobby, members, request.app.state.hub)
    ignored = set(rnd["absent"]) if body and body.ignore_absent else set()
    state = await _advance(request, session, lobby, user, members, rnd, ignored, auto=False)
    await _audit(request, user, lobby, "lobby.advanced", week=rnd["week"], ignore_absent=bool(ignored))
    return {"state": state}


@router.post("/{lobby_id}/ready")
async def set_ready(
    lobby_id: uuid.UUID, body: ReadyBody, user: CurrentUser, session: Session, request: Request
) -> dict[str, Any]:
    """« Prêt » du joueur pour la semaine, et son bulletin sur les absents. En mode auto, la semaine avance dans
    la même transaction quand tous les attendus sont prêts ou que la majorité des connectés vote « ignorer »."""
    lobby, member = await _access(session, lobby_id, user, lock=True)
    if lobby.state["status"] != "running":
        raise HTTPException(status.HTTP_409_CONFLICT, "La partie n'est pas en cours")
    if engine.guided(lobby.spec):
        raise HTTPException(status.HTTP_409_CONFLICT, "Mode guidé : aucune semaine à simuler")
    if member is None or not member.game_role:
        raise HTTPException(status.HTTP_409_CONFLICT, "Choisissez un rôle")
    if body.absent and not body.ready:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Un bulletin suppose d'être prêt")
    hub: WebSocketHub = request.app.state.hub
    members = await _members(session, lobby.id)
    me, week = str(user.id), lobby.state["week"]
    before = _round(lobby, members, hub)
    users = [u for u in before["ready"] if u != me] + ([me] if body.ready else [])
    ballots = {u: c for u, c in before["vote"]["ballots"].items() if u != me}
    lobby.settings = (lobby.settings or {}) | {"ready": {"week": week, "users": users, "ballots": ballots}}
    rnd = _round(lobby, members, hub)
    if body.absent:
        if not rnd["vote"]["open"] or me not in rnd["connected"]:
            raise HTTPException(status.HTTP_409_CONFLICT, "Aucun vote sur les absents n'est ouvert")
        ballots[me] = body.absent
        lobby.settings = (lobby.settings or {}) | {"ready": {"week": week, "users": users, "ballots": ballots}}
        rnd = _round(lobby, members, hub)
    everyone = bool(rnd["expected"]) and set(rnd["expected"]) <= set(rnd["ready"])
    go = rnd["advance_mode"] == "auto" and not rnd["paused"] and (everyone or rnd["vote"]["decision"] == "ignore")
    if go:
        ignored = set(rnd["absent"]) if rnd["vote"]["decision"] == "ignore" else set()
        state = await _advance(request, session, lobby, user, members, rnd, ignored, auto=True)
        return {"round": _round(lobby, members, hub), "state": state}
    await session.commit()
    await _broadcast(request, lobby, user, "lobby.round", {"round": rnd})
    return {"round": rnd, "state": engine.public_state(lobby.spec, lobby.state)}


@router.post("/{lobby_id}/pause")
async def set_pause(
    lobby_id: uuid.UUID, body: PauseBody, user: Staff, session: Session, request: Request
) -> dict[str, Any]:
    lobby, _ = await _access(session, lobby_id, user, lock=True)
    _require_manager(user, lobby)
    if lobby.state["status"] != "running":
        raise HTTPException(status.HTTP_409_CONFLICT, "La partie n'est pas en cours")
    lobby.settings = (lobby.settings or {}) | {"paused": body.paused}
    await session.commit()
    rnd = _round(lobby, await _members(session, lobby.id), request.app.state.hub)
    await _broadcast(request, lobby, user, "lobby.round", {"round": rnd})
    await _audit(request, user, lobby, "lobby.paused", paused=body.paused)
    return {"round": rnd}


@router.post("/{lobby_id}/event")
async def force_event(
    lobby_id: uuid.UUID, body: EventBody, user: Staff, session: Session, request: Request
) -> dict[str, Any]:
    """Aléa du formateur : remplace celui qui est annoncé et s'applique à la prochaine avance."""
    lobby, _ = await _access(session, lobby_id, user, lock=True)
    _require_manager(user, lobby)
    if lobby.state["status"] != "running":
        raise HTTPException(status.HTTP_409_CONFLICT, "La partie n'est pas en cours")
    if body.event_id not in {e["id"] for e in lobby.spec["events"]}:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Aléa inconnu dans ce business game")
    lobby.state = _apply(engine.force_event, lobby.spec, lobby.state, body.event_id, user.display_name)
    await session.commit()
    await _audit(request, user, lobby, "lobby.event_forced", event_id=body.event_id)
    action = {"type": "event", "event_id": body.event_id}
    return {"state": await _broadcast_state(request, lobby, user, action)}


@router.get("/{lobby_id}/weeks/{week}/timeline", response_model=Timeline)
async def get_timeline(
    lobby_id: uuid.UUID, week: Annotated[int, Path(ge=1, le=32767)], user: CurrentUser, session: Session
) -> Any:
    """Chronologie du tour `week` (pack usine), rejouée par le client. Même visibilité que le lobby ; 404 aussi
    pour un tour pas encore simulé ou d'un pack sans chronologie."""
    lobby, _ = await _access(session, lobby_id, user)
    row = await session.get(LobbyTimeline, (lobby.id, week))
    if row is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Tour non simulé")
    return row.timeline


@router.post("/{lobby_id}/actions")
async def module_action(
    lobby_id: uuid.UUID, body: ActionRequest, user: CurrentUser, session: Session, request: Request
) -> dict[str, Any]:
    """Action d'un module (commande, plan, entretien…). Chaque action appartient à un rôle du plan du lobby (409
    sinon) ; le formateur et l'admin agissent partout."""
    lobby, member = await _access(session, lobby_id, user, lock=True)
    seats = _seats(lobby, await _members(session, lobby.id))
    plan = engine.role_plan(lobby.spec, seats) if lobby.spec.get("role_plans") else None
    actor = {"user_id": str(user.id), "name": user.display_name, "role": member.game_role if member else None}
    lobby.state, summary = _apply(
        engine.act, lobby.spec, lobby.state, body.module, body.action, body.values,
        actor=actor, manager=_manages(user, lobby), plan=plan,
    )  # fmt: skip
    sync_status(lobby, request)
    await session.commit()
    action = {"type": "action", "module": body.module, "summary": summary}
    return {"state": await _broadcast_state(request, lobby, user, action), "summary": summary}


@router.post("/{lobby_id}/npcs/{npc_id}/talk")
async def talk_to_agent(
    lobby_id: uuid.UUID, npc_id: str, body: TalkRequest, user: CurrentUser, session: Session, request: Request, llm: LLM
) -> dict[str, Any]:
    """Réplique d'un agent : ses informations essentielles de la semaine, son caractère et la mémoire des
    derniers échanges du lobby avec lui. L'échange est enregistré (npc_memories) sauf si le moteur de dialogue le
    juge douteux (`remember` faux : injection, hors-sujet) : il ne doit pas être rejoué aux autres joueurs."""
    lobby, _ = await _access(session, lobby_id, user)
    if not (lobby.spec.get("learning") or {}).get("npc_dialogue", True):
        detail = "Dialogues IA désactivés dans ce scénario : consultez les documents"
        raise HTTPException(status.HTTP_409_CONFLICT, detail)
    agent = next((a for a in lobby.spec["agents"] if a["id"] == npc_id), None)
    if agent is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Agent introuvable")
    rows = await session.scalars(
        select(NpcMemory)
        .where(NpcMemory.lobby_id == lobby.id, NpcMemory.npc_id == npc_id)
        .order_by(NpcMemory.id.desc())
        .limit(MEMORY_TURNS)
    )
    memory = [{"speaker": m.speaker, "message": m.message, "reply": m.reply} for m in reversed(list(rows))]
    view = engine.public_state(lobby.spec, lobby.state)
    try:
        result = await agent_reply(
            llm, session, spec=lobby.spec, view=view, agent=agent, message=body.message,
            speaker=user.display_name, memory=memory,
        )  # fmt: skip
    except (ModelUnavailable, OllamaError, httpx.HTTPError) as exc:
        detail = f"{agent['name']} ne répond pas : IA indisponible ({exc})"
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, detail) from exc
    remember = result.pop("remember")  # décision serveur : le client ne la voit pas
    guard = result.pop("guard", None)  # motif interne du garde-fou : journal seulement (absent si injection)
    if remember:
        session.add(
            NpcMemory(lobby_id=lobby.id, npc_id=npc_id, user_id=user.id, speaker=user.display_name,
                      message=body.message, reply=result["reply"], week=view["week"])
        )  # fmt: skip
        await session.commit()
    transcript = {"npc_id": npc_id, "message": body.message, "remember": remember, "guard": guard} | result
    envelope = Envelope(
        type="npc.exchange", source="api", lobby_id=lobby.id, actor=Actor(user_id=user.id), payload=transcript
    )
    await publish(request, NPC_TRANSCRIPTS, envelope)
    return result


@router.get("/{lobby_id}/npcs/{npc_id}/memory")
async def agent_memory(lobby_id: uuid.UUID, npc_id: str, user: CurrentUser, session: Session) -> list[dict[str, Any]]:
    """Vos échanges passés avec cet agent dans ce lobby (le fil du dialogue survit à la déconnexion)."""
    lobby, _ = await _access(session, lobby_id, user)
    rows = await session.scalars(
        select(NpcMemory)
        .where(NpcMemory.lobby_id == lobby.id, NpcMemory.npc_id == npc_id, NpcMemory.user_id == user.id)
        .order_by(NpcMemory.id.desc())
        .limit(30)
    )
    return [{"message": m.message, "reply": m.reply, "week": m.week} for m in reversed(list(rows))]


@router.post("/{lobby_id}/presence")
async def presence_ticket(lobby_id: uuid.UUID, user: CurrentUser, session: Session, request: Request) -> dict[str, Any]:
    """Accès au serveur de partie Godot du lobby (positions des joueurs, ADR 0005), lancé à la demande.
    Le client se connecte à l'hôte de l'API sur `port` et présente `ticket` (valable 60 s)."""
    lobby, member = await _access(session, lobby_id, user)
    if lobby.status == LobbyStatus.CLOSED:
        raise HTTPException(status.HTTP_409_CONFLICT, "Partie terminée")
    servers = request.app.state.game_servers
    if not servers.available():
        detail = "Serveur de partie indisponible (GODOT_CONSOLE_EXE absent du .env) : partie sans présence"
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, detail)
    port = servers.ensure(str(lobby.id))
    return {"port": port, "ticket": create_presence_ticket(user, lobby.id, member.game_role if member else None)}


@router.get("/{lobby_id}/debrief")
async def get_debrief(lobby_id: uuid.UUID, user: CurrentUser, session: Session) -> dict[str, Any]:
    lobby, _ = await _access(session, lobby_id, user)
    if not _manages(user, lobby) and lobby.state["status"] != "finished":
        raise HTTPException(status.HTTP_409_CONFLICT, "Le débrief s'ouvre à la fin de la partie")
    report = await asyncio.to_thread(engine.debrief, lobby.spec, lobby.state)  # rejoue le pilote : CPU, hors boucle
    if lobby.spec.get("learning"):
        from gmix.api.routes.learning import objective_debrief  # import tardif : learning importe ce module

        report["objectives"] = await objective_debrief(session, lobby, user)
    return report
