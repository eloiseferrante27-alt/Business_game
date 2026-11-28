"""Comptes jetables des contrôles Godot : le nettoyage supprime lobbies, parties et comptes jetables, rien d'autre."""

import secrets
import uuid
from collections.abc import Sequence

import pytest
from sqlalchemy import delete, func, select

from gmix import storage
from gmix.db import get_engine, get_sessionmaker
from gmix.db.models import BusinessGame, Lobby, LobbyGroup, LobbyMember, TrainerDocument, User, UserRole
from gmix.settings import get_settings
from gmix.tools import ui_accounts
from gmix.tools.create_user import create_user

pytestmark = pytest.mark.integration


@pytest.fixture(autouse=True)
async def _fresh_pool():
    """Moteur mis en cache : un pool par test, sinon les connexions d'un test servent dans la boucle du suivant."""
    yield
    await get_engine().dispose()


async def _count(model, column, ids: list[uuid.UUID]) -> int:
    async with get_sessionmaker()() as session:
        return await session.scalar(select(func.count()).select_from(model).where(column.in_(ids)))


async def test_cleanup_removes_throwaway_rows_and_keeps_other_accounts() -> None:
    created = await ui_accounts.create("tour")
    assert set(created["env"]) == {"GMIX_TOUR_ADMIN_TOKEN", "GMIX_TOUR_PLAYER_TOKEN"}
    ids = [uuid.UUID(i) for i in created["ids"]]
    admin = ids[0]
    keep = await create_user(f"temoin_{secrets.token_hex(3)}", secrets.token_urlsafe(18), UserRole.ADMIN)
    try:
        async with get_sessionmaker()() as session:  # une partie et un lobby du compte jetable
            game = BusinessGame(domain_slug="supply-chain", title="Test", brief="Test", created_by=admin)
            session.add(game)
            await session.flush()
            join_code = secrets.token_hex(3).upper()
            session.add(Lobby(name="Test", join_code=join_code, trainer_id=admin, business_game_id=game.id))
            await session.commit()
        assert await _count(Lobby, Lobby.trainer_id, ids) == 1  # le décor existe bien avant le nettoyage
        await ui_accounts.cleanup([*ids, keep.id])
        assert await _count(User, User.id, ids) == 0
        assert await _count(Lobby, Lobby.trainer_id, ids) == 0
        assert await _count(BusinessGame, BusinessGame.created_by, ids) == 0
        assert await _count(User, User.id, [keep.id]) == 1  # identifiant sans préfixe jetable : intact
    finally:
        await ui_accounts.cleanup(ids)
        async with get_sessionmaker()() as session:
            await session.execute(delete(User).where(User.id == keep.id))
            await session.commit()


async def _add_game_and_lobby(owner: uuid.UUID, members: Sequence[uuid.UUID] = ()) -> tuple[uuid.UUID, uuid.UUID]:
    async with get_sessionmaker()() as session:
        game = BusinessGame(domain_slug="supply-chain", title="Test", brief="Test", created_by=owner)
        session.add(game)
        await session.flush()
        lobby = Lobby(name="Test", join_code=secrets.token_hex(3).upper(), trainer_id=owner, business_game_id=game.id)
        session.add(lobby)
        await session.flush()
        session.add_all(LobbyMember(lobby_id=lobby.id, user_id=member) for member in members)
        await session.commit()
        return game.id, lobby.id


async def _purge(user_ids: list[uuid.UUID]) -> None:
    """Ménage du test, par identifiants exacts (ne passe pas par le code testé)."""
    async with get_sessionmaker()() as session:
        await session.execute(delete(LobbyGroup).where(LobbyGroup.trainer_id.in_(user_ids)))
        await session.execute(delete(Lobby).where(Lobby.trainer_id.in_(user_ids)))
        await session.execute(delete(BusinessGame).where(BusinessGame.created_by.in_(user_ids)))
        await session.execute(delete(User).where(User.id.in_(user_ids)))
        await session.commit()


async def test_cleanup_only_touches_the_listed_ids() -> None:
    """Un compte au préfixe jetable mais absent de la liste (autre lancement en cours) n'est pas supprimé."""
    created = await ui_accounts.create("tour")
    ids = [uuid.UUID(i) for i in created["ids"]]
    other = await create_user(f"uitour_autre_{secrets.token_hex(3)}", secrets.token_urlsafe(18), UserRole.ADMIN)
    try:
        await _add_game_and_lobby(other.id)
        await ui_accounts.cleanup(ids)
        assert await _count(User, User.id, [other.id]) == 1
        assert await _count(Lobby, Lobby.trainer_id, [other.id]) == 1
        assert await _count(BusinessGame, BusinessGame.created_by, [other.id]) == 1
    finally:
        await _purge([*ids, other.id])


async def test_cleanup_keeps_lobbies_and_games_of_non_throwaway_accounts() -> None:
    """Passer par erreur l'identifiant d'un vrai compte ne doit effacer ni ses lobbies ni ses parties."""
    real = await create_user(f"temoin_{secrets.token_hex(3)}", secrets.token_urlsafe(18), UserRole.TRAINER)
    try:
        game_id, lobby_id = await _add_game_and_lobby(real.id)
        message = await ui_accounts.cleanup([real.id])
        assert message.startswith("0 compte(s), 0 groupe(s), 0 lobby(ies), 0 partie(s)")
        async with get_sessionmaker()() as session:
            assert await session.get(Lobby, lobby_id) is not None
            assert await session.get(BusinessGame, game_id) is not None
        assert await _count(User, User.id, [real.id]) == 1
    finally:
        await _purge([real.id])


async def test_cleanup_prefix_underscore_is_literal() -> None:
    """« uitour_ » ne doit pas s'écrire LIKE 'uitour_%' : le tiret bas jokerait « uitourX… » (autoescape)."""
    lookalike = await create_user(f"uitourX{secrets.token_hex(3)}", secrets.token_urlsafe(18), UserRole.PLAYER)
    try:
        await ui_accounts.cleanup([lookalike.id])
        assert await _count(User, User.id, [lookalike.id]) == 1
    finally:
        await _purge([lookalike.id])


async def test_cleanup_removes_lobby_of_throwaway_account_but_keeps_its_real_member_and_is_idempotent() -> None:
    created = await ui_accounts.create("tour")
    ids = [uuid.UUID(i) for i in created["ids"]]
    member = await create_user(f"temoin_{secrets.token_hex(3)}", secrets.token_urlsafe(18), UserRole.PLAYER)
    try:
        _, lobby_id = await _add_game_and_lobby(ids[0], [member.id])
        await ui_accounts.cleanup(ids)
        async with get_sessionmaker()() as session:
            assert await session.get(Lobby, lobby_id) is None
            assert await session.get(LobbyMember, (lobby_id, member.id)) is None
        assert await _count(User, User.id, [member.id]) == 1
        again = await ui_accounts.cleanup(ids)  # idempotent
        assert again.startswith("0 compte(s), 0 groupe(s), 0 lobby(ies), 0 partie(s)")
    finally:
        await _purge([*ids, member.id])


async def test_cleanup_removes_group_of_throwaway_trainer_with_its_teams() -> None:
    """lobby_groups.trainer_id n'a pas de ON DELETE : le groupe (et ses équipes) part avant le compte formateur."""
    created = await ui_accounts.create("tour")
    ids = [uuid.UUID(i) for i in created["ids"]]
    admin = ids[0]
    async with get_sessionmaker()() as session:
        group = LobbyGroup(name="Groupe test", join_code=secrets.token_hex(4).upper(), trainer_id=admin)
        session.add(group)
        await session.flush()
        session.add_all(
            Lobby(name=f"Equipe {i}", join_code=secrets.token_hex(3).upper(), trainer_id=admin, group_id=group.id)
            for i in range(2)
        )
        await session.commit()
        group_id = group.id
    try:
        message = await ui_accounts.cleanup(ids)
        assert message.startswith("2 compte(s), 1 groupe(s), 0 lobby(ies)")  # les équipes partent par CASCADE du groupe
        assert await _count(LobbyGroup, LobbyGroup.id, [group_id]) == 0
        assert await _count(Lobby, Lobby.trainer_id, ids) == 0
        assert await _count(User, User.id, ids) == 0
    finally:
        await _purge(ids)


async def test_create_rolls_back_when_a_later_account_fails(monkeypatch: pytest.MonkeyPatch) -> None:
    first: list[uuid.UUID] = []
    real_create_user = ui_accounts.create_user

    async def second_account_fails(username: str, password: str, role: UserRole, name: str) -> User:
        if first:
            raise ValueError("compte refusé (test)")
        user = await real_create_user(username, password, role, name)
        first.append(user.id)
        return user

    monkeypatch.setattr(ui_accounts, "create_user", second_account_fails)
    with pytest.raises(ValueError):
        await ui_accounts.create("tour")
    assert await _count(User, User.id, first) == 0  # le premier compte, déjà créé, est retiré


async def _add_document(owner: uuid.UUID) -> str:
    key = f"formateur/{owner}/{secrets.token_hex(4)}.txt"
    async with get_sessionmaker()() as session:
        session.add(
            TrainerDocument(
                owner_id=owner,
                title="Test",
                media_type="text/plain",
                size=4,
                sha256=secrets.token_hex(32),
                object_key=key,
            )
        )
        await session.commit()
    return key


async def test_cleanup_deletes_storage_object_of_throwaway_document(monkeypatch: pytest.MonkeyPatch) -> None:
    """Stockage simulé : l'objet d'un document de compte jetable est effacé, celui d'un compte réel est gardé."""
    created = await ui_accounts.create("tour")
    ids = [uuid.UUID(i) for i in created["ids"]]
    real = await create_user(f"temoin_{secrets.token_hex(3)}", secrets.token_urlsafe(18), UserRole.TRAINER)
    deleted: list[tuple[str, str]] = []

    async def fake_delete(bucket: str, key: str) -> None:
        deleted.append((bucket, key))

    monkeypatch.setattr(storage, "delete_object", fake_delete)
    try:
        key = await _add_document(ids[0])
        real_key = await _add_document(real.id)
        message = await ui_accounts.cleanup(ids)
        assert deleted == [(get_settings().s3_bucket_knowledge, key)]
        assert "1 document(s) (0 objet(s) S3 en échec)" in message
        assert await _count(TrainerDocument, TrainerDocument.owner_id, ids) == 0
        assert real_key not in [k for _, k in deleted]
    finally:
        await _purge([*ids, real.id])


async def test_cleanup_still_deletes_account_when_storage_fails(monkeypatch: pytest.MonkeyPatch) -> None:
    created = await ui_accounts.create("tour")
    ids = [uuid.UUID(i) for i in created["ids"]]

    async def storage_down(bucket: str, key: str) -> None:
        raise OSError("RustFS indisponible (test)")

    monkeypatch.setattr(storage, "delete_object", storage_down)
    try:
        await _add_document(ids[0])
        message = await ui_accounts.cleanup(ids)
        assert "1 objet(s) S3 en échec" in message
        assert await _count(User, User.id, ids) == 0
    finally:
        await _purge(ids)


async def test_flow_scenario_creates_six_players_and_cleanup_removes_them() -> None:
    """Le parcours -Flow joue à 6 : le formateur et les six joueurs sont créés, puis tous supprimés."""
    created = await ui_accounts.create("flow")
    expected = {"GMIX_FLOW_TRAINER_TOKEN", "GMIX_FLOW_PLAYER_TOKEN"}
    expected |= {f"GMIX_FLOW_PLAYER{n}_TOKEN" for n in range(2, 7)}
    assert set(created["env"]) == expected
    ids = [uuid.UUID(i) for i in created["ids"]]
    assert len(ids) == 7
    try:
        assert await _count(User, User.id, ids) == 7
    finally:
        await ui_accounts.cleanup(ids)
    assert await _count(User, User.id, ids) == 0
