"""Module finance du moteur d'usine (annexe 0013 §4 et §4 bis, étape 4) : VAN, échéances, retards, agios, coût net du
financement, pilote, aléa `late_share`. Chiffres calculés à la main, spec minimale (le moteur lit seed, finance,
economy)."""

import copy

import pytest

from gmix.game import finance

FIN = {
    "customer_terms_days": 30, "supplier_terms_days": 45, "customer_late_share": 0.0, "customer_late_weeks": 2,
    "overdraft_limit": 10000.0, "dunning_cost": 15.0, "discount_rate": 0.01,
    "factoring_fee_rate": 0.015, "late_penalty_rate_year": 0.365, "recovery_fee": 40.0,
    "loan_offers": [
        {"id": "ct", "kind": "credit_court_terme", "rate_year": 0.052, "max_principal": 50000.0, "weeks": 12},
        {"id": "eq", "kind": "emprunt", "rate_year": 0.052, "max_principal": 30000.0, "weeks": 10},
    ],
}  # fmt: skip
SPEC = {
    "seed": 5,
    "meta": {"weeks": 12},
    "products": [{"demand": 0, "price": 0}],
    "finance": FIN,
    "economy": {"interest_rate_week": 0.001},
}


def spec(**changes):
    return copy.deepcopy(SPEC) | {"finance": FIN | changes}


def state(cash=0.0, week=1, **fields):
    return {"cash": cash, "week": week, "finance": finance.initial() | fields}


def test_npv_reference_case() -> None:
    assert finance.npv(100_000, 30_000, 5, 0.08) == pytest.approx(19781.30, abs=0.01)
    assert finance.npv(15_000, 5_000, 5, 0.08) == pytest.approx(4963.55, abs=0.01)  # dossier de soudage du pack
    assert finance.npv(1000, 0, 3, 0.1, residual_value=1331) == pytest.approx(0, abs=1e-9)


def test_sales_and_purchases_become_dues_with_rounded_up_weeks() -> None:
    new = finance.week_close(spec(), state(week=3), [("c1", 16800)], [("s2", 4800)])
    r, p = new["finance"]["receivables"][0], new["finance"]["payables"][0]
    assert (r["id"], r["counterparty"], r["amount"], r["due_week"], r["terms_week"]) == ("r3-1", "c1", 16800, 8, 8)
    assert (p["id"], p["due_week"]) == ("p3-1", 10)  # 30 j -> 5 semaines, 45 j -> 7 semaines
    assert new["cash"] == 0  # rien n'est réglé avant l'échéance


def test_input_state_is_not_modified() -> None:
    before = state(week=2)
    snapshot = copy.deepcopy(before)
    finance.week_close(spec(), before, [("c1", 100)], [("s1", 50)])
    assert before == snapshot


def test_receivable_is_collected_at_its_due_week() -> None:
    s = state(week=8, receivables=[_due("r3-1", "c1", 16800, 8)])
    new = finance.week_close(spec(), s, [], [])
    assert new["cash"] == 16800 and new["finance"]["receivables"] == []
    assert new["finance"]["finance_cost"] == 0 and new["finance"]["penalties"] == 0


def _due(due_id, who, amount, week, late=False, terms=None):
    return {"id": due_id, "counterparty": who, "amount": amount, "due_week": week, "terms_week": terms or week,
            "late": late}  # fmt: skip


def test_late_draw_is_deterministic_and_postpones_by_late_weeks() -> None:
    s = state(week=8, receivables=[_due("r3-1", "c1", 16800, 8)])
    sure = spec(customer_late_share=1.0)
    new = finance.week_close(sure, s, [], [])
    r = new["finance"]["receivables"][0]
    assert (r["late"], r["due_week"], new["cash"]) == (True, 10, 0)
    assert finance.week_close(sure, s, [], []) == new  # même graine, même semaine, même id : même tirage
    shares = [finance.is_late(spec(customer_late_share=0.5), 8, f"r{n}-1") for n in range(200)]
    assert 60 < sum(shares) < 140  # le tirage suit la part de retard


def test_late_receivable_pays_penalties_and_fee_when_collected() -> None:
    # 36 500 euros, 14 jours de retard, 36,5 % l'an : 36 500 x 0,365 x 14 / 365 = 511 euros, plus 40 euros
    s = state(week=10, receivables=[_due("r3-1", "c1", 36500, 10, late=True, terms=8)])
    new = finance.week_close(spec(), s, [], [])
    assert new["cash"] == pytest.approx(36500 + 511 + 40)
    assert new["finance"]["penalties"] == pytest.approx(551)
    assert new["finance"]["finance_cost"] == pytest.approx(-551)  # pénalités reçues : un produit


def test_late_share_event_adds_points_and_is_capped() -> None:
    s = state(week=8, receivables=[_due("r3-1", "c1", 100, 8)])
    assert finance.week_close(spec(), s, [], [], late_bonus=0.0)["finance"]["receivables"] == []
    assert finance.week_close(spec(), s, [], [], late_bonus=1.5)["finance"]["receivables"][0]["late"] is True
    assert finance.is_late(spec(customer_late_share=0.9), 8, "r3-1", bonus=0.3) is finance.is_late(
        spec(customer_late_share=1.0), 8, "r3-1"
    )  # borné à 1


def test_payable_is_paid_within_the_overdraft_else_postponed_with_charges() -> None:
    s = state(cash=2000, week=10, payables=[_due("p3-1", "s1", 8000, 10), _due("p4-1", "s1", 5000, 10)])
    new = finance.week_close(spec(), s, [], [])
    # 2 000 - 8 000 = -6 000 passe (limite -10 000) ; 5 000 de plus non : reportée, en retard
    assert [p["id"] for p in new["finance"]["payables"]] == ["p4-1"]
    late = new["finance"]["payables"][0]
    assert (late["late"], late["due_week"]) == (True, 11)
    assert new["cash"] == pytest.approx(-6006)  # agios sur le solde négatif
    paid = finance.week_close(spec(), state(cash=20000, week=11, payables=[late]), [], [])
    # 5 000 euros, 7 jours de retard : 5 000 x 0,365 x 7 / 365 = 35 euros, plus 40 euros, payés
    assert paid["cash"] == pytest.approx(20000 - 5000 - 75)
    assert paid["finance"]["finance_cost"] == pytest.approx(75)
    assert paid["finance"]["penalties"] == pytest.approx(-75)


def test_agios_on_negative_cash_only_and_in_finance_cost() -> None:
    new = finance.week_close(spec(), state(cash=-5000), [], [])
    assert new["finance"]["agios"] == 5 and new["cash"] == -5005 and new["finance"]["finance_cost"] == 5
    assert finance.week_close(spec(), state(cash=5000), [], [])["finance"]["agios"] == 0


def test_short_term_loan_interest_weekly_and_bullet_repayment() -> None:
    loan = {"id": "l1", "offer_id": "ct", "principal": 26000.0, "rate_week": 0.052 / 52, "weeks_left": 2}
    s = state(cash=100000, week=5, loans=[loan])
    first = finance.week_close(spec(), s, [], [])
    assert first["cash"] == pytest.approx(100000 - 26)  # 26 000 x 5,2 % / 52 = 26 euros, capital in fine
    assert first["finance"]["loans"][0]["weeks_left"] == 1 and first["finance"]["finance_cost"] == 26
    last = finance.week_close(spec(), first, [], [])
    assert last["finance"]["loans"] == [] and last["cash"] == pytest.approx(100000 - 26 - 26 - 26000)


def test_equipment_loan_constant_amortization() -> None:
    loan = {"id": "l2", "offer_id": "eq", "principal": 10000.0, "rate_week": 0.052 / 52, "weeks_left": 10}
    new = finance.week_close(spec(), state(cash=50000, loans=[loan]), [], [])
    assert new["cash"] == pytest.approx(50000 - 10 - 1000)  # intérêts 10 euros, capital 1 000 euros
    assert new["finance"]["loans"][0]["principal"] == 9000 and new["finance"]["loans"][0]["weeks_left"] == 9


def test_finance_cost_sums_agios_interest_and_penalties_net() -> None:
    loan = {"id": "l1", "offer_id": "ct", "principal": 26000.0, "rate_week": 0.001, "weeks_left": 5}
    late_in = _due("r1-1", "c1", 36500, 10, late=True, terms=8)  # reçoit 551
    s = state(cash=-40000, week=10, loans=[loan], receivables=[late_in])
    new = finance.week_close(spec(), s, [], [])
    # cash : -40 000 + 36 500 + 551 - 26 (intérêts) = -2 975 ; agios 2,975 -> 2,98 ; coût = 26 + 2,98 - 551
    assert new["finance"]["finance_cost"] == pytest.approx(26 + 2.98 - 551, abs=0.01)


def test_forecast_and_pilot_dun_then_borrow_on_the_worst_week_of_twelve() -> None:
    s = state(cash=-2000, week=4, receivables=[_due("r1-1", "c1", 3000, 5), _due("r1-2", "c1", 9000, 7, late=True),
                                              _due("r2-1", "c1", 7000, 6)],
              payables=[_due("p1-1", "s1", 4000, 5)])  # fmt: skip
    # semaines 4 et 5 : -2 000 + 3 000 (la créance en retard et celle de la semaine 6 sont exclues) - 4 000 - 2 x 2 000
    assert finance.forecast_cash(SPEC, s, 2, 2000) == -7000
    # pire point sur les 9 semaines restantes : -2 000 + 10 000 - 4 000 - 18 000 + 8 985 (relance nette de 15 euros)
    # = -5 015 ; encaisse de sécurité S = 2 000 : manque 7 015, arrondi à 8 000
    assert finance.pilot(SPEC, s, set(), 2000) == [
        {"action": "relancer_client", "values": {"receivable": "r1-2"}},
        {"action": "emprunter", "values": {"offer": "ct", "amount": 8000}},
    ]


def test_pilot_does_nothing_when_cash_holds_and_respects_played_actions() -> None:
    assert finance.pilot(SPEC, state(cash=50000), set(), 500) == []
    poor = state(cash=-9000, week=2, receivables=[_due("r1-1", "c1", 100, 9, late=True)])
    assert finance.pilot(SPEC, poor, {"emprunter", "relancer_client"}, 500) == []
    running = state(cash=-9000, week=2, loans=[{"id": "l1", "offer_id": "ct", "principal": 5000, "rate_week": 0.001,
                                                "weeks_left": 6}])  # fmt: skip
    assert finance.pilot(SPEC, running, set(), 500) == []  # une offre à la fois


def test_pilot_loan_is_capped_rounded_up_and_starts_in_week_two() -> None:
    assert finance.pilot(SPEC, state(cash=-100000, week=2), set(), 0)[0]["values"]["amount"] == 50000
    assert finance.pilot(SPEC, state(cash=-5300, week=2), set(), 0)[0]["values"]["amount"] == 6000
    assert finance.pilot(SPEC, state(cash=-100000), set(), 0) == []  # semaine 1 : pas de crédit


def test_pilot_safety_cash_adds_last_weeks_material() -> None:
    # S = C + M = 500 + 1 500 ; 11 semaines restantes : F(11) = 1 000 - 5 500 = -4 500, moins 4 x 1 500 de matière
    # (délai fournisseur de 7 semaines) = -10 500 ; manque 12 500, arrondi à 13 000 ; sans matière : 5 000
    s = state(cash=1000, week=2)
    assert finance.pilot(SPEC, s, set(), 500, 1500)[0]["values"]["amount"] == 13000
    assert finance.pilot(SPEC, s, set(), 500)[0]["values"]["amount"] == 5000


def test_pilot_discounts_a_far_invoice_when_cash_holds_this_week_else_factors_it() -> None:
    small = spec(loan_offers=[FIN["loan_offers"][0] | {"max_principal": 1000.0}, FIN["loan_offers"][1]])
    far = _due("r1-1", "c1", 20000, 8)
    ok = finance.pilot(small, state(cash=2000, week=2, receivables=[far]), set(), 1000, 0)
    assert [a["action"] for a in ok] == ["emprunter", "proposer_escompte"]  # F(1) = 1 000 >= S
    tight = finance.pilot(small, state(cash=0, week=2, receivables=[far]), set(), 1000, 0)
    assert [a["action"] for a in tight] == ["emprunter", "affacturer"]  # F(1) = -1 000 < S
    near = finance.pilot(small, state(cash=2000, week=2, receivables=[_due("r1-1", "c1", 20000, 5)]), set(), 1000, 0)
    assert [a["action"] for a in near] == ["emprunter", "affacturer"]  # échéance <= w + 3 : pas d'escompte


def test_a_prepaid_receivable_is_never_drawn_late() -> None:
    always_late = spec(customer_late_share=1.0)
    paid = finance.week_close(
        always_late, state(week=8, receivables=[_due("r1-1", "c1", 500, 8) | {"prepaid": True}]), [], []
    )
    assert paid["cash"] == 500 and paid["finance"]["receivables"] == []
    late = finance.week_close(always_late, state(week=8, receivables=[_due("r1-1", "c1", 500, 8)]), [], [])
    assert late["cash"] == 0 and late["finance"]["receivables"][0]["late"]


def test_indicators() -> None:
    loan = {"id": "l1", "offer_id": "ct", "principal": 20000.0, "rate_week": 0.001, "weeks_left": 4}
    eq = {"id": "l2", "offer_id": "eq", "principal": 9000.0, "rate_week": 0.001, "weeks_left": 4}
    s = state(cash=30000, receivables=[_due("r1-1", "c1", 33600, 9)], payables=[_due("p1-1", "s1", 9600, 9)],
              loans=[loan, eq], agios=12.4, finance_cost=99.6)  # fmt: skip
    got = finance.indicators(SPEC, s, weeks=4, revenue=67200, purchases=19200, stock_value=5000)
    assert got == {"net_cash": 10000, "wcr_days": 12.1, "dso": 14.0, "dpo": 14.0, "agios": 12, "finance_cost": 100}
    assert finance.indicators(SPEC, s, 0, 0, 0, 0)["dso"] == 0  # dénominateur nul
