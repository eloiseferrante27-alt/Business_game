"""Vérification : decisions avec vrais IDs d'offre et de ligne."""
import sys
sys.path.insert(0, ".")

from gmix.game.learning import template_spec
from gmix.game import engine

spec, _ = template_spec("sauver_livraisons")
ACTOR = {"user_id": "sim", "name": "Simulateur", "role": None}


def inspect_state(state, week):
    pub = engine.public_state(spec, state)
    fs = pub.get("factory", {})
    stocks = fs.get("stocks", {})
    mp = stocks.get("mp", {})
    pf = stocks.get("pf", {})
    lines = fs.get("lines", [])
    offers = pub.get("offers", [])
    print(f"\nS{week} état public:")
    print(f"  MP: {mp}")
    print(f"  PF: {pf}")
    print(f"  lignes: {[(l.get('id'), l.get('trs'), l.get('status')) for l in lines]}")
    print(f"  offres: {[(o.get('id'), o.get('min_order'), o.get('unit_cost')) for o in offers[:2]]}")
    return offers, lines


state = engine.initial_state(spec)
state = engine.start(spec, state)

offers, lines = inspect_state(state, 1)
print(f"\nTous les champs d'une offre: {list(offers[0].keys()) if offers else 'aucune'}")
print(f"Tous les champs d'une ligne: {list(lines[0].keys()) if lines else 'aucune'}")

# Afficher spec.offers directement
print(f"\nspec.offers: {[(o.get('id'), o.get('min_order')) for o in spec.get('offers', [])]}")
print(f"spec.lines: {[(l.get('id'), l.get('capacity')) for l in spec.get('lines', [])]}")

# Vérifier les modules et actions disponibles
for m in spec.get("modules", []):
    actions = [a["id"] for a in m.get("actions", [])]
    print(f"  module {m['id']}: {actions}")
