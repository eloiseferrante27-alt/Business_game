"""Scénario à décisions (pilote MODULIA, ai/scenarios/modulia.yaml) : quatre étapes A à D, quatre options chacune,
résultats déterministes, bilan noté. Seul ce module calcule ; le client n'affiche que `public_view`.

État dans `lobby.state["scenario"]` : {step, pending, choices}. `step` va de « accueil » à « bilan ». Un choix reste
modifiable (`choisir`) jusqu'à sa confirmation (`valider`), qui le verrouille et ne fait qu'une transition ; `rejouer`
remet tout à zéro. Le corrigé (`note`, `comment`) ne sort qu'au bilan.
"""

import copy
import functools
from typing import Any

import yaml

from gmix.game.engine import GameRuleError
from gmix.settings import get_settings

STEPS = ["accueil", "A", "B", "C", "D", "bilan"]
DECISIONS = STEPS[1:-1]


@functools.lru_cache
def load_scenario(scenario_id: str) -> dict[str, Any]:
    if not scenario_id.isidentifier():
        raise ValueError(f"scénario inconnu : {scenario_id}")
    path = get_settings().gmix_ai_dir / "scenarios" / f"{scenario_id}.yaml"
    if not path.is_file():
        raise ValueError(f"scénario inconnu : {scenario_id}")
    return yaml.safe_load(path.read_text(encoding="utf-8"))


def initial_state() -> dict[str, Any]:
    return {"step": "accueil", "pending": {}, "choices": {}}


# --- calculs (annexe V0.1 p. 8, une seule fois ici) ------------------------------------------------------------


def net_needs(sc: dict[str, Any]) -> list[dict[str, Any]]:
    demand = sc["constants"]["demand"]
    return [
        {"name": c["name"], "gross": c["per_desk"] * demand, "net": max(0, c["per_desk"] * demand - c["stock"]),
         "price": c["price"]}
        for c in sc["steps"]["B"]["components"]
    ]  # fmt: skip


def other_purchases(sc: dict[str, Any]) -> int:
    """Achats nets hors plateaux : identiques pour tous les choix."""
    return sum(n["net"] * n["price"] for n in net_needs(sc) if n["price"] is not None)


def quote(sc: dict[str, Any], option: dict[str, Any]) -> int:
    return option["unit_price"] * sc["constants"]["plateaux_quoted"] + option["shipping"]


def barycentre(sc: dict[str, Any]) -> tuple[float, float, int]:
    rows = sc["steps"]["A"]["documents"][0]["rows"]
    total = sum(r[4] for r in rows)
    return (round(sum(r[2] * r[4] for r in rows) / total, 4), round(sum(r[3] * r[4] for r in rows) / total, 4), total)


def outcome(sc: dict[str, Any], choices: dict[str, str]) -> dict[str, Any]:
    """Résultats des choix déjà faits (une clé absente : étape pas encore jouée, résultats correspondants absents)."""
    k, steps, out = sc["constants"], sc["steps"], {}
    if "A" in choices:
        a = steps["A"]["options"][choices["A"]]
        out |= {"network_cost": a["rent"] + a["transport"], "warehouse_capacity": a["capacity"],
                "capacity_ok": a["capacity"] >= k["min_capacity"]}  # fmt: skip
    if "B" in choices:
        b = steps["B"]["options"][choices["B"]]
        loss = k["loss_per_day"] * max(0, b["delay"] - k["max_delay_days"])
        out |= {"quote": quote(sc, b), "delay": b["delay"], "loss": loss, "other_purchases": other_purchases(sc)}
    if "C" in choices and "B" in choices:
        c = steps["C"]["options"][choices["C"]]
        hours = k["days"] * k["hours_per_day"] + c["overtime"]
        capacity = hours * k["rate_per_hour"] * c["trs"] // 100  # TRS en % entier : arrondi inférieur exact
        production = min(k["demand"], max(0, capacity - out["loss"]))
        out |= {"trs": c["trs"], "capacity": capacity, "production": production,
                "deficit": k["demand"] - production, "maintenance_cost": c["extra"],
                "transform_cost": k["transform_cost"] * production}  # fmt: skip
    if "D" in choices and "production" in out:
        d = steps["D"]["options"][choices["D"]]
        complete = out["production"] // k["order_size"]
        otif = min(complete, d["on_time"]) * 100 // k["orders"]
        out |= {"complete_orders": complete, "on_time": d["on_time"], "otif": otif, "transport_extra": d["extra"]}
        out["total_cost"] = (out["network_cost"] + out["quote"] + out["other_purchases"] + out["transform_cost"]
                             + out["maintenance_cost"] + out["transport_extra"])  # fmt: skip
    return out


def score(sc: dict[str, Any], choices: dict[str, str]) -> dict[str, Any]:
    notes = {s: sc["steps"][s]["options"][choices[s]]["note"] for s in DECISIONS}
    otif = outcome(sc, choices)["otif"]
    penalty = sc["constants"]["otif_penalty"] if otif < sc["constants"]["otif_target"] else 0
    return {"notes": notes, "penalty": penalty, "total": max(0, sum(notes.values()) - penalty)}


# --- actions ---------------------------------------------------------------------------------------------------


def act(sc: dict[str, Any], state: dict[str, Any], action_id: str, values: dict[str, Any]) -> tuple[dict, str]:
    """`commencer`, `choisir` {etape, option}, `valider` {etape}, `rejouer`. Renvoie (nouvel état, résumé)."""
    new = copy.deepcopy(state) if state else initial_state()
    step = new["step"]
    if action_id == "rejouer":
        return initial_state(), "Partie réinitialisée : choix, résultats et marqueur effacés."
    if action_id == "commencer":
        if step != "accueil":
            raise GameRuleError("La mission a déjà commencé")
        new["step"] = "A"
        return new, f"Mission A : {sc['steps']['A']['title']}"
    asked = str(values.get("etape", ""))
    if asked != step or step not in DECISIONS:
        raise GameRuleError("Cette étape n'est pas en cours" if asked in DECISIONS else "Étape inconnue")
    if action_id == "choisir":
        option = str(values.get("option", ""))
        if option not in sc["steps"][step]["options"]:
            raise GameRuleError("Option inconnue")
        new["pending"][step] = option
        return new, f"Choix {option} sélectionné (modifiable jusqu'à la validation)"
    if action_id == "valider":
        if step not in new["pending"]:
            raise GameRuleError("Choisissez une option avant de valider")
        new["choices"][step] = new["pending"].pop(step)
        new["step"] = STEPS[STEPS.index(step) + 1]
        return new, f"Décision {step} verrouillée : {new['choices'][step]}"
    raise GameRuleError("Action inconnue dans ce scénario")


# --- vues ------------------------------------------------------------------------------------------------------


def _public_option(option_id: str, option: dict[str, Any]) -> dict[str, Any]:
    return {"id": option_id, "label": option["label"]}


def sheet(sc: dict[str, Any], step: str) -> list[list[Any]]:
    """Données brutes de l'étape pour le tableur (aucune solution) : chaque document, titre puis colonnes et lignes."""
    rows: list[list[Any]] = []
    for doc in sc["steps"].get(step, {}).get("documents", []):
        rows += [[doc["id"], doc["title"]], doc["columns"], *doc["rows"]]
    return rows


def public_view(sc: dict[str, Any], state: dict[str, Any]) -> dict[str, Any]:
    """Ce que voit le joueur : missions, documents des étapes ouvertes, ses choix et leurs conséquences ; le corrigé
    et le score seulement au bilan."""
    state = state or initial_state()
    step = state["step"]
    opened = DECISIONS[: DECISIONS.index(step) + 1] if step in DECISIONS else (DECISIONS if step == "bilan" else [])
    view = {
        "id": sc["id"], "title": sc["title"], "step": step, "steps": DECISIONS, "welcome": sc["welcome"],
        "done": len(state["choices"]), "pending": state["pending"], "choices": state["choices"],
        "results": outcome(sc, state["choices"]),
        "missions": [
            {"id": s, "title": sc["steps"][s]["title"], "place": sc["steps"][s]["place"],
             "mission": sc["steps"][s]["mission"], "documents": sc["steps"][s]["documents"],
             "options": [_public_option(i, o) for i, o in sc["steps"][s]["options"].items()]}
            for s in opened
        ],
        "sheet": sheet(sc, step),
    }  # fmt: skip
    if "A" in state["choices"]:
        a = sc["steps"]["A"]["options"][state["choices"]["A"]]
        view["marker"] = {"label": a["label"], "lon": a["lon"], "lat": a["lat"]}
    if step == "bilan":
        view["bilan"] = bilan(sc, state["choices"])
    return view


def bilan(sc: dict[str, Any], choices: dict[str, str]) -> dict[str, Any]:
    """Note pédagogique (barème fixe V0.1) et performance opérationnelle, séparées ; commentaires adaptés au déficit."""
    res, sco, k, steps = outcome(sc, choices), score(sc, choices), sc["constants"], sc["steps"]
    x, y, pallets = barycentre(sc)
    rows = []
    for s in DECISIONS:
        options = sc["steps"][s]["options"]
        best = max(options, key=lambda i: options[i]["note"])
        mine = options[choices[s]]
        rows.append({"step": s, "title": sc["steps"][s]["title"], "choice": choices[s], "note": mine["note"],
                     "max": options[best]["note"], "reference": best, "comment": mine["comment"]})  # fmt: skip
    context, made, done = [], res["production"], res["complete_orders"]
    if res["loss"] and choices["C"] == "C4":
        context.append(f"Après le choix {choices['B']}, le renfort C4 atténue la perte amont : il produit {made} "
                       "bureaux ; le barème fixe lui donne pourtant moins de points que C2.")  # fmt: skip
    if res["deficit"]:
        context.append(f"Production insuffisante ({made} sur {k['demand']}) : {done} commandes complètes au plus, "
                       f"donc OTIF plafonné à {done} % quel que soit le transport.")  # fmt: skip
    if sco["penalty"]:
        context.append(f"OTIF {res['otif']} % sous {k['otif_target']} % : pénalité cumulative de "
                       f"{sco['penalty']} points.")  # fmt: skip
    return {
        "score": sco["total"], "penalty": sco["penalty"], "decisions": rows, "results": res, "context": context,
        "correction": {"pallets": pallets, "barycentre": {"lon": x, "lat": y}, "net_needs": net_needs(sc),
                       "other_purchases": other_purchases(sc),
                       "quotes": {i: quote(sc, o) for i, o in steps["B"]["options"].items()},
                       "network_costs": {i: o["rent"] + o["transport"] for i, o in steps["A"]["options"].items()}},
        "note_vs_performance": "La note mesure la conformité à la stratégie de référence du TD ; le coût est un coût "
                               "opérationnel simplifié du mois, pas un résultat comptable.",
    }  # fmt: skip
