"""Pack finance_entreprise (D2) avec les vrais domaines : audit signé, ouvert au formateur. Base Docker."""

import uuid

import pytest
from sqlalchemy import delete

from gmix.api.auth import create_access_token
from gmix.db import get_sessionmaker
from gmix.db.models import User, UserRole
from gmix.game.spec import default_params
from gmix.tools.create_user import create_user

from .test_games_layout import _users

pytestmark = pytest.mark.integration


async def test_finance_pack_is_open_to_trainer_and_403_for_player() -> None:
    body = default_params("finance_entreprise")
    async with _users() as (client, heads, _):
        packs = (await client.get("/api/v1/games/options", headers=heads["trainer"])).json()["packs"]
        pack = {p["id"]: p for p in packs}["finance_entreprise"]
        assert pack["audit"] == "signe" and pack["available"] is True
        answer = await client.post("/api/v1/games", json=body, headers=heads["trainer"])
        assert answer.status_code == 201, answer.text[:200]
        player = await create_user(f"player-{uuid.uuid4().hex[:8]}", "mdp-de-test-1", UserRole.PLAYER)
        try:
            head = {"Authorization": f"Bearer {create_access_token(player)}"}
            assert (await client.post("/api/v1/games", json=body, headers=head)).status_code == 403
        finally:
            async with get_sessionmaker()() as session:
                await session.execute(delete(User).where(User.id == player.id))
                await session.commit()
