# 0014 : jeu fonctionnel garanti, génération longue vérifiée et réparée

Date : 2026-12-08. Statut : **accepté** le 08/12 (U1 à U3 en fin de document). Amende l'ADR 0013 §3.2 (garde-fous,
« 2 réparations puis repli »), §3.3 et §6.5 (budget de 3 min en médiane et 10 au plus), l'annexe 0013 §5 ter
(plafond de 600 s, jouabilité « signalée, jamais bloquante ») et les critères de durée de la série V. Ne touche pas
aux principes : l'IA choisit dans des catalogues, le moteur calcule seul (ADR 0006), Kafka hors temps réel (0002),
une tâche IA par appel (0003), 3b partout (0013 U4).

## Contexte

Parole de l'utilisateur (08/12) : « le formateur ne peut pas déboguer un jeu. L'IA doit donc être sûre de générer un
monde et un business game fonctionnels, même si la génération prend plus longtemps, jusqu'à 30 min, voire plus. »

État relevé sur le code :

- `design_team.run_design` : 2 réparations par appel, puis repli de l'étape ; plafond de 600 s par job. Au contrôle
  (l. 411-440), la jouabilité en pilote automatique n'est qu'un avertissement, et une autre erreur restante lève
  `ValueError`, d'où un job `failed`. Le formateur peut donc recevoir un jeu que le pilote ne gagne pas.
- `_contradicts` (l. 484) : au premier texte que `design.fact_check` juge contraire à sa source, tout le parcours
  passe en repli, sans réparation. D'où **D3-16** : 100 % de parcours en repli en finance.
- Le worker (`workers/generation.py`) met en `failed` tout job interrompu (`recover`, l. 200) ;
  `max_poll_interval_ms` vaut 15 min ; les événements `generation.*` ne sont pas relayés au WebSocket ; un job ne
  peut pas être annulé.
- Ce qui existe sans être exigé au job : `C1`, `C8`, `C9` de `eval_audit_games`, `pack_coverage`, la couverture des
  handlers (`test_ai_config.py` l. 74). Aucune vérification que Godot charge une spec générée.
- `POST /games`, `PUT /spec` et `import` stockent toute spec que `SimSpec` accepte, même si le pilote la perd ;
  `publish` ne refait que `SimSpec`, `check_placement` et les passages.
- Mesures : `factory.design` donne 11 jeux valides sur 15 ; la grille de 576 parties sans modèle donne 0 erreur et
  0 passif gagnant (08/12).

## Options

| Option | Effet | Choix |
|---|---|---|
| A. Garder la v0 et allonger seulement le plafond | plus d'essais, mais pas de garantie : la jouabilité reste un avertissement | rejetée |
| B. Vérifier, puis refuser le jeu (job `failed`) | le formateur n'a rien et doit relancer : il « débogue » | rejetée |
| **C. Générer, vérifier, réparer en ciblant l'erreur, réessayer ; à l'épuisement, échelle de replis déterministes vérifiés** | toujours un jeu vérifié, annoncé s'il vient d'un repli | **retenue** |
| D. 7b en renfort pendant un job qui échoue | 7 à 27 s de rechargement, dialogue des PNJ délogé, 4,9 Go | rejetée (0013 U4) |

## Décision

### d.1 « Fonctionnel » : 10 contrôles, liste fermée

Un jeu est **fonctionnel** si les 10 contrôles passent sur sa spec, à sa `spec_version`. Le résultat est stocké dans
`review.verification` (contrat au d.6). Un contrôle ajouté plus tard demande un amendement de cet ADR.

| Id | Contrôle | Où (propriétaire) | Existe ? |
|---|---|---|---|
| F1 | Spec valide : `SimSpec.model_validate` | `game/spec.py` | oui |
| F2 | Couverture : chaque (module, action) de la spec a son handler (`engine._HANDLERS`, finance comprise) ; chaque critère a son indicateur dans `engine.debrief` ; chaque aléa déclaré a son effet | `game/verify.py` (moteur-jeu) | en test (`test_ai_config.py` l. 74), pas au job : à faire |
| F3 | Pilote gagnant : aucun critère « non_atteint » en pilote automatique ; en `decouverte`, tous « atteint » | `generation.autopilot_check` ; part « découverte » de `C9` | oui, mais non bloquant dans `run_design` l. 436 : à rendre bloquant ; `C9` à reprendre |
| F4 | Passif perdant : le joueur qui ne fait rien n'atteint pas tous les critères | `autopilot_check` (`passive_wins`) | oui |
| F5 | Moteur sans erreur sur toute la durée : pilote, passif, et 2 parties « au hasard » (actions valides tirées dans leurs bornes, graines 1 et 2, chaque aléa du formateur déclenché une fois) jusqu'à `finished`, sans exception, `public_state` sérialisable en JSON, sans NaN ni infini | `game/verify.py` (`random_play`) | pilote et passif oui ; hasard, aléas, NaN : à faire |
| F6 | Monde valide : `check_placement` (grilles, règles, campus) ; chaque asset posé est au catalogue sans le statut `a_sourcer` ; chaque poste et chaque PNJ a une case libre reliée à une porte de son bâtiment | `layout.check_placement` ; `verify.py` ; `layout.py` (`station_access_errors`) | placement oui ; assets par spec et accès aux postes : à faire |
| F7 | PNJ et briefings : chaque PNJ est logé dans une pièce et a un briefing non vide à chaque semaine de la partie du pilote ; chaque rôle de chaque plan de rôles (`players_min` à `players_max`) a au moins une action | `verify.py` sur `engine._briefings` et `role_plans` | à faire. Budget de jetons de `npc.dialogue` avec le plus gros briefing : test hors job (ia-runtime), sur la plus grande spec des bornes |
| F8 | Textes vrais : (a) textes conçus sans chiffre (`_text_errors`) ; (b) chaque nombre affiché dans les textes est une valeur de la spec ou du moteur (`C1`) ; (c) chaque notion citée a sa citation et chaque passage cité existe ; (d) `design.fact_check` ne trouve aucun texte conçu contraire à sa source | (a, c) `spec.py` ; (b) `verify.py` ; (d) `design_team` | a, c, d oui ; b dans l'outil d'audit seulement : à déplacer |
| F9 | Contraintes du formateur : chaque clé de `design.fixed` est tenue, ou nommée dans `design.unmet` (`C8`) | `verify.py` | dans l'outil d'audit seulement : à déplacer |
| F10 | Chargement Godot : Godot headless (`godot_console_exe`, déjà requis par `game/servers.py`) charge la spec et l'état public de la semaine 1. Monde ou campus construit, chaque asset instancié, chaque PNJ posé, le panneau de chaque module ouvert ; code 0, sinon JSON des erreurs | `godot/scenes/tools/spec_check/` (godot-dev) ; `game/godot_check.py` (moteur-jeu, sous-processus, 60 s au plus) | à faire |

Hors liste, et pourquoi. Pas de test « N graines » ni « chaque difficulté » par jeu : le hasard du moteur dépend de
`spec.seed` (`engine.py` l. 655 et 840), donc chaque lobby rejoue exactement la partie que F3 à F5 ont jouée. Une
autre graine ou une autre difficulté donne un autre jeu, vérifié à son tour (`PUT /params` passe par d.4). La
robustesse entre graines reste une mesure : la grille de 576 parties, rejouée par game-designer.

Chaque erreur est rattachée à une section (`concept`, `world`, `cast`, `journey`), comme `section_errors`, pour la
réparation ciblée. `design_pipeline.section_errors` appelle `verify` (une seule définition). F1 à F9 sont purs et
coûtent quelques secondes (mesure de l'étape 0) ; F10 coûte un processus Godot.

### d.2 La boucle de génération (`design_team.run_design`, ia-runtime)

Trois niveaux, du moins cher au plus cher, dans l'ordre des dépendances : domaine, concept, monde, personnages,
parcours. Une réparation en amont invalide l'aval, qui est refait.

1. **Réparation** (existe) : l'appel suivant reçoit la liste des erreurs exactes, 2 fois au plus par brouillon.
2. **Nouveau brouillon** (à faire) : jusqu'à 3 brouillons par étape IA. La graine dérivée vaut
   `seed + 7919 * k` ; les tâches `design.*` ont une température positive et la graine entre dans la clé du cache,
   donc le brouillon est nouveau. Le prompt reçoit aussi les erreurs des brouillons refusés.
3. **Tours de vérification** (à faire) : la spec assemblée passe F1 à F10. Si un contrôle échoue, on rouvre la
   section la plus en amont parmi les fautives, avec le message exact. Exemple : « critère otif : 82 % en pilote,
   cible 90 % » ; ou « un joueur passif gagne : ajoute le module Pilotage » ; ou pour F8d « le texte « … » affirme
   autre chose que sa source « notion : … » ; réécris-le sans rien ajouter à la source ». On fait 3 tours au plus.

Une section dont les brouillons sont épuisés passe en repli. Elle n'est plus rouverte.

**Budget** : `budget_s` = 1 800 s par défaut (30 min, réglage `gmix_design_budget_s`, 600 s au moins, modifiable par
l'admin seulement : U1). Les appels IA s'arrêtent à `budget_s - 300`. Les 5 dernières minutes servent aux
vérifications et à l'échelle de repli. Le plafond d'une étape vaut `max(60 s, 1,5 * temps IA restant / étapes IA
restantes)`, pour qu'une étape ne mange pas le budget des suivantes. Le plafond par appel reste de 60 s. Le budget
compte le temps de travail du worker, pas le temps d'arrêt (d.5). Cas nominal attendu, inchangé : 2 à 5 min.

**Épuisement : échelle de replis** (à faire ; chaque niveau est vérifié par F1 à F10, le premier vert est proposé) :

| Niveau | Contenu | Annonce au formateur |
|---|---|---|
| R0 | toutes les sections IA retenues | aucune |
| R1 | sections fautives en repli, les autres de l'IA | « Sections faites sans l'IA : … » |
| R2 | `default_params(pack)` + toutes les contraintes du formateur ; graines dérivées, 4 au plus | « Jeu de base du pack, à vos contraintes » |
| R3 | idem, ne gardant que `difficulty`, `weeks` et les joueurs ; graines dérivées, 4 au plus | « Contraintes non tenues : … » (`unmet`) |
| R4 | `default_params(pack)`, graine du jeu | « Jeu de référence du pack » |

R4 est **garanti avant livraison** : un test de moteur-jeu passe F1 à F9 sur `default_params` de chaque pack à chaque
difficulté, et `godot.ps1 -Check` passe F10 sur les mêmes specs. Si R4 échoue au job, c'est un bogue. Le job passe
alors en `failed` (« Aucun jeu vérifié n'a pu être produit ») et le jeu ne devient jamais `draft`. **Invariant** :
un jeu n'est proposé (`draft` après un job, `ready` après `POST /games`) que si `review.verification.ok` est vrai à sa
`spec_version`.

La régénération d'une section (`regenerate_section`) suit la même boucle, limitée à sa section. Si elle échoue, la
spec reste inchangée, comme aujourd'hui.

### d.3 D3-16

Une contradiction de `design.fact_check` devient une erreur de F8d, renvoyée à `design.journey` avec le texte et sa
source (niveau 1). On peut ensuite faire jusqu'à 3 brouillons, puis 3 tours de vérification. Le parcours ne passe en
repli que si tout échoue : aujourd'hui, la première contradiction suffit. Critère : en finance, 6 parcours `ia` sur
8 au moins, et 0 phrase fausse à l'audit de game-designer. Sinon, D3-16 reste ouvert et non bloquant : le parcours de
repli est vérifié, donc le jeu reste fonctionnel.

### d.4 API : la même définition sur tous les chemins (backend-api)

- `POST /games` (paramètres) : F1 à F10, avec 4 graines dérivées au plus, puis 422 « Jeu non fonctionnel » et les
  erreurs. La réponse passe de moins d'une seconde à la durée mesurée de F10 (U3).
- `PUT /spec`, `PUT /layout`, `PUT /params`, `POST /import` : F1 à F9 en synchrone. Si un contrôle échoue : 422 « Jeu
  non fonctionnel », spec inchangée. Sinon, le jeu est en `draft` et `verification` porte F10 `ok: false`, « à
  vérifier à la publication ».
- `POST /games/{id}/publish` : si `verification` manque, est rouge ou porte une autre `spec_version`, l'API refait
  F1 à F10. Échec : 409 « Jeu non vérifié » avec les contrôles en échec. F10 passe dans l'API par un sous-processus,
  un à la fois (sémaphore), 60 s au plus.
- `POST /games/{id}/job/cancel` (nouveau) : 202 `{job_id, status: "cancelled"}` ; 409 « Aucune conception en
  cours ». Droits : formateur propriétaire et admin. Le joueur reçoit 403, un autre formateur 404. Une conception
  neuve annulée passe le jeu en `failed` avec `review.error` « Conception annulée » (U2). Une régénération annulée
  remet le jeu en `draft`, avec sa spec d'avant.
- `GET /games/{id}/job` gagne `elapsed_s`, `budget_s`, `resumes`, `draft` (brouillon de l'étape en cours), et à la fin
  `verification`.
- `JobStatus` gagne `cancelled` (migration : `ALTER TYPE job_status ADD VALUE`).
- Les jeux `ready` existants ne sont pas revérifiés d'office. Leur prochaine modification passe par d.4.

### d.5 Jobs longs : Kafka, reprise, annulation, notification (pipeline-kafka)

- **Kafka** : `max_poll_interval_ms = (budget_s + 900) * 1000` pour le worker `generation`. Un worker mort est
  détecté par son `session_timeout`, pas par ce délai. La prise du job reste atomique en base (`status = queued`),
  donc un message relivré est ignoré.
- **Reprise** : `recover()` ne met plus le job en échec. Il le repasse en `queued`, incrémente `request.resumes` et
  republie `generation.requested` (même `job_id`). Au-delà de 2 reprises, le job passe en `failed`, avec « Conception
  interrompue deux fois ». `request.spent_s`, mis à jour à chaque progression, donne le budget restant. Le cache LLM
  (clé = tâche, modèle, messages, schéma, graine ; orchestration déterministe) rejoue sans GPU les appels déjà faits :
  aucune table de points de reprise. Un redémarrage de l'API ne touche pas le job : le relais se reconnecte, et Godot
  relit `GET /games/{id}/job`.
- **Annulation** : une tâche du worker lit le statut du job toutes les 5 s. Sur `cancelled`, elle annule la tâche de
  conception. La requête Ollama en cours est coupée, car la connexion se ferme. Elle émet ensuite
  `generation.cancelled`. Délai : 10 s au plus.
- **Notification** : `GENERATION_EVENTS` entre dans `RELAYED_TOPICS` (`api/ws.py`). `hub.dispatch` n'envoie qu'au
  `client_id` du demandeur, déjà porté par l'enveloppe. Si le formateur est connecté, Godot affiche un bandeau de fin.
  Sinon, l'accueil liste ses jeux en `generating` (progression, temps écoulé sur le budget, bouton « Annuler ») et ses
  jeux en `draft` (bandeau R1 à R4 s'il y a lieu).

Événements (`docs/kafka.md`, sans nouveau topic) :

| Type | Ajouts au payload |
|---|---|
| `generation.requested` | `budget_s` ; `resumes` (0 à la création) |
| `generation.progress` | `draft` (1 à 3), `round` (tour de vérification, 0 à 3), `elapsed_s`, `budget_s` |
| `generation.completed` | `level` (0 à 4), `verification` (d.6) |
| `generation.cancelled` (nouveau) | `job_id`, `game_id`, `by` (id de l'auteur) |
| `generation.failed` | inchangé ; seulement si R4 échoue, après une exception imprévue ou après 2 reprises |

### d.6 Contrat `Verification` (à écrire dans `game/spec.py`, étape 1 du plan)

```python
CheckId = Literal["F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10"]
class CheckResult(BaseModel):
    ok: bool
    section: Section | None = None               # section à réparer ; None si le contrôle passe
    errors: list[str] = Field(default_factory=list, max_length=20)   # français, 300 caractères au plus chacune
    ms: int = Field(ge=0)
class Verification(BaseModel):
    version: Literal[1] = 1
    spec_version: int | None = None              # None avant le premier enregistrement
    checks: dict[CheckId, CheckResult]           # les 10 clés exactement : « contrôles manquants : F10 »
    ok: bool                                     # == tous les contrôles ok : sinon « ok incohérent »
    level: Literal[0, 1, 2, 3, 4] = 0            # R0 à R4
    rounds: int = Field(default=0, ge=0, le=3)
    drafts: dict[Section, int] = Field(default_factory=dict)   # brouillons utilisés par section
    ms: int = Field(ge=0)
```

Stocké dans `business_games.review["verification"]` et `generation_jobs.usage["design"]["verification"]`. La spec ne
change pas. `topics.py` ne change que dans la docstring de `GENERATION_EVENTS` (« relayé au WebSocket du
demandeur »).

Exemples (test de l'étape 2) :

1. 10 contrôles `ok`, `level` 0 : valide ; `model_dump` puis relecture, sans clé perdue.
2. Sans `F10` : « contrôles manquants : F10 ». `ok: true` avec `F3` en échec : « ok incohérent ».
3. 21 erreurs, ou une erreur de 301 caractères : erreur. `level: 5`, `rounds: 4` ou `section: "monde"` : erreur.
4. `generate` à chaque borne de `limits` (min, max, défaut de chaque clé, puis toutes au max) pour `usine` et
   `finance_entreprise` : `SimSpec` relit la spec sans clé perdue ni exception ; les fixtures de
   `godot/scenes/tools/fixtures/` restent valides.

## Conséquences

- **Positives** : aucun jeu proposé sans les 10 contrôles, quel que soit le chemin (IA, paramètres, retouche,
  import). Un repli est annoncé, jamais silencieux. Une conception survit au redémarrage du worker, peut être annulée
  et se suit hors de l'écran. D3-16 a une voie de sortie mesurée.
- **Durée** : nominal de 2 à 5 min ; plafond de 30 min. EX-41 (« 3 min en médiane, 10 au plus ») est remplacée par
  « 100 % de jeux vérifiés, médiane sous 6 min, maximum sous 30 min ». `POST /games` s'allonge de la durée de F10.
- **VRAM** : inchangée. Le 3b (2,3 Go) et `embeddinggemma` (0,7 Go) restent chargés pendant tout le job, sans 7b ni
  bascule. Il y a un job à la fois (1 partition, 1 worker) ; les autres attendent, avec leur place dans la file.
  **Risque** : pendant 30 min, des appels de conception sont devant les dialogues des PNJ d'une séance en cours. La
  latence p95 du dialogue est mesurée pendant un job (étape 7) ; si elle dépasse le budget de `docs/ai-runtime.md`,
  devops passe `OLLAMA_NUM_PARALLEL=2`, soit environ 0,25 Go de cache KV de plus pour le 3b à 6 144 jetons.
- **RAM** : F10 lance un Godot headless de 0,3 à 0,5 Go pendant moins de 20 s, un seul à la fois (worker ou API).
  Mesuré à l'étape 0 : pic total sous 14 Go, avec Docker, l'API, le client Godot et Ollama.
- **Coût des mesures** : une commande de l'agent dure moins de 10 min, mais un job peut durer 30 min. La série se
  joue donc par le vrai chemin (API, Kafka, worker lancé par `start.ps1`) : `--submit` met les cas en file, puis
  `--collect` relit les résultats en base, sans attente active. Environ 24 cas de 2 à 5 min, soit 1 à 2 h de GPU
  réparties sur une ou deux sessions, Godot fermé (règle du §10 de l'annexe 0013). Les replis, les reprises et
  l'annulation se testent avec un faux `llm` et un budget comprimé, sans GPU.
- **Risques** : le temps de F1 à F9 sur la plus grosse spec (3 bâtiments, 3 produits, 4 clients, expert) n'est pas
  encore mesuré. S'il dépasse 10 s, les retouches synchrones de d.4 passent par un job, sur décision de
  l'architecte. Le cache LLM doit rester actif dans le worker, sinon une reprise refait tous les appels. Un R4 en
  échec ne se corrige pas au job : le test d'avant livraison est la garantie.

## Plan d'exécution

| # | Agent | Livrable et fichiers | Critère de fin et mesure | Après / parallèle |
|---|---|---|---|---|
| 0 | qa-reviewer | Référence, sans fichier : nombre de tests de `test.ps1 -Integration` ; durée de `autopilot_check` sur la plus grosse spec usine et sur finance ; durée de `godot.ps1 -Check` ; durée de `-Flow -Design` ; pic de RAM pendant un job | les nombres relevés | en premier |
| 1 | architecte | `game/spec.py` (`CheckId`, `CheckResult`, `Verification` du d.6) ; docstring de `GENERATION_EVENTS` dans `messaging/topics.py` | Grep `^.{121,}` vide | après accord (U1 à U3) |
| 2 | moteur-jeu | `backend/tests/test_0014_contract.py` : exemples 1 à 4 du d.6 | `test.ps1 -Fast` vert | après 1 |
| 3a | moteur-jeu | `game/verify.py` (F1 à F9, `random_play`, rattachement aux sections, candidats R2 à R4) ; `layout.py` (`station_access_errors`) ; `game/godot_check.py` (F10) ; `section_errors` qui appelle `verify` ; `tests/test_verify.py` : une mutation en échec par contrôle, et R4 vert pour chaque pack à chaque difficulté | `test.ps1 -Fast` vert ; F1 à F9 en 10 s au plus sur la plus grosse spec (durée écrite) | après 2 ; avec 3b, 3c |
| 3b | godot-dev | `godot/scenes/tools/spec_check/spec_check.gd` et `.tscn` (headless, `--spec=`, `--state=`, JSON des erreurs, code 0/1) ; `godot.ps1 -Check` le passe sur les fixtures et sur la R4 de chaque pack | code 0 sur chaque fixture ; code 1 et message sur une fixture à asset inconnu ; 20 s au plus par spec | après 2 ; avec 3a, 3c |
| 3c | ia-runtime | `ai/prompts/design.journey.md` et `factory.design.md` (consignes de réparation : contradiction et source, critère manqué, passif gagnant ; anciennes versions dans `history/`) ; `ai/evals/design.reliability.jsonl` : les 12 cas V, 8 cas finance, 4 cas piégés (contraintes contradictoires, injection, brief vide de sens, brief en anglais) | `test.ps1 -Fast` vert (budgets de jetons) | après 2 ; avec 3a, 3b |
| 4 | ia-runtime | `llm/design_team.py` : brouillons, plafond par étape, tours de vérification, F8d en réparation, échelle R1 à R4, `budget_s`, annulation propre ; `tests/test_design_team.py` avec un faux `llm` (toujours invalide, toujours en dépassement de délai, contradiction permanente, R4 forcé) | `test.ps1 -Fast` vert ; chaque cas rend `verification.ok` avec un budget comprimé à 5 s | après 3a, 3c ; avec 5 |
| 5 | backend-api | Migration `cancelled` ; `api/routes/games.py` (d.4 : `POST /games`, `PUT`, `import`, `publish`, `job/cancel`, champs du job) ; `api/ws.py` (`RELAYED_TOPICS`) ; `tests/test_api_0014.py` (3 rôles sur `cancel`, 422 et 409 de d.4, `publish` refusé sans vérification) | `test.ps1 -Fast` vert | après 3a ; avec 4 |
| 6 | pipeline-kafka | `workers/generation.py` (reprise, `spent_s`, veille d'annulation, `max_poll_interval_ms`, événements de d.5, `draft` seulement si vérifié) ; tests du worker ; `docs/kafka.md` | `test.ps1 -Integration` vert ; worker arrêté pendant un job puis relancé : job repris et réussi ; annulation en 10 s au plus | après 4, 5 |
| 7 | godot-dev | `main/home_screen.gd`, `draft/draft_screen.gd` : temps écoulé sur budget, bouton « Annuler », liste des conceptions en cours, bandeau de fin (WebSocket), annonce R1 à R4 ; `flow_test.gd` : parcours D avec annulation | `godot.ps1 -Check`, `-Tour` sans défaut, `-Flow -NoLlm -Design` vert | après 6 ; avec 8 |
| 8 | ia-runtime | `gmix/tools/eval_design_reliability.py` (`--submit`, `--collect` ; refait F1 à F10 sur chaque spec stockée) ; rapport dans `ai/evals/results/design-fiabilite-<date>/` ; latence p95 de `npc.dialogue` pendant un job | 24 jeux vérifiés sur 24, 0 job `failed`, médiane sous 6 min, maximum sous 30 min ; série V gardée (8 empreintes sur 12) ; finance : 6 parcours `ia` sur 8 au moins | après 6 ; avec 7 |
| 8b | devops | `OLLAMA_NUM_PARALLEL=2` dans `scripts/start.ps1`, seulement si 8 mesure une p95 hors budget | p95 remesurée dans le budget | si besoin, après 8 |
| 9 | game-designer | Audit des 8 parcours finance et des 4 cas piégés (`docs/audits/protocole-jeux-ia.md`) ; `docs/audits/jeux-ia/*-0014.md` ; D3-16 clos ou gardé, avec les nombres | 0 phrase fausse ; chaque repli annoncé et exact | après 8 |
| 10 | documentaliste | `docs/architecture.md`, `docs/ai-runtime.md`, `docs/roles.md` (`cancel`), `docs/cahier-des-attentes.md` (EX-41 remplacée, nouvelle exigence « jeu fonctionnel garanti »), `docs/blocages.md` (D3-16), `docs/equipe/reprise.md` | Grep « 10 min au plus » sans occurrence pour la conception | après 9 |
| 11 | qa-reviewer | `test.ps1 -Integration` ; `godot.ps1 -Flow -Design`, `-Flow -NoLlm -Design`, `-Flow -NoLlm -Pack finance_entreprise`, `-Tour` ; reprise et annulation rejouées ; `smoke.ps1` ; écarts à la référence de l'étape 0 expliqués | tout vert, ou les écarts écrits tels quels | toujours en dernier |

## Décisions de l'utilisateur

Tranchées le 08/12, toutes trois selon la recommandation : U1 oui (30 min, l'admin seul peut monter le budget),
U2 oui (conception neuve annulée : jeu en `failed`), U3 oui (`POST /games` attend F10). L'étape 1 est faite le 08/12.

- U1, budget : 30 min par défaut ; l'admin peut le monter (`gmix_design_budget_s`), le formateur non. Recommandé :
  oui.
- U2, annulation d'une conception neuve : le jeu passe en `failed` (« Conception annulée »), il peut être supprimé ou
  relancé. Recommandé : oui (rien n'est perdu sans le vouloir).
- U3, `POST /games` attend F10 (quelques secondes, mesurées à l'étape 0) au lieu de répondre en moins d'une seconde.
  Recommandé : oui (sinon un jeu par paramètres serait proposé sans la preuve que Godot le charge).
