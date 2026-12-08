# 0018 : passage à l'échelle (cibles, goulots, paliers, mesures)

Date : 2026-12-08. Statut : **proposé** (questions U1 à U5 en fin de document). Prolonge les ADR 0005 (salle et
distance), 0014 (`OLLAMA_NUM_PARALLEL`, file des jobs) et 0015 (API externe). Aucun contrat n'est modifié par cet
ADR : les changements de contrat de §6 se fixent quand leur palier est décidé.

## Contexte

Question de l'utilisateur : « Comment passer le projet à l'échelle ? ». Aujourd'hui, toute la pile tourne sur un
PC portable (RTX 3060 Laptop 6 Go, 16 Go de RAM) : une API uvicorn, Kafka 4.3.1 à un broker, PostgreSQL 18 +
pgvector, RustFS, Ollama (qwen2.5:3b), un serveur Godot headless par lobby (ENet, UDP 7000-7049) et le client
exporté. La démo vise 3 à 6 joueurs en LAN (EX-05) ; EX-36 vise une vingtaine de joueurs, « à trancher après la
Première version » (docs/blocages.md 4). Le jeu à distance (WebSocket 443, TLS) est décidé (ADR 0005) mais pas fait.

## 1. Axes et cibles proposées

Une séance = un groupe d'équipes (ADR 0011, 1 à 12 équipes, une équipe = un lobby = un serveur de partie).

| Axe | Aujourd'hui | C1 : séance réelle (EX-36) | C2 : établissement | C3 : plusieurs établissements |
|---|---|---|---|---|
| (a) joueurs par partie | 3 à 6 par lobby, démo LAN | 6 par équipe, 24 par séance (4 équipes) | idem | idem |
| (b) parties simultanées | 1 séance de démo | 1 séance, 4 à 6 lobbies | 3 séances, 72 joueurs, 18 lobbies | 10 séances, 240 joueurs, 60 lobbies |
| (c) établissements, formateurs | 1 poste en salle | 1 poste en salle (LAN) | 1 établissement à distance, 5 formateurs | 3 à 5 établissements, 20 formateurs |
| (d) générations en parallèle | 1 job à la fois (0014) | 1, hors séance | 3, attente en file sous 10 min | 5, attente sous 10 min |

Niveaux de service proposés (U1), mesurés à chaque palier :

| Mesure | Cible |
|---|---|
| Réplique d'un PNJ (filtre + dialogue, de bout en bout) | p95 ≤ 3 s, max ≤ 8 s, 0 erreur 5xx |
| Action ou semaine (`gmix.game.engine` sous verrou) | p95 ≤ 300 ms |
| Ticket de présence, serveur de partie compris | ≤ 3 s au premier joueur du lobby |
| Positions (serveur de partie) | 10 Hz tenus, retard p95 ≤ 150 ms en salle, ≤ 250 ms à distance |
| Conception d'un jeu | ADR 0014 inchangé : médiane sous 6 min, maximum sous 30 min, plus l'attente en file |

## 2. Goulots actuels, chiffrés

| Brique | Constat | Chiffre | Source |
|---|---|---|---|
| IA, latence | Réplique du 3b, à chaud, Godot fermé | médiane 0,74 à 0,79 s | ai-runtime.md, séries small-A/B |
| IA, latence | Même réplique avec Godot sur le GPU | 1,5 à 2,1 s (séries perturbées, à rejouer) | ai-runtime.md l. 177 |
| IA, filtre | `player.intent` (tev1:0.8b) avant chaque réplique | ~0,1 s | ai-runtime.md |
| IA, débit | Dialogues sérialisés sur le GPU | ~1 réplique par 0,9 s, ~65 par minute | calcul (0,8 + 0,1 s) |
| IA, rafale | 24 joueurs qui parlent dans la même seconde | dernier servi à ~22 s (Godot fermé), ~50 s (ouvert) | calcul ; à mesurer |
| IA, charge moyenne | 24 joueurs, 1 message par minute chacun (hypothèse) | GPU occupé ~35 % (Godot fermé), ~70 % (ouvert) | calcul ; à mesurer |
| IA, concurrence | Un job de conception passe devant les dialogues | jusqu'à 30 min de partage du GPU | ADR 0014 conséquences |
| VRAM | 3b 2,3 Go + embeddinggemma 0,7 + tev1:0.8b 0,8 | 3,8 Go sur 6 ; `NUM_PARALLEL=2` : +0,25 Go | ADR 0014, ai-runtime.md |
| VRAM | 7b : rechargé à chaque réplique à côté du filtre | réplique médiane 21 s, p90 35 s | ai-runtime.md l. 161 |
| API, connexions | Pool SQLAlchemy par processus | 5 + 5 débordement | db/session.py l. 11 |
| API, connexions | `talk` garde sa session ouverte pendant l'appel IA | 10 dialogues en vol au plus ; au-delà, attente du pool, puis 500 après le `pool_timeout` (30 s par défaut) | api/routes/lobbies.py l. 574-614 |
| API, processus | Un seul processus uvicorn ; état en mémoire | registre des serveurs de partie (`app.state.game_servers`), limiteur de connexion | api/main.py l. 33, auth.py l. 116 |
| API, débit | Action et semaine : quelques ms de moteur | à mesurer sous charge | architecture.md flux 3 |
| Kafka | 1 broker, 1 Go ; quelques messages par action | non goulot à C1 et C2 (à confirmer) | docker-compose.yml, kafka.md |
| Kafka | `gmix.generation.commands` : 1 partition, 1 worker | jobs en série ; le k-ième attend k × 2 à 5 min | kafka.md, ADR 0014 |
| Base | 768 Mo plafonnés, index HNSW déjà posé | non goulot à C1 ; à mesurer à C2 | docker-compose.yml, models.py l. 247 |
| Serveurs de partie | Plage de ports | 50 lobbies au plus | servers.py, GAME_SERVER_PORTS |
| Serveurs de partie | RAM d'un Godot headless (mesurée pour F10) | 0,3 à 0,5 Go ; serveur de présence à mesurer | ADR 0014 conséquences |
| Serveurs de partie | 16 Go partagés (Docker ~2,5 Go, Ollama, client, éditeur) | ~10 à 15 lobbies en pratique, pas 50 | calcul ; à mesurer |
| Serveurs de partie | `presence` ne rend que `port` : le client vise l'hôte de l'API | serveurs liés à la machine de l'API | lobbies.py l. 630-642 |
| Réseau | Positions à 10 Hz, ~50 octets par joueur et par envoi (estimation) | lobby de 6 : ~18 Ko/s sortants | calcul ; à mesurer |
| Réseau | HTTP en salle, sans TLS ; UDP souvent bloqué hors salle | mots de passe et JWT en clair ; distance impossible | ADR 0005, blocages.md 5 |

Lecture : à C1, le premier goulot est l'IA (rafales de début de semaine, GPU partagé avec le client Godot et les
conceptions), puis la session gardée par `talk`. Kafka, la base et le réseau ne limitent rien avant C2.

## 3. Paliers, du moins cher au plus ambitieux

Prix : **ordres de grandeur de décembre 2026, à vérifier** chez le fournisseur avant tout achat ou location.

| Palier | Contenu | Débloque | Coût |
|---|---|---|---|
| P0 Réglages | `OLLAMA_NUM_PARALLEL=2` (ADR 0014, 8b) ; client Godot du formateur sur un autre poste que l'hôte ; pas de conception pendant une séance (consigne) ; `talk` rend sa connexion avant l'appel IA | C1 probable à 12-15 joueurs, 24 à mesurer | 0 € |
| P1 IA hors du poste | Une des trois variantes ci-dessous ; aucune ne change le code appelant (catalogue de tâches) | C1 à 24 joueurs ; base de C2 | voir ci-dessous |
| P2 API exposable | Caddy (HTTPS et WSS sur 443, ADR 0005) ; N workers uvicorn ; registre des serveurs de partie et limiteur de connexion en base | distance pour l'API ; C2 côté API | 0 € ; domaine ~10-15 €/an |
| P3 Serveurs de partie séparés | Image Docker Linux de Godot headless ; hôte de partie distinct ; transport WebSocket derrière Caddy ; `presence` rend l'hôte | > 15 lobbies ; jeu par Internet ; C2, C3 | VPS 4 vCPU / 16 Go : ~15-40 €/mois |
| P4 Kafka et workers | `gmix.generation.commands` de 1 à 3 partitions, 3 workers `worker-generation` ; place dans la file recalculée | (d) à 3 jobs, si P1 donne la capacité GPU | 0 € |
| P5 PostgreSQL | Pools dimensionnés (somme < `max_connections` - 20) ; PgBouncer en mode transaction au-delà de ~80 connexions ; 2 Go ; sauvegarde quotidienne | C3 | 0 € |
| P6 Déploiement | `docker compose` de production (API, workers, Caddy, Kafka, base, RustFS, hôte de partie) ; images construites par une CI (ruff, pytest, image) ; secrets hors dépôt | C2, C3 reproductibles | CI : offre gratuite, quota à vérifier |
| P7 Observabilité | Latences par route et par tâche IA (journal `gmix.llm` complété), retard des consommateurs (console Redpanda, déjà là), RAM des serveurs de partie | décider chaque palier sur des mesures | 0 € |

Variantes de P1 :

| Variante | Comment | Pour | Contre | Coût |
|---|---|---|---|---|
| P1a API externe (ADR 0015) | `LLM_PROVIDER=openai`, déjà codé ; embeddings restent locaux | aucune limite de GPU ; immédiat | Internet exigé ; prompts sortants (ADR 0015 d.1) ; filtres émulés : `player.intent` à remesurer (émulation du 3b : 68-75 % contre 93 % pour tev1) | ≤ 3 000 jetons d'entrée et 100 de sortie par réplique, 720 messages par séance de 24 : ~1 à 3 € par séance au plafond |
| P1b Ollama sur un serveur GPU (recommandée) | `OLLAMA_BASE_URL` + `OLLAMA_API_KEY` derrière un proxy (ADR 0005), 16 à 24 Go, `NUM_PARALLEL` 4 à 8, `OLLAMA_MAX_LOADED_MODELS` ≥ 3 | 0 ligne de code ; tev1 et embeddings gardés ; données internes ; 7b possible sans rechargement (fait clé 100 %) | serveur à administrer ; débit sous concurrence à mesurer | location 0,5-1,5 €/h ; dédié 150-400 €/mois ; carte 16 Go ~450-550 €, 24 Go d'occasion ~700-900 € |
| P1c vLLM (batching continu) | serveur compatible OpenAI, branché par `LLM_PROVIDER=openai` | meilleur débit à forte concurrence (C3) | Linux seulement ; tev1 perdu (émulé) ; embeddings sur un second service | même matériel que P1b |

Ordre recommandé : **P0, puis P1b (ou P1a si aucun GPU n'est disponible, U2), puis P2**. P3 et P6 viennent avec le
jeu à distance ; P4 seulement après P1 (sans GPU de plus, 3 workers se disputent le même GPU) ; P5 et P7 au fil
des mesures. Pour C3 : une instance par établissement (copie du déploiement P6) plutôt qu'une instance partagée,
tant qu'aucune demande ne l'impose (U4) : aucun code multi-établissement, données isolées.

## 4. Plan de mesure

Outil : `gmix.tools.eval_load` (httpx et asyncio, déjà installés, aucune dépendance ajoutée), comptes jetables
nettoyés comme `-Flow`, rapport dans `ai/evals/results/charge-<date>/` (p50, p95, max par route et par tâche, 5xx,
attente du pool). Positions : bot Godot headless (`godot/scenes/tools/presence_bot/`, N joueurs simulés par
processus, 10 Hz). Chaque série tourne au premier plan, moins de 10 min, Godot fermé sauf mention.

| Scénario | Déroulé | Critère de fin |
|---|---|---|
| S1 séance | 1 groupe de 4 équipes × 6 joueurs ; chaque joueur : une action toutes les 30 s, un message à un PNJ par minute (messages de la série A de `npc.dialogue.jsonl`) ; le formateur avance la semaine toutes les 3 min ; 10 min | réplique p95 ≤ 3 s, action p95 ≤ 300 ms, 0 erreur 5xx |
| S2 rafale | 24 messages envoyés dans la même seconde (début de semaine) | 24 réponses, max ≤ 8 s, 0 erreur 5xx |
| S3 conception pendant S1 | 1 job (C1) puis 3 jobs (P4) soumis par `eval_design_reliability --submit` | S1 tenu ; jobs vérifiés, ADR 0014 tenu |
| S4 serveurs de partie | K lobbies × 6 bots à 10 Hz, K = 5, 10, 15 (poste) puis 30 (P3) | RAM par serveur relevée ; 10 Hz tenus ; retard p95 ≤ 150 ms |
| S5 distance | S1 réduit (1 équipe) depuis un réseau extérieur (4G), via Caddy en HTTPS et WSS | mêmes seuils, retard des positions p95 ≤ 250 ms |
| S6 base | S1 × 3 (C2) avec N workers d'API | connexions < `max_connections` - 20 ; aucune attente du pool > 1 s |

Validation : P0 par S1 et S2 (`NUM_PARALLEL` 1 puis 2, client Godot sur l'hôte puis ailleurs) ; P1 par S1, S2, S3 ;
P2 par S1 et S6 ; P3 par S4 et S5 ; P4 par S3 à 3 jobs ; P5 par S6.

## 5. Ce qui ne change pas

- Règles et chiffres dans `gmix.game.engine` (fonctions pures), appelés par l'API sous verrou de ligne (ADR 0006) ;
  aucun worker de simulation.
- Le code demande une tâche de `ai/models.yaml`, jamais un modèle ; changer de serveur ou de modèle ne touche que
  `ai/models.yaml`, `.env` ou le réglage IA de l'admin (ADR 0003, 0015). Embeddings toujours locaux (ADR 0015).
- Kafka hors du temps réel 3D (ADR 0002) ; enveloppe, clés de partition et événements de docs/kafka.md inchangés.
- Autorisation des 3 rôles côté API (docs/roles.md) ; serveurs de partie toujours lancés par le backend, ticket
  signé de 60 s (ADR 0005).

## 6. Contrats à fixer plus tard (par palier)

| Palier | Contrat | Changement prévu |
|---|---|---|
| P3 | `POST /lobbies/{id}/presence` | réponse `{port, ticket}` complétée par `host` (ou `url` WebSocket) ; absent = hôte de l'API (compatible) |
| P2 | registre des serveurs de partie | table `game_servers(lobby_id PK, host, port, pid, started_at)` : un seul lanceur par lobby |
| P4 | `gmix.generation.commands` (topics.py) | 1 -> 3 partitions ; agrandissement par l'outil de Kafka (le bootstrap ne crée que les manquants) |

## 7. Plan d'exécution (si l'ADR est accepté : P0 et mesures)

| # | Agent | Fichiers | Critère de fin | Parallèle |
|---|---|---|---|---|
| 1 | backend-api | `api/routes/lobbies.py` et `game/npc.py` (`talk` : aucune connexion tenue pendant la génération ; lecture, RAG et cache en sessions courtes avant et après) ; test de 20 `talk` simultanés avec un faux `llm` lent | `test.ps1 -Fast` vert ; 20 sur 20 sans 500 avec un pool de 10 | avec 2, 3, 4 |
| 2 | ia-runtime | `gmix/tools/eval_load.py` (S1, S2, S3, S6) et ses tests (faux serveur) | `test.ps1 -Fast` vert ; S1 réduit (1 équipe, 2 min) passe | avec 1, 3, 4 |
| 3 | devops | `scripts/start.ps1` : option `-NumParallel <n>` (`OLLAMA_NUM_PARALLEL`, défaut inchangé) | `start.ps1 -NumParallel 2` : valeur lue par Ollama | avec 1, 2, 4 |
| 4 | godot-dev | `godot/scenes/tools/presence_bot/` (N bots par processus, ticket, 10 Hz, retard mesuré) | `godot.ps1 -Check` vert ; 6 bots tenus 1 min sur un lobby | avec 1, 2, 3 |
| 5 | ia-runtime | séries S1, S2, S3 à `NUM_PARALLEL` 1 et 2, client Godot sur l'hôte puis ailleurs ; rapport | rapport écrit avec les 4 combinaisons | après 1, 2, 3 |
| 6 | devops | série S4, K = 5, 10, 15 ; RAM par serveur | RAM et 10 Hz relevés par K | après 4 ; avec 5 |
| 7 | architecte | ADR 0018 : chiffres mesurés, palier P1 choisi, contrats de §6 fixés si P2 ou P3 est lancé | « à mesurer » remplacés par les rapports | après 5, 6 |
| 8 | qa-reviewer | relecture des étapes 1 à 4 | `test.ps1 -Integration` vert | après 7 |

## 8. Conséquences

- Positives : chaque palier a son coût, ce qu'il débloque et sa mesure de validation ; P0 et P1b se font sans
  changer le code appelant ; la distance reste une variante du même déploiement (ADR 0005).
- Négatives : P2 et P3 demandent du code (registre en base, transport WebSocket, image Linux de Godot) ; P1a et
  P1c dégradent le filtre des joueurs tant que `player.intent` n'est pas remesuré sur le service choisi.
- Risques : les chiffres de rafale et de RAM des serveurs de partie sont des calculs, pas des mesures ; HTTP sans
  TLS en salle expose les mots de passe sur le réseau de l'école ; un serveur GPU hébergé ou une API externe
  ajoute une dépendance à Internet pendant la séance.

## Questions à l'utilisateur

- **U1.** Niveaux de service : réplique p95 ≤ 3 s et 24 joueurs par séance (C1) conviennent-ils ?
- **U2.** IA pour C1 : serveur GPU de l'école ou loué (P1b, recommandé), ou API externe payante (P1a) ?
- **U3.** TLS en salle : accepter HTTP sur le réseau de l'école pour la démo, ou Caddy dès la salle ?
- **U4.** Plusieurs établissements : une instance par établissement (recommandé) ou une instance partagée ?
- **U5.** Hébergement de la distance (C2) : serveur de l'école, VPS loué, ou après la Première version seulement ?
