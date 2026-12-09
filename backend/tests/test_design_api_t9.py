"""API de la tranche T9 : régénération de la section `monde`, packs proposés à la conception, `carry_over` à la
modification des paramètres, page des passages cités. Base Docker requise ; Kafka et la couverture d'assets simulés."""

import uuid
from typing import Any

import pytest
from sqlalchemy import update

from gmix.db import get_sessionmaker
from gmix.db.models import BusinessGame, GameStatus, GenerationJob, JobStatus, TrainerDocumentExcerpt
from gmix.game.spec import default_params, load_pack

from .test_design_pipeline import with_excerpt
from .test_games_documents import _document, _game, _link, _spec
from .test_games_layout import _users
from .test_games_regenerate import _designed, _url, sent  # noqa: F401  (fixture)
from .test_lobbies_round import _world
from .test_spec_contract import usine_pack  # noqa: F401
from .test_t9_contract import designed

pytestmark = pytest.mark.integration
GAMES = "/api/v1/games"


async def test_regenerate_monde_needs_a_pack_with_several_buildings(
    sent: list[tuple[str, Any]],  # noqa: F811
    monkeypatch: pytest.MonkeyPatch,  # noqa: F811
) -> None:
    async with _world() as w:
        gid, head = await _designed(w), w.heads["trainer"]
        refused = await w.client.post(_url(gid), json={"section": "monde"}, headers=head)  # atelier : 1 bâtiment
        assert refused.status_code == 422 and refused.json()["detail"] == "Ce pack n'a qu'un bâtiment"
        assert all(t != "gmix.generation.commands" for t, _ in sent)
        real = load_pack
        monkeypatch.setattr(
            "gmix.api.routes.games.load_pack", lambda p: {**real(p), "limits": {"buildings": [1, 3, 1]}}
        )
        ok = await w.client.post(_url(gid), json={"section": "monde"}, headers=head)
        assert ok.status_code == 202, ok.text
        event = next(e for t, e in sent if t == "gmix.generation.commands")
        assert event.payload["sections"] == ["monde"]


async def test_design_packs_admin_with_force_includes_finance_trainer_does_not(
    sent: list[tuple[str, Any]],  # noqa: F811
    monkeypatch: pytest.MonkeyPatch,  # noqa: F811
) -> None:
    monkeypatch.setattr("gmix.api.routes.games.pack_coverage", lambda *_a: {"missing": []})
    body = {"pack": "usine", "brief": "Former des étudiants au goulot et à la maintenance préventive.", "seed": 3}
    async with _users() as (client, heads, _):

        async def packs(who: str, query: str) -> list[str]:
            sent.clear()
            answer = await client.post(f"{GAMES}/designs{query}", json=body, headers=heads[who])
            assert answer.status_code == 202, answer.text
            async with get_sessionmaker()() as session:  # un seul job actif par compte
                await session.execute(update(GenerationJob).values(status=JobStatus.SUCCEEDED))
                await session.commit()
            return next(e for t, e in sent if t == "gmix.generation.commands").payload["packs"]

        assert await packs("trainer", "") == ["usine"]
        assert await packs("admin", "") == ["usine"]  # finance : audit a_signer, 422 sans force
        assert await packs("admin", "?force=true") == ["usine", "finance_entreprise"]


async def test_params_carry_over_keeps_excerpts_cast_and_objectives(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr("gmix.api.routes.games.pack_coverage", lambda *_a: {"missing": []})
    old = with_excerpt(designed())
    params = default_params("usine") | {"seed": 3, "company_name": "Autre Société"}
    async with _users() as (client, heads, _):
        head = heads["trainer"]
        created = await client.post(GAMES, json=default_params("usine") | {"seed": 3}, headers=head)
        assert created.status_code == 201, created.text
        gid = created.json()["id"]
        async with get_sessionmaker()() as session:
            row = await session.get(BusinessGame, uuid.UUID(gid))
            assert row is not None
            row.spec, row.status = old, GameStatus.DRAFT
            await session.commit()
        put = await client.put(f"{GAMES}/{gid}/params", json=params, headers=head)
        assert put.status_code == 200, put.text
        spec = put.json()["spec"]
        assert spec["trainer_excerpts"] == old["trainer_excerpts"] and spec["trainer_excerpts"][0]["page"] == 4
        assert spec["design"]["cast"] == old["design"]["cast"]
        assert spec["design"]["objectives"] == old["design"]["objectives"]


@pytest.mark.usefixtures("usine_pack")
async def test_cited_excerpt_with_another_page_is_refused(monkeypatch: pytest.MonkeyPatch) -> None:
    from .test_documents_api import _env

    async with _env(monkeypatch) as env:
        doc = await _document(env.ids["trainer"])
        game, head = await _game(env), env.heads["trainer"]
        await _link(game, doc)
        url = f"{GAMES}/{game}/spec"
        refused = await env.client.put(url, json=_spec(doc, page=3), headers=head)  # base : page absente
        assert refused.status_code == 422 and "page" in refused.json()["detail"]["errors"][0]
        async with get_sessionmaker()() as session:
            row = await session.get(TrainerDocumentExcerpt, (doc, 1))
            assert row is not None
            row.page = 3
            await session.commit()
        assert (await env.client.put(url, json=_spec(doc, page=3), headers=head)).status_code == 200
        assert (await env.client.put(url, json=_spec(doc, page=4), headers=head)).status_code == 422
