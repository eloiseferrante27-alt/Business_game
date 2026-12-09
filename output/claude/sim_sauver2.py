"""Diagnostic détaillé : comparer seed=7 vs seed=42 pour sauver_livraisons."""
import sys
sys.path.insert(0, ".")

from gmix.game.learning import template_spec, catalog
from gmix.game import engine
from gmix.game.spec import GameParams
from gmix.game.generation import generate

ACTOR = {"user_id": "sim", "name": "Simulateur", "role": None}


def run_autopilot(spec):
    state = engine.initial_state(spec)
    state = engine.start(spec, state)
    for _ in range(6):
        state = engine.advance(spec, state)
    return state


def show(label, state):
    h = state.get("history", [])
    print(f"\n{label}")
    for w in h:
        otif = w.get("otif", "?")
        pf = w.get("stockouts", "?")
        cash = round(state.get("cash", 0))
        ev = w.get("event", "")
        print(f"  S{w['week']}: OTIF={otif}%  ruptures={pf}  event={ev or '-'}")
    print(f"  cash final: {state.get('cash', state.get('fs',{}).get('cash','?'))}")
    print(f"  status: {state.get('status')}")


# Test tenir_service (seed=7)
spec7, _ = template_spec("tenir_service")
s7 = run_autopilot(spec7)
show("tenir_service seed=7 (autopilot)", s7)

# Test sauver_livraisons (seed=42)
spec42, _ = template_spec("sauver_livraisons")
s42 = run_autopilot(spec42)
show("sauver_livraisons seed=42 (autopilot)", s42)

# Chercher un seed avec OTIF raisonnable en decouverte + nos events
params_base = dict(catalog()["scenarios"]["sauver_livraisons"]["params"])
for seed in [7, 13, 21, 99]:
    p = {**params_base, "seed": seed, "event_plan": []}
    sp = generate(GameParams(**p))
    st = engine.initial_state(sp)
    st = engine.start(sp, st)
    for _ in range(6):
        st = engine.advance(sp, st)
    h = st.get("history", [])
    otifs = [w.get("otif", 0) for w in h if "otif" in w]
    avg = round(sum(otifs) / len(otifs), 1) if otifs else 0
    print(f"  seed={seed}: OTIF moyen={avg}%  semaines={len(h)}")
