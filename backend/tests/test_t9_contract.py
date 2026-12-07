"""Contrat de la tranche T9 (annexe 0013 §5 ter) : `design.cast`, `TrainerExcerpt.page`, `DesignOrigin.stages_ms`,
section `monde`. Exemples 1 à 8 du §5 ter ; les références de T4b et de T7 couvrent le reste (jeux identiques)."""

import copy
import json
import uuid
from pathlib import Path
from typing import Any

import pytest
from pydantic import ValidationError

from gmix.game.generation import generate
from gmix.game.spec import (
    FACTORY_SECTIONS,
    DesignOrigin,
    GameParams,
    RegenerateRequest,
    SimSpec,
    TrainerExcerpt,
    default_params,
    load_pack,
)

from .test_t4b_contract import bound_cases

FIXTURES = Path(__file__).resolve().parents[2] / "godot" / "scenes" / "tools" / "fixtures"
BACKSTORY = "Responsable des achats depuis dix ans, elle connaît chaque fournisseur."
ORIGIN = {"sections": {"concept": "ia", "cast": "ia", "journey": "ia"}, "seed": 42, "duration_ms": 1000,
          "brief_sha256": "a" * 64, "pack_sha256": "b" * 64}  # fmt: skip


def designed(pack: str = "usine") -> dict[str, Any]:
    """Spec générée + design (2 objectifs sur des notions des modules joués) + cast d'un PNJ recopié."""
    spec = copy.deepcopy(generate(GameParams(**default_params(pack) | {"seed": 3})))  # graine fixe : jouable au pilote
    notions = load_pack(pack)["notions"]
    objectives, debrief = [], []
    for rank, module in enumerate(spec["modules"][:2], start=1):
        notion = next(n for n in module["notions"] if notions.get(n, {}).get("indicators"))
        objectives.append({"id": f"o{rank}", "verb": "identifier", "text": "un point clé de la simulation",
                           "notion_ids": [notion], "indicator": notions[notion]["indicators"][0],
                           "module_ids": [module["id"]]})  # fmt: skip
        debrief.append({"id": f"q{rank}", "text": "Qu'avez-vous observé, et comment l'avez-vous vu ?",
                        "objective_id": f"o{rank}", "notion_id": notion})  # fmt: skip
    agent = spec["agents"][0]
    agent["backstory"] = BACKSTORY
    cast = {"agent_id": agent["id"], "name": agent["name"], "personality": agent["personality"]["id"],
            "backstory": BACKSTORY}  # fmt: skip
    spec["design"] = {"version": 1, "brief": "Former des étudiants à la chaîne logistique.", "audience": "licence",
                      "context": "Une PME fabrique des pièces et son client se plaint des retards.",
                      "objectives": objectives, "debrief": debrief, "cast": [cast],
                      "origin": copy.deepcopy(ORIGIN)}  # fmt: skip
    return spec


def refused(raw: dict[str, Any], *words: str) -> None:
    with pytest.raises(ValidationError) as caught:
        SimSpec.model_validate(raw)
    assert all(word in str(caught.value) for word in words), str(caught.value)


def test_designed_spec_with_cast_is_reread_without_lost_key() -> None:
    raw = designed()
    reread = SimSpec.model_validate(raw).model_dump(mode="json")
    assert not set(json.loads(json.dumps(raw))) - set(reread)
    assert reread["design"]["cast"] == raw["design"]["cast"]


def _unknown_agent(raw):
    raw["design"]["cast"][0]["agent_id"] = "inconnu"


def _twice(raw):
    raw["design"]["cast"].append(copy.deepcopy(raw["design"]["cast"][0]))


def _unknown_trait(raw):
    raw["design"]["cast"][0]["personality"] = "xx"


def _name_not_copied(raw):
    raw["design"]["cast"][0]["name"] = "Agent sept"


def _name_with_digit(raw):
    raw["design"]["cast"][0]["name"] = raw["agents"][0]["name"] = "Agent 7"


MUTATIONS = [
    (_unknown_agent, ("personnage inconnu : inconnu",)),
    (_twice, ("personnage en double :",)),
    (_unknown_trait, ("caractère inconnu : xx",)),
    (_name_not_copied, ("différent de spec.agents",)),
    (_name_with_digit, ("ni chiffre ni lien",)),
]


@pytest.mark.parametrize(("mutate", "words"), MUTATIONS, ids=[m.__name__.lstrip("_") for m, _ in MUTATIONS])
def test_invalid_cast_is_refused(mutate, words) -> None:
    raw = designed()
    mutate(raw)
    refused(raw, *words)


def test_excerpt_page() -> None:
    document = uuid.uuid4()
    make = lambda page: TrainerExcerpt(id=f"{document}#1", document_id=document, title="t", text="x", page=page)  # noqa: E731
    assert make(None).page is None and make(3).page == 3
    with pytest.raises(ValidationError):
        make(0)


def test_monde_section_and_stage_durations() -> None:
    assert RegenerateRequest(section="monde").section == "monde"
    assert FACTORY_SECTIONS["monde"] == frozenset({"buildings", "world_plan", "ambiance"})
    assert DesignOrigin(**ORIGIN, stages_ms={"monde": 1200}).stages_ms == {"monde": 1200}
    with pytest.raises(ValidationError):
        DesignOrigin(**ORIGIN, stages_ms={"inconnu": 1})


def test_design_with_every_section_in_fallback_and_empty_debrief_is_valid() -> None:
    raw = designed()
    raw["design"]["origin"]["sections"] = dict.fromkeys(("domain", "concept", "world", "cast", "journey"), "repli")
    raw["design"].update(debrief=[], cast=[])
    SimSpec.model_validate(raw)


@pytest.mark.parametrize("pack", ["usine", "finance_entreprise"])
def test_generate_at_every_bound_of_limits_is_reread_without_lost_key(pack) -> None:
    for case in bound_cases(load_pack(pack)["limits"]):
        spec = generate(GameParams(**default_params(pack) | {"seed": 2} | case))
        reread = SimSpec.model_validate(spec).model_dump(mode="json")
        assert not set(json.loads(json.dumps(spec))) - set(reread), f"{pack} {case}"


@pytest.mark.parametrize("name", sorted(p.name for p in FIXTURES.glob("*_spec.json")))
def test_existing_fixture_without_new_fields_is_valid(name) -> None:
    SimSpec.model_validate(json.loads((FIXTURES / name).read_text(encoding="utf-8")))
