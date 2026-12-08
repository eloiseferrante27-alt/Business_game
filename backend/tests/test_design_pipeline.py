"""Pièces pures de la conception en équipe (T9.2a, annexe 0013 §5 ter) : schémas, complétions, replis, carry_over,
empreinte de structure."""

import copy
import json
import re
import uuid
from typing import Any

import pytest

from gmix.game import design_pipeline as dp
from gmix.game.generation import generate
from gmix.game.spec import GameParams, SimSpec, default_params, load_pack

from .test_t9_contract import designed

USINE = load_pack("usine")
INTERIOR = [d["id"] for d in dp.interior_departments(USINE)]


def conforms(value: Any, schema: dict[str, Any]) -> None:
    """Sous-ensemble de JSON Schema utilisé par le pipeline (type, enum, pattern, items, bornes, propriétés)."""
    if "enum" in schema:
        assert value in schema["enum"], value
    elif "pattern" in schema:
        assert re.fullmatch(schema["pattern"], value), value
    elif schema["type"] == "array":
        assert schema.get("minItems", 0) <= len(value) <= schema["maxItems"], value
        for item in value:
            conforms(item, schema["items"])
    elif schema["type"] == "object":
        assert set(value) == set(schema["required"]) == set(schema["properties"]), value
        for key, sub in schema["properties"].items():
            conforms(value[key], sub)


def params(**over: Any) -> dict[str, Any]:
    return default_params("usine") | {"seed": 3} | over


def two_buildings(without: str = "pilotage") -> dict[str, Any]:
    logistics = ["reception", "quai", "stock_mp", "entrepot_pf"]
    hall = [d for d in INTERIOR if d not in logistics and d != without]
    return {"ambiance": "zone_industrielle", "buildings": [
        {"archetype": "hall_production", "department_ids": hall},
        {"archetype": "entrepot", "department_ids": [d for d in logistics if d != without]},
    ]}  # fmt: skip


# --- Étape 1 ---------------------------------------------------------------------------------------------------------


def test_domain_choice_keeps_valid_output_and_falls_back_otherwise() -> None:
    packs, ids = ["usine", "finance_entreprise"], ["d#1", "d#2"]
    raw = {"pack": "finance_entreprise", "excerpt_ids": ["d#2", "d#2", "zz"]}
    assert dp.domain_choice(raw, packs, "usine", ids) == ("finance_entreprise", ["d#2"])
    assert dp.domain_choice({"pack": "atelier"}, packs, "usine", ids) == ("usine", [])
    assert dp.domain_choice(None, packs, "usine", ids) == ("usine", [])
    schema = dp.domain_schema(packs, ids)
    conforms({"pack": "usine", "excerpt_ids": ["d#1"]}, schema)
    assert dp.domain_schema(packs, [])["properties"]["excerpt_ids"]["maxItems"] == 0


def test_revalidate_keep_drops_and_names_a_refused_key() -> None:
    kept, warnings = dp.revalidate_keep({"buildings": 9, "weeks": 6, "players_max": 4}, "usine")
    assert kept == {"weeks": 6, "players_max": 4}
    assert warnings == ["contrainte buildings retirée : refusée par le pack usine"]


# --- Étape 4 ---------------------------------------------------------------------------------------------------------


def test_world_schema_follows_the_pack_bounds() -> None:
    schema = dp.world_schema(USINE)
    assert schema["properties"]["buildings"]["minItems"] == 1 and schema["properties"]["buildings"]["maxItems"] == 3
    assert dp.world_schema(USINE, imposed=2)["properties"]["buildings"]["minItems"] == 2
    assert dp.world_schema(USINE, imposed=1) is None
    conforms(two_buildings(), schema)


def test_complete_world_puts_an_omitted_department_in_the_first_accepting_building() -> None:
    fields, errors = dp.complete_world(two_buildings(), USINE, params())
    assert errors == [] and fields["buildings"] == 2
    assert "pilotage" in fields["world_plan"][0]["department_ids"]  # seul le hall l'accepte
    GameParams(**(params() | fields))


def test_complete_world_gives_an_empty_building_a_department_instead_of_dropping_it() -> None:  # D3-8
    raw = {"ambiance": "zone_industrielle", "buildings": [
        {"archetype": "hall_production", "department_ids": INTERIOR},
        {"archetype": "entrepot", "department_ids": []},
    ]}  # fmt: skip
    fields, errors = dp.complete_world(raw, USINE, params(buildings=2))
    assert errors == [] and fields["buildings"] == 2 and all(b["department_ids"] for b in fields["world_plan"])


def test_complete_world_reports_a_refused_plan() -> None:
    raw = two_buildings()
    raw["buildings"][1]["archetype"] = "hall_production"  # archétype en double
    assert dp.complete_world(raw, USINE, params())[1]
    assert dp.complete_world(None, USINE, params())[0]["world_plan"] == []  # rien proposé : plan vide, écart signalé
    assert dp.fallback_world()["world_plan"] == []


def test_a_completed_world_generates_a_placed_campus() -> None:
    fields, errors = dp.complete_world(two_buildings(), USINE, params())
    assert not errors
    spec = generate(GameParams(**(params() | fields)))
    assert spec["params"]["world_plan"] == fields["world_plan"]
    assert dp.section_errors(spec) == {}


# --- Étape 6 ---------------------------------------------------------------------------------------------------------


@pytest.fixture(scope="module")
def base() -> dict[str, Any]:
    return generate(GameParams(**params()))


def test_cast_schema_and_completion(base) -> None:
    assert len(dp.cast_agents(base)) == 8
    conforms({"agents": []}, dp.cast_schema(base, USINE))
    trait = dp.allowed_personalities(base, USINE)[0]
    good = {"agent_id": base["agents"][0]["id"], "name": "Marie Durand", "personality": trait,
            "backstory": "Responsable des achats depuis dix ans, elle connaît chaque fournisseur."}  # fmt: skip
    cast, errors = dp.complete_cast({"agents": [good, good | {"name": "Autre nom"}]}, base, USINE)
    assert [c["name"] for c in cast] == ["Marie Durand"] and errors == [f"personnage en double : {good['agent_id']}"]
    bad = [good | {"agent_id": "x"}, good | {"personality": "xx"}, good | {"name": "Agent 7"}]
    assert [len(dp.complete_cast({"agents": [b]}, base, USINE)[1]) for b in bad] == [1, 1, 1]
    assert dp.fallback_cast() == []


def test_apply_cast_rewrites_the_agent_without_touching_the_input(base) -> None:
    before = copy.deepcopy(base)
    trait = dp.allowed_personalities(base, USINE)[0]
    cast = [{"agent_id": base["agents"][0]["id"], "name": "Marie Durand", "personality": trait,
             "backstory": "Responsable des achats depuis dix ans, elle connaît chaque fournisseur."}]  # fmt: skip
    out = dp.apply_cast(base, cast, USINE)
    assert base == before
    assert out["agents"][0]["name"] == "Marie Durand" and out["agents"][0]["personality"]["id"] == trait
    assert out["agents"][0]["backstory"] == cast[0]["backstory"]


# --- Étape 7 ---------------------------------------------------------------------------------------------------------


def raw_journey(base, **over: Any) -> dict[str, Any]:
    notions = dp.played_notions(base, USINE)
    objective = {"verb": "identifier", "text": "le point clé de chaque ligne", "notion_ids": [notions[0]["id"]],
                 "indicator": "otif", "excerpt_ids": [], "question": "Qu'avez-vous observé, et comment ?"}  # fmt: skip
    other = objective | {"notion_ids": [notions[-1]["id"]], "verb": "expliquer"}
    return {"title": "Piloter une usine à flux tendu", "context": "Une PME soude des équipements en acier.",
            "objectives": [objective, other]} | over  # fmt: skip


def test_journey_schema_lists_the_played_notions_and_the_retained_passages(base) -> None:
    schema = dp.journey_schema(base, USINE, ["d#1"])
    objective = schema["properties"]["objectives"]["items"]["properties"]
    assert set(objective["notion_ids"]["items"]["enum"]) == {n["id"] for n in dp.played_notions(base, USINE)}
    assert objective["excerpt_ids"]["items"]["enum"] == ["d#1"]
    conforms(raw_journey(base), schema)


def test_complete_journey_numbers_ids_and_fixes_the_indicator(base) -> None:
    raw = raw_journey(base)
    raw["objectives"][0]["indicator"] = "cash"  # aucune notion ne le déclare : remplacé
    journey, errors, warnings = dp.complete_journey(raw, base, USINE)
    assert errors == [] and [o["id"] for o in journey["objectives"]] == ["o1", "o2"]
    assert [q["id"] for q in journey["debrief"]] == ["q1", "q2"]
    assert journey["objectives"][0]["indicator"] != "cash" and warnings
    assert journey["objectives"][0]["module_ids"]
    spec = copy.deepcopy(designed())  # le résultat doit passer SimSpec
    spec["design"]["objectives"], spec["design"]["debrief"] = journey["objectives"], journey["debrief"]
    SimSpec.model_validate(spec)


def test_complete_journey_asks_for_a_repair_when_a_retained_passage_is_not_cited(base) -> None:
    _, errors, _ = dp.complete_journey(raw_journey(base), base, USINE, ["d#1"])
    assert errors == ["passage d#1 retenu mais cité par aucun objectif"]
    assert dp.complete_journey(raw_journey(base), base, USINE, ["d#1"], strict=False)[1] == []


def test_complete_journey_refuses_digits_and_too_few_objectives(base) -> None:
    raw = raw_journey(base)
    raw["objectives"][0]["text"] = "les 5 points clés de la ligne"
    _, errors, _ = dp.complete_journey(raw, base, USINE)
    assert any("ni chiffre" in e for e in errors) and "au moins 2 objectifs valides attendus" in errors
    assert dp.complete_journey(None, base, USINE)[1]


def test_fallback_journey_is_a_valid_design(base) -> None:
    journey = dp.fallback_journey(base, USINE)
    assert journey["debrief"] == [] and len(journey["objectives"]) == 2
    spec = designed()
    spec["design"] |= {"objectives": journey["objectives"], "debrief": [], "context": journey["context"]}
    spec["design"]["origin"]["sections"]["journey"] = "repli"
    SimSpec.model_validate(spec)


def test_build_design_is_a_valid_design() -> None:
    spec = designed()
    old = spec["design"]
    design = dp.build_design(brief=old["brief"], audience="licence", keep={"players_max": 4, "weeks": 6},
                             journey={"context": old["context"], "objectives": old["objectives"],
                                      "debrief": old["debrief"]},
                             cast=old["cast"], sections={"journey": "ia"}, seed=7, pack_id="usine",
                             unmet=["x" * 200], stages_ms={"monde": 5})  # fmt: skip
    assert design["fixed"] == {"weeks": 6} and len(design["unmet"][0]) == 120
    spec["design"] = design
    assert SimSpec.model_validate(spec).design.origin.stages_ms == {"monde": 5}


# --- carry_over ------------------------------------------------------------------------------------------------------


def with_excerpt(spec: dict[str, Any]) -> dict[str, Any]:
    document = uuid.uuid4()
    spec["design"]["objectives"][0]["excerpt_ids"] = [f"{document}#1"]
    spec["trainer_excerpts"] = [{"id": f"{document}#1", "document_id": str(document), "title": "Cours",
                                 "text": "Le stock de sécurité absorbe la variabilité.", "validated": True,
                                 "page": 4}]  # fmt: skip
    spec["meta"]["title"] = "Un titre conçu pour ce groupe"
    return spec


def test_carry_over_keeps_cited_excerpts_cast_objectives_and_title() -> None:
    old = with_excerpt(designed())
    new = generate(GameParams(**(params() | {"company_name": "Autre Société"})))
    out, warnings = dp.carry_over(old, new, USINE)
    assert warnings == []
    assert out["trainer_excerpts"] == old["trainer_excerpts"]
    assert out["design"]["objectives"] == old["design"]["objectives"]
    assert out["design"]["cast"] == old["design"]["cast"]
    cast = old["design"]["cast"][0]
    agent = next(a for a in out["agents"] if a["id"] == cast["agent_id"])
    assert (agent["name"], agent["backstory"]) == (cast["name"], cast["backstory"])
    assert out["meta"]["title"] == "Un titre conçu pour ce groupe"
    assert new["design"] is None if "design" in new else True  # l'entrée n'est pas modifiée
    SimSpec.model_validate(out)


def test_carry_over_falls_back_to_default_objectives_when_a_module_is_gone() -> None:
    old = with_excerpt(designed())
    only_first = [old["modules"][0]["id"]]
    new = generate(GameParams(**(params() | {"modules": only_first})))
    out, warnings = dp.carry_over(old, new, USINE)
    assert out["design"]["origin"]["sections"]["journey"] == "repli" and out["design"]["debrief"] == []
    assert out["trainer_excerpts"] == [] and any("objectifs" in w for w in warnings)
    assert out["design"]["origin"]["warnings"][-len(warnings) :] == warnings
    SimSpec.model_validate(out)


def test_carry_over_without_design_returns_the_new_spec(base) -> None:
    out, warnings = dp.carry_over({"design": None}, base, USINE)
    assert out == base and out is not base and warnings == []


def test_carry_over_drops_a_character_that_is_no_longer_there() -> None:
    old = designed()
    old["design"]["cast"][0]["agent_id"] = "agent_disparu"
    out, warnings = dp.carry_over(old, generate(GameParams(**params())), USINE)
    assert out["design"]["cast"] == [] and warnings == [
        "personnage agent_disparu : absent du nouveau jeu, fiche retirée"
    ]


# --- section_errors et empreinte -------------------------------------------------------------------------------------


def test_section_errors_names_the_faulty_section() -> None:
    assert dp.section_errors(designed()) == {}
    bad = designed()
    bad["design"]["cast"][0]["personality"] = "xx"
    assert list(dp.section_errors(bad)) == ["cast"]
    bad = designed()
    bad["design"]["objectives"][0]["notion_ids"] = ["inconnue"]
    assert list(dp.section_errors(bad)) == ["journey"]


def test_structure_fingerprint_is_stable_and_tells_two_plans_apart(base) -> None:
    first = dp.structure_fingerprint(base)
    assert (
        first == dp.structure_fingerprint(copy.deepcopy(base)) == dp.structure_fingerprint(json.loads(json.dumps(base)))
    )
    assert len(first) == 12 and int(first, 16) >= 0
    fields, _ = dp.complete_world(two_buildings(), USINE, params())
    spec2 = generate(GameParams(**(params() | fields)))
    other = two_buildings()
    other["buildings"][0]["department_ids"].remove("maintenance")
    other["buildings"].append({"archetype": "atelier_maintenance", "department_ids": ["maintenance"]})
    fields3, errors3 = dp.complete_world(other, USINE, params(buildings=3))
    prints = {first, dp.structure_fingerprint(spec2)}
    if not errors3:
        prints.add(dp.structure_fingerprint(generate(GameParams(**(params(buildings=3) | fields3)))))
    assert len(prints) >= 2
    assert dp.structure_fingerprint(spec2) != first
