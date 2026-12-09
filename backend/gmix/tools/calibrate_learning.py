"""Calibrage d'un scénario du catalogue pédagogique (cahier G-MIX SCN-03) : sur la MÊME spec (graine, aléas), compare
le pilote automatique, une politique inactive et des mauvaises décisions explicites. Chaque mauvaise décision est une
vraie action du moteur, réappliquée chaque semaine comme le ferait un joueur obstiné ; le pilote tient le reste.
Mesure ruptures, OTIF, ventes perdues, coûts, pannes au goulot et trésorerie. Aucun calcul propre : tout vient du
moteur (`engine.advance`, `state.last.costs`, `history`).

    python -m gmix.tools.calibrate_learning tenir_service            (tableau Markdown)
    python -m gmix.tools.calibrate_learning tenir_service_confirme --json
"""

import argparse
import json
import sys
from collections.abc import Callable
from typing import Any

from gmix.game import engine
from gmix.game.learning import template_spec

MANAGER = {"user_id": "calibrage", "name": "Calibrage", "role": None}
Policy = Callable[[dict[str, Any], dict[str, Any]], tuple[dict[str, Any], set[str] | None]]


def _act(spec: dict, state: dict, module: str, action: str, values: dict) -> dict:
    return engine.act(spec, state, module, action, values, actor=MANAGER, manager=True)[0]


def _lines(spec: dict) -> list[str]:
    return [line["id"] for line in spec["lines"]]


def pilot(spec: dict, state: dict) -> tuple[dict, set[str] | None]:
    return state, set()  # aucun rôle tenu : le pilote automatique joue toutes les actions


def inactive(spec: dict, state: dict) -> tuple[dict, set[str] | None]:
    return state, {r["id"] for r in spec["roles"]}  # tous les rôles tenus, aucune décision


def no_material(spec: dict, state: dict) -> tuple[dict, set[str] | None]:
    """Aucune commande de matière : l'acheteur tient son rôle mais ne commande jamais (le pilote fait le reste)."""
    buyer = next(r["id"] for r in spec["roles"] if engine.role_actions(spec, r["id"]) == {"commander_mp"})
    return state, {buyer}


def cheap_unreliable(spec: dict, state: dict) -> tuple[dict, set[str] | None]:
    """Commande hebdomadaire maximale chez l'offre la moins chère, la moins fiable."""
    offer = min(spec["offers"], key=lambda o: o.get("reliability", 100))
    return _act(spec, state, "pilotage", "commander_mp", {"offer": offer["id"], "pallets": 6}), set()


def overproduce(spec: dict, state: dict) -> tuple[dict, set[str] | None]:
    """Lancement massif d'ordres de fabrication (40 lots par ligne chaque semaine)."""
    for line in _lines(spec):
        state = _act(spec, state, "pilotage", "lancer_of", {"line": line, "lots": 40})
    return state, set()


def no_preventive(spec: dict, state: dict) -> tuple[dict, set[str] | None]:
    """Préventif supprimé sur toutes les lignes."""
    for line in _lines(spec):
        state = _act(spec, state, "maintenance", "preventif", {"line": line, "cible": "aucune"})
    return state, set()


def no_spares(spec: dict, state: dict) -> tuple[dict, set[str] | None]:
    """Aucune pièce de rechange en stock."""
    return _act(spec, state, "maintenance", "pieces_rechange", {"cible": "aucune", "pieces": 1}), set()


POLICIES: dict[str, tuple[str, Policy]] = {
    "pilote": ("Pilote automatique", pilot),
    "inactif": ("Inactif (aucune décision)", inactive),
    "sans_matiere": ("Aucune commande de matière", no_material),
    "achat_peu_fiable": ("Achat maximal au moins fiable", cheap_unreliable),
    "surproduction": ("Lancement massif d'OF", overproduce),
    "sans_preventif": ("Préventif supprimé", no_preventive),
    "sans_pieces": ("Aucune pièce de rechange", no_spares),
}


def play(spec: dict[str, Any], policy: Policy) -> dict[str, Any]:
    state = engine.start(spec, engine.initial_state(spec))
    costs: dict[str, float] = {}
    while state["status"] == "running":
        state, held = policy(spec, state)
        state = engine.advance(spec, state, held_roles=held)
        for key, value in (state["last"].get("costs") or {}).items():
            costs[key] = costs.get(key, 0) + value
    history = state["history"]
    otif = [h["otif"] for h in history if h.get("otif") is not None]
    verdicts = {c["id"]: c["verdict"] for c in engine.debrief(spec, state)["criteria"]}
    return {
        "otif": round(sum(otif) / len(otif), 1) if otif else None,
        "stockouts": sum(h.get("stockouts") or 0 for h in history),
        "lost": sum(h.get("lost") or 0 for h in history),
        "failures": sum(w.get("failures", 0) for h in history for w in (h.get("wear") or {}).values()),
        "costs": round(sum(costs.values())),
        "cost_detail": {k: round(v) for k, v in costs.items()},
        "cash": round(state["cash"]),
        "verdicts": verdicts,
        "met": sum(v == "atteint" for v in verdicts.values()),
        "criteria": len(verdicts),
    }


def calibrate(template_id: str) -> dict[str, Any]:
    spec, warnings = template_spec(template_id)
    return {
        "template": template_id,
        "params": {
            k: spec["params"].get(k) for k in ("difficulty", "weeks", "seed", "events", "event_plan", "tunings")
        },
        "warnings": warnings,
        "results": {pid: {"label": label} | play(spec, policy) for pid, (label, policy) in POLICIES.items()},
    }


def markdown(report: dict[str, Any]) -> str:
    rows = [
        "| Politique | OTIF moyen | Jours-ligne en rupture | Ventes perdues | Pannes au goulot | Coûts | Trésorerie finale | Critères atteints |",  # noqa: E501
        "|---|---|---|---|---|---|---|---|",
    ]
    for r in report["results"].values():
        rows.append(
            f"| {r['label']} | {r['otif']} % | {r['stockouts']} | {r['lost']} | {r['failures']} | "
            f"{r['costs']:,} € | {r['cash']:,} € | {r['met']}/{r['criteria']} |".replace(",", " ")
        )
    return "\n".join(rows)


def main() -> int:
    parser = argparse.ArgumentParser(description="Calibrage d'un scénario pédagogique (même spec, politiques).")
    parser.add_argument("template")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    report = calibrate(args.template)
    print(json.dumps(report, ensure_ascii=False, indent=1) if args.json else markdown(report))
    return 0


if __name__ == "__main__":
    sys.exit(main())
