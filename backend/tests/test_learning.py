"""Couche pédagogique (gmix.game.learning, cahier G-MIX v1.0) sans infra : contrat et références (PED-01, DAT-01,
REC-01, REC-02), politique d'aléas planifiée (SCN-03), cycle de vie des crises (CRI, REC-05 à REC-07), droits et
refus du moteur (REC-03, REC-04), reproductibilité (REC-13), mode guidé (MOD, REC-14 à REC-16)."""

import copy
import json

import pytest

from gmix.game import engine, learning
from gmix.game.engine import GameRuleError
from gmix.game.generation import generate
from gmix.game.spec import GameParams, SimSpec

PILOT, _ = learning.template_spec("tenir_service")
GUIDED, _ = learning.template_spec("modulia")
PLAYER = {"user_id": "u1", "name": "Camille", "role": "responsable_production"}


def _started(spec: dict) -> dict:
    return engine.start(spec, engine.initial_state(spec))


def _run(spec: dict, weeks: int, before_advance=None) -> dict:  # noqa: ANN001
    state = _started(spec)
    for _ in range(weeks):
        if before_advance:
            state = before_advance(state)
        state = engine.advance(spec, state)
    return state


def test_old_spec_without_learning_is_unchanged() -> None:
    params = GameParams(pack="usine", theme="industrie", modules=["pilotage", "production"], weeks=4, seed=3)
    spec = generate(params)
    assert spec.get("learning") is None
    SimSpec.model_validate(spec)
    a, b = _run(spec, 2), _run(copy.deepcopy(spec), 2)
    assert "learning" not in a and "learning" not in engine.public_state(spec, a)
    assert a["history"] == b["history"]


def test_pilot_spec_matches_scn03() -> None:
    p = PILOT["params"]
    assert (p["weeks"], p["seed"], p["difficulty"], p["products"], len(PILOT["lines"])) == (6, 7, "decouverte", 1, 2)
    assert {m["id"] for m in PILOT["modules"]} == {"pilotage", "production", "maintenance"}
    assert PILOT["learning"]["event_policy"] == "planned_only" and len(PILOT["learning"]["objectives"]) == 3
    app = next(o for o in PILOT["learning"]["objectives"] if o["id"] == "o_app")
    assert "commander_mp" in app["action_ids"] and "responsable_production" in app["role_ids"]


def test_unworkable_objective_is_refused_or_replaced() -> None:
    spec = generate(GameParams(pack="usine", theme="industrie", modules=["pilotage", "production"], weeks=4, seed=3))
    block, warnings = learning.build(spec, ["o_fin", "o_app"])
    ids = [o["id"] for o in block["objectives"]]
    assert "o_fin" not in ids and "o_app" in ids and len(ids) >= 2
    assert any("non travaillable" in w for w in warnings) and any("remplacé" in w for w in warnings)
    bad = copy.deepcopy(spec) | {"learning": copy.deepcopy(block)}
    bad["learning"]["objectives"][0]["action_ids"] = ["emprunter"]
    with pytest.raises(ValueError, match="aucune action jouable"):
        SimSpec.model_validate(bad)
    bad = copy.deepcopy(spec) | {"learning": copy.deepcopy(block)}
    bad["learning"]["missions"][0]["data_sources"] = ["factory.secret"]
    with pytest.raises(ValueError, match="source inconnue"):
        SimSpec.model_validate(bad)


def test_planned_only_draws_only_the_plan() -> None:
    state = _run(PILOT, 6)
    assert [h["event"] for h in state["history"]] == [
        None,
        "retard_transport",
        None,
        "commande_exceptionnelle",
        None,
        None,
    ]
    random_policy = copy.deepcopy(PILOT)
    random_policy["learning"]["event_policy"] = "random"
    random_policy["params"]["event_plan"] = []
    drawn = [h["event"] for h in _run(random_policy, 6)["history"]]
    assert drawn == [h["event"] for h in _run(random_policy, 6)["history"]]  # tirage à graine, inchangé


def test_crisis_occurrence_is_unique_announced_then_resolved() -> None:
    state = _run(PILOT, 1)
    crises = state["learning"]["crises"]
    assert [(c["id"], c["status"], c["effective_week"]) for c in crises] == [("retard_transport@s2", "annoncee", 2)]
    again = copy.deepcopy(state)
    for _ in range(3):  # REC-06 : relire ou réannoncer ne duplique rien
        learning.announce(PILOT, again)
        engine.public_state(PILOT, again)
    assert again["learning"]["crises"] == crises
    state = engine.advance(PILOT, state)
    crisis = state["learning"]["crises"][0]
    assert crisis["status"] == "resolue" and crisis["activated_week"] == 2 and "delay_risk" in crisis["fact"]


def test_ack_is_not_a_resolution_and_is_idempotent() -> None:
    state = _run(PILOT, 1)
    cid = state["learning"]["crises"][0]["id"]
    acked, created = learning.ack(
        PILOT,
        state,
        cid,
        user_id="u1",
        name="Camille",
        role="responsable_production",
        decision_ref=None,
        note="Commande passée",
        key="ack-0001",
    )
    assert created and acked["learning"]["crises"][0]["status"] == "en_traitement"
    same, created = learning.ack(
        PILOT,
        acked,
        cid,
        user_id="u1",
        name="Camille",
        role=None,
        decision_ref=None,
        note="Commande passée",
        key="ack-0001",
    )
    assert not created and same is acked and len(same["learning"]["crises"][0]["acks"]) == 1
    assert {k: v for k, v in acked.items() if k != "learning"} == {k: v for k, v in state.items() if k != "learning"}
    after = engine.advance(PILOT, acked)
    assert after["learning"]["crises"][0]["status"] == "resolue"  # résolue par le moteur, après la semaine d'effet


def test_trainer_override_replaces_announced_crisis_without_effect() -> None:
    state = _run(PILOT, 1)
    forced = engine.force_event(PILOT, state, "vague_de_chaleur", "Formateur Test")
    by_id = {c["id"]: c for c in forced["learning"]["crises"]}
    assert (
        by_id["retard_transport@s2"]["status"] == "remplacee" and by_id["vague_de_chaleur@s2"]["status"] == "annoncee"
    )
    assert (
        "Formateur Test" in forced["log"][-1]["summary"] and "remplace retard_transport" in forced["log"][-1]["summary"]
    )
    after = engine.advance(PILOT, forced)
    assert after["history"][-1]["event"] == "vague_de_chaleur"  # un seul effet : pas de cumul


def test_role_and_resource_refusals_leave_state_untouched() -> None:
    state = _started(PILOT)
    buyer = {"user_id": "u2", "name": "Lou", "role": "acheteur"}
    plan = ["acheteur", "ordonnanceur", "chef_de_ligne", "responsable_maintenance"]
    with pytest.raises(GameRuleError, match="revient au rôle"):  # REC-03
        engine.act(
            PILOT,
            state,
            "maintenance",
            "preventif",
            {"line": "l1", "cible": "goulot"},
            actor=buyer,
            manager=False,
            plan=plan,
        )
    offer = PILOT["offers"][0]["id"]
    with pytest.raises(GameRuleError):  # REC-04 : bien au-delà de la place libre du magasin matière
        engine.act(
            PILOT, state, "pilotage", "commander_mp", {"offer": offer, "pallets": 999}, actor=PLAYER, manager=False
        )
    assert state["log"] == [] and state["learning"]["missions"][0]["status"] == "a_decouvrir"


def test_real_action_puts_mission_in_progress_without_evidence() -> None:
    state = _started(PILOT)
    offer = PILOT["offers"][0]
    pallets = max(int(offer.get("min_order", 1)), 2)
    state, summary = engine.act(
        PILOT,
        state,
        "pilotage",
        "commander_mp",
        {"offer": offer["id"], "pallets": pallets},
        actor=PLAYER,
        manager=False,
    )
    status = {m["id"]: m["status"] for m in state["learning"]["missions"]}
    assert status["m_app"] == "en_travail" and status["m_goulot"] == "a_decouvrir" and summary


def test_same_spec_seed_decisions_and_overrides_are_reproducible() -> None:
    def play() -> dict:
        state = _started(PILOT)
        offer = PILOT["offers"][0]
        state, _ = engine.act(
            PILOT, state, "pilotage", "commander_mp", {"offer": offer["id"], "pallets": 4}, actor=PLAYER, manager=False
        )
        state = engine.advance(PILOT, state)
        state = engine.force_event(PILOT, state, "hausse_matieres", "Formateur")
        for _ in range(3):
            state = engine.advance(PILOT, state)
        return state

    a, b = play(), play()

    def strip(state: dict) -> str:
        kept = {k: v for k, v in state.items() if k != "learning"} | {"crises": state["learning"]["crises"]}
        return json.dumps(kept, sort_keys=True, default=str)

    assert strip(a) == strip(b)


def test_guided_mode_refuses_weeks_and_factory_actions_then_finishes() -> None:
    state = _started(GUIDED)
    assert state["event"] is None and engine.public_state(GUIDED, state)["alerts"] == []
    with pytest.raises(GameRuleError, match="aucune semaine"):
        engine.advance(GUIDED, state)
    with pytest.raises(GameRuleError, match="Mode guidé"):
        engine.act(GUIDED, state, "pilotage", "lancer_of", {"line": "l1", "lots": 1}, actor=PLAYER, manager=True)
    with pytest.raises(GameRuleError, match="aucun aléa"):
        engine.force_event(GUIDED, state, "retard_transport")
    with pytest.raises(GameRuleError, match="formateur"):
        engine.act(GUIDED, state, "scenario", "rejouer", {}, actor=PLAYER, manager=False)
    moves = [("commencer", {})] + [
        (a, {"etape": s} | ({"option": o} if a == "choisir" else {}))
        for s, o in zip("ABCD", ["A1", "B3", "C2", "D4"], strict=True)
        for a in ("choisir", "valider")
    ]
    for action, values in moves:
        state, _ = engine.act(GUIDED, state, "scenario", action, values, actor=PLAYER, manager=False)
    assert state["status"] == "finished" and state["history"] == []  # aucune semaine simulée
    view = engine.public_state(GUIDED, state)
    assert view["scenario"]["bilan"]["score"] == 100
    assert {m["id"]: m["status"] for m in view["learning"]["missions"]}["etape_d"] == "preuve_deposee"
    again = engine.new_attempt(GUIDED, state, "Formateur")
    assert again["status"] == "running" and again["scenario"]["step"] == "accueil"
    archive = again["learning"]["history"][0]
    assert archive["bilan"]["score"] == 100 and archive["attempt_id"] == state["learning"]["attempt_id"]
    assert again["learning"]["attempt_id"] != state["learning"]["attempt_id"] and again["learning"]["attempt"] == 2


def test_historic_scenario_replay_still_works_without_learning() -> None:
    spec = copy.deepcopy(GUIDED)
    spec.pop("learning")
    state, _ = engine.act(spec, _started(spec), "scenario", "commencer", {}, actor=PLAYER, manager=False)
    state, summary = engine.act(spec, state, "scenario", "rejouer", {}, actor=PLAYER, manager=False)
    assert state["scenario"]["step"] == "accueil" and "réinitialisée" in summary


def test_emergent_rupture_opens_once_and_resolves_when_measured_condition_ends() -> None:
    state = _run(PILOT, 1)
    for week, stockouts in ((1, 2), (2, 1), (3, 0)):  # valeur hebdomadaire du moteur (jours-ligne de la semaine)
        before = copy.deepcopy(state) | {"week": week}
        state["history"].append(state["history"][-1] | {"week": week, "stockouts": stockouts, "wear": {}, "spares": {}})
        learning.after_week(PILOT, before, state)
    ruptures = [c for c in state["learning"]["crises"] if c["template_id"] == "rupture"]
    assert len(ruptures) == 1 and ruptures[0]["effective_week"] == 1  # une occurrence, pas une par semaine
    assert ruptures[0]["status"] == "resolue" and ruptures[0]["resolved_week"] == 3
    assert "1 jour(s)-ligne" in ruptures[0]["fact"]  # fait mis à jour avec la dernière mesure avant résolution


def test_designed_objectives_become_missions_or_are_listed_as_not_covered() -> None:
    from gmix.workers.generation import _with_learning

    spec = generate(GameParams(pack="usine", theme="industrie", modules=["pilotage", "production"], weeks=4, seed=3))
    design_objective = {"verb": "comparer", "notion_ids": ["point_de_commande"], "excerpt_ids": []}
    spec["design"] = {
        "objectives": [
            design_objective
            | {
                "id": "o1",
                "text": "le stock et le délai avant de commander la matière",
                "indicator": "stockouts",
                "module_ids": ["pilotage"],
            },
            design_objective
            | {
                "id": "o2",
                "text": "la maintenance des machines du goulot de chaque ligne",
                "indicator": "trs",
                "module_ids": ["maintenance"],
            },
        ],
        "debrief": [
            {
                "id": "q1",
                "objective_id": "o1",
                "notion_id": "point_de_commande",
                "text": "Pourquoi avez-vous commandé à ce moment-là ?",
            }
        ],
    }
    block, warnings = learning.from_design(spec)
    assert [o["id"] for o in block["objectives"]] == ["o1"]
    assert block["objectives"][0]["text"] == "le stock et le délai avant de commander la matière"  # texte conçu
    assert block["objectives"][0]["question"] == "Pourquoi avez-vous commandé à ce moment-là ?"
    assert "commander_mp" in block["objectives"][0]["action_ids"] and block["missions"]
    assert any("o2 non couvert" in w for w in warnings)  # module absent : jamais annoncé jouable
    spec.pop("design")
    with_learning, review = _with_learning(spec | {"design": {"objectives": [], "debrief": []}})
    assert "learning" not in with_learning and review["objectives"] == []


def test_confirmed_variant_is_playable_and_makes_spares_decisive() -> None:
    from gmix.tools.calibrate_learning import calibrate

    report = calibrate("tenir_service_confirme")["results"]
    assert report["pilote"]["met"] == report["pilote"]["criteria"]  # gagnable par une gestion sensée
    assert report["inactif"]["met"] == 0 and report["inactif"]["cash"] < 0
    assert report["sans_pieces"]["otif"] < 80 < report["pilote"]["otif"]  # la décision de maintenance pèse
    discovery = calibrate("tenir_service")["results"]
    assert discovery["sans_pieces"]["otif"] == 100  # insensible en découverte : justification de la variante


def test_crises_need_a_playable_response() -> None:
    spec = generate(GameParams(pack="usine", theme="industrie", modules=["pilotage"], weeks=4, seed=3))
    kept, dropped = learning.compatible_plan(spec, [{"week": 2, "event_id": "vague_de_chaleur"},
                                                   {"week": 3, "event_id": "retard_transport"}])  # fmt: skip
    assert kept == [{"week": 3, "event_id": "retard_transport"}] and "vague_de_chaleur" in dropped[0]
    assert "vague_de_chaleur" not in {e["event_id"] for e in learning.covered_events(spec)}
    spec["learning"], _ = learning.build(spec, ["o_app", "o_flux"])
    heat = next(e for e in PILOT["events"] if e["id"] == "vague_de_chaleur")
    spec["events"].append(heat)  # spec importée ou retouchée : aléa connu mais sans réponse jouable ici
    with pytest.raises(GameRuleError, match="aucune réponse jouable"):  # pas de crise sans réponse (CRI)
        engine.force_event(spec, _started(spec), "vague_de_chaleur")


def test_equipment_intervention_changes_the_factory_when_applied() -> None:
    from gmix.tools.demo_intervention import report

    r = report()
    d = r["with"]["decision"]
    assert d["setting_before"] == {"cible": "aucune", "pieces": 1} and d["setting_after"]["cible"] == "toutes"
    assert d["applied_in_week"] == 3 and "Pièces de rechange" in d["summary"]
    before = [w for w in r["with"]["weeks"] if w["week"] < 3]
    assert before == [w for w in r["without"]["weeks"] if w["week"] < 3]  # rien ne change avant la décision
    after = [(a, b) for a, b in zip(r["with"]["weeks"], r["without"]["weeks"], strict=True) if a["week"] >= 3]
    assert all(a["missing"] == 0 < b["missing"] for a, b in after)  # conséquence mesurée dès la semaine d'application
    assert (
        sum(a["lost"] for a, _ in after) < sum(b["lost"] for _, b in after) and r["with"]["cash"] > r["without"]["cash"]
    )
