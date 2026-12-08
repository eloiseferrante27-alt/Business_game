"""Pack finance dans la partie d'usine (D2, étape 5a ; annexe 0013 §4 et §4 bis) : six actions (un cas permis, un cas
refusé chacune), semaine, pilote, vue publique et débrief. Faits des agents et VAN mesurée : étape 5b."""

import copy
import re
from functools import cache
from typing import Any

import pytest

from gmix.game import engine, factory_game, finance
from gmix.game.engine import GameRuleError
from gmix.game.generation import autopilot_check, generate
from gmix.game.spec import FINANCE_INDICATORS, PUBLIC_ROOTS, GameParams, default_params

MODULE = {"proposer_escompte": "credit_clients", "relancer_client": "credit_clients", "affacturer": "financement",
          "payer_fournisseur": "fournisseurs", "emprunter": "financement", "investir": "investissement"}  # fmt: skip


@cache
def _spec(difficulty: str = "decouverte") -> str:
    import json

    return json.dumps(generate(GameParams(**default_params("finance_entreprise") | {"difficulty": difficulty,
                                                                                     "seed": 5})))  # fmt: skip


def spec_of(difficulty: str = "decouverte") -> dict[str, Any]:
    import json

    return json.loads(_spec(difficulty))


def due(due_id: str, amount: float, due_week: int, *, late: bool = False, terms: int | None = None) -> dict[str, Any]:
    return {"id": due_id, "counterparty": "c1", "amount": amount, "due_week": due_week,
            "terms_week": terms or due_week, "late": late}  # fmt: skip


@pytest.fixture
def game() -> tuple[dict[str, Any], dict[str, Any]]:
    spec = spec_of()
    state = engine.start(spec, engine.initial_state(spec))
    state["week"] = 4
    return spec, state


def act(spec: dict[str, Any], state: dict[str, Any], action: str, **values: Any) -> tuple[dict[str, Any], str]:
    return engine.act(spec, state, MODULE[action], action, values, actor={"role": None}, manager=True)


def refused(spec: dict[str, Any], state: dict[str, Any], action: str, message: str, **values: Any) -> None:
    with pytest.raises(GameRuleError, match=message):
        act(spec, state, action, **values)


def test_every_finance_action_has_a_handler_in_its_module() -> None:
    spec = spec_of()
    declared = {(m["id"], a["id"]) for m in spec["modules"] for a in m["actions"] if a["id"] in MODULE}
    assert declared == {(m, a) for a, m in MODULE.items()}
    assert all(key in engine._HANDLERS for key in declared)


# --- les six actions ------------------------------------------------------------------------------------------------


def test_proposer_escompte(game) -> None:
    spec, state = game
    state["finance"]["receivables"] = [due("r1-1", 10000, 9), due("r1-2", 500, 5), due("r1-3", 800, 9, late=True)]
    new, summary = act(spec, state, "proposer_escompte", receivable="r1-1")
    rate = spec["finance"]["discount_rate"]
    r = next(x for x in new["finance"]["receivables"] if x["id"] == "r1-1")
    assert (r["amount"], r["due_week"]) == (round(10000 * (1 - rate), 2), 5)
    assert r["prepaid"] is True  # escompte = paiement anticipé : payée en w + 1, sans tirage de retard
    assert new["finance"]["finance_cost"] == round(10000 * rate, 2) and "escomptée" in summary
    refused(spec, state, "proposer_escompte", "relancez-la", receivable="r1-3")  # en retard
    refused(spec, state, "proposer_escompte", "n'avancerait rien", receivable="r1-2")  # payée la semaine prochaine
    refused(spec, state, "proposer_escompte", "choix inconnu", receivable="r9-9")


def test_relancer_client(game) -> None:
    spec, state = game
    state["finance"]["receivables"] = [due("r1-1", 800, 7, late=True), due("r1-2", 800, 7),
                                       due("r1-3", 800, 4, late=True)]  # fmt: skip
    new, _ = act(spec, state, "relancer_client", receivable="r1-1")
    assert next(r for r in new["finance"]["receivables"] if r["id"] == "r1-1")["due_week"] == 4  # semaine en cours
    assert new["cash"] == round(state["cash"] - spec["finance"]["dunning_cost"], 2)
    assert new["finance"]["finance_cost"] == 0  # relances exclues du coût du financement
    refused(spec, state, "relancer_client", "pas en retard", receivable="r1-2")
    refused(spec, state, "relancer_client", "déjà exigible", receivable="r1-3")


def test_affacturer(game) -> None:
    spec, state = game
    state["finance"]["receivables"] = [due("r1-1", 10000, 9, late=True)]
    new, _ = act(spec, state, "affacturer", receivable="r1-1")
    fee = round(10000 * spec["finance"]["factoring_fee_rate"], 2)
    assert new["cash"] == round(state["cash"] + 10000 - fee, 2) and new["finance"]["receivables"] == []
    assert new["finance"]["finance_cost"] == fee
    refused(spec, new, "affacturer", "choix inconnu", receivable="r1-1")  # déjà cédée


def test_payer_fournisseur(game) -> None:
    spec, state = game
    fin = spec["finance"]
    state["finance"]["payables"] = [due("p1-1", 8000, 9), due("p1-2", 6000, 2, late=True, terms=2)]
    new, _ = act(spec, state, "payer_fournisseur", payable="p1-1")  # à échoir : avec escompte
    saved = round(8000 * fin["discount_rate"], 2)
    assert new["cash"] == round(state["cash"] - 8000 + saved, 2) and new["finance"]["finance_cost"] == -saved
    late, _ = act(spec, state, "payer_fournisseur", payable="p1-2")  # en retard : sans escompte, avec pénalités
    extra = finance.late_charges(spec, 4, state["finance"]["payables"][1])
    assert extra > fin["recovery_fee"] - 1e-9 and late["cash"] == round(state["cash"] - 6000 - extra, 2)
    assert late["finance"]["penalties"] == pytest.approx(-extra, abs=0.005)
    assert late["finance"]["finance_cost"] == pytest.approx(extra, abs=0.005)
    state["cash"] = -fin["overdraft_limit"] + 100
    refused(spec, state, "payer_fournisseur", "Découvert dépassé", payable="p1-1")
    state["cash"] = -fin["overdraft_limit"] + 6000 + extra - 1  # la pénalité compte dans le test du découvert
    refused(spec, state, "payer_fournisseur", "Découvert dépassé", payable="p1-2")


def test_emprunter(game) -> None:
    spec, state = game
    ct = next(o for o in spec["finance"]["loan_offers"] if o["kind"] == "credit_court_terme")
    new, _ = act(spec, state, "emprunter", offer=ct["id"], amount=10000)
    loan = new["finance"]["loans"][0]
    assert new["cash"] == state["cash"] + 10000 and loan["principal"] == 10000 and loan["weeks_left"] == ct["weeks"]
    assert loan["rate_week"] == pytest.approx(ct["rate_year"] / 52)
    refused(spec, new, "emprunter", "déjà en cours", offer=ct["id"], amount=1000)
    refused(spec, state, "emprunter", "plafonnée", offer=ct["id"], amount=int(ct["max_principal"]) + 1000)


def test_emprunter_equipment_loan_needs_an_investment_and_is_capped_by_its_capex(game) -> None:
    spec, state = game
    fin = spec["finance"]
    eq = next(o for o in fin["loan_offers"] if o["kind"] == "emprunt")
    refused(spec, state, "emprunter", "réalisez d'abord un investissement", offer=eq["id"], amount=1000)
    capex = next(i["capex"] for i in fin["investments"] if i["machine_id"] == "l1-m3")
    state["cash"] = 100000
    done, _ = act(spec, state, "investir", investment="soudage")
    cap = min(eq["max_principal"], capex)
    ok, _ = act(spec, done, "emprunter", offer=eq["id"], amount=int(cap) // 1000 * 1000)
    assert ok["finance"]["loans"][0]["offer_id"] == eq["id"]
    refused(spec, done, "emprunter", "plafonnée", offer=eq["id"], amount=int(cap) // 1000 * 1000 + 1000)


def test_the_equipment_loan_ceiling_deducts_what_was_already_borrowed(game) -> None:
    spec, state = game
    fin = spec["finance"]
    eq = next(o for o in fin["loan_offers"] if o["kind"] == "emprunt")
    state["cash"] = 100000
    done, _ = act(spec, state, "investir", investment="decoupe")  # seul ce dossier : pas le plafond du soudage
    capex = next(i["capex"] for i in fin["investments"] if i["id"] == "decoupe")
    refused(spec, done, "emprunter", "plafonnée", offer=eq["id"], amount=int(capex) + 1000)
    done["finance"]["borrowed"] = {eq["id"]: capex - 1000}  # déjà emprunté puis remboursé
    refused(spec, done, "emprunter", "plafonnée", offer=eq["id"], amount=2000)
    ok, _ = act(spec, done, "emprunter", offer=eq["id"], amount=1000)
    assert ok["finance"]["borrowed"][eq["id"]] == capex


def test_a_manual_material_order_may_use_the_overdraft_like_the_pilot(game) -> None:
    spec, state = game
    offer = spec["offers"][0]
    values = {"offer": offer["id"], "pallets": offer["min_order"]}
    state["cash"] = 0
    spec["finance"]["overdraft_limit"] = 0.0
    with pytest.raises(GameRuleError, match="Trésorerie insuffisante"):
        factory_game._h_order(spec, copy.deepcopy(state), values)  # pas de module pilotage ici : handler direct
    spec["finance"]["overdraft_limit"] = 1e9
    new = copy.deepcopy(state)
    factory_game._h_order(spec, new, values)
    assert new["fs"] != state["fs"]


def test_advance_hands_last_weeks_costs_and_material_to_the_finance_pilot(game, monkeypatch) -> None:
    spec, state = game
    state["week"], seen = 1, []
    monkeypatch.setattr(finance, "pilot", lambda sp, st, played, weekly, mp=0.0: seen.append((weekly, mp)) or [])
    state = engine.advance(spec, state, autopilot_all=True)
    state = engine.advance(spec, state, autopilot_all=True)
    assert seen[0] == (0.0, 0.0) and seen[1][0] > 0 and seen[1][1] > 0


def test_investir_pays_the_capex_and_improves_the_machine_from_next_week(game) -> None:
    spec, state = game
    fin = spec["finance"]
    inv = next(i for i in fin["investments"] if i["id"] == "soudage")
    new, _ = act(spec, state, "investir", investment="soudage")
    assert new["cash"] == round(state["cash"] - inv["capex"], 2)
    assert new["finance"]["investments"] == [{"id": "soudage", "week": 4}]
    before = {m["id"]: m for m in factory_game._plant(spec, new).machines}
    new["week"] = 5
    after = {m["id"]: m for m in factory_game._plant(spec, new).machines}
    assert before["l1-m3"]["defect_rate"] == next(m for m in spec["factory"]["machines"] if m["id"] == "l1-m3")[
        "defect_rate"]  # fmt: skip
    for mid, m in after.items():
        base = next(x for x in spec["factory"]["machines"] if x["id"] == mid)
        k = 0.3 if base["rank"] == 3 else 1.0  # `all_lines` : toutes les machines de rang 3
        assert m["defect_rate"] == pytest.approx(base["defect_rate"] * k)
    refused(spec, new, "investir", "déjà réalisé", investment="soudage")
    state["cash"] = -fin["overdraft_limit"] + inv["capex"] - 1
    refused(spec, state, "investir", "Découvert dépassé", investment="soudage")


# --- semaine, vue publique, débrief ---------------------------------------------------------------------------------


def test_the_week_turns_sales_and_purchases_into_dues_and_publishes_the_indicators() -> None:
    spec = spec_of()
    state = engine.start(spec, engine.initial_state(spec))
    state = engine.advance(spec, state, autopilot_all=True)
    f = state["finance"]
    assert f["receivables"] and f["payables"]  # ni encaissé ni payé comptant
    assert f["receivables"][0]["due_week"] == 1 + 5  # 30 jours -> 5 semaines
    assert f["payables"][0]["amount"] == state["last"]["costs"]["mp"]
    assert state["totals"]["revenue"] == pytest.approx(sum(r["amount"] for r in f["receivables"]), abs=1)
    assert set(FINANCE_INDICATORS) <= set(state["history"][-1])
    assert set(FINANCE_INDICATORS) <= set(state["last"]["kpis"])
    view = engine.public_state(spec, state)
    assert set(view) == PUBLIC_ROOTS | {"finance"} and set(FINANCE_INDICATORS) <= set(view["kpis"])
    assert view["finance"]["receivables"][0]["status"] == "a_echoir"
    first = engine.public_state(spec, engine.start(spec, engine.initial_state(spec)))
    assert [first["kpis"][k] for k in FINANCE_INDICATORS] == [None] * 6  # avant la première semaine


def test_the_public_view_has_the_contract_shape() -> None:
    spec = spec_of()
    state = engine.start(spec, engine.initial_state(spec))
    state["finance"]["receivables"] = [due("r2-1", 100.456, 9), due("r1-1", 50, 7, late=True, terms=5)]
    state["finance"]["loans"] = [{"id": "ct-1", "offer_id": "ct", "principal": 5000.0, "rate_week": 0.0007,
                                  "weeks_left": 8}]  # fmt: skip
    state["week"] = 7
    view = engine.public_state(spec, state)["finance"]
    assert [r["id"] for r in view["receivables"]] == ["r1-1", "r2-1"]  # (due_week, id)
    assert view["receivables"][0] == {"id": "r1-1", "counterparty": "c1", "amount": 50, "due_week": 7,
                                      "status": "en_retard", "days_late": 14, "prepaid": False}  # fmt: skip
    assert view["receivables"][1]["amount"] == 100.46 and view["receivables"][1]["days_late"] == 0
    ct = next(o for o in spec["finance"]["loan_offers"] if o["id"] == "ct")
    assert view["loans"] == [{"id": "ct-1", "offer_id": "ct", "label": ct["label"], "kind": ct["kind"],
                              "principal": 5000.0, "rate_year": round(ct["rate_year"] * 100, 2),
                              "weeks_left": 8}]  # fmt: skip
    d = view["dossiers"][0]
    assert set(d) == {"id", "label", "capex", "annual_cash_flow", "life_years", "npv", "done", "week"}
    assert d["done"] is False and d["week"] is None
    assert d["npv"] == round(finance.npv(d["capex"], d["annual_cash_flow"], d["life_years"],
                                         spec["finance"]["discount_rate_year"]), 2)  # fmt: skip
    assert view["overdraft_limit"] == spec["finance"]["overdraft_limit"]
    assert set(view["targets"]) == {c["id"] for c in spec["criteria"] if c["id"] in FINANCE_INDICATORS}
    assert set(view) == {"receivables", "payables", "loans", "dossiers", "overdraft_limit", "agios", "finance_cost",
                         "targets"}  # fmt: skip


def test_every_panel_source_and_target_resolves_after_two_weeks() -> None:
    spec = spec_of()
    state = engine.start(spec, engine.initial_state(spec))
    for _ in range(2):
        state = engine.advance(spec, state, autopilot_all=True)
    view = engine.public_state(spec, state)

    def resolve(path: str) -> Any:
        node: Any = view
        for part in path.split("."):
            assert part in node, path
            node = node[part]
        return node

    for panel in spec["panels"]:
        resolve(panel["source"])
        for column in panel["columns"]:
            if column.get("target"):
                resolve(column["target"])


def test_the_late_share_event_reaches_the_week_close(monkeypatch: pytest.MonkeyPatch) -> None:
    spec = spec_of()
    event = next(e for e in spec["events"] if "late_share" in e["effects"])
    assert "late_share" in factory_game.EVENT_EFFECTS and "late_share" not in factory_game.SIM_EFFECTS
    seen = []
    real = finance.week_close
    monkeypatch.setattr(finance, "week_close", lambda *a, **k: seen.append(a[4]) or real(*a, **k))
    state = engine.start(spec, engine.initial_state(spec))
    state["event"] = event["id"]
    engine.advance(spec, state, autopilot_all=True)
    assert seen == [event["effects"]["late_share"]]


def test_the_pilot_dun_and_borrows_only_what_is_not_played(game) -> None:
    spec, state = game
    state["finance"]["receivables"] = [due("r1-1", 800, 9, late=True)]
    state["cash"] = -spec["finance"]["overdraft_limit"]  # trésorerie prévue sous la moitié du découvert
    auto = copy.deepcopy(state)
    factory_game._autopilot(spec, factory_game._plant(spec, auto), auto, set())
    assert auto["finance"]["receivables"][0]["due_week"] == 4 and auto["finance"]["loans"]
    played = copy.deepcopy(state)
    factory_game._autopilot(spec, factory_game._plant(spec, played), played, {"relancer_client", "emprunter"})
    assert played["finance"]["receivables"][0]["due_week"] == 9 and not played["finance"]["loans"]


@pytest.mark.parametrize("difficulty", ["decouverte", "equilibre", "expert"])
def test_the_pilot_plays_the_whole_game_and_the_debrief_reads_the_indicators(difficulty: str) -> None:
    spec = spec_of(difficulty)
    check = autopilot_check(spec)
    assert check["weeks"] == spec["meta"]["weeks"] and set(check["final_kpis"]) == {"net_cash", "dso", "finance_cost"}
    assert [c["id"] for c in check["criteria"]] == ["stockouts", "net_cash", "dso", "finance_cost"]
    assert autopilot_check(spec) is not None
    state = engine.start(spec, engine.initial_state(spec))
    while state["status"] == "running":
        state = engine.advance(spec, state, autopilot_all=True)
    debrief = engine.debrief(spec, state)
    finals = {k["id"]: k["final"] for k in debrief["kpis"]}
    assert all(finals[k] == state["history"][-1][k] for k in FINANCE_INDICATORS)
    shown = engine.public_state(spec, state)["finance"]["finance_cost"]
    assert shown == pytest.approx(state["finance"]["finance_cost"], abs=0.01)
    again = engine.start(spec, engine.initial_state(spec))
    while again["status"] == "running":
        again = engine.advance(spec, again, autopilot_all=True)
    assert again["history"] == state["history"]  # même graine, même partie


# --- faits des agents et VAN mesurée (étape 5b) ---------------------------------------------------------------------


def _facts_of(spec: dict[str, Any], state: dict[str, Any], key: str) -> list[str]:
    agent = next(a for a in spec["agents"] if a.get("facts") == key)
    return engine.public_state(spec, state)["briefings"][agent["id"]]["facts"]


@pytest.fixture
def played_game() -> tuple[dict[str, Any], dict[str, Any]]:
    spec = spec_of()
    state = engine.start(spec, engine.initial_state(spec))
    for _ in range(3):
        state = engine.advance(spec, state, autopilot_all=True)
    return spec, state


def _no_dotted_decimal(facts: list[str]) -> None:
    assert facts and not any(re.search(r"\d\.\d", f) for f in facts)  # nombres français : virgule décimale


def test_accounting_facts_say_receivables_late_invoices_debts_and_delays(played_game) -> None:
    spec, state = played_game
    state["finance"]["receivables"].append(due("r9-1", 1234, 2, late=True, terms=1))
    facts = _facts_of(spec, state, "finance_comptabilite")
    _no_dotted_decimal(facts)
    assert any("en retard pour 1 234 €" in f for f in facts) and any("à encaisser" in f for f in facts)
    assert any(f.startswith("DSO à ") and "DPO à " in f for f in facts)
    briefing = engine.public_state(spec, state)["briefings"]
    agent = next(a for a in spec["agents"] if a.get("facts") == "finance_comptabilite")
    assert briefing[agent["id"]]["urgent"] is True  # une créance en retard est urgente


def test_direction_facts_say_cash_wcr_costs_and_the_npv_of_each_file(played_game) -> None:
    spec, state = played_game
    facts = _facts_of(spec, state, "finance_direction")
    _no_dotted_decimal(facts)
    assert facts[0].startswith("Trésorerie de ") and any("BFR de " in f and "DSO" in f for f in facts)
    assert any(f.startswith("Coût net du financement") for f in facts)  # D3-10
    dossier = engine.public_state(spec, state)["finance"]["dossiers"][0]
    assert any(f"Dossier « {dossier['label']} »" in f and engine.money(dossier["npv"]) in f for f in facts)
    state["cash"] = -spec["finance"]["overdraft_limit"] * 0.9
    agent = next(a for a in spec["agents"] if a.get("facts") == "finance_direction")
    assert engine.public_state(spec, state)["briefings"][agent["id"]]["urgent"] is True  # découvert à plus de 80 %


def test_bank_facts_say_overdraft_agios_offers_and_loans(played_game) -> None:
    spec, state = played_game
    ct = next(o for o in spec["finance"]["loan_offers"] if o["kind"] == "credit_court_terme")
    state["finance"]["loans"].append({"id": "ct-3", "offer_id": ct["id"], "principal": 5000.0, "rate_week": 0.0007,
                                      "weeks_left": 8})  # fmt: skip
    facts = _facts_of(spec, state, "finance_banque")
    _no_dotted_decimal(facts)
    assert facts[0].startswith(f"Découvert autorisé de {engine.money(spec['finance']['overdraft_limit'])}")
    assert any(
        f"{ct['label']} à {engine.num(ct['rate_year'] * 100, 2)} % par an" in f.replace("un taux nominal de ", "")
        for f in facts
    )
    assert any("Capital restant dû" in f and "5 000 €" in f for f in facts)
    assert any("taux nominal" in f for f in facts)  # D3-10
    agent = next(a for a in spec["agents"] if a.get("facts") == "finance_banque")
    assert engine.public_state(spec, state)["briefings"][agent["id"]]["urgent"] is False
    state["cash"] = -spec["finance"]["overdraft_limit"] - 1
    assert engine.public_state(spec, state)["briefings"][agent["id"]]["urgent"] is True  # découvert dépassé


def test_the_debrief_measures_the_npv_of_a_done_investment_from_two_replays() -> None:
    spec = spec_of()
    assert engine.debrief(spec, engine.start(spec, engine.initial_state(spec)))["investments"] == []
    state = engine.start(spec, engine.initial_state(spec))
    state = engine.advance(spec, state, autopilot_all=True)  # semaine 1 jouée, nous sommes en semaine 2
    state["cash"] += 30000  # le découvert ne couvre plus le dossier après une semaine de pilote
    state, _ = act(spec, state, "investir", investment="soudage")
    while state["status"] == "running":
        state = engine.advance(spec, state, autopilot_all=True)
    (row,) = engine.debrief(spec, state)["investments"]
    inv = next(i for i in spec["finance"]["investments"] if i["id"] == "soudage")
    assert set(row) == {"id", "label", "week", "weeks_measured", "npv_planned", "annual_cash_flow_measured",
                        "npv_measured", "text"}  # fmt: skip
    assert row["week"] == 2 and row["weeks_measured"] == spec["meta"]["weeks"] - 2
    assert row["npv_planned"] == round(
        finance.npv(
            inv["capex"],
            inv["annual_cash_flow"],
            inv["life_years"],
            spec["finance"]["discount_rate_year"],
            inv["residual_value"],
        ),
        2,
    )
    gap = sum(
        w - b
        for w, b in zip(
            factory_game._replay_margins(spec, ("soudage", 2))[2:],
            factory_game._replay_margins(spec, None)[2:],
            strict=True,
        )
    )
    flow = gap / row["weeks_measured"] * 52
    assert row["annual_cash_flow_measured"] == round(flow)
    assert row["npv_measured"] == round(
        finance.npv(inv["capex"], flow, inv["life_years"], spec["finance"]["discount_rate_year"], inv["residual_value"])
    )
    assert "extrapolé à l'année" in row["text"]
    late = copy.deepcopy(state)
    late["finance"]["investments"][0]["week"] = spec["meta"]["weeks"]  # investi la dernière semaine : rien à mesurer
    row = engine.debrief(spec, late)["investments"][0]
    assert row["npv_measured"] is None and row["text"] == "Investi trop tard pour être mesuré."


def test_replayed_margins_ignore_the_order_rhythm_so_the_measured_flow_stays_near_the_dossier() -> None:
    spec = spec_of()
    base, with_ = (factory_game._replay_margins(spec, i) for i in (None, ("soudage", 4)))
    assert base[:4] == with_[:4]
    flow = sum(w - b for w, b in zip(with_[4:], base[4:], strict=True)) / 8 * 52
    planned = next(i for i in spec["finance"]["investments"] if i["id"] == "soudage")["annual_cash_flow"]
    assert abs(flow) < 3 * planned  # avant correction : 9 fois (achats de matière non lissés)
