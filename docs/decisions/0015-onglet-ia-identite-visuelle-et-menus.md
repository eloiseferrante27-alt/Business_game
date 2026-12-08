# 0015 : onglet IA de l'admin (API externes comprises), identité visuelle G-MIX, menus manquants

Date : 2026-12-08. Statut : **accepté** le 2026-12-08 (réponses U1 à U4 en fin de document ; U1 contre la
recommandation : l'API externe vaut pour toutes les tâches sauf les embeddings). Amende
l'[ADR 0003](0003-catalogue-de-taches-ia.md), la règle « Local » et la ligne « DA » de docs/prompt-projet.md (l. 33
et 36) et EX-06. Contrats : [annexe](0015-annexe-contrats.md). L'annulation d'une conception (menu n° 3) est
tranchée par l'[ADR 0014](0014-jeu-fonctionnel-garanti.md) (d.4, d.5) : rien ici. Le lot 3 des menus a sa propre
ADR (0016, à écrire).

## Contexte

- Le 08/12, l'utilisateur décide de reprendre en entier l'onglet IA de la branche `contribution_amine_2_base_sur_romain`
  (version b8d45ad), API externes comprises. La règle « plus jamais de LLM externe » tombe.
- Chez nous, une passerelle compatible OpenAI existe déjà (`llm/openai_compat.py`, `LLM_PROVIDER=openai` dans `.env`,
  merge du 27/11). Elle envoie toutes les tâches de chat à un seul modèle, y compris les dialogues des PNJ, donc les
  messages et les noms des joueurs. Les embeddings et tev1 restent sur Ollama. Il n'y a ni écran ni réglage à chaud.
- La version b8d45ad apporte `routes/ai.py`, `llm/configuration.py` (fichier `ai-settings.local.json`),
  `llm/model_library.py`, `ai_settings.gd`, `ai_model_library.gd`, ainsi que la charte G-MIX v1.0 (`ui_tokens.gd`,
  logos, icônes). Pas de merge : le diff fait 2746+/4472−, et la branche retire par exemple `workers/rag.py`. On reprend
  fichier par fichier, avec `git show b8d45ad:<chemin>` (règles au d.5).
- La branche `main` du GitHub (`origin/main` = 8e6eb82) n'apporte rien de plus. Son arbre est identique à d7fc17f, et
  b8d45ad = d7fc17f + 1 commit (bibliothèque de modèles, Inter, logos). **b8d45ad est la seule source.**
- Les tâches de conception reçoivent le brief du formateur, le pack et les extraits validés de ses documents. Les tâches
  de jeu (`player.intent`, `npc.*`, `rag.query_rewrite`, `answer.grading`, `debrief.feedback`) reçoivent les messages,
  les noms et les réponses des joueurs.
- Menus : l'inventaire du 08/12 relève 15 manques. Les routes de fermeture existent à moitié : `LobbyStatus.CLOSED`,
  `GameStatus.ARCHIVED` (déjà filtré par `GET /games`) et `users.is_active` (relu à chaque requête par `current_user`).
- Le poste a 6 Go de VRAM et 16 Go de RAM ; un seul modèle d'environ 5 Go tient en VRAM.

## Options

1. Portée du réglage IA : (a) **toutes les tâches sauf les embeddings, filtres (`decision`) compris** (U1) ; (b) un
   choix tâche par tâche à l'écran ; (c) seulement la conception (recommandée, refusée par l'utilisateur le 08/12).
2. Stockage du réglage : (a) **fichier hors git à la racine, comme b8d45ad** ; (b) table en base, avec une clé chiffrée
   (il faudrait une migration et une clé de chiffrement à gérer, et faire relire la base aux workers).
3. Panne du service externe : (a) erreur ; (b) **repli sur le modèle local du catalogue, annoncé**.
4. Polices : (a) Git LFS, comme b8d45ad ; (b) **archive officielle d'Inter (OFL 1.1)**.
5. Lot 3 des menus (mode créateur, saisie des décisions) : (a) **dans ce chantier, en dernier, avec l'ADR 0016** (U4) ;
   (b) après la Première version (sortie le 08/12 : 8c7bffd, `v1.0.0`), donc sans objet.

## Décision

### d.1 API externes : ce qui change dans la règle IA (amende l'ADR 0003)

- Le code appelle toujours une tâche et jamais un modèle : rien ne change sur ce point.
- Ce qui change : le réglage de l'admin peut remplacer sans redémarrage le modèle de **toutes les tâches sauf les
  embeddings** (U1, 08/12), dialogues des PNJ et filtres des joueurs compris. Deux remplaçants possibles :
  - un modèle Ollama installé, dont le fichier fait au plus `override.max_size_gb` (5 Go), avec un `num_ctx` unique
    (`override.num_ctx`) ;
  - le modèle d'une API compatible OpenAI.

  « Automatique (catalogue) » reprend ai/models.yaml. Le remplaçant sert à toutes les tâches concernées : un seul
  modèle pour la conception, les PNJ, la notation et le débrief.
- **Tâches concernées** : toute tâche dont la sortie n'est pas `embedding` (`override` vaut vrai par défaut). Une
  tâche peut s'exclure par `override: false` (aucune aujourd'hui). Le catalogue refuse de se charger (test) si
  `override: true` porte sur une tâche `output: embedding` : `rag.embed` reste sur `embeddinggemma`, car l'index RAG
  en dépend et changer de modèle obligerait à tout réindexer. Les tâches ajoutées par l'ADR 0014 (étape 3c) sont
  concernées d'office.
- **Filtres (`output: decision`, tev1)** : un remplaçant ne parle pas le format `/v1/systemone` de tev1. Ces tâches
  (`player.intent`, `system.ping.decision`) passent par l'émulation qui sert déjà au `fallback` : un chat contraint
  par schéma (`response_format: json_schema` côté API, déjà dans `openai_compat`), réponse au même format,
  `emulated: true`.
- **`num_ctx`** : il ne s'envoie plus à une API externe (le contexte est celui du service). Les budgets
  `max_input_tokens` et `num_predict` restent appliqués tels quels : ils bornent les prompts et le coût. Avec un
  modèle Ollama choisi, `override.num_ctx` (6144) vaut pour toutes les tâches : plus de rechargement dû à un
  `num_ctx` qui change entre `nano` (4096) et `small` (6144).
- `ollama_url` désigne le serveur Ollama de toutes les tâches, embeddings et repli compris : c'est le déploiement sur
  serveur GPU déjà prévu par docs/ai-runtime.md. S'il n'est pas sur ce poste, l'écran l'indique.
- Un modèle choisi à l'écran n'est pas évalué. Sa qualité repose sur les contrôles déterministes, sur la vérification
  F1 à F10 de l'ADR 0014 et, en jeu, sur la règle de l'ADR 0006 (l'agent ne dit que les faits du moteur ; les
  contrôles de sortie restent actifs). Changer le modèle **par défaut** d'une tâche reste une modification de
  ai/models.yaml justifiée par une évaluation (ai/evals).
- **Panne en pleine partie : repli local.**
  - Le client fait 3 essais (comme `openai_compat` aujourd'hui), puis se replie sur le modèle du catalogue pour la
    tâche (puis son `fallback`), avec un avertissement au journal.
  - Durée d'un essai : `timeout_s` de la tâche si elle en a un, sinon 300 s. Les tâches de jeu, où la latence se voit
    (`player.intent`, `npc.dialogue`, `npc.bark`, `rag.query_rewrite`), ont `timeout_s: 10`.
  - Après un repli, le processus (API ou worker) reste sur le catalogue pendant `override.cooldown_s` (120 s), puis
    réessaie l'externe : un seul message paie les 3 essais, pas chaque message de la partie.
  - Pendant que l'externe tourne, aucun modèle de chat n'est chargé (`keep_alive` 10 min expiré). Le premier appel
    local recharge donc le modèle : quelques secondes, à mesurer à l'étape 1 (tev1:0.8b puis qwen2.5:3b). Pire cas
    d'un message au début d'une panne : 3 × 10 s, plus 1,5 s d'attente, plus ce rechargement.
  - `ChatResult.model` porte le modèle réellement utilisé, donc l'usage du job (`GET /games/{id}/job`) et le
    journal aussi : le repli se voit.
- `.env` (`LLM_PROVIDER`, `OPENAI_*`, `OLLAMA_*`) ne fournit plus que les valeurs par défaut quand le fichier
  n'existe pas. `LLM_PROVIDER=openai` vise toutes les tâches sauf les embeddings, filtres compris (jusqu'ici, tev1
  restait sur Ollama).
- EX-06 devient « local par défaut ; API externe en option de l'admin, pour toutes les tâches sauf les embeddings,
  avec repli local ».

### d.2 Clés et données qui sortent du poste

- **Stockage** : `ai-settings.local.json`, à la racine du dépôt.
  - Il est ignoré par git (motif `*.local.*` de .gitignore).
  - L'écriture est atomique : un fichier temporaire, puis `os.replace`.
  - L'API et les workers le relisent dès que sa date change, sans redémarrage.
  - La protection est celle de `.env`. Le fichier n'est jamais en base, donc jamais dans une sauvegarde de la base ni
    dans un export.
- **Une clé ne sort jamais de l'API** :
  - les réponses ne portent que `has_ollama_key` et `has_api_key` ;
  - aucune clé dans les journaux, dans Kafka (audit compris), dans `generation_jobs.usage` ni dans le cache LLM ;
  - côté Godot, aucune clé dans `user://` : le champ est en `secret` et vidé après l'envoi.
- **Une clé n'est reçue que depuis le poste serveur** : `request.client.host` doit être de boucle locale, sinon 403.
  En salle, l'API est en HTTP sur le réseau local : une clé saisie sur un autre poste y circulerait en clair.
  Derrière le reverse proxy HTTPS de l'ADR 0005, le proxy local compte comme boucle locale.
- **`api_url` doit être en `https://`** (422 sinon), sauf pour un hôte de boucle locale.
- **Données qui sortent** (U1) : tous les prompts sauf ceux des embeddings, donc :
  - pour la conception : le brief, le pack, les extraits validés des documents du formateur et la spec en cours ;
  - en jeu : **les messages des élèves, leurs noms affichés, la mémoire des échanges avec les PNJ, leurs réponses
    notées, les faits du moteur et les extraits du corpus**. Les vecteurs et les requêtes d'embedding restent locaux.
- **Une partie exige alors Internet.** Sans Internet, chaque processus retombe sur le local après 3 essais (d.1) :
  la partie reste jouable, plus lente au premier message. Pour une salle sans Internet, l'admin repasse en
  « Automatique (catalogue) ».
- **Qui est prévenu** :
  - le formateur, avant l'envoi : `GET /games/options` rend `ai_external` (l'hôte, ou `null`). Le formulaire de
    conception et l'écran de lancement d'une session affichent alors : « La conception et les dialogues des agents
    seront envoyés à <hôte> : n'écrivez pas de données personnelles. » ;
  - **le joueur aussi** : ses propres messages sortent, et le formateur peut oublier de le dire. `GET /lobbies/{id}`
    rend `ai_external`, et la fenêtre de dialogue des PNJ affiche une ligne fixe : « Vos messages aux agents sont
    traités par <hôte>. » Coût : un champ et une étiquette.
- **Audit** : `ai.settings_changed` garde le fournisseur, les hôtes, les modèles et la présence des clés.
- **Bibliothèque de modèles** :
  - le téléchargement passe par l'Ollama local (`/api/pull`) ; pour Hugging Face, par `hf.co/<dépôt>:<quant>` ;
  - un téléchargement à la fois, refusé au-dessus de `override.max_size_gb` ;
  - aucun fichier de modèle dans le dépôt ;
  - la liste proposée est dans ai/models.yaml (`library`), pas dans le code.

### d.3 Identité visuelle : charte G-MIX v1.0

- **Palettes** : `gmix` (claire) devient `DEFAULT_PALETTE`. `gmix_dark` est réservée à l'écran de connexion et n'est
  pas proposée dans les réglages. Les autres palettes restent au choix.
- **Couleurs et formes** : couleurs et marges internes de la charte (annexe §B). Rayons 6, 10 et 12. Texte en 18,
  15 au minimum (inchangé).
- **Polices** : Inter remplace Manrope et DM Sans (Display Bold pour les titres ; Regular et SemiBold pour le corps).
  DM Mono reste pour les chiffres. Les fichiers viennent de l'archive officielle d'Inter (OFL 1.1, licence jointe),
  sans Git LFS.
- **Logos** : les trois SVG de b8d45ad, accompagnés d'un `NOTICE.md`. Celui-ci dit : marque du projet G-MIX, hors de
  la licence du dépôt, aucune licence écrite, accord écrit de l'auteur demandé (U3). Le point reste ouvert dans
  docs/blocages.md jusqu'à cet accord.
- **Icônes** : on ne reprend que celles dont on retrouve l'origine et la licence.
- **DA** : la DA « sauge/turquoise » de docs/prompt-projet.md est remplacée pour l'interface. L'ambiance 3D (`Palette`)
  ne change pas.
- **Choix de la palette** : dans Réglages (`user://client.cfg`). `--palette` et `GMIX_PALETTE` gardent la priorité.
  Le changement prend effet au rechargement de l'écran (pas de changement à chaud, voir `ui_tokens.gd`).

### d.4 Menus manquants : trois lots

- **Lot 1, client seul** : points 1, 2, 7, 8, 9 et 11.
- **Lot 2, client et API** : points 4, 5, 6, 10, 12 et 13 (contrats : annexe §C).
  - Le point 12 n'est pas « client seul » : le verdict d'un critère se calcule dans le moteur, et une route le rend.
  - Le point 3 est fait par l'ADR 0014 (étapes 5 à 7).
- **Suppressions** :
  - un jeu est supprimé pour de vrai ou archivé. Ses lobbies gardent leur copie figée de la spec ;
    `business_game_id` passe à NULL ;
  - un lobby en cours doit être clos avant d'être supprimé ;
  - un compte n'est jamais supprimé, seulement désactivé (des lobbies et des jeux y sont liés).
- **Clore une partie** appelle `engine.close`, une fonction pure du moteur. La partie passe en `finished` à la semaine
  en cours ; le débrief porte sur les semaines jouées.
- **Lot 3, dans ce chantier, en dernier** (U4, 08/12) : points 14 (mode créateur, EX-18, 13 et 19) et 15 (saisie
  des décisions, EX-14). La Première version est sortie (8c7bffd, `v1.0.0`) : la raison du report tombe. Ordre :
  - après les lots 1 et 2, et après l'étape 5 de l'ADR 0014, qui fait passer `PUT /layout` par F1 à F9 : le mode
    créateur repose sur cette route, le commencer avant obligerait à le refaire ;
  - le point 15 change le contrat `ActionField` (spec.py), donc le moteur et le pilote automatique de chaque pack :
    il a sa propre ADR, **0016** (contrat `ActionField` étendu et mode créateur), écrite par l'architecte avant toute
    exécution du lot 3.

### d.5 Reprise depuis b8d45ad : ce qu'on copie, ce qu'on adapte, ce qu'on laisse

- **Copiés en entier, puis adaptés à l'annexe** :
  - `godot/scenes/main/ai_settings.gd` et `ai_model_library.gd` ;
  - `backend/gmix/api/routes/ai.py` ;
  - `backend/gmix/llm/configuration.py` et `model_library.py` ;
  - `backend/tests/test_ai_configuration.py` ;
  - les 3 logos SVG et la licence d'Inter.

  Les .ttf d'Inter de b8d45ad sont des pointeurs Git LFS : ils viennent de l'archive officielle (d.3).
- **Repris bloc par bloc, jamais copiés en entier** : leur version dans b8d45ad est plus ancienne, et la copier
  effacerait les tranches T7 à D3. Fichiers concernés :
  - côté Godot : `home_screen.gd`, `world_schema.gd`, `hud.gd`, `tablet.gd`, `ui.gd`, `ui_tokens.gd`,
    `login_screen.gd` ;
  - côté backend : `api/main.py`, `api/deps.py`, `routes/lobbies.py`, `routes/system.py`, `llm/service.py`,
    `workers/generation.py`, `workers/system_ping.py`.

  Chaque bloc repris est cité dans le compte rendu de l'agent (fichier et lignes de b8d45ad).
- **Refusé** : `backend/gmix/api/auth.py:26` de b8d45ad (et de `main`), qui accepte un mot de passe d'un caractère.
  C'est une régression de sécurité : `MIN_PASSWORD_LENGTH` reste à 8.
- **Non repris** (hors demande de l'utilisateur) :
  - le bouton « Atelier Amine » (`godot/scenes/main/amine/amine_preview.gd`, `world_schema.gd:81-95`) ;
  - `integrations/amine/`, une application Three.js servie sous `/amine/` (`api/main.py:62`) ;
  - `godot/assets/amine_world/` (176 fichiers).

## Conséquences

- Pour :
  - l'admin peut confier toute l'IA (conception, PNJ, notation, débrief) à un gros modèle externe sans toucher au
    code ;
  - **VRAM** : avec l'externe, seul `embeddinggemma` (0,7 Go) reste chargé pendant une partie ; le jeu Godot a le
    reste des 6 Go. Avec un modèle Ollama choisi : un seul modèle de 5 Go au plus, plus 0,7 Go d'embeddings, à
    `num_ctx` fixe, donc sans les rechargements entre `nano`, `small` et `main`. Comme `main` (4,9 Go, 18 % sur CPU
    à 6144), un modèle de 5 Go peut déborder un peu sur la RAM : déjà mesuré, accepté.
  - Le repli local garde le jeu jouable sans Internet, au prix d'un premier message lent (d.1).
- Contre :
  - un modèle choisi à l'écran n'est pas évalué, y compris sur les dialogues et le filtre d'injection
    (`player.intent` émulé) ; les contrôles de sortie restent la seule garde ;
  - un service externe a un coût par message de joueur et peut être indisponible ;
  - **quand l'admin le choisit, les messages et les noms des élèves sortent du PC**, avec les données du formateur :
    c'est affiché au formateur et au joueur (d.2) ; l'information des élèves et le choix du service (hébergement,
    conservation des données) restent de la responsabilité de l'établissement ;
  - une partie exige alors Internet pour tourner à pleine vitesse ;
  - avec un modèle Ollama choisi, les répliques courtes (`npc.bark`, `rag.query_rewrite`) tournent sur un modèle
    plus gros que `nano` : plus lentes.
- Une réinitialisation de mot de passe ne coupe pas les sessions ouvertes : le jeton reste valable jusqu'à son
  expiration. La désactivation, elle, coupe tout de suite.
- Un joueur exclu reste connecté au serveur de présence jusqu'à ce qu'il se déconnecte : il ne voit plus que des
  positions. L'API lui refuse tout le reste (404).
- Aucun topic nouveau : seulement des types d'audit et deux actions de `lobby.state` (annexe §D). Pour les lots 1 et
  2, `spec.py` ne change pas ; le lot 3 le change, avec l'étape de contrat de l'ADR 0016.

## Plan d'exécution

U1 à U4 sont répondues (08/12) : plus aucune étape n'attend une question. Ordre imposé par l'ADR 0014 :
- **l'étape 1 (ia-runtime) ne démarre qu'après l'étape 3c de 0014**, en cours (`ai/prompts`, `ai/evals`), qui peut
  ajouter des tâches à `ai/models.yaml` : même agent, même fichier, et ces tâches doivent recevoir la règle `override` ;
- l'étape 3b de 0014 (`godot/scenes/tools/spec_check`) ne touche aucun fichier de ce plan (l'étape 10 modifie
  `tools/flow_test`, pas `spec_check`) ;
- sur un fichier partagé avec 0014, un seul agent à la fois : `home_screen.gd` (étape 7 de 0014), `games.py` (étape 5
  de 0014) et `docs/kafka.md` (étape 6 de 0014) ;
- le lot 3 (étapes 15 à 21) vient en dernier : après les lots 1 et 2 (point de contrôle 14) et après l'étape 5 de
  0014, qui refait `PUT /layout`.

Pour les fichiers listés au d.5 « bloc par bloc », chaque agent part de notre version et y ajoute les blocs de
b8d45ad ; il ne copie jamais le fichier entier.

| # | Agent | Livrable et fichiers | Critère de fin | Après / parallèle |
|---|---|---|---|---|
| 0 | orchestrateur | U1 à U4 posées à l'utilisateur | réponses écrites dans cet ADR (fait le 08/12) | fait |
| 1 | ia-runtime | **A, moteur IA.** `ai/models.yaml` : `override` (`num_ctx`, `max_size_gb`, `cooldown_s`), `library`, `timeout_s: 10` sur `player.intent`, `npc.dialogue`, `npc.bark`, `rag.query_rewrite`. `llm/catalog.py` : `override` vrai par défaut, refusé sur `output: embedding`, `override_tasks`. `llm/configuration.py`, repris de b8d45ad : défauts `.env`, écriture atomique, relecture à la date du fichier, vue masquée, `external_host()` (annexe §A.5). `llm/model_library.py`, repris : pull Ollama seulement, un à la fois, plafond. `llm/service.py` et `openai_compat.py` : routage de l'annexe §A.3, `decision` émulée sur le remplaçant, pas de `num_ctx` vers l'API, 3 essais puis repli local, `cooldown_s`, modèle réel. `docs/ai-runtime.md` (dont : partie avec externe = Internet). Tests : `test_ai_configuration.py` repris de b8d45ad et complété, `test_openai_compat.py` adapté | `test.ps1 -Fast` vert. Tests : clé `null`, `""` et texte ; clé absente de `repr`, des journaux (caplog) et de la vue ; `override: true` refusé sur `rag.embed` ; `npc.dialogue` et `player.intent` (émulé) routés vers l'API ; `rag.embed` reste sur Ollama ; repli local sur un 503 simulé, puis appel suivant local sans essai externe pendant `cooldown_s` ; aucun `num_ctx` dans le corps envoyé à l'API ; modèle de plus de 5 Go refusé. Durée de rechargement de tev1:0.8b et qwen2.5:3b mesurée et écrite dans `docs/ai-runtime.md` | **après l'étape 3c de 0014** ; avec 2, 4 et 6 |
| 2 | moteur-jeu | `engine.close` et ses tests sur usine, finance et atelier : clôture en attente, à mi-partie et déjà finie, puis `debrief` après clôture | `test.ps1 -Fast` vert ; aucune exception sur `debrief` à 0 semaine jouée | avec 1, 4 et 6 |
| 3 | backend-api | **Lot 2, hors `games.py`.** `lobbies.py` : `close`, `DELETE`, exclusion, `removed` contrôlé dans `join`, mémoire vue par le formateur, `criteria`, `ai_external` dans `GET /lobbies/{id}`. `groups.py` : `close`, `DELETE`. `accounts.py` : `PATCH`, `password-reset`, `is_active`. Test `test_api_0015_menus.py` : 3 rôles et un autre formateur sur chaque route ; `ai_external` vu par un membre joueur | `test.ps1 -Fast` vert ; chaque code de l'annexe §C est testé | après 1 et 2 |
| 4 | assets-3d | **B, assets.** `godot/assets/fonts/` : 3 fichiers Inter et `OFL-Inter.txt`, de l'archive officielle. `godot/assets/branding/` : 3 SVG et `NOTICE.md`. Les icônes dont l'origine est retrouvée | aucun pointeur LFS (Grep `^version https://git-lfs` vide) ; `godot.ps1 -Check` vert | avec 1, 2 et 3 (U3 répondue) |
| 5 | godot-dev | **B, thème.** `common/ui_tokens.gd` (palettes, rayons, marges, polices), `common/ui.gd`, `main/login_screen.gd` (`gmix_dark`, logo inversé), logo d'en-tête | `-Check` vert, `contrast_failures()` comprise ; `-Tour` sans défaut aux 4 tailles | après 4 |
| 6 | godot-dev | **Lot 1, hors `home_screen.gd`.** `autoload/session.gd`, `autoload/app_config.gd`, nouveau `common/settings_panel.gd` (palette, plein écran), `world/hud.gd` (Réglages, Se déconnecter), `tablet/tablet.gd` (Rejeu), `world/world.gd` (outil Fiche) | `-Check`, `-Tour` et `-Flow -NoLlm` verts | après 5 ; avec 3 |
| 7 | godot-dev | **Lot 1, `main/home_screen.gd`.** Point 1 (Automatique par défaut, `advance_mode` envoyé), point 2 (« Choisir les paramètres » visible), point 7 (Profil : mot de passe), bouton Réglages | `-Check`, `-Tour` et `-Flow -NoLlm` verts | après 6 ; jamais pendant l'étape 7 de 0014 |
| 8 | backend-api | **`games.py`** : `DELETE`, `duplicate`, `archive`, `restore`, `?archived`, `ai_external` dans `/options`. **`api/routes/ai.py`** copié de b8d45ad puis adapté (annexe §A) ; routeur ajouté dans `api/main.py` (un bloc, sans `/amine/`). Tests : `test_api_0015_games.py` ; `test_api_ai.py` (3 rôles, clé jamais rendue, clé venue d'un autre poste 403, `http` 422) | `test.ps1 -Fast` vert | après 1 et 3, et après l'étape 5 de 0014 |
| 9 | godot-dev | **Lot 2, tablette et HUD.** `tablet.gd` : Mémoire agents (formateur), Pilotage (journal `debrief.log`, critères, membres avec Exclure, Clore). `hud.gd` : critères (EX-27) ; ligne « Vos messages aux agents sont traités par <hôte>. » dans la fenêtre de dialogue des PNJ quand `ai_external` n'est pas `null`. `session.gd` et réception en temps réel : actions `close` et `delete`, joueur exclu renvoyé à l'accueil | `-Check` vert ; `-Tour` sans défaut | après 3 et 6 ; avec 10 |
| 10 | godot-dev | **`home_screen.gd`.** Onglet IA admin : `main/ai_settings.gd` et `main/ai_model_library.gd` repris de b8d45ad. Mes jeux : Supprimer, Dupliquer, Archiver, Archivés. Sessions et groupes : Clore, Supprimer. Comptes : rôle, activation, réinitialisation. Bandeau `ai_external` (conception et lancement d'une session, texte du d.2). `flow_test.gd` : dupliquer puis supprimer un jeu, clore une session, exclure un joueur dans `-Roles` | `-Check` et `-Tour` verts ; `-Flow -NoLlm`, `-Flow -NoLlm -Design` et `-Flow -NoLlm -Roles` verts | après 7 et 8, et après l'étape 7 de 0014 ; avec 9 |
| 11 | devops | `.env.example` : commentaire de `LLM_PROVIDER` (valeurs par défaut quand `ai-settings.local.json` manque ; toutes les tâches sauf les embeddings, filtres compris) | `test.ps1 -Fast` vert (`test_env_example`) | avec 8 |
| 12 | pipeline-kafka | `docs/kafka.md` : types d'audit et actions `close` et `delete` (annexe §D) | les 13 types de l'annexe §D trouvés par Grep | après 8, et après l'étape 6 de 0014 |
| 13 | documentaliste | `docs/roles.md` (routes), `docs/architecture.md` (réglage IA : toutes les tâches sauf les embeddings, repli local, Internet exigé avec l'externe), `docs/prompt-projet.md` l. 33 et 36, `docs/cahier-des-attentes.md` (EX-06, EX-27, EX-29), `docs/blocages.md` (logo : accord écrit de l'auteur demandé, point ouvert), `godot/README.md` (Réglages, palettes) | Grep « Plus jamais de LLM externe » sans résultat, sauf dans l'historique | après 10 et 12 |
| 14 | qa-reviewer | **Point de contrôle des lots 1 et 2.** `test.ps1 -Integration` ; `godot.ps1 -Check`, `-Tour`, `-Flow -NoLlm`, `-Flow -NoLlm -Design` et `-Flow -NoLlm -Roles` ; `smoke.ps1`. À la main : `PUT /ai/settings` avec une clé depuis une autre IP donne 403 ; une clé de test reste absente de `gmix.audit`, des journaux de l'API et du worker, et de la base ; avec `provider = api` vers une URL injoignable, une réplique de PNJ arrive par le repli local (durée notée) | tout vert, ou les écarts écrits tels quels | après 13 |
| 15 | architecte | **ADR 0016** : contrat `ActionField` étendu (point 15, saisie des décisions, EX-14) et mode créateur (point 14, EX-18, 13 et 19) ; `game/spec.py` modifié, annexe des contrats, plan détaillé des étapes 16 à 21 | ADR 0016 accepté par l'utilisateur ; lignes de 120 caractères au plus | après 14 et après l'étape 5 de 0014 (`PUT /layout`) |
| 16 | moteur-jeu | Lot 3, moteur : d'abord le test de contrat de `SimSpec` (exemples de l'annexe 0016, `generate` à chaque borne de `limits`), puis les handlers et le pilote automatique de chaque pack pour les nouveaux `ActionField` | `test.ps1 -Fast` vert ; R4 vert pour chaque pack | après 15 |
| 17 | game-designer | Lot 3, contenus : `ai/simulation.yaml` et `ai/packs/` si l'ADR 0016 ajoute des champs de décision sourcés | sources citées ; `test.ps1 -Fast` vert | après 15 ; avec 16 si fichiers disjoints |
| 18 | backend-api | Lot 3, API : routes du mode créateur et de la saisie des décisions (selon 0016), autorisation des 3 rôles testée | `test.ps1 -Fast` vert | après 16 |
| 19 | godot-dev | Lot 3, client : mode créateur (sur `PUT /layout`), saisie des décisions dans la tablette, parcours dans `flow_test.gd` | `-Check`, `-Tour` et `-Flow -NoLlm` verts | après 18 |
| 20 | documentaliste | Lot 3 : `docs/game-design.md`, `docs/roles.md`, `godot/README.md`, EX-13, EX-14, EX-18, EX-19 | références à jour | après 19 |
| 21 | qa-reviewer | `test.ps1 -Integration` ; `godot.ps1 -Check`, `-Tour`, `-Flow -NoLlm` (avec `-Design` et `-Roles`) ; `smoke.ps1` ; écarts au point 14 expliqués | tout vert, ou les écarts écrits tels quels | en dernier |

## Réponses de l'utilisateur (2026-12-08)

- **U1. Portée de l'API externe.** Proposé : seulement la conception (recommandé). **Réponse de l'utilisateur, le
  08/12 : non.** L'API externe s'applique à toutes les tâches de ai/models.yaml, dialogues des PNJ et filtres compris,
  sauf les embeddings du RAG, qui restent locaux pour que l'index reste cohérent. Conséquences écrites au d.1, au d.2
  et dans les Conséquences : les messages des élèves sortent du PC, une partie exige Internet, repli local en cas de
  panne, signal au formateur et au joueur.
- **U2. Clé saisie sur le poste serveur seulement.** **Oui** (orchestrateur, le 08/12, sur la recommandation). En
  salle, l'API est en HTTP (d.2).
- **U3. Logo.** **Oui** (orchestrateur, le 08/12) : repris avec `NOTICE.md` ; l'accord écrit de l'auteur de la charte
  est à demander, et le point reste ouvert dans docs/blocages.md jusqu'à cet accord (d.3).
- **U4. Lot 3 après la Première version.** **Non au report** (orchestrateur, le 08/12). La Première version est
  sortie (8c7bffd, `v1.0.0`). Le lot 3 se fait dans ce chantier, en dernier, avec sa propre ADR 0016 (d.4 ; étapes
  15 à 21 du plan).
