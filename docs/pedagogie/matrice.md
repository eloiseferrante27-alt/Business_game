# Matrice d'avancement : cahier d'exigences G-MIX v1.0

Mise à jour du 08/12/2026. Colonnes :

- **Initial (L0)** : état vérifié dans le code avant le chantier.
- **État** : état actuel, avec ces mentions :
  - **fait** : codé et prouvé par le contrôle cité ;
  - **partiel** : une partie manque, et elle est nommée ;
  - **à faire** : rien de codé.

Contrôles cités :

- `TL` : `backend/tests/test_learning.py` (15 tests unitaires).
- `TA` : `backend/tests/test_learning_api.py` (4 parcours HTTP, base réelle).
- `TS` : `backend/tests/test_scenario.py`.
- `LC` : `godot/scenes/tools/learning_check/learning_check.tscn`, côté joueur :
  - `--world` : fixtures produites par le serveur ;
  - `--live` : vraie API, vrais boutons.
- `TC` : `godot/scenes/tools/trainer_check/trainer_check.tscn`, côté formateur, sur fixtures du serveur ou en `--live`.
- `SC` : `godot/scenes/tools/scenario_check/scenario_check.tscn` (MODULIA).
- `FT` : `godot/scenes/tools/flow_test/flow_test.tscn`, parcours réel des écrans (atelier : 697 vérifications ; usine : 532).
- Captures examinées à 1280×720 et 1024×600 (dossiers `b1_shots`, `b1_live`, `b2_shots` du bloc-notes de session).

## Pédagogie et KPI

| ID | Initial | État | Preuve |
|---|---|---|---|
| PED-01 | partielle | fait | Côté serveur : `learning.objective_errors`, `build` (refus ou remplacement), `from_design` (jeu conçu par l'IA, objectifs non couverts listés) ; carte « Suivi pédagogique » du brouillon. Tests : TL `test_unworkable_objective_is_refused_or_replaced`, `test_designed_objectives_become_missions_or_are_listed_as_not_covered` |
| PED-02 | absente | fait | Missions du catalogue : consigne, sources aux valeurs réelles, contraintes, outils, actions et rôle habilité, question. Tests : TA, LC (« Ma mission ») |
| PED-03 / 04 | absente | fait | Statuts à découvrir, en travail, preuve déposée, évaluée ; une action ne vaut pas preuve. Tests : TL, TA |
| PED-05 | partielle | fait | `objectives` dans le débrief ; écran par objectif. Tests : TA, TC |
| KPI-01 | partielle | partiel | `kpi_meta` dans la vue du lobby (unité, période, sens, cible, seuil, formule ; une table par moteur). **Le client ne l'affiche pas encore.** |
| KPI-02 | partielle (faux 0) | fait | KPI de l'usine à `null` avant la 1re semaine ; « Non mesuré » dans le bandeau, la séance et les sources. Tests : TA, LC, TC |
| KPI-03 | présente | présente | `criteria_verdicts` (serveur) |
| KPI-04 / 05 | partielle | à faire | Le dashboard ne montre ni graine, ni difficulté, ni aléas imposés, ni actions du pilote ; aucune garde contre un classement entre specs différentes |

## Formateur

| ID | Initial | État | Preuve |
|---|---|---|---|
| FOR-01 | partielle | fait | `GET /groups/{id}/dashboard` et vue de séance. Tests : TA (2 équipes isolées), TC |
| FOR-02 | partielle | partiel | Panneaux de supervision existants conservés. **Pas de vue de détail d'usine dédiée** (flux par service, cadences attendues et réelles) |
| FOR-03 | absente | fait | Vue pédagogique avec filtres preuve absente, à évaluer, crise critique (filtres côté client). Test : TC |
| FOR-04 | présente | fait | Routes réutilisées ; en guidé, `/advance`, `/ready` et `/event` sont refusés par le serveur et masqués. Tests : TA, LC |
| FOR-05 | absente | fait | Actualisation toutes les 5 s si la vue est visible, bouton manuel, affichage conservé en cas d'échec. Test : TC |
| FOR-06 | partielle | fait | Débrief comparé conservé, objectifs ajoutés, droits inchangés. Tests : TA, TC |

## Scénarios et crises

| ID | Initial | État | Preuve |
|---|---|---|---|
| SCN-01 | absente | fait | `learning.mode`, affiché dans le brouillon et la session |
| SCN-02 | absente | fait | Contrat `LearningMission` |
| SCN-03 | absente | fait | `tenir_service` ; `planned_only` dans `roll_event`. Tests : TL ; calibrage dans [calibrage-tenir-service.md](calibrage-tenir-service.md) (réglage à arbitrer) |
| SCN-04 / 05 | absente | partiel | Sélection par compatibilité réelle des actions (`from_design`) et liste « non couverts ». **Aucune sélection de crises par l'IA** |
| CRI-01 | partielle | fait | Situations émergentes mesurées (rupture, panne au goulot, attente de pièce, magasin de produits finis saturé, trésorerie négative). Test : TL `test_emergent_rupture…` |
| CRI-02 | présente | fait | Aléa imposé journalisé avec son auteur, remplacé sans cumul. Test : TL |
| CRI-03 à 07 | absente | fait | Identifiant d'occurrence, prise en charge ≠ résolution, idempotence sous verrou. Tests : TL, TA, LC `--live` |
| UX-01 à 05 | absente | fait | Notification HUD, symbole 3D par sévérité, dossier dans la tablette, lecture seule qui nomme le rôle habilité. Tests : LC ; captures |
| UX-06 | absente | partiel | Captures examinées aux deux tailles. **Le clic réel à la souris sur le symbole 3D et la fermeture au clavier ne sont pas testés** (le code de clic est appelé directement) |

## Tablette, preuves, données, API

| ID | Initial | État | Preuve |
|---|---|---|---|
| TAB-01 à 03 | partielle | fait | « Ma mission », dossiers et proposition confirmée. Test : LC |
| TAB-04 / 05 | partielle | fait | Refus du serveur nommant le rôle, saisies conservées. Tests : TA, LC `--live` |
| TAB-06 / 07 | absente | fait | Feuilles par mission enregistrées sur le serveur, import protégé, pagination sans troncature. Tests : TA, LC `--live` (REC-10) |
| EVA-01 / 02 | absente | partiel | Dépôt, révisions, idempotence. Tests : TA, LC `--live`. **Pas de brouillon individuel enregistré sur le serveur** (seules les saisies locales sont gardées) |
| EVA-03 | absente | partiel | Grille à 4 axes, « non évalué » distinct de 0. Tests : TA, TC. **La grille n'est pas modifiable par le formateur** |
| EVA-04 / 05 | absente | fait | Filtrage serveur ; rien dans `state` ni dans les événements diffusés. Test : TA (REC-12) ; audit C |
| EVA-06 / 07 | absente | fait | Débrief par objectif ; export JSON et CSV (cellules inertes). Tests : TA, TC |
| DAT-01 à 05 | absente | fait | Contrat facultatif ; migration `a7d3c1e5f902` (aller-retour vérifié) ; `SimSpec.version` reste 2 |
| API-01 à 07 | absente | partiel | Toutes les routes du cahier. **La prise en charge d'une crise n'a pas d'`expected_revision`** (clé d'idempotence seulement) |

## MODULIA

| ID | Initial | État | Preuve |
|---|---|---|---|
| MOD-01 / 02 | partielle | fait | Mode guidé : semaines, aléas, actions d'usine, dialogue et alertes coupés ; fin explicite. Tests : TL, TA, LC `--live` |
| MOD-03 | partielle | fait | Nouvelle tentative avec archive ; demande du joueur ; anciennes feuilles lisibles. Tests : TA, LC `--live` |
| MOD-04 / 05 | présente | présente | Site et coordonnées affichés. La carte géographique reste secondaire et n'est pas faite |
| MOD-06 / 07 | présente | fait | Score fixe séparé de l'appréciation humaine. Tests : TS (4 cas, 256 combinaisons), TC |

## Livraison

| ID | État | Remarque |
|---|---|---|
| LIV-01 | partiel | L0 à L6 livrés. L7 partiel : la seconde variante de crise n'est pas préparée |
| LIV-02 | fait | Pas de livraison partielle déclarée terminée |
| LIV-03 / 04 | fait | Ce dossier et le README ; rien n'est ajouté dans le `AGENTS.md` archivé ; aucun commit ni push |

## Recette

| REC | État | Preuve |
|---|---|---|
| 01 | fait | TL ; FT sur atelier et usine |
| 02 | fait | TL |
| 03 | fait | TA ; LC `--live` (lecture seule et 403) |
| 04 | fait | TL (refus sans mutation) |
| 05 | fait | TA |
| 06 | fait | TL, TA, LC |
| 07 | fait | TL, TA, LC `--live` |
| 08 | fait | TA, LC, TC (« Non mesuré ») |
| 09 | partiel | Définitions servies par `kpi_meta` et testées côté serveur ; pas de comparaison automatisée entre les séries cumulées et le bilan |
| 10 | fait | TA, LC `--live` |
| 11 | fait | TA, LC `--live` |
| 12 | fait | TA ; audit C (lecture seule) |
| 13 | fait | TL |
| 14 | fait | TL, TA |
| 15 | fait | TS, TA |
| 16 | fait | TA, LC `--live` |
| 17 | partiel | Serveur injoignable : saisies conservées et une seule preuve à la reprise (LC `--live`). Le cas d'une réponse perdue et la coupure de l'IA pendant un dialogue n'ont pas été testés |
| 18 | partiel | FT (parcours réel de bout en bout) ; LC `--live` (2 joueurs et 1 formateur, droits) ; captures aux deux tailles. **Non exécutés : la synchronisation WebSocket entre deux clients ouverts en même temps, et une session jouée à la main** |
