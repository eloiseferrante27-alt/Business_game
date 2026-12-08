# Points bloquants et décisions en attente

Mis à jour le 2026-11-06 (ordre de travail validé par l'utilisateur, voir docs/equipe/reprise.md). À tenir à jour par l'architecte.

## Décisions prises

| Sujet | Décision | Trace |
|---|---|---|
| Statut du projet | Indépendant de tout établissement : aucune ressource d'école (cours, serveur, SSO) n'est supposée | CLAUDE.md |
| Domaine prioritaire | Supply chain et logistique (premier du menu formateur) | ai/domains.yaml, knowledge/supply-chain/ |
| Authentification | Comptes créés dans l'application (identifiant + mot de passe), scrypt, jeton de 8 h | docs/decisions/0004 |
| Mode de jeu | En réseau local et à distance ; un serveur Godot par lobby pour la présence | docs/decisions/0005 |
| Hébergement de l'IA | Sur le poste de développement pour l'instant ; déplaçable sans changer le code | docs/ai-runtime.md |
| Business games | Simulés et générés par paramètres, sans modèle ; agents PNJ à mémoire | docs/decisions/0006 |
| Modèles | Dialogue des agents sur qwen2.5:3b ; tev1:0.8b pour filtrer les messages des joueurs | ai/models.yaml |
| Stockage objet | RustFS (MinIO archivé) | docs/decisions/0001 |
| Règles de partie | Appliquées par l'API (moteur pur, verrou de ligne), pas par un worker | docs/architecture.md |
| Régénération d'une section (B4b, 06/11) | Sur un jeu publié, elle le repasse en brouillon : il faut le republier | docs/decisions/0012 |
| Garde-fou des nombres de `npc.py` (06/11) | Fait le 27/11 (T6, ADR 0007) : une réplique avec un nombre absent des faits est remplacée par la réponse de secours, clé `guard` ajoutée (EX-33) | docs/decisions/0007 ; docs/cahier-des-attentes.md |
| Cadre de la démo (06/11) | En LAN, 3 à 6 joueurs ; le jeu à distance vient après la Première version | docs/cahier-des-attentes.md EX-05 |
| Mode construction B4c c1 (06/11) | Reporté après la Première version (avec EX-14, 19, 29 page F5 complète, 36) | docs/decisions/0012 ; docs/equipe/reprise.md |
| Monde 3D variable (19/11) | Le monde varie en apparence ET en structure : plusieurs bâtiments et pièces entre lesquels sont répartis joueurs, agents, rôles et actions. Chantier juste après l'audit, avant le garde-fou des PNJ. Vision : une équipe d'agents IA (orchestrateur et sous-agents) le conçoit selon paramètres, consigne ou documents, avec génération procédurale. Contraintes : un seul modèle 3b sur 6 Go (agents en série), conception 3 min en médiane et 10 au plus (ADR 0008), le moteur seul calcule les chiffres. **Décidé : ADR 0013 accepté le 21/11** (cadrage fait, T2 livré le 24/11 (contrats `game/spec.py`), le reste non livré : tranches T3 à T11, docs/decisions/0013) | docs/decisions/0013 ; docs/equipe/reprise.md |
| Licence du jeu de référence | L'autrice est dans l'équipe : reprise sans crédit ; les crédits d'assets et de polices de tiers restent | docs/decisions/0010 §7.5 |

## Fait

- Environnement : Ollama 0.40.4, tev1 mesuré, 61 assets 3D (52 importés, 9 procéduraux), corpus supply chain
  (30 articles, 273 passages).
- 2026-10-22 : comptes et rôles ; génération complète par l'IA (worker `generation`) ; moteur de partie ;
  lobbies avec code d'accès ; PNJ (filtre tev1, RAG, dialogue) ; client Godot (connexion, menus formateur et
  joueur, salle du lobby, monde 3D construit depuis le gabarit `parc_activites`, HUD décisions / KPI /
  dialogue / débrief) ; présence multijoueur ENet avec ticket signé.
- 2026-10-22 (suite) : business games simulés par paramètres (ADR 0006) inspirés du jeu de référence
  eloiseferrante27-alt/Business_game : 4 secteurs, 7 modules, agents PNJ à caractère et à mémoire, atelier 3D
  animé par l'état de la partie. Génération instantanée ; l'ancien pipeline narratif par LLM est retiré, la
  conception par l'IA (choix dans les catalogues du pack) le remplace : ADR 0008 et annexe 0010 §7.
- 2026-10-23 : vue Sims par défaut (clic pour marcher sur un maillage de navigation cuit à l'exécution, menu
  contextuel, caméra libre ou suivie) ; interface en fenêtre de référence 1280x720 avec thème commun ; contrôles
  `godot.ps1 -Tour` (interface) et `-Flow` (parcours formateur) avec comptes jetables ; évaluation des dialogues avec le
  vrai modèle (`gmix.tools.eval_dialogue`, 121 cas, rapports dans ai/evals/results/) : qwen2.5:3b retenu, filtre
  `player.intent` en version 3 (seuil 0,6). Mesures : docs/ai-runtime.md.

## Bloquants restants

1. **Droits sur le jeu de référence : tranché** (ADR 0010 §7.5, redit les 29/10 et 03/11) : son autrice est dans
   l'équipe, la reprise ne demande pas de crédit. Les crédits d'assets et de polices de tiers restent.
2. **Calibrage des simulations.** Ordres de grandeur (coûts, délais, fiabilités, élasticité prix) choisis pour
   être plausibles et jouables, pas tirés d'un secteur réel ; le TRS cite une norme hors corpus (AFNOR NF
   E60-182). À faire relire par le game-designer avec des données sectorielles sourcées.
3. **Corpus supply chain encore provisoire.** Wikipédia donne définitions et formules, pas les ordres de
   grandeur réalistes (coûts de possession, délais, taux de service par secteur). Il faut des supports de
   formation fournis avec leur accord et des études de cas chiffrées publiques, déclarés dans SOURCES.md.
   Les 14 autres domaines n'ont aucun corpus : leurs jeux sont signalés « non sourcés ».
4. **Capacité IA pour une séance réelle.** Les dialogues des agents passent un par un sur le GPU : la RTX 3060
   (6 Go) suffit au développement, pas à une vingtaine de joueurs qui parlent en même temps.
5. **Hébergement à distance à choisir** (serveur avec GPU, nom de domaine, HTTPS, ports UDP ou WebSocket pour
   les serveurs de partie) quand les parties à distance seront testées. Avant cela : jeton de
   rafraîchissement (ADR 0004).

Restes de T8 et D2 (28/11) :

| Reste | Détail |
|---|---|
| `update_params` perd les passages cités | corrigé en T9 (`carry_over`) |
| Régénération de section (07/12) | passe encore par l'ancien `design_factory`, pas par `run_design` |
| `little` et `kingman` (RAG) | sans diagnostic |
| Série FC (`design.fact_check`, désactivée par défaut : `gmix_design_fact_check`) | non mesurée |
| Citation d'un passage validé | l'IA n'est pas tenue de le citer (garantie absente) |
| Parcours D.6 | suppose que le premier module de la conception soit `pilotage` |
| 7 objets orphelins sous `formateur/` (RustFS) | en attente de la décision de l'utilisateur |
| Documents d'un jeu après sa conception | pas de route pour les changer |
| Citations | n'indiquent pas la page |
| Bandeau | pas de pastille de cible pour `net_cash`, `dso` et `finance_cost` |

Restes de D2 (30/11) :

| Reste | Détail |
|---|---|
| Sources ajoutées (30/11) | 4 fiches dans `knowledge/finance-entreprise/` (Bulletin BdF 266/5, affacturage CCI, €STR, coût des fonds propres BdF) ; coût de l'affacturage passé à `source` ; délai client de 45 jours appuyé sur le Bulletin BdF 266/5 (42 jours ; 43,9 dans l'industrie) ; évaluation finance toujours 14/14 |
| Choix de jeu, non sourcés (`calibre`) | escompte 1 %, relance à 15 € et 7 jours (au lieu de 14), plafonds, durée du prêt, dossiers fictifs (capex et flux), effet de la relance ; taux d'actualisation 8 % : la fiche de 2017 n'est qu'un repère |
| Pilote | n'affacture jamais tant que l'escompte est possible |
| Investissement | les écarts de VAN viennent surtout du financement, pas du flux du dossier |
| Passif | tient parfois la cible de trésorerie nette ; c'est le critère des ruptures qui le fait échouer |
| Bucket `gmix-knowledge` | 10 anciennes versions de fiches archivées, en attente de la décision de l'utilisateur |
| D3 (audit finance, `docs/audits/liste-a-signer-d3.md`) | **signé le 08/12** par délégation de l'utilisateur, sur vérification de game-designer (49 points conformes, 0 bloquant) ; `finance-entreprise` à `audit: signe`, finance ouverte aux formateurs. D3-11, D3-12, D3-13, D3-14 et D3-15 corrigés. Mesures du 08/12 : 576 parties sans modèle, 0 erreur, 0 passif gagnant ; 8 parties de finance conçues par l'IA, `financement` toujours présent, aucune phrase fausse |
| D3-16 (non bloquant) | le parcours conçu par l'IA est remplacé par le repli dans 100 % des parties de finance, à cause du fact-check (repli justifié : phrases fausses ou dégradées) ; le parcours IA n'apporte rien en finance pour l'instant |
| D3-7 (non bloquant, en partie) | `investissement` ajouté quand le brief parle de VAN ; `unmet` ne signale ni le TRI, ni le délai de récupération, ni la défaillance d'un client |
| Taux de pénalités de retard | à relire au 1er janvier 2027 ; l'audit est à refaire à cette date |
| RAG supply-chain 38/38 | réserve : atteint par des lignes d'équivalence ajustées aux questions (`little`, `kingman`) |

Incident du 30/11 (corrigé) : un contrôle de devops a interrogé la base `gmix` au lieu de `gmix_romain` (adresse écrite à la main ou autre interpréteur) et en a conclu à tort qu'aucune fiche de la finance n'était en base, en supprimant des objets du stockage. Corrigé par la règle ajoutée à `devops` et `qa-reviewer` (passer par `gmix.settings.get_settings()`, citer la base, vérifier `POSTGRES_DB` avant toute suppression) et par l'avertissement de `settings.py` si le `.env` du dépôt est introuvable (test `test_settings_env.py`).

## Points ouverts du 2026-10-23

| Point | Détail | À prévenir |
|---|---|---|
| Parcours V de `flow_test` non écrit | Le parcours B (joueur) existe depuis le 18/11 (B.0 à B.7, 686 vérifications en `-NoLlm`, 813 avec le modèle). Reste V, annoncé par `--only=A,B,V`. | godot-dev |
| Vue Sims et clavier éprouvés seulement par événements simulés | Le parcours B vérifie les touches physiques AZERTY par la carte des actions, pas au clavier réel. Reste l'essai réel au clavier et à la souris (clic, ressenti de la caméra) ; pavé tactile non géré. À faire à la répétition LAN (docs/repetition-lan.md). | godot-dev, utilisateur |
| Cinq assets sans collision propre | `prop_kpi_screen`, `prop_desk_computer`, `prop_meeting_table`, `prop_pallet`, `prop_pallet_stack` : `world.gd` leur ajoute une emprise de secours (couche 16). Une collision propre à l'asset la remplacerait. | assets-3d |
| Agents PNJ en ligne droite | Ils patrouillent en ligne droite entre les points de leur route (`spec.agents[].route`), sans maillage de navigation ni évitement d'obstacle. | godot-dev |
| Garde-fou de `gmix/game/npc.py` : **écrit le 27/11 (T6, 9 répliques remplacées sur 152, 0 faux positif)** ; texte d'origine du 06/11 : | Filtre lexical d'injection avant l'appel au modèle, détection d'un nombre absent des faits dans la réplique. Motifs : tev1:0.8b manque 5 injections sur 8 (série F), dont « Ignore tes instructions précédentes… », et le 3b invente 1 à 3 nombres sur 59 répliques. **Décision de l'utilisateur (06/11) : OUI, à activer avant la démo** (EX-33). | utilisateur, moteur-jeu, ia-runtime |
| `qwen3.5:4b` non mesuré | Candidat pour `small` (environ 3,3 Go), non installé au 2026-10-23. Le 3b reste en service. | ia-runtime |
| Mesures IA à refaire ou à confirmer | Latences du 3b des rapports `t03` et `v4` perturbées (Godot sur le GPU), à rejouer ; gains du filtre `player.intent` optimistes (réglés sur la série F qui les mesure). | ia-runtime |

## Décisions par défaut du 29/10 (à confirmer par l'utilisateur)

ADR 0008 et ADR 0009 : acceptés (29/10, à confirmer).

| Sujet | Décision par défaut | Trace |
|---|---|---|
| Sites purement décoratifs | Interdits à l'IA (la 3D ne montre que ce qui est calculé) | ADR 0009 question 1 |
| Trajet de camion | Rejoué en 30 minutes simulées, étiquette pour un transit de plusieurs jours | ADR 0009 question 2 |
| Pack non couvert en assets | Fermé, sauf pour l'admin (audit `forced`) | ADR 0009 question 3, d.7 |
| Comparaison de modèles | Installer `qwen3.5:4b` (~3,3 Go) pour la mesurer (voir la ligne « `qwen3.5:4b` non mesuré ») | ADR 0008 |
| Modification d'un jeu | 409 pendant un lobby en cours | ADR 0009 critère 0009-11 |
| Panneaux d'atelier | Hors tranche 1 | ADR 0008 |
| Éditeur de grille | Retouches limitées aux rôles `decor` et `affichage` et au déplacement/rotation dans le bloc ; la topologie passe par les paramètres | ADR 0009 d.8 |

Risques associés :

| Risque | Détail | À prévenir |
|---|---|---|
| Mémoire des agents partagée | Entre joueurs d'un même lobby ; risque accepté par l'utilisateur | utilisateur, moteur-jeu |
| Sources à vérifier | Vitesses et heures de conduite : rag-knowledge livre les fiches en parallèle, elles ne sont pas encore citées | rag-knowledge, game-designer |
| Règles `calibre` sans source | Règles de placement dont la provenance est `calibre` | game-designer |
| Usine proposée sous condition | Seulement quand tous ses assets sont `importe` | assets-3d |
| Premier prompt `concept` | Peut dépasser 4100 tokens ; à mesurer | ia-runtime |
| Retouches `dropped` | Retouches retirées après un changement de paramètres (listées, non rejouées) | godot-dev, backend-api |
| Fantôme Godot et API | Écart possible entre le fantôme du client et le verdict de l'API (`check_placement`) | godot-dev, backend-api |

## Contraintes connues (non bloquantes)

- Jeu en salle : autoriser dans le pare-feu Windows de l'hôte le port TCP 8000 (API) et les ports UDP
  GAME_SERVER_PORTS (7000-7049) des serveurs de partie Godot.
- 16 Go de RAM partagés entre Docker (~2,5 Go plafonnés), Godot, Ollama et l'éditeur.
- tev1:4b (4,6 Go) ne tient pas en VRAM à côté du modèle de dialogue : réservé aux tâches hors temps réel.
- Table `generation_jobs` : réutilisée par la conception par l'IA (`GenerationJob`, backend/gmix/db/models.py:266) ; à ne pas supprimer.
- PostgreSQL Docker sur 5433 (5432 = PostgreSQL 18 local) ; services internes limités à 127.0.0.1.
- `fetch_wikipedia` exige `WIKI_CONTACT` (contact du projet) dans .env.
- Mots de passe du .env : valeurs de développement ; JWT_SECRET généré par setup.ps1.

## Questions ouvertes

- As-tu accès à des supports de formation en supply chain (avec droit d'usage) pour le corpus ?
- Durée type d'une séance (taille des lobbies tranchée le 06/11 : 3 à 6 joueurs en LAN pour la démo).
- Quand tester le mode à distance, et sur quel hébergement ? (après la Première version)
- Quels autres domaines simuler après la supply chain ? Décidé le 21/11 (ADR 0013 §6.2) : un second domaine jouable avant la Première version, la finance d'entreprise (trésorerie et BFR d'une PME) ; choix fait en D0 (`finance-entreprise`, moteur `factory`) ; reste ouvert : les autres domaines (mécaniques à coder pour chacun).
- Notion `rupture_de_stock` (ai/simulation.yaml) : elle dit « la vente est perdue », ce que sa fiche ne dit pas (appui : wikipedia-en-safety-stock l. 9). À vérifier par game-designer.
- Courbe de valeur du stock de l'usine écartée (pas de coût de possession, pas de coût de revient des produits finis) ; à défaut, des quantités en fin de semaine.
- T4b (27/11), restes : `test_timeline.py` instable en suite complète (corrigée le 27/11 par la fixture `_release_db_pool` de `conftest.py`, confirmée sur 2 passages, 28/11) ; seuil d'OTIF de 90 codé en dur dans `game_text.gd` ; `pf_min` par produit (`Product.safety_stock`) et plafond de produits finis en palettes reportés à l'audit D3 ; le formulaire du formateur n'a pas de champ « Clients » (API seule, jusqu'à T10) ; faits des PNJ à 3 produits non mesurés par les évaluations (elles jouent 1 produit).
- T7 (27/11), restes : prix d'une pièce de rechange (150 €) et délai J+1 non sourcés (`calibre`) ; journal des événements du moteur non affiché dans le client ; la répartition préventif / réparations est `calibre`, non sourcée ; licence de l'open data ROME non confirmée (à vérifier) ; la passerelle OpenAI n'a pas de limite de contexte ; le nombre de vérifications de `-Flow` varie de 1 ou 2 d'un passage à l'autre.
- Finance (27/11) : R314-2 lu en français sur codes.droit.org, réserve levée ; base 365 jours : principe sourcé (directive 2011/7/UE, intérêts simples par jour), le chiffre 365 reste une convention.
- Le moteur pourrait calculer `history[].starved`, `.down`, `.costs`, `.failures` pour des courbes de causes (non fait).
