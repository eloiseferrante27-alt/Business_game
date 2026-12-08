"""ADR 0014 d.6 : contrat Verification (exemples 1 à 3) et bornes de génération (exemple 4)."""

import json
from pathlib import Path

import pytest
from pydantic import ValidationError

from gmix.game.generation import generate
from gmix.game.spec import CheckResult, GameParams, SimSpec, Verification, load_pack

IDS = [f"F{i}" for i in range(1, 11)]
FIXTURES = Path(__file__).parents[2] / "godot" / "scenes" / "tools" / "fixtures"


def _checks(**overrides: dict) -> dict:
    return {i: {"ok": True, "ms": 1, **overrides.get(i, {})} for i in IDS}


def _verification(checks: dict | None = None, **fields) -> Verification:
    checks = checks or _checks()
    return Verification.model_validate(
        {"checks": checks, "ok": all(c["ok"] for c in checks.values()), "ms": 5, **fields}
    )


def test_ten_ok_checks_round_trip_without_losing_a_key() -> None:
    v = _verification()
    assert v.level == 0 and v.rounds == 0 and v.spec_version is None
    dumped = v.model_dump(mode="json")
    assert set(dumped["checks"]) == set(IDS) and Verification.model_validate(dumped).model_dump(mode="json") == dumped


def test_missing_check_is_refused() -> None:
    checks = _checks()
    del checks["F10"]
    with pytest.raises(ValidationError, match="contrôles manquants : F10"):
        _verification(checks)


def test_inconsistent_ok_is_refused() -> None:
    checks = _checks(F3={"ok": False, "section": "world", "errors": ["x"]})
    with pytest.raises(ValidationError, match="ok incohérent"):
        Verification.model_validate({"checks": checks, "ok": True, "ms": 1})
    assert _verification(checks).ok is False


@pytest.mark.parametrize(
    "bad",
    [
        {"F1": {"ok": False, "errors": ["e"] * 21}},
        {"F1": {"ok": False, "errors": ["e" * 301]}},
        {"F1": {"ok": False, "section": "monde"}},
    ],
)
def test_check_result_bounds(bad: dict) -> None:
    with pytest.raises(ValidationError):
        _verification(_checks(**bad))


def test_check_result_limits_are_inclusive() -> None:
    assert CheckResult(ok=False, errors=["e" * 300] * 20, ms=0).ok is False


@pytest.mark.parametrize("bad", [{"level": 5}, {"rounds": 4}, {"ms": -1}])
def test_verification_bounds(bad: dict) -> None:
    with pytest.raises(ValidationError):
        _verification(**bad)


def _bound_params(pack_id: str) -> list[GameParams]:
    pack = load_pack(pack_id)
    limits = pack["limits"]
    base = {"pack": pack_id, "theme": next(iter(pack["themes"])), "modules": list(pack["modules"])}
    cases = [{}, {k: v[1] for k, v in limits.items()}]
    cases += [{k: v[i]} for k, v in limits.items() for i in (0, 1, 2)]
    return [GameParams.model_validate({**base, **c}) for c in cases]


@pytest.mark.parametrize("pack_id", ["usine", "finance_entreprise"])
def test_generate_at_every_limit_reads_back_without_loss(pack_id: str) -> None:
    for params in _bound_params(pack_id):
        spec = generate(params)
        assert set(SimSpec.model_validate(spec).model_dump(mode="json")) >= set(spec)


@pytest.mark.parametrize("path", sorted(FIXTURES.glob("*_spec.json")), ids=lambda p: p.name)
def test_godot_fixtures_stay_valid(path: Path) -> None:
    SimSpec.model_validate(json.loads(path.read_text(encoding="utf-8")))
