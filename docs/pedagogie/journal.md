# Journal de reprise : chantier « jeu pédagogique »

Source : `output/pdf/G_MIX_Exigences_jeu_pedagogique_pour_Claude.pdf` (v1.0, 08/12/2026).

Ce journal sert à reprendre le chantier après une interruption. Les autres documents du chantier :

- [matrice.md](matrice.md) : état de chaque exigence ;
- [contrats.md](contrats.md) : contrats de données et API ;
- [modulia-pilote.md](modulia-pilote.md) : MODULIA.

## État initial (L0, 08/12/2026)

- **Dépôt :** HEAD `8da61a5`, branche `contribution_amine_2_base_sur_romain`.
- **Modifications locales existantes avant le chantier :**
  - pack généré par l'IA, assets Poly Haven ;
  - renommage « template », déplacement au clavier ;
  - MODULIA (`scenario.py`, onglet Mission) ;
  - fichiers non suivis : `output/`, `tmp/`, le PDF MODULIA.

  Ces changements ne sont pas attribués au chantier.
- **Instructions :** ni CLAUDE.md ni `.claude/` dans le dépôt, bien que `docs/business_game/README.md` les cite. `docs/business_game/AGENTS.md` est archivé et ne doit pas être suivi.
- **Contrôles initiaux :**
  - `pytest tests/test_scenario.py tests/test_factory_game.py tests/test_engine.py` : 115 réussis ;
  - suite complète hors intégration : 1 273 réussis ;
  - `test_t4b_contract` : 12 échecs, antérieurs au chantier.
- **Infrastructure :** les conteneurs Docker étaient arrêtés à la reprise. Le chantier les a relancés avec `docker start gmix-postgres gmix-kafka gmix-storage`.

## Organisation des lots

- **Agent A, moteur et contrats** (session principale) : `spec.py`, `engine.py`, `learning.py`, `db/models.py`, les routes et les migrations.
- **Agents B, interface Godot :** fichiers sous `godot/`, sur la base du contrat [contrats.md](contrats.md).
- **Agent C, vérification :** lecture seule. Il rapporte des défauts précis.

## Journal

| Date | Lot | Fait | Preuve | Suite |
|---|---|---|---|---|
| 08/12 | L0 | Audit, matrice initiale, état sauvegardé (diff dans le bloc-notes de session) | Ce fichier, [matrice.md](matrice.md) | — |
| 08/12 | L1 | Contrat `SimSpec.learning` (facultatif), catalogue `ai/learning/catalog.yaml`, validation sur listes fermées, remplacement d'objectif, politique `planned_only` | `tests/test_learning.py` (12 tests) | — |
| 08/12 | L2 (serveur) | Tables `worksheets`, `evidence`, `evaluations` (migration `a7d3c1e5f902`, aller-retour vérifié) ; routes preuves, appréciations, feuilles et export ; débrief par objectif | `tests/test_learning_api.py` (4 parcours HTTP, base réelle) | Interface Godot (agent B) |
| 08/12 | L3 (serveur) | Cycle de vie des crises (annoncée, active, en traitement, résolue, remplacée), crises émergentes, prise en charge idempotente, aléa imposé journalisé avec son auteur | tests unitaires et HTTP | Notifications, marqueurs et dossier (agent B) |
| 08/12 | L5 (serveur) | `GET /groups/{id}/dashboard` | test HTTP d'isolation de deux équipes | Écran du groupe (agent B) |
| 08/12 | L6 (serveur) | Mode guidé : refus de `/advance`, `/ready`, `/event`, du dialogue et des actions d'usine ; fin explicite ; nouvelle tentative avec archive ; `create_scenario_game` renseigne le mode guidé | tests unitaires et HTTP | Interface (agent B) |
| 08/12 | Audit C | 6 défauts confirmés et corrigés : références d'actions stables, garde de tentative, CSV inerte, correction qui garde son objectif, `kpi_meta` atelier, ruptures cumulées dans le dashboard ; mineurs aussi | régressions ajoutées dans TA | — |
| 08/12 | KPI | `kpi_meta` dans la vue du lobby, hors `state`, pour garder intacte l'empreinte du contrat T7 ; KPI de l'usine à `null` avant la 1re semaine | suite complète | — |
| 08/12 | SCN-03 | Calibrage du pilote et du passif consigné | [calibrage-tenir-service.md](calibrage-tenir-service.md) | réglage à arbitrer par l'équipe pédagogique |
| 08/12 | L7 | `learning.from_design` : couche pédagogique d'un jeu conçu par l'IA, depuis ses propres objectifs, avec la liste des objectifs non couverts ; worker ; carte du brouillon | TL et `test_pack_design` | — |
| 08/12 | L5 (client) | Agent B2 : vue de séance, vue pédagogique et appréciation, débrief par objectif et score MODULIA, export | `trainer_check` OK hors ligne et en direct ; captures examinées à 1280×720 et 1024×600 | — |
| 08/12 | L3, L4, L6 (client) | Agent B1 : « Ma mission », preuves, feuilles sur le serveur, notifications, symbole 3D, dossier de crise, mode guidé dans l'interface ; contrôle contre la vraie API | LC `--world` et `--live` OK aux deux tailles ; captures examinées | — |
| 08/12 | Non-régression | `flow_test` mis à jour pour le déplacement au clavier demandé plus tôt (ZQSD fait marcher le joueur) ; alertes d'usine masquées en mode guidé | FT atelier 697/697, usine 532/532 | — |

## Reste à faire (priorité)

1. KPI-01 côté client : afficher `kpi_meta` (unité, période, formule) dans le tableau de bord et la séance.
2. KPI-04/05 : afficher graine, difficulté, aléas imposés et actions du pilote ; bloquer le classement entre specs différentes.
3. FOR-02 : vue de détail d'usine (flux par service, cadences attendues et réelles, goulot).
4. EVA-02 brouillon enregistré sur le serveur ; EVA-03 grille modifiable ; `expected_revision` sur la prise en charge d'une crise.
5. L7 : seconde variante de crise et sélection de crises compatibles.
6. Recette encore incomplète :
   - REC-09 : comparaison automatisée entre séries cumulées et bilan ;
   - REC-17 : réponse perdue et coupure de l'IA ;
   - REC-18 : synchronisation WebSocket entre deux clients, clic réel sur le symbole 3D, session jouée à la main.

Suites (08/12, après correctifs) : 1 302 tests unitaires et 98 d'intégration réussis. Les échecs restants existaient avant le chantier :

- 12 dans `test_t4b_contract` ;
- `test_design_api_t9::test_design_packs_admin_with_force_includes_finance_trainer_does_not` et `test_lobbies_round::test_designs_only_for_factory_packs`, en échec depuis le commit `90541f5` qui ouvre la finance aux formateurs.

## Reprendre

```
cd backend
.venv/bin/python -m pytest -q tests/test_learning.py tests/test_scenario.py
.venv/bin/python -m pytest -q -m integration tests/test_learning_api.py   # infrastructure Docker démarrée
.venv/bin/python -m alembic upgrade head
.venv/bin/python -m gmix.tools.create_scenario_game --username <formateur> --scenario tenir_service   # ou modulia
```

## Refonte UX en partie : commandes, cockpit et touches visibles

Retour utilisateur : privilégier les commandes jouables et une interface de jeu, réduire les paragraphes et montrer les touches dans le monde.

- `GmixTablet` ouvre un cockpit compact : KPI, courbes, objectif actif et incidents. Trois entrées : Pilotage, Commandes, Outils. Les textes détaillés des missions sont repliés derrière « Brief et données ».
- `GmixCommandDeck` affiche les actions réellement présentes dans `spec.modules`, triées avec les commandes accessibles en premier. Une carte sélectionne un seul formulaire ; les chiffres 1 à 9 changent de commande hors saisie de texte. Les droits continuent à venir de `Session.action_block` et de l'API.
- Usine : lancer un OF (ligne/lots), commander la matière (offre/palettes), protéger le goulot (ligne/mode), préventif (ligne/cible), priorité de réparation (ordre), pièces de rechange (cible/niveau). Aucune nouvelle règle de simulation dans le client.
- Les formulaires relisent les réglages actuels de maintenance, de protection et de pièces ; changer de ligne actualise la politique présélectionnée. Le bouton applique une vraie commande à `/actions`.
- « Aller au poste » ferme la tablette, déplace le joueur jusqu'au poste du service et ouvre le poste à l'arrivée. Le chemin a été parcouru à la souris sur le monde de démonstration.
- `GmixGameSkin` habille localement les interfaces en partie : fond bleu sombre, accent menthe, textes et commandes contrastés. L'accueil de conception garde sa charte actuelle.
- HUD : touches toujours visibles (déplacement, E, T, V, zoom, rotation, Échap). Caméra : bouton de cadrage de l'usine, retour au joueur et déplacement de vue à la molette enfoncée. Le brouillard suit le recul de la caméra. Les étiquettes flottantes sont masquées en vue d'ensemble, hors symboles de crise.
- SurExel : modèle de couverture de stock avec hypothèse de consommation à saisir ; la feuille prépare une décision, elle ne passe aucune commande. Les feuilles existantes restent enregistrées par le serveur.
- Accueil : scénarios du catalogue créables par le formateur/admin via `/scenario-templates` et `/scenario-templates/{id}/games`. Le dashboard expose les séries KPI publiques ; les courbes pédagogiques séparent joueurs, objectifs, grilles et tentatives.

Rendus réellement générés depuis Godot (données de démonstration), à 1280×720 et 1024×600 : `output/ux/<résolution>/01-cockpit.png`, `02-commandes.png`, `03-tableur.png`, `04-usine.png`. Le lanceur `scenes/tools/ux_review/ux_review.tscn -- --capture-dir=…` permet de les régénérer.

Limites conservées : assets 3D stylisés, absence de rejeu animé continu d'une semaine ; les politiques sont décidées avant la simulation et leurs conséquences se lisent ensuite. Les anciennes grilles personnalisées qui ne sont plus disponibles ne sont pas tracées dans les courbes pédagogiques. Les modifications du chantier restent locales, sans commit ni push.


### 09/12 — Tablette découverte par l'action et débrief visuel

- Première entrée : panneau centré « Ouvrir ma tablette [T] », puis guide réactif sur les pages réellement ouvertes : tablette, commandes, SurExel. Choix de passer l'aide et progression terminée mémorisés par utilisateur ; redémarrage possible depuis l'aide. Le monde suspend les déplacements pendant ce panneau.
- T et Tab ouvrent la tablette. L'aide montre des cartes de touches. Les postes placent les commandes avant les données de diagnostic ; les postes de lecture seuls montrent leurs données directement.
- Débrief commun joueur/formateur : trois vues Résultats, Moments clés et Apprentissages. Cartes KPI sélectionnables, courbe du critère, semaines cliquables, séparation décisions/pilote/aléas, objectifs sélectionnables et preuves à ouvrir. Les scores restent ceux du serveur, les appréciations privées/publiées et les exports sont conservés.
- MODULIA : options en cartes, documents repliables, conséquences en cartes chiffrées, score et barres par décision, explications et corrigé sur demande. Aucun corrigé exposé avant le bilan.
- Crises : étapes visuelles, accès au lieu et au tableur, commandes avant données détaillées, historique dépliable. Une prise en charge n'est toujours pas une résolution.
- Contrôle des écrans pédagogiques et MODULIA exécuté. Rendus natifs examinés aux deux tailles 1280×720 et 1024×600, dans `output/ux/<résolution>/00-decouverte.png`, `05-bilan-resultats.png`, `06-bilan-moments.png`, `07-bilan-apprentissages.png`, `08-crise.png`, `09-bilan-modulia.png`. Il s'agit de données de démonstration. Le lanceur vérifie aussi la fin du guide après visite des commandes puis du tableur.

Périmètre : refonte des écrans en partie cités ci-dessus ; les textes métier complets restent consultables sur demande. Aucun changement aux règles de simulation, aucun commit/push.


### 09/12 — Habillage de tablette inspiré d’iPadOS

Demande utilisateur : conserver les couleurs et reprendre les codes visuels des tablettes Apple.

- Palette bleu sombre/menthe conservée. Cadre arrondi fin, ombre, barre de fermeture inférieure cliquable, fond du monde assombri et animation existante conservée.
- Typographie Inter Regular/SemiBold, cartes sans contours répétés, champs et boutons arrondis ; sélection des pages par aplat menthe discret. Menthe pleine réservée aux actions principales.
- Barre latérale Pilotage/Commandes/Outils avec icônes ; navigation secondaire sobre. Les badges sont compacts, les listes de commandes n'empilent plus des panneaux et des boutons encadrés.
- Les six commandes et la confirmation sont visibles dans le rendu de démonstration à 1024×600 après le guide. Le cockpit garde les KPI et la courbe prioritaires.
- Rendus Godot de démonstration : `output/ux/ipad/<résolution>/10-pilotage.png` et `11-commandes.png` (1280×720 et 1024×600). Contrôle pédagogique exécuté sans erreur de script. Aucun changement des contrats API ou des règles de jeu.


### 09/12 — Carte de navigation inspirée de GTA

- `GmixWorldMap` remplace la carte statique : fond anthracite, routes contrastées, zones et symboles des objets issus de la spec, blips des services, crises ouvertes et flèche du joueur orientée selon sa rotation réelle.
- Mini-carte en bas à gauche dans le monde ; clic ou touche M pour ouvrir/fermer le grand plan. M reste disponible pour la saisie dans les champs de texte.
- Grand plan : glisser, zoom à la molette ou +/− (borné), recentrage joueur, cadrage global, bascule usine/réseau logistique. Sélection d'un département et bouton « S'y rendre » raccordé au déplacement existant. Sites externes en lecture seule.
- Aperçu violet calculé par le navmesh réel à la sélection quand une navigation est disponible ; trajet courant du joueur sur la mini-carte. Aucun tracé rectiligne inventé si aucun chemin n'est retourné. Le repère joueur est absent hors monde 3D plutôt que remplacé par un spawn fictif.
- Rendus examinés à 1280×720 et 1024×600 dans `output/ux/navigation/<résolution>/12-carte-usine.png`, `13-carte-reseau.png`, `14-destination.png`, `04-usine.png`. Le lanceur de revue vérifie la sélection d'un service par coordonnées et la borne de zoom. Contrôle pédagogique exécuté sans erreur de script.
- La carte suit la géométrie générée : aucune ville ou route fictive ajoutée au monde. Pas de changement des règles métier, pas de commit/push.


### 09/12 — Scénario jouable avec Claude Code et monde industriel dense

- Ajout du scénario `sauver_livraisons`, six semaines/graine42, aléas S2 transport et S5 demande. Plans de rôles1..5 validés par `SimSpec` avant publication ; le rôle de direction couvre les six commandes en solo. Minimum déclaré d'un joueur.
- Jeu READY créé puis actualisé pour `admin2` : `fe15f9bc-dd89-4123-a028-9c7186f079d6`. Les séances existantes ne sont pas réécrites.
- Option `monde_dense` du pack Usine (désactivée par défaut), interrupteur dans le formulaire administrateur, activée pour ce scénario. Placement déterministe : grilles et réservations à l'intérieur, emprises du catalogue et dégagements des sites/routes à l'extérieur. Contrôles au rechargement des objets de cour. Aucun changement aux règles de simulation.
- Exemple enrichi :167objets/37types contre62/22 ;74accessoires intérieurs et31équipements extérieurs ajoutés ;45éléments naturels conservés. Deux cours asphaltées et marquages, avec modèles de camions/conteneurs/mobilier technique existants. Cadre de la vue d'ensemble et carte adaptés aux cours.
- Parcours moteur avec vraies commandes du joueur et contrôle serveur `manager=False` :54décisions, six semaines terminées, OTIF100%, trésorerie176350€. Inaction5,5% d'OTIF. Les objectifs enrichis du débrief restent produits par la couche API, pas par recopie des objectifs bruts dans le moteur.
- Contrôles ciblés : intégrité sur trois graines, absence de déplacement des équipements de base, objet déplacé sur une route refusé, plans de rôles, génération de campus2/3bâtiments. Rendus natifs inspectés1280×720 et1024×600 ; onze postes accessibles sur le maillage de navigation.
- Captures `output/ux/dense/<résolution>/01-site-complet.png`, `02-interieur.png`, `03-cour.png`, `04-cour.png`, `05-carte-site.png`. Missions et comptes rendus dans `output/claude/`. Travail Claude Code relu et complété localement ; aucun commit/push.

Relancer le serveur pour recharger les catalogues mis en cache, puis créer une nouvelle séance depuis le jeu actualisé. Le décor ajouté ne prétend pas introduire de nouvelles actions métier. Recette multiclient et séance complète à la souris non exécutées ici.
