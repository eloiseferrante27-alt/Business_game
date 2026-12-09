import sys, json, copy
sys.path.insert(0, '/Users/Amine/Desktop/program/ie/G_MIX_finale/backend')
from gmix.game.learning import template_spec
from gmix.game import layout
from gmix.game.spec import load_pack

spec, _ = template_spec('sauver_livraisons')
spec['params']['options']['monde_dense'] = 0
pack = load_pack('usine')
result = layout.place_world(spec, pack)
w = result['world']
print('size:', w['size'])
print('spawn:', w['spawn'])
print('sites:', json.dumps([(s['id'], s['area'], s.get('gate')) for s in w['sites']], indent=2))
print('links:')
for lk in w['links']:
    print(' ', lk['id'], lk['points'])
print('departments:')
for d in result['departments']:
    print(f'  {d["id"]:25s} area={d["area"]} external={d["external"]}')
print('total objects:', len(w['objects']))
print('decor items:', len(w['decor']['items']))
with open('/Users/Amine/Desktop/program/ie/G_MIX_finale/output/claude/monde_avant_full.json', 'w') as f:
    json.dump(result, f, indent=2)
