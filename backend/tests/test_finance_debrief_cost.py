"""Coût du débrief d'une partie avec investissement : deux rejeux complets (VAN mesurée), 12 semaines, 3 lignes."""

import time

from gmix.game import engine
from gmix.game.generation import generate
from gmix.game.spec import GameParams, default_params

from .test_factory_finance import act

BUDGET_S = 60.0  # le débrief est appelé par l'API sous verrou de ligne : borne large, pas un benchmark


def test_debrief_with_an_investment_stays_bounded_on_twelve_weeks_three_lines() -> None:
    params = default_params("finance_entreprise")
    params |= {"difficulty": "equilibre", "seed": 5, "weeks": 12, "options": params["options"] | {"lines": 3}}
    spec = generate(GameParams(**params))
    assert len(spec["lines"]) == 3 and spec["meta"]["weeks"] == 12
    state = engine.advance(spec, engine.start(spec, engine.initial_state(spec)), autopilot_all=True)
    state["cash"] += 100000
    state, _ = act(spec, state, "investir", investment=spec["finance"]["investments"][0]["id"])
    while state["status"] == "running":
        state = engine.advance(spec, state, autopilot_all=True)
    start = time.perf_counter()
    rows = engine.debrief(spec, state)["investments"]
    elapsed = time.perf_counter() - start
    print(f"débrief avec investissement : {elapsed:.1f} s")
    assert len(rows) == 1 and rows[0]["npv_measured"] is not None
    assert elapsed < BUDGET_S, elapsed
