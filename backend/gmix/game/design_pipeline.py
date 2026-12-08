"""Pièces pures de la conception en équipe (ADR 0013, annexe 0013 §5 ter) : schémas JSON des étapes 1, 4, 6 et 7,
contrôles et complétions, replis, `carry_over`, empreinte de structure. Aucune entrée-sortie (hors lecture du pack),
aucun appel au modèle (`gmix.llm.design_team` les orchestre) ; entrées et sorties sont des dictionnaires JSON, jamais
modifiés en place. Un texte conçu ne contient ni chiffre ni lien (schémas à liste blanche `TEXT_CHARS`)."""

import copy
import hashlib
import json
from typing import Any, get_args

from pydantic import ValidationError

from gmix.game import engine
from gmix.game.generation import autopilot_check
from gmix.game.layout import check_placement
from gmix.game.spec import (
    FINANCE_INDICATORS,
    INDICATORS,
    TEXT_CHARS,
    Bloom,
    DebriefQuestion,
    DesignObjective,
    GameParams,
    SimSpec,
    default_params,
    forbidden_in_text,
    load_pack,
)
from gmix.settings import get_settings

MAX_CAST = 8  # PNJ nommés par l'étape 6 (les suivants gardent ceux du pack)
MAX_EXCERPTS = 4  # passages retenus par l'étape 1
STRUCTURE_PLAYERS_KEYS = ("players_min", "players_max")


# --- Utilitaires ----------------------------------------------------------------------------------------------------


def _enum(values: Any) -> dict[str, Any]:
    return {"type": "string", "enum": list(values)}


def _text(low: int, high: int) -> dict[str, Any]:
    return {"type": "string", "pattern": f"^[{TEXT_CHARS}]{{{low},{high}}}$"}


def _obj(props: dict[str, Any]) -> dict[str, Any]:
    return {"type": "object", "properties": props, "required": list(props), "additionalProperties": False}


def _ids(excerpt_ids: list[str], limit: int) -> dict[str, Any]:
    items = {"type": "array", "maxItems": limit if excerpt_ids else 0}
    return items | ({"items": _enum(excerpt_ids)} if excerpt_ids else {})


def _messages(error: ValueError) -> list[str]:
    """Messages d'une ValidationError ou ValueError : un par écart (les contrôles joignent par « ; »)."""
    if isinstance(error, ValidationError):
        out = [str(e["msg"]).removeprefix("Value error, ") for e in error.errors()]
    else:
        out = [str(error)]
    return [m.strip() for text in out for m in text.split("; ") if m.strip()]


def brief_sha256(brief: str) -> str:
    return hashlib.sha256(" ".join(brief.split()).encode()).hexdigest()


def pack_sha256(pack_id: str) -> str:
    """Octets du fichier du pack (`atelier` : ai/simulation.yaml)."""
    ai = get_settings().gmix_ai_dir
    path = ai / "simulation.yaml" if pack_id == "atelier" else ai / "packs" / f"{pack_id}.yaml"
    return hashlib.sha256(path.read_bytes()).hexdigest()


# --- Étape 1 : domaine ----------------------------------------------------------------------------------------------


def domain_context(packs: list[str]) -> list[dict[str, Any]]:
    """Pour chaque pack permis : id, libellé, description, titres des modules (variables du prompt design.domain)."""
    out = []
    for pid in packs:
        pack = load_pack(pid)
        out.append({"id": pid, "label": pack.get("label") or pack.get("title") or pid,
                    "description": pack.get("description", ""),
                    "modules": [m["title"] for m in pack["modules"].values()]})  # fmt: skip
    return out


def domain_schema(packs: list[str], excerpt_ids: list[str]) -> dict[str, Any]:
    return _obj({"pack": _enum(packs), "excerpt_ids": _ids(excerpt_ids, MAX_EXCERPTS)})


def domain_choice(
    raw: dict[str, Any] | None, packs: list[str], pack: str, excerpt_ids: list[str]
) -> tuple[str, list[str]]:
    """Pack et passages retenus ; une sortie hors liste donne le repli (`pack` du formulaire, aucun passage)."""
    if not isinstance(raw, dict) or raw.get("pack") not in packs:
        return pack, []
    chosen = [x for x in dict.fromkeys(raw.get("excerpt_ids") or []) if x in excerpt_ids]
    return raw["pack"], chosen[:MAX_EXCERPTS]


def revalidate_keep(keep: dict[str, Any], pack_id: str) -> tuple[dict[str, Any], list[str]]:
    """`keep` revalidé sur le pack choisi : une clé refusée est retirée et nommée (avertissements)."""
    base, kept, warnings = default_params(pack_id), {}, []
    for key, value in keep.items():
        try:
            GameParams(**(base | {key: value}))
            kept[key] = value
        except ValueError:
            warnings.append(f"contrainte {key} retirée : refusée par le pack {pack_id}")
    return kept, warnings


# --- Étape 4 : monde ------------------------------------------------------------------------------------------------


def building_bounds(pack: dict[str, Any], imposed: int | None = None) -> tuple[int, int] | None:
    """(min, max) de bâtiments à proposer ; None si le pack n'a qu'un bâtiment (étape 4 sans objet)."""
    low, high, _ = pack.get("limits", {}).get("buildings", (1, 1, 1))
    if imposed is not None:
        return (imposed, imposed) if imposed > 1 else None
    return (low, high) if high > 1 else None


def interior_departments(pack: dict[str, Any]) -> list[dict[str, str]]:
    return [{"id": d["id"], "label": d["label"]} for d in pack.get("departments", []) if not d.get("external")]


def archetypes(pack: dict[str, Any]) -> list[dict[str, Any]]:
    """Archétypes : id, libellé, pièces (libellé et départements acceptés)."""
    return [{"id": k, "label": v["label"],
             "rooms": [{"label": r["label"], "departments": list(r.get("blocks", []))} for r in v["rooms"].values()]}
            for k, v in pack.get("building_archetypes", {}).items()]  # fmt: skip


def zoning_text(pack: dict[str, Any]) -> list[str]:
    """Règles de zonage du pack en français (variable du prompt design.world)."""
    labels = {d["id"]: d["label"] for d in pack.get("departments", [])}
    out = []
    for rule in pack.get("zoning_rules", []):
        a, b = (labels.get(d, d) for d in rule["departments"])
        out.append(
            {
                "together": f"{a} et {b} : dans la même pièce ou le même bâtiment",
                "apart": f"{a} et {b} : éloignés l'un de l'autre",
                "same_building": f"{a} et {b} : dans le même bâtiment",
                "max_walk_m": f"{a} et {b} : à une courte marche l'un de l'autre",
            }.get(rule["type"], f"{a}, {b}")
        )
    return out


def world_schema(pack: dict[str, Any], imposed: int | None = None) -> dict[str, Any] | None:
    bounds = building_bounds(pack, imposed)
    if bounds is None:
        return None
    building = _obj({"archetype": _enum(pack["building_archetypes"]),
                     "department_ids": {"type": "array", "items": _enum(d["id"] for d in interior_departments(pack)),
                                        "maxItems": len(interior_departments(pack))}})  # fmt: skip
    return _obj({"ambiance": _enum(pack.get("ambiances", {})),
                 "buildings": {"type": "array", "items": building, "minItems": bounds[0],
                               "maxItems": bounds[1]}})  # fmt: skip


def complete_world(
    raw: dict[str, Any] | None, pack: dict[str, Any], params: dict[str, Any]
) -> tuple[dict[str, Any], list[str]]:
    """(champs de GameParams de la section monde, écarts). Un département omis va au premier bâtiment dont l'archétype
    l'accepte, un département cité deux fois reste dans le premier. `params` : GameParams en dict, sans plan."""
    raw = raw if isinstance(raw, dict) else {}
    kinds = pack.get("building_archetypes", {})
    plan, seen = [], set()
    for b in raw.get("buildings") or []:
        depts = [d for d in dict.fromkeys(b.get("department_ids") or []) if d not in seen]
        seen |= set(depts)
        plan.append({"archetype": b.get("archetype"), "department_ids": depts})
    for d in (x["id"] for x in interior_departments(pack)):
        if d in seen:
            continue
        home = next((b for b in plan if d in {x for r in kinds.get(b["archetype"], {}).get("rooms", {}).values()
                                              for x in r.get("blocks", [])}), None)  # fmt: skip
        if home is not None:
            home["department_ids"].append(d)
    for b in plan:  # D3-8 : un bâtiment vide reçoit un département du plus chargé (si son archétype l'accepte)
        accepted = {x for r in kinds.get(b["archetype"], {}).get("rooms", {}).values() for x in r.get("blocks", [])}
        full = max(plan, key=lambda p: len(p["department_ids"]))
        cands = [d for d in reversed(full["department_ids"]) if d in accepted][: len(full["department_ids"]) - 1]
        for n in range(1, len(cands) + 1) if not b["department_ids"] else ():  # plus petit lot valide
            trial = [{**p, "department_ids": [d for d in p["department_ids"] if p is b or d not in cands[:n]]
                      + (cands[:n] if p is b else [])} for p in plan]  # fmt: skip
            try:
                GameParams(**(params | {"world_plan": trial, "buildings": len(plan)}))
            except ValueError:
                continue
            plan[:] = trial
            break
    plan = [b for b in plan if b["department_ids"]]
    fields = {"world_plan": plan, "buildings": len(plan), "ambiance": raw.get("ambiance")}
    try:
        GameParams(**(params | fields))
    except ValueError as e:
        return fields, _messages(e)
    return fields, []


def fallback_world() -> dict[str, Any]:
    """Repli : programme de référence du pack (plan vide)."""
    return {"world_plan": [], "ambiance": None}


# --- Étape 6 : personnages ------------------------------------------------------------------------------------------


def cast_agents(spec: dict[str, Any]) -> list[dict[str, Any]]:
    """PNJ mis en scène (les 8 premiers) : id, métier, département, nom actuel (variables du prompt design.cast)."""
    return [{"id": a["id"], "job": a["job"], "department_id": a.get("department_id"), "name": a["name"]}
            for a in spec["agents"][:MAX_CAST]]  # fmt: skip


def allowed_personalities(spec: dict[str, Any], pack: dict[str, Any]) -> list[str]:
    return list(pack["agent_tones"][spec["params"]["agent_tone"]]["personalities"])


def cast_schema(spec: dict[str, Any], pack: dict[str, Any]) -> dict[str, Any]:
    agent = _obj({"agent_id": _enum(a["id"] for a in cast_agents(spec)), "name": _text(2, 30),
                  "personality": _enum(allowed_personalities(spec, pack)), "backstory": _text(20, 160)})  # fmt: skip
    return _obj({"agents": {"type": "array", "items": agent, "maxItems": MAX_CAST}})


def complete_cast(
    raw: dict[str, Any] | None, spec: dict[str, Any], pack: dict[str, Any]
) -> tuple[list[dict[str, Any]], list[str]]:
    """(personnages valides, écarts). Un PNJ omis garde sa fiche du pack."""
    known = {a["id"] for a in cast_agents(spec)}
    traits = set(allowed_personalities(spec, pack))
    cast, errors, seen = [], [], set()
    for c in (raw or {}).get("agents") or []:
        who = c.get("agent_id")
        if who not in known:
            errors.append(f"personnage inconnu : {who}")
        elif who in seen:
            errors.append(f"personnage en double : {who}")
        elif c.get("personality") not in traits:
            errors.append(f"caractère inconnu : {c.get('personality')}")
        elif forbidden_in_text(f"{c.get('name')} {c.get('backstory')}"):
            errors.append(f"personnage {who} : ni chiffre ni lien dans un texte conçu")
        elif not (2 <= len(c.get("name", "")) <= 30 and 20 <= len(c.get("backstory", "")) <= 160):
            errors.append(f"personnage {who} : nom ou fiche de longueur refusée")
        else:
            seen.add(who)
            cast.append({k: c[k] for k in ("agent_id", "name", "personality", "backstory")})
    return cast, errors


def fallback_cast() -> list[dict[str, Any]]:
    return []


def apply_cast(spec: dict[str, Any], cast: list[dict[str, Any]], pack: dict[str, Any]) -> dict[str, Any]:
    """Copie de la spec dont les PNJ du cast portent le nom, le caractère et la fiche conçus ."""
    out = copy.deepcopy(spec)
    by_id = {a["id"]: a for a in out["agents"]}
    for c in cast:
        agent = by_id.get(c["agent_id"])
        if agent is not None:
            agent.update(name=c["name"], backstory=c["backstory"],
                         personality={"id": c["personality"], **pack["personalities"][c["personality"]]})  # fmt: skip
    return out


# --- Étape 7 : parcours ---------------------------------------------------------------------------------------------


def allowed_indicators(spec: dict[str, Any]) -> tuple[str, ...]:
    base = INDICATORS["factory" if spec.get("factory") else "weekly"]
    return base + FINANCE_INDICATORS if spec.get("finance") else base


def played_notions(spec: dict[str, Any], pack: dict[str, Any]) -> list[dict[str, Any]]:
    """Notions des modules joués : id, libellé, description, modules qui les portent, indicateurs déclarés."""
    texts = {n["id"]: n for n in spec["notions"]}
    allowed = allowed_indicators(spec)
    carried: dict[str, list[str]] = {}
    for m in spec["modules"]:
        own = list(m["notions"]) + [n for a in spec["agents"] if a.get("module_id") == m["id"] for n in a["notions"]]
        for n in own:
            if m["id"] not in carried.setdefault(n, []):
                carried[n].append(m["id"])
    return [{"id": n, "label": texts[n]["title"], "text": texts[n]["text"], "module_ids": mods,
             "indicators": [i for i in pack.get("notions", {}).get(n, {}).get("indicators", []) if i in allowed]}
            for n, mods in carried.items() if n in texts]  # fmt: skip


def journey_schema(spec: dict[str, Any], pack: dict[str, Any], excerpt_ids: list[str]) -> dict[str, Any]:
    notions = [n["id"] for n in played_notions(spec, pack)]
    objective = _obj({"verb": _enum(get_args(Bloom)), "text": _text(10, 140),
                      "notion_ids": {"type": "array", "items": _enum(notions), "minItems": 1, "maxItems": 2},
                      "indicator": _enum(allowed_indicators(spec)), "excerpt_ids": _ids(excerpt_ids, 2),
                      "question": _text(15, 200)})  # fmt: skip
    return _obj({"title": _text(10, 80), "context": _text(20, 700),
                 "objectives": {"type": "array", "items": objective, "minItems": 2, "maxItems": 4}})  # fmt: skip


def complete_journey(raw: dict[str, Any] | None, spec: dict[str, Any], pack: dict[str, Any],
                     excerpt_ids: list[str] | None = None, *, strict: bool = True,
                     ) -> tuple[dict[str, Any], list[str], list[str]]:  # fmt: skip
    """(parcours, écarts à réparer, avertissements). Ids `o1`... et `q1`..., modules déduits des notions, indicateur
    qu'aucune notion ne déclare remplacé (avertissement). `strict` : un passage retenu mais non cité est un écart ;
    sinon il est retiré sans bruit (seconde passe, après la réparation)."""
    raw = raw if isinstance(raw, dict) else {}
    notions = {n["id"]: n for n in played_notions(spec, pack)}
    allowed = allowed_indicators(spec)
    retained = list(excerpt_ids or [])
    errors, warnings, objectives, debrief = [], [], [], []
    for o in (raw.get("objectives") or [])[:4]:
        rank = len(objectives) + 1
        ids = [n for n in dict.fromkeys(o.get("notion_ids") or []) if n in notions][:2]
        if not ids:
            errors.append(f"objectif o{rank} : aucune notion des modules joués")
            continue
        declared = [i for n in ids for i in notions[n]["indicators"]]
        indicator = o.get("indicator")
        if indicator not in allowed or (declared and indicator not in declared):
            indicator = (declared or list(allowed))[0]
            warnings.append(f"objectif o{rank} : indicateur remplacé par {indicator}")
        built = {"id": f"o{rank}", "verb": o.get("verb"), "text": o.get("text", ""), "notion_ids": ids,
                 "indicator": indicator, "excerpt_ids": [x for x in dict.fromkeys(o.get("excerpt_ids") or [])
                                                         if x in retained][:2],
                 "module_ids": list(dict.fromkeys(m for n in ids for m in notions[n]["module_ids"]))[:3]}  # fmt: skip
        question = {"id": f"q{rank}", "text": o.get("question", ""), "objective_id": f"o{rank}", "notion_id": ids[0]}
        try:
            DesignObjective.model_validate(built)
            DebriefQuestion.model_validate(question)
        except ValidationError:
            errors.append(f"objectif o{rank} : texte ou question de longueur refusée")
            continue
        if forbidden_in_text(f"{built['text']} {question['text']}"):
            errors.append(f"objectif o{rank} : ni chiffre ni lien dans un texte conçu")
            continue
        objectives.append(built)
        debrief.append(question)
    if len(objectives) < 2:
        errors.append("au moins 2 objectifs valides attendus")
    title, context = str(raw.get("title", "")), str(raw.get("context", ""))
    if not 10 <= len(title) <= 80 or not 20 <= len(context) <= 700 or forbidden_in_text(f"{title} {context}"):
        errors.append("titre ou contexte refusé (longueur, chiffre ou lien)")
    cited = {x for o in objectives for x in o["excerpt_ids"]}
    if strict:
        errors += [f"passage {x} retenu mais cité par aucun objectif" for x in retained if x not in cited]
    return {"title": title, "context": context, "objectives": objectives, "debrief": debrief}, errors, warnings


def default_objectives(spec: dict[str, Any], pack: dict[str, Any]) -> list[dict[str, Any]]:
    """Repli : 2 objectifs tirés des notions des modules joués (modules et notions distincts si possible)."""
    pairs = [(m, n) for n in played_notions(spec, pack) for m in n["module_ids"]]
    first = pairs[0]
    second = next((p for p in pairs if p[1]["id"] != first[1]["id"] and p[0] != first[0]),
                  next((p for p in pairs if p[1]["id"] != first[1]["id"]), pairs[-1]))  # fmt: skip
    allowed = allowed_indicators(spec)
    out = []
    for rank, ((module, notion), verb) in enumerate(
        zip((first, second), ("identifier", "expliquer"), strict=True), start=1
    ):
        label = notion["label"] if not forbidden_in_text(notion["label"]) else notion["id"].replace("_", " ")
        out.append({"id": f"o{rank}", "verb": verb, "text": f"la notion « {label} » dans ce jeu"[:140],
                    "notion_ids": [notion["id"]], "indicator": (notion["indicators"] or list(allowed))[0],
                    "module_ids": [module], "excerpt_ids": []})  # fmt: skip
    return out


def fallback_journey(spec: dict[str, Any], pack: dict[str, Any]) -> dict[str, Any]:
    """Repli : titre du jeu, contexte = description du secteur, objectifs par défaut, débrief vide."""
    description = pack["themes"].get(spec["meta"]["theme"], {}).get("description", "")
    if len(description) < 20 or forbidden_in_text(description):
        description = f"Vous dirigez {spec['meta']['company']} et pilotez sa chaîne logistique semaine après semaine."
    return {"title": spec["meta"]["title"], "context": description[:700],
            "objectives": default_objectives(spec, pack), "debrief": []}  # fmt: skip


def cited_excerpts(objectives: list[dict[str, Any]], hits: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """`spec.trainer_excerpts` : les passages cités par un objectif, validés (`hits` : dicts du passage)."""
    cited = {x for o in objectives for x in o["excerpt_ids"]}
    return [{"id": h["id"], "document_id": str(h["document_id"]), "title": h["title"][:120], "text": h["text"][:600],
             "validated": True, "page": h.get("page")} for h in hits if h["id"] in cited]  # fmt: skip


def build_design(*, brief: str, audience: str, keep: dict[str, Any], journey: dict[str, Any],
                 cast: list[dict[str, Any]], sections: dict[str, str], seed: int, pack_id: str, unmet: list[str],
                 model: str | None = None, prompts: dict[str, int] | None = None, tokens: dict[str, int] | None = None,
                 duration_ms: int = 0, stages_ms: dict[str, int] | None = None, repairs: list[str] | None = None,
                 warnings: list[str] | None = None) -> dict[str, Any]:  # fmt: skip
    """`spec.design` d'un jeu sorti d'un job de conception, sections en repli comprises."""
    return {"version": 1, "brief": brief, "audience": audience,
            "fixed": {k: v for k, v in keep.items() if k not in STRUCTURE_PLAYERS_KEYS},
            "context": journey["context"], "objectives": journey["objectives"], "debrief": journey["debrief"],
            "unmet": [u[:120] for u in unmet[:3]], "cast": cast[:MAX_CAST],
            "origin": {"sections": sections, "model": model, "prompts": prompts or {}, "seed": seed,
                       "brief_sha256": brief_sha256(brief), "pack_sha256": pack_sha256(pack_id),
                       "duration_ms": duration_ms, "tokens": tokens or {}, "repairs": (repairs or [])[:30],
                       "warnings": (warnings or [])[:30], "stages_ms": stages_ms or {}}}  # fmt: skip


# --- Étape 8 : contrôle ---------------------------------------------------------------------------------------------

_JOURNEY_LOCS = {"objectives", "debrief", "context", "unmet"}
_JOURNEY_WORDS = ("objectif", "question", "passage", "contexte", "notion", "indicateur", "module inactif")


def _section_of(message: str, loc: tuple[Any, ...] = ()) -> str:
    if loc[:1] == ("design",) and len(loc) > 1:
        return "cast" if loc[1] == "cast" else "journey" if loc[1] in _JOURNEY_LOCS else "concept"
    if message.startswith(("personnage", "caractère")):
        return "cast"
    if message.startswith(_JOURNEY_WORDS):
        return "journey"
    if message.startswith(("plan du monde", "bâtiment")):
        return "world"
    return "concept"


def section_errors(spec: dict[str, Any]) -> dict[str, list[str]]:
    """Écarts d'une spec par section (`concept`, `world`, `cast`, `journey`) : `SimSpec`, `check_placement`, puis
    jouabilité en pilote automatique ; {} si tout passe."""
    found: dict[str, list[str]] = {}
    try:
        SimSpec.model_validate(spec)
    except ValidationError as e:
        for err in e.errors():
            for m in [x for x in str(err["msg"]).removeprefix("Value error, ").split("; ") if x.strip()]:
                found.setdefault(_section_of(m, tuple(err["loc"])), []).append(m)
        return found
    pack = load_pack(spec["params"]["pack"])
    if placement := check_placement(spec, pack):
        found["world"] = list(placement)
    if not autopilot_check(spec)["playable"]:
        found["concept"] = ["la partie en pilote automatique n'atteint pas ses critères"]
    return found


# --- Régénération : ce que garde un nouveau calcul ------------------------------------------------------------------


def carry_over(old: dict[str, Any], new: dict[str, Any], pack: dict[str, Any]) -> tuple[dict[str, Any], list[str]]:
    """Spec `new` (recalculée) qui reprend de `old` : le `design` (personnages réappliqués aux PNJ encore présents,
    objectifs gardés si `SimSpec` les accepte, sinon `default_objectives` et `journey: repli`), les passages encore
    cités et le titre conçu. Avertissements ajoutés à `design.origin.warnings` (30 au plus) et rendus."""
    design = old.get("design")
    if not design:
        return copy.deepcopy(new), []
    last: ValueError | None = None
    for keep_objectives, keep_cast in ((True, True), (False, True), (False, False)):
        out, warnings = copy.deepcopy(new), []
        d = copy.deepcopy(design)
        ids = {a["id"] for a in out["agents"]}
        cast = [
            c
            for c in d.get("cast", [])
            if keep_cast and c["agent_id"] in ids and c["personality"] in pack["personalities"]
        ]
        warnings += [f"personnage {c['agent_id']} : absent du nouveau jeu, fiche retirée"
                     for c in d.get("cast", []) if c not in cast]  # fmt: skip
        out = apply_cast(out, cast, pack)
        d["cast"] = cast
        if keep_objectives:
            kept = {x for o in d["objectives"] for x in o.get("excerpt_ids", [])}
            out["trainer_excerpts"] = [e for e in old.get("trainer_excerpts", []) if e["id"] in kept]
            if d["origin"]["sections"].get("journey") != "repli":
                out["meta"]["title"] = old["meta"]["title"]
        else:
            d["objectives"], d["debrief"] = default_objectives(out, pack), []
            d["origin"]["sections"]["journey"] = "repli"
            out["trainer_excerpts"] = []
            warnings.append("objectifs : plus compatibles avec le nouveau jeu, objectifs par défaut")
        d["origin"]["warnings"] = (d["origin"].get("warnings", []) + warnings)[-30:]
        out["design"] = d
        try:
            SimSpec.model_validate(out)
        except ValueError as e:
            last = e
            continue
        return out, warnings
    raise ValueError(f"carry_over : spec refusée même avec les objectifs par défaut : {last}")


# --- Empreinte de structure -----------------------------------------------------------------------------------------


def structure_fingerprint(spec: dict[str, Any]) -> str:
    """12 premiers caractères hexadécimaux du SHA-256 de la structure du jeu (bâtiments, comptes, réseau, rôles) :
    deux jeux de même empreinte ne se distinguent pas par leur forme (série V, annexe 0013 §5 ter)."""
    params = spec["params"]
    plan = params.get("world_plan") or []
    buildings = ([[b["archetype"], sorted(b["department_ids"])] for b in plan]
                 or [["reference", params.get("buildings") or 1]])  # fmt: skip
    structure = {"buildings": buildings, "products": len(spec["products"]), "lines": len(spec["lines"]),
                 "suppliers": len(spec["suppliers"]), "clients": len((spec.get("factory") or {}).get("clients", [])),
                 "network": sorted(params.get("network", {}).items()),
                 "roles": sorted(engine.role_plan(spec, params["players_max"]))}  # fmt: skip
    return hashlib.sha256(json.dumps(structure, sort_keys=True).encode()).hexdigest()[:12]
