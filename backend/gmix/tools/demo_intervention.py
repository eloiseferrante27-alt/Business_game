"""Démonstration d'une intervention sur un équipement (objectif produit du chantier pédagogique) : dans le scénario
`tenir_service_confirme`, une équipe sans pièces de rechange constate des attentes de pièces, calcule, puis décide en
semaine 3 de stocker des pièces pour toutes les machines. Le rapport montre, à partir du moteur seul :
1. le réglage actuel (`settings.spares` de l'état public) ;
2. les données du calcul préparatoire (pannes, pièces manquantes, minutes d'attente des semaines calculées) ;
3. la décision enregistrée (entrée `decision` du journal) et son moment d'application (simulation de la semaine 3) ;
4. les conséquences mesurées, comparées à une partie jumelle (même spec, même graine) restée sans pièces.

    python -m gmix.tools.demo_intervention            (rapport Markdown)
"""

import sys
from typing import Any

from gmix.game import engine
from gmix.game.learning import template_spec

PLAYER = {"user_id": "demo", "name": "Responsable maintenance", "role": "responsable_maintenance"}
BEFORE = {"cible": "aucune", "pieces": 1}
AFTER = {"cible": "toutes", "pieces": 2}
DECISION_WEEK = 3


def _week(state: dict[str, Any]) -> dict[str, Any]:
    h = state["history"][-1]
    return {"week": h["week"], "otif": h["otif"], "missing": (h.get("spares") or {}).get("missing", 0),
            "wait_min": (h.get("spares") or {}).get("wait_min", 0), "lost": h.get("lost", 0),
            "failures": sum(w.get("failures", 0) for w in (h.get("wear") or {}).values()),
            "down_h": round(sum(w.get("down_h", 0) for w in (h.get("wear") or {}).values()), 2)}  # fmt: skip


def run(decide: bool) -> dict[str, Any]:
    """Partie jouée par le pilote, sauf la politique de pièces tenue par le joueur (BEFORE, puis AFTER si `decide`)."""
    spec, _ = template_spec("tenir_service_confirme")
    state = engine.start(spec, engine.initial_state(spec))
    weeks, decision = [], None
    while state["status"] == "running":
        values = AFTER if decide and state["week"] >= DECISION_WEEK else BEFORE
        before_setting = engine.public_state(spec, state)["settings"].get("spares")
        state, summary = engine.act(spec, state, "maintenance", "pieces_rechange", values, actor=PLAYER, manager=True)
        if decide and state["week"] == DECISION_WEEK and decision is None:
            entry = state["log"][-1]
            decision = {"week": entry["week"], "summary": summary, "setting_before": before_setting,
                        "setting_after": engine.public_state(spec, state)["settings"].get("spares"),
                        "applied_in_week": state["week"],  # la décision vaut pour la semaine en cours, simulée ensuite
                        "evidence_before": [w for w in weeks]}  # fmt: skip
        state = engine.advance(spec, state, held_roles=set())
        weeks.append(_week(state))
    return {"weeks": weeks, "decision": decision, "cash": round(state["cash"]),
            "crises": [c["id"] for c in state["learning"]["crises"] if c["template_id"] == "attente_piece"]}


def report() -> dict[str, Any]:
    return {"with": run(True), "without": run(False)}


def markdown(r: dict[str, Any]) -> str:
    d = r["with"]["decision"]
    lines = [
        f"Réglage actuel avant décision (semaine {d['week']}) : `{d['setting_before']}`",
        "Données du calcul préparatoire (semaines déjà calculées) :",
        *[f"- S{w['week']} : {w['failures']} panne(s), {w['missing']} pièce(s) manquante(s), {w['wait_min']} min "
          f"d'attente, OTIF {w['otif']} %" for w in d["evidence_before"]],
        f"Décision enregistrée (journal, S{d['week']}) : {d['summary']}",
        f"Réglage après décision : `{d['setting_after']}` ; appliqué à la simulation de S{d['applied_in_week']}",
        "",
        "| Semaine | OTIF avec / sans | Pièces manquantes | Attente (min) | Ventes perdues |",
        "|---|---|---|---|---|",
    ]  # fmt: skip
    for a, b in zip(r["with"]["weeks"], r["without"]["weeks"], strict=True):
        lines.append(f"| S{a['week']} | {a['otif']} / {b['otif']} | {a['missing']} / {b['missing']} | "
                     f"{a['wait_min']} / {b['wait_min']} | {a['lost']} / {b['lost']} |")  # fmt: skip
    lines.append(f"\nTrésorerie finale avec / sans : {r['with']['cash']} € / {r['without']['cash']} €")
    return "\n".join(lines)


def main() -> int:
    print(markdown(report()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
