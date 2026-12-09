"""T8 étape 4 (annexe 0013 §5 bis) : `trainer_sources` du débrief ; aucun chiffre de passage dans le moteur."""

import copy
import json
import re
from typing import Any

import pytest

from gmix.game import engine
from gmix.game.generation import generate
from gmix.game.spec import GameParams, default_params

DOC = "5b0c1d2e-0000-4000-8000-000000000001"
TEXT = "Un lot de 987 654 pièces a 31,7 % de rebuts."


def excerpt(n: int, text: str = TEXT, validated: bool = True) -> dict[str, Any]:
    return {"id": f"{DOC}#{n}", "document_id": DOC, "title": "Cours", "text": text, "validated": validated}


def spec_for(pack: str) -> dict[str, Any]:
    return generate(GameParams(**default_params(pack) | {"theme": "industrie", "seed": 1}))


def play(spec: dict[str, Any]) -> dict[str, Any]:
    state = engine.start(spec, engine.initial_state(spec))
    for _ in range(3):
        state = engine.advance(spec, state)
    return state


@pytest.mark.parametrize("pack", ["usine", "atelier"])
def test_debrief_lists_the_validated_excerpts_only(pack) -> None:
    spec = spec_for(pack)
    state = play(spec)
    assert engine.debrief(spec, state)["trainer_sources"] == []
    spec["trainer_excerpts"] = [excerpt(2), excerpt(1, "Autre.", validated=False)]
    assert engine.debrief(spec, state)["trainer_sources"] == [
        {"id": f"{DOC}#2", "title": "Cours", "n": 2, "text": TEXT}
    ]


@pytest.mark.parametrize("pack", ["usine", "atelier"])
def test_a_cited_passage_with_numbers_changes_nothing_in_the_engine(pack) -> None:
    plain = spec_for(pack)
    cited = copy.deepcopy(plain)
    cited["trainer_excerpts"] = [excerpt(1)]
    a, b = play(plain), play(cited)
    assert a == b
    assert engine.public_state(plain, a) == engine.public_state(cited, b)
    da, db = engine.debrief(plain, a), engine.debrief(cited, b)
    assert db.pop("trainer_sources") and da.pop("trainer_sources") == []
    assert da == db
    private = json.dumps({k: v for k, v in cited.items() if k != "trainer_excerpts"}, ensure_ascii=False)
    assert not re.search(r"987[   ]?654|31[.,]7\b", private)
