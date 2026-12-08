"""Génération du pack finance (D2, étape 4) : section `finance` de la spec, provenance, citations héritées de l'usine,
critères et règles de `apply_rules`. Le moteur (handlers, vue publique) est l'étape 5."""

import math

import pytest

from gmix.game.generation import autopilot_check, generate
from gmix.game.spec import GameParams, default_params, load_pack


def make(difficulty="equilibre", seed=5, **changes):
    return generate(GameParams(**default_params("finance_entreprise") | {"difficulty": difficulty, "seed": seed}
                               | changes))  # fmt: skip


def test_generation_is_deterministic() -> None:
    assert make(seed=7) == make(seed=7)


def test_inherited_values_are_cited_from_the_base_domain() -> None:
    spec = make()
    sourced = [k for k, p in spec["provenance"].items() if p["status"] == "source"]
    assert all(spec["provenance"][k].get("citation") for k in sourced)  # aucune fiche introuvable, aucun vide
    own = spec["provenance"]["finance.recovery_fee"]
    assert "D441-5" in own["citation"]  # fiche du domaine finance-entreprise
    inherited = next(k for k in sourced if k.startswith(("pilotage.", "machine.", "fournisseur.", "stock_mp.")))
    assert spec["provenance"][inherited]["citation"]  # fiche du domaine supply-chain


def test_finance_section_follows_the_difficulty_and_the_revenue() -> None:
    for difficulty, (cust, supp, share, late_weeks) in {
        "decouverte": (30, 45, 0.3, 2), "equilibre": (45, 45, 0.5, 2), "expert": (60, 30, 0.6, 5),
    }.items():  # fmt: skip
        fin = make(difficulty)["finance"]
        assert (fin["customer_terms_days"], fin["supplier_terms_days"]) == (cust, supp)
        assert (fin["customer_late_share"], fin["customer_late_weeks"]) == (share, late_weeks)
    spec = make("equilibre")
    weekly = sum(p["demand"] * p["price"] for p in spec["products"])
    factor = load_pack("finance_entreprise")["difficulties"]["equilibre"]["overdraft_weeks"]
    assert spec["finance"]["overdraft_limit"] == math.floor(factor * weekly / 1000) * 1000
    ct = spec["finance"]["loan_offers"][0]
    assert ct["max_principal"] == math.floor(3 * weekly / 1000) * 1000


def test_agios_rate_is_the_overdraft_rate_over_52() -> None:
    spec = make()
    assert spec["economy"]["interest_rate_week"] == pytest.approx(0.0495 / 52)
    assert spec["provenance"]["economy.interest_rate_week"]["status"] == "source"
    assert "overdraft_rate_year" not in spec["finance"]


def test_investments_are_scaled_by_the_number_of_lines() -> None:
    one, two = make(options={"lines": 1}), make(options={"lines": 2})
    capex = load_pack("finance_entreprise")["values"]["finance.dossier_soudage.capex"]["value"]
    by_id = {i["id"]: i for i in two["finance"]["investments"]}
    assert (by_id["soudage"]["capex"], by_id["soudage"]["all_lines"]) == (2 * capex, True)
    assert one["finance"]["investments"][0]["capex"] == capex and by_id["soudage"]["machine_id"] == "l1-m3"
    equip = next(o for o in two["finance"]["loan_offers"] if o["kind"] == "emprunt")
    assert equip["max_principal"] == 2 * capex  # plafond du prêt d'équipement = capex du dossier de soudage


def test_provenance_keys_of_the_finance_numbers() -> None:
    prov = make()["provenance"]
    for key in ("finance.customer_terms_days", "finance.overdraft_limit", "finance.late_penalty_rate_year",
                "finance.loan_offers.ct.rate_year", "finance.loan_offers.equipement.max_principal",
                "finance.investments.soudage.capex", "finance.investments.decoupe.annual_cash_flow"):  # fmt: skip
        assert key in prov, key


@pytest.mark.parametrize("difficulty", ["decouverte", "equilibre", "expert"])
def test_criteria_rules_and_targets(difficulty: str) -> None:
    spec = make(difficulty)
    crit = {c["id"]: c for c in spec["criteria"]}
    assert list(crit) == ["stockouts", "net_cash", "dso", "finance_cost"]  # ordre du pack, ni otif ni trs ni cash
    fin = spec["finance"]
    pack = load_pack("finance_entreprise")
    margin = pack["targets"]["dso_margin_days"]
    final = autopilot_check(spec)["final_kpis"]  # partie du pilote, étape 5
    assert crit["dso"]["target"] == max(fin["customer_terms_days"] + margin, math.ceil(final["dso"]))
    assert crit["dso"]["partial"] == crit["dso"]["target"] + pack["criteria"]["dso"]["margin"][difficulty]
    pilot_cost = final["finance_cost"]
    assert crit["net_cash"]["op"] == ">=" and crit["net_cash"]["target"] <= final["net_cash"]  # cible sous le pilote
    assert crit["finance_cost"]["op"] == "<="
    assert (crit["finance_cost"]["partial"] is not None) == (pilot_cost > 0)  # pas de partiel sans coût au pilote
    rules = {r["id"]: r["text"] for r in spec["game_rules"]}
    assert f"{crit['dso']['target']:g} jours" in rules["objectifs"]
    assert "12,4 %" in rules["penalites"] and "40 €" in rules["penalites"]
    assert f"{fin['customer_terms_days']} jours" in rules["ventes_a_credit"]
    assert not any("{" in text for text in rules.values())


def test_finance_targets_follow_the_pilot_cost_and_gain() -> None:
    from gmix.game.generation import apply_rules

    spec = make()
    pack = load_pack("finance_entreprise")
    start = spec["economy"]["initial_cash"]
    out = apply_rules(spec, pack, {"net_cash": start + 10000, "finance_cost": 1000, "dso": 0.0})
    crit = {c["id"]: c for c in out["criteria"]}
    assert crit["net_cash"]["target"] == round(start + 0.6 * 10000, -2) and crit["net_cash"]["partial"] == start
    # sous le départ : cible = pilote - 40 % de l'écart, à la centaine inférieure ; partiel = pilote - 100 % de l'écart
    loss = apply_rules(spec, pack, {"net_cash": start - 12345, "finance_cost": 1000, "dso": 0.0})
    net = {c["id"]: c for c in loss["criteria"]}["net_cash"]
    assert net["target"] == math.floor((start - 12345 - 0.4 * 12345) / 100) * 100
    assert net["partial"] == start - 2 * 12345
    assert (crit["finance_cost"]["target"], crit["finance_cost"]["partial"]) == (1000, 1500)
    flat = apply_rules(spec, pack, {"net_cash": start, "finance_cost": 0, "dso": 0.0})
    assert {c["id"]: c for c in flat["criteria"]}["net_cash"]["partial"] is None  # écart nul : pas de partiel
    assert {c["id"]: c for c in flat["criteria"]}["net_cash"]["target"] == start


def test_usine_pack_keeps_its_four_criteria_and_no_finance() -> None:
    spec = generate(GameParams(pack="usine", theme="industrie", modules=["pilotage"], weeks=6, seed=5))
    assert "finance" not in spec or spec["finance"] is None
    assert [c["id"] for c in spec["criteria"]] == ["otif", "trs", "stockouts", "cash"]


def test_finance_panel_sources_exist_only_with_the_finance_section(monkeypatch: pytest.MonkeyPatch) -> None:
    from pydantic import ValidationError

    from gmix.game.spec import SimSpec

    spec = make()
    SimSpec.model_validate(spec)
    # les autres erreurs d'une spec sans finance (critères, actions) ne doivent pas masquer celle des panneaux, que
    # `SimSpec` tronque à dix messages
    monkeypatch.setattr(SimSpec, "_criteria_errors", lambda self: [])
    monkeypatch.setattr(SimSpec, "_finance_errors", lambda self: [])
    with pytest.raises(ValidationError, match="source inconnue finance.receivables"):
        SimSpec.model_validate(spec | {"finance": None})


def test_dso_target_never_below_the_pilot() -> None:  # D3-13 : graine 14, DSO du pilote 43,4 j pour une cible de 43
    spec = make("decouverte", seed=14, events="frequents")
    dso = autopilot_check(spec)["final_kpis"]["dso"]
    target = next(c for c in spec["criteria"] if c["id"] == "dso")["target"]
    assert target >= dso and target == max(spec["finance"]["customer_terms_days"] + 13, math.ceil(dso))


def test_required_module_missing_is_refused() -> None:
    from gmix.game.engine import GameRuleError

    modules = [m for m in default_params("finance_entreprise")["modules"] if m != "financement"]
    with pytest.raises(GameRuleError, match="financement"):
        make(modules=modules)


def test_d3_14_finished_order_with_parts_at_qc_is_kept() -> None:  # KeyError 'of66' : graine 5, 3 lignes
    assert make("decouverte", options={"lines": 3})["factory"]
