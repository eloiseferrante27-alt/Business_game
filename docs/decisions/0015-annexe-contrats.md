# Annexe 0015 : contrats (onglet IA, charte G-MIX, menus)

Complète l'[ADR 0015](0015-onglet-ia-identite-visuelle-et-menus.md). Partout dans ce document :
- l'appelant non connecté reçoit 401 ;
- un rôle refusé reçoit 403 ;
- un formateur qui vise l'objet d'un autre formateur reçoit 404, comme pour une ressource absente.

Chaque route décrite ici publie son événement d'audit sur `gmix.audit` (§D) après le commit.

## §A Onglet IA

### A.1 Fichier `ai-settings.local.json` (racine du dépôt, ignoré par git)

```json
{
  "provider": "ollama",
  "ollama_url": "http://127.0.0.1:11434",
  "ollama_model": "",
  "ollama_key": "",
  "api_url": "https://api.mistral.ai/v1",
  "api_model": "mistral-large-latest",
  "api_key": "",
  "updated_at": "2026-12-08T10:00:00Z",
  "updated_by": "<uuid de l'admin>"
}
```

- `provider` vaut `ollama` ou `api`. Si `configuration.py` de b8d45ad emploie d'autres libellés, on garde ceux de
  b8d45ad (le client et l'API viennent de la même version) et ia-runtime corrige cette ligne.
- `ollama_model` vide signifie « Automatique (catalogue) ».
- **Fichier absent** : les valeurs viennent de `.env` (`LLM_PROVIDER=openai` donne `api` ; s'y ajoutent `OPENAI_*` et
  `OLLAMA_BASE_URL`, `OLLAMA_API_KEY`).
- **Écriture** : un fichier temporaire, puis `os.replace`.
- **Lecture** : l'API et les workers relisent le fichier quand sa date de modification change.

### A.2 `ai/models.yaml` (propriétaire : ia-runtime)

```yaml
override:                # réglage de l'admin (ADR 0015 d.1, U1)
  num_ctx: 6144          # fixe pour tout modèle Ollama choisi à l'écran (num_ctx par modèle, ADR 0003)
  max_size_gb: 5.0       # taille du fichier (Ollama /api/tags) ; vaut aussi pour les téléchargements
  cooldown_s: 120        # après un repli local, le processus reste sur le catalogue ce temps-là
library:                 # modèles proposés dans la bibliothèque
  - { name: "qwen2.5:7b", source: ollama, size_gb: 4.7, licence: "Apache-2.0", notes: "…" }
  - { name: "hf.co/<dépôt>:<quant>", source: huggingface, size_gb: 0.0, licence: "…", notes: "…" }
tasks:
  npc.dialogue: { …, timeout_s: 10 }   # par essai, service externe seulement ; idem player.intent, npc.bark,
                                       # rag.query_rewrite (latence visible en jeu). Sans timeout_s : 300 s
```

Règle `override` :
- toute tâche dont la sortie n'est pas `embedding` est remplaçable : `override` vaut vrai par défaut, y compris pour
  les tâches ajoutées plus tard (ADR 0014, étape 3c) ;
- une tâche peut s'exclure par `override: false` (aucune aujourd'hui) ;
- le catalogue refuse de se charger si `override: true` porte sur une tâche `output: embedding` (`rag.embed`), ou si
  `timeout_s` n'est pas un nombre positif. Le message d'erreur nomme la tâche.

`override_tasks` (§A.4) est la liste calculée des tâches remplaçables.

### A.3 Routage (`LLMService.resolve`)

| Tâche | `provider = ollama`, modèle vide | `provider = ollama`, modèle choisi | `provider = api` |
|---|---|---|---|
| `output: text` ou `json`, remplaçable | catalogue | `ollama_model`, `num_ctx` = `override.num_ctx` | `api_model` sur `api_url`, sans `num_ctx` |
| `output: decision` (`player.intent`, `system.ping.decision`) | catalogue (tev1, puis `fallback`) | `ollama_model`, émulation (chat contraint par schéma, `emulated: true`) | `api_model`, émulation (`response_format: json_schema`) |
| `output: embedding` (`rag.embed`) ou `override: false` | catalogue | catalogue | catalogue |

- Ollama s'adresse toujours à `ollama_url` avec `ollama_key`, embeddings et repli compris.
- `max_input_tokens` et `num_predict` (`max_tokens` côté API) s'appliquent quel que soit le remplaçant.
- **Panne** (colonne `api`, ou `ollama_model` absent) : 3 essais de `timeout_s` chacun (300 s par défaut), puis le
  modèle du catalogue pour la tâche (puis son `fallback`). Le processus garde le catalogue pour toutes les tâches
  pendant `override.cooldown_s`, puis réessaie le remplaçant. L'état du repli vit dans la mémoire du processus (API,
  chaque worker) et se perd au redémarrage.
- `ChatResult.model` (et `decide` : `model`) donne le modèle réellement utilisé : en cas de repli, c'est celui du
  catalogue. Chaque repli écrit une ligne `warning` au journal (tâche, hôte, nombre d'essais) ; la clé n'y figure pas.

### A.4 Routes `/api/v1/ai/*` (admin seulement : joueur et formateur reçoivent 403)

`AiSettingsOut` contient :
- `provider`, `ollama_url`, `ollama_model`, `api_url`, `api_model` ;
- `has_ollama_key` et `has_api_key` (booléens) ;
- `ollama_local` (booléen : `ollama_url` est-il en boucle locale ?) ;
- `override_tasks` (noms de tâches) et `updated_at`.

`AiSettingsIn` contient `provider`, `ollama_url`, `ollama_model`, `api_url`, `api_model`, `ollama_key` et
`api_key`. Pour une clé :
- `null` garde la clé enregistrée ;
- `""` l'efface ;
- un texte de 1 à 512 caractères la remplace.

| Méthode et chemin | Corps | Réponse | Codes d'erreur |
|---|---|---|---|
| `GET /ai/settings` | — | 200 `AiSettingsOut` | — |
| `PUT /ai/settings` | `AiSettingsIn` | 200 `AiSettingsOut` | 422 : `provider` inconnu, URL invalide, `api_url` hors `https` (sauf boucle locale), `api_url` ou `api_model` vide avec `api`, `ollama_model` non installé ou au-delà de `max_size_gb`. 403 : clé non vide venue d'un hôte hors boucle locale. 502 : Ollama injoignable alors qu'il faut vérifier `ollama_model` |
| `POST /ai/models` | `{provider, url, key}` (`key` `null` : clé enregistrée) | 200 `{models: [{name, size_gb}]}` (`size_gb` `null` pour une API) | 422 URL ; 403 clé venue d'un poste distant ; 502 service en erreur (message sans la clé) |
| `POST /ai/test` | `AiSettingsIn`, non enregistré | 200 `{ok, provider, model, latency_ms, reply, error}` (`reply` : 80 caractères au plus) | 422 et 403 comme pour `PUT`. Le test lance la tâche `system.ping` avec le modèle testé ; un service en panne donne `ok: false`, pas un 5xx |
| `GET /ai/model-catalog` | — | 200 `{library: [{name, source, size_gb, licence, notes, installed, allowed}], installed: [{name, size_gb}]}` | 502 si Ollama est injoignable |
| `GET /ai/model-files?repo=<owner>/<name>` | — | 200 `{files: [{quant, file, size_gb, allowed}]}` (fichiers GGUF du dépôt Hugging Face) | 422 : `repo` ne suit pas `^[\w.-]+/[\w.-]+$`. 502 : Hugging Face injoignable |
| `POST /ai/downloads` | `{source: "ollama" \| "huggingface", name}` | 202 `Download` | 409 : un téléchargement est déjà en cours. 422 : nom invalide, ou taille au-delà de `max_size_gb` |
| `GET /ai/downloads` | — | 200 `[Download]` | — |
| `POST /ai/downloads/{id}/cancel` | — | 200 `Download` (`cancelled`) | 404 inconnu ; 409 déjà fini |

`Download` contient :
- `id`, `name`, `source` ;
- `status` : `running`, `done`, `failed` ou `cancelled` ;
- `completed_bytes`, `total_bytes` (`null` si la taille est inconnue), `error`, `started_at`.

Les téléchargements vivent dans la mémoire du processus de l'API : ils sont perdus au redémarrage. Ils passent par
`/api/pull` de l'Ollama local ; pour Hugging Face, `name` vaut `hf.co/<owner>/<name>:<quant>`. Aucun fichier n'est
écrit dans le dépôt.

`GET /ai/tasks` (dans `catalog.py`) ne change pas.

### A.5 `ai_external` : `GET /api/v1/games/options` et `GET /api/v1/lobbies/{id}` (existants)

Les deux réponses gagnent `ai_external`, une chaîne ou `null`, calculée par `configuration.external_host()` :
- l'hôte de `api_url` si `provider = api` ;
- sinon, l'hôte de `ollama_url` s'il n'est pas en boucle locale ;
- sinon, `null`.

`/games/options` sert au formateur (conception, lancement d'une session) ; `/lobbies/{id}`, à tout membre du lobby,
joueur compris, pour la ligne de la fenêtre de dialogue des PNJ (ADR 0015 d.2). La valeur reflète le réglage, pas un
repli en cours : pendant un repli, les messages restent sur le poste, mais l'affichage ne change pas.

## §B Charte G-MIX v1.0 (client)

- `UiTokens.PALETTES` gagne `gmix` et `gmix_dark`. Les valeurs de chaque clé (`INK`, `MUTED`, `LIME`…, `BEZEL`)
  viennent de `ui_tokens.gd` de b8d45ad (l. 1-64 et 218-238). Couleurs de la charte : Forêt #0B3B2C, Feuille #2E7D52,
  Pousse #7BD89E, Menthe #DDF1E4, Papier #F4F7F2, Encre #10201A. `DEFAULT_PALETTE = "gmix"`.
  `contrast_failures()` doit rester vide.
- Rayons : `RADIUS_CONTROL = 6`, `RADIUS_PANEL = 10`, `RADIUS_MODAL = 12`. Les marges internes (`*_PAD`) suivent
  b8d45ad.
- Polices :

  | Constante | Fichier |
  |---|---|
  | `FONT_DISPLAY` | `res://assets/fonts/InterDisplay-Bold.ttf` |
  | `FONT_BODY` | `Inter-Regular.ttf` |
  | `FONT_BODY_BOLD` | `Inter-SemiBold.ttf` |
  | `FONT_MONO` | inchangée (DM Mono) |

  À côté des polices : `OFL-Inter.txt`. `BODY_SIZE` (18) et `MIN_SIZE` (15) ne changent pas.
- Réglages : `user://client.cfg`, section `[ui]`, clés `palette` (identifiant de palette, sauf `gmix_dark`) et
  `fullscreen` (booléen). Priorité : `--palette`, puis `GMIX_PALETTE`, puis `client.cfg`, puis `DEFAULT_PALETTE`.
- `gmix_dark` sert seulement à l'écran de connexion. `login_screen` l'applique en entrant ; à la sortie, la palette
  choisie est rétablie avant que l'accueil soit construit.
- `godot/assets/branding/` : `gmix-logo.svg`, `gmix-logo-inverse.svg`, `gmix-symbol.svg` et `NOTICE.md` (origine :
  charte G-MIX v1.0, b8d45ad ; aucune licence écrite ; hors licence du dépôt).

## §C Lot 2 des menus (API)

### C.1 Jeux (formateur propriétaire et admin)

| Méthode et chemin | Corps | Réponse | Codes et effets |
|---|---|---|---|
| `DELETE /games/{id}` | — | 204 | Voir sous le tableau |
| `POST /games/{id}/duplicate` | — | 201 `GameDetail` | Voir sous le tableau |
| `POST /games/{id}/archive` | — | 200 `GameSummary` (`archived`) | 409 si `generating`. Déjà archivé : 200 sans changement. Les sessions en cours ne sont pas touchées ; un jeu archivé ne lance plus de session (`ready_game`) |
| `POST /games/{id}/restore` | — | 200 `GameSummary` (`draft`) | 409 si le jeu n'est pas archivé. Il repasse par la vérification de 0014 pour être publié |
| `GET /games?archived=true` | — | 200 `[GameSummary]` | Seulement les jeux archivés. Défaut `false` : le comportement actuel |

`DELETE /games/{id}` :
- refusé en 409 si le jeu est `generating` (« Conception en cours : annulez-la d'abord », ADR 0014) ;
- la suppression est réelle : le jeu, ses jobs (`CASCADE`) et ses liens `game_documents` ;
- les lobbies et les groupes gardent leur spec figée, et leur `business_game_id` passe à NULL ;
- les documents du formateur restent.

`POST /games/{id}/duplicate` :
- crée un jeu `draft`, dont le créateur est l'acteur ;
- titre « Copie de <titre> », coupé à 200 caractères ;
- copie `brief`, `params`, `spec` et les liens `game_documents` ;
- `spec_version` vaut 1, et `review` est copiée sans `verification` ;
- 409 si le jeu est `generating` ou n'a pas de spec.

### C.2 Lobbies (gestionnaire = formateur du lobby ou admin ; un membre joueur reçoit 403 sur les routes de gestion)

| Méthode et chemin | Corps | Réponse | Codes et effets |
|---|---|---|---|
| `POST /lobbies/{id}/close` | — | 200 `{state}` | Voir sous le tableau |
| `DELETE /lobbies/{id}` | — | 204 | Voir sous le tableau |
| `DELETE /lobbies/{id}/members/{user_id}` | — | 204 | Voir sous le tableau |
| `GET /lobbies/{id}/npcs/{npc}/memory` (existant) | — | 200 `[{speaker, message, reply, week}]` | Gestionnaire : tous les échanges du lobby avec l'agent (100 derniers). Joueur : inchangé (ses 30 derniers), avec `speaker` en plus |
| `GET /lobbies/{id}/criteria` | — | 200 `{week, weeks_played, criteria}` | Ouvert aux membres et au gestionnaire. `criteria` a la forme de `debrief.criteria`, avec des verdicts provisoires. 409 si la partie est en attente |

`POST /lobbies/{id}/close` :
- applique `engine.close`, puis met le lobby en `closed` et arrête son serveur de partie ;
- diffuse `lobby.state`, avec l'action `{type: "close", by}` ;
- 409 si la partie est déjà terminée.

`DELETE /lobbies/{id}` :
- 409 si le lobby est `running` (« Clore la partie d'abord ») ;
- diffuse d'abord `lobby.state` avec l'action `{type: "delete"}`, puis désabonne les membres et arrête le serveur ;
- supprime en cascade les membres, la chronologie et `npc_memories`.

`DELETE /lobbies/{id}/members/{user_id}` :
- 404 si la personne n'est pas membre ; 409 pour le formateur lui-même ou un lobby `closed` ;
- partie en attente : le plan de rôles est remis à zéro, comme pour `leave` ;
- partie en cours : le rôle passe en pilote automatique (`held_roles`) ;
- `user_id` est ajouté à `lobbies.settings.removed`, et `join` répond alors 403 « Le formateur vous a retiré de cette
  partie » ;
- `lobby.members` est diffusé **avant** de désabonner la personne exclue.

Le calcul de `GET /lobbies/{id}/criteria` se fait dans un thread :

```python
(await asyncio.to_thread(engine.debrief, spec, state))["criteria"]
# shortcut: rejoue tout le débrief, extraire les finals si le temps de réponse dépasse 1 s
```

Contrat moteur (moteur-jeu), `engine.close(spec, state) -> state` (fonction pure) :
- accepte `status` `waiting` ou `running` et le passe à `finished` ; `event` passe à `None` ;
- ajoute au journal `{kind: "decision", by: "Formateur", summary: "Partie close par le formateur après N semaine(s)
  sur M"}` ;
- lève `GameRuleError` si la partie est déjà terminée ;
- `debrief` reste valide à 0 semaine jouée.

### C.3 Groupes (formateur du groupe ou admin)

| Méthode et chemin | Réponse | Codes et effets |
|---|---|---|
| `POST /groups/{id}/close` | 200 `{closed: n}` | Ferme comme `close` chaque équipe qui n'est pas terminée |
| `DELETE /groups/{id}` | 204 | 409 si une équipe est `running`. Sinon, les lobbies du groupe sont supprimés (`group_id` en `CASCADE`), avec la même diffusion `delete` |

### C.4 Comptes

`UserOut` gagne `is_active`. `GET /users` rend aussi les comptes inactifs. Aucun compte n'est jamais supprimé.

| Méthode et chemin | Corps | Réponse | Droits et codes |
|---|---|---|---|
| `PATCH /users/{id}` | `{role?, is_active?, display_name?}` (1 à 120 caractères) | 200 `UserOut` | Voir sous le tableau |
| `POST /users/{id}/password-reset` | `{password}` (`MIN_PASSWORD_LENGTH` = 8 au moins) | 204 | Même portée que `PATCH`. Met `must_change_password` à vrai. 409 sur son propre compte (utiliser `/auth/password`) |

Droits sur `PATCH /users/{id}` :
- l'admin peut modifier tous les comptes ;
- le formateur peut modifier ses joueurs (`created_by` = lui, rôle `player`), mais seulement `is_active` et
  `display_name` ; un `role` donne 403. Les autres comptes donnent 404 ;
- 409 si l'admin se retire lui-même son rôle ou se désactive, ou s'il ne resterait aucun admin actif.

La désactivation prend effet à la requête suivante, car `current_user` relit `is_active`. Une réinitialisation ne
coupe pas les jetons déjà émis.

## §D Événements (pas de topic nouveau ; `topics.py` inchangé)

- `lobby.state` (topic `gmix.game.events`) : `action.type` gagne `close` et `delete`.
- Audit (`gmix.audit`) : 13 nouveaux types, avec leurs payloads. Aucun ne porte de clé ni de mot de passe.

| Type | Payload |
|---|---|
| `ai.settings_changed` | `provider`, `ollama_host`, `api_host`, `ollama_model`, `api_model`, `has_ollama_key`, `has_api_key` |
| `ai.model_download` | `name`, `source`, `size_gb` |
| `game.deleted` | `game_id`, `title` |
| `game.duplicated` | `game_id`, `source_id` |
| `game.archived` | `game_id` |
| `game.restored` | `game_id` |
| `lobby.closed` | `lobby_id`, `week` |
| `lobby.deleted` | `lobby_id` |
| `lobby.member_removed` | `lobby_id`, `user_id` |
| `group.closed` | `group_id`, `closed` |
| `group.deleted` | `group_id` |
| `account.updated` | `user_id`, `fields` (noms des champs modifiés) |
| `account.password_reset` | `user_id` |

L'annulation d'une conception (`generation.cancelled`, `JobStatus.cancelled`) relève de l'ADR 0014, d.4 et d.5.
