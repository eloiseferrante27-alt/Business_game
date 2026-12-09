"""Intégrité d'un monde enrichi et couverture réelle des droits du scénario solo."""
import copy
from collections import Counter

import pytest

from gmix.game import engine
from gmix.game.generation import generate
from gmix.game.learning import template_spec
from gmix.game.layout import check_placement
from gmix.game.spec import GameParams, SimSpec, load_pack


@pytest.mark.parametrize("seed", [7, 42, 99])
def test_dense_world_preserves_equipment_and_passages(seed):
    params = dict(pack="usine", theme="industrie", seed=seed, weeks=6, modules=["pilotage", "production", "maintenance"])
    plain = generate(GameParams(**params, options={"lines": 2, "monde_dense": 0}))
    rich = generate(GameParams(**params, options={"lines": 2, "monde_dense": 1}))
    SimSpec.model_validate(rich)
    assert check_placement(rich, load_pack("usine")) == []
    base = {o["id"]: o for o in plain["world"]["objects"]}
    added = {o["id"]: o for o in rich["world"]["objects"]}
    assert all(added[key] == obj for key, obj in base.items())
    assert len(added) >= len(base) + 40
    yards = [o for o in added.values() if o["id"].startswith("yard.dense.")]
    assert len(yards) >= 15
    assert len({o["asset"] for o in yards}) >= 7
    # Une retouche qui place un conteneur sur la route est refusée au rechargement.
    broken = copy.deepcopy(rich)
    extra = next(o for o in broken["world"]["objects"] if o["id"].startswith("yard.dense."))
    route = broken["world"]["links"][0]["points"]
    extra["position"] = [(route[0][i] + route[1][i]) / 2 for i in (0, 1)]
    assert any("obstrue une voie" in e for e in check_placement(broken, load_pack("usine")))


def test_sauver_livraisons_has_valid_solo_and_team_ownership():
    spec, warnings = template_spec("sauver_livraisons")
    SimSpec.model_validate(spec)
    assert warnings == []
    assert spec["params"]["players_min"] == 1
    actions = {a["id"] for m in spec["modules"] for a in m["actions"]}
    assert engine.role_plan(spec, 1) == ["responsable_usine"]
    for players in range(1, 6):
        ownership = Counter(a for role in engine.role_plan(spec, players) for a in engine.role_actions(spec, role))
        assert dict(ownership) == dict.fromkeys(actions, 1)
