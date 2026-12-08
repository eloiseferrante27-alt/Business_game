# 0013, annexe : contrats (tranche T2)

Statut : accepté (24/11), écrit en T2 de l'[ADR 0013](0013-generation-de-mondes-et-de-jeux-differents.md) ; fait foi
sur l'esquisse de son §3.5. Code : `backend/gmix/game/spec.py`. `topics.py` inchangé.

Règles communes :
- `SimSpec.version` reste 2. **Tout champ ajouté est facultatif** ; sa valeur par défaut redonne le comportement
  actuel. Une spec v2 existante (packs, jeux générés, fixtures) reste valide sans changement.
- Trois niveaux de contrôle : `SimSpec` (références et invariants ci-dessous), `layout.check_placement` (géométrie),
  l'API (droits, validation des passages, publication).
- Un propriétaire de tranche peut ajouter un champ **facultatif** à un modèle de cette annexe sans nouvel ADR, en
  mettant l'annexe à jour dans la même tranche (l'architecte relit). Un champ obligatoire ou un changement de sens
  passe par l'architecte.
- Chaque nombre d'un pack vient de `values` avec sa provenance, et il est repris dans `spec.provenance` (exigence n° 1).
  Un passage d'un document du formateur n'est **jamais** la provenance d'une valeur (`ValueStatus` inchangé).

## 1. Paramètres (`GameParams`, `FIXABLE`)

| Champ | Type, défaut | Contrôle | Produit par | Lu par |
|---|---|---|---|---|
| `suppliers` | `int \| None`, None (1 à 8) | refusé si le pack n'a pas `limits.suppliers` ; dans ses bornes | formateur (`fixed`), `design.concept` | `generate` (T4) |
| `clients` | `int \| None`, None (1 à 4) | idem, `limits.clients` | idem | `generate` (T4) |
| `buildings` | `int \| None`, None (1 à 4) | idem, `limits.buildings` ; égal à `len(world_plan)` si les deux sont donnés | formateur, `design.world` | `place_campus` (T5) |
| `ambiance` | `Code \| None`, None | clé de `pack["ambiances"]` | formateur, `design.world` | `place_campus`, Godot |
| `world_plan` | `list[PlannedBuilding]`, [] (4 au plus) | archétype dans `pack["building_archetypes"]` ; un département dans un seul bâtiment | `design.world` (étape 4) | `place_campus` |

`PlannedBuilding = {archetype: Code, department_ids: list[Code] (1 au moins)}`. None ou vide : défauts actuels
(3 fournisseurs, un par profil ; 1 client ; hall unique en U). `FIXABLE` gagne `buildings`, `suppliers`, `clients`,
`ambiance` (`products` y était). `generate` reste déterministe : mêmes paramètres (plan compris) et même graine, même
spec ; le plan vit dans les paramètres pour qu'une retouche des paramètres (`PUT /games/{id}/params`) rejoue le monde.
`network` (`dict[str, str]`, {} : défauts du pack), site -> classe de distance, est aussi dans `FIXABLE` (merge
b483971) : site de `pack["network"]["sites"]`, classe dans ses `distances` (« réseau : ... »), lu par `layout`.
Bornes de jeu à poser par game-designer (provenance `calibre`, note) : usine `limits.suppliers: [3, 8, 3]`,
`limits.clients: [1, 4, 1]`, `limits.products: [1, 3, 1]` (la zone de production tient 3 lignes au plus, une ligne
par produit), `limits.buildings: [1, 3, 1]` en T5. **Repli (26/11)** : tant que le moteur ne joue qu'un produit et un
client (§3 bis, tranche T4b), le pack usine porte `products: [1, 1, 1]` et `clients: [1, 1, 1]` ; `GameParams` refuse
donc 2 et plus (422 à l'API, jamais 500). Les bornes cibles reviennent avec T4b.

## 2. Monde à plusieurs bâtiments (`Building`, `Room`, `World`, `Department.room_id`)

```python
class Building:  id: "b1".."b4" ; archetype: Code ; label: str (2-40) ; area: Rect ; entrance: Point ; style: Code
class Room:      id: "<bâtiment>.<pièce>" ; building_id ; kind: Code ; label (2-40) ; area: Rect
                 department_ids: list[Code] (1 au moins) ; doors: list[Point] (1 au moins)
class World:     template: "atelier" | "usine" | "campus" ; buildings: [] (4 au plus) ; rooms: [] ; ambiance: None
                 decor: Decor | None = None
class Decor:     seed: int ; items: list[DecorItem] (45 au plus)
class DecorItem: asset: Code ; position: Point (x, z) ; rotation: float (degrés, 0 par défaut)
class Department: room_id: str | None = None
```

Décor (T4) : produit par `layout.place_world` (moteur-jeu), graine dérivée de `spec["seed"]`, avec la taille du hall
(`world.size`, jusqu'à 60 x 42 m ; `Point` sans borne dans `SimSpec`). Éléments `nat_tree`, `nat_tree_oak`,
`nat_tree_pine`, `nat_bush` dans une couronne de 8 m autour de la carte, hors des sites (2 m) et des liens (3 m) ;
ces marges sont garanties par le producteur, `SimSpec` ne vérifie que le format. Consommateur : Godot, qui place
`items` tels quels. `decor` absent ou `items` vide : Godot garde son tirage à graine fixe 42 (specs v2 existantes).

Invariants vérifiés par `SimSpec` (`_campus_errors`) :
1. `buildings` vide : `template` n'est pas `campus`, `rooms` est vide, aucun `room_id` (comportement actuel).
2. `buildings` non vide : `template == "campus"` ; le moteur `factory` accepte `usine` ou `campus`.
3. Ids de bâtiment et de pièce uniques ; une pièce commence par `<building_id>.` et son bâtiment existe.
4. `archetype` dans `pack["building_archetypes"]` ; `Room.kind` dans `building_archetypes[a]["rooms"]` ;
   `world.ambiance` dans `pack["ambiances"]` ; `style` dans les `styles` de cette ambiance (de toutes, si None).
5. Bâtiment dans `world.bounds` ; pièce dans son bâtiment ; aucune zone vide ou inversée.
6. Chaque département intérieur (`external` faux) est logé dans **une seule** pièce, et `Department.room_id` la
   désigne (les deux sens concordent) ; un département externe n'est dans aucune pièce.
7. Chaque bâtiment a au moins une pièce (un bâtiment de pur décor est interdit, ADR 0013 §6.7).

Invariants de `layout.check_placement` (moteur-jeu, T5) : bâtiments disjoints, séparés d'une allée d'au moins une
cellule du campus ; `entrance` sur le bord du bâtiment ; chaque porte sur le bord de sa pièce ; l'aire d'un département
dans celle de sa pièce ; un chemin praticable de l'entrée à chaque porte ; règles de zonage du pack respectées.

Producteur : `layout.place_campus(spec, pack, plan, seed) -> dict` (moteur-jeu, T5), pur et déterministe à graine ;
algorithme, repli et appelants : §2 bis (27/11, fait foi). Plan de moins de 2 bâtiments : `place_world` actuel (hall
en U, `template: usine`). `apply_edits` reste sans graine.

Clés de pack (game-designer, T5 ; contrôle de format ajouté par moteur-jeu dans `_check_world_keys`) :

```yaml
campus:
  cell_m: 4                       # pas de la grille du site (values, provenance)
building_archetypes:
  hall_production:
    label: Hall de production
    size_cells: [[8, 6], [16, 12]]        # [min, max] (largeur, profondeur), en cellules du campus
    rooms:                                # kind -> blocs (départements) permis
      atelier: {label: Atelier, blocks: [ligne, magasin_mp, magasin_pf]}
      bureau: {label: Bureaux, blocks: [planification]}
    walls: prop_wall_panel                # ids d'assets (ai/assets.yaml, statut importe) ; façade = Building.style
    door: prop_door_industrial
zoning_rules:                             # type dans spec.ZONING_KINDS, chacune avec provenance
  - {type: together, departments: [magasin_mp, ligne], provenance: {status: source, citation: "..."}}
  - {type: apart, departments: [peinture, soudage], provenance: {status: calibre, note: "..."}}
  - {type: same_building, departments: [qualite, ligne], provenance: {...}}
  - {type: max_walk_m, departments: [maintenance, ligne], value: dist_max_maintenance}   # clé de values
ambiances:
  hiver_industriel: {label: Hiver, palette: gris, season: hiver, vegetation: rare, styles: [brique, bardage]}
variants:                                 # rôle d'objet (ElementRole) -> assets interchangeables
  machine: [mach_lathe_a, mach_lathe_b]
```

`together` : même pièce, ou même bâtiment et aires à une cellule ou moins (§2 bis, écart 5) ; `apart` : bâtiments différents ou au
moins deux cellules d'écart ; `same_building` : même bâtiment ; `max_walk_m` : `layout.path_m` (mètres) au plus la
valeur (§2 bis).

Exemple (extrait) :

```json
{"world": {"template": "campus", "ambiance": "hiver_industriel",
  "buildings": [{"id": "b1", "archetype": "hall_production", "label": "Hall A", "area": [0, 0, 48, 32],
                 "entrance": [24, 0], "style": "brique"}],
  "rooms": [{"id": "b1.atelier", "building_id": "b1", "kind": "atelier", "label": "Atelier",
             "area": [0, 0, 48, 24], "department_ids": ["ligne", "magasin_mp"], "doors": [[24, 24]]}]},
 "departments": [{"id": "ligne", "label": "Ligne", "area": [4, 4, 40, 20], "room_id": "b1.atelier"}]}
```

## 2 bis. Tranche T5 : décisions et plan (27/11, fait foi sur §2 et §3)

### Décision 1. `ambiances`, `walls`, `style` : contrat valide, aucun renommage

`ambiances` n'est pas une clé inventée : elle est au contrat depuis T2 (§1 `GameParams.ambiance`, §2 point 4,
`SimSpec._campus_errors`). Sens fixé :
- `building_archetypes.<a>.walls` et `.door` : ids d'assets (géométrie du module de mur, porte d'entrée), au catalogue
  et hors `a_sourcer` ; `required_assets` les compte. `place_campus` les recopie dans `Building.walls` et
  `Building.door` (facultatifs, ajoutés le 27/11 ; None : défaut de Godot), car Godot ne lit que la spec.
- `Building.style` : valeur de la variante `style` de l'asset `walls` (matériau), tirée à graine dans
  `ambiances[world.ambiance].styles`. Un style n'est pas un asset et n'entre pas dans `required_assets`.
- `palette`, `season`, `vegetation` : aucun consommateur en T5. `_check_world_keys` n'accepte que `reference`, `ete`
  et `normale` (l'aspect actuel) tant que Godot n'en rend pas d'autre (une valeur ignorée serait une contrainte ignorée).

### Décision 2. Palette vers l'entrepôt PF : dans T5, dernière étape du moteur

Sans elle, l'archétype `entrepot` sépare emballage et entrepôt PF par un passage instantané, ce qu'interdit l'ADR 0013
§6.7. C'est le chronométrage d'un passage qui existe déjà (palette filmée -> PF) : aucune action, aucun indicateur,
ordre de `advance` inchangé, aucune migration ; la règle d'arrêt (nouvel ADR si `simulate` ou `advance` sont
restructurés) n'est pas atteinte. **Garde-fou** : si le code exige plus (autre ressource que le chariot, ordre des
événements du jeu de référence changé), moteur-jeu s'arrête ; repli décidé d'avance : `limits.buildings: [1, 2, 1]`
sans `entrepot`. Règle, en campus seulement (vitesses renseignées) :
- l'emballage attend (`pk_wait`) que le chariot prenne la palette filmée ; le chariot sert d'abord une palette en
  attente (elle bloque l'emballage), puis les kits ; prise seulement si une place PF est libre en comptant les
  palettes en route (place réservée à la prise) ;
- arrivée à prise + `pallet_handling_min` + t, chariot libre à prise + `pallet_handling_min` + 2t, avec
  t = `travel_min(spec, "emballage", "entrepot_pf", "chariot")` ; stock PF et événement `palette` à l'arrivée ;
- état : `fs["fk"]["transit"]` (palettes en route, lu avec défaut 0), fin de trajet persistée comme les kits en vol
  (`inflight`) ; le conducteur reste `agent_stock_mp` ; `forklift_busy_min` compte les palettes.
- `Logistics.pallet_handling_min: float | None` (ajouté le 27/11, None = 0), copié de `values`
  `trajet.manutention_palette_min`, provenance `logistics.pallet_handling_min`.

### Décision 3. Trajets : règles valides, forme exacte

- Vitesses renseignées **si et seulement si** `spec.factory` et 2 bâtiments ou plus (contrôle `SimSpec`). Un bâtiment
  (hall en U) : `kit_min` et `repair_travel_min` fixes, jeu de référence inchangé.
- Kit : chariot occupé `kit_min + 2t`, kit remis à la ligne à `kit_min + t`, t = trajet `stock_mp -> production` au
  chariot ; `kit_min` (8) ne compte plus que la préparation. Technicien : trajet `maintenance -> production` à pied, aller
  seul, remplace `repair_travel_min` partout (`_tech_try`, `tech_stats.busy_min`, `trs_factors`).
- Départs et arrivées fixés par le code, pas par le pack (la clé prévue au §3 est abandonnée) :
  `layout.TIMED_LINKS = {"kit": ("stock_mp", "production", "chariot"), "repair": ("maintenance", "production",
  "marche"), "pallet": ("emballage", "entrepot_pf", "chariot")}` ; `factory` l'importe (pas d'import circulaire).
- Formes (layout.py, pures, sans pack : le moteur ne lit que la spec) :

```python
PATH_CELL_M = 1.0  # shortcut : grille fixe de la recherche hors bâtiments ; passer au pas du campus si trop lent
def path_points(spec: dict, a: str, b: str) -> list[list[float]]   # ids de département ; polyligne (m)
def path_m(spec: dict, a: str, b: str) -> float                     # longueur de path_points
def travel_min(spec: dict, a: str, b: str, mode: Literal["marche", "chariot"]) -> float  # path_m / vitesse
```

  Point d'un département : centre de son `area`. Même pièce : Manhattan. Même bâtiment : centre -> porte de sa pièce ->
  porte de l'autre -> centre (minimum sur les portes ; tronçons entre portes et entrées : décision 4, écart 3). Bâtiments différents :
  centre -> porte -> entrée, puis plus court chemin 4-voisins hors bâtiments (cellules de `PATH_CELL_M` dans
  `world.bounds` élargi de 8 m, cellules d'un bâtiment interdites), entrée -> porte -> centre. `LayoutError` :
  département inconnu, sans `area` ou sans `room_id`, aucun chemin, ou vitesses None (`travel_min`).
- Appelants : `factory.Plant.__init__` (une fois, les 3 `TIMED_LINKS`, si les vitesses sont renseignées),
  `layout.check_placement` (`max_walk_m`, en mètres) et `_forklift_route` (ci-dessous). Ni Godot ni l'API.

### Décision 4. `place_campus`

`place_campus(spec: dict, pack: dict, plan: list[dict], seed: int) -> dict` : même retour que `place_world`, plus
`world.buildings`, `world.rooms` et `departments[].room_id`. `place_world` gagne `hall: list[float] | None = None`
(boîte qui remplace le hall pour `_build_network`, bornes et décor).
- Appel : `recompile_layout` (seul point d'entrée : `factory_generation`, route des retouches, worker de génération)
  appelle `place_campus` si le plan compte 2 bâtiments ou plus, sinon `place_world` (un plan d'un bâtiment loge tout dans le hall en U). Plan = `params.world_plan`, sinon
  `default_plan(pack, params.buildings, seed)` : b1 = premier archétype du pack (`hall_production`), les n - 1 autres
  tirés à graine parmi les suivants ; chacun prend les départements intérieurs listés dans ses `rooms.*.blocks`, b1 le
  reste. `factory_generation` écrit vitesses et `pallet_handling_min` dès que le plan compte 2 bâtiments (values
  `trajet.*`, provenance `logistics.<champ>`).
- Tentative k (graine `f"{seed}:campus:{k}"`) :
  1. Chaque bâtiment garde la disposition relative du hall en U (aires du pack) de ses départements, translatée en
     bloc ; aucun nouveau placement interne.
  2. Taille = boîte du groupe arrondie à la cellule `campus.cell_m`, plus une marge tirée de 0 à 2 cellules par axe,
     bornée par `size_cells` (groupe trop grand : tentative échouée) ; groupe collé au bord z max (le quai reste au mur),
     décalé à graine en x dans la marge (pas de 0,5 m).
  3. Bâtiments en rangée selon x, bords z max alignés (côté camions), ordre tiré, allée de 1 ou 2 cellules tirée ;
     rangée centrée sur x = 0.
  4. Entrée au milieu du bord z min (côté opposé aux camions) ; `spawn` à 2 m devant l'entrée de b1.
  5. Pièces : **une par département**, id `<b>.<département>`, `kind` = pièce de l'archétype qui le liste, `label` du
     département, `area` = aire du département, une porte au milieu du bord côté `front` du département. (Le hall en U
     n'a pas de découpage en rectangles disjoints par fonction ; le contrat permet plusieurs départements par pièce,
     le producteur T5 n'en met qu'un.)
  6. Style tiré dans l'ambiance (`params.ambiance`, sinon la première du pack, écrite dans `world.ambiance`) ; `walls`
     et `door` recopiés ; `label` = label de l'archétype.
  7. Pose actuelle sur les aires déplacées (`place_world(..., hall=boîte du campus)`) ; `template: campus`, `size` =
     taille de b1 ; décor hors bâtiments et sites. `_forklift_route` : entre deux ancres de bâtiments différents,
     insère `path_points` au lieu du segment droit.
  8. Acceptée si `check_placement == []` (écart 1 ci-dessous).
- Ordre : k = 1 à 20, puis k = 0 (référence : b1 au milieu de la rangée, les autres dans l'ordre du plan, marges 0,
  allée 1 cellule ; écart 2). Si k = 0 échoue :
  `LayoutError` (bug ; les tests couvrent tous les plans valides du pack). **Pas de repli sur le hall en U** : le monde
  contredirait `params.buildings` sans le dire (une contrainte n'est jamais ignorée).
- `check_placement`, si `world.buildings` : bâtiments disjoints à une cellule au moins, alignés sur la grille du
  campus, tailles dans `size_cells` ; entrée sur le bord ; porte sur le bord de sa pièce ; aire du département dans sa
  pièce ; pièces d'un bâtiment disjointes ; chemin entre toutes les entrées ; `zoning_rules` (sens du §2). Règles
  `adjacent` et `flow` : une paire dans deux bâtiments n'est permise que si c'est un `TIMED_LINKS`
  (« passage non chronométré entre bâtiments : a -> b »), sinon contiguïté comme aujourd'hui ; `protected_path` sur la
  route du chariot, sortie comprise.

### Écarts d'implémentation de l'étape 4 (`place_campus`, 27/11, architecte)

1. **Validé.** Tentative acceptée sur `check_placement == []` seul : la spec est partielle à ce stade, `generate`
   valide la spec complète ensuite. Condition : les tests A valident la spec complète (`SimSpec`) pour les 3 plans et
   les 12 graines ; un refus à ce stade est un bug du placeur, pas un tirage à rejouer.
2. **Validé.** Référence k = 0 : b1 au milieu de la rangée, les autres dans l'ordre du plan de part et d'autre
   (texte de la décision 4 corrigé). L'ordre strict mettait l'atelier en bout de rangée à 161 m de la maintenance,
   au-delà de `max_walk_m` (150) : la référence doit passer pour tous les plans valides.
3. **Refusé.** Exclure du test de barrière les segments qui touchent une porte ou une entrée cache le cas même que la
   règle protège : la route du chariot traversait le bureau du pilotage, donc des postes fixes (INRS ED 6350 § 4.4,
   `postes_proteges_chariots`). « Intérieur supposé libre » (décision 3) ne vaut que pour une longueur, pas pour la
   sécurité. **Correctif (moteur-jeu, layout.py, test_campus.py)** : généraliser `_outside_path` en une recherche
   4-voisins à boîte et rectangles interdits passés en paramètres ; dans `path_points` (donc `path_m` et la route
   du chariot), chaque tronçon porte -> entrée et porte -> porte suit cette recherche dans l'`area` du bâtiment,
   aires des autres pièces interdites (pièces de départ et d'arrivée permises), à la place du Manhattan ; aucun
   chemin : `LayoutError` (tentative échouée). Test de barrière et croisements sur tout le chemin, sans exclusion ;
   les barrières sont posées le long de ce chemin. Tests : route `production -> entrepot_pf` qui ne coupe aucune pièce
   tierce, poste à moins de `PROTECT_M` d'un tronçon intérieur sans barrière -> message, `max_walk_m` (150) toujours
   tenu par la référence k = 0 sur les 3 plans.
4. **Validé.** `recompile_layout` remet `buildings`, `rooms` et `ambiance` à vide quand une spec campus repasse à
   1 bâtiment (sinon `template` et `buildings` se contredisent) ; `room_id` part avec les départements de
   `place_world`, et des vitesses restées renseignées sont refusées par `SimSpec._campus_errors` (pas d'écart
   silencieux). Test : spec campus recompilée à 1 bâtiment -> monde égal à la référence, hors clés nulles.
5. **Validé.** `zoning_rules` contrôlées seulement si `world.buildings` est non vide : le hall en U reste la référence
   (règles de l'ADR 0010) et n'a ni pièces ni `room_id`. Sens fixé (le §2 est aligné) : `together` = même pièce, ou
   même bâtiment à une cellule **ou moins** ; `apart` = bâtiments différents, ou deux cellules au moins dans un même
   bâtiment.

### Contrôles à ajouter (moteur-jeu, dans `spec.py`, avec la mise à jour des tests qu'ils cassent)

- `GameParams._world_choice_errors` : archétype en double ; département sans pièce dans son archétype ; plan non vide
  qui ne loge pas tous les départements intérieurs du pack ; paire `together` ou `same_building` dans deux bâtiments
  prévus. Casse `test_spec_0013.py` l. 92-93 (plan d'un seul département) : fixture à compléter.
- `SimSpec._campus_errors` : vitesses renseignées sans `factory` ni 2 bâtiments, ou 2 bâtiments sans vitesses. Casse
  l. 326-327 (vitesses sans bâtiment) : attendre le refus.
- `_check_world_keys` : `campus.cell_m` positif et multiple de `grid.site_cell_m` ; archétypes (`label`, `size_cells`
  entiers, min <= max, `rooms` à `label` et `blocks` de départements intérieurs, un bloc dans une seule pièce par
  archétype, `walls` et `door`) ; `zoning_rules` (type de `ZONING_KINDS`, 2 départements connus, `value` clé numérique
  de `values` pour `max_walk_m`, provenance) ; `ambiances` (`label`, `styles` non vide, valeurs de la décision 1).

### Plan d'exécution T5

| # | Agent | Fichiers | Travail | Critère de fin | Parallèle |
|---|---|---|---|---|---|
| 1 | moteur-jeu | game/spec.py (contrôles ci-dessus), tests/test_spec_0013.py | contrôles et tests cassés mis à jour | `test.ps1 -Fast` vert | avec 2, 3 |
| 2 | game-designer | ai/packs/usine.yaml | notes du pack alignées (ci-dessous), `limits.buildings` laissé à [1, 1, 1] | provenance de chaque valeur | avec 1, 3 |
| 3 | assets-3d (en cours) | ai/assets.yaml, godot/assets/ | `prop_wall_panel` (`variants: [style, hauteur]`, styles `bardage` et `brique`), `prop_door_industrial`, hors `a_sourcer` | `assets.ps1` vert | avec 1, 2 |
| 4 | moteur-jeu | game/layout.py, game/factory_generation.py, tests/test_campus.py | `TIMED_LINKS`, `path_points`, `path_m`, `travel_min`, `default_plan`, `place_campus`, `place_world(hall=)`, `check_placement`, appelants | tests A ci-dessous | après 1 |
| 5 | moteur-jeu | game/factory.py, tests/test_factory_campus.py | kit, technicien, `trs_factors` (décision 3) | tests B | après 4 |
| 6 | moteur-jeu | game/factory.py, même test | palette (décision 2) | tests C | après 5 |
| 7 | godot-dev | godot/scenes/world/world.gd (ou campus.gd) | `template: campus` : un bâtiment par `buildings` (murs `walls` en modules, `style` -> variante `style`, porte `door` à l'entrée, défaut si l'asset manque), pas de hall unique, zones des départements comme aujourd'hui, clic de pièce = département, caméra sur `bounds` | `godot.ps1 -Check`, `-Tour` sur une spec campus de fixture | après 4 (fixture), avec 5, 6 |
| 8 | moteur-jeu | game/layout.py (`required_assets`) | compte `walls` et `door` | `pack_coverage("usine")` = 1,0 | après 3 et 6 |
| 9 | game-designer | ai/packs/usine.yaml | `limits.buildings: [1, 3, 1]` | tests A à C verts sur le pack réel | après 8 |
| 10 | devops | scripts/godot.ps1 | `-Flow -Buildings 3` (partie campus scriptée) | `-Flow -Buildings 3` vert | après 9, avec 11 |
| 11 | documentaliste | docs/game-design.md, docs/architecture.md | campus, trajets, palette | références à jour | après 9 |
| 12 | qa-reviewer | - | relecture | `test.ps1 -Integration`, `-Tour`, `-Flow`, `-Flow -Buildings 3`, 45 images/s | toujours en dernier |

Tests attendus (moteur-jeu) :
- A : `path_m` même pièce (Manhattan), même bâtiment (par les portes), deux bâtiments avec un troisième entre eux (détour
  plus long que Manhattan) ; `LayoutError` (département inconnu, vitesses None) ; `default_plan` ; pour chacun des
  3 plans valides de l'usine (hall + entrepôt, hall + maintenance, les trois) et 12 graines : spec valide,
  `check_placement == []`, pilote automatique 2 semaines sans erreur ; empreintes distinctes (`world_fingerprint`)
  au moins 8 sur 12 graines à 3 bâtiments, 6 à 2 ; même graine -> même spec ; repli k = 0 (les tirages refusés par
  monkeypatch) puis `LayoutError` ; zonage violé (`together`, `apart`, `max_walk_m` à 10 m, paire de flux non
  chronométrée) -> message ; **référence** : `buildings` None et 1 -> spec égale à celle d'avant T5 (empreinte prise
  avant de coder, hors clés nulles ajoutées) et empreintes de `test_factory.py` inchangées ; budget de génération tenu.
- B : kit remis à `kit_min + t`, chariot libre à `kit_min + 2t` ; trajet du technicien = trajet à pied ;
  `trs_factors` le lit.
- C : conservation (emballage + en route + PF) ; capacité PF jamais dépassée en comptant les palettes en route ;
  palette servie avant un kit au même instant ; sauvegarde et reprise d'un tour avec une palette en route ; ancien état
  sans `transit` relu.

Pack (game-designer, étape 2) : commentaire « clé inventée » sans objet (décision 1) ; `trajet.formules` : kit remis à
8 + t, chariot occupé 8 + 2t ; `zonage.marche_max_maintenance_m` : mesuré au centre de la production, pas à chaque
machine ; `trajet.manutention_palette_min` : arrivée à 1 + t, chariot libre à 1 + 2t ; les entrées des bâtiments sont
côté opposé aux camions ; fiche Bohannon 1997 hors corpus à demander à rag-knowledge (vitesse non dite par les PNJ
tant qu'elle n'est pas sourcée au corpus).

## 3. Usine variée et trajets (T4, T5)

| Ajout | Défaut | Sens |
|---|---|---|
| `BomItem.product_id: str \| None` | None = `Factory.product_id` | dès qu'un article le porte, mode plusieurs produits : chaque produit a au moins une ligne (`Line.product_id`) et une nomenclature ; sinon, règle actuelle (toutes les lignes font `Factory.product_id`) |
| `Factory.clients: list[Client]` (4 au plus) | [] : `customer` seul, acheteur de `product_id` | `Client = Customer + {id: "c1".."c4", name, product_id, site_id}` ; ids uniques, produit et site connus ; `customer` est alors ignoré par le moteur (le générateur y recopie `clients[0]`) |
| `Machine.type: str \| None`, motif `^[a-z][a-z0-9_]{1,29}$` | None : type unique | clé de `pack["machine_types"]` (`m1`..`m4` dans l'usine ; le chiffre est permis ici car la clé vient du pack, jamais d'un texte conçu), vérifiée par `SimSpec` (« type inconnu du pack ») |
| `Logistics.walk_m_per_min`, `forklift_m_per_min` | None (ensemble, ou aucune) | renseignées : trajets calculés, `kit_min` ne compte plus que la préparation ; None : `kit_min` et `repair_travel_min` fixes (§2 bis, décision 3) |
| `Logistics.pallet_handling_min` | None (= 0) | prise et dépose d'une palette PF au chariot, en campus (§2 bis, décision 2) |
| `Building.walls`, `Building.door` | None (défaut Godot) | assets de l'archétype recopiés par `place_campus` (§2 bis, décision 1) |

`Factory.product_id` reste le produit de référence (le premier). Les fournisseurs (3 à 8) n'ont besoin d'aucun champ :
`suppliers`, `offers` et les sites fournisseurs existent déjà. Un site par fournisseur : le premier d'un profil garde
le site du pack (`fournisseur_<profil>`), les suivants le clonent en `fournisseur_<profil>_b`, `_c`… dans l'ordre des
offres (lettres : un code n'a pas de chiffre), même classe de distance donc même délai (`layout._build_network`).

Clients et produits : **chaque produit a au moins un client et un client n'achète qu'un produit**, donc
`clients >= products` (`clients` None : autant que de produits). Contrôle à poser en T4b dans
`GameParams._world_choice_errors` (422 à l'API) ; d'ici là, les bornes du §1 à 1 suffisent, et le garde-fou
`ValueError` de `generate_factory` reste en place pour un appel direct.

## 3 bis. Moteur à plusieurs produits et clients (tranche T4b)

Change l'intérieur de `factory.simulate` (forme de l'état, kit, emballage, client) : hors T4, reporté en T4b (ADR 0013
§5). L'ordre de `factory_game.advance` ne change pas ; aucune action ne gagne de champ.

| Sujet | Règle |
|---|---|
| Lignes | une ligne fait un seul produit (`Line.product_id`) ; lignes = max(option `lines`, `products`), 3 au plus ; produit k sur les lignes k, k + P… ; machines propres à chaque ligne (déjà le cas), types tirés par les opérations du produit |
| Matière | une MP par produit (`item.mp` du secteur) : composant `c<k>`, `BomItem(product_id, component_id, per_unit)` |
| Fournisseurs | chaque fournisseur propose chaque matière : une offre par (matière, fournisseur), ids `o1`, `o2`… par matière puis fournisseur (1 produit : ids actuels) ; coût = coût de la MP x `cost_factor` du profil |
| Stocks | MP par composant, PF par produit ; capacités `mp_capacity_pallets` et `pf_capacity_pallets` communes (un magasin, un entrepôt) ; `lot_size`, `pf_min`, `pf_max` communs (§9) |
| Ressources | quai, chariot, contrôle réception, contrôle qualité, emballage, technicien : partagés, files FIFO déjà en place ; chaque lot, palette et commande porte son produit ou son composant |
| Clients | client i achète le produit ((i - 1) mod P) + 1 ; demande calibrée du produit (comme aujourd'hui) divisée entre ses clients (au moins 1 par jour) ; un camion et un site par client (`client`, puis `client_b`, `_c`, `_d`, comme les fournisseurs) ; une commande porte `client_id` et `product_id` ; l'enlèvement ne prend que le PF de son produit |
| Pilote automatique | OF par ligne sur le PF de son produit ; point de commande par composant, offre standard de chaque composant |
| Recette | `advance` : chiffre d'affaires = somme par produit de (expédié x `products[k].price`) |
| Indicateurs | OTIF, TRS, ruptures, trésorerie : agrégés (cibles inchangées) ; table par produit (expédié, OTIF, stock PF) dans `public_state` et le débrief |
| PNJ | faits par produit ou composant (3 au plus) pour stock MP, entrepôt PF, production ; le PNJ client parle du client `c1` seul (ses commandes, ses faits) |
| État | une partie en cours à l'ancienne forme (`mp.units`, `pf.units`) est relue par une mise à niveau pure dans `factory` (testée) ; jamais de migration de base |

Tests attendus (moteur-jeu) : 2 et 3 produits, 1 à 4 clients jouables au pilote sur les 2 secteurs ; 1 produit et
1 client : spec et rapport de tour identiques à la référence ; conservation de la matière par composant et du PF par
produit ; un client n'emporte jamais un autre produit ; mise à niveau de l'ancien état ; budget de génération tenu.

Compléments du 27/11 (relecture du code à bcf8b89, plan de T4b) : manques du tableau, qui font partie de T4b.

1. Nomenclature : `factory.Plant` refuse toute nomenclature de plus d'un article (`factory.py` l. 45), alors que
   `SimSpec` accepte `BomItem.product_id` : une spec à 2 produits importée passe la validation, puis lève une erreur
   500 au premier tour. `SimSpec` exige donc un article par produit, sans `product_id` = `Factory.product_id`
   (« usine : produit p1 : une seule matière (2 articles) ») et une matière par produit (« usine : matière c1
   partagée par p1 et p2 ») ; la fixture `two_products()` de `test_spec_0013.py` prend `c2`. Fait (spec.py, 27/11).
2. Palette de matière : `Logistics.units_per_pallet_mp` est unique, mais chaque MP du pack a son `units_per_pallet`
   (120 ou 150). Ajout facultatif `Component.units_per_pallet: int | None = None` (> 0 ; None : valeur de
   `logistics`) ; le générateur ne le renseigne que pour `c2` et `c3`. Fait (spec.py, 27/11).
3. Commande initiale : `Factory.initial_order` ne sert que `c1`. Ajout `Factory.initial_orders: list[InitialOrder]`
   (2 au plus, vide par défaut) pour `c2` et `c3`, même forme que `initial_order` : `{offer_id, pallets (> 0),
   arrival_day (>= 0, jour ouvré depuis le début de partie)}`. `SimSpec` : offre connue (« usine : commande initiale
   sur une offre inconnue o99 »), une commande initiale par matière au plus, `initial_order` compris (« usine : une
   commande initiale par matière au plus (c1) ») ; même règle n° 5a. Fait (spec.py, 27/11).
4. Capacités communes : l'occupation du magasin est la somme, par matière, des palettes entamées (unités divisées par
   la palette de la matière, arrondi au-dessus) plus les palettes posées ; celle de l'entrepôt, la somme par produit
   (une palette ne porte qu'un produit). Le générateur répartit les plafonds au prorata des lignes du produit
   (`n_k / lignes`) : stocks MP et PF de départ, place libre de la commande initiale.
5. Seuils PF : `pf_min` et `pf_max` restent communs (§9), calculés sur la plus forte demande d'un produit et plafonnés
   à la capacité PF divisée par P. Avec un produit : formule actuelle.
6. Emballage : une palette en cours par produit ; les bons passent en FIFO comme aujourd'hui.
7. Clients : la demande d du produit k est répartie entre ses n clients, `d // n` chacun et 1 de plus pour les
   `d % n` premiers. Créneau (`pickup_window_min`), délai promis, variabilité et commandes par jour : ceux de
   `customer`. Noms : `themes.<secteur>.client`, puis `extra_clients` dans l'ordre. `SimSpec` vérifie le
   `Client.pickup_window_min` de chaque client comme celui de `customer` (« créneau d'enlèvement du client c1 :
   0 <= début < fin <= 480 minutes attendu ») et, si `clients` n'est pas vide, qu'aucun produit n'est sans client
   (« usine : produit p2 sans client ») ; contrôles faits (spec.py, 27/11). Sites : `layout._build_network` clone le
   site `client` en `client_b`, `_c`, `_d` (comme les fournisseurs).
8. Tirages : produit k = `theme.products[(i + k - 1) mod n]`, i étant le tirage actuel (aucun tirage de plus) ; le
   flux de hasard du client `c1` garde sa clé actuelle, les autres clients y ajoutent leur id.
9. Non-régression (1 produit, 1 client) : `Factory.clients` reste vide. « Identique » = mêmes valeurs pour toutes les
   clés de la référence, hors `provenance` et `panels` (le pack change en T4b) ; seules clés nouvelles permises :
   `initial_orders: []`, `units_per_pallet: null`, `by_product` et, dans les commandes client, `client_id` et
   `product_id`. La référence est capturée avant toute modification du code (étape 1 du plan). `generate` passe par
   `SimSpec.model_dump` : dès l'étape 2, sa spec porte `factory.initial_orders: []` et `components[].units_per_pallet:
   null` ; la comparaison de `test_t4b_contract.py` retire ces clés à leur valeur vide avant d'égaler (jamais une
   nouvelle capture).
10. Vue publique : `factory.stocks.mp` a une entrée par matière ; `factory.stocks.pf` reste l'agrégat (Godot et le
    panneau `bandeau_pf` inchangés) ; ajout `factory.by_product: [{product_id, name, quantity, pallets, shipped,
    otif}]`, une ligne par produit même à 1 ; `orders.customer[]` gagne `client_id` et `product_id`. Historique
    (`history[]`) et débrief : `by_product` (mêmes champs, sur la semaine ou la partie). Racines inchangées.
11. `GameParams` : contrôle seulement si le pack déclare `limits.clients` (l'atelier n'a pas de clients). Nombre
    effectif = `clients`, ou `products` s'il est None ; il tient dans `limits.clients` et vaut au moins `products`
    (« clients : au moins un par produit (3 produits, 2 clients) »). Fait dans `_world_choice_errors` (27/11) ; le
    garde-fou `ValueError` de `generate_factory` (l. 37-39) est retiré à l'étape 4 (moteur-jeu).

Trajets (moteur-jeu, T5) : remplacé par le §2 bis, décision 3 (27/11).

## 3 ter. Rôles répartis entre joueurs (tranche T7, 27/11)

Lecture du critère « droits testés pour les 3 rôles » : ce sont les 3 rôles de l'application (joueur, formateur,
admin, docs/roles.md), comme en T8 et dans la matrice de l'annexe 0010 §5. Les rôles de jeu sont testés à part,
pour chaque nombre de joueurs de 1 à 6.

Décisions de l'utilisateur (27/11) :

- **U1** : le nombre de rôles suit le nombre de membres jusqu'au lancement, puis se fige dans `settings["seats"]`.
- **U2** : à 6 joueurs, deux joueurs partagent un rôle ; aucune action nouvelle, donc 5 rôles au plus pour l'usine.

### Modèle

Un **rôle** de jeu est un ensemble d'actions ; un **plan** dit quels rôles sont tenus à n joueurs. Le droit d'agir
passe du module à l'action : la règle de l'annexe 0010 §5 (`actor.role == module.role_id`) devient « l'action
appartient au rôle de l'acteur dans le plan du lobby ».

```python
class Action(BaseModel):          # + 1 champ
    autopilot: str | None = None  # journal si cette action seule est en pilote automatique ; None : module.autopilot

class Role(BaseModel):            # + 1 champ ; module_id : module de la page de tablette (department_id)
    actions: list[str] = Field(default_factory=list)  # ids d'action de spec.modules ; vide : celles de module_id

class RolePlan(BaseModel):
    players: int = Field(ge=1, le=6)
    roles: list[str] = Field(min_length=1, max_length=6)

SimSpec.role_plans: list[RolePlan] = Field(default_factory=list)  # vide : un seul plan, tous les spec.roles
```

Contrôles `SimSpec` (moteur-jeu, messages testés) :
- `action {a} : identifiant en double` (ids d'action uniques dans `spec.modules`, toujours) ;
- `rôle {r} : action inconnue {a}` ; `rôle {r} : module {m} sans action de ce rôle` (si `actions` non vide) ;
- `plans de rôles : {n} joueurs en double` ; `plan à {n} joueurs : rôle inconnu {r}` ;
- `plan à {n} joueurs : action {a} sans rôle` et `plan à {n} joueurs : action {a} tenue par {k} rôles` : chaque
  plan partage les actions de `spec.modules`, chacune une fois ;
- `rôle {r} : dans aucun plan` (si `role_plans` non vide, sauf rôle d'un module : `Module.role_id` reste exigé).

Panneaux et PNJ attitrés : aucun champ. La page de tablette reste `Role.department_id` ; l'interlocuteur du rôle est
le PNJ de ce département (`agents[].department_id`), déjà dans la spec.

### Pack (game-designer) et génération (moteur-jeu)

```yaml
roles:                    # T7 : rôles en plus de modules.*.role (dont les actions sont celles du module)
  acheteur:
    title: Acheteur·se
    mission: Commander la matière à temps, au bon fournisseur
    module: pilotage
    actions: [commander_mp]
role_plans:               # joueurs -> rôles ; chaque plan couvre chaque action une fois
  3: [responsable_production, chef_de_ligne, responsable_maintenance]
modules:
  pilotage:
    actions:
      - id: commander_mp
        autopilot: "MP commandée au fournisseur standard au point de commande"  # module découpé seulement
```

`factory_generation._modules` lit ces clés pour tout pack (D2 déclare ainsi DAF, trésorier, credit manager et
comptable fournisseurs, sans code de droits à écrire) : rôles des modules joués, `actions` écrites en clair ; rôles
du pack filtrés sur les actions des modules joués, rôle vide retiré, puis plan vide retiré ; `role_plans` triés par
`players`. Pack sans `role_plans` (atelier) : `[]`. `CastPlan` (T9) ne touche pas aux plans en T7.

Plans proposés pour l'usine (titres et missions : game-designer, qui les valide) :

| Joueurs | Rôles (actions) |
|---|---|
| 1 | `responsable_usine` (les 5 actions) |
| 2 | responsable_flux (commander_mp, lancer_of) ; responsable_atelier (les 3 autres actions) |
| 3 | les 3 rôles actuels des modules : le jeu de référence |
| 4 | `acheteur` (`commander_mp`) ; `ordonnanceur` (`lancer_of`) ; `chef_de_ligne` ; `responsable_maintenance` |
| 5 | plan à 4, maintenance scindée : technicien_methodes (preventif), chef_equipe_maintenance (priorite_reparation) |
| 6 | pas de plan déclaré : le plan à 5 ; le 6e joueur double `acheteur` (U2), sauf s'il choisit un autre rôle |

Qualité et expédition n'ont aucune action dans le pack usine : pas de rôle en T7, 5 rôles au plus (U2, qui
remplace « 3 à 6 rôles » de la ligne T7 de l'ADR).

Règle « un rôle libre avant un doublon », pour toutes les specs : tant qu'un rôle du plan est libre, `PUT /role` sur
un rôle pris est refusé (409) ; une fois tous les rôles pris, un joueur peut doubler le rôle de son choix. Au
lancement, `assign_seats` donne d'abord les rôles libres, puis double les rôles dans l'ordre du plan à partir du
premier : à 6 joueurs sans choix, le 6e double `acheteur`, premier rôle du plan à 5. Ce rôle est le plus chargé en
décisions (une matière par produit, 3 au plus en T4b). Les deux titulaires agissent l'un et l'autre ; le journal
nomme l'auteur de chaque décision (`log[].name`).

### Fonctions pures (`gmix.game.engine`, moteur-jeu)

- `role_plan(spec, players) -> list[str]` : sans `role_plans`, tous les `spec.roles` ; sinon le plan au plus grand
  `players <= n`, ou le plus petit plan si n est en dessous (0 se lit 1). Un pack peut donc omettre 1 et 2 joueurs.
- `role_actions(spec, role_id) -> set[str]` : `Role.actions`, ou les actions de `module_id` si la liste est vide.
- `action_owners(spec, plan | None) -> dict[str, str]` : action -> rôle du plan ; `None` : `module.role_id`.
- `assign_seats(plan, members: list[tuple[str, str | None]]) -> dict[str, str]`, membres dans l'ordre d'entrée :
  garde un choix valide, donne ensuite les rôles libres dans l'ordre du plan, puis, s'il n'en reste plus, refait le
  tour du plan depuis le premier (binôme).
- `act(..., plan: list[str] | None = None)` : le gestionnaire agit partout ; sinon `owners[action] == actor.role`,
  ou 409 « Cette action revient au rôle « {titre du rôle propriétaire} » », ou « Choisissez un rôle » sans rôle.
  `occupied_roles` reste ignoré (dette de l'annexe 0010).
- `played_actions(spec, state, autopilot_all, held_roles) -> set[str]` : `None` -> toutes ; sinon actions des rôles
  tenus, plus celles au journal de la semaine (`kind` `decision`). `played_modules` en dérive (modules d'au moins
  une action jouée) : le moteur hebdomadaire ne change pas.
- `factory_game.advance(spec, state, played)` : `played` devient l'ensemble des actions. `_autopilot` décide par
  action : `commander_mp` -> règle `order`, `lancer_of` -> `launch`, `proteger_goulot` -> `aucune`, `preventif` ->
  `goulot`, `priorite_reparation` -> `arrivee` ; `None` si les deux actions de pilotage sont jouées.
- `_week_entries` : un module sans action jouée garde son entrée actuelle ; un module joué en partie a une entrée
  par action non jouée, avec `action.autopilot`.

Invariant : une spec sans `role_plans`, et une spec T7 jouée avec les rôles du plan à 3, donnent les mêmes
`history` et `public_state` que la référence `backend/tests/fixtures/t7_reference.json`, prise avant tout changement,
pour chacun des 8 sous-ensembles de rôles tenus (2 secteurs, graines 1 à 3, 6 semaines).

### Stockage, attribution, refus (backend-api, `api/routes/lobbies.py`)

- Stockage : `LobbyMember.game_role` (id du rôle, inchangé) ; `lobbies.settings["seats"]` = n, figé par `start`.
  Aucune migration.
- n = membres du lobby hors formateur du lobby (`trainer_id`) : compté en direct pendant l'attente, figé au
  lancement. Quand une entrée change le plan, les rôles hors du nouveau plan sont remis à `null`.
- Attribution : le joueur choisit son rôle dans le plan (`PUT /role`) ; `start` donne un rôle à chaque membre qui
  n'en a pas (`assign_seats`). Le formateur n'attribue pas. Un joueur entré après le lancement choisit lui-même.
- Vue (`GET /lobbies/{id}`) et charge utile de `lobby.members` (gmix.game.events, sans nouveau topic) :
  `seats: {players: n, roles: [id], owners: {action_id: role_id}}`, sans clé `frozen` (n suit les arrivées
  jusqu'au lancement, puis se fige). L'événement `lobby.members` (join, `PUT /role`, `start`) porte
  `{members: [{user_id, display_name, game_role}], seats}` ; le client le lit par le signal
  `lobby_members_changed(members, seats)` (`realtime.gd`).

| Cas | Code | Message |
|---|---|---|
| action d'un autre rôle du plan | 409 | « Cette action revient au rôle « Acheteur·se » » |
| action sans rôle | 409 | « Choisissez un rôle » |
| `PUT /role` absent de la spec | 422 | « Rôle inconnu dans ce business game » (inchangé) |
| `PUT /role` hors du plan à n | 422 | « Ce rôle n'est pas proposé à {n} joueurs » |
| `PUT /role` pris alors qu'un rôle du plan est libre | 409 | « Rôle déjà pris par {nom} : choisissez un rôle libre » |
| changement de rôle après le lancement | 409 | « Le rôle ne change plus une fois la partie lancée » (inchangé) |

409 et non 403 : le compte a le droit d'agir dans le lobby, c'est une règle de partie (annexe 0010 §5) ; 403 reste
réservé au rôle de l'application (joueur sur une route de formateur).

| Opération | joueur avec rôle | joueur sans rôle | formateur du lobby | autre formateur | admin |
|---|---|---|---|---|---|
| `actions` d'une action de son rôle | 200 | 409 | 200 | 404 | 200 |
| `actions` d'une action d'un autre rôle | 409 | 409 | 200 | 404 | 200 |
| `PUT /role` (attente) | 200, 409 ou 422 | 200, 409 ou 422 | 409 (non membre) | 404 | 409 (non membre) |
| `start` (avec attribution) | 403 | 403 | 200 | 404 | 200 |

### Formateur et admin, HUD (godot-dev)

- Formateur et admin : la salle d'attente montre le plan à n joueurs, le titulaire de chaque rôle et « les rôles
  libres sont attribués au lancement » ; en partie, toutes les actions restent permises et la tablette nomme le
  titulaire de chaque action. Ils ne sont dans `expected` que s'ils ont rejoint le lobby (annexe 0010 §1).
- HUD et tablette : `Session.module_block(module_id)` devient `action_block(module_id, action_id)`, qui lit
  `seats.owners`, ou `module.role_id` en repli (fixtures sans `seats`). Seuls les formulaires, outils et boutons
  d'alerte des actions d'un autre rôle sont grisés, avec « Revient à {nom} ({titre}) : allez en discuter. ». Une page
  de tablette est active si une de ses actions est à moi. La ligne « Votre rôle : titre · mission » ne change pas.
- La salle d'attente ne liste que `seats.roles`.

### Compatibilité

Specs déjà en base (sans `role_plans` ni `Role.actions`) : un plan unique (tous les rôles), propriétaire =
`module.role_id`, pilote automatique par module comme avant ; aucune migration de spec. Deux règles de lobby valent
pour toutes les specs : un rôle libre est pris avant de doubler un rôle, et `start` attribue un rôle à ceux qui n'en
ont pas.

### Exemples (étape 1 du plan : `backend/tests/test_t7_contract.py`)

Valide : spec usine générée, à laquelle on ajoute

```json
{"roles": [{"id": "acheteur", "title": "Acheteur·se", "mission": "Commander la matière à temps",
            "module_id": "pilotage", "actions": ["commander_mp"]},
           {"id": "ordonnanceur", "title": "Ordonnanceur·se", "mission": "Lancer les OF à temps",
            "module_id": "pilotage", "actions": ["lancer_of"]}],
 "role_plans": [{"players": 3, "roles": ["responsable_production", "chef_de_ligne", "responsable_maintenance"]},
                {"players": 4, "roles": ["acheteur", "ordonnanceur", "chef_de_ligne", "responsable_maintenance"]}]}
```

(les deux rôles ajoutés aux 3 rôles des modules). Relu par `SimSpec` sans clé perdue, `Action.autopilot` compris.
Refusés, avec les mots attendus : `acheteur.actions = ["x"]` -> « action inconnue x » ; plan 4 sans `ordonnanceur`
-> « action lancer_of sans rôle » ; plan 4 avec `responsable_production` en plus -> « tenue par 2 rôles » ; deux
plans à 4 -> « 4 joueurs en double » ; `players: 0` ou `7` -> erreur de champ ; `acheteur.module_id = "production"`
-> « module production sans action » ; rôle `x` hors des plans -> « dans aucun plan ». Et `generate` à chaque borne de
`limits` (fonction `check_bounds` de test_t4b_contract.py), avant et après l'étape 3b.

Écarts de l'étape 1 tranchés (27/11, architecte ; code : `SimSpec._role_errors`) :
1. Un seul fichier, `tests/test_t7_contract.py`, porte la référence et le contrat : `test_t7_reference.py` n'existe
   pas, les commandes des étapes 1a et 3b ci-dessous le remplacent.
2. La référence joue l'atelier à 2 produits : c'est le minimum de `ATELIER_LIMITS`, aucun changement de contrat.
3. `Role.module_id` n'est pas « le module de la 1re action » : c'est la page de tablette. Avec `actions` non vide, ce
   module doit tenir au moins une action du rôle (« module {m} sans action de ce rôle »), dans n'importe quel ordre.
4. Trois refus de plus, au contrat ci-dessus et testés : id d'action en double, `players` à 0 (erreur de champ),
   « plan à {n} joueurs : rôle inconnu {r} ». Ces messages passent avant les autres contrôles de `_references`, qui
   n'en rend que 10.

### Plan d'exécution T7 (lignes relevées le 27/11, après le merge b483971)

Vérification commune : `.\scripts\test.ps1 -Fast` vert, plus la commande de l'étape.

1. a. fait (27/11), moteur-jeu : `tests/fixtures/t7_reference.json` et, dans `tests/test_t7_contract.py`, la
   référence (8 sous-ensembles des 3 rôles, `held_roles`), les exemples ci-dessus et `check_bounds` ; le code
   nouveau en `xfail(strict=True)`. Commande : `pytest backend\tests\test_t7_contract.py` (python du venv).
   b. fait (27/11), architecte : `game/spec.py`, `Action.autopilot`, `Role.actions`, `RolePlan`,
   `SimSpec.role_plans`, `SimSpec._role_errors` (appelé dans `_references`) ; xfail retiré des 11 tests de 1b
   (relecture et 10 refus). Restent en xfail : 5 tests de 3a, 2 de 3b. Grep `^.{121,}` sur spec.py vide.
2. game-designer, après 1b (sans `Action.autopilot`, la clé `autopilot` copiée dans la spec serait perdue) :
   `ai/packs/usine.yaml`, `roles:` et `role_plans:` (après `modules:`, l. 1436-1502), `autopilot` des actions de
   `pilotage` et `maintenance`. Commande : `pytest backend\tests\test_spec_contract.py`. En parallèle de 3a.
3. a. moteur-jeu, après 1b : `engine.py` `role_plan`, `role_actions`, `action_owners`, `assign_seats`, `act`
   (l. 88-121, argument `plan`) ; `tests/test_t7_roles.py` (plans de 1 à 6 joueurs, refus et messages).
   b. moteur-jeu, après 2 et 3a : `played_actions` et `advance` (l. 124-165), `_week_entries` (l. 168-180) ;
   `factory_game._autopilot` (l. 189-218) et `advance` (l. 224-231) ; `factory_generation._modules` (l. 197-207) et
   `department_id` des rôles (l. 79-81). Commande : `pytest backend\tests\test_t7_contract.py` vert sans changer la
   référence, xfail de 3b retirés. En parallèle de 4.
4. backend-api, après 3a : `api/routes/lobbies.py` `join` (l. 260-275), `_view` (l. 160-178), `choose_role`
   (l. 326-340), `start_game` (l. 343-350), `module_action` (l. 484-503, `plan` au lieu de `occupied_roles`),
   charge de `lobby.members` ; `tests/test_lobbies_t7.py` (matrice et refus ci-dessus, n de 1 à 6, remise à `null`).
   Commande : `.\scripts\test.ps1 -Integration`.
5. godot-dev, codé avec 4 sur ce contrat, vérifié après 4 : `autoload/session.gd` `module_block` (l. 74-88) ->
   `action_block` ; `world/hud.gd` `_blocked_reason` (l. 413-421, appelants l. 341 et 579) ; `tablet/tablet.gd`
   (l. 299, `_role_of` l. 369-376, pages l. 390-410) ; `lobby/lobby_screen.gd` (l. 115-153) ;
   `flow_test.gd` `_check_tablet_roles` (l. 1125-1173). Commande : `.\scripts\godot.ps1 -Check` puis `-Tour`.
6. devops : `gmix/tools/ui_accounts.py`, scénario `flow` (l. 35-42) : `GMIX_FLOW_PLAYER3_TOKEN` à `PLAYER6`.
   Commande : `.\scripts\godot.ps1 -Flow -NoLlm` vert, comptes nettoyés.
7. godot-dev, après 3b, 4, 5 et 6 : `flow_test.gd`, parcours `R` dans les parcours par défaut (l. 114) : 6 joueurs
   (l'un par l'interface, 5 par `_raw`), plan relu à chaque entrée, choix remis à `null`, attribution au lancement,
   409 sur l'action d'un autre, 200 sur la sienne et pour le formateur. Commande : `.\scripts\godot.ps1 -Flow -NoLlm`.
8. documentaliste, avec 7 : docs/roles.md (matrice), docs/kafka.md (`lobby.members.seats`), docs/game-design.md,
   godot/README.md (`action_block`). Commande : Grep de `module_block` hors code, vide.
9. qa-reviewer, en dernier : `.\scripts\test.ps1 -Integration`, `godot.ps1 -Flow`, `-Flow -Pack usine`, `smoke.ps1`.

### Quitter le lobby (reste de T7, 27/11, architecte)

Décision : un membre quitte le lobby **avant le lancement seulement** ; ensuite, 409. Un joueur parti en cours de
partie est déjà couvert : absent du hub, le vote sur les absents (annexe 0010 §1) fait jouer son rôle par le pilote
automatique (`held_roles`). Rendre le rôle au pilote changerait `expected`, le journal et le débrief, sans rien fermer
de plus. Pas d'exclusion d'un autre membre par le formateur dans ce contrat.

Route (backend-api, `api/routes/lobbies.py`, après `join_lobby`) : `POST /api/v1/lobbies/{lobby_id}/leave`, sans
corps ; succès **204**, sans corps (POST comme `/join` : `api_client.gd` n'a pas de DELETE et lit un corps vide).
Appelant : tout compte membre du lobby (joueur, formateur, admin), qui ne retire que lui-même. Contrôles dans cet
ordre, sous verrou de ligne (`_access(session, lobby_id, user, lock=True)`) :

| Cas | Code | Message |
|---|---|---|
| lobby inconnu, ou compte ni membre ni gestionnaire | 404 | « Lobby introuvable » (`_access`, inchangé) |
| lobby créé avant l'ADR 0006 | 410 | message de `_access`, inchangé |
| gestionnaire (formateur du lobby, admin) non membre | 409 | « Vous n'êtes pas dans ce lobby » |
| `state["status"] != "waiting"` | 409 | « La partie est lancée : vous ne pouvez plus quitter le lobby » |
| sinon | 204 | aucun corps |

Effet, même règle que `join` à l'envers :
- si le partant n'est pas `trainer_id` : `before` = membres hors formateur, partant compris ; si
  `engine.role_plan(spec, before) != engine.role_plan(spec, before - 1)`, `game_role = null` pour tous les membres
  restants (formateur membre compris, comme `join`) ; sinon leurs rôles restent ;
- la ligne `LobbyMember` du partant est supprimée : son rôle redevient libre, n (non figé avant le lancement) passe
  à `before - 1`, la place compte de nouveau pour « Lobby complet » ; le compte peut revenir par `/join` (rôle à
  rechoisir) ou entrer dans une autre équipe du groupe (`other_team` ne le trouve plus, ADR 0011) ;
- formateur du lobby membre : sa ligne est supprimée, rien d'autre (il n'est pas dans n) ; il garde la gestion
  (`trainer_id`). Admin membre : compté dans n, traité comme un joueur ;
- commit, puis `lobby.members` sur `GAME_EVENTS` par `_broadcast` (acteur : le partant), charge
  `await _members_event(session, lobby)` : `{members, seats}` des membres restants. Aucun topic ni type d'événement
  nouveau (`topics.py` inchangé), pas d'audit (`join` n'en a pas).

Matrice, lignes ajoutées (colonnes du tableau ci-dessus) :

| Opération | joueur avec rôle | joueur sans rôle | formateur du lobby | autre formateur | admin |
|---|---|---|---|---|---|
| `leave` (attente) | 204 | 204 | 204 si membre, sinon 409 | 404 | 204 si membre, sinon 409 |
| `leave` (lancée ou finie) | 409 | 409 | 409 | 404 | 409 |

Client (godot-dev) :
- `lobby/lobby_screen.gd` : bouton « Quitter le lobby » dans l'en-tête, après « Retour à l'accueil », visible si
  `not Session.is_manager() and game_status == "waiting"` (un non-gestionnaire qui voit la vue est membre).
  Formateur et admin n'ont pas de bouton (l'API les accepte s'ils sont membres).
- Clic : `Ui.confirm(self, "Quitter le lobby", "Votre place et votre rôle seront libérés. Vous pourrez revenir avec
  le code tant que la partie n'est pas lancée.", "Quitter", _leave)`.
- `_leave` : `Api.post_json(Session.url("/leave"))` ; succès : `Session.close()` puis `navigate.emit("home")` ;
  refus : `_status.text = res["error"]` puis `await Session.reload()` (partie lancée entre-temps : le bouton
  disparaît).
- `autoload/session.gd` `_on_members` : `lobby["my_role"]` relu dans `members` (entrée où
  `user_id == str(Api.user["id"])`). Sans cela, un plan changé par une entrée ou un départ laisse au client un rôle
  que l'API a remis à `null`. Les autres clients n'ont rien de neuf : `lobby_members_changed` redessine liste et plan.

Plan (L1 et L2 en parallèle, fichiers disjoints) :
1. L1, backend-api : `api/routes/lobbies.py`, route `leave_lobby` ; `tests/test_lobby_roles.py` : matrice ci-dessus,
   les 4 refus et leurs messages, remise à `null` quand le plan change (spec usine T7, 4 -> 3 joueurs), rôles gardés
   sinon, place libérée (lobby plein, départ, `/join` accepté), `lobby.members` publié. Commande :
   `pytest backend\tests\test_lobby_roles.py` (python du venv), puis `.\scripts\test.ps1 -Fast`.
2. L2, godot-dev : `lobby_screen.gd`, `session.gd` ; dans `flow_test.gd`, parcours `R` : un joueur `_raw` quitte
   avant le lancement (204, plan relu), un `leave` après le lancement rend 409. Commande : `.\scripts\godot.ps1
   -Check` puis `-Tour` ; `-Flow -NoLlm` après L1.
3. documentaliste, après L1 et L2 : docs/roles.md (matrice), docs/kafka.md (`lobby.members` émis aussi par
   `leave`), docs/blocages.md (retirer « aucune route pour quitter un lobby »).
4. qa-reviewer, en dernier : `.\scripts\test.ps1 -Integration`, `.\scripts\godot.ps1 -Flow -NoLlm`.

## 3 quater. Pièces de rechange (pack usine, action `pieces_rechange`, 27/11, architecte)

Validé par l'utilisateur le 27/11 : seule décision de `chef_equipe_maintenance` dans le plan à 5, `priorite_reparation`
était inerte avec un seul technicien. Règle et chiffres : `maintenance.pieces.*` de `ai/packs/usine.yaml`.

```python
class SpareParts(BaseModel):
    price: float = Field(ge=0)                 # € par pièce, payés à la commande
    lead_days: int = Field(ge=1, le=5)         # jours ouvrés, livraison à l'ouverture du jour
    service_level: float = Field(gt=0, lt=1)   # stock S* du pilote : plus petit S >= 1, P(N >= S) <= 1 - niveau

Factory.spares: SpareParts | None = None      # None : comportement d'avant, pieces_rechange sans effet
FactoryCosts.damage_per_failure               # sens : dégâts hors pièce (usine : 200 - 150 = 50 €)
EventKind += "attente_piece"                  # EVENT_DATA {"duration_min"} ; sujet : id de la machine
```

- spec v2, `version` reste 2 ; une spec sans `spares` donne les mêmes `history` et `public_state` qu'avant
  (références `t4b_reference.json` et `t7_reference.json` inchangées).
- Stock tenu par `Machine.type` ; machine sans `type` : son id en tient lieu. Coût de possession :
  `economy.holding_rate_week` x `price` x stock moyen de la semaine (pièces en route exclues).
- `attente_piece` : émis quand le technicien trouve le stock vide ; `duration_min` = minutes jusqu'à la livraison
  (ouvertures hors du tour comprises). La machine reste `panne` dans les instantanés : rejeu Godot inchangé ; que
  le client ignore ce type inconnu reste à vérifier à l'étape 4 (`-Flow -Pack usine`).
- Provenance (génération) : `maintenance.pieces.prix`, `.delai_jours`, `.niveau_service` (game-designer : valeur
  0,99 à déclarer, elle n'est aujourd'hui que dans la note de `stock_pilote`), `maintenance.cout_degats_panne`.

Exemple valide (étape 1 : `backend/tests/test_spares_contract.py`) : spec usine générée, à laquelle on ajoute

```json
{"factory": {"spares": {"price": 150, "lead_days": 1, "service_level": 0.99},
             "costs": {"damage_per_failure": 50}}}
```

Relu par `SimSpec` sans clé perdue ; une `Timeline` avec `[t, "attente_piece", "m1", {"duration_min": 300}]` est
valide. Refusés (erreur de champ pydantic, `loc` `factory.spares.<champ>`) : `lead_days` 0 ou 6 (`greater_than_equal`,
`less_than_equal`) ; `service_level` 0 ou 1 (`greater_than`, `less_than`) ; `price` -1 (`greater_than_equal`) ; et
`attente_piece` sans `duration_min` -> « données ['duration_min'] attendues ». Plus `generate` à chaque borne de
`limits` (`check_bounds` de test_t4b_contract.py), avant et après le moteur.

Plan : 1. moteur-jeu, test ci-dessus (code nouveau en `xfail(strict=True)`) ; 2. game-designer,
`maintenance.pieces.niveau_service` ; 3. moteur-jeu, après 1 et 2 : `factory.py` (stock, attente, commande, coût),
`factory_game` (pilote S*, action), `factory_generation` (`spares`, 50 €) ; 4. qa-reviewer, `test.ps1 -Integration`.

## 4. Module finance du moteur `factory` (D2)

### 4.1 Activation et paramètres

Actif si et seulement si `spec.finance` est présent (le générateur le recopie de la section `finance:` du pack, nombres
pris dans `values`). `spec.finance` exige `spec.factory`. Les actions de `FINANCE_ACTIONS` sont refusées sans lui.

| `Finance` | Type | Source attendue (D1) |
|---|---|---|
| `customer_terms_days`, `supplier_terms_days` | int, 0 à 60 | Code de commerce L441-10 (plafond) ; usage du secteur |
| `customer_late_share`, `customer_late_weeks` | float 0-1, int 0-12 | Observatoire des délais de paiement (retards) |
| `overdraft_limit` | float ≥ 0 | calibre ; agios au taux `economy.interest_rate_week` |
| `discount_rate` | float 0-0,1 | escompte pour paiement anticipé (client et fournisseur, même taux) |
| `factoring_fee_rate` | float 0-0,1 | coût d'une cession (commission et financement) |
| `dunning_cost` | float ≥ 0 | coût d'une relance |
| `late_penalty_rate_year`, `recovery_fee` | float, float | L441-10 (pénalités), D441-5 (indemnité forfaitaire) |
| `discount_rate_year` | float 0-0,3 | taux d'actualisation de la VAN |
| `loan_offers: list[LoanOffer]` (4 au plus) | `{id, kind, label, rate_year, max_principal, weeks}` | Webstat (taux des crédits aux entreprises, daté) |
| `investments: list[Investment]` (3 au plus) | `{id, label, machine_id, capex, life_years, annual_cash_flow, residual_value, effects}` | dossier d'investissement (calibre) |

Provenance : `finance.<champ>`, `finance.loan_offers.<id>.<champ>`, `finance.investments.<id>.<champ>`.
Contrôles `SimSpec` : ids d'offre et d'investissement uniques ; `machine_id` connu ; `effects` : clés dans
`MACHINE_EFFECTS` (`cycle_min`, `mtbf_h`, `mttr_h`, `setup_min`, `defect_rate`), facteurs positifs ;
`Investment.all_lines` (§4 bis) : une machine du rang de `machine_id` sur chaque ligne.

### 4.2 État (`state["finance"]`, puis `public_state`)

`{"receivables": [Due], "payables": [Due], "loans": [Loan], "investments": [{id, week}], "agios": float,
"penalties": float, "finance_cost": float}` (§4 bis) ; `Due = {id, counterparty, amount, due_week, terms_week,
late}`, `Loan = {id, offer_id, principal,
rate_week, weeks_left}` (modèles de `spec.py`, pour les tests). `PUBLIC_ROOTS` ne gagne pas `finance` : racine
permise seulement si `spec.finance` (§4 bis, écart 1).

### 4.3 Semaine (ordre dans `factory_game.advance`, après la simulation de l'usine)

1. Ventes expédiées : une créance par client et par semaine, `amount` = quantité x prix, `due_week` = semaine +
   ceil(`customer_terms_days` / 7). Achats de MP reçus : une dette par fournisseur, idem avec `supplier_terms_days`.
   Ce sont les seuls règlements qui cessent d'être immédiats ; les autres coûts restent payés comptant.
2. Créances échues : tirage à graine (`spec.seed`, semaine, id) ; avec la probabilité `customer_late_share`, la
   créance passe `late`, `due_week += customer_late_weeks` ; sinon encaissée. Créance en retard encaissée : plus
   pénalités (`amount x late_penalty_rate_year x jours de retard / 365`) et `recovery_fee`.
3. Dettes échues, par `due_week` croissante, tant que `cash - montant - pénalités dues >= -overdraft_limit` (§4 bis,
   écart 2) ; sinon `late`, reportée d'une semaine, pénalités dues au paiement (même formule).
4. Prêts : intérêts `principal x rate_week` (`rate_week = rate_year / 52`, taux proportionnel) ; `emprunt` :
   amortissement constant `principal / weeks_left` ; `credit_court_terme` : capital remboursé à `weeks_left == 0`.
5. Agios : `max(0, -cash) x economy.interest_rate_week`, cumulés dans `agios`.
6. Indicateurs (§4.5).

### 4.4 Actions (handlers de moteur-jeu, un test par action)

| Action | Champs (`ActionField`) | Effet | Refus (`GameRuleError`, 409) |
|---|---|---|---|
| `proposer_escompte` | `receivable` (choice, source `receivables`) | `due_week` = semaine + 1, `amount x (1 - discount_rate)` | créance en retard ou inconnue |
| `relancer_client` | `receivable` | créance en retard : `due_week = min(due_week, semaine courante)` ; `cash -= dunning_cost` | créance pas en retard ; `due_week <= semaine` (relance sans effet) |
| `affacturer` | `receivable` | encaissée cette semaine, `amount x (1 - factoring_fee_rate)` ; sans recours | créance inconnue |
| `payer_fournisseur` | `payable` (source `payables`) | payée maintenant, `amount x (1 - discount_rate)` | découvert dépassé |
| `emprunter` | `offer` (source `loan_offers`), `amount` (int) | `cash += amount`, prêt créé | `amount > max_principal`, prêt de cette offre en cours |
| `investir` | `investment` (source `investments`) | `cash -= capex` ; `effects` multiplient les champs de la machine dès la semaine suivante | déjà fait, découvert dépassé |

VAN : `finance.npv(capex, annual_cash_flow, life_years, rate_year, residual_value=0) -> float` (module pur
`gmix.game.finance`) = `-capex + somme(CF / (1+r)^t, t = 1..n) + RV / (1+r)^n`. Cas de test : 100 000, 30 000, 5 ans,
8 % -> 19 781,30 (à 0,01 près). Le flux annuel est l'estimation du dossier, pas le résultat simulé : le débrief
compare les deux.

### 4.5 Indicateurs (`FINANCE_INDICATORS`, permis dans `criteria` et `objectives` si `spec.finance`)

`CA_jour` = CA cumulé / (7 x semaines écoulées) ; `achats_jour` idem sur les achats de MP ; 0 si le dénominateur est
nul. `net_cash` = `cash` - capital des crédits court terme ; `wcr_days` = (stocks valorisés au coût + créances -
dettes) / `CA_jour` ; `dso` = créances / `CA_jour` ; `dpo` = dettes / `achats_jour` ; `agios` = cumul. Jours
calendaires, sans TVA (écart avec la Banque de France, base 360 et CA TTC : §9).

## 4 bis. Tranche D2 : besoins du pack finance tranchés, plan (28/11, architecte, fait foi sur §4)

Pack : `ai/packs/finance_entreprise.yaml` (game-designer, v0 du 28/11). Règle d'arrêt (ADR 0013 ligne D2, §6.2) tenue :
rien ci-dessous ne change `factory.simulate` ni l'ordre de `advance` au-delà des échéanciers.

`spec.py` (28/11) : `FINANCE_INDICATORS` gagne `finance_cost` ; `Investment.all_lines: bool = False` (contrôle : une
machine du rang de `machine_id` sur chaque ligne) ; `Due.terms_week: int` (échéance du contrat, requise). `topics.py`
inchangé (aucun événement nouveau).

### Besoins de game-designer

1. **Slug `finance_entreprise` : accepté.** `CODE_PATTERN` sert à tous les ids ; l'élargir pour un pack ouvrirait le
   tiret partout. Le domaine reste `finance-entreprise`. `godot.ps1 -Pack` (`^[a-z][a-z0-9_]*$`) accepte déjà
   `finance_entreprise` et refuse le tiret : rien à faire pour devops. Nom corrigé dans l'ADR (§3.5, ligne D2) et §8.
2. **Bâtiments sans trajet : modifié** (décision U3 soumise à l'utilisateur, appliquée d'ici là). Un bâtiment du
   campus sans trajet calculé reste interdit (§6.7). Comptabilité et bureau du DAF : pièce `direction_financiere`
   ajoutée à l'archétype `hall_production` (fusion profonde, point 7), à côté du `bureau` du pilotage ;
   `limits.buildings: [2, 3, 2]` (hall et entrepôt : le trajet des kits est calculé ; le hall en U à 1 bâtiment
   n'a pas de zone pour ces départements). Banque : département **extérieur** (`external: true`, `block: site`,
   `stations: []`) sur un site `banque` de `network.sites` (`kind: banque`, bâtiment `bld_bank_branch`, déjà au
   catalogue), classe de distance ajoutée par le pack (agence locale, km en `values`, `calibre`) : une agence n'est
   pas dans les murs de l'entreprise. Le moteur ne donne à un site autre que `fournisseur` ou `client` ni
   `travel_h` ni `transit_days` ; aucun lien ne porte de camion vers lui (`Link.vehicle` None). `emprunter` se joue
   au `poste_tresorerie` ; le banquier est le PNJ du site. `prop_bank_counter` n'est plus requis par D2.
3. **Indicateur `finance_cost` : accepté.** Cumul de la partie : agios + intérêts des prêts + coût des cessions
   (`amount x factoring_fee_rate`) + escomptes accordés + pénalités et indemnités payées - escomptes obtenus -
   pénalités et indemnités reçues. Relances exclues (frais de gestion, payés comptant). `state["finance"]` gagne
   `finance_cost: float` ; `kpis.finance_cost`. Libellé au joueur « Coût net du financement » tant que D3 n'a pas
   relu le classement au PCG (commission d'affacturage, pénalités) ; « frais financiers » ensuite si l'audit le permet.
4. **Clés de règles : acceptées.** `apply_rules` les ajoute aux `values` de `format_map` si `spec.finance` :
   nombres (le format `:g` y vaut) `customer_terms_days`, `supplier_terms_days`, `customer_late_weeks`, `dso_max` ;
   textes `engine.num` `net_cash_final`, `finance_cost_max`, `overdraft_limit`, `recovery_fee` (0 décimale),
   `late_penalty_pct` (`late_penalty_rate_year x 100`, 2 décimales au plus). Une clé absente lève `KeyError` à la
   génération (test du plan, étape 1). Critères si `spec.finance` : ceux de la section `criteria` du pack, dans son
   ordre (aucun critère imposé) ; cibles calées sur le pilote comme `cash_final` : `net_cash` = départ +
   `net_cash_share` x gain du pilote (partiel : `partial_share`, aucun sans gain) ; `dso` = délai client +
   `dso_margin_days` ; `finance_cost` = coût du pilote x `finance_cost_share` (partiel x 1,5 ; sans partiel si le
   coût du pilote est nul). Aucun champ ajouté à `Targets` : la cible vit dans `Criterion.target`.
5. **Effet d'aléa `late_share` : accepté.** Points ajoutés à `customer_late_share` pour les créances échues la
   semaine de l'aléa, borné à 1. `factory_game.EVENT_EFFECTS` le gagne, hors `SIM_EFFECTS` (le noyau ne le voit pas) ;
   la génération le refuse sans `spec.finance`.
6. **`emprunter` sur une offre `emprunt` : accepté, précisé.** Refus 409 « Prêt d'équipement : réalisez d'abord un
   investissement » sans investissement fait ; montant au plus `min(max_principal, capex des investissements faits)`,
   sinon 409 avec le plafond. `investir` garde son refus « découvert dépassé » : l'investissement passe par le
   découvert, puis le prêt le rembourse, la même semaine (aucun agio si les deux tiennent avant `advance`).
   game-designer cale `overdraft_limit` au-dessus du capex en découverte, ou dit dans le tutoriel qu'il faut
   d'abord faire de la place.
7. **Héritage `base` : accepté, précisé.** Dans `spec.load_pack`, avant `_check_pack` : copie profonde de
   `load_pack(base.pack)` (citations déjà résolues dans le domaine de la base, non recalculées), puis, pour chaque clé
   du fichier hors `base` : `replace` remplace ; `append` met les listes bout à bout (base d'abord ; un id de
   département en double est une erreur) ; sinon fusion profonde des dictionnaires (le fichier l'emporte, une liste
   remplace). Puis `_check_pack` sur le résultat et `_resolve_citations` sur les seules notions du fichier, avec son
   domaine. Erreurs (`ValueError` préfixée `pack <id> : base`) : base inconnue, base qui a elle-même une `base`, moteur
   différent, clé dans `replace` et `append`, `append` sur une non-liste. Les copies de l'usine faites pour passer
   seul (`themes.industrie`, `block_types.bord`, `agent_tones`, `events_levels`) sont retirées du pack après l'étape 2.
8. **Clé `audience: admin` : refusée, remplacée.** L'ADR prévoit déjà la porte au niveau du domaine (§3.5, dernière
   phrase) ; deux mécanismes diraient deux choses. `ai/domains.yaml` : `audit: a_signer | signe`, absente pour les
   domaines antérieurs (supply-chain, audit T0) ; `finance-entreprise: audit: a_signer` jusqu'à la signature de D3.
   backend-api : `DomainSpec.audit: Literal["a_signer", "signe"] | None = None` (`gmix/domains.py`) ; pack dont le
   domaine est `a_signer` : `available: false` et `audit: "a_signer"` dans `GET /games/options` ; `POST /games` et
   `POST /games/designs` : formateur 403 « Pack réservé à l'administrateur jusqu'à son audit » ; admin : 422 sans
   `force=true`, accepté avec, et audité par `_audit_forced` comme un pack non couvert. La clé `audience` sort du pack.

### Spécification moteur de game-designer : acceptée, avec ces précisions

- Agios : `economy.interest_rate_week = finance.overdraft_rate_year / 52` (champ du pack lu par le générateur, pas de
  `Finance`) ; provenance `economy.interest_rate_week`.
- Investissements : `per_line` du pack devient `all_lines: true` ; `machine_id` = machine de la ligne 1
  (`l1-m3`) ; le générateur multiplie capex et flux par le nombre de lignes. `factory_game` construit le `Plant` sur
  une copie de la spec dont les machines des investissements faits ont leurs champs multipliés (`factory.py`
  inchangé) ; un tirage de panne déjà fait garde l'ancien MTBF.
- Dette fournisseur : une par semaine, `amount = report["costs"]["mp"]`, contrepartie = fournisseur de l'offre
  standard (`_standard_offer`) : le pilote est le seul acheteur (aucune action d'usine) et le pack a un produit ; un
  découpage par fournisseur viendra avec plusieurs produits, sans changer le noyau.
- Pilote de la finance, dans `_autopilot` (avant la simulation, sur l'état du début de semaine) : si
  `relancer_client` n'est pas joué, relance de chaque créance en retard dont `due_week > semaine` (game-designer,
  28/11 : la relance ramène l'échéance à la semaine courante) ; si `emprunter` n'est pas joué et que la
  trésorerie prévue à 2 semaines (cash + créances non en retard échues d'ici là - dettes et remboursements échus
  d'ici là - 2 x coûts payés comptant de la dernière semaine) passe sous `-overdraft_limit / 2`, crédit sur la
  première offre `credit_court_terme` sans prêt en cours, du manque arrondi au millier supérieur, borné à
  `max_principal`. Budget matière = `cash + overdraft_limit - engagé`.
- Vue publique : forme exacte fixée plus bas (« Écarts de l'étape 4 et vue publique », point 3).
- Faits : `finance_comptabilite`, `finance_direction`, `finance_banque` dans `engine._FACTS`, calculés du seul état
  (commentaires « dit » du pack) ; un test par clé vérifie que chaque nombre dit est dans la vue.
- Débrief : par investissement fait en semaine w, flux mesuré = (somme de `revenue - costs` des semaines w+1 à la
  fin, partie pilote avec l'investissement - même partie pilote sans) / (semaines w+1 à la fin) x 52 ; deux rejeux du
  pilote à la graine de la spec (purs), hors frais financiers. VAN mesurée = `finance.npv` avec ce flux. Le débrief dit
  « mesuré sur N semaines, extrapolé à l'année » ; N = 0 : « investi trop tard pour être mesuré ». Plus
  `trainer_sources` (T8, étape 4), qui le précède.

### Écarts de l'étape 4 et vue publique (28/11, architecte, fait foi sur ce qui précède)

1. **Racine `finance` des panneaux : gardée.** `PUBLIC_ROOTS` reste la liste exacte des clés de `public_state` d'une
   spec usine (pack usine inchangé, égalité de `test_factory_game.py` inchangée). Le validateur des panneaux de
   `SimSpec` (`spec.py`, `roots = PUBLIC_ROOTS | {"finance"}`) permet la racine `finance`, en `source` comme en
   `target` de colonne, si et seulement si `spec.finance` ; sans lui, `finance.*` reste « source inconnue ».
   `factory_game.public_state` porte la clé `finance` si et seulement si `spec.finance`. Test de l'étape 5 :
   `set(public_state) == PUBLIC_ROOTS | {"finance"}` pour une spec finance, `== PUBLIC_ROOTS` pour le pack usine.
2. **Découvert au paiement d'une dette : montant plus pénalités, gardé.** Le test porte sur ce qui sort de la caisse :
   `cash - amount - late_charges >= -overdraft_limit` (`finance.late_charges` : pénalités + `recovery_fee`, 0 pour une
   dette à échoir). Ainsi aucun règlement ne fait passer la trésorerie sous `-overdraft_limit` ; le texte « montant »
   le permettait, de la valeur des pénalités. Une dette reportée coûte chaque semaine un peu plus à régler : c'est
   le mécanisme enseigné. `payer_fournisseur` (étape 5) fait le même test sur son décaissement : `amount x (1 -
   discount_rate)` pour une dette à échoir ; `amount + late_charges`, sans escompte, pour une dette en retard (un
   paiement en retard n'est pas anticipé). `penalties` (reçues moins payées, signé) reste interne, hors vue publique.
3. **Vue publique de la finance (étape 5 moteur-jeu, étape 7 godot-dev).** Si `spec.finance` :

   ```text
   public_state["finance"] = {
     "receivables": [{"id", "counterparty", "amount", "due_week", "status", "days_late", "prepaid"}],
     "payables":    [{"id", "counterparty", "amount", "due_week", "status", "days_late", "prepaid"}],
     "loans":       [{"id", "offer_id", "label", "kind", "principal", "rate_year", "weeks_left"}],
     "dossiers":    [{"id", "label", "capex", "annual_cash_flow", "life_years", "npv", "done", "week"}],
     "overdraft_limit": float, "agios": float, "finance_cost": float,
     "targets": {"<indicateur>": float}
   }
   ```

   - `receivables`, `payables` : triées par (`due_week`, `id`) ; `status` = `en_retard` si `late`, sinon `a_echoir` ;
     `days_late` = `finance.days_late(state["week"], due)` (int) ; `amount` à 2 décimales, comme l'état.
   - `prepaid` (30/11) : bool, `False` par défaut ; `True` sur une créance escomptée (`proposer_escompte` : montant
     net de l'escompte, échéance w + 1). Gardé sur les dettes, toujours `False` : les deux listes ont la même forme
     (une colonne de panneau sert aux deux) ; une dette payée d'avance sort de la liste (`payer_fournisseur`).
   - `loans` : ordre de création ; `label`, `kind` : ceux de l'offre ; `principal` à 2 décimales ; `rate_year` **en
     pour cent** (taux de l'offre x 100, 2 décimales), car le format `pct` de `panel_view.gd` affiche la valeur
     suivie de « % » (comme `otif`) ; `rate_week` reste interne.
   - `dossiers` : un par `spec.finance.investments`, dans son ordre ; `npv` = `round(finance.npv(capex,
     annual_cash_flow, life_years, discount_rate_year, residual_value), 2)` (estimation du dossier, pas le mesuré du
     débrief) ; `done` : bool ; `week` : semaine de l'investissement, `None` sinon. Pour cela l'état porte
     `investments: [{"id": str, "week": int}]` (§4.2), écrit par le handler `investir`.
   - `targets` : `{c.id: c.target for c in spec.criteria if c.id in FINANCE_INDICATORS}` ; le pack peut ainsi viser
     `target: finance.targets.net_cash` (ou `dso`, `finance_cost`) sur une colonne `kpis` (point ouvert du pack).
   - Hors `finance` : `kpis` gagne les 6 clés de `FINANCE_INDICATORS` (valeur de la dernière semaine, `None` avant
     la première, comme `otif`) et chaque ligne de `history` aussi ; `overdraft` reste `None` (réglage de l'atelier),
     le plafond est `finance.overdraft_limit`. Aucune autre racine ni clé ; rien ne change sans `spec.finance`.
   - Test de l'étape 5 : chaque `source` et `target` des panneaux du pack se résout dans la vue d'une partie jouée
     2 semaines (aucun chemin absent).
4. **Alertes de la finance (30/11, `factory_game._finance_alerts`, si `spec.finance`).** Texte, niveau, département,
   module et citations : section `alerts` du pack ; conditions dans le moteur, lues sur la vue publique du point 3 :
   - `overdraft_near` (warning) : `-cash > threshold % x overdraft_limit` (`threshold` du pack, 80 ; aucune si la
     limite est nulle) ; action `emprunter` du manque prévu à 2 semaines (`finance.forecast_cash`).
   - `overdraft_exceeded` (critical) : au moins une dette `en_retard` ; action `emprunter` de leur somme.
   - `receivable_late` (warning) : une par créance `en_retard`, les 3 premières dans l'ordre de la vue ; action
     `relancer_client` seulement si `due_week > semaine` (la relance ramène l'échéance à la semaine courante).
   - `payables_due` (info) : dettes `a_echoir` dont `due_week = semaine + 1` (une dette reportée, aussi en w + 1,
     reste à `overdraft_exceeded`) ; aucune action.
   - Montant d'`emprunter` : millier supérieur, au moins 1 000, au plus `max_principal` de la première offre
     `credit_court_terme` ; aucune action si un prêt de cette offre court.
   - **Écart de nom, signalé à game-designer (pack) et moteur-jeu (code), non corrigé ici** : le moteur ne laisse
     jamais la trésorerie passer sous `-overdraft_limit` (point 2) ; une dette `en_retard` est une dette **reportée
     faute de marge** de découvert. `overdraft_exceeded` et le texte « Découvert dépassé » disent un fait faux
     (exigence n° 1). Proposé : id `payables_held`, texte « Découvert atteint : {n} facture(s) fournisseur
     reportée(s)… ». Renommer touche ensemble pack, `_finance_alerts` et leurs tests.

### Exemples (étape 1 du plan : `backend/tests/test_d2_contract.py`)

1. Spec usine + `finance` minimal (§7, point 7) + critère `{id: finance_cost, op: "<=", target: 1000, partial: 1500}`
   -> valide ; le même critère sans `finance` -> « critère finance_cost : indicateur inconnu ».
2. Spec à 2 lignes + investissement `{machine_id: "l1-m3", all_lines: true, ...}` -> valide ; machine `l2-m3`
   retirée -> « ligne l2 sans machine de rang 3 » ; `all_lines` absent -> valide (défaut False, test T2 inchangé).
3. `Due(id="r3-1", counterparty="c1", amount=16800, due_week=9, terms_week=7, late=True)` -> valide ; sans
   `terms_week` -> `ValidationError`.
4. `generate(GameParams(pack="finance_entreprise", ...))` à chaque borne de `limits` et de `params` (min, max et
   défaut de chaque clé, puis toutes au max), pour les 3 difficultés -> `SimSpec` relit la spec sans clé perdue ni
   exception, et `game_rules` sans `{` restant ; en `xfail(strict=True)` jusqu'à l'étape 5.

### Plan d'exécution D2 (lignes relevées le 28/11)

1. moteur-jeu, premier : `backend/tests/test_d2_contract.py` (exemples ci-dessus). Vérification : `test.ps1 -Fast`
   (1 à 3 verts, 4 en xfail).
2. moteur-jeu, après 1 : héritage dans `spec.load_pack` (l. 1813-1825, point 7), tests avec packs temporaires
   (`gmix_ai_dir` patché). Vérification : `test.ps1 -Fast`.
3. game-designer, après 2 : `ai/packs/finance_entreprise.yaml` (points 2, 6, 7, 8 ; `all_lines`, copies retirées),
   `ai/domains.yaml` (`audit: a_signer`). Vérification : `test.ps1 -Fast` (non-régression de tous les packs, §7.1) et
   `pack_coverage` à 100 % (relevé dans le compte rendu).
4. moteur-jeu, après 3 et après l'étape 4 de T8 (`trainer_sources`, même `factory_game.py`, jamais en même temps) :
   `game/finance.py` (VAN pure, cas du §4.4), `factory_generation.py` (section `finance`, `x_revenue_weeks`,
   `capex_of`, `all_lines`, agios), `generation.apply_rules` (point 4). Vérification : `test.ps1 -Fast`.
5. moteur-jeu, après 4 : `factory_game.py` (état, étapes du §4.3, 6 handlers, pilote, `late_share`, vue, faits,
   débrief) ; un test par action et par refus, VAN mesurée, pack usine identique (tests existants inchangés),
   exemple 4 sorti de xfail. Vérification : `test.ps1 -Fast`.
6. backend-api, après l'étape 3b de T8 (même `games.py`) et après 3 : point 8 (`gmix/domains.py`, `_pack_entry`,
   `_uncovered`, `create_design`), matrice joueur 403, formateur 403, admin 422 puis 201 avec `force`.
   Vérification : `test.ps1 -Fast`. Parallèle de 4 et 5 (fichiers disjoints).
7. godot-dev, après 5 et 6 : échéancier, prêts et dossiers au HUD si le panneau générique ne les montre pas ; site
   `banque` sur la carte ; `flow_test.gd` `--pack=finance_entreprise` joué par l'admin avec `force=true`.
   Vérification : `godot.ps1 -Check`, `godot.ps1 -Tour`, `godot.ps1 -Flow -Pack finance_entreprise`.
8. documentaliste, avec 7 : `docs/game-design.md` (second domaine), `docs/roles.md` (pack réservé à l'admin avant
   audit), références au nom du fichier. Vérification : Grep `finance-entreprise.yaml` sans résultat hors ADR.
9. qa-reviewer, en dernier : `test.ps1 -Integration`, `godot.ps1 -Flow -Pack usine` (inchangé),
   `godot.ps1 -Flow -Pack finance_entreprise`, `smoke.ps1`.

Pas de `.py` modifié pendant les `-Flow` de 7 et 9. Total : 3 sessions (ligne D2), dont 4 + 5 : 1,5.

## 5. Conception et documents du formateur

- `Section = "domain" | "concept" | "world" | "cast" | "journey"` (clés de `DesignOrigin.sections`).
- `DesignRequest` gagne `domain: str | None` (slug ; le pack doit être de ce domaine, sinon 422) et
  `document_ids: list[UUID]` (5 au plus, sans doublon). En T8, l'API vérifie que chaque document appartient à
  l'acteur (admin : tous), sinon 404, et qu'il est indexé, sinon 409.
- Régénération (T9, pas avant : elle ne régénérerait rien) : `FactorySection += "monde"`,
  `FACTORY_SECTIONS["monde"] = frozenset({"world_plan", "ambiance"})`.
- `TrainerExcerpt = {id: "<document_id>#<n>" (n à partir de 1), document_id, title (1-120), text (1-600),
  validated}` ; `SimSpec.trainer_excerpts` (10 au plus) ne garde que les passages **cités**, par
  `DesignObjective.excerpt_ids` (2 au plus). Contrôles : ids uniques et cohérents avec `document_id`, chaque citation
  connue, chaque passage cité. Un brouillon peut citer un passage non validé ; `POST /games/{id}/publish` relit
  `validated` en base, recopie la valeur dans la spec et répond 422 (liste des ids) si un passage cité ne l'est pas.
- Les passages servent aux étapes 1 (`design.domain`) et 7 (`design.journey`) ; Godot les affiche « source du
  formateur, non vérifiée par G-mix ». **Les PNJ ne les citent pas** (ils ne disent que les faits du moteur ; un
  passage peut contenir des nombres que le garde-fou T6 remplacerait). Aucun nombre d'un passage n'entre dans le moteur.

REST (T8, backend-api), esquisse de T2 **remplacée par le §5 bis** (28/11) pour les routes, formats et stockage :

| Route | Rôles | Réponse |
|---|---|---|
| `POST /games/documents?title=...` (corps brut, sans jeu : dépôt avant la conception) | formateur, admin ; joueur 403 | 201 `{document_id, title, media_type, size, status: "en_cours"}` |
| `POST /games/{id}/documents?title=...` (rattache à un brouillon) | propriétaire du jeu, admin ; joueur 403 ; autre formateur 404 | 201, idem |
| `GET /games/{id}/documents` | idem | 200 `[{document_id, title, status, excerpts: [{id, n, text, validated, cited}]}]` |
| `DELETE /games/{id}/documents/{doc}` | idem | 204 (détache ; supprime objet et passages si aucun autre jeu ne le lie) ; 409 si le jeu est publié |
| `PUT /games/{id}/documents/{doc}/excerpts/{n}` corps `{"validated": bool}` | idem | 200 `{id, validated}` ; 404 inconnu |

Formats : corps brut (pas de multipart, aucune dépendance ajoutée), `Content-Type` `application/pdf` (couche texte
exigée, pas d'OCR : 422 « document sans texte »), `text/markdown` ou `text/plain` en UTF-8 ; 5 Mo par fichier (413) ;
5 documents par jeu ; 200 000 caractères extraits au plus ; segments de 600 caractères au plus, coupés aux
paragraphes puis aux phrases, 400 par document au plus. Stockage : bucket `gmix-knowledge`, clé
`formateur/<owner_id>/<document_id>.<ext>`. Base (alembic) : `trainer_documents(id, owner_id, title, media_type, size,
sha256, status: en_cours | pret | echec, created_at)`, `game_documents(game_id, document_id)` ; les passages (n°,
texte, `validated`, embedding) sont des segments du RAG avec `document_id` et `owner_id` (rag-knowledge). Recherche :
filtrée par les documents liés au jeu (ou par `document_ids` pendant la conception), jamais ceux d'un autre formateur.

## 5 bis. Tranche T8 : documents du formateur (28/11, architecte, fait foi sur §5 et §6)

`spec.py` et `topics.py` inchangés (`TrainerExcerpt`, `excerpt_ids`, `document_ids` de T2 suffisent). Écarts avec le
§5 : routes sous `/api/v1/documents` (un document existe avant son jeu, pour `DesignRequest.document_ids`) ; passages
dans une table à part, pas dans `knowledge_chunks` ; statuts `pending | ingested | failed` (enum `doc_status`
existant) ; format refusé en 415 ; publication refusée en **409**, comme les autres contrôles de `publish_game`.

### Ce que voit le joueur, ce qu'un passage peut alimenter (exigence n° 1)

Un passage est une source « formateur » : vraie selon le formateur, **non vérifiée par G-mix**, jamais mêlée au corpus
vérifié (« Notions et sources »).

| Usage d'un passage | Permis |
|---|---|
| Affiché tel quel, chiffres compris (décision U2), avec titre, numéro et mention | oui |
| Lu par `design.domain` et `design.journey` (T9), si validé : sorties = ids et textes sans chiffre | oui |
| Provenance d'une valeur (`ValueStatus`), paramètre, critère, cible, réglage, aléa | non |
| Prompts `factory.design`, `design.concept`, `design.world`, `design.cast` | non |
| PNJ : absent de `search` (autre table) et des `grounds` de `npc.unsupported_numbers` | non |
| Corrigé d'une question de débrief (`answer.grading`) | non (T8) |

Conséquence : un PNJ qui répéterait un nombre d'un passage le verrait remplacé par le garde-fou T6.

Forme de la citation (Godot, `game_text.gd`, texte passé par `esc`), dans le débrief du joueur, section à part placée
après « Notions et sources » :

```text
Sources du formateur
« <text> »
    <title>, passage <n> · source du formateur, non vérifiée par G-mix
```

Relecture du formateur (`game_bbcode`) : même forme sous « Passages du formateur cités », suivie de « validé » (vert)
ou « à valider avant publication » (orange). Moteur : `debrief()` d'`engine` et de `factory_game` ajoute
`trainer_sources = [{id, title, n, text}]`, les passages validés de la spec ; aucune autre fonction ne les lit.

### Garantie « aucun chiffre du document dans la spec moteur »

1. Par construction : un texte de passage n'entre dans la spec que par `trainer_excerpts[].text`, recopié de la base
   et comparé à elle à chaque écriture (`PUT /games/{id}/spec`, `POST /games/import`, `publish`) ; il n'entre dans
   aucun prompt qui choisit une valeur (table ci-dessus) ; les textes conçus restent sans chiffre
   (`SimSpec._text_errors`) ; chaque nombre du moteur vient du pack, avec sa provenance.
2. Tests : (a) moteur-jeu, une spec usine jouable avec un passage cité « 987 654 pièces, 31,7 % » : `new_game`,
   3 `advance` et `debrief` égaux à ceux de la même spec sans passage, hors `trainer_sources` ; `npc.numbers` du JSON
   de la spec privée de `trainer_excerpts` ne contient ni 987654 ni 31.7. (b) backend-api : texte de passage modifié
   dans une spec -> 422. (c) rag-knowledge : `search()` ne renvoie jamais un passage. (d) T9, ia-runtime : variables
   de `factory.design` et `design.concept` sans texte de passage.

### Routes (backend-api, nouveau `api/routes/documents.py`, préfixe `/api/v1`)

Toutes : `Staff` (joueur 403 « Action réservée à un autre rôle ») ; document d'un autre formateur : 404 « Document
introuvable » (pas d'énumération) ; admin : tous les documents. `DocumentOut = {document_id, owner_id, title,
media_type, size, status, error, excerpts_count, chars, created_at}`.

- `POST /documents?title=<1 à 120 caractères>`, corps brut, `Content-Type` du fichier.
  201 `DocumentOut` (`pending`) ; 200 le document existant si le même propriétaire a déjà ce `sha256` (s'il est
  `failed`, il repasse en `pending` et repart au worker). Refus : 415 « Format accepté : PDF, Markdown ou texte » ;
  413 « Document trop lourd : 5 Mo au plus » ; 422 « Document vide », « Texte UTF-8 attendu », « PDF illisible »
  (signature `%PDF-` absente) ; 409 « 20 documents au plus : supprimez-en un » ; 503 si Kafka ne prend pas la
  commande (ni ligne ni objet gardés, comme `create_design`).
- `GET /documents` : 200 `[DocumentOut]` du propriétaire (admin : tous), le plus récent d'abord.
- `GET /documents/{doc}` : 200 `DocumentOut` + `excerpts: [{id, n, page, text, validated}]` (vide hors `ingested`).
- `PUT /documents/{doc}/excerpts/{n}`, corps `{"validated": bool}` : 200 `{id, validated}` ; 404 « Passage
  introuvable » ; 409 « Ce passage est cité par un jeu publié » (retrait de validation seulement).
- `DELETE /documents/{doc}` : 204 ; 409 « Document cité par un jeu publié ».
- `GameDetail` gagne `document_ids: list[UUID]` (documents liés) : Godot lit les passages par `GET /documents/{doc}`.

Contrôles dans `api/routes/games.py` :

- `POST /games/designs` : pour chaque `document_ids`, 404 « Document introuvable » (autre propriétaire ; admin :
  tous) ; 409 « Document pas encore indexé » (statut autre que `ingested`) ; lignes `game_documents` créées dans la
  transaction du jeu (supprimées avec lui si la commande Kafka ne part pas). `regenerate` garde les liens.
- `excerpt_errors(session, game_id, spec, published)`, appelée par `update_spec`, `import_game` et `publish_game` :
  « passage {id} : document non lié à ce jeu » ; « passage {id} inconnu » ; « passage {id} : texte ou titre différent
  du document » ; à la publication seulement, « passage {id} non validé par le formateur ». Écriture : 422
  `{message: "Passages du formateur refusés", errors}` ; publication : 409 `{message: "Passages du formateur à
  valider", errors}`, sinon `validated: true` recopié dans la spec publiée. Un import (aucun lien) qui porte des
  passages est donc refusé.

Audit `gmix.audit` (§6) : `document.uploaded` {document_id, sha256, size}, `document.deleted` {document_id},
`excerpt.validated` {excerpt_id, validated}, avec le rôle de l'auteur.

### Formats et limites

- `Content-Type` (paramètres ignorés) : `application/pdf`, `text/markdown`, `text/plain` ; texte décodé en UTF-8
  (BOM toléré). Corps brut, sans multipart ni dépendance ajoutée ; pas d'OCR (PDF scanné : `failed`).
- 5 Mio (5 242 880 octets) : `Content-Length` contrôlé d'abord, lecture du flux arrêtée au-delà (413).
- 20 documents par propriétaire ; 5 par jeu (`DesignRequest`) ; 200 000 caractères extraits ; 400 passages ;
  passage de 1 à 600 caractères. Constantes dans `routes/documents.py` (octets, nombre) et `rag/excerpts.py` (texte).

### Stockage (backend-api : `db/models.py`, migration `<date>_<rev>_documents_du_formateur.py` sur la tête actuelle)

- `trainer_documents` : `id` uuid ; `owner_id` FK users ON DELETE CASCADE, index ; `title` varchar(120) ;
  `media_type` varchar(32) ; `size` int ; `sha256` char(64) ; `object_key` varchar(255) ; `status` `doc_status`
  (défaut `pending`) ; `error` varchar(300) null ; `chars` int défaut 0 ; `Timestamped`. Unique (`owner_id`,
  `sha256`).
- `trainer_document_excerpts` : `document_id` FK ON DELETE CASCADE ; `n` smallint ; PK (`document_id`, `n`) ; `page`
  smallint null ; `text` varchar(600) ; `validated` bool défaut false ; `validated_by` FK users SET NULL ;
  `validated_at` timestamptz null ; `embedding` vector(EMBED_DIM) ; `tsv` calculé (`french`). Pas d'index HNSW :
  recherche exacte sur 5 documents au plus.
- `game_documents` : `game_id` FK business_games ON DELETE CASCADE ; `document_id` FK ON DELETE CASCADE ; PK des deux.
- RustFS : bucket `gmix-knowledge`, clé `formateur/<owner_id>/<document_id>.<pdf|md|txt>` ; jamais d'URL signée
  donnée à un joueur. `storage.py` gagne `delete_object(bucket, key)`.
- Table à part : `search()` (PNJ, corpus) ne lit que `knowledge_chunks`, l'isolement est construit et non filtré ;
  `knowledge_documents.checksum` est unique pour tout le corpus et collisionnerait.

### Découpage, indexation, recherche (rag-knowledge `rag/excerpts.py` ; worker `rag`, pipeline-kafka)

- `split_excerpts(pages: list[tuple[int | None, str]]) -> list[tuple[int | None, str]]`, pure et déterministe :
  paragraphes = blocs séparés par une ligne vide, lignes jointes par une espace ; paragraphes d'une même page
  regroupés tant que le passage tient en 600 caractères ; paragraphe plus long coupé aux fins de phrase
  (`. ! ? …` suivis d'une espace), phrase plus longue coupée à la dernière espace avant 600 ; aucun chevauchement,
  aucun passage à cheval sur deux pages, blancs seuls retirés ; `n` = rang à partir de 1.
- `index_document(session, llm, document_id) -> dict` : ignore un document qui n'est plus `pending` (rejouable) ;
  `storage.get_bytes`, `ingest.extract_pages` (réutilisée), contrôles, embeddings par `llm.embed_documents` (tâche
  `rag.embed`, lots de 16), passages et `status=ingested`, `chars` ; flush sans commit. `ValueError` au message
  affiché : « Document sans texte (PDF scanné ? pas d'OCR) », « Texte trop long : 200 000 caractères au plus »,
  « Plus de 400 passages : scindez le document ».
- Worker `gmix.workers.rag` (`worker.ps1 rag`, lancé par `start.ps1`) : `gmix.rag.commands`, groupe `worker-rag`,
  `document.requested` -> `index_document` -> commit -> `document.indexed` ; `ValueError` -> `failed` avec son
  message ; autre exception -> `failed` « Indexation impossible : service indisponible, redéposez le document » ;
  message illisible -> DLQ. Payloads : §6.
- `search_excerpts(session, *, query_vector, query_text, document_ids, k=4) -> list[ExcerptHit]` : passages
  **validés** des seuls `document_ids` donnés par l'appelant (déjà autorisés), fusion RRF comme `search` ; `[]` pour
  une liste vide. `ExcerptHit = {id, document_id, title, n, page, text, score}`. Appelée en T9 (étapes 1 et 7).

### Lien passage-jeu et publication

- Document lié au jeu par `game_documents` (à la conception). Passage cité par `DesignObjective.excerpt_ids`, copié
  dans `spec.trainer_excerpts` (T2). Validation passage par passage, sans « tout valider » : un clic par passage
  engage le formateur sur ce texte.
- Publication refusée (409) si un passage cité n'est pas validé, est inconnu ou diffère de la base.

### Suppression d'un document

- 409 si un jeu `ready` le cite. Sinon : liens et passages en cascade, ligne du document, puis objet RustFS après le
  commit (un échec est journalisé ; l'objet orphelin n'est lisible par aucune route) ; audit `document.deleted`.
- Un brouillon qui le citait garde ses `trainer_excerpts` : publication refusée (« document non lié à ce jeu »)
  jusqu'à une nouvelle conception.
- Les copies figées des lobbies (`lobbies.spec`) gardent le texte cité : une partie jouée ou finie ne change pas.
- Compte supprimé : documents et passages en cascade, objets orphelins (l'application ne supprime pas de compte).

### Découpage T8 / T9 (décision U1 = A, 28/11)

T8 livre dépôt, découpage, validation, recherche filtrée, liens, contrôles de publication et affichage ; le worker
`generation` ignore encore `document_ids` (`factory.design` ne produit pas d'objectifs). La citation est éprouvée par
une spec écrite (`PUT /games/{id}/spec`). En T9 (+0,5 session) : passages validés dans `design.domain` et
`design.journey` (variable `$excerpts`, `search_excerpts` sur le brief, 700 tokens au plus), `excerpt_ids` en
énumération des seuls ids fournis, et critère « un passage validé est cité dans le jeu conçu » par `-Flow -Design`.

### Décisions de l'utilisateur (prises le 28/11)

- **U1 = A** : T8 livre tout le découpage ci-dessus, sauf la citation par l'IA ; une spec écrite à la main
  (`PUT /games/{id}/spec`) éprouve la citation, les contrôles et l'affichage. La citation par l'IA (`design.domain`,
  `design.journey`, `excerpt_ids`) vient en T9 (+0,5 session). Option écartée : un `design.journey` minimal en T8.
- **U2 = A** : citation fidèle, chiffres compris, sous la mention « source du formateur, non vérifiée par G-mix » ;
  les chiffres d'un passage n'alimentent rien (table ci-dessus). Option écartée : refuser de valider un passage où
  `npc.numbers` trouve un nombre.

### Plan d'exécution T8 (lignes relevées le 28/11)

1. backend-api, premier : `db/models.py` après `KnowledgeChunk` (l. 242-263), les 3 tables ; migration ;
   `storage.py` `delete_object` (après l. 56-65). Vérification : `infra.ps1 up` (migrations), puis `test.ps1 -Fast`.
2. rag-knowledge, après 1 : `rag/excerpts.py` (nouveau ; réutilise `ingest.extract_pages` l. 33-40, calque
   `retrieval.search` l. 27-77). Livrable : note 2. Vérification : `test.ps1 -Integration`.
3. a. backend-api, après 1 : `api/routes/documents.py` (nouveau, 5 routes), `api/main.py` l. 56-62.
   b. backend-api, après 3a : `api/routes/games.py`, `GameDetail` l. 57-62, `create_design` l. 185-234,
   `import_game` et `update_spec` l. 264-291, `publish_game` l. 392-405. Livrable : note 3.
   Vérification : `test.ps1 -Fast` après 3a, `test.ps1 -Integration` après 3b.
4. moteur-jeu, après 1 : `engine.debrief` l. 347-380, `factory_game.debrief` l. 762-792 (`trainer_sources`) ;
   test (a) dans `backend/tests/test_trainer_sources.py`. Vérification : `test.ps1 -Fast`.
5. godot-dev, après 1 (codé sur ce contrat) : note 5. Vérification : `godot.ps1 -Check`, puis `godot.ps1 -Tour`.
6. a. pipeline-kafka, après 2 : `workers/rag.py` (nouveau, calque `generation.py` `process` l. 72-148 et `main`
   l. 171-183) ; `docs/kafka.md` l. 44-50 (documents : en service). Livrable : note 6. Vérification :
   `test.ps1 -Integration`.
   b. devops, avec 6a : `scripts/start.ps1` l. 69-76, lance le worker `rag` comme `generation`. Vérification :
   `start.ps1 -NoGame` montre le worker `rag`, puis `stop.ps1` l'arrête.
7. godot-dev, après 3b, 5 et 6 : `scenes/tools/flow_test/flow_test.gd`, parcours D (`_design_journey` l. 795), et
   une fixture `.md` dans `scenes/tools/fixtures/`. Livrable : note 7. Vérification : `godot.ps1 -Flow -Design`.
8. documentaliste, avec 7 : `docs/roles.md` l. 36 (routes `/documents`), `docs/cahier-des-attentes.md` EX-12,
   `docs/architecture.md` (worker `rag`). Vérification : aucune référence à `/games/{id}/documents` (Grep).
9. qa-reviewer, en dernier : `test.ps1 -Integration`, `godot.ps1 -Flow -Design`, `smoke.ps1`.

Parallèle après 1 : 2, 3a, 4 et 5 (fichiers disjoints). Pas de `.py` modifié pendant le `-Flow` de 7 et de 9. Le
`factory_game.py` de 4 est aussi celui de D2 (moteur-jeu) : 4 se fait **avant** les étapes 4 et 5 de D2 (§4 bis) ;
le `games.py` de 3b précède l'étape 6 de D2. Chaque étape tient en une demi-session au plus, sauf 3a + 3b et 5
(une session chacune). Total : 2 sessions.

Notes :

- Note 2 : `split_excerpts`, `index_document`, `search_excerpts` ; tests `backend/tests/test_trainer_excerpts.py` :
  passages de 600 caractères au plus, coupe paragraphe puis phrase, pages, déterminisme, 401 passages ->
  `ValueError` ; indexation avec un faux `llm` ; recherche limitée aux documents donnés et aux passages validés ;
  `search()` ne renvoie aucun passage (test (c)).
- Note 3 : tests `backend/tests/test_documents_api.py` (Kafka simulé comme les tests existants ; `designed_spec`,
  `usine_pack`) : matrice joueur 403, formateur propriétaire 2xx, autre formateur 404, admin 2xx sur les 5 routes ;
  chaque code et message ci-dessus ; publication 409 puis 200 après validation ; test (b) ; suppression 409 puis 204.
  Commande : `test.ps1 -Fast`, puis `-Integration` après 3b.
- Note 5 : `autoload/api_client.gd` (`post_bytes` par `request_raw`, `delete_json` ; l. 16-26, 50-81) ;
  `scenes/draft/documents_panel.gd` (nouveau : liste, dépôt par `FileDialog`, statut relu toutes les 2 s, une case
  par passage, marque « cité ») ; `main/home_screen.gd` `_design_start` l. 446-471 (5 documents `ingested` au plus
  dans `document_ids`) ; `draft/draft_screen.gd` `_show_game` l. 63-105 (panneau des `document_ids`) ;
  `common/game_text.gd` débrief l. 349-353 et `game_bbcode` l. 486-488 (forme ci-dessus).
- Note 6 : tests `backend/tests/test_worker_rag.py` : `document.indexed`, `failed` sur `ValueError` et sur panne,
  message illisible -> DLQ, commande rejouée ignorée.
- Note 7 : dépôt d'un `.md` de fixture, attente de `ingested`, conception avec `document_ids`, spec écrite citant le
  passage 1 non validé -> publication 409, validation -> 200 ; joueur 403 sur `POST /documents`. L'autre formateur
  (404) reste testé en pytest (note 3).

## 5 ter. Tranche T9 : équipe d'agents de conception (07/12, architecte, fait foi sur l'ADR §3.2, ici §5 et §6)

État au 07/12 : le worker `generation` fait un seul appel `factory.design`, puis `generate` ; la spec n'a pas de
`design` (clé `null`), aucun texte n'est conçu, `document_ids` est ignoré, `POST /games/designs` refuse tout pack
autre que `usine`, `PUT /games/{id}/params` perd `trainer_excerpts`. `topics.py` reste inchangé (aucun topic nouveau).

### Écarts avec l'ADR §3.2 (chacun a un effet mesuré ou retire un appel sans effet)

1. Étape 1 sans RAG du corpus : les notions du pack portent déjà leur fiche. Elle choisit le pack et les passages
   du formateur. Elle n'appelle le modèle que si `packs` a 2 entrées ou plus, ou si la recherche trouve au moins un
   passage ; sinon elle est déterministe (`domain: repli`, compté à part dans les mesures).
2. Étape 2 garde la tâche `factory.design` (prompt v6) : ses mesures (42/50 consignes, `unmet` 30/30) et son cache
   restent valables. Les tâches `game.design.concept|cast|journey` (ADR 0008, jamais appelées) sont retirées ; leurs
   prompts passent dans `ai/prompts/history/`.
3. Étape 6 ne découpe pas les rôles : `role_plans` du pack (T7) le fait selon le nombre de joueurs. Elle nomme les
   PNJ, choisit leur caractère et écrit leur fiche ; un PNJ reste dans la pièce de son département.
4. Étape 7 ne choisit ni panneaux, ni outils, ni didacticiel (ceux du pack, contrôlés par `-Tour`). Elle écrit le
   titre, le contexte, 2 à 4 objectifs et une question de débrief par objectif.
5. Étapes 3 et 5 : le même `generate`, d'abord sans `world_plan` (liste des départements pour l'étape 4), puis avec
   (`place_campus` compris).
6. `design.fact_check` n'est appelée que si la série FC passe (plus bas) ; sinon `origin.warnings` le dit.

### Modules et propriétaires

- `gmix.game.design_pipeline` (nouveau, pur ; moteur-jeu) : schémas JSON des étapes 1, 4, 6 et 7 (construits depuis
  le pack et les étapes précédentes), validation, complétion, replis, `default_objectives`, `apply_cast`,
  `build_design`, `section_errors`, `carry_over`, `structure_fingerprint`.
- `gmix.llm.design_team` (nouveau ; ia-runtime) : `run_design`, `regenerate_section` ; étapes en série, tâches IA,
  2 réparations par étape, plafonds, replis ; sans base ni Kafka (appelé par le worker et par la série V).
- `gmix.workers.generation` (pipeline-kafka) : prise du job, recherche des passages, appel de `design_team`,
  progression, enregistrement.
- `api/routes/games.py` (backend-api) : `packs` du job, packs `factory` acceptés, section `monde`, `carry_over` dans
  `update_params`.

```python
# gmix.llm.design_team (ia-runtime)
@dataclass
class DesignInput:
    brief: str
    audience: str
    keep: dict[str, Any]          # design.fixed + players_min, players_max
    pack: str                     # pack du formulaire : repli de l'étape 1
    packs: list[str]              # packs permis par l'API ; [pack] si le domaine est imposé
    excerpts: list[ExcerptHit]    # passages validés trouvés par le worker (search_excerpts, k=4) ; [] sans document
    seed: int

@dataclass
class DesignResult:
    spec: dict[str, Any]          # SimSpec valide, `design` toujours présent
    sections: dict[str, str]      # Section -> SectionMode
    stages_ms: dict[str, int]     # DesignStage -> durée
    unmet: list[str]
    reasons: list[str]            # réparations et replis, en français
    warnings: list[str]
    attempts: int                 # appels au modèle, réparations comprises
    model: str | None
    tokens: int
    duration_ms: int

async def run_design(llm, inp: DesignInput, *, progress, step_s=60.0, job_s=600.0) -> DesignResult: ...
async def regenerate_section(llm, spec, section, *, note, seed, excerpts, progress, ...) -> DesignResult: ...
# progress(stage: DesignStage, pct: int, attempt: int) -> Awaitable[None]
```

### Les étapes (une tâche de ai/models.yaml par étape IA, toutes sur `small`, qwen2.5:3b)

Chaque étape : `stage` émis ; tâche ; variables du prompt ; sortie (schéma JSON) ; contrôle et complétion par le
code ; repli.

0. (`brief`), code : `looks_like_injection(brief)` met toutes les étapes IA en repli.
1. `domaine`, `design.domain` : brief ; pour chaque pack de `packs`, libellé, description, titres des modules ;
   `$excerpts`. Sortie `{pack: enum(packs), excerpt_ids: [enum(ids des passages)] (4 au plus)}`. `keep` revalidé
   sur le pack choisi : une clé refusée est retirée et nommée dans `warnings`. Repli : `inp.pack`, aucun passage.
2. `concept`, `factory.design` v6 : variables v5, plus les bornes de `products`, `suppliers`, `clients`. Sortie v5,
   plus ces 3 clés si la borne du pack a min < max et si la clé n'est pas imposée. Contrôle : `_errors` actuel.
   Repli : `default_params` + `keep`.
3. `simulation`, code : `generate(params)` ; `GameRuleError` met l'étape 2 en repli.
4. `monde`, `design.world` : brief ; départements intérieurs (id, libellé) ; archétypes (id, libellé, pièces) ;
   règles de zonage en texte ; ambiances. Sortie `{ambiance: enum, buildings: [{archetype: enum, department_ids:
   [enum]}]}`, taille dans `limits.buildings` (ou égale à `buildings` imposé). Complétion : un département omis va
   au premier bâtiment dont l'archétype l'accepte ; contrôle `GameParams` (`world_plan`, `buildings`). Repli :
   `world_plan` vide, programme de référence du pack.
5. `placement`, code : `generate(params + world_plan + ambiance)` ; `LayoutError`, `GameRuleError` ou
   `check_placement` non vide : réparation de l'étape 4 (ses erreurs en retour), puis étape 4 en repli.
6. `personnages`, `design.cast` : brief, ton, PNJ (id, métier, département), caractères permis du ton. Sortie
   `{agents: [{agent_id: enum, name, personality: enum, backstory}]}`, un par PNJ (les 8 premiers ; les suivants
   gardent ceux du pack). Contrôle : ids uniques. Repli : noms et caractères du pack, `design.cast = []`.
7. `parcours`, `design.journey` : brief, public, modules joués (titre ; notions : id, libellé), indicateurs,
   passages retenus (`$excerpts`). Sortie `{title, context, objectives: [{verb, text, notion_ids (2 au plus),
   indicator, excerpt_ids (2 au plus), question}] (2 à 4)}`. Complétion : ids `o1`…, `q1`… ; `module_ids` = modules
   qui portent les notions ; indicateur qu'aucune notion ne déclare : premier indicateur déclaré (avertissement) ;
   passage retenu non cité : réparation, puis passage retiré. Repli : titre du pack, contexte = description du
   secteur, `default_objectives` (2 objectifs tirés des notions des modules joués), débrief vide.
8. `controle`, code puis `design.fact_check` (si activée) : `section_errors(spec)` (`SimSpec`, `check_placement`,
   `autopilot_check` jouable), puis un appel par texte conçu, avec sa notion (libellé, description du pack) ou son
   passage, sortie `{affirme_autre_chose: bool}`. Section fautive : une réparation si le temps reste, sinon repli.

- Textes : schémas à liste blanche `^[TEXT_CHARS]{a,b}$` (annexe 0008 §3.1) : `name` 2-30, `backstory` 20-160,
  `title` 10-80, `context` 20-700, objectif 10-140, `question` 15-200. Aucun chiffre possible.
- Plafonds : 60 s par étape (`asyncio.wait_for`), 600 s par job ; au-delà, les étapes IA restantes passent en repli
  (les étapes de code tournent toujours) et le job réussit (dette annexe 0010 §12, « borne de 600 s », réglée ici).
- Budgets de jetons : `max_input_tokens + num_predict <= num_ctx` (6144), testé comme `test_design.py` ; `$excerpts`
  700 jetons au plus (passages entiers, « [id] titre, passage n : texte »). Cache par tâche et graine : une reprise
  retrouve les étapes faites.
- Modèle : `small` partout. Une tâche passe sur `main` (7b) seulement si son éval échoue avec le 3b après deux tours
  de prompt (décision U4, §10) ; alors backend-api code le 409 « séance en cours » (annexe 0008 §6) dans T9.

### Données ajoutées à `spec.py` (facultatives ; moteur-jeu, étape 1 du plan T9)

- `TrainerExcerpt.page: int | None = None` (1 au moins) : recopiée du passage, comparée par `excerpt_errors`,
  affichée « page n ». Corrige « les citations n'indiquent pas la page ».
- `Design.cast: list[CastAgent] = []` (8 au plus), sortie de l'étape 6. `SimSpec` : « personnage inconnu : x »
  (pas dans `spec.agents`), « personnage en double : x », « caractère inconnu : x » (pas dans `pack["personalities"]`),
  « personnage x : différent de spec.agents » (nom, `personality.id` ou `backstory` non recopiés) ; `name` et
  `backstory` entrent dans `_text_errors`.
- `DesignOrigin.stages_ms: dict[DesignStage, int] = {}`.
- `FactorySection` gagne `"monde"` ; `FACTORY_SECTIONS["monde"] = frozenset({"buildings", "world_plan", "ambiance"})`.
- `Design` : présent pour tout jeu sorti d'un job de conception, sections en repli comprises (docstring à corriger) ;
  `fixed` = `keep` sans les joueurs ; `unmet` = celui de l'étape 2 ; `meta.title` = titre de l'étape 7 s'il existe.

### Passages du formateur (part T9 de la décision U1)

- Le worker lit les documents liés (`game_documents`) ; s'il y en a, `llm.embed_query` du brief (tâche `rag.embed`)
  puis `search_excerpts(document_ids=liés, k=4)` : passages **validés** seulement. Ils n'entrent que dans les prompts
  de `design.domain` et `design.journey` (test (d) du §5 bis).
- `spec.trainer_excerpts` = les passages cités par un objectif, avec `validated: true` et `page` ; la publication
  relit la base (§5 bis, inchangé). Une régénération refait la recherche sur les mêmes documents.

### Régénération et `update_params`

- `entreprise`, `objectifs` : étapes 2 (`keep` = params hors section), 3, 5 ; `world_plan` gardé s'il passe encore,
  sinon monde en repli ; personnages et parcours par `carry_over`.
- `personnages` : étapes 2, 3, 5, 6 ; parcours par `carry_over`.
- `monde` : étapes 4 (`note`, `current` = valeurs actuelles de la section) et 5 ; personnages et parcours par
  `carry_over`.

Repli d'une régénération : la spec ne change pas (comme aujourd'hui). `carry_over(old, new, pack) -> (spec,
warnings)`, pure : recopie `design` (cast réappliqué aux PNJ encore présents ; objectifs gardés si `SimSpec` les
accepte, sinon `default_objectives` et `journey: repli`), les `trainer_excerpts` encore cités et le titre conçu ;
avertissements ajoutés à `design.origin.warnings` (30 au plus). Appelée par `regenerate_section` et par
`PUT /games/{id}/params` : corrige « `update_params` perd les passages cités ».

### Kafka (docs/kafka.md : pipeline-kafka)

- `generation.requested` : + `packs: list[str]` (régénération : le pack du jeu).
- `generation.progress` : `stage` dans `DesignStage`, dans l'ordre des étapes jouées ; `progress` : domaine 10,
  concept 20, simulation 35, monde 45, placement 55, personnages 65, parcours 75, controle 90 ; `attempt` = appel de
  l'étape (1 à 3 ; 1 pour une étape de code). `checks` disparaît.
- `generation.completed` : + `pack`, `sections` ; `fallback` garde son sens (`sections["concept"] == "repli"`).
- `generation.failed` : inchangé ; seulement sur exception imprévue (plafond et repli ne sont pas des échecs).

`generation_jobs.stage` garde `brief` (prise du job) et `done`. `usage.design` (`GET /games/{id}/job`) gagne `pack`,
`sections`, `stages_ms`, `warnings`.

### REST (backend-api ; droits inchangés : Staff, joueur 403, jeu d'un autre formateur 404)

- `POST /games/designs` : 422 « La conception par l'IA concerne les packs du moteur factory » (au lieu de « usine
  seulement ») ; `packs` = `[pack]` si `domain` est donné, sinon `pack` puis chaque autre pack `engine: factory` que
  `_uncovered(p, actor, force)` accepte (formateur : la finance n'y est qu'après D3 ; admin : avec `force`). Dans
  `job.request` et la commande. Le worker met `business_games.domain_slug` à jour si l'étape 1 change de pack.
- `POST /games/{id}/design/regenerate`, `section: "monde"` : 422 « Ce pack n'a qu'un bâtiment » si
  `limits.buildings` manque ou vaut 1 au plus.
- `PUT /games/{id}/params` : `carry_over` (ci-dessus).

### Godot (godot-dev)

- Étapes affichées : `DESIGN_STAGES` (`main/home_screen.gd` l. 17) et `STAGES` (`draft/draft_screen.gd` l. 12) =
  `brief`, les 8 de `DesignStage`, `done`, en français ; une étape non jouée est sautée.
- Formulaire de conception (`_design_start`, l. 458) : « Domaine » = « Choisi par l'IA d'après votre demande »
  (défaut) ou un pack disponible de `/games/options` (envoie `pack` et `domain`).
- Brouillon : carte « Monde » (bâtiments, départements logés, ambiance ; « Régénérer », section `monde`) ; carte
  « Parcours » (titre, contexte, objectifs avec notions et passages cités) ; les personnages montrent `design.cast`.
- Joueur : contexte et objectifs sous la présentation (`lobby/lobby_screen.gd` l. 103) ; « page n » dans la citation
  (`common/game_text.gd` l. 573-578 et débrief).

### Série V et série FC (ia-runtime ; vrai modèle, Godot fermé, modèle chargé avant le premier cas)

- `ai/evals/game.design.jsonl` : 12 cas supply chain contrastés (bâtiments, produits, clients, fournisseurs,
  distances, 3 à 6 joueurs), 4 cas finance d'entreprise, `packs: [usine, finance_entreprise]`, domaine non imposé ;
  4 cas VD avec passages de fixture (2 pertinents, 2 hors sujet). Outil `gmix.tools.eval_design_variety [--only]`,
  4 cas par commande au plus (moins de 10 min), rapport dans `ai/evals/results/design-variete-<date>/`.
- `structure_fingerprint(spec)` : 12 premiers caractères hexadécimaux du SHA-256 du JSON trié de
  `{buildings: [[archetype, départements triés]] de world_plan, sinon [["reference", buildings or 1]], products,
  lines, suppliers, clients (nombres), network (paires triées), roles: ids triés du plan de rôles du plus grand
  players <= players_max (sinon spec.roles)}`.
- Critères, tous exigés : 8 empreintes distinctes au moins sur les 12 ; pack `finance_entreprise` 4 fois sur 4 et
  `usine` 12 fois sur 12 ; durée médiane sous 180 s et maximum sous 600 s sur les 16 ; chaque spec valide et
  `check_placement` vide ; repli de chaque étape IA 2 fois sur 16 au plus (là où elle est appelée) ; VD : 3 bons
  cas sur 4 au moins (pertinent cité, hors sujet non cité).
- Série FC, `ai/evals/design.fact_check.jsonl` : 20 textes (10 fidèles à leur notion ou passage, 10 qui affirment
  autre chose). `design.fact_check` est activée si elle en détecte 8 sur 10 au moins avec 1 faux positif au plus.

### Exemples (étape 1 du plan T9 : `backend/tests/test_t9_contract.py`, moteur-jeu)

1. Spec usine de `generate(default_params("usine"))` + `design` (2 objectifs sur des notions des modules joués,
   2 questions, `journey: ia`) + `cast` d'un PNJ recopié dans `spec.agents` -> valide ; `model_dump` puis relecture
   sans clé perdue.
2. Mutations de 1 : `agent_id` inconnu, deux fois le même PNJ, `personality` « xx », nom « Agent sept » mais
   `spec.agents` non recopié, `name` « Agent 7 » -> les 5 messages ci-dessus.
3. `TrainerExcerpt(page=0)` -> erreur ; `page=None` et `page=3` valides.
4. `RegenerateRequest(section="monde")` valide ; `FACTORY_SECTIONS["monde"]` exact.
5. `DesignOrigin(stages_ms={"monde": 1200})` valide ; `{"inconnu": 1}` -> erreur.
6. `design` avec toutes les sections en `repli`, `debrief` vide -> valide.
7. `generate` à chaque borne de `limits` (min, max, défaut de chaque clé, puis toutes au max) pour `usine` et
   `finance_entreprise` -> `SimSpec` relit la spec sans clé perdue ni exception (comme §7.10).
8. Spec existante sans `cast`, `stages_ms` ni `page` (fixtures de `godot/scenes/tools/fixtures/`) -> valide.

## 6. Kafka

Conception en T9 : le §5 ter fait foi (payloads `generation.*`).
Aucun topic nouveau. `generation.progress.stage` prend une valeur de `spec.DesignStage` : `domaine`, `concept`,
`simulation`, `monde`, `placement`, `personnages`, `parcours`, `controle` (le worker v0 émet `concept`, `simulation`,
`checks` ; `checks` devient `controle` en T9). Documents (T8), sur les topics déjà déclarés, groupe `worker-rag`,
clé `correlation_id = document_id`, traitement idempotent (§5 bis : un document qui n'est plus `pending` est ignoré) :

| Type | Topic | Émetteur -> destinataire | Payload |
|---|---|---|---|
| `document.requested` | gmix.rag.commands | API -> worker `rag` (nouveau, `worker.ps1 rag`) | document_id, owner_id, object_key, media_type, sha256 |
| `document.indexed` | gmix.rag.events | worker ; journal (statut lu par `GET /documents/{doc}`) | document_id, excerpts, chars |
| `document.failed` | gmix.rag.events | idem | document_id, error |
| `document.uploaded`, `document.deleted`, `excerpt.validated` | gmix.audit | API | ids, rôle de l'auteur |

## 7. Tests à écrire en T2 (qa-reviewer, `backend/tests/test_spec_0013.py`)

1. Non-régression : chaque pack de `ai/packs/` et l'atelier, `generate(default_params(pack))` puis
   `SimSpec.model_validate` passe ; `world.buildings == []`, `finance is None`, `trainer_excerpts == []`.
2. `GameParams` : `suppliers=5` sur usine -> erreur « non réglable » ; `ambiance="xx"` -> « ambiance inconnue » ;
   `world_plan=[{archetype: "xx", ...}]` -> « archétype inconnu » ; départements répétés -> « un seul bâtiment ».
3. `DesignRequest` : `fixed={"buildings": 2}` sur usine -> ValueError (pack sans `limits.buildings`) ;
   `domain="finance-entreprise"` avec `pack="usine"` -> « n'appartient pas » ; `domain="supply-chain"` -> valide ;
   `document_ids` en double -> erreur ; 6 documents -> erreur.
4. Campus (spec usine générée, pack patché par monkeypatch de `load_pack` avec un archétype, une ambiance) : un
   bâtiment, une pièce logeant tous les départements intérieurs, `room_id` posés, `template="campus"` -> valide ;
   puis une mutation chacune -> message attendu : `template="usine"` (« hors d'un world.template ») ; bâtiment sans
   pièce (« pur décor ») ; département non logé (« dans aucune pièce ») ; `room_id` absent (« room_id None au lieu
   de ») ; pièce hors du bâtiment ; `kind` non permis ; `style` inconnu ; `rooms` sans `buildings`.
5. `Room` id `b5.atelier` et `Building` id `x1` -> ValidationError ; `TrainerExcerpt` id `autre#1` ou `<uuid>#0` ->
   erreur.
6. Passages : spec avec `design` (fixture existante), un passage cité par un objectif -> valide ; passage non cité
   -> « cité par aucun objectif » ; `excerpt_ids` inconnu -> « absent de trainer_excerpts » ; `validated=False` reste
   valide (brouillon).
7. Finance : spec usine + `finance` minimal (`customer_terms_days=30`, `supplier_terms_days=45`, `overdraft_limit`,
   `discount_rate_year`) -> valide ; critère `dso` permis avec finance, refusé sans ; `investments.machine_id` inconnu,
   `effects={"vitesse": 1.1}` et `{"mtbf_h": 0}` -> erreurs ; `finance` sur l'atelier -> « moteur factory requis » ;
   module avec action `investir` sans `finance` -> « module finance absent » ; `customer_terms_days=61` -> erreur.
8. Usine variée : `bom` avec `product_id` sur 2 produits et 2 lignes -> valide ; produit sans ligne ou sans
   nomenclature -> erreur ; sans `product_id`, le test existant « différent de celui de l'usine » reste vert ;
   `clients` en double ou produit inconnu -> erreur ; `walk_m_per_min` seul -> « se renseignent ensemble ».
9. `test_spec_contract.py` existant inchangé et vert (dont la mutation `template="atelier"`).
10. T4b (étape 1 du plan, moteur-jeu) : `generate` à chaque borne de `limits` (min, max et défaut de chaque clé, puis
    toutes au max) -> `SimSpec` relit la spec sans clé perdue ni exception ; `GameParams(products=3, clients=2)` ->
    « au moins un par produit » ; `products=3` sans `clients` -> 3 clients ; atelier à 4 produits -> valide ;
    2 articles sans `product_id` -> « une seule matière » ; `c1` pour p1 et p2 -> « partagée » ;
    `Client.pickup_window_min` hors de la journée -> « créneau d'enlèvement », « 480 » ; produit sans client ->
    « produit p2 sans client » ; `units_per_pallet=0` -> erreur ; `initial_orders` (forme `InitialOrder` :
    `{offer_id, pallets, arrival_day}`) sur une offre inconnue -> « o99 », ou seconde commande de `c1` -> « c1 ».

## 8. Plan d'exécution

| # | Étape | Agent | Fichiers | Critère de fin | Parallèle |
|---|---|---|---|---|---|
| 1 | Tests du §7 | qa-reviewer | backend/tests/test_spec_0013.py | `test.ps1 -Fast` vert | fin de T2 |
| 2 | T3 : docs (renvoi à cette annexe, §4.2 de l'ADR) | documentaliste | docs/ hors ADR | références à jour | avec 3, 4, 5 |
| 3 | T4 : bornes, secteurs, types de machine, variantes | game-designer | ai/packs/usine.yaml | `limits` du §1, provenance | avec 4 |
| 4 | T4 : `generate` (§1, §3), placeur à graine | moteur-jeu | game/generation.py, game/layout.py, tests | §7 vert, 8 empreintes sur 12 graines | avec 3 |
| 5 | D1 : corpus finance | rag-knowledge, game-designer | knowledge/finance-entreprise/ | §4.1 sourcé et daté | avec 3, 4 |
| 6 | T5 : archétypes, zonage, `place_campus`, `travel_min`, Godot campus | game-designer, assets-3d, moteur-jeu, godot-dev | §2 bis (plan détaillé) | ADR 0013 T5 | après 4 |
| 6 bis | T7 : rôles répartis | 5 agents (§3 ter) | §3 ter | matrice testée, `-Flow` à 6 | après T4b |
| 7 | T8 : routes, worker `rag`, passages, publication | backend-api, pipeline-kafka, rag-knowledge, godot-dev | §5 bis (plan détaillé) | droits des 3 rôles testés | après 6 |
| 8 | D2 : pack et module finance (§4, plan au §4 bis) | game-designer puis moteur-jeu | ai/packs/finance_entreprise.yaml, game/factory_game.py, game/finance.py | un test par action, VAN du §4.4 | avec 7 |
| 9 | T9 à T11 : équipe de conception, audit D3, dette, Première version | §10 | §5 ter | §10 | après 7, 8 |
| 10 | Relecture | qa-reviewer | - | `test.ps1 -Integration`, `-Flow` | toujours en dernier |

## 9. Points ouverts

- Base des jours, assiette et taux des prêts : tranchés en D1 (`docs/audits/finance-entreprise-conventions.md`).
  Jours calendaires (7 par semaine) comme L441-10 ; la BdF compte 360 jours (DSO 1,4 % plus court, dit au débrief).
  Tout hors taxe : sans TVA, le ratio HT/HT égale le ratio TTC/TTC de la BdF. Taux proportionnel `rate_year / 52`,
  convention du TEG des crédits professionnels (Code de la consommation, R314-2) ; `rate_year` est un taux nominal,
  converti depuis le taux actuariel BdF dans le pack.
- Même `discount_rate` côté clients et fournisseurs : simplification, à séparer en D2 si les sources divergent.
- `Factory.lot_size`, `pf_min` et `pf_max` restent communs à tous les produits en T4 ; un réglage par produit serait un
  ajout facultatif (règle commune). T4b : calcul des seuils communs au complément 5 du §3 bis.

## 10. Plan d'exécution de T9, D3, T10 et T11 (07/12, architecte ; lignes relevées sur f2c215b)

Règles : référence mesurée avant de toucher au code ; aucun `.py` modifié pendant un `-Flow` ; série V seule sur le
GPU (ni ingestion, ni `-Flow`) ; une étape tient en une session au plus. Total : environ 7 sessions (T9 3,5 ; D3 1,5
plus la signature ; T10 1,5, dont une part faite pendant T9 ; T11 0,5).

### T9 (3,5 sessions, contrat au §5 ter)

0. qa-reviewer, en premier, aucun fichier : référence. `test.ps1 -Integration` (nombre de tests), `godot.ps1 -Flow
   -NoLlm -Design`, `-Flow -Design` (durée de la conception relevée), `-Flow -NoLlm -Pack usine -Buildings 3`,
   `-Flow -NoLlm -Pack finance_entreprise`. Livrable : les nombres. Fini avant 1.
1. moteur-jeu, après 0 : `game/spec.py` (`TrainerExcerpt` à `Design` l. 1094-1166, sections l. 1195-1205,
   `_text_errors` l. 1665, `_design_errors` l. 1677) et `backend/tests/test_t9_contract.py` (exemples 1 à 8 du
   §5 ter). Vérification : `test.ps1 -Fast`. 0,5 session.
2. En parallèle après 1 (fichiers disjoints) :
   a. moteur-jeu : `game/design_pipeline.py` (nouveau), `backend/tests/test_design_pipeline.py` : schémas,
      complétions, replis, `carry_over` (garde passages cités, cast et objectifs), `structure_fingerprint` (stable sur
      une spec ; distincte pour deux plans de bâtiments). Vérification : `test.ps1 -Fast`. 1 session.
   b. ia-runtime : `ai/prompts/design.domain.md`, `design.world.md`, `design.cast.md`, `design.journey.md`,
      `design.fact_check.md`, `factory.design.md` v6 (v5 dans `history/`) ; `ai/models.yaml` l. 122-162 (5 tâches
      ajoutées, `game.design.*` retirées) ; `ai/evals/game.design.jsonl`, `ai/evals/design.fact_check.jsonl`.
      Vérification : `test.ps1 -Fast`. 0,5 session.
   c. godot-dev : `main/home_screen.gd` (l. 17, l. 458), `draft/draft_screen.gd` (l. 12, cartes l. 75-93),
      `lobby/lobby_screen.gd` (l. 103), `common/game_text.gd` (l. 537, l. 573-578), `tools/ui_tour/ui_tour.gd`, une
      fixture de spec avec `design` dans `tools/fixtures/` ; codé sur le contrat. Vérification : `godot.ps1 -Check`,
      puis `-Tour`. 1 session.
   d. backend-api : `api/routes/games.py` (`create_design` l. 242-294, `update_params` l. 445-462, `regenerate_design`
      l. 485, `getattr` de la l. 386 retiré, dette 0010) ; `backend/tests/test_design_api_t9.py` (3 rôles avec
      `monde`, `packs` du formateur et de l'admin, `update_params` qui garde passages, cast, objectifs). `carry_over`
      attend 2a. Vérification : `test.ps1 -Fast`. 0,5 session.
3. ia-runtime, après 2a et 2b : `backend/gmix/llm/design_team.py` (nouveau), `backend/tests/test_design_team.py`
   (faux `llm` : repli de chaque étape, plafond de 600 s, injection, passages seulement dans `design.domain` et
   `design.journey`, `max_input_tokens + num_predict <= 6144` par tâche). Vérification : `test.ps1 -Fast`.
   1 session ; en parallèle de 2c et 2d.
4. pipeline-kafka, après 3 et 2d : `workers/generation.py` (`_usage` l. 49, `_keep` l. 57-69, `process` l. 72-148),
   tests du worker, `docs/kafka.md` l. 35-44. Vérification : `test.ps1 -Integration`. 0,5 session.
5. ia-runtime, après 4, vrai modèle : `backend/gmix/tools/eval_design_variety.py` (nouveau) ; séries V et FC (4 cas
   par commande au plus, au premier plan) ; rapports `ai/evals/results/design-variete-<date>/` ; activation ou non de
   `design.fact_check` ; les 10 briefs de l'audit T0 rejoués par `run_design` (`eval_audit_games`, sorties
   `ai/evals/results/audit-<date>-t9/`) pour D3. Vérification : critères de la série V dans le rapport, puis
   `test.ps1 -Fast`. Échec : deux tours de prompt, puis U4. 1 session.
6. godot-dev, après 4, 2c et 5 : `tools/flow_test/flow_test.gd`, parcours D : étapes dans l'ordre, `design`
   présent ; D.6 (l. 960-1030) : passage validé avant la conception ; avec le modèle, passage cité par un objectif ;
   en `-NoLlm`, spec écrite à la main dont le module est choisi par ses notions (plus de `modules[0]` supposé
   `pilotage`) ; régénération `monde` ; `PUT /params` garde les passages. Vérification : `godot.ps1 -Flow -Design`
   et `-Flow -NoLlm -Design`. 0,5 session.
7. documentaliste, avec 6 : `docs/architecture.md`, `docs/ai-runtime.md`, `docs/game-design.md`,
   `docs/cahier-des-attentes.md` (EX-39, EX-41), `docs/blocages.md` (restes de T8 réglés), `docs/equipe/reprise.md`.
   Vérification : Grep « cible ADR 0013, T9 » sans occurrence pour ce qui est livré.
8. qa-reviewer, en dernier : `test.ps1 -Integration`, `godot.ps1 -Flow -Design`, `-Flow -NoLlm`, `-Flow -NoLlm -Pack
   usine -Buildings 3`, `-Flow -NoLlm -Pack finance_entreprise`, `-Tour`, `smoke.ps1` ; écarts à la référence de 0
   expliqués. Puis devops : commit et push.

### D3 (1,5 session, après T9)

1. game-designer : L441-10 et D441-5 relus sur Légifrance (date de lecture) ; DSO, DPO (Banque de France) et taux
   (Webstat) datés ; VAN recalculée à la main sur un jeu (écart de 0,01 € au plus avec `gmix.game.finance`) ;
   protocole `docs/audits/protocole-jeux-ia.md` sur les 4 jeux finance de la série V et les 10 jeux rejoués (dont
   les 7 « respect de la demande à améliorer ») ; valeurs de T4, T5, T7 ; `pf_min` par produit et plafond PF (reportés
   de T4b) : corriger ou garder `calibre`, par écrit. Fichiers : `docs/audits/liste-a-signer.md`,
   `docs/audits/jeux-ia/*-d3.md`, `ai/packs/*.yaml` si une valeur change. Vérification : `eval_audit_games`
   (contrôles automatiques, 0 échec), `test.ps1 -Fast`. 1 session.
2. moteur-jeu, avec 1 : mesures demandées (calibrage finance, graines 5 à 8, pilote contre passif) et corrections
   testées. Vérification : `test.ps1 -Fast`.
3. Utilisateur : signe la liste, ou renvoie des points (retour en 1).
4. game-designer, après 3 : `ai/domains.yaml`, `finance-entreprise` en `audit: signe`. Vérification :
   `test.ps1 -Fast`.
5. qa-reviewer : `test.ps1 -Integration`, `-Flow -NoLlm -Pack finance_entreprise`, `GET /games/options` d'un
   formateur qui liste `finance_entreprise`.

### T10 (1,5 session ; a à d pendant T9, sur des fichiers disjoints)

- a. rag-knowledge, hors de T9.5 : couverture `trs_oee` (`knowledge/supply-chain/`, `ingest.ps1 -Domain
  supply-chain`) ; vérification : couverture au-dessus de 34/37.
- b. game-designer, fini avant T9.5 (le pack entre dans les prompts mesurés) : `ai/packs/usine.yaml`
  (`breakdown.level`, notes périmées, note l. 484 après c), notion `rupture_de_stock` (`ai/simulation.yaml`), texte
  du critère D17. Vérification : `test.ps1 -Fast`.
- c. moteur-jeu, après T9.2a, fini avant T9.6 : `game/engine.py` (`common_alerts` l. 481 lit le gabarit du pack ;
  `occupied_roles` l. 135 retiré après d), `game/factory_game.py` (`_alerts`), `game/spec.py` (`_check_pack` :
  alertes et critères ; `_check_world_keys` l. 1967 sans `network`), critère D17 ; référence `-Flow -NoLlm -Pack
  usine` prise avant. Vérification : `test.ps1 -Fast`.
- d. backend-api, dès T9.0 : `api/routes/lobbies.py`, passage d'`occupied_roles` retiré. Vérification :
  `test.ps1 -Fast`.

Après T9 et D3 :

1. ia-runtime : D8 (coïncidences du contrôle C1) dans `gmix/tools/eval_audit_games.py`. Vérification : C1 rejoué
   sur `audit-<date>-t9`, 0 faux échec. En parallèle de 2.
2. godot-dev : champs « Clients » et « Bâtiments » (`main/home_screen.gd`, `fixed`, bornes de `/games/options`) ;
   seuil OTIF lu dans `spec.targets.otif` (`common/game_text.gd`) ; pastilles de cible de `net_cash`, `dso`,
   `finance_cost` au bandeau. Vérification : `godot.ps1 -Check`, `-Flow -NoLlm`, `-Flow -NoLlm -Pack
   finance_entreprise`.
3. godot-dev, après 2 : passe finale `-Tour` aux 4 tailles, corrigée jusqu'à 0 défaut (EX-34).
4. rag-knowledge, si U5 = oui : purge des 10 versions archivées et des 7 objets orphelins, `POSTGRES_DB` vérifiée
   avant (règle du 30/11). Vérification : liste du bucket relue.
5. architecte, avec 3 : annexe 0010 §12, chaque point « À corriger » marqué fait. Documentaliste, après 3 : README,
   cahier (EX-34, EX-39 à EX-42), blocages, reprise ; CLAUDE.md du parent soumis à l'utilisateur.
6. qa-reviewer, en dernier : `test.ps1 -Integration`, toutes les variantes `-Flow` de T9.8, `-Tour`, `smoke.ps1`,
   `godot.ps1 -Export`.

### T11 (0,5 session)

1. devops : `godot.ps1 -Export` (`build/windows/G-mix.exe`), `test.ps1 -Fast`, commit, étiquette (U6), push de
   `contribution_Romain`. Vérification : `git status` propre ; `git ls-remote origin` égal au HEAD local et à
   l'étiquette ; l'exe existe.
2. qa-reviewer : `smoke.ps1` sur le HEAD poussé, `godot.ps1 -Check`. L'essai de l'exe en salle reste celui de la
   répétition LAN (`docs/repetition-lan.md`).

### Décisions de l'utilisateur

- U4, « 3b partout » (ADR §6.6) : confirmer que le 7b n'est choisi qu'à l'éval, tâche par tâche, jamais en cours de
  job, avec le 409 pendant une séance. Recommandé : confirmer.
- U5, stockage : supprimer les 10 anciennes versions de fiches et les 7 objets orphelins de `formateur/` (aucune route
  ne les lit). Recommandé : oui, en T10.
- U6, Première version : étiquette annotée `v1.0.0` sur `contribution_Romain`, poussée, sans demande de fusion vers
  une autre branche. Recommandé : oui.
