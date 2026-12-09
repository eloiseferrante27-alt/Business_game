"""Parcours complet avec les droits réels du joueur solo, sans pilote automatique."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "backend"))
from gmix.game.learning import template_spec
from gmix.game import engine

spec, warnings = template_spec('sauver_livraisons')
assert not warnings, warnings
plan = engine.role_plan(spec, 1)
assert plan == ['responsable_usine'], f'Plan solo incomplet : {plan}'
actor = {'user_id': 'verification', 'name': 'Joueur solo', 'role': plan[0]}
state = engine.start(spec, engine.initial_state(spec))

def act(module, action, values):
    global state
    state, _ = engine.act(spec, state, module, action, values,
                          actor=actor, manager=False, plan=plan)

for week in range(1, 7):
    public = engine.public_state(spec, state)
    mp = public['factory']['stocks']['mp'][0]
    need = max(0, min(12, int(mp['capacity_pallets'] - mp['pallets'] - mp['pending'])))
    while need:
        pallets = min(6, need)
        act('pilotage', 'commander_mp', {'offer': 'o1', 'pallets': pallets})
        need -= pallets
    for line in spec['lines']:
        act('pilotage', 'lancer_of', {'line': line['id'], 'lots': 30})
        act('maintenance', 'preventif', {'line': line['id'], 'cible': 'goulot'})
        act('production', 'proteger_goulot', {'line': line['id'], 'mode': 'tampon_avant'})
    act('maintenance', 'priorite_reparation', {'ordre': 'goulot'})
    state = engine.advance(spec, state, held_roles=set(plan))
    print(f"S{week} : OTIF={state['history'][-1]['otif']} %, trésorerie={state['cash']:.0f} €")

assert state['status'] == 'finished' and len(state['history']) == 6
report = engine.debrief(spec, state)
assert report['criteria']   # report['objectives'] removed - only in API layer
mean = sum(h['otif'] for h in state['history']) / 6
assert mean >= 95, mean
print('Terminé :', state['status'], 'OTIF moyen', round(mean, 1),
      'décisions joueur', sum(e.get('kind') == 'decision' for e in state['log']))
