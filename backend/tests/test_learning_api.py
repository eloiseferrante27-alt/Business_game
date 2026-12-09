"""Parcours HTTP de la couche pédagogique (cahier G-MIX v1.0) sur la base Docker : tranche L2 (mission -> commande
réelle -> preuve -> lecture et appréciation du formateur -> débrief), révisions et idempotence (REC-11), confidentialité
(REC-12), feuilles (REC-10), crises (REC-05 à REC-07), groupe isolé (FOR), mode guidé (REC-14, REC-16)."""

import json
from typing import Any

import httpx
import pytest
from sqlalchemy import delete

from gmix.db import get_sessionmaker
from gmix.db.models import LobbyGroup
from gmix.game.learning import template_spec
from tests.test_lobbies_round import World, _world

PILOT, _ = template_spec("tenir_service")
GUIDED, _ = template_spec("modulia")


async def _game(w: World, spec: dict[str, Any]) -> str:
    imported = await w.client.post("/api/v1/games/import", json=spec, headers=w.heads["trainer"])
    assert imported.status_code == 201, imported.text
    game_id = imported.json()["id"]
    published = await w.client.post(f"/api/v1/games/{game_id}/publish", headers=w.heads["trainer"])
    assert published.status_code == 200, published.text
    return game_id


async def _lobby(w: World, spec: dict[str, Any], roles: dict[str, str]) -> str:
    game_id = await _game(w, spec)
    lobby = (
        await w.client.post(
            "/api/v1/lobbies", json={"name": "L", "business_game_id": game_id}, headers=w.heads["trainer"]
        )
    ).json()
    url = f"/api/v1/lobbies/{lobby['id']}"
    for name in roles:  # tous entrés d'abord : le plan de rôles dépend du nombre de joueurs
        await w.client.post("/api/v1/lobbies/join", json={"code": lobby["join_code"]}, headers=w.heads[name])
    for name, role in roles.items():
        assert (await w.client.put(f"{url}/role", json={"game_role": role}, headers=w.heads[name])).status_code == 200
    assert (await w.client.post(f"{url}/start", headers=w.heads["trainer"])).status_code == 200
    return url


def _evidence(key: str, **over: Any) -> dict[str, Any]:
    return {
        "objective_id": "o_app",
        "mission_id": "m_app",
        "diagnostic": "Stock sous le point de commande.",
        "justification": "Couverture insuffisante avant la perturbation annoncée.",
        "idempotency_key": key,
    } | over


@pytest.mark.integration
async def test_l2_mission_decision_evidence_and_trainer_review() -> None:
    async with _world() as w:
        url = await _lobby(w, PILOT, {"a": "responsable_flux", "b": "responsable_atelier"})
        heads, client = w.heads, w.client
        learn = (await client.get(f"{url}/learning", headers=heads["a"])).json()
        mission = next(m for m in learn["missions"] if m["id"] == "m_app")
        assert mission["status"] == "a_decouvrir" and "commander_mp" in mission["action_ids"]
        assert {s["path"] for s in mission["sources"]} >= {"factory.stocks.mp", "offers"}
        offer = PILOT["offers"][0]["id"]
        denied = await client.post(
            f"{url}/actions",
            headers=heads["b"],
            json={"module": "pilotage", "action": "commander_mp", "values": {"offer": offer, "pallets": 4}},
        )
        assert (
            denied.status_code == 409 and "revient au rôle" in denied.json()["detail"]
        )  # REC-03 : rôle habilité nommé
        done = await client.post(
            f"{url}/actions",
            headers=heads["a"],
            json={"module": "pilotage", "action": "commander_mp", "values": {"offer": offer, "pallets": 4}},
        )
        assert done.status_code == 200, done.text
        state = done.json()["state"]
        assert {m["id"]: m["status"] for m in state["learning"]["missions"]}["m_app"] == "en_travail"
        entry = next(e for e in reversed(state["log"]) if e.get("action") == "commander_mp")
        ref = {k: entry[k] for k in ("week", "action", "summary")}  # copie d'une entrée du journal public
        first = await client.post(
            f"{url}/evidence", headers=heads["a"], json=_evidence("k-premier-depot", action_refs=[ref])
        )
        assert first.status_code == 201, first.text
        ev = first.json()
        assert (
            ev["role_id"] == "responsable_flux" and ev["week"] == 1 and ev["action_refs"][0]["action"] == "commander_mp"
        )
        replay = await client.post(
            f"{url}/evidence", headers=heads["a"], json=_evidence("k-premier-depot", action_refs=[ref])
        )
        assert replay.status_code == 201 and replay.json()["id"] == ev["id"] and replay.json()["replayed"]  # REC-11
        clash = await client.post(
            f"{url}/evidence", headers=heads["a"], json=_evidence("k-premier-depot", diagnostic="Autre")
        )
        assert clash.status_code == 409
        fix = await client.post(
            f"{url}/evidence",
            headers=heads["a"],
            json=_evidence("k-correction-1", parent_id=ev["id"], expected_revision=1, diagnostic="Corrigé."),
        )
        assert fix.status_code == 201 and fix.json()["revision"] == 2
        stale = await client.post(
            f"{url}/evidence",
            headers=heads["a"],
            json=_evidence("k-correction-2", parent_id=ev["id"], expected_revision=1),
        )
        assert stale.status_code == 409  # révision périmée
        moved = await client.post(
            f"{url}/evidence",
            headers=heads["a"],
            json=_evidence(
                "k-correction-3",
                parent_id=fix.json()["id"],
                expected_revision=2,
                objective_id="o_goulot",
                mission_id="m_goulot",
            ),
        )
        assert moved.status_code == 422  # une correction garde objectif et mission
        bad = await client.post(
            f"{url}/evidence", headers=heads["a"], json=_evidence("k-mauvaise-ref", action_refs=[ref | {"week": 5}])
        )
        assert bad.status_code == 422
        # Le formateur lit les deux révisions ; le coéquipier ne voit pas une preuve non partagée.
        trainer_view = (await client.get(f"{url}/evidence", headers=heads["trainer"])).json()["items"]
        assert [e["revision"] for e in trainer_view] == [1, 2]
        assert (await client.get(f"{url}/evidence", headers=heads["b"])).json()["items"] == []
        # Appréciation privée, puis publiée : jamais dans l'état public.
        secret = "Commentaire confidentiel du formateur"
        put = await client.put(
            f"{url}/evaluations/{fix.json()['id']}",
            headers=heads["trainer"],
            json={"diagnostic": 2, "analyse": 1, "comment": secret, "published": False},
        )
        assert put.status_code == 200 and put.json()["decision"] is None  # « non évalué » n'est pas 0
        assert (
            await client.put(f"{url}/evaluations/{fix.json()['id']}", headers=heads["a"], json={})
        ).status_code == 403
        mine = (await client.get(f"{url}/evidence", headers=heads["a"])).json()["items"]
        assert all("evaluation" not in e for e in mine)  # non publiée : invisible pour l'auteur
        stale_eval = await client.put(
            f"{url}/evaluations/{fix.json()['id']}",
            headers=heads["trainer"],
            json={"comment": secret, "published": True, "expected_revision": 0},
        )
        assert stale_eval.status_code == 409
        published = await client.put(
            f"{url}/evaluations/{fix.json()['id']}",
            headers=heads["trainer"],
            json={"diagnostic": 2, "comment": secret, "published": True, "expected_revision": 1},
        )
        assert published.status_code == 200
        mine = (await client.get(f"{url}/evidence", headers=heads["a"])).json()["items"]
        assert next(e for e in mine if e["revision"] == 2)["evaluation"]["comment"] == secret
        for name in ("a", "b"):  # REC-12 : ni GET lobby ni vue d'apprentissage ne portent l'appréciation
            for path in ("", "/learning"):
                assert secret not in (await client.get(f"{url}{path}", headers=heads[name])).text
        lobby = (await client.get(url, headers=heads["a"])).json()
        assert {m["id"]: m["status"] for m in lobby["state"]["learning"]["missions"]}["m_app"] == "evaluee"
        debrief = (await client.get(f"{url}/debrief", headers=heads["trainer"])).json()
        section = next(s for s in debrief["objectives"] if s["objective"]["id"] == "o_app")
        assert len(section["evidence"]) == 2 and section["decisions"] and section["question"]
        csv_export = await client.get(f"{url}/debrief/export?fmt=csv", headers=heads["trainer"])
        assert csv_export.status_code == 200 and "Corrigé." in csv_export.text
        assert (await client.get(f"{url}/debrief/export", headers=heads["a"])).status_code == 403
        await client.post(
            f"{url}/evidence",
            headers=heads["a"],
            json=_evidence("k-formule-csv", diagnostic='=HYPERLINK("http://x.invalid")'),
        )
        exported = (await client.get(f"{url}/debrief/export?fmt=csv", headers=heads["trainer"])).text
        assert "'=HYPERLINK" in exported and ";=HYPERLINK" not in exported  # cellule rendue inerte


@pytest.mark.integration
async def test_worksheets_persist_with_revisions_and_privacy() -> None:
    async with _world() as w:
        url = await _lobby(w, PILOT, {"a": "responsable_usine"})
        cells = [["Stock", "=B2*2"], ["10", "5"]]
        saved = await w.client.put(
            f"{url}/worksheets/m_app-1",
            headers=w.heads["a"],
            json={"cells": cells, "mission_id": "m_app", "idempotency_key": "sheet-0001"},
        )
        assert saved.status_code == 200 and saved.json()["revision"] == 1
        again = await w.client.put(
            f"{url}/worksheets/m_app-1",
            headers=w.heads["a"],
            json={"cells": cells, "mission_id": "m_app", "idempotency_key": "sheet-0001"},
        )
        assert again.json()["revision"] == 1  # même clé : aucune nouvelle révision
        other = await w.client.put(
            f"{url}/worksheets/m_app-1",
            headers=w.heads["a"],
            json={"cells": [["autre"]], "idempotency_key": "sheet-0001"},
        )
        assert other.status_code == 409  # même clé, autre contenu
        stale = await w.client.put(
            f"{url}/worksheets/m_app-1",
            headers=w.heads["a"],
            json={"cells": [["x"]], "expected_revision": 0, "idempotency_key": "sheet-0002"},
        )
        assert stale.status_code == 409
        big = await w.client.put(
            f"{url}/worksheets/m_app-2",
            headers=w.heads["a"],
            json={"cells": [["1"]] * 201, "idempotency_key": "sheet-0003"},
        )
        assert big.status_code == 422  # refus explicite, pas de troncature muette
        back = (await w.client.get(f"{url}/worksheets/m_app-1", headers=w.heads["a"])).json()
        assert back["cells"] == cells  # formules conservées telles quelles (« reconnexion »)
        assert (await w.client.get(f"{url}/worksheets/m_app-1", headers=w.heads["trainer"])).status_code == 404


@pytest.mark.integration
async def test_crisis_ack_rights_and_group_isolation() -> None:
    async with _world() as w:
        game_id = await _game(w, PILOT)
        created = await w.client.post(
            "/api/v1/groups",
            headers=w.heads["trainer"],
            json={"name": "Séance", "business_game_id": game_id, "teams": 2},
        )
        assert created.status_code == 201, created.text
        group = created.json()
        try:
            t1, t2 = (t["lobby_id"] for t in group["teams"])
            for name, team in (("a", t1), ("b", t2)):
                await w.client.post(
                    "/api/v1/groups/join", headers=w.heads[name], json={"code": group["join_code"], "lobby_id": team}
                )
            for team in (t1, t2):
                assert (
                    await w.client.post(f"/api/v1/lobbies/{team}/start", headers=w.heads["trainer"])
                ).status_code == 200
            u1, u2 = f"/api/v1/lobbies/{t1}", f"/api/v1/lobbies/{t2}"
            assert (await w.client.post(f"{u1}/advance", headers=w.heads["trainer"])).status_code == 200
            crisis = (await w.client.get(f"{u1}/learning", headers=w.heads["a"])).json()["crises"]
            assert [(c["template_id"], c["effective_week"]) for c in crisis] == [("retard_transport", 2)]  # REC-05
            assert (await w.client.get(f"{u2}/learning", headers=w.heads["b"])).json()["crises"] == []
            cid = crisis[0]["id"]
            for _ in range(3):  # REC-06
                assert len((await w.client.get(f"{u1}/learning", headers=w.heads["a"])).json()["crises"]) == 1
            ack = {"note": "Je surveille les arrivées", "idempotency_key": "ack-00001"}
            assert (await w.client.post(f"{u1}/crises/{cid}/ack", headers=w.heads["b"], json=ack)).status_code == 404
            first = await w.client.post(f"{u1}/crises/{cid}/ack", headers=w.heads["a"], json=ack)
            assert first.status_code == 200 and first.json()["created"]
            assert (await w.client.post(f"{u1}/crises/{cid}/ack", headers=w.heads["a"], json=ack)).json()[
                "created"
            ] is False
            status = (await w.client.get(f"{u1}/learning", headers=w.heads["a"])).json()["crises"][0]["status"]
            assert status == "en_traitement"  # REC-07 : prise en charge, pas résolution
            board = await w.client.get(f"/api/v1/groups/{group['id']}/dashboard", headers=w.heads["trainer"])
            assert board.status_code == 200
            rows = {r["lobby_id"]: r for r in board.json()["teams"]}
            assert rows[t1]["progress"] == "semaine 2/6" and rows[t2]["progress"] == "semaine 1/6"
            assert rows[t1]["kpis"] is not None and rows[t2]["kpis"] is None  # non mesuré avant la 1re semaine
            assert rows[t2]["history"] == []
            source = (await w.client.get(u1, headers=w.heads["trainer"])).json()["state"]["history"]
            assert rows[t1]["history"] == [
                {k: h.get(k) for k in ("week", "otif", "trs", "cash", "stockouts")} for h in source
            ]
            assert rows[t1]["crises_active"] == 1 and rows[t2]["crises_active"] == 0
            assert (
                await w.client.get(f"/api/v1/groups/{group['id']}/dashboard", headers=w.heads["a"])
            ).status_code == 403
            await w.client.post(f"{u1}/evidence", headers=w.heads["a"], json=_evidence("k-equipe-1"))
            assert (await w.client.get(f"{u1}/evidence", headers=w.heads["b"])).status_code == 404  # autre équipe
        finally:
            async with get_sessionmaker()() as session:
                await session.execute(delete(LobbyGroup).where(LobbyGroup.trainer_id == w.users["trainer"].id))
                await session.commit()


@pytest.mark.integration
async def test_guided_mode_refuses_weeks_finishes_and_starts_a_new_attempt() -> None:
    async with _world() as w:
        url = await _lobby(w, GUIDED, {"a": "responsable_usine"})
        heads, client = w.heads, w.client
        assert (await client.post(f"{url}/advance", headers=heads["trainer"])).status_code == 409  # REC-14
        assert (await client.post(f"{url}/ready", headers=heads["a"], json={"ready": True})).status_code == 409
        assert (
            await client.post(f"{url}/npcs/x/talk", headers=heads["a"], json={"message": "Bonjour"})
        ).status_code == 409

        def act(action: str, values: dict | None = None):  # noqa: ANN202
            body = {"module": "scenario", "action": action, "values": values or {}}
            return client.post(f"{url}/actions", headers=heads["a"], json=body)

        assert (await act("commencer")).status_code == 200
        for step, option in zip("ABCD", ["A1", "B2", "C4", "D4"], strict=True):
            assert (await act("choisir", {"etape": step, "option": option})).status_code == 200
            assert (await act("valider", {"etape": step})).status_code == 200
            assert (await act("valider", {"etape": step})).status_code == 409  # double clic
        lobby = (await client.get(url, headers=heads["a"])).json()
        assert lobby["status"] == "closed" and lobby["state"]["status"] == "finished"
        assert lobby["state"]["scenario"]["bilan"]["score"] == 78 and lobby["state"]["history"] == []
        debrief = await client.get(f"{url}/debrief", headers=heads["a"])
        assert debrief.status_code == 200 and debrief.json()["scenario"]["score"] == 78
        reseau = next(x for x in debrief.json()["objectives"] if x["objective"]["id"] == "g_reseau")
        assert reseau["decisions"] and all("A" in d["summary"] for d in reseau["decisions"])  # étape A seulement
        assert not any("B2" in d["summary"] for d in reseau["decisions"])
        proof = await client.post(
            f"{url}/evidence",
            headers=heads["a"],
            json=_evidence("k-guide-a", objective_id="g_reseau", mission_id="etape_a"),
        )
        assert proof.status_code == 201 and proof.json()["step"] == "bilan"
        assert (await client.post(f"{url}/attempts", headers=heads["a"])).status_code == 403
        assert (await client.post(f"{url}/attempts/request", headers=heads["a"])).status_code == 200
        again = await client.post(f"{url}/attempts", headers=heads["trainer"])
        assert again.status_code == 200, again.text
        fresh = (await client.get(url, headers=heads["a"])).json()
        assert fresh["status"] == "running" and fresh["state"]["scenario"]["step"] == "accueil"
        assert fresh["state"]["learning"]["history"][0]["bilan"]["score"] == 78  # REC-16 : ancien bilan conservé
        late = await client.put(
            f"{url}/evaluations/{proof.json()['id']}",
            headers=heads["trainer"],
            json={"diagnostic": 1, "published": True},
        )
        assert late.status_code == 200  # appréciation d'une tentative close : n'affecte pas la tentative en cours
        missions = (await client.get(f"{url}/learning", headers=heads["a"])).json()["missions"]
        assert {m["id"]: m["status"] for m in missions}["etape_a"] == "a_decouvrir"
        assert (await client.get(f"{url}/evidence", headers=heads["trainer"])).json()["items"][0][
            "attempt_id"
        ] != fresh["state"]["learning"]["attempt_id"]
        assert json.dumps(fresh["state"]["scenario"]).count('"comment"') == 0


@pytest.mark.integration
async def test_drafts_grid_ack_revision_factory_detail_and_fair_comparison() -> None:
    async with _world() as w:
        url = await _lobby(w, PILOT, {"a": "responsable_flux", "b": "responsable_atelier"})
        c, h = w.client, w.heads
        draft = {
            "objective_id": "o_app",
            "mission_id": "m_app",
            "diagnostic": "Brouillon privé en cours",
            "idempotency_key": "draft-0001",
        }
        put = await c.put(f"{url}/drafts/m_app", headers=h["a"], json=draft)
        assert put.status_code == 200 and put.json()["revision"] == 1
        assert (await c.put(f"{url}/drafts/m_app", headers=h["a"], json=draft | {"diagnostic": "x"})).status_code == 409
        again = await c.put(
            f"{url}/drafts/m_app",
            headers=h["a"],
            json=draft | {"diagnostic": "v2", "expected_revision": 1, "idempotency_key": "draft-0002"},
        )
        assert again.json()["revision"] == 2
        assert [d["draft_key"] for d in (await c.get(f"{url}/drafts", headers=h["a"])).json()] == ["m_app"]
        for other in ("b", "trainer"):  # brouillon personnel : ni coéquipier ni formateur
            assert (await c.get(f"{url}/drafts", headers=h[other])).json() == []
            assert "Brouillon privé" not in (await c.get(url, headers=h[other])).text
        submitted = await c.post(
            f"{url}/evidence", headers=h["a"], json=_evidence("k-depuis-brouillon", draft_key="m_app")
        )
        assert submitted.status_code == 201 and (await c.get(f"{url}/drafts", headers=h["a"])).json() == []
        # Grille configurable (EVA-03) : révision optimiste, axe personnalisé, niveau hors grille refusé.
        grid = (await c.get(f"{url}/evaluation-grid", headers=h["a"])).json()
        assert grid["revision"] == 0 and [a["id"] for a in grid["axes"]][0] == "diagnostic"
        axes = [
            {"id": "diagnostic", "label": "Diagnostic", "levels": ["non", "partiel", "oui"]},
            {"id": "chiffrage", "label": "Chiffrage", "levels": ["absent", "approximatif", "juste", "argumenté"]},
        ]
        assert (
            await c.put(f"{url}/evaluation-grid", headers=h["a"], json={"axes": axes, "expected_revision": 0})
        ).status_code == 403
        new = await c.put(f"{url}/evaluation-grid", headers=h["trainer"], json={"axes": axes, "expected_revision": 0})
        assert new.status_code == 200 and new.json()["revision"] == 1
        assert (
            await c.put(f"{url}/evaluation-grid", headers=h["trainer"], json={"axes": axes, "expected_revision": 0})
        ).status_code == 409
        eid = submitted.json()["id"]
        bad = await c.put(f"{url}/evaluations/{eid}", headers=h["trainer"], json={"scores": {"chiffrage": 4}})
        assert bad.status_code == 422
        ok = await c.put(f"{url}/evaluations/{eid}", headers=h["trainer"], json={"scores": {"chiffrage": 3}})
        assert ok.json()["scores"] == {"diagnostic": None, "chiffrage": 3} and ok.json()["grid_revision"] == 1
        # Prise en charge : révision optimiste de la crise (API-03).
        await c.post(f"{url}/advance", headers=h["trainer"])
        crisis = (await c.get(f"{url}/learning", headers=h["a"])).json()["crises"][0]
        ack = {
            "note": "Commande de sécurité passée",
            "idempotency_key": "ack-rev-01",
            "expected_revision": crisis["revision"] + 5,
        }
        assert (await c.post(f"{url}/crises/{crisis['id']}/ack", headers=h["a"], json=ack)).status_code == 409
        ack["expected_revision"] = crisis["revision"]
        assert (await c.post(f"{url}/crises/{crisis['id']}/ack", headers=h["a"], json=ack)).status_code == 200
        # Détail d'usine (FOR-02) : état courant séparé de la dernière semaine calculée.
        assert (await c.get(f"{url}/factory", headers=h["a"])).status_code == 403
        detail = (await c.get(f"{url}/factory", headers=h["trainer"])).json()
        assert detail["last_week"]["measured"] and detail["current"]["mp"][0]["reorder_point"] is not None
        en_route = detail["current"]["mp"][0]["pending"]
        assert sum(po["pallets"] for po in detail["current"]["pending_orders"]) == en_route  # même source que le stock
        line = detail["last_week"]["lines"][0]
        assert line["bottleneck"]["id"] == line["bottleneck_id"] and "expected_h" in line and "real_h" in line
        assert any(s["id"] == "stock_mp" for s in detail["last_week"]["services"])
        assert {m["id"] for m in detail["kpi_meta"]} >= {"otif", "trs", "stockouts", "cash"}


@pytest.mark.integration
async def test_dashboard_compares_only_identical_conditions() -> None:
    async with _world() as w:
        game_id = await _game(w, PILOT)
        group = (
            await w.client.post(
                "/api/v1/groups",
                headers=w.heads["trainer"],
                json={"name": "Équité", "business_game_id": game_id, "teams": 2},
            )
        ).json()
        try:
            t1, t2 = (t["lobby_id"] for t in group["teams"])
            for team in (t1, t2):
                await w.client.post(f"/api/v1/lobbies/{team}/start", headers=w.heads["trainer"])
            url = f"/api/v1/groups/{group['id']}/dashboard"
            board = (await w.client.get(url, headers=w.heads["trainer"])).json()
            assert board["comparison"]["ranking_allowed"] and board["kpi_meta"]
            row = board["teams"][0]
            assert row["conditions"]["seed"] == 7 and row["conditions"]["difficulty"] == "decouverte"
            assert row["conditions"]["event_plan"] and row["reference"]["otif"] is not None
            await w.client.post(
                f"/api/v1/lobbies/{t1}/event", headers=w.heads["trainer"], json={"event_id": "vague_de_chaleur"}
            )
            board = (await w.client.get(url, headers=w.heads["trainer"])).json()
            assert not board["comparison"]["ranking_allowed"]  # aléa imposé à une seule équipe : écarts seulement
            assert board["comparison"]["mode"] == "ecarts_a_la_reference"
        finally:
            async with get_sessionmaker()() as session:
                await session.execute(delete(LobbyGroup).where(LobbyGroup.trainer_id == w.users["trainer"].id))
                await session.commit()


class _DownLLM:
    """IA injoignable : toute méthode lève une erreur réseau (REC-17)."""

    def __getattr__(self, name: str):  # noqa: ANN204
        async def fail(*_args: Any, **_kwargs: Any) -> None:
            raise httpx.ConnectError("IA injoignable (test)")

        return fail


@pytest.mark.integration
async def test_ai_outage_never_blocks_decisions_evidence_or_weeks() -> None:
    from gmix.api.deps import llm_dependency
    from gmix.api.main import app

    async def down() -> Any:
        yield _DownLLM()

    async with _world() as w:
        url = await _lobby(w, PILOT, {"a": "responsable_usine"})
        agent = PILOT["agents"][0]["id"]
        app.dependency_overrides[llm_dependency] = down
        try:
            talk = await w.client.post(
                f"{url}/npcs/{agent}/talk", headers=w.heads["a"], json={"message": "Où en est le stock ?"}
            )
            # Dégradation prévue (npc.fallback_reply) : l'agent répond avec ses faits mesurés, `fallback` vrai.
            assert talk.status_code == 200 and talk.json()["fallback"] and talk.json()["reply"]
            offer = PILOT["offers"][0]["id"]
            act = await w.client.post(
                f"{url}/actions",
                headers=w.heads["a"],
                json={"module": "pilotage", "action": "commander_mp", "values": {"offer": offer, "pallets": 3}},
            )
            assert act.status_code == 200
            assert (
                await w.client.post(f"{url}/evidence", headers=w.heads["a"], json=_evidence("k-sans-ia"))
            ).status_code == 201
            assert (await w.client.post(f"{url}/advance", headers=w.heads["trainer"])).status_code == 200
        finally:
            app.dependency_overrides.pop(llm_dependency, None)


@pytest.mark.integration
async def test_scenario_templates_can_be_created_by_staff_only() -> None:
    async with _world() as w:
        url = "/api/v1/scenario-templates"
        assert (await w.client.get(url, headers=w.heads["a"])).status_code == 403
        listed = await w.client.get(url, headers=w.heads["trainer"])
        assert listed.status_code == 200
        assert {r["id"] for r in listed.json()} >= {"tenir_service", "modulia", "tenir_service_confirme"}
        assert (await w.client.post(f"{url}/modulia/games", headers=w.heads["a"])).status_code == 403
        assert (await w.client.post(f"{url}/absent/games", headers=w.heads["trainer"])).status_code == 404
        for template_id in ("modulia", "tenir_service"):
            created = await w.client.post(f"{url}/{template_id}/games", headers=w.heads["trainer"])
            assert created.status_code == 201, created.text
            game = (await w.client.get(f"/api/v1/games/{created.json()['id']}", headers=w.heads["trainer"])).json()
            assert game["status"] == "ready" and game["review"]["scenario"] == template_id
            assert game["spec"]["learning"]["missions"]
            lobby = await w.client.post(
                "/api/v1/lobbies",
                headers=w.heads["trainer"],
                json={"name": "Séance depuis le catalogue", "business_game_id": game["id"]},
            )
            assert lobby.status_code == 201, lobby.text
