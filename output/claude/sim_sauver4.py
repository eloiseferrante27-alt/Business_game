"""Simulation propre avec vrais IDs, lecture OTIF semaine par semaine."""
import sys, copy
sys.path.insert(0, ".")

from gmix.game.learning import template_spec
from gmix.game import engine

spec, _ = template_spec("sauver_livraisons")
ACTOR = {"user_id": "sim", "name": "Simulateur", "role": None}

# IDs réels
OFFER = "o1"
MIN_ORDER = next(o["min_order"] for o in spec["offers"] if o["id"] == OFFER)
LINE = "l1"


def do_act(state, module, action, values):
    new, _ = engine.act(spec, state, module, action, values, actor=ACTOR, manager=True)
    return new


def run(label, with_decisions):
    state = engine.initial_state(spec)
    state = engine.start(spec, state)

    for week in range(1, 7):
        if with_decisions:
            if week == 1:
                try:
                    state = do_act(state, "pilotage", "commander_mp", {"offer": OFFER, "pallets": MIN_ORDER * 4})
                except Exception as e:
                    print(f"  S{week} commander_mp: {e}")
                try:
                    state = do_act(state, "pilotage", "lancer_of", {"line": LINE, "lots": 8})
                except Exception as e:
                    print(f"  S{week} lancer_of: {e}")
                try:
                    state = do_act(state, "maintenance", "preventif", {"line": LINE, "cible": "toutes"})
                except Exception as e:
                    print(f"  S{week} preventif: {e}")

            elif week == 2:
                # retard annoncé S2 → commander beaucoup
                try:
                    state = do_act(state, "pilotage", "commander_mp", {"offer": OFFER, "pallets": MIN_ORDER * 6})
                except Exception as e:
                    print(f"  S{week} commander_mp: {e}")
                try:
                    state = do_act(state, "pilotage", "lancer_of", {"line": LINE, "lots": 8})
                except Exception as e:
                    print(f"  S{week} lancer_of: {e}")

            elif week in (3, 4):
                try:
                    state = do_act(state, "pilotage", "lancer_of", {"line": LINE, "lots": 8})
                except Exception as e:
                    print(f"  S{week} lancer_of: {e}")

            elif week == 5:
                # commande_exceptionnelle annoncée S5
                try:
                    state = do_act(state, "production", "proteger_goulot", {"line": LINE, "mode": "tampon_avant"})
                except Exception as e:
                    print(f"  S{week} proteger_goulot: {e}")
                try:
                    state = do_act(state, "pilotage", "lancer_of", {"line": LINE, "lots": 10})
                except Exception as e:
                    print(f"  S{week} lancer_of: {e}")
                try:
                    state = do_act(state, "pilotage", "commander_mp", {"offer": OFFER, "pallets": MIN_ORDER * 4})
                except Exception as e:
                    print(f"  S{week} commander_mp: {e}")

            elif week == 6:
                try:
                    state = do_act(state, "pilotage", "lancer_of", {"line": LINE, "lots": 6})
                except Exception as e:
                    print(f"  S{week} lancer_of: {e}")

        state = engine.advance(spec, state)

    h = state.get("history", [])
    print(f"\n{label}")
    for w in h:
        otif = w.get("otif", "?")
        ev = w.get("event", "")
        cash = w.get("cash_end", w.get("cash", "?"))
        print(f"  S{w['week']}: OTIF={otif:5}%  event={ev or '-':30}  cash={cash}")
    print(f"  FINAL: status={state.get('status')}  cash={state.get('cash', state.get('fs',{}).get('cash','?')):.0f}")
    return state


state_i = run("INACTION (pilote auto)", False)
state_d = run("DÉCISIONS actives", True)

crises_i = [(c.get("template_id"), c.get("status"), c.get("effective_week"))
            for c in state_i.get("learning", {}).get("crises", [])]
crises_d = [(c.get("template_id"), c.get("status"), c.get("effective_week"))
            for c in state_d.get("learning", {}).get("crises", [])]
print(f"\nCrises inaction  : {crises_i}")
print(f"Crises décisions : {crises_d}")
print(f"Rôles: {[r['id'] for r in spec.get('roles', [])]}")
