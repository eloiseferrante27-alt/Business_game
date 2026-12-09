"""Diagnostic approfondi : pourquoi OTIF=0% de S2 onwards ?"""
import sys
sys.path.insert(0, ".")

from gmix.game.learning import template_spec
from gmix.game import engine

spec, _ = template_spec("sauver_livraisons")
ACTOR = {"user_id": "sim", "name": "Simulateur", "role": None}


def run_diag():
    state = engine.initial_state(spec)
    state = engine.start(spec, state)

    for week in range(1, 7):
        pub = engine.public_state(spec, state)
        fs = pub.get("factory", {})
        stocks = fs.get("stocks", {})
        mp_list = stocks.get("mp", [])
        pf = stocks.get("pf", {})
        lines = fs.get("lines", [])
        orders = fs.get("orders", {})

        print(f"\n--- S{week} avant advance ---")
        for mp in mp_list:
            print(f"  MP {mp.get('component_id')}: qty={mp.get('quantity')} pallets={mp.get('pallets')} "
                  f"reorder={mp.get('reorder_point')} pending={mp.get('pending')}")
        print(f"  PF: qty={pf.get('quantity')} pallets={pf.get('pallets')} min={pf.get('min')}")
        for ln in lines:
            print(f"  ligne {ln['id']}: trs={ln.get('trs')} wip={ln.get('wip')} "
                  f"rate={ln.get('production_rate')} cap={ln.get('capacity')}")

        state = engine.advance(spec, state)

        h = [h for h in state.get("history", []) if h["week"] == week]
        if h:
            w = h[0]
            print(f"  → OTIF={w.get('otif')}%  produced={w.get('produced')}  "
                  f"demand={w.get('demand')}  delivered={w.get('delivered')}  "
                  f"stockout={w.get('stockouts')}")
            if "last" in state and state["last"]:
                for k, v in state["last"].items():
                    if k not in ("week",):
                        print(f"     last.{k}={v}")

    return state


state = run_diag()
# Afficher un élément de history complet
if state.get("history"):
    print("\nPremière entrée history complète:")
    for k, v in state["history"][0].items():
        print(f"  {k}: {v}")
