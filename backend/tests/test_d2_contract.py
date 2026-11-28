"""Contrat de la tranche D2, pack finance (annexe 0013 §4 bis, exemples 1 à 4). Les exemples 1 à 3 passent déjà
(spec.py est à jour) ; l'exemple 4 (génération du pack aux bornes) est en xfail strict jusqu'à l'étape 5 du plan :
quand elle passe, retirer le marqueur."""

from typing import Any

import pytest
from pydantic import ValidationError

from gmix.game.generation import generate
from gmix.game.spec import GameParams, SimSpec, default_params, load_pack

from .test_spec_0013 import DSO, finance_spec, refused
from .test_spec_contract import factory_spec, usine_pack  # noqa: F401

FINANCE_COST = {"id": "finance_cost", "label": "Coût du financement", "op": "<=", "target": 1000, "partial": 1500}


def test_example_1_finance_cost_needs_the_finance_section(usine_pack) -> None:  # noqa: F811
    raw = finance_spec()
    raw["criteria"] = [FINANCE_COST]
    assert SimSpec.model_validate(raw).criteria[0].id == "finance_cost"
    raw = factory_spec()
    raw["criteria"] = [FINANCE_COST]
    refused(raw, "critère finance_cost", "indicateur inconnu")


def test_example_2_investment_on_every_line(usine_pack) -> None:  # noqa: F811
    # la spec de test a 2 machines par ligne : rang 2 au lieu du rang 3 de l'annexe, même règle
    invest = {"id": "soudage", "label": "Soudage", "machine_id": "l1-m2", "all_lines": True, "capex": 1000,
              "life_years": 5, "annual_cash_flow": 300}  # fmt: skip
    assert SimSpec.model_validate(finance_spec(investments=[invest])).finance.investments[0].all_lines
    raw = finance_spec(investments=[invest])
    raw["factory"]["machines"] = [m for m in raw["factory"]["machines"] if m["id"] != "l2-m2"]
    refused(raw, "ligne l2 sans machine de rang 2")
    plain = finance_spec(investments=[{k: v for k, v in invest.items() if k != "all_lines"}])
    assert SimSpec.model_validate(plain).finance.investments[0].all_lines is False


def test_example_3_due_requires_terms_week() -> None:
    from gmix.game.spec import Due

    due = {"id": "r3-1", "counterparty": "c1", "amount": 16800, "due_week": 9, "late": True}
    assert Due(**due, terms_week=7).terms_week == 7
    with pytest.raises(ValidationError):
        Due(**due)


def _bounds_cases(pack: dict[str, Any]) -> list[dict[str, Any]]:
    """GameParams aux bornes : min, max, défaut de chaque clé de `limits` et de `params`, puis toutes au max."""
    base = default_params("finance_entreprise")
    keys = {k: v for k, v in pack["limits"].items() if k in ("weeks", "products", "suppliers", "clients", "buildings")}
    cases = [base | {k: b[i]} for k, b in keys.items() for i in (0, 1, 2)]
    for p in pack.get("params", []):
        cases += [base | {"options": base["options"] | {p["id"]: p[k]}} for k in ("min", "max", "default")]
    cases.append(base | {k: b[1] for k, b in keys.items()}
                 | {"options": {p["id"]: p["max"] for p in pack.get("params", [])}})  # fmt: skip
    return cases


@pytest.mark.xfail(strict=True, reason="D2 étape 5 : pack aligné (3), générateur finance (4), moteur (5)")
@pytest.mark.parametrize("difficulty", ["decouverte", "equilibre", "expert"])
def test_example_4_generate_at_every_bound(difficulty: str) -> None:
    load_pack.cache_clear()
    for case in _bounds_cases(load_pack("finance_entreprise")):
        spec = generate(GameParams(**case | {"difficulty": difficulty, "seed": 5}))
        validated = SimSpec.model_validate(spec)
        assert set(spec) <= set(type(validated).model_fields), set(spec) - set(type(validated).model_fields)
        assert validated.finance is not None
        assert "{" not in str(spec["game_rules"])


def test_dso_criterion_still_needs_finance_section(usine_pack) -> None:  # noqa: F811
    raw = factory_spec()
    raw["criteria"] = [DSO]
    refused(raw, "indicateur inconnu")
