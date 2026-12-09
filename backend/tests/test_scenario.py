"""Scénario pilote MODULIA (gmix.game.scenario) : tests de recette du PDF (V0.1 p. 8, V0.2 p. 12), 256 combinaisons,
verrouillage des choix, corrigé caché avant le bilan, branchement dans le moteur et le contrat de spec."""

import itertools
import json

import pytest

from gmix.game import engine
from gmix.game import scenario as sc_mod
from gmix.game.engine import GameRuleError
from gmix.game.generation import generate
from gmix.game.spec import GameParams, SimSpec

SC = sc_mod.load_scenario("modulia")
ACTOR = {"user_id": "u1", "name": "Étudiant", "role": None}


@pytest.mark.parametrize(
    ("choices", "production", "otif", "score", "cost"),
    [
        ("A1 B3 C2 D4", 17500, 97, 100, 656300),
        ("A4 B2 C1 D1", 12406, 70, 21, 581748),
        ("A2 B4 C4 D3", 17500, 99, 77, 655700),
        ("A1 B2 C4 D4", 17072, 97, 78, 629076),
    ],
)
def test_reference_cases(choices: str, production: int, otif: int, score: int, cost: int) -> None:
    picked = dict(zip("ABCD", choices.split(), strict=True))
    res = sc_mod.outcome(SC, picked)
    assert (res["production"], res["otif"], res["total_cost"]) == (production, otif, cost)
    assert sc_mod.score(SC, picked)["total"] == score


def test_correction_figures() -> None:
    assert sc_mod.barycentre(SC) == (2.4783, 46.6789, 1750)
    assert [n["net"] for n in sc_mod.net_needs(SC)] == [15000, 60000, 14500, 15500]
    assert sc_mod.other_purchases(SC) == 225500
    assert {i: sc_mod.quote(SC, o) for i, o in SC["steps"]["B"]["options"].items()} == {
        "B1": 270500, "B2": 212000, "B3": 240800, "B4": 226200}  # fmt: skip


def test_all_256_combinations_stay_in_bounds() -> None:
    steps = SC["steps"]
    for combo in itertools.product(*(steps[s]["options"] for s in "ABCD")):
        picked = dict(zip("ABCD", combo, strict=True))
        res, score = sc_mod.outcome(SC, picked), sc_mod.score(SC, picked)["total"]
        assert 0 <= score <= 100 and 0 <= res["production"] <= 17500
        assert res["otif"] <= res["complete_orders"] and res["otif"] <= steps["D"]["options"][picked["D"]]["on_time"]


def _play(state: dict, *moves: tuple[str, dict]) -> dict:
    for action, values in moves:
        state, _ = sc_mod.act(SC, state, action, values)
    return state


def test_choices_lock_once_and_need_a_pick() -> None:
    state = _play(sc_mod.initial_state(), ("commencer", {}))
    with pytest.raises(GameRuleError, match="Choisissez"):
        sc_mod.act(SC, state, "valider", {"etape": "A"})
    state = _play(state, ("choisir", {"etape": "A", "option": "A2"}), ("choisir", {"etape": "A", "option": "A1"}),
                  ("valider", {"etape": "A"}))  # fmt: skip
    assert state["choices"] == {"A": "A1"} and state["step"] == "B"
    for action in ("valider", "choisir"):  # double confirmation, retour sur une étape verrouillée
        with pytest.raises(GameRuleError):
            sc_mod.act(SC, state, action, {"etape": "A", "option": "A3"})
    with pytest.raises(GameRuleError, match="Option inconnue"):
        sc_mod.act(SC, state, "choisir", {"etape": "B", "option": "Z9"})


def test_correction_is_hidden_until_the_bilan_then_replay_clears_everything() -> None:
    state = _play(sc_mod.initial_state(), ("commencer", {}))
    for step, option in zip("ABCD", ["A1", "B2", "C4", "D4"], strict=True):
        text = json.dumps(sc_mod.public_view(SC, state), ensure_ascii=False)
        assert '"note"' not in text and '"comment"' not in text and "bilan" not in json.loads(text)
        state = _play(state, ("choisir", {"etape": step, "option": option}), ("valider", {"etape": step}))
    view = sc_mod.public_view(SC, state)
    assert view["step"] == "bilan" and view["bilan"]["score"] == 78 and view["marker"]["label"] == "Bourges"
    assert any("C4" in line for line in view["bilan"]["context"])  # renfort utile après B2 (V0.2 p. 11)
    reset = sc_mod.public_view(SC, _play(state, ("rejouer", {})))
    assert reset["step"] == "accueil" and not reset["choices"] and "marker" not in reset and not reset["results"]


def test_scenario_plays_through_the_lobby_engine() -> None:
    spec = generate(GameParams(pack="usine", theme="industrie", modules=["pilotage"], weeks=4, seed=1))
    spec["scenario"] = {"id": "modulia"}
    SimSpec.model_validate(spec)
    state = engine.start(spec, engine.initial_state(spec))
    for action, values in [("commencer", {}), ("choisir", {"etape": "A", "option": "A1"}), ("valider", {"etape": "A"})]:
        state, _ = engine.act(spec, state, "scenario", action, values, actor=ACTOR, manager=False)
    view = engine.public_state(spec, state)
    assert view["scenario"]["step"] == "B" and view["scenario"]["results"]["network_cost"] == 40000
    assert state["log"][-1]["module"] == "scenario"
    with pytest.raises(ValueError):
        SimSpec.model_validate(spec | {"scenario": {"id": "inconnu"}})
