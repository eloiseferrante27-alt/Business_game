"""Pack finance_entreprise (D2) avec les vrais domaines : réservé à l'admin tant que `audit: a_signer`. Base Docker."""

import pytest

from gmix.game.spec import default_params

from .test_games_layout import _users

pytestmark = pytest.mark.integration


async def test_finance_pack_is_403_for_trainer_and_needs_force_for_admin() -> None:
    body = default_params("finance_entreprise")
    async with _users() as (client, heads, _):
        trainer = (await client.get("/api/v1/games/options", headers=heads["trainer"])).json()["packs"]
        assert not any(p["id"] == "finance_entreprise" for p in trainer)
        packs = (await client.get("/api/v1/games/options", headers=heads["admin"])).json()["packs"]
        admin = {p["id"]: p for p in packs}
        assert admin["finance_entreprise"]["audit"] == "a_signer" and admin["finance_entreprise"]["available"] is False
        for query in ("", "?force=true"):
            answer = await client.post(f"/api/v1/games{query}", json=body, headers=heads["trainer"])
            assert answer.status_code == 403, answer.text[:200]
        assert (await client.post("/api/v1/games", json=body, headers=heads["admin"])).status_code == 422
