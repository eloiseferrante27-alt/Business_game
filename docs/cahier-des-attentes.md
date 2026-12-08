# Cahier des attentes de G-mix

Référence unique de ce qui est attendu du produit. Rédigé le 2026-11-05 à partir de docs/prompt-projet.md, des ADR
0004 à 0011 et de docs/blocages.md. Il ne remplace pas les ADR : il les rassemble et donne à chaque attente un
identifiant et un état. Pour piloter : lire la section 9 (tableau) et la section 10 (points à trancher).

États : **fait** (le code ou une doc à jour le prouve), **partiel** (une partie existe, la note dit laquelle),
**à faire**, **à trancher** (une décision de l'utilisateur manque). Relevé du 2026-11-05 par lecture du code ; aucune
commande de test n'a été relancée pour ce document.

## 1. Vision

G-mix génère des business games en mini open world 3D, dans la direction artistique des Sims. Le formateur décrit
ce qu'il veut (paramètres, brief, documents) ; une IA locale conçoit le jeu ; un moteur déterministe calcule la
partie. Les joueurs jouent en équipe dans le monde du jeu (une usine de 1 à 3 bâtiments depuis T5, 27/11 : hall, entrepôt, atelier de maintenance ; bureaux : à venir), avec des personnages (PNJ) qui disent les faits calculés.

**Exigence n° 1 : les jeux générés sont fonctionnels (ADR 0014, F1 à F10) et leurs textes disent la vérité du moteur ; les connaissances sont sourcées quand une source existe, sinon marquées non sourcées, sans bloquer (ADR 0017 d.10, 08/12).** Conséquences : chaque valeur du jeu porte une
provenance (`source`, `calibre` ou `exemple`) ; aucune source n'est inventée ; ce qui n'est pas sourcé est affiché au
formateur et au débrief. Décisions prises : domaine prioritaire supply chain, plus un second domaine jouable avant la Première version (finance d'entreprise, ADR 0013 §6) ; comptes locaux (ADR 0004) ;
parties en réseau local et à distance (ADR 0005) ; tout est local, aucun LLM externe ; référence de jeu : le
Business_game d'une collègue de l'équipe (ADR 0010) ; interfaces ergonomiques, chaleureuses, au vouvoiement.

## 2. Rôles

| Rôle | Peut |
|---|---|
| Joueur | Rejoindre un lobby par code, tenir un département, décider, dialoguer avec les PNJ, lire le débrief |
| Formateur | Créer et régler des jeux, les modifier, les publier, créer et piloter ses lobbies, suivre la partie, débriefer |
| Admin | Tout ; crée les comptes ; accès aux outils réservés (import/export de spec, pack non couvert) |

Matrice complète : docs/roles.md.

## 3. Parcours du formateur

| Étape | Ce qui est attendu |
|---|---|
| 1. Paramètres | Secteur et pack, modules, départements joués, difficulté, durée, aléas, niveau de joueurs, **mode de saisie des décisions** (section 3.1) |
| 2. Prompt et documents | Un brief libre (20 à 2000 caractères) et des documents (cours, études de cas) qui alimentent la conception ; ils passent par le RAG (`knowledge/`, SOURCES.md) |
| 3. Génération | « Concevoir avec l'IA » (usine) ou « Générer sans IA » (repli atelier, instantané). Suivi de l'avancement, annulation |
| 4. Mode créateur | Sur le jeu généré : ajuster assets, modules, activités ; régénérer une section ; l'IA propose et fait les connexions nécessaires (section 3.2) |
| 5. Publication | Brouillon -> publié. Pas de lobby sur un brouillon ; valeurs non sourcées listées avant publication |
| 6. Lobby et équipes | Créer un lobby pour un groupe de travail, y regrouper les équipes, code d'accès à copier |
| 7. Tableau de bord | Pendant la partie : avancement, indicateurs, alertes, prêts, absents ; actions du formateur (section 3.3) |
| 8. Débrief | Critères atteints / partiels / non, causes (décision, règle, aléa), notions et sources, valeurs non sourcées, comparaison entre équipes |

### 3.1 Modes de saisie des décisions (paramètre du formateur)

Aujourd'hui le moteur ne connaît que deux types de champ : `choice` (liste) et `int` (nombre), dans
`ActionField` de backend/gmix/game/spec.py. Le formateur doit pouvoir choisir, par jeu ou par module :

| Mode | Usage typique | État du contrat |
|---|---|---|
| Formulaire | Plusieurs champs validés ensemble (commande : article, fournisseur, palettes) | existe (`Action.fields`) |
| Choix parmi des options | Fournisseur, ligne, priorité | existe (`choice`) |
| Saisie chiffrée | Quantité, lots | existe (`int`, bornes et pas) |
| Curseur | Taux, niveau de stock de sécurité | à faire (même `int`, présentation à ajouter) |
| Choix multiple | Plusieurs lignes ou articles à la fois | à faire |
| Texte libre | Justification, plan d'action, noté mais non calculé | à faire ; ne doit jamais changer le calcul |
| Interaction dans le monde 3D | Cliquer un bloc, un camion, une machine pour décider (menu contextuel Sims) | partiel (menus contextuels existent) |

Règle : quel que soit le mode, le moteur valide et calcule ; le client n'envoie que des valeurs que le moteur sait lire.

### 3.2 Mode créateur

Édition du jeu généré avant publication. Existant : éditeur de grille spécifié par l'ADR 0009 d.8
(routes `PUT /api/v1/games/{id}/layout` et `/params`, retouches limitées aux rôles `decor` et `affichage` et au
déplacement dans le bloc). Attendu en plus : ajouter ou retirer un asset, un module, une activité ; l'IA propose les
connexions (par exemple relier une nouvelle activité à son département, à ses KPI et à ses assets) ; toute
modification repasse par la validation (`SimSpec`, `check_placement`, essai en pilote automatique).

### 3.3 Tableau de bord

Le formateur voit en direct : semaine courante, indicateurs, alertes, état « prêt » par département, joueurs
connectés, vote sur un absent, journal des causes. Il peut forcer l'avance, mettre en pause, déclencher un aléa,
observer en 3D. Le client expose déjà un onglet « Supervision » de la tablette selon le pack ; la page de pilotage
complète (F5) vient après la Première version (décision du 06/11, EX-29) ; la barre de pilotage couvre l'essentiel (B1).

## 4. Parcours du joueur

1. Se connecter (compte local). 2. Saisir le code du lobby. 3. Choisir un département libre et prendre
connaissance des règles. 4. Entrer dans le monde 3D du jeu. 5. Lire alertes et KPI, ouvrir la page de son département
(tablette ou clic sur un bloc), décider, parler aux PNJ. 6. Se déclarer « prêt ». 7. Voir la semaine se jouer, puis le
débrief. Les pages des autres départements sont en lecture seule.

## 5. Génération des mondes

Cible ADR 0013 (§2) : deux demandes différentes donnent deux mondes et deux jeux différents. État livré au 21/11 : la
demande règle des chiffres d'une usine unique ; le plan en U et les textes ne changent pas. Depuis T4 (26/11) : 3 à 8 fournisseurs (`params.suppliers`) et types de machine m1 à m4 par rang . Depuis T4b (27/11) : 1 à 3 produits et 1 à 4 clients.

| Qui décide | Quoi | État |
|---|---|---|
| Données sourcées du pack | faits et chiffres (catalogue fermé, provenance par valeur), archétypes de bâtiment, zonage | pack usine livré ; archétypes livrés (T5, 27/11) ; second domaine : cible (D2) |
| Procédural à graine | dispositions : tailles dans des bornes, positions, variantes d'assets, décor ; mêmes paramètres, même graine, mêmes retouches = même monde | partiel : taille du hall et décor à graine livrés (T4, 26/11) ; plusieurs bâtiments à graine livrés (T5, 27/11) ; variantes d'assets : à venir |
| Agents IA (schéma fermé) | choix du domaine, des mécaniques, du programme de bâtiments, des rôles et PNJ, textes sans chiffre | T9 livré le 07/12 : `run_design`, 8 étapes (série V3 : 11 structures sur 12) |
| Moteur seul | effets, durées, coûts, délais, trajets, indicateurs, verdict, faits dits par un PNJ | livré (trajets entre bâtiments : T5, 27/11) |
| Documents du formateur | passages validés par le formateur, provenance `formateur` ; aucun chiffre dans le moteur | fait (T8, 28/11) |

| Élément | Règle |
|---|---|
| Pack | Un domaine = un fichier `ai/packs/<id>.yaml` + des assets, pas du code. Pack actif : usine (`ai/packs/usine.yaml`) ; atelier gelé (repli sans IA) ; second domaine à venir (D2) |
| Paramètres | `GameParams` (spec.py) : modules, difficulté, durée, aléas, joueurs, graine ; mêmes paramètres = même spec |
| Conception par l'IA | Aujourd'hui un appel ; cible T9 : domaine, mécaniques, monde, personnages, parcours + contrôle ; l'IA **choisit** dans les catalogues du pack, n'écrit ni chiffre, ni coordonnée, ni lien (ADR 0008, 0013) |
| Documents du formateur | T8 fait le 28/11 : indexés par le worker `rag`, chaque passage validé par le formateur, cités au débrief (absents de la recherche des PNJ) ; cible T9 : citation par l'IA pour nourrir le choix et les textes ; une notion hors pack ou hors document cité est interdite |
| Assets | Prédéfinis (`ai/assets.yaml`, `godot/assets/`) ; un pack n'est proposé que si tous ses assets sont importés |
| Placement | Placeur déterministe (`backend/gmix/game/layout.py`) sur grilles carte, site, bloc ; règles d'implantation avec provenance ; à graine depuis T4 (taille du hall, décor) ; plusieurs bâtiments : `place_campus` depuis T5 (27/11) |
| Chiffres | Ceux du pack, chacun avec `source`, `calibre` ou `exemple` ; les non sourcés sont listés |
| Justesse | Validation `SimSpec` -> `check_design` -> essai en pilote automatique ; 2 réparations au plus, puis repli déterministe |
| Parties de code simples | Connexions déclaratives choisies dans les énumérations du pack (P1 A, ADR 0011 §3) |

## 6. Une partie

| Notion | Fonctionnement |
|---|---|
| Entreprise | Une par équipe, un département par joueur ; un groupe réunit N équipes (ADR 0011) |
| Semaine | Lecture des alertes, décisions, puis avance : maintenance, quai, réception, production, qualité, livraisons |
| Avance | Automatique quand tous les joueurs « prêts » ; le formateur force ou met en pause |
| Absent | Les connectés votent « ignorer » (département en pilote automatique pour la semaine) ou « attendre » ; majorité stricte, égalité = attendre |
| Pilote automatique | Joue les modules non tenus ; s'arrête pour la semaine sur un module libre où le formateur agit |
| Aléas | Prévus par le jeu (0 à 3) ou déclenchés par le formateur ; tirés à la graine, rejouables |
| Alertes | Niveaux, texte court, action proposée ; 8 au plus, lues dans le pack |
| Critères | KPI, seuil, seuil partiel, semaine ; verdict atteint, partiel ou non ; partie de référence |
| Réseau | Parties en réseau local et à distance ; un serveur Godot par lobby pour la présence |

## 7. Rôle de l'IA

| L'IA fait | L'IA ne fait jamais |
|---|---|
| Concevoir concept, personnages, parcours en choisissant dans les catalogues | Inventer un chiffre, une source, une coordonnée ou un lien |
| Faire parler les PNJ en une ou deux phrases avec leur caractère | Dire autre chose que les faits calculés par le moteur (`briefings`) |
| Filtrer les messages des joueurs (tev1), chercher dans le corpus (RAG) | Calculer ou juger une partie |
| Proposer des connexions et des réparations, validées ensuite par le moteur | Exécuter du code non validé (point P1) |

Modèles locaux (Ollama), tâches de `ai/models.yaml`, budgets : docs/ai-runtime.md.

## 8. Construction

```
 Godot (client) --HTTP/WS--> API FastAPI --> PostgreSQL (+pgvector), RustFS
                                  |
                                  +--> Kafka --> workers (génération, dialogues IA) --> Ollama
 moteur pur (gmix.game) appelé par l'API sous verrou ; 3D temps réel = réseau Godot, pas Kafka
```

Détail : docs/architecture.md, docs/kafka.md.

## 9. Tableau des attentes

| Id | Attente | Critère vérifiable | État | Référence |
|---|---|---|---|---|
| EX-01 | Exigence n° 1 : savoir vrai et sourcé | Chaque valeur du pack a une provenance ; `unsourced` liste le reste ; débrief les affiche | partiel : audit (docs/audits/) : 3e tour du 21/11 sans échec automatique ; 3 jeux conformes (J05, J08, J09) signés par l'utilisateur le 21/11, 7 « exacts, respect de la demande à améliorer » (T9), aucun refusé ; D17 (pannes évitées au goulot, refus si le passif gagne) reporté (docs/audits/liste-a-signer.md) ; calibrage non relu, corpus provisoire (blocages.md 2 et 3) | ADR 0007 d.8 ; docs/blocages.md |
| EX-02 | Domaine supply chain prioritaire | Pack `usine` chargé par `load_pack`, premier du menu | fait | ai/packs/usine.yaml ; ADR 0007 |
| EX-03 | Comptes locaux | Connexion par identifiant et mot de passe, rôles | fait | ADR 0004 ; backend/gmix/api/routes/accounts.py |
| EX-04 | Rôles joueur, formateur, admin | Matrice testée pour les 3 rôles | partiel : droits par département testés à l'étape 5, matrice docs/roles.md à aligner (étape 8) | docs/roles.md ; ADR 0010 annexe §5 |
| EX-05 | Parties en réseau local et à distance | Salle de jeu en LAN ; à distance testée sur un hébergement | partiel : démo en LAN, 3 à 6 joueurs (répétition en salle prévue, ordre 2 ; préparée le 18/11 : export `G-mix.exe`, fiche docs/repetition-lan.md, pare-feu à ouvrir ; vérifié par flow_test et pytest, répétition réelle à faire) ; à distance après la Première version, hébergement à choisir | ADR 0005 ; docs/blocages.md 5 |
| EX-06 | Tout local, aucun LLM externe | Appels via tâches de `ai/models.yaml` vers Ollama | fait | docs/ai-runtime.md ; ai/models.yaml |
| EX-07 | Génération paramétrée instantanée sans IA | `POST /api/v1/games` répond en moins d'une seconde | fait (route présente ; budget mesuré non revérifié) | ADR 0006 ; backend/gmix/api/routes/games.py |
| EX-08 | Conception par l'IA (concept, personnages, parcours) | `POST /games/designs` 202, job suivi par `GET /games/{id}/job`, médiane 3 min | livré en version courte (06/11) : API et worker (étapes 5 et 6), régénération de section, écran de brouillon, `-Flow -Design` (B4b ; ADR 0012) ; mode construction (B4c c1) reporté ; prompt v4 le 19/11 : respect des consignes 42/50 (qwen2.5:3b), comparatif ai/evals/results/design-consignes-2026-11-19/ ; prompt v5 le 21/11 (`current=`, `clean_unmet`) : régénération changée 6 fois sur 6, `unmet` justes 30 fois sur 30 (ai/evals/results/design-consignes-2026-11-21/) | ADR 0008 ; ADR 0010 §3 ; backend/gmix/workers/generation.py |
| EX-09 | L'IA conçoit seulement l'usine ; atelier = repli sans IA | 422 hors usine ; « Générer sans IA » reste | partiel : 422 prévu (annexe §7), repli présent côté accueil ; cible ADR 0013 §6.2 : l'IA conçoit aussi le second domaine (D2, T9) | ADR 0010 §7.3 ; ADR 0013 |
| EX-10 | Brief libre de 20 à 2000 caractères | Brief trop court refusé avec message lisible | fait | backend/gmix/api/routes/games.py ; godot/scenes/main/home_screen.gd |
| EX-11 | Paramètres et brief ensemble | Un même formulaire envoie paramètres et brief | partiel : onglet « Concevoir avec l'IA » (Secteur, Durée, Niveau avec « Imposer » ; options avancées) envoie paramètres imposés (`fixed`) et brief ensemble ; le formulaire manuel reste séparé dans home_screen.gd | ADR 0010 §4 F1 |
| EX-12 | Documents du formateur alimentent la génération (RAG) | Un document déposé est ingéré et cité dans le jeu conçu | fait (T8, 28/11) : routes `/documents`, worker `rag`, passages validés par le formateur avant publication, section « Sources du formateur » au débrief, aucun chiffre d'un document dans le moteur ; la citation par l'IA vient en T9 ; restes dans docs/blocages.md | knowledge/ ; point P4 ; ADR 0013 §6.3 |
| EX-13 | Parties de code simples pour les connexions | Connexions produites, validées, jamais exécutées telles quelles | à faire : forme déclarative retenue (P1 A) | ADR 0011 §3 |
| EX-14 | Mode de saisie des décisions choisi par le formateur | Un paramètre par jeu ou module ; client le respecte | à faire, après la Première version : seuls `choice` et `int` existent | spec.py `ActionField` ; section 3.1 |
| EX-15 | Monde posé sur grilles, déterministe | Même spec, même monde ; `check_placement` sans erreur | partiel (T4 livré le 26/11 : taille du hall et décor à graine, `world_fingerprint` 9 mondes distincts sur 12 graines ; reste T5) : moteur et tests présents, `test.ps1 -Fast` 772 passés le 2026-11-06 (reprise.md) ; `check_placement` du pack usine non rejoué à part | ADR 0009 ; backend/gmix/game/layout.py |
| EX-16 | Placement fondé sur le métier, règles sourcées | Chaque règle a une provenance ; violation refusée | partiel : règles `calibre` sans source, règles `protected_path` de la voie PL manquantes ; audit : source retirée du pack, textes alignés sur le moteur ; pack corrigé le 21/11 (fournisseur standard limité à `proche`, marge expert 6, notes de calibrage) ; 3 jeux signés le 21/11 | ADR 0010 annexe §12 ; docs/blocages.md |
| EX-17 | Assets prédéfinis, pack proposé si couvert à 100 % | `pack_coverage("usine")["ratio"] == 1.0` | partiel : à relancer, assets en cours de modification | ADR 0009 d.7 ; ai/assets.yaml |
| EX-18 | Mode créateur : ajuster assets, modules, activités | Éditeur utilisable dans le client avant publication | partiel, écran après la Première version (B4c c1 reporté le 06/11) : routes `/layout` et `/params` existent, aucun écran client trouvé | ADR 0009 d.8 ; section 3.2 |
| EX-19 | L'IA aide et fait les connexions dans le mode créateur | Une modification déclenche une proposition validée | à trancher, après la Première version | point P3 |
| EX-20 | Publication, pas de lobby sur un brouillon | `POST /games/{id}/publish` ; lobby refusé sur brouillon | fait côté API ; bouton « Publier » présent | backend/gmix/api/routes/games.py ; home_screen.gd |
| EX-21 | Lobby par groupe de travail avec code | Création, code copiable, rejoindre par code | partiel (B2, 06/11) : code en grand + « Copier » dans l'écran `group` ; le bouton « Copier » n'est pas contrôlé sans affichage | ADR 0010 §4 F4 ; lobby_screen.gd |
| EX-22 | Un lobby regroupe plusieurs équipes | Équipes dans un lobby, une entreprise chacune | partiel (B2, 06/11) : API `/api/v1/groups` testée ; écran `group` (cartes d'équipes, « Ouvrir », « Rejoindre », une équipe par groupe) contrôlé par `-Tour` ; entrée d'un joueur par code de groupe et choix d'équipe vérifiés par flow_test (parcours B.1, B.3, 18/11 ; correctif de `group_screen.gd`), répétition réelle à faire | ADR 0011 §2 ; backend/gmix/api/routes/groups.py |
| EX-23 | Une entreprise par session, un département par joueur | Un rôle par joueur, rôles pris visibles | partiel : choix de rôle présent, cartes de rôles non faites (ADR 0010 §6, F4) ; choix du rôle et tablette en lecture seule hors département vérifiés par flow_test (B.2, B.5, 18/11), répétition réelle à faire ; T7 (27/11) : rôles de 1 à 6 joueurs, `-Flow -Roles` 55 vérifications (28/11) ; départ du lobby avant lancement (`POST /leave`) | ADR 0010 §7.1 ; ADR 0013 annexe §3 ter |
| EX-24 | Avance quand tous sont prêts ; forcer ; pause | Routes `/ready`, `/pause`, `/advance` | fait : barre « prêt » client (prêt, pause et reprise, forçage sans absents), `-Flow -NoLlm` A.5b, 2026-11-05 | godot/scenes/common/round_bar.gd ; ADR 0010 annexe §1 |
| EX-25 | Joueur absent : vote ignorer ou attendre | Majorité stricte, égalité = attendre, 409 sans vote ouvert | fait ; vote sur un absent avec 3 joueurs vérifié par pytest (backend/tests/test_lobbies_absent_vote.py, 6 tests) et par flow_test (B.6) le 18/11 ; répétition réelle à faire | godot/scenes/common/round_bar.gd ; ADR 0010 §7.6 |
| EX-26 | Module libre agi par le formateur : pilote arrêté pour la semaine | Test moteur `held_roles` | fait côté moteur | ADR 0010 annexe §11 ; backend/gmix/game/engine.py |
| EX-27 | Alertes et critères de réussite avec verdict partiel | `state.alerts[]`, `criteria`, verdict atteint, partiel ou non | partiel : alertes affichées dans la tablette (bouton « Faire ») et « Alertes (n) » au HUD ; affichage des critères et du verdict à faire | godot/scenes/tablet/tablet.gd ; ADR 0010 annexe §2 et §3 |
| EX-28 | Aléas prévus et déclenchés par le formateur | Route `/event` | fait : aléa déclenché depuis la barre du formateur (`/event`), `-Flow -NoLlm` A.5b, 2026-11-05 | godot/scenes/common/round_bar.gd ; lobbies.py |
| EX-29 | Tableau de bord du formateur | Page de pilotage de la section 3.3 | partiel, page F5 complète après la Première version : barre de pilotage et onglet Supervision | round_bar.gd ; tablet.gd ; ADR 0010 §4 F5 |
| EX-30 | Pages des départements dans la tablette | Une page par département, lecture seule hors du sien | fait (B3 puis B4a, 06/11) : une page par département dans la tablette, lecture seule hors du sien, alertes par département ; clic au sol dans une zone `dept:<id>` d'un autre département = ouverture de sa page (dans sa zone : marche seulement) ; `-Tour` pas rejoué après le dernier correctif de `world.gd` | ADR 0010 §6 ; ADR 0012 |
| EX-31 | Débrief joueur et formateur | `GET /lobbies/{id}/debrief`, écran J3 avec courbes et causes | fait (B4a, 06/11) : écran J3 `GmixDebrief` avec une courbe par critère (`criteria[].series`, cible et seuil en pointillés, aléas en filets), causes, leçons reliées aux fiches, notions, valeurs non sourcées | ADR 0010 §4 J3 ; ADR 0012 |
| EX-32 | Comparaison entre équipes ou sessions d'un jeu | Débrief comparatif | fait (B2 puis B4a, 06/11) : « Débrief comparé » affiche les équipes côte à côte (1 à 3 colonnes) avec une série par équipe dans les courbes ; joueur : seulement quand toutes les équipes ont fini (409), formateur et admin à tout moment | ADR 0011 §2 |
| EX-33 | PNJ qui disent les faits calculés et se souviennent | Dialogue sur `briefings`, 6 derniers échanges | fait (T6, 27/11) : dialogue et mémoire ; garde-fou des nombres de `npc.py` (réplique avec un nombre absent des faits remplacée par la réponse de secours ; tolérances : arrondi, semaine, nombres de la question) ; mesure sur le vrai modèle : 9 répliques remplacées sur 152, 0 faux positif ; la clé `guard` n'est pas exposée au client | ADR 0006 ; ADR 0007 |
| EX-34 | Interfaces ergonomiques, chaleureuses, au vouvoiement | `-Tour` vert aux 4 tailles, police 15 px au moins | partiel : textes de l'étape 1 livrés, 3 palettes claires disponibles (choix en attente), `-Tour` 236 écrans 0 défaut le 06/11, passe finale `-Tour` à rejouer (ordre 6, ADR 0012 c2) : mesures qa du 07/12 : `-Tour` 264 écrans, 0 défaut au second passage ; `-Integration` 1318 passés ; `-Flow` 824, usine 3 bâtiments 563, finance 654, `-Design` 100 (conception en 16,8 s), `-Roles` 55 ; `smoke` OK | `.\scripts\godot.ps1 -Tour` ; ADR 0010 §6 |
| EX-35 | Tenable sur le poste (RTX 3060 6 Go) | Conception 3 min en médiane, 10 au plus | fait : conception mesurée, médiane 10,4 s le 05/11 et 4,7 s le 06/11 sans Godot (ai/evals/results/factory.design-2026-11-06.md), 4 à 7 s avec le prompt v4 le 19/11 (qwen2.5:3b ; le 7b : 27 s), sous le budget de 3 min | ADR 0008 d.4 ; `.\scripts\check-env.ps1` |
| EX-36 | Capacité d'une séance réelle (une vingtaine de joueurs) | Dialogues simultanés tenus | à trancher, après la Première version : GPU insuffisant pour une vingtaine ; la démo vise 3 à 6 joueurs | docs/blocages.md 4 |
| EX-37 | Licence du jeu de référence | Reprise sans crédit décidée (autrice dans l'équipe) | fait : décision prise ; blocages.md et prompt-projet.md alignés le 06/11 | ADR 0010 §7.5 |
| EX-38 | Docs et QA du chantier 0010 | Étapes 8 (docs) et 9 (QA) faites | à faire | ADR 0010 §6 |
| EX-39 | Variété mesurée | Série V : 12 briefs supply chain -> 8 structures distinctes au moins | à faire (ADR 0013, T9) : aujourd'hui le monde reste le même hall en U | ADR 0013 §3.3 |
| EX-40 | Bâtiments et pièces, trajets calculés | 1 à 3 bâtiments, `travel_min` calculé entre pièces, `pack_coverage` 100 %, 45 images/s | fait (T5, 27/11) : `-Flow -NoLlm -Pack usine -Buildings 3` 530 vérifications ; rendu Godot 164 images/s au pire cas (3 bâtiments, vue d'ensemble) ; `pack_coverage` non rejoué à part | ADR 0013 §2, §6.7 |
| EX-41 | Équipe d'agents de conception | Cinq tâches IA en série et un contrôle ; 3 min en médiane, 10 au plus | à faire (ADR 0013, T9) | ADR 0013 §3.2 |
| EX-42 | Second domaine jouable et audité | Pack du second domaine (finance d'entreprise), `-Flow -Pack <slug>` vert, liste à signer signée | fait (D3 signé le 08/12, `audit: signe` ; D2 faite le 30/11) : pack `finance_entreprise` jouable, `-Flow -Pack finance_entreprise` 647 vérifications ; pilote 4 objectifs sur 12/12 (découverte), 11/12 (équilibré), 5/12 (expert) ; liste D3 signée | ADR 0013 §6.2 |

Décompte au 2026-11-06 (EX-01 à EX-38, recompté sur le tableau) : 38 attentes ; fait 15, partiel 17, à faire 4, à trancher 2. Ajoutées le 21/11 : EX-39 à EX-42, toutes « à faire » (ADR 0013) ; le décompte des états n'est pas refait.

Après la Première version (décision du 06/11) : mode construction B4c c1 (EX-18), EX-05 à distance, EX-14, 19, 29 (page F5 complète) et 36.

## 10. Points à trancher

### P1 et P2. Tranchés le 05/11 (ADR 0011)

| Point | Décision | Trace |
|---|---|---|
| P1 Code généré par l'IA | A : connexions déclaratives ; B (expressions) plus tard ; C refusée | ADR 0011 §3 |
| P2 Un lobby, plusieurs équipes | B : un lobby contient N équipes, une équipe = une entreprise | ADR 0011 §2 |

### P3. IA hors de l'usine dans le mode créateur (attente 4)

| | |
|---|---|
| Décision en jeu | ADR 0010 §7.3 : l'IA ne conçoit que l'usine |
| Option A | L'aide du mode créateur reste limitée à l'usine (pack usine) : cohérent avec la décision |
| Option B | L'aide s'étend à l'atelier et aux futurs packs |
| Recommandation | A : le mode créateur n'ajoute pas de domaine, il règle un jeu usine ; l'atelier se modifie à la main. Revoir B quand un second domaine existera |

### P4. Documents du formateur et licence des sources

| | |
|---|---|
| Décision en jeu | Exigence n° 1 : un document déposé n'est pas une source vérifiée |
| Recommandation | Le document est déclaré dans SOURCES.md du jeu, cité par passage, et marqué « fourni par le formateur » ; rien n'est ingéré sans cette déclaration |

## 11. Références non vérifiées

Aucune commande de test n'a été rejouée pour ce document ; les états reposent sur la lecture du code du 2026-11-05.
