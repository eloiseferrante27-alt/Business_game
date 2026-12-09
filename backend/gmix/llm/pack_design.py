"""Pack généré : le usine.yaml réécrit par l'IA depuis le template, puis les modèles 3D de son monde.

Cinq sections, une tâche chacune (`pack.sector`, `pack.products`, `pack.machines`, `pack.agents`, `pack.events`), au
format JSON contraint. Chaque section est contrôlée dès qu'elle est écrite : textes sans chiffre, prix qui couvrent les
coûts, puis pack chargé (`load_pack`) et partie jouée en pilote automatique. Une section refusée après 2 réparations
reprend celle du template ; si toutes sont reprises, aucun pack n'est écrit (le template sert tel quel).
Le pack est un fichier `var/packs/gen_<id>.yaml` qui hérite du template (`base:`) et ne garde que ses sections.

Modèles 3D : pour chaque produit et objet du décor, un modèle Poly Haven (CC0) cherché par mots-clés et mis en cache
dans `var/world_assets/polyhaven/<id>/`, sinon des volumes simples décrits par `asset.shape`.
"""

import copy
import json
import math
import re
import secrets
import string
import urllib.request
from typing import Any

import yaml

from gmix.game.engine import GameRuleError
from gmix.game.generation import autopilot_check, generate
from gmix.game.spec import GENERATED_PREFIX, GameParams, forbidden_in_text, load_pack, pack_path
from gmix.settings import get_settings

TEMPLATE = "usine"
THEME = "genere"
POLYHAVEN = "https://api.polyhaven.com"
MAX_ASSET_BYTES = 30_000_000  # un modèle en textures 1k pèse de 1 à 8 Mo
MAX_OBJECTS = 6
MIN_LOT_PRICE = 20.0  # en dessous, un produit est vendu par lot (fix_prices)
STEP_S = 120.0  # un appel du modèle 7b peut dépasser la minute (le défaut des étapes de conception)
_catalog: dict[str, Any] = {}  # liste des modèles Poly Haven, lue une fois par processus


def _text(low: int, high: int) -> dict[str, Any]:
    return {"type": "string", "minLength": low, "maxLength": high}


def _obj(props: dict[str, Any]) -> dict[str, Any]:
    return {"type": "object", "properties": props, "required": list(props), "additionalProperties": False}


def _arr(item: dict[str, Any], low: int, high: int) -> dict[str, Any]:
    return {"type": "array", "items": item, "minItems": low, "maxItems": high}


def _num(low: float, high: float) -> dict[str, Any]:
    return {"type": "number", "minimum": low, "maximum": high}


def _place() -> dict[str, Any]:
    return _obj({"name": _text(3, 40), "city": _text(2, 30)})


def _keywords() -> dict[str, Any]:
    return _arr(_text(2, 20), 1, 3)


def _talking(template: dict[str, Any]) -> list[dict[str, Any]]:
    return [d for d in template["departments"] if d.get("agent")]


# --- schémas ----------------------------------------------------------------------------------------------------


def sector_schema(template: dict[str, Any]) -> dict[str, Any]:
    deps = {d["id"]: _text(3, 40) for d in template["departments"] if d["id"] != "client"}
    return _obj({
        "label": _text(3, 40), "description": _text(30, 200), "companies": _arr(_text(3, 40), 3, 3),
        "client": _text(3, 40), "extra_clients": _arr(_text(3, 40), 3, 3), "mp_suppliers": _arr(_place(), 3, 3),
        "extra_suppliers": _arr(_place(), 5, 5), "department_labels": _obj(deps),
        "props": _arr(_obj({"name": _text(3, 40), "keywords_en": _keywords()}), 2, 4),
    })  # fmt: skip


def products_schema() -> dict[str, Any]:
    product = _obj({
        "name": _text(3, 40), "category": _text(3, 30), "price": _num(0.5, 1_000_000), "cost": _num(0.1, 500_000),
        "operations": _arr(_text(3, 40), 4, 4),
        "mp": _obj({"name": _text(3, 40), "cost": _num(0.1, 500_000)}),
        "keywords_en": _keywords(),
    })  # fmt: skip
    return _obj({"products": _arr(product, 3, 4)})


def machine_bounds(template: dict[str, Any]) -> dict[str, dict[str, tuple[float, float]]]:
    """Bornes de chaque réglage : de la moitié au double du template (défauts : 8 % au plus, réglage : +10 min)."""
    out = {}
    for mid, m in template["machine_types"].items():
        out[mid] = {k: (m[k] / 2, m[k] * 2) for k in ("cycle_min", "mtbf_h", "mttr_h")} | {
            "setup_min": (0.0, m["setup_min"] * 2 + 10), "defect_rate": (0.0, 0.08)}  # fmt: skip
    return out


def machines_schema(template: dict[str, Any]) -> dict[str, Any]:
    return _obj({mid: _obj({"label": _text(3, 60)} | {k: _num(*b) for k, b in bounds.items()})
                 for mid, bounds in machine_bounds(template).items()})  # fmt: skip


def agents_schema(template: dict[str, Any]) -> dict[str, Any]:
    agent = _obj({"name": _text(2, 30), "job": _text(3, 40), "tasks": _arr(_text(5, 90), 2, 4)})
    return _obj({d["id"]: agent for d in _talking(template)})


def events_schema(template: dict[str, Any]) -> dict[str, Any]:
    return _obj({k: _obj({"title": _text(3, 40), "description": _text(10, 160)}) for k in template["events"]})


def shape_schema() -> dict[str, Any]:
    vec = _arr(_num(-20, 20), 3, 3)
    part = _obj({"shape": {"type": "string", "enum": ["box", "cylinder", "sphere"]}, "size": _arr(_num(0.05, 20), 3, 3),
                 "position": vec, "color": {"type": "string", "pattern": "^#[0-9a-fA-F]{6}$"}})  # fmt: skip
    return _obj({"parts": _arr(part, 3, 12)})


# --- contrôles ----------------------------------------------------------------------------------------------------


def text_errors(value: Any, path: str = "") -> list[str]:
    """Textes libres qui contiennent un chiffre ou un mot interdit (les nombres viennent des champs numériques)."""
    if isinstance(value, str):
        return [f"{path} : pas de chiffre ni de mot interdit dans « {value} »"] if forbidden_in_text(value) else []
    if isinstance(value, dict):
        return [e for k, v in value.items() for e in text_errors(v, f"{path}.{k}" if path else k)]
    if isinstance(value, list):
        return [e for i, v in enumerate(value) for e in text_errors(v, f"{path}[{i}]")]
    return []


def proper_nouns(brief: str) -> set[str]:
    """Mots à majuscule de la demande, hors premier mot de phrase : marques et sociétés probables."""
    first = re.match(r"\W*(\w+)", brief)
    return {w for w in re.findall(r"\b[A-ZÀ-Ý][\wÀ-ÿ'-]{2,}", brief) if not first or w != first.group(1)}


def neutral_brief(brief: str) -> str:
    """Demande sans ses noms propres : le modèle ne peut pas recopier une marque réelle dans le pack."""
    for word in proper_nouns(brief):
        brief = re.sub(rf"\b{re.escape(word)}\b\s*", "", brief)
    return brief


def brand_errors(data: Any, brief: str) -> list[str]:
    """Noms propres de la demande repris tels quels : les noms du pack restent fictifs."""
    proper = proper_nouns(brief)
    text = json.dumps(data, ensure_ascii=False).lower()
    return [
        f"« {w} » vient de la demande : n'emploie aucune marque réelle, invente un nom fictif"
        for w in sorted(proper)
        if re.search(rf"\b{re.escape(w.lower())}\b", text)
    ]


def product_errors(products: list[dict[str, Any]]) -> list[str]:
    errors = text_errors([{k: v for k, v in p.items() if k not in ("price", "cost", "mp")} | {"mp": p["mp"]["name"]}
                          for p in products])  # fmt: skip
    names = [p["name"].lower() for p in products]
    errors += [f"produit en double : {n}" for n in sorted({n for n in names if names.count(n) > 1})]
    return errors


def fix_prices(products: list[dict[str, Any]]) -> list[str]:
    """Prix de l'IA rendus jouables, rapports gardés ; renvoie les corrections. Sous les coûts + 10 % : relevé à 125 %
    des coûts. Unité sous MIN_LOT_PRICE : vendue par lot (prix et coûts multipliés), car les coûts fixes du moteur
    (maintenance, stockage) supposent des produits de quelques dizaines d'euros au moins."""
    fixed = []
    for p in products:
        floor = (p["cost"] + p["mp"]["cost"]) * 1.1
        if p["price"] <= floor:
            p["price"] = round((p["cost"] + p["mp"]["cost"]) * 1.25, 2)
            fixed.append(f"prix de « {p['name']} » relevé à {p['price']:g} € (il ne couvrait pas ses coûts)")
        if p["price"] < MIN_LOT_PRICE:
            lot = math.ceil(MIN_LOT_PRICE / p["price"])
            p["price"], p["cost"] = round(p["price"] * lot, 2), round(p["cost"] * lot, 2)
            p["mp"]["cost"] = round(p["mp"]["cost"] * lot, 2)
            p["name"] = f"{p['name']} (lot de {lot})"[:40]
            fixed.append(f"« {p['name']} » vendu par lot de {lot} (unité trop petite pour l'économie du jeu)")
    return fixed


def machine_errors(machines: dict[str, Any]) -> list[str]:
    errors = text_errors({k: v["label"] for k, v in machines.items()})
    slowest = max(machines, key=lambda k: machines[k]["cycle_min"])
    if machines.get("m3", {}).get("cycle_min", 0) < machines[slowest]["cycle_min"]:
        errors.append("la machine m3 doit garder le temps de cycle le plus long (goulot)")
    return errors


# --- assemblage ---------------------------------------------------------------------------------------------------


def build_theme(template: dict[str, Any], sector: dict[str, Any] | None, products: list[dict[str, Any]] | None
                ) -> dict[str, Any]:  # fmt: skip
    """Thème `genere` : secteur et produits de l'IA, sinon ceux du premier thème du template."""
    base = copy.deepcopy(next(iter(template["themes"].values())))
    theme = base
    if sector is not None:
        profiles = [e["profile"] for e in base.get("extra_suppliers", [])]
        theme = base | {k: sector[k] for k in ("label", "description", "companies", "client", "extra_clients")}
        theme["extra_suppliers"] = [{"name": s["name"], "city": s["city"], "profile": p}
                                    for s, p in zip(sector["extra_suppliers"], profiles, strict=False)]  # fmt: skip
        theme["department_labels"] = dict(sector["department_labels"])
    if products is not None:
        pallet = base["products"][0]["mp"]["units_per_pallet"]  # unité du moteur (racks, camions) : celle du template
        suppliers = ([[s["name"], s["city"]] for s in sector["mp_suppliers"]] if sector is not None
                     else base["products"][0]["mp"]["suppliers"])  # fmt: skip
        theme["products"] = [{
            "name": p["name"], "category": p["category"], "price": round(float(p["price"]), 2),
            "cost": round(float(p["cost"]), 2),
            "operations": [[op, f"m{i + 1}"] for i, op in enumerate(p["operations"])],
            "mp": {"name": p["mp"]["name"], "cost": round(float(p["mp"]["cost"]), 2), "per_unit": 1,
                   "units_per_pallet": pallet, "suppliers": suppliers},
        } for p in products]  # fmt: skip
    return theme


def build_own(pack_id: str, template: dict[str, Any], parts: dict[str, Any]) -> dict[str, Any]:
    """Contenu du fichier du pack généré : `base` sur le template, puis les seules sections réécrites."""
    theme = build_theme(template, parts.get("sector"), parts.get("products"))
    own: dict[str, Any] = {
        "base": {"pack": TEMPLATE, "replace": ["themes"]}, "id": pack_id, "engine": template["engine"],
        "domain": template.get("domain", "supply-chain"), "label": f"Usine générée : {theme['label']}",
        "themes": {THEME: theme},
    }  # fmt: skip
    if machines := parts.get("machines"):
        own["machine_types"] = {k: {f: v[f] for f in ("label", "cycle_min", "mtbf_h", "mttr_h", "setup_min",
                                                      "defect_rate")} for k, v in machines.items()}  # fmt: skip
    if agents := parts.get("agents"):
        departments = copy.deepcopy(template["departments"])
        for dep in departments:
            if dep["id"] in agents and dep.get("agent"):
                dep["agent"] |= {"name": agents[dep["id"]]["name"], "job": agents[dep["id"]]["job"],
                                 "tasks": list(agents[dep["id"]]["tasks"])}  # fmt: skip
        own["departments"] = departments
    if events := parts.get("events"):
        own["events"] = {k: {"title": v["title"], "description": v["description"]} for k, v in events.items()}
    return own


def write_pack(pack_id: str, own: dict[str, Any]) -> None:
    path = pack_path(pack_id)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(yaml.safe_dump(own, allow_unicode=True, sort_keys=False), encoding="utf-8")
    load_pack.cache_clear()  # même id réécrit à chaque essai : la version en cache est périmée


def playable_errors(pack_id: str, own: dict[str, Any]) -> list[str]:
    """Pack écrit et chargé, puis une partie de référence (tous les modules, produits au maximum) en pilote auto."""
    write_pack(pack_id, own)
    try:
        pack = load_pack(pack_id)
        products = min(len(pack["themes"][THEME]["products"]), pack["limits"]["products"][1])
        spec = generate(GameParams(pack=pack_id, theme=THEME, modules=list(pack["modules"]), products=products,
                                   difficulty="equilibre", seed=1))  # fmt: skip
        check = autopilot_check(spec)
    except (ValueError, GameRuleError) as exc:
        return [f"pack refusé par le moteur : {str(exc)[:240]}"]
    if not check.get("playable"):
        return [f"partie injouable en pilote automatique (OTIF moyen {check.get('otif_mean')}, TRS moyen "
                f"{check.get('trs_mean')}) : rapproche les valeurs de l'exemple"]  # fmt: skip
    return []


# --- variables des prompts -----------------------------------------------------------------------------------------


def _lines(pairs: Any) -> str:
    return "\n".join(f"- {k} : {v}" for k, v in pairs)


def _sector_text(parts: dict[str, Any], template: dict[str, Any]) -> str:
    theme = build_theme(template, parts.get("sector"), None)
    return f"{theme['label']} — {theme['description']}"


async def design_pack(run: Any, brief: str, *, progress_stage: str = "pack") -> tuple[str | None, dict[str, str]]:
    """Écrit le pack généré section par section. `run` : `design_team._Run` (appels bornés, réparations, replis).
    Retourne (id du pack ou None si tout est repris du template, section -> « ia » ou « repli »)."""
    template = load_pack(TEMPLATE)
    said = brief
    brief = neutral_brief(brief)  # marques retirées avant le modèle ; `said` sert au contrôle des noms
    pack_id = GENERATED_PREFIX + "".join(secrets.choice(string.ascii_lowercase) for _ in range(10))  # CODE_PATTERN
    parts: dict[str, Any] = {}
    sections: dict[str, str] = {}

    def keep(name: str, value: Any) -> None:
        sections[name] = "ia" if value is not None else "repli"
        if value is not None:
            parts[name] = value

    deps = _lines((d["id"], d["label"]) for d in template["departments"] if d["id"] != "client")
    example = next(iter(template["themes"].values()))
    sample = json.dumps({k: example[k] for k in ("label", "description", "companies", "client")}, ensure_ascii=False)

    def check_sector(data: dict[str, Any], _final: bool) -> tuple[Any, list[str]]:
        errors = text_errors(data) + brand_errors({k: v for k, v in data.items() if k != "props"}, said)
        return (None, errors) if errors else (data, [])

    keep("sector", await run.ask(progress_stage, "pack.sector",
                                 {"brief": brief, "departments": deps, "example": sample},
                                 sector_schema(template), check_sector, STEP_S))  # fmt: skip

    machines_text = _lines((k, m["label"]) for k, m in template["machine_types"].items())
    product = example["products"][0]
    product_sample = json.dumps({"name": product["name"], "price": product["price"], "cost": product["cost"],
                                 "operations": [o[0] for o in product["operations"]],
                                 "mp": {k: product["mp"][k] for k in ("name", "cost", "units_per_pallet")}},
                                ensure_ascii=False)  # fmt: skip

    def check_products(data: dict[str, Any], _final: bool) -> tuple[Any, list[str]]:
        errors = product_errors(data["products"]) + brand_errors(data, said)
        if not errors and (fixed := fix_prices(data["products"])):
            run.warnings.extend(fixed)
        if not errors:
            errors = playable_errors(pack_id, build_own(pack_id, template, parts | {"products": data["products"]}))
        return (None, errors) if errors else (data["products"], [])

    keep("products", await run.ask(progress_stage, "pack.products",
                                   {"brief": brief, "sector": _sector_text(parts, template), "machines": machines_text,
                                    "example": product_sample},
                                   products_schema(), check_products, STEP_S))  # fmt: skip

    theme = build_theme(template, parts.get("sector"), parts.get("products"))
    operations = _lines((f"m{i + 1}", ", ".join(p["operations"][i][0] for p in theme["products"])) for i in range(4))
    bounds = machine_bounds(template)
    reference = _lines((k, ", ".join(f"{f} {m[f]} (de {bounds[k][f][0]:g} à {bounds[k][f][1]:g})" for f in bounds[k])
                        + f" ; {m['label']}") for k, m in template["machine_types"].items())  # fmt: skip

    def check_machines(data: dict[str, Any], _final: bool) -> tuple[Any, list[str]]:
        errors = machine_errors(data)
        if not errors:
            errors = playable_errors(pack_id, build_own(pack_id, template, parts | {"machines": data}))
        return (None, errors) if errors else (data, [])

    keep("machines", await run.ask(progress_stage, "pack.machines",
                                   {"brief": brief, "sector": _sector_text(parts, template), "operations": operations,
                                    "reference": reference},
                                   machines_schema(template), check_machines, STEP_S))  # fmt: skip

    agents_text = _lines(
        (
            d["id"],
            f"{d['label']} ; {d['agent']['name']}, {d['agent']['job']}, "
            + "; ".join(x for x in d["agent"].get("tasks", []) if not forbidden_in_text(x)),
        )
        for d in _talking(template)
    )  # fmt: skip  (tâche chiffrée du template : recopiée sinon)

    def check_texts(data: dict[str, Any], _final: bool) -> tuple[Any, list[str]]:
        errors = text_errors(data)
        return (None, errors) if errors else (data, [])

    keep("agents", await run.ask(progress_stage, "pack.agents",
                                 {"brief": brief, "sector": _sector_text(parts, template), "agents": agents_text},
                                 agents_schema(template), check_texts, STEP_S))  # fmt: skip

    effects = _lines((k, f"{e['title']} ; effet : {', '.join(e.get('effects', {}))}")
                     for k, e in template["events"].items())  # fmt: skip
    keep("events", await run.ask(progress_stage, "pack.events",
                                 {"brief": brief, "sector": _sector_text(parts, template), "events": effects},
                                 events_schema(template), check_texts, STEP_S))  # fmt: skip

    if not parts:
        pack_path(pack_id).unlink(missing_ok=True)
        load_pack.cache_clear()
        return None, sections
    own = build_own(pack_id, template, parts)
    if playable_errors(pack_id, own):  # sections valides une à une, refusées ensemble : le template sert tel quel
        run.reasons.append("pack généré refusé une fois assemblé : template utilisé")
        pack_path(pack_id).unlink(missing_ok=True)
        load_pack.cache_clear()
        return None, {k: "repli" for k in sections}
    own["generated"] = {
        "template": TEMPLATE,
        "sections": sections,
        "props": (parts.get("sector") or {}).get("props", []),
        "keywords": {p["name"]: p.get("keywords_en", []) for p in parts.get("products") or []},
    }
    write_pack(pack_id, own)
    return pack_id, sections


# --- modèles 3D du monde -------------------------------------------------------------------------------------------


def _get(url: str, timeout: float = 30) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": "gmix-world-assets"})
    with urllib.request.urlopen(request, timeout=timeout) as response:  # noqa: S310 (URL Poly Haven fixe)
        return response.read()


def polyhaven_catalog() -> dict[str, Any]:
    if not _catalog:
        _catalog.update(json.loads(_get(f"{POLYHAVEN}/assets?t=models")))
    return _catalog


def best_model(catalog: dict[str, Any], keywords: list[str]) -> str | None:
    """Modèle dont le nom, les étiquettes et catégories contiennent le plus de mots-clés (4 points au moins)."""
    words = [w.lower().strip() for w in keywords if w.strip()]
    best, score = None, 3  # un mot dans le nom seul (3 points) ne suffit pas : « line » trouvait un littoral
    for asset_id, info in catalog.items():
        name = f"{asset_id} {info.get('name', '')}".lower()
        tags = " ".join(info.get("tags", []) + info.get("categories", [])).lower()
        points = sum(
            3 * bool(re.search(rf"\b{re.escape(w)}\b", name.replace("_", " ")))
            + 2 * bool(re.search(rf"\b{re.escape(w)}\b", tags))
            for w in words
        )
        if points > score:
            best, score = asset_id, points
    return best


def download_model(asset_id: str) -> list[str]:
    """glTF 1k du modèle dans le cache (`var/world_assets/polyhaven/<id>/`) ; fichiers relatifs, déjà là ou non."""
    root = get_settings().gmix_var_dir / "world_assets" / "polyhaven" / asset_id
    index = root / "files.json"
    if index.is_file():
        return json.loads(index.read_text(encoding="utf-8"))
    gltf = json.loads(_get(f"{POLYHAVEN}/files/{asset_id}"))["gltf"]["1k"]["gltf"]
    files = {f"{asset_id}.gltf": gltf["url"]} | {rel: inc["url"] for rel, inc in gltf.get("include", {}).items()}
    total = 0
    for rel, url in files.items():
        target = (root / rel).resolve()
        if root.resolve() not in target.parents:
            raise ValueError(f"chemin hors du dossier du modèle : {rel}")
        data = _get(url, 60)
        total += len(data)
        if total > MAX_ASSET_BYTES:
            raise ValueError(f"modèle trop lourd : {asset_id}")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    index.write_text(json.dumps(sorted(files)), encoding="utf-8")
    return sorted(files)


def world_objects(pack: dict[str, Any]) -> list[dict[str, Any]]:
    """Objets à montrer : chaque produit du thème généré, puis les objets du décor (MAX_OBJECTS au plus)."""
    generated = pack.get("generated", {})
    keywords = generated.get("keywords", {})
    theme = pack["themes"].get(THEME) or next(iter(pack["themes"].values()))
    items = [{"name": p["name"], "kind": "product", "keywords": keywords.get(p["name"], [])} for p in theme["products"]]
    items += [
        {"name": p["name"], "kind": "decor", "keywords": p.get("keywords_en", [])} for p in generated.get("props", [])
    ]
    return items[:MAX_OBJECTS]


async def world_assets(run: Any, pack_id: str) -> list[dict[str, Any]]:
    """Un modèle par objet : Poly Haven (CC0) s'il en existe un, sinon des volumes simples (`asset.shape`)."""
    import asyncio

    pack = load_pack(pack_id)
    sector = pack["themes"].get(THEME, {}).get("label", "")
    try:
        catalog = await asyncio.to_thread(polyhaven_catalog)
    except OSError as exc:
        run.warnings.append(f"Poly Haven injoignable ({type(exc).__name__}) : modèles en volumes simples")
        catalog = {}
    out = []
    for item in world_objects(pack):
        entry = {"name": item["name"], "kind": item["kind"], "source": "none"}
        found = best_model(catalog, item["keywords"]) if catalog and item["keywords"] else None
        if found:
            try:
                files = await asyncio.to_thread(download_model, found)
                entry |= {"source": "polyhaven", "id": found, "files": files, "license": "CC0 1.0",
                          "url": f"https://polyhaven.com/a/{found}"}  # fmt: skip
            except (OSError, ValueError, KeyError) as exc:
                run.warnings.append(f"modèle {found} non téléchargé ({type(exc).__name__}) : volumes simples")
        if entry["source"] == "none":

            def check_shape(data: dict[str, Any], _final: bool) -> tuple[Any, list[str]]:
                for part in data["parts"]:  # rien sous le sol : le volume est remonté, sans réparation
                    part["position"][1] = max(part["position"][1], part["size"][1] / 2)
                return data["parts"], []

            parts = await run.ask("assets", "asset.shape", {"object": item["name"], "sector": sector},
                                  shape_schema(), check_shape, STEP_S)  # fmt: skip
            if parts is not None:
                entry |= {"source": "shapes", "parts": parts}
        out.append(entry)
    return out
