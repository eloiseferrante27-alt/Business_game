"""Simulation 6 semaines : sauver_livraisons — décisions actives vs inaction (pilote auto).
Usage: .venv/bin/python sim_sauver.py
"""
import sys
sys.path.insert(0, ".")

from gmix.game.learning import template_spec
from gmix.game import engine

spec, _ = template_spec("sauver_livraisons")
ACTOR = {"user_id": "sim", "name": "Simulateur", "role": None}


def do_act(state, module, action, values):
    """Wrapper : manager=True → toutes les actions autorisées."""
    new, summary = engine.act(spec, state, module, action, values, actor=ACTOR, manager=True)
    return new


def run(label, with_decisions):
    state = engine.initial_state(spec)
    state = engine.start(spec, state)

    # Récupérer offres et lignes depuis l'état public S1
    pub = engine.public_state(spec, state)
    offers = pub.get("offers") or pub.get("factory", {}).get("offers", [])
    lines = [ln["id"] for ln in (pub.get("factory", {}).get("lines") or pub.get("lines", []))]

    if not offers:
        # chercher dans spec directement
        offers = spec.get("offers", [])
    if not lines:
        lines = [ln["id"] for ln in spec.get("lines", [])]

    best_offer = offers[0]["id"] if offers else None
    min_order = offers[0].get("min_order", 50) if offers else 50
    line0 = lines[0] if lines else None

    for week in range(1, 7):
        assert state["week"] == week, f"expected week {week}, got {state['week']}"

        if with_decisions and line0 and best_offer:
            if week == 1:
                # Commande MP : anticiper consommation 2 semaines
                try:
                    state = do_act(state, "pilotage", "commander_mp",
                                   {"offer": best_offer, "pallets": min_order * 2})
                except Exception as e:
                    print(f"  S{week} commander_mp: {e}")
                # Lancer OF
                try:
                    state = do_act(state, "pilotage", "lancer_of",
                                   {"line": line0, "lots": 2})
                except Exception as e:
                    print(f"  S{week} lancer_of: {e}")
                # Préventif maintenance
                try:
                    state = do_act(state, "maintenance", "preventif",
                                   {"line": line0, "cible": "toutes"})
                except Exception as e:
                    print(f"  S{week} preventif: {e}")

            elif week == 2:
                # S2 : retard_transport annoncé → commander de secours
                try:
                    state = do_act(state, "pilotage", "commander_mp",
                                   {"offer": best_offer, "pallets": min_order * 3})
                except Exception as e:
                    print(f"  S{week} commander_mp S2: {e}")

            elif week == 3:
                try:
                    state = do_act(state, "pilotage", "lancer_of",
                                   {"line": line0, "lots": 2})
                except Exception as e:
                    print(f"  S{week} lancer_of S3: {e}")

            elif week == 4:
                try:
                    state = do_act(state, "pilotage", "lancer_of",
                                   {"line": line0, "lots": 2})
                except Exception as e:
                    print(f"  S{week} lancer_of S4: {e}")

            elif week == 5:
                # S5 : commande_exceptionnelle annoncée → protéger goulot + OF urgent
                try:
                    state = do_act(state, "production", "proteger_goulot",
                                   {"line": line0, "mode": "tampon_avant"})
                except Exception as e:
                    print(f"  S{week} proteger_goulot: {e}")
                try:
                    state = do_act(state, "pilotage", "lancer_of",
                                   {"line": line0, "lots": 3})
                except Exception as e:
                    print(f"  S{week} lancer_of S5: {e}")
                try:
                    state = do_act(state, "pilotage", "commander_mp",
                                   {"offer": best_offer, "pallets": min_order})
                except Exception as e:
                    print(f"  S{week} commander_mp S5: {e}")

            elif week == 6:
                try:
                    state = do_act(state, "pilotage", "lancer_of",
                                   {"line": line0, "lots": 1})
                except Exception as e:
                    print(f"  S{week} lancer_of S6: {e}")

        state = engine.advance(spec, state)

    return state


state_i = run("INACTION", False)
state_d = run("DÉCISIONS", True)


def kpis(state):
    h = state.get("history", [])
    if not h:
        return {}
    otifs = [w.get("otif") for w in h if w.get("otif") is not None]
    stockouts = [w.get("stockouts", 0) for w in h]
    return {
        "status": state.get("status"),
        "semaines simulées": len(h),
        "OTIF moyen %": round(sum(otifs) / len(otifs), 1) if otifs else "?",
        "OTIF S6 %": otifs[-1] if otifs else "?",
        "ruptures (total)": sum(stockouts),
        "cash final €": round(state.get("cash", state.get("fs", {}).get("cash", 0)), 0),
    }


ki, kd = kpis(state_i), kpis(state_d)
print("\n=== RÉSULTATS 6 SEMAINES — sauver_livraisons ===")
print(f"{'':28} {'INACTION':>12} {'DÉCISIONS':>12}")
for k in ki:
    print(f"  {k:28} {str(ki[k]):>12} {str(kd.get(k,'?')):>12}")


def crises(state):
    return [(c.get("template_id"), c.get("status"), c.get("effective_week"))
            for c in state.get("learning", {}).get("crises", [])]


print(f"\nCrises inaction  : {crises(state_i)}")
print(f"Crises décisions : {crises(state_d)}")

# Vérifier fin de partie
print(f"\nFin inaction  : status={state_i.get('status')}, semaine={state_i.get('week')}")
print(f"Fin décisions : status={state_d.get('status')}, semaine={state_d.get('week')}")

# Rôles disponibles
print(f"\nRôles spec: {[r['id'] for r in spec.get('roles', [])]}")
print(f"Modules spec: {[m['id'] for m in spec.get('modules', [])]}")
