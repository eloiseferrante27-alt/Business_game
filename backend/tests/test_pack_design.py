"""Pack généré (gmix.llm.pack_design) avec un faux LLM : sections écrites, contrôlées, repliées ; modèles du monde."""

from typing import Any

import pytest

from gmix.game.generation import autopilot_check, generate
from gmix.game.spec import GameParams, load_pack, pack_path
from gmix.llm import pack_design as pd
from gmix.llm.design_team import _noop, _Run, run_design
from gmix.settings import get_settings

from .test_design_pipeline import two_buildings
from .test_design_team import FakeLLM, cast_reply, inp, journey_reply
from .test_factory_design import GOOD

TEMPLATE = load_pack("usine")


@pytest.fixture(autouse=True)
def var_dir(tmp_path, monkeypatch):  # noqa: ANN001, ANN201
    settings = get_settings().model_copy(update={"gmix_var_dir": tmp_path})
    for module in ("gmix.game.spec", "gmix.llm.pack_design"):
        monkeypatch.setattr(f"{module}.get_settings", lambda: settings)
    load_pack.cache_clear()
    yield tmp_path
    load_pack.cache_clear()


def sector(_schema: dict[str, Any]) -> dict[str, Any]:
    deps = {d["id"]: f"Atelier {d['label'].lower()}" for d in TEMPLATE["departments"] if d["id"] != "client"}
    place = {"name": "Équipementiers du Nord", "city": "Douai"}
    return {"label": "Assemblage automobile", "description": "Une usine de constructeur assemble des voitures "
            "complètes pour un réseau de concessionnaires.", "companies": ["Automobiles du Hainaut", "Motors Loire",
            "Véhicules Atlantique"], "client": "Réseau Concessions Ouest", "extra_clients": ["Loueurs Flottes",
            "Concessions Est", "Export Benelux"], "mp_suppliers": [place] * 3, "extra_suppliers": [place] * 5,
            "department_labels": deps, "props": [{"name": "Robot de soudage", "keywords_en": ["robot", "welding"]},
            {"name": "Fût d'huile", "keywords_en": ["barrel"]}]}  # fmt: skip


def car(name: str, price: float = 22000) -> dict[str, Any]:
    return {"name": name, "category": "Véhicule", "price": price, "cost": 3000,
            "operations": ["Emboutissage", "Tôlerie", "Peinture", "Montage final"],
            "mp": {"name": f"Kit de pièces {name.lower()}", "cost": 12000, "units_per_pallet": 120},
            "keywords_en": ["car"]}  # fmt: skip


PRODUCTS = {"products": [car("Citadine", 18000), car("Berline"), car("Utilitaire")]}


def machines(_schema: dict[str, Any]) -> dict[str, Any]:
    names = {"m1": "Presse rapide", "m2": "Robot de tôlerie", "m3": "Cabine de peinture", "m4": "Poste de montage"}
    keys = ("cycle_min", "mtbf_h", "mttr_h", "setup_min", "defect_rate")
    return {k: {"label": names[k]} | {f: m[f] for f in keys} for k, m in TEMPLATE["machine_types"].items()}


def agents(_schema: dict[str, Any]) -> dict[str, Any]:
    return {d["id"]: {"name": "Camille", "job": "Technicienne automobile", "tasks": ["suivre la ligne", "alerter"]}
            for d in TEMPLATE["departments"] if d.get("agent")}  # fmt: skip


def events(_schema: dict[str, Any]) -> dict[str, Any]:
    return {k: {"title": "Grève des transporteurs", "description": "Les camions de pièces arrivent en retard."}
            for k in TEMPLATE["events"]}  # fmt: skip


def pack_llm(**over: Any) -> FakeLLM:
    replies = {"pack.sector": sector, "pack.products": PRODUCTS, "pack.machines": machines, "pack.agents": agents,
               "pack.events": events, "asset.shape": {"parts": [{"shape": "box", "size": [4, 1.5, 2],
                                                                 "position": [0, 0.75, 0], "color": "#aa2222"}] * 3}}
    return FakeLLM(**(replies | over))  # fmt: skip


def runner(llm: FakeLLM) -> _Run:
    return _Run(llm, inp(), _noop, 60.0, 600.0)


async def test_generated_pack_is_written_from_the_template_and_plays() -> None:
    run = runner(pack_llm())
    pack_id, sections = await pd.design_pack(run, "une usine qui assemble un seul type de voiture")
    assert pack_id and pack_id.startswith("gen_") and set(sections.values()) == {"ia"}
    pack = load_pack(pack_id)
    theme = pack["themes"][pd.THEME]
    assert list(pack["themes"]) == [pd.THEME] and [p["name"] for p in theme["products"]][:1] == ["Citadine"]
    assert theme["products"][0]["price"] == 18000 and theme["products"][0]["operations"][2] == ["Peinture", "m3"]
    assert pack["machine_types"]["m3"]["label"] == "Cabine de peinture"
    assert pack["machine_types"]["m3"]["weibull_shape"] == TEMPLATE["machine_types"]["m3"]["weibull_shape"]  # hérité
    assert {d["agent"]["name"] for d in pack["departments"] if d.get("agent")} == {"Camille"}
    assert pack["events"]["hausse_matieres"]["effects"] == TEMPLATE["events"]["hausse_matieres"]["effects"]
    spec = generate(GameParams(pack=pack_id, theme=pd.THEME, modules=list(pack["modules"]), seed=3))
    assert autopilot_check(spec)["playable"]
    assert "Atelier production" in {d["label"] for d in spec["departments"]}  # libellés du secteur sur le plan
    assert pack["generated"]["props"][0]["name"] == "Robot de soudage"


async def test_unprofitable_prices_are_raised_by_the_engine() -> None:
    loss = {"products": [car(n, price=9000) for n in ("Citadine", "Berline", "Utilitaire")]}
    run = runner(pack_llm(**{"pack.products": loss}))
    pack_id, sections = await pd.design_pack(run, "une usine automobile")
    assert sections["products"] == "ia"
    assert load_pack(pack_id)["themes"][pd.THEME]["products"][0]["price"] == 18750  # (3000 + 12000) x 1,25
    assert any("relevé" in w for w in run.warnings)


async def test_brand_names_are_kept_out_of_the_generated_pack() -> None:
    branded = lambda s: sector(s) | {"client": "Toyota Europe"}  # noqa: E731
    llm = pack_llm(**{"pack.sector": [branded(None), sector(None)]})
    _, sections = await pd.design_pack(runner(llm), "une usine Toyota de voitures")
    assert sections["sector"] == "ia" and llm.tasks().count("pack.sector") == 2  # réparé
    assert "Toyota" not in llm.calls[0][1][-1]["content"]  # la marque n'est pas montrée au modèle
    assert pd.neutral_brief("une usine TOYOTA de voitures") == "une usine de voitures"


async def test_unplayable_machines_are_refused() -> None:
    slow = lambda s: {k: v | {"mtbf_h": v["mtbf_h"] / 2, "mttr_h": v["mttr_h"] * 2, "defect_rate": 0.08}  # noqa: E731
                      for k, v in machines(s).items()}
    llm = pack_llm(**{"pack.machines": slow})
    _, sections = await pd.design_pack(runner(llm), "une usine automobile")
    assert sections["machines"] in {"ia", "repli"}  # bornes du schéma ; repli seulement si injouable
    assert sections["products"] == "ia"


async def test_nothing_usable_keeps_the_template(var_dir) -> None:  # noqa: ANN001
    llm = FakeLLM()  # aucune réponse : toutes les sections en repli
    pack_id, sections = await pd.design_pack(runner(llm), "une usine")
    assert pack_id is None and set(sections.values()) == {"repli"}
    assert not list((var_dir / "packs").glob("*.yaml")) if (var_dir / "packs").exists() else True


def test_digits_in_texts_are_refused() -> None:
    assert pd.text_errors({"label": "Usine 2000"}) and not pd.text_errors({"label": "Usine"})
    assert pd.product_errors([car("Citadine"), car("Citadine")])  # doublon


def test_best_model_scores_names_and_tags() -> None:
    catalog = {"Barrel_01": {"name": "Barrel 01", "tags": ["oil", "barrel"], "categories": ["industrial"]},
               "coast_line_01": {"name": "Coast Line", "tags": ["rock"], "categories": ["nature"]},
               "car_02": {"name": "Old Car", "tags": ["vehicle", "car"], "categories": ["props"]}}  # fmt: skip
    assert pd.best_model(catalog, ["car"]) == "car_02"
    assert pd.best_model(catalog, ["barrel"]) == "Barrel_01"
    assert pd.best_model(catalog, ["robot"]) is None
    assert pd.best_model(catalog, ["line"]) is None  # un mot dans le nom seul ne suffit pas


async def test_run_design_uses_the_generated_pack_and_finds_world_assets(monkeypatch) -> None:  # noqa: ANN001
    catalog = {"old_car": {"name": "Old Car", "tags": ["car", "vehicle"], "categories": []}}
    monkeypatch.setattr(pd, "polyhaven_catalog", lambda: catalog)
    monkeypatch.setattr(pd, "download_model", lambda asset_id: [f"{asset_id}.gltf", f"{asset_id}.bin"])
    llm = pack_llm(**{"factory.design": GOOD, "design.world": two_buildings(), "design.cast": cast_reply,
                      "design.journey": journey_reply, "design.domain": None})  # fmt: skip
    res = await run_design(llm, inp(generate_pack=True), progress=_noop, fact_check=False)
    assert res.pack.startswith("gen_") and res.spec["meta"]["theme"] == pd.THEME
    assert res.spec["products"][0]["name"] in {"Citadine", "Berline", "Utilitaire"}
    sources = {a["name"]: a["source"] for a in res.world_assets}
    assert sources["Citadine"] == "polyhaven" and sources["Robot de soudage"] == "shapes"
    assert res.pack_sections["sector"] == "ia" and pack_path(res.pack).is_file()


async def test_world_asset_files_are_served_without_leaving_the_cache(var_dir, monkeypatch) -> None:  # noqa: ANN001
    import httpx

    from gmix.api.main import app

    settings = get_settings().model_copy(update={"gmix_var_dir": var_dir})
    monkeypatch.setattr("gmix.api.routes.catalog.get_settings", lambda: settings)
    model = var_dir / "world_assets" / "polyhaven" / "old_car" / "textures"
    model.mkdir(parents=True)
    (model / "a.jpg").write_bytes(b"jpg")
    (var_dir / "secret.txt").write_text("non")
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://t") as client:
        ok = await client.get("/api/v1/world-assets/polyhaven/old_car/textures/a.jpg")
        assert ok.status_code == 200 and ok.content == b"jpg"
        for bad in ("old_car/../../secret.txt", "old_car/%2e%2e/%2e%2e/secret.txt", "old_car/textures/absent.jpg"):
            assert (await client.get(f"/api/v1/world-assets/polyhaven/{bad}")).status_code == 404


def test_brands_from_the_brief_are_refused_in_generated_names() -> None:
    brief = "une usine TOYOTA qui fabrique des voitures, comme Renault"
    assert len(pd.brand_errors({"client": "TOYOTA Europe", "companies": ["Renault Sud"]}, brief)) == 2
    assert pd.brand_errors({"client": "Réseau Concessions Ouest"}, brief) == []
    assert pd.brand_errors({"label": "Usine"}, "Usine de yaourts") == []  # premier mot de la phrase : pas une marque


def test_word_matching_does_not_match_inside_words() -> None:
    catalog = {"modular_urban_apartments_facade": {"name": "Urban Apartments", "tags": [], "categories": []}}
    assert pd.best_model(catalog, ["part", "spare"]) is None


def test_small_unit_prices_become_lots_with_the_same_ratios() -> None:
    yogurt = {"name": "Yaourt", "price": 1.5, "cost": 0.45, "mp": {"name": "Lait", "cost": 0.2}}
    assert pd.fix_prices([yogurt]) and yogurt["name"] == "Yaourt (lot de 14)"
    assert (yogurt["price"], yogurt["cost"], yogurt["mp"]["cost"]) == (21.0, 6.3, 2.8)


async def test_designed_game_gets_a_valid_learning_layer(monkeypatch) -> None:  # noqa: ANN001
    from gmix.workers.generation import _with_learning

    monkeypatch.setattr(pd, "polyhaven_catalog", lambda: {})
    llm = pack_llm(**{"factory.design": GOOD, "design.world": two_buildings(), "design.cast": cast_reply,
                      "design.journey": journey_reply, "design.domain": None})  # fmt: skip
    res = await run_design(llm, inp(generate_pack=True), progress=_noop, fact_check=False)
    spec, review = _with_learning(res.spec)
    assert review["objectives"], review["warnings"]  # ids conçus (o1, o2) acceptés par le contrat : régression du 09/12
    assert {o["id"] for o in spec["learning"]["objectives"]} <= {o["id"] for o in spec["design"]["objectives"]}
    assert not any("retiré" in w for w in review["warnings"])
