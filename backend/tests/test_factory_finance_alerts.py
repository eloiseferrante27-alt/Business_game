"""Alertes du pack finance_entreprise (D2) : émise quand sa condition est vraie, absente sinon ; `prepaid` public."""

from typing import Any

import pytest

from gmix.game import engine

from .test_factory_finance import act, due, spec_of


@pytest.fixture
def game() -> tuple[dict[str, Any], dict[str, Any]]:
    spec = spec_of()
    state = engine.start(spec, engine.initial_state(spec))
    state["week"] = 4
    state["finance"]["receivables"], state["finance"]["payables"] = [], []
    return spec, state


def alerts(spec: dict[str, Any], state: dict[str, Any]) -> dict[str, dict[str, Any]]:
    return {a["id"]: a for a in engine.public_state(spec, state)["alerts"]}


def test_overdraft_near_only_above_the_threshold(game) -> None:
    spec, state = game
    limit = spec["finance"]["overdraft_limit"]
    state["cash"] = -0.8 * limit
    assert "overdraft_near" not in alerts(spec, state)  # strictement au-delà de 80 %
    state["cash"] = -0.9 * limit
    a = alerts(spec, state)["overdraft_near"]
    assert a["level"] == "warning" and "90 %" in a["text"]
    assert a["action"]["action_id"] == "emprunter" and a["action"]["values"]["offer"] == "ct"
    assert a["action"]["values"]["amount"] % 1000 == 0
    state["cash"] = 1000.0
    assert "overdraft_near" not in alerts(spec, state)


def test_overdraft_near_has_no_action_while_the_credit_runs(game) -> None:
    spec, state = game
    state["cash"] = -0.9 * spec["finance"]["overdraft_limit"]
    state, _ = act(spec, state, "emprunter", offer="ct", amount=1000)
    state["cash"] = -0.9 * spec["finance"]["overdraft_limit"]
    assert alerts(spec, state)["overdraft_near"]["action"] is None


def test_payables_held_on_a_postponed_payable(game) -> None:
    spec, state = game
    state["finance"]["payables"] = [due("p1-1", 4200, 5, late=True), due("p1-2", 900, 6)]
    a = alerts(spec, state)["payables_held"]
    assert a["level"] == "critical" and a["text"].startswith("Découvert atteint : 1 facture(s) fournisseur reportée(s)")
    assert a["action"]["values"] == {"offer": "ct", "amount": 5000}
    state["finance"]["payables"] = [due("p1-2", 900, 6)]
    assert "payables_held" not in alerts(spec, state)


def test_receivable_late_three_at_most_with_a_dunning_action(game) -> None:
    spec, state = game
    state["finance"]["receivables"] = [due(f"r1-{i}", 800, 6 + i, late=True, terms=2) for i in range(4)]
    state["finance"]["receivables"].append(due("r1-9", 800, 9))
    late = {k: v for k, v in alerts(spec, state).items() if k.startswith("receivable_late")}
    assert sorted(late) == ["receivable_late:r1-0", "receivable_late:r1-1", "receivable_late:r1-2"]
    first = late["receivable_late:r1-0"]
    assert "r1-0" in first["text"] and "14 jours" in first["text"]
    assert first["action"]["values"] == {"receivable": "r1-0"}
    state["finance"]["receivables"] = [due("r1-9", 800, 9)]
    assert not [k for k in alerts(spec, state) if k.startswith("receivable_late")]


def test_payables_due_next_week_only(game) -> None:
    spec, state = game
    state["finance"]["payables"] = [due("p1-1", 1500, 5), due("p1-2", 500, 5), due("p1-3", 700, 8)]
    a = alerts(spec, state)["payables_due"]
    assert a["level"] == "info" and a["text"] == "2 facture(s) fournisseur à payer la semaine prochaine : 2 000 €."
    state["finance"]["payables"] = [due("p1-3", 700, 8), due("p1-4", 700, 4, late=True)]
    assert "payables_due" not in alerts(spec, state)


def test_prepaid_is_public_on_a_discounted_receivable(game) -> None:
    spec, state = game
    state["finance"]["receivables"] = [due("r1-1", 10000, 9), due("r1-2", 900, 9)]
    state, _ = act(spec, state, "proposer_escompte", receivable="r1-1")
    seen = {r["id"]: r["prepaid"] for r in engine.public_state(spec, state)["finance"]["receivables"]}
    assert seen == {"r1-1": True, "r1-2": False}
