# MODULIA Industries : intégration du scénario pilote

Source : `MODULIA_Scenario_Demo_V02 (1).pdf` (V0.1, pages 1 à 8 ; annexe d'intégration V0.2, pages 9 à 12).
État au 08/12/2026, branche `contribution_amine_2_base_sur_romain`, non commité.

Chaque partie sépare :

- **Constat** : ce qui existe dans le dépôt, vérifié dans le code ou par un test.
- **Proposition** : ce que l'on fait ou propose côté technique.
- **Arbitrage pédagogique** : décision qui revient à l'équipe pédagogique. Le code applique aujourd'hui la règle du PDF ou, à défaut, l'option indiquée.

## 0. Constats sur le dépôt

| # | Constat | Où |
|---|---|---|
| C1 | Le moteur joue des **semaines simulées** (usine minute par minute, aléas à graine). MODULIA est **un mois, quatre décisions, sans hasard**. Aucun moteur ne jouait des décisions séquentielles verrouillées. | `gmix/game/engine.py`, `factory_game.py` |
| C2 | L'état de partie a **une seule source de vérité** (`lobbies.state`), modifiée sous verrou de ligne par `POST /lobbies/{id}/actions`, puis diffusée à tout le lobby. | `api/routes/lobbies.py` |
| C3 | La **spec entière est envoyée au client** (« une simulation n'a pas de réponse cachée »). Un corrigé rangé dans la spec serait donc visible. | `lobbies._view` |
| C4 | La tablette existe : rail d'onglets, panneaux, **SurExel** (tableur à formules SOMME, MOYENNE, MIN, MAX, SI), carte du monde, recherche. La feuille SurExel est **locale au client** : elle survit à la fermeture de la tablette, pas à celle du jeu. | `godot/scenes/tablet/` |
| C5 | La **carte du monde n'est pas géographique** : elle dessine `spec.world.sites` à l'échelle de la zone de l'usine. Elle ne place pas de longitudes et latitudes. | `tablet/world_map.gd` |
| C6 | Il n'y a **aucun objet papier cliquable** dans le monde 3D. Les objets cliquables sont les postes (formulaires d'action) et les agents (dialogue IA). | `world/world.gd` |
| C7 | Le débrief existe (`GET /lobbies/{id}/debrief`), avec des verdicts par critère, des courbes et le journal des décisions (`state.log`). Il n'a pas de barème sur 100. | `engine.debrief` |
| C8 | Le formateur crée les jeux par la conception IA ou par import. Il n'a **aucun écran pour choisir un scénario**. | `api/routes/games.py`, `home_screen.gd` |
| C9 | Le monde 3D est celui de l'usine générique (palettes, lignes m1 à m4), pas celui d'une usine de bureaux en kit. | `ai/packs/usine.yaml` |

## 1. Matrice objectifs / missions / décisions / preuves

| Objectif pédagogique | Mission | Décision (verrouillée) | Calcul attendu de l'étudiant | Preuve collectée par le jeu | Évaluation |
|---|---|---|---|---|---|
| O1 Implanter un entrepôt sous contrainte de capacité au moindre coût | A, bureau logistique | A1 à A4 | Flux total (1 750 palettes), barycentre pondéré, loyer + transport | `state.scenario.choices.A`, entrée `decision` du journal (auteur, heure de jeu), coût réseau et capacité affichés | Note A (barème fixe) |
| O2 Calculer des besoins nets et choisir un fournisseur sur plusieurs critères | B, magasin et achats | B1 à B4 | Besoins bruts et nets, coût des devis, filtre délai ≤ 5 j et fiabilité ≥ 95 % | Choix B, devis, perte de capacité (400 bureaux par jour de retard) | Note B |
| O3 Dimensionner la capacité (TRS) et arbitrer la maintenance | C, production et maintenance | C1 à C4 | Capacité = heures × cadence × TRS (arrondi inférieur), moins la perte B | Capacité, production, déficit, surcoût | Note C |
| O4 Arbitrer service (OTIF) et coût de transport | D, expédition | D1 à D4 | Commandes complètes = production ÷ 175 ; OTIF = min(complètes, à temps) | Commandes complètes, OTIF, surcoût | Note D et pénalité de 5 points si OTIF < 95 % |
| O5 Voir les dépendances entre décisions (B → C → D) | Bilan | aucune | Expliquer l'écart entre OTIF promis et OTIF réel | Commentaires contextuels du bilan (renfort C4 après B2 ou B4, OTIF plafonné par la production) | Non noté (V0.1) |

Les calculs écrits dans SurExel ne sont ni collectés ni notés (V0.1, page 7). La preuve d'un raisonnement reste orale ou au débrief.

## 2. Scénario pilote et écarts MODULIA / moteur

### Proposition retenue (réalisée)

Le scénario est **superposé** à une partie de l'usine existante :

- même lobby, même monde 3D, même tablette ;
- mais un **module de règles séparé**, `gmix/game/scenario.py`, déterministe ;
- avec ses données dans `ai/scenarios/modulia.yaml`.

Ce choix réutilise l'état partagé, les routes, la diffusion, le journal et le débrief, sans toucher au moteur hebdomadaire. Le corrigé (`note`, `comment`) reste sur le serveur et n'apparaît dans la vue publique qu'au bilan (constat C3).

### Écarts

| Exigence MODULIA | Moteur existant | Traitement |
|---|---|---|
| Quatre choix séquentiels, verrouillés, une seule transition | Actions libres, rejouables chaque semaine | Fait : `choisir` (modifiable), `valider` (verrouille), refus d'une double validation, d'une validation sans choix ou hors étape |
| Calculs déterministes centralisés (PDF p. 8) | TRS, OTIF et coûts simulés avec aléas | Fait : formules écrites une seule fois (`scenario.outcome`), TRS en pourcentage entier pour un arrondi inférieur exact |
| Corrigé caché jusqu'au bilan | Spec et état publics | Fait : corrigé hors spec ; test qui échoue si `note` ou `comment` apparaît avant le bilan |
| Rejouer efface tout | Aucune remise à zéro de partie | Fait : action `rejouer` (état, résultats, marqueur). Les cellules SurExel restent locales et sont vidées par l'étudiant (« Vider la feuille ») |
| Carte et marqueur d'entrepôt | Carte non géographique (C5) | Remplacement temporaire : le site choisi s'affiche en texte (nom, longitude, latitude) dans l'en-tête de la mission. Carte de France : P1 |
| Documents papier cliquables | Aucun (C6) | Remplacement temporaire : documents en tableaux dans l'onglet « Mission » de la tablette. Ce n'est pas une fonctionnalité native |
| Tableur prérempli des données brutes | SurExel vide ou KPI par bloc | Fait : bouton « Copier les données dans SurExel » (données brutes de l'étape, aucune solution). Feuille passée de 12 à 20 lignes |
| Aucun hasard, aucune IA en partie | Aléas hebdomadaires ; PNJ dialoguant par IA | Partiel : le scénario n'en utilise pas, mais la boucle hebdomadaire de l'usine et les PNJ restent actifs dans le même lobby (voir arbitrage P1) |
| Score sur 100 et performance séparées | Verdicts par critère | Fait : `bilan` (note, pénalité, décisions, référence, commentaire) séparé de la « Performance opérationnelle » ; recopié dans `GET /debrief` → `scenario` |
| Usine de bureaux en kit, départements de la page 5 | Usine générique (C9) | Non traité : le monde reste celui du pack `usine`. P1 : pack ou thème « bureaux en kit » (libellés de départements, produit) |
| Création par le formateur | Pas d'écran (C8) | Remplacement : `python -m gmix.tools.create_scenario_game --username <formateur>`. P1 : choix du scénario dans « Nouveau jeu » |

### Arbitrages pédagogiques

1. **Barème fixe ou conditionnel.** Le code applique le barème fixe V0.1. Après B2, C4 produit 17 072 bureaux et reçoit 20 points contre 25 pour C2, qui en produit moins. Le bilan l'explique, sans changer la note (V0.2, page 11).
2. **Boucle hebdomadaire pendant le scénario.** Aujourd'hui, le bandeau de la tablette affiche « Semaine x sur y » et les KPI de l'usine simulée, sans lien avec MODULIA. Il faut choisir entre les masquer en mode scénario (proposé) ou les garder comme décor.
3. **Qui décide en équipe.** Aujourd'hui, tout membre du lobby choisit et valide pour l'équipe. On pourrait plutôt attribuer une étape par rôle (A logisticien, B acheteur, C responsable de production, D responsable transport).
4. **Qui peut rejouer.** Aujourd'hui, l'étudiant peut rejouer au bilan, et le formateur à tout moment.
5. **Résultats révélés après validation.** Après B, le jeu montre les achats hors plateaux (225 500 €). Ce nombre est aussi un résultat de calcul de l'étape B. Faut-il le garder ou le masquer jusqu'au bilan ?
6. **Coordonnées des sites A1 à A4.** Le PDF ne les donne pas. Le code utilise celles des villes réelles (Bourges 2,3987 ; 47,0810, etc.). Elles ne servent qu'au marqueur, pas à la note. À valider.
7. **A4 hors contrainte.** A4 reste jouable, sans effet sur la production ni sur le coût. Il reçoit seulement 5 points et un avertissement « Capacité minimale non respectée » (PDF, page 6).

## 3. Parcours et maquettes fonctionnelles

### Joueur

```
Monde 3D ─ T (tablette) ─► onglet « Mission » (premier onglet quand la partie a un scénario)
 Accueil : mission, note de direction ─ [Démarrer la mission A]
 Étape X : mission, lieu, documents (tableaux bruts)
          [Copier les données dans SurExel] ─► Outils de base › SurExel (calculs libres, gardés)
          options X1 … X4 (bouton surligné = choix en attente, modifiable)
          [Valider la décision X (définitif)]   ← grisé tant qu'aucun choix
          « Conséquences de vos décisions validées » (coûts, perte, capacité, production, OTIF…)
 Bilan : note /100, pénalité, 4 décisions (points, référence, commentaire),
         commentaires contextuels, performance opérationnelle, corrigé des calculs
         [Rejouer avec une autre stratégie]
```

```
┌ Tablette ─────────────────────────────────────────────────────────────┐
│ ● Mission        │ MODULIA Industries — scénario pilote                │
│   Indicateurs    │ Décisions validées : 1 / 4 · ✓A ●B ○C ○D           │
│   Tableau de bord│ Entrepôt choisi : Bourges (2,3987° E ; 47,081° N)  │
│   …départements  │ Partie B — Sécuriser les approvisionnements        │
│   Outils de base │ TAB-B (nomenclature)  DOC-B1 (4 devis)             │
│                  │ [Copier dans SurExel]                              │
│                  │ [B1] [B2] [B3●] [B4]   [Valider la décision B]     │
│                  │ Conséquences : coût réseau 40 000 € · capacité …   │
└───────────────────────────────────────────────────────────────────────┘
```

Les captures réelles de ces écrans sont produites par `scenes/tools/scenario_check` (accueil, étape A, étape C, bilan).

### Formateur

```
Terminal : create_scenario_game --username <formateur> ─► « Mes jeux » (jeu prêt)
Godot : Mes jeux › Créer un lobby (code) ─► Démarrer la partie
Tablette : même onglet « Mission », plus [Rejouer (formateur)] à toute étape
Fin : débrief du lobby (GET /debrief) → bloc `scenario` (même bilan que le joueur)
```

À proposer (P1) : une vue de suivi par équipe (étape atteinte, choix validés, sans corrigé avant le bilan de l'équipe) dans la supervision du groupe.

## 4. Extensions des contrats existants

| Contrat | Extension | Statut |
|---|---|---|
| `SimSpec` (`game/spec.py`) | `scenario: ScenarioRef \| None`. `ScenarioRef = {id: Code}` ; l'id doit exister dans `ai/scenarios/`. Il vaut `None` pour tous les jeux existants, qui ne changent pas | fait |
| Données | `ai/scenarios/<id>.yaml` : `welcome`, `constants`, `steps.A–D` (`documents[]`, `options{}` avec `note` et `comment` confidentiels, `components` pour B) | fait |
| État de lobby | `state.scenario = {step: accueil\|A\|B\|C\|D\|bilan, pending: {étape: option}, choices: {étape: option}}` | fait |
| Action | `POST /lobbies/{id}/actions` `{module: "scenario", action: commencer\|choisir\|valider\|rejouer, values: {etape, option}}`. Règle refusée : 409 avec un message affichable. Journal `kind=decision`, `module=scenario` | fait |
| Vue publique | `state.scenario = {id, title, step, steps, welcome, done, pending, choices, results, missions[], sheet, marker?, bilan?}`. `bilan` seulement à l'étape `bilan` | fait |
| Débrief | `debrief.scenario` = bilan, quand l'étape `bilan` est atteinte | fait |
| `GameParams` | `scenario` choisi à la création (`/games/options`, « Nouveau jeu ») | proposé (P1) |
| Lobby | Passage du lobby en `finished` au bilan, ou statut propre au scénario | arbitrage (boucle hebdomadaire) |

## 5. Backlog ordonné et critères de recette

| Ordre | Élément | Priorité | Critère de recette | Statut |
|---|---|---|---|---|
| 1 | Règles MODULIA côté serveur | P0 | Les 4 cas du PDF exacts : A1 B3 C2 D4 → 17 500, OTIF 97, score 100, 656 300 € ; A4 B2 C1 D1 → 12 406, 70, 21, 581 748 € ; A2 B4 C4 D3 → 17 500, 99, 77, 655 700 € ; A1 B2 C4 D4 → 17 072, 97, 78, 629 076 €. Les 256 combinaisons restent dans les bornes (score 0 à 100, production 0 à 17 500, OTIF ≤ commandes complètes et ≤ offre) | fait, `tests/test_scenario.py` |
| 2 | Parcours accueil → A → B → C → D → bilan, verrouillage, Rejouer | P0 | Validation sans choix refusée ; double validation refusée ; pas de retour sur une étape validée ; Rejouer efface choix, résultats et marqueur | fait, testé par le moteur et l'API réelle |
| 3 | Corrigé caché | P0 | Aucune `note` ni aucun `comment` dans la vue publique avant le bilan | fait, tests unitaire et API |
| 4 | Onglet « Mission » de la tablette | P0 | Chaque étape montre mission, documents, options et validation ; le bilan montre note, décisions, contexte et corrigé ; aucune erreur de script | fait, `scenario_check` OK, captures |
| 5 | Données brutes dans SurExel | P0 | Le bouton copie l'étape en cours sans solution ; la feuille survit à la fermeture de la tablette | fait, non vérifié en partie réelle |
| 6 | Jeu prêt pour le formateur | P0 | `create_scenario_game` crée un jeu `ready` qui valide `SimSpec` et se lance en lobby | fait, lobby réel créé et joué par l'API |
| 7 | **Parcours réel dans le client Godot**, de l'accueil au bilan, par un étudiant | P0 | Un étudiant termine sans aide, puis rejoue (PDF, page 12) | **à faire** : condition pour déclarer la démo jouable |
| 8 | Masquer la boucle hebdomadaire et les KPI usine en mode scénario | P1 | Ni bandeau « Semaine », ni « prêt », ni aléa dans un lobby à scénario | après l'arbitrage 2 |
| 9 | Carte de France et marqueur d'entrepôt | P1 | Clients A à G, usine de Lyon et site choisi placés en lon/lat ; marqueur effacé par Rejouer | à faire |
| 10 | Documents papier cliquables dans le monde (bureau logistique, magasin…) | P1 | Chaque DOC a un objet 3D accessible qui ouvre le même document que la tablette, avec un repli par la tablette | à faire |
| 11 | Choix du scénario à la création (`GameParams.scenario`, « Nouveau jeu ») | P1 | Un formateur crée un jeu MODULIA sans terminal | à faire |
| 12 | Suivi formateur par équipe | P1 | Étape et choix de chaque équipe d'un groupe ; corrigé masqué avant le bilan de l'équipe | à faire |
| 13 | Habillage « bureaux en kit » (départements de la page 5) | P2 | Libellés réception → expédition ; maintenance sur la découpe | à faire |
| 14 | Animations, sauvegarde durable des feuilles, nouveaux scénarios | P2 | — | à faire |

## 6. Tranche jouable réalisée : mission → données → analyse → décision → résultat → débrief

| Maillon | Composant réel |
|---|---|
| Mission | Onglet « Mission » : accueil et note de direction, puis mission de l'étape |
| Données | Documents DOC/TAB en tableaux bruts (`public_view.missions[].documents`) |
| Analyse | SurExel prérempli par « Copier les données dans SurExel » |
| Décision | Options X1 à X4, modifiables, puis « Valider » (serveur : `scenario.act`) |
| Résultat | « Conséquences de vos décisions validées » (serveur : `scenario.outcome`) |
| Débrief | Bilan de l'onglet et `GET /lobbies/{id}/debrief` → `scenario` (serveur : `scenario.bilan`) |

### Lancer

1. Redémarrer l'API, qui charge le nouveau code.
2. Créer le jeu : `cd backend && .venv/bin/python -m gmix.tools.create_scenario_game --username <formateur>`.
3. Dans le client Godot :
   - ouvrir « Mes jeux », créer un lobby puis démarrer ;
   - les joueurs rejoignent avec le code ;
   - dans le monde, la touche T ouvre la tablette sur l'onglet « Mission ».

### Vérifier

- `cd backend && .venv/bin/python -m pytest tests/test_scenario.py`
- `Godot --path godot res://scenes/tools/scenario_check/scenario_check.tscn -- --capture=<dossier>`

### Fichiers

- **Nouveaux :**
  - `ai/scenarios/modulia.yaml`
  - `backend/gmix/game/scenario.py`
  - `backend/gmix/tools/create_scenario_game.py`
  - `backend/tests/test_scenario.py`
  - `godot/scenes/tablet/scenario_view.gd`
  - `godot/scenes/tools/scenario_check/`
  - `godot/scenes/tools/fixtures/modulia_views.json`
- **Modifiés :**
  - `backend/gmix/game/engine.py` (branchement dans l'état initial, `act`, la vue publique et le débrief)
  - `backend/gmix/game/spec.py` (`ScenarioRef`)
  - `godot/scenes/tablet/tablet.gd` (onglet « Mission », copie vers SurExel)
  - `godot/scenes/tablet/surexel.gd` (`fill`, 20 lignes)

### Limites

- Pas encore de parcours réel par un étudiant dans le client (backlog n° 7).
- La boucle hebdomadaire de l'usine tourne en parallèle.
- Il n'y a ni carte géographique ni objets papier.
- Le code client n'est pas une protection anti-triche : le corrigé n'y arrive qu'au bilan, mais un étudiant peut lire le YAML s'il a accès au dépôt.
