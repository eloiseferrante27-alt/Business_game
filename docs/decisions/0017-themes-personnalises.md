# 0017 : thèmes créés par l'IA à partir de la demande du formateur

Date : 2026-12-08. Statut : **proposé** (U1 à U4 en fin de document). Contrats : [annexe](0017-annexe-contrats.md).
Amende l'ADR 0014 (F8, d.9) et reformule l'exigence n° 1 (d.10). Le numéro 0016 reste réservé au lot 3 de 0015.
Ordre d'exécution choisi par l'utilisateur : 0014 et 0015 d'abord, puis ce chantier, puis la vidéo.

## Contexte

Paroles de l'utilisateur (08/12) : « si `usine.yaml` ne contient pas du tout le thème que veut le formateur, ça ne
fonctionne pas. L'IA doit pouvoir fournir le thème à partir de la demande du formateur. » Un formateur peut demander
un hôpital, un restaurant, une enseigne de distribution ou une coopérative agricole. L'IA **crée** le contenu du
thème : `usine.yaml` est le **schéma et le modèle** (structure, conventions, dépendances), pas un catalogue fermé.
Le reste de la demande :

- un fichier YAML par thème, sans dupliquer ce qui est commun avec `usine.yaml` ;
- une base des thèmes : identifiant, nom, description, hash du contenu normalisé, chemin, dates, version, statut ;
- les doublons : identique réutilisé, similaire proposé (jamais fusionné), nouveau généré puis validé ;
- des versions immuables et traçables ;
- l'intégrité sous générations simultanées.

Cadrage : un thème surcharge **n'importe quel champ, chiffres compris** ; aucune source n'est exigée. Le seul verrou
est le caractère **fonctionnel** de l'ADR 0014. Les thèmes ne passent pas par la porte `audit: a_signer`.

Existant relevé :

- **Héritage** : `spec.load_pack` (l. 1882) sait déjà dériver un pack, par `base: {pack, replace, append}`
  (`_inherit`, l. 1910, utilisé par `finance_entreprise.yaml`). Le reste est fusionné en profondeur ; une liste est
  remplacée en entier.
- **Ce qu'on choisit aujourd'hui** : `GameParams.theme` désigne un des 2 secteurs d'`usine.yaml` (`industrie`,
  `automobile`). La conception par l'IA (`factory_design.py` l. 131, `design_team`) ne fait que *choisir* dans cette
  énumération : c'est le blocage décrit par l'utilisateur.
- **Relecture en partie** : le moteur relit le pack pendant la partie (`engine.py` l. 501, `factory_game.py`
  l. 948). Le pack d'un jeu doit rester lisible à l'identique tant qu'un lobby existe.
- **Mécanismes du moteur** (`gmix.game.factory`, `engine._HANDLERS`) :
  - un flux physique : matière achetée, puis 1 à 3 lignes de 4 postes en série, contrôle, emballage, stock de
    produits finis et livraison au client ;
  - les actions `lancer_of`, `commander_mp`, `proteger_goulot`, `preventif`, `priorite_reparation`,
    `pieces_rechange`, plus les 6 actions finance ;
  - les aléas à effets `delay_risk`, `cost`, `demand`, `nonconform` et `mtbf`.
- **Assets** : `ai/assets.yaml` et la table `assets`, avec un embedding par asset (recherche déjà évaluée :
  `ai/evals/assets.retrieval.jsonl`).
- **Embeddings** : la tâche `rag.embed` (`embeddinggemma`, 768 dimensions).

## Options

| Sujet | Options | Choix |
|---|---|---|
| Forme du thème | A. secteur ajouté à `usine.themes` ; B. copie complète d'`usine.yaml` ; **C. pack dérivé `base: usine`, écrit par l'IA** | **C** : réutilise `_inherit` ; le fichier ne porte que ses différences, toute clé surchargeable (A ne change ni le vocabulaire ni les chiffres, B duplique 2 200 lignes) |
| Place dans la conception | même chaîne que `design_team` ; **en amont, chaîné au besoin** | **en amont** : un thème sert à plusieurs jeux et se réutilise ; une demande de jeu sur un thème absent enchaîne les deux jobs |
| Écriture | l'IA écrit le YAML ; **l'IA remplit des schémas JSON, le code écrit le YAML** | **schémas** : syntaxe valide par construction, ids et handlers hors de portée de l'IA (F2) |
| Stockage | dépôt git ; bucket RustFS ; **dossier local hors git, contenu aussi en base** | **`data/themes/`** : `load_pack` est synchrone et relu en partie ; RustFS ajouterait réseau et cache sans transaction ; le dépôt est du code |
| Identité d'une version | numéro dans le nom ; **adresse de contenu** | **`th_` + 12 hex du sha256** : même contenu, même fichier ; le cache de `load_pack` ne peut pas devenir faux |
| Identique | nom ou secteur ; YAML seul ; demande seule ; **demande normalisée et YAML normalisé** | **les deux hashes** (d.5) ; jamais le nom ni le secteur : deux « hôpital » peuvent n'avoir rien de commun |
| Similaire | bloquer et demander ; **proposer sans bloquer** | **proposer** : par défaut on génère ; réutiliser est un choix du formateur, avec les différences sous les yeux |
| Concurrence | verrou applicatif ; **unicité en base + verrou consultatif** | **les deux** : l'unicité empêche le doublon identique, le verrou sérialise « chercher les similaires puis créer » |

## Décision

### d.1 Un thème est un pack dérivé d'`usine`

- Le fichier YAML est **canonique** (clés triées, sans commentaire). Il contient
  `base: {pack: usine, replace: […], append: […], patch: […]}`, puis seulement les feuilles qui diffèrent
  d'`usine`.
- Toute clé est surchargeable, **sauf 4** : `id` (calculé), `version`, `engine` et `domain`. Le domaine reste
  `supply-chain` : c'est le corpus RAG des notions de flux.
- `themes` est toujours dans `replace`, avec **une seule** entrée, `principal` : c'est `GameParams.theme` d'un jeu
  du thème.
- Nouveau mode d'héritage **`patch`** : des chemins pointés (`departments`, `modules.pilotage.actions`, `alerts`…)
  désignent des listes d'objets à `id`, fusionnées élément par élément. On renomme ainsi un département sans
  recopier la liste. Un `id` inconnu de la base est une erreur.
- Nouvelle clé **`lexicon`** (liste fermée, annexe §A) : le mot du métier pour chaque terme générique du moteur
  (produit, matière, ordre de fabrication, ligne, poste, palette, client, fournisseur, site…).
- La normalisation retire les feuilles égales à la base : coller une valeur d'`usine` ne change pas le hash.
- Identifiant de pack : `th_<12 hex>`, tiré du sha256 du contenu normalisé. `PackId` l'accepte, et `load_pack`
  le lit dans `GMIX_THEMES_DIR`.
- Provenance : `genere` (valeur de l'IA) et `formateur` (valeur saisie) rejoignent `ValueStatus`, avec une note
  obligatoire. Elles sont affichées (« proposé par l'IA, non sourcé ») et ne bloquent pas.
- `_pack_audit` rend `None` pour `th_…` : un thème `active` est utilisable tout de suite.

### d.2 Traduire le métier du formateur vers les mécanismes du moteur

Le moteur joue un **flux physique de transformation** : la matière est achetée, transformée en 4 étapes en série,
contrôlée, conditionnée, stockée, puis livrée. La première étape IA (`theme.frame`) cherche, dans le métier demandé,
**l'activité qui a ce flux**, puis y projette les mécanismes. Exemples attendus :

| Demande | Activité projetée | 4 étapes | Matière → produit | Client |
|---|---|---|---|---|
| hôpital | stérilisation centrale | lavage, recomposition, autoclave, contrôle | instruments souillés → boîtes stériles | blocs opératoires |
| restaurant | cuisine centrale | préparation, cuisson, refroidissement, conditionnement | denrées → barquettes | restaurants du groupe |
| distribution | entrepôt de préparation | réception, mise en stock, prélèvement, emballage | colis fournisseurs → commandes magasin | magasins de l'enseigne |
| coopérative agricole | station fruitière | lavage, calibrage, tri, mise en plateau | récolte des adhérents → plateaux | centrales d'achat |

Sections d'`usine.yaml`, et ce que l'IA génère pour un nouveau métier :

| Section d'`usine.yaml` | Pour un nouveau métier | Étape |
|---|---|---|
| `label`, `description`, `inspiration` | textes du thème | `theme.frame` |
| `lexicon` (nouveau) | mot du métier pour chaque terme du moteur | `theme.frame` |
| `themes.principal` | secteur, entreprises, client et clients en plus, fournisseurs, 1 à 3 produits (nom, catégorie, 4 opérations, matière, prix, coûts, unités par palette) | `theme.catalog` |
| `machine_types` | libellés des 4 postes, temps de cycle, MTBF, MTTR, réglage, taux de défaut (bornés, annexe §A) | `theme.catalog` |
| `departments` (`patch`) | libellé, éléments, postes ; agent : nom, métier, tâches | `theme.cast` |
| `modules`, `roles`, `extra_agents` (`patch` ou fusion) | titres, descriptions, missions, libellés des actions ; jamais d'id ni de champ | `theme.cast` |
| `events` | titres, descriptions (mêmes nombres que la base) ; effets hérités | `theme.cast` |
| `alerts`, `network.sites`, `building_archetypes` | libellés | `theme.cast` |
| `departments[].elements[].asset`, `variants` | asset du catalogue le plus proche (d.3 b) | monde, déterministe |
| `values` | entrées `theme.*` en provenance `genere` | composeur |
| `limits` | `products`, `suppliers` et `clients` calculés pour que chaque borne soit jouable | composeur |
| `world`, `grid`, `block_types`, `placement_rules`, `campus`, `zoning_rules`, `clock`, `difficulties`, `tunables`, `targets`, `criteria`, `game_rules`, `crew`, `role_plans`, `personalities`, `agent_tones`, `events_levels`, `notions`, `panels`, `tools`, `tutorial` | **hérités**. Les textes de `panels`, `tools`, `tutorial` et `autopilot` passent par le lexique (d.3 c). Les notions de flux (goulot, point de commande…) restent vraies pour tout métier de ce type | - |

### d.3 Les limites de la traduction, et ce qu'on fait quand on les atteint

- **(a) Mécanisme absent.** L'IA ne crée jamais d'action, d'effet d'aléa ni d'indicateur. Les schémas n'ont que les
  ids de la base, donc F2 tient par construction.
  - `theme.frame` rend `unmet`, 3 éléments au plus, chacun `{besoin, equivalent}`. Exemple : « prise de
    rendez-vous », équivalent « lancement des ordres au rythme de la demande ».
  - Ces éléments sont **annoncés au formateur** avant l'enregistrement (écran du thème) et rangés dans
    `review.unmet`.
  - Un métier sans flux physique (cabinet de conseil, banque de détail) reçoit l'activité de flux la plus proche du
    métier (exemple : l'atelier d'impression des dossiers) et l'annonce : « votre métier n'a pas de flux physique
    que le moteur sait jouer ; proposé : … ». Le formateur garde le dernier mot : il accepte, ou il reformule
    avant que le job ne parte (U4).
- **(b) Assets 3D.** On reste dans le catalogue `ai/assets.yaml`, aux statuts admis par F6.
  - Pour chaque élément renommé, on prend l'asset le plus proche : cosinus `rag.embed` entre le libellé et
    l'embedding de l'asset, même `role`. C'est déterministe, sans appel au modèle de dialogue.
  - Sous le seuil `θa`, on garde l'asset générique d'`usine` (repli).
  - Chaque repli est noté dans `review.assets_missing` (libellé, rôle, meilleur asset, score).
  - **Oui à une tâche « assets manquants »**, sans automatisme : `GET /themes/assets-missing` (admin) agrège les
    manques de tous les thèmes. assets-3d les traite par lot (étape 9b), selon la licence ; jamais de fabrication
    pendant un job.
- **(c) Vocabulaire des PNJ et du débrief.**
  - Les libellés du pack (départements, agents, modules, aléas) sont écrits par `theme.cast`.
  - Les phrases du moteur (`_briefings`, `debrief`, textes de pilote automatique, panneaux) passent par
    `apply_lexicon` : une substitution déterministe, mot entier, qui garde la casse, appliquée à la génération et à
    l'exécution. Les chiffres et les faits ne changent pas.
  - Les prompts `npc.dialogue` et `npc.bark` reçoivent le lexique du thème, pour que le PNJ ne parle pas de
    « machine » dans une stérilisation.

### d.4 Chaîne de génération et place de la conception par l'IA

Le thème vient **en amont** de la conception. Le job `compose_theme` (worker `generation`) déroule :

1. **`theme.frame`** (nouvelle tâche IA, 3b) : à partir de la description, l'activité projetée, le lexique, les
   textes du thème et `unmet`.
2. **`theme.catalog`** (nouvelle tâche, 3b) : produits, matières, clients, fournisseurs, postes, avec leurs chiffres.
3. **`theme.cast`** (nouvelle tâche, 3b) : départements, agents, modules, rôles, aléas, alertes, sites, archétypes.
4. **Monde** (déterministe, `rag.embed`) : assets, d.3 b.
5. **Composeur** (`gmix.game.themes.compose_overlay`, code) : il écrit la surcharge, calcule `limits` et ajoute les
   provenances `genere`. L'IA n'écrit jamais de YAML.
6. **Vérification** : `check_overlay` et `load_pack` (syntaxe et structure), puis `verify_theme`. Un thème n'est
   **enregistré que si son jeu de référence passe F1 à F10** : `default_params` du thème aux 3 difficultés, F1 à
   F9 sur chacune, et F10 une fois en `equilibre`. Le R4 de 0014 de tout jeu futur du thème est ainsi vérifié
   d'avance.
7. **Réparation** (boucle de 0014 d.2) :
   - chaque erreur est rattachée à une étape : F3, F4 et F5 à `catalog` ; F6 au monde ; F7 et F8 à `cast` ; F1 et F2
     à l'étape dont vient la clé fautive ;
   - 2 réparations par brouillon, 3 brouillons par étape, 3 tours de vérification ;
   - budget `gmix_design_budget_s` (1 800 s), commun aux jobs.

   Échelle de repli, chaque niveau vérifié F1 à F10 :

   | Niveau | Contenu | Annonce |
   |---|---|---|
   | T0 | tout de l'IA | aucune |
   | T1 | chiffres de `catalog` remplacés par ceux d'`usine` (produit et poste de même rang) | « Chiffres du modèle usine conservés » |
   | T2 | T1, avec les libellés de `cast` remplacés par ceux d'`usine` passés au lexique | « Vocabulaire simplifié » |
   | échec | job `failed`, thème `failed`, erreurs en français | « Reformulez la description » |

**Conception d'un jeu dans le thème** : `DesignRequest.pack = "th_…"`. `design_team` ne change pas de chaîne. Il
reçoit le `label`, la `description` et le lexique du thème dans le contexte de `design.concept`, et le secteur est
imposé (`fixed.theme = principal`). Le thème **alimente** le brief, il ne le remplace pas : le brief garde
l'intention pédagogique. **Demande en une fois** : `DesignRequest.theme` (une `ThemeRequest`) remplace `pack`. L'API
applique d'abord d.5. Si la demande est identique, la conception part sur le thème existant. Sinon, le job de thème
part, avec les similaires joints à la réponse. Le worker met la conception en file quand le thème réussit
(`then_design` dans `theme.requested`).

### d.5 Réutilisation : identique, similaire, nouveau

**Le nom et le secteur ne sont jamais une clé de doublon.** Deux demandes « hôpital » qui diffèrent sur les
services, la taille, les contraintes, la difficulté ou l'objectif pédagogique donnent deux thèmes distincts. La
**demande** est la `ThemeRequest` entière, hors nom : `description` (métier, services, taille), `constraints`,
`objectives`.

1. **Cas 1, identique**, sur **deux hashes**, pour deux raisons différentes :
   - **`request_sha256`**, la demande normalisée, avant génération. L'IA n'est pas déterministe d'un brouillon à
     l'autre : seul ce hash évite de régénérer, et de faire varier, un thème déjà demandé mot pour mot (formulaire
     renvoyé, double clic, deux formateurs qui partagent le même texte). On rend le thème existant (200,
     `identical`), sans rien créer ; s'il est en `failed`, on relance son job sur le même enregistrement ;
   - **`content_sha256`**, le YAML normalisé, après génération et à chaque YAML écrit à la main. Il garantit qu'un
     même contenu n'est jamais enregistré deux fois. Si le contenu existe déjà dans un thème visible, le job finit
     en `identical`, le thème neuf (encore sans version) est supprimé, et le formateur est renvoyé vers l'existant.
2. **Cas 2, similaire : on propose, on ne bloque pas.** On calcule l'embedding (`rag.embed`) du texte de toute la
   demande (`description`, `constraints` et `objectives`, étiquetés, sans le nom), avant tout verrou. Si des thèmes
   visibles ont un cosinus ≥ `θd`, la réponse 202 les joint (`similar`, 3 au plus), chacun avec **ce qui le
   distingue** de la nouvelle demande :
   - par champ, les termes propres à chaque demande (mots pleins normalisés, sans mots vides : différence
     d'ensembles, sans modèle) ;
   - l'activité projetée et les produits du thème existant.

   **Par défaut, la génération continue.** Si le formateur choisit « Utiliser ce thème à la place »
   (`POST /themes/{id}/decision {use_existing}`), le job est annulé, et le thème neuf passe en `archived` avec
   `review.replaced_by`. Jamais de fusion, jamais de réutilisation sans ce clic.
3. **Après génération**, une similarité de contenu ≥ `θc` avec un thème visible est ajoutée à `review.similar`,
   avec les différences de contenu (chemins qui diffèrent), et proposée de la même façon. Le thème est `active`.
4. **Cas 3, nouveau** : dans la même transaction, sous le verrou consultatif `gmix.themes.create`, on vérifie
   l'identique, puis on crée le thème en `generating` et le job `compose_theme`. On commit, on publie
   `theme.requested`, puis on répond 202.
5. **Seuils prudents** (mieux vaut proposer trop peu que réutiliser à tort) :
   - demande : cosinus pgvector, `θd` = 0,92 ;
   - contenu : Jaccard des paires (chemin, valeur) de la surcharge normalisée hors `base`, `θc` = 0,90 ;
   - assets : `θa` = 0,55.

   Ils sont **provisoires**, calibrés à l'étape 3d avec une priorité : **0 proposition** sur les paires « même
   secteur, demandes différentes » ; au moins 8 sur 10 paraphrases proposées. Si l'embedding échoue, la similarité
   est sautée et signalée dans `review`, sans bloquer.
6. **Portée** : thèmes visibles du demandeur (les siens et les partagés ; tous pour l'admin), hors `archived`. Le
   thème privé d'un autre formateur n'est jamais révélé (U1).

### d.6 Hash et normalisation

On travaille sur l'objet YAML, jamais sur les octets :

- chaînes en NFC, sans espace en bout, espaces internes réduits à un seul ;
- flottant entier ramené à l'entier (`38.0` → `38`) ; NaN et infini refusés ; `null` retiré ;
- listes de `base` triées sans doublon ; les autres listes gardent leur ordre ;
- feuilles égales à la base retirées.

Le hash est le `sha256` du JSON canonique (`sort_keys`, `ensure_ascii=False`, séparateurs compacts).
`request_sha256` est le sha256 de `{base, description, constraints, objectives}`, textes normalisés puis passés en
`casefold`, sans le nom. Le
fichier est le `yaml.safe_dump` canonique de l'objet normalisé : le relire redonne le même hash.

### d.7 Base, fichiers et intégrité

- Tables : `game_themes` (identité) et `game_theme_versions` (**immuables** : jamais d'`UPDATE` ni de `DELETE`,
  annexe §B). Le préfixe `game_` évite la confusion avec `Meta.ui_theme` et `godot/themes/`.
- `content` (jsonb) est **la source de vérité** ; le fichier `data/themes/th_….yaml` n'en est que la
  matérialisation.
- Ordre des opérations :
  1. écrire `th_….yaml.tmp`, `fsync`, `os.replace` ; nom tiré du contenu, donc écriture idempotente ;
  2. vérifier ;
  3. transaction : `SELECT … FOR UPDATE` du thème (numéro de version), `INSERT … ON CONFLICT (theme_id,
     content_sha256) DO NOTHING`, puis `current_version` et statut ; commit ;
  4. publier sur Kafka.
- Opérations incomplètes :
  - fichier sans ligne : `sweep_orphans` le supprime au démarrage du worker s'il a plus de 2 h ;
  - ligne sans fichier, ou fichier altéré : `ensure_files` le réécrit depuis `content` au démarrage de l'API et
    du worker, et le journalise ;
  - job interrompu : reprise de 0014 d.5 ;
  - thème resté en `generating` après un job `failed` : passé en `failed`.
- `GET /themes/{id}/versions/{n}/yaml` rend le fichier. Une collision de 12 hex entre deux contenus différents est
  refusée au commit, sans écrasement.

### d.8 Versions, jeux, droits, écran

- **Versions** : `POST /themes/{id}/versions` reçoit soit une description (job, d.4), soit un YAML écrit à la main,
  vérifié F1 à F10 en synchrone (comme `POST /games`, 0014 U3). Un contenu égal à une version du même thème la rend
  courante, sans nouvelle ligne. `POST /themes/{id}/current` réutilise une ancienne version.
- **Jeux** : `business_games.theme_version_id` (FK `RESTRICT`) et `spec.meta.pack = th_…` épinglent la version. Une
  nouvelle version ne touche ni les jeux ni les lobbies existants : leur fichier ne change jamais.
- **Droits** (annexe §C) :
  - joueur : 403 ;
  - formateur : crée ses thèmes, les lit et les modifie ; lit et utilise les thèmes partagés ; un thème privé
    d'autrui lui répond 404 ;
  - admin : tout ;
  - `shared` est réglé par le propriétaire ou l'admin.
- **Écran Godot** « Thèmes » (`main/theme_library.gd`, onglet de `home_screen.gd`) :
  - liste : nom, statut, version, partagé, nombre de jeux ;
  - création (description, contraintes, objectifs) ;
  - pendant la génération, les thèmes similaires proposés avec leurs différences et un bouton « Utiliser ce thème à
    la place » ; sans clic, la génération continue ;
  - activité projetée et `unmet` annoncés ;
  - suivi du job (bandeau de 0014) ;
  - versions : YAML en lecture, nouvelle version, « Rendre courante » ;
  - « Partager », « Archiver » ;
  - provenance « Chiffres proposés par l'IA, non sourcés » ;
  - « Créer un jeu avec ce thème ».

  Le formulaire de conception gagne un champ « Thème » : un thème existant, ou une description qui part par d.4.

### d.9 Amendement de l'ADR 0014 (F8)

- Restent **bloquants** : F8 (a) (textes conçus sans chiffre), (c) (chaque passage de document cité existe) et (d)
  (`design.fact_check` : aucune contradiction avec le moteur).
- Deviennent des **signalements** : (b) (nombres affichés retrouvés, `C1`) et une notion sans fiche (`status`
  différent de `source`).

`CheckResult` gagne `warnings` : un signalement ne rend pas `ok` faux. F6 garde le refus des assets `a_sourcer`, qui
relève de la licence. Une note datée en fin de 0014 renvoie ici.

### d.10 Exigence n° 1 reformulée

« Les jeux générés sont fonctionnels (ADR 0014, F1 à F10) et leurs textes disent la vérité du moteur. Les
connaissances sont sourcées quand une source existe ; sinon, la valeur ou la notion est marquée comme non sourcée
(provenance affichée), sans bloquer. » Documents à mettre à jour par documentaliste : `CLAUDE.md`,
`docs/prompt-projet.md`, EX-01 de `docs/cahier-des-attentes.md` et `docs/game-design.md`.

## Conséquences

- **Pour** :
  - un formateur obtient un monde de son métier, même absent d'`usine.yaml` ;
  - réutilise `_inherit`, `generation_jobs`, le worker, la vérification et la reprise de 0014, et la recherche
    d'assets par embedding ;
  - rien d'`usine` n'est dupliqué ;
  - les doublons identiques sont impossibles ;
  - chaque jeu sait de quelle version il vient ;
  - aucun topic Kafka nouveau.
- **VRAM** : rien de nouveau. Les 3 tâches tournent sur le 3b déjà chargé en conception, plus `embeddinggemma`. Il y
  a un job à la fois : un thème et une conception se suivent dans la file.
- **RAM** : F10 lance un Godot de 0,3 à 0,5 Go, un à la fois. Le cache de `load_pack` garde 128 packs au plus.
- **Contre** :
  - le moteur ne joue que des flux de transformation : un métier de service est ramené à son activité de flux la
    plus proche, et c'est annoncé ;
  - les chiffres T0 viennent de l'IA : la jouabilité est garantie, pas le réalisme ;
  - les assets restent ceux du catalogue (une stérilisation montre des machines génériques tant qu'assets-3d n'a
    rien ajouté) ;
  - deux thèmes privés de formateurs différents peuvent être identiques ;
  - les fichiers sont locaux : l'API et le worker partagent `GMIX_THEMES_DIR` (cas de `start.ps1`) ;
  - une sauvegarde de la base suffit à refaire les fichiers.
- **Risques** :
  - le 3b doit tenir 3 schémas riches (mesure à l'étape 8 ; T1 et T2 contiennent l'échec) ;
  - `apply_lexicon` peut produire des accords faux (genre, élision) : liste fermée de formes, testée ;
  - seuils et durée non mesurés (étapes 3d et 8 ; cible : médiane sous 5 min).

## Plan d'exécution

Démarre **après l'étape 21 de l'ADR 0015**, donc après tout 0014 et 0015 : `spec.py`, `games.py`, `home_screen.gd`,
`design_team.py`, `engine.py`, `workers/generation.py` et `docs/kafka.md` n'ont alors plus d'autre écrivain. Dans
ce plan, un fichier n'a qu'un agent à la fois.

| # | Agent | Livrable et fichiers | Critère de fin | Après / parallèle |
|---|---|---|---|---|
| 0 | orchestrateur | U1 à U4 posées à l'utilisateur ; réponses écrites ici ; statut « accepté » | réponses écrites | en premier |
| 1a | architecte | `game/spec.py` : annexe §A.2 et §A.3 (`PackId`, `ValueStatus`, `Notion.status`, `CheckResult.warnings`, `LexiconKey`, modèles `Theme*`, `DesignRequest.theme`, `load_pack` des `th_…`, `patch` de `_inherit`) ; `messaging/topics.py` : docstrings des types `theme.*` (annexe §D) ; note datée en fin de 0014 (d.9) | Grep `^.{121,}` vide | après 0 ; avec 1b |
| 1b | backend-api | `settings.py` : annexe §A.1 (dossier des thèmes et 3 seuils) | `test.ps1 -Fast` vert | après 0 ; avec 1a |
| 2 | moteur-jeu | `backend/tests/test_0017_contract.py` et `backend/tests/fixtures/themes/sterilisation.yaml` : exemples 1 à 10 de l'annexe §E par `SimSpec`, `Theme*` et `load_pack` ; `generate` à chaque borne de `limits` (min, max, défaut de chaque clé, puis toutes au max) pour `usine`, `finance_entreprise` et le thème fixture : sans clé perdue ni exception | `test.ps1 -Fast` vert | après 1 |
| 3a | moteur-jeu | `game/themes.py` (annexe §A.4) ; `apply_lexicon` branché dans `engine.py` (`_briefings`, `debrief`), `factory_game.py` et `factory_generation.py` (textes hérités) ; `tests/test_themes.py` : **validation YAML** (syntaxe, alias, taille, clé verrouillée, `patch` à id inconnu, `themes` à 2 entrées, action inconnue, nombres d'un aléa changés) ; **hash** (ordre des clés, espaces, `38.0`, valeur égale à la base : même hash ; relecture du fichier : même hash) ; Jaccard ; T1 et T2 ; écriture atomique ; orphelins ; fichier manquant ou altéré réécrit ; lexique (casse, pluriel, mot entier, chiffres intacts) | `test.ps1 -Fast` vert ; `verify_theme` du fixture en 60 s au plus (durée écrite) | après 2 ; avec 3b à 3e |
| 3b | backend-api | migration (annexe §B) ; `db/models.py` ; `db/themes.py` (`save_version` transactionnel, déclencheur d'immuabilité, recherche des similaires visibles) | `test.ps1 -Fast` vert ; `alembic upgrade` puis `downgrade` propres | après 2 ; avec 3a, 3c, 3d, 3e |
| 3c | ia-runtime | `ai/models.yaml` : `theme.frame`, `theme.catalog`, `theme.cast` (3b, sorties `ThemeFrame`, `ThemeCatalog`, `ThemeCast`, température positive, 60 s) ; 3 prompts dans `ai/prompts/` ; `llm/theme_team.py` (3 étapes, réparation par erreurs exactes, brouillons, T0 à T2, budget) ; `ai/evals/theme.compose.jsonl` : 16 demandes (les 4 du d.2, 8 autres métiers, 2 sans flux physique, 2 piégées : injection, anglais) ; budget de jetons testé | `test.ps1 -Fast` vert ; faux `llm` : T1 et T2 atteints et vérifiés | après 2 ; avec 3a, 3b, 3d, 3e |
| 3d | rag-knowledge | `rag/themes.py` (embedding de la description ; cosinus des thèmes visibles ; `match_assets` par rôle avec `θa`) ; `ai/evals/themes.similarity.rag.jsonl` (40 paires : 10 paraphrases équivalentes, 15 « même secteur, demandes différentes » dont 5 hôpitaux, 15 sans rapport) ; `ai/evals/themes.assets.rag.jsonl` (40 libellés de métiers → asset attendu ou repli) ; calibration de `θd`, `θc`, `θa` | 0 proposition sur les 30 paires différentes ; au moins 8 paraphrases sur 10 proposées ; assets : 0 asset de mauvais rôle ; seuils transmis à l'architecte (annexe §F) | après 2 ; avec 3a, 3b, 3c, 3e |
| 3e | devops | `.gitignore` (`/data/`) ; `.env.example` (`GMIX_THEMES_DIR`) ; `scripts/godot.ps1 -Flow -Themes` | `test.ps1 -Fast` vert | après 2 ; avec 3a à 3d |
| 4 | backend-api | `api/routes/themes.py` (annexe §C) ; `api/main.py` (routeur, `ensure_files` au démarrage) ; `api/routes/games.py` (thème visible et `active` sur `POST /games`, `designs`, `PUT /params` ; `DesignRequest.theme` (d.4) ; `theme_version_id` ; `options?theme=` ; `_pack_audit` à `None` pour `th_…`) ; `tests/test_api_themes.py` : **création** (202), **doublon strict** (même demande, nom différent : 200 `identical`, aucune ligne ; même nom, demande différente : 202, nouveau thème), **similaires** (faux embedder : **deux demandes « hôpital » différentes** (services, taille, objectifs) donnent 2 thèmes et 0 proposition ; **deux demandes reformulées équivalentes** donnent 202 avec 1 proposition et ses différences ; sans clic, le second thème est généré ; `decision use_existing` : job annulé, thème neuf `archived`, thème existant inchangé, jamais fusionné), **réutilisation** (`current` ; jeu sur thème réutilisé), **versions** (YAML v2 ; v1, son fichier et le jeu de v1 inchangés ; `GET …/1/yaml`), **erreurs** (422 YAML, 422 F1 à F9 ; joueur 403, autre formateur 404) ; `tests/test_themes_concurrency.py` (intégration, PostgreSQL réel) : **générations simultanées** (10 `POST` identiques : 1 thème ; 10 `save_version` du même contenu : 1 version ; 2 demandes équivalentes simultanées : 2 thèmes, la seconde reçoit la première en `similar`) | `test.ps1 -Integration` vert | après 3a, 3b, 3d |
| 5 | pipeline-kafka | `workers/generation.py` : `theme.requested` (via `theme_team`), monde, composeur, vérification, `save_version`, cas 1 et 2 après génération, `then_design`, reprise et annulation (0014 d.5), `sweep_orphans` et `ensure_files` au démarrage ; `docs/kafka.md` (annexe §D) ; tests avec faux `llm` : création, contenu identique (thème neuf supprimé), contenu similaire (proposé, thème `active`), T2 forcé, échec, reprise après arrêt, `then_design` enchaîné, orphelin nettoyé | `test.ps1 -Integration` vert ; worker arrêté pendant un job de thème puis relancé : job repris et réussi | après 3c, 4 |
| 6 | ia-runtime | `llm/design_team.py` (thème et lexique dans `design.concept`, `fixed.theme` imposé) ; `ai/prompts/npc.dialogue.md` et `npc.bark.md` (lexique du thème) ; tests avec faux `llm` | `test.ps1 -Fast` vert ; budget de jetons de `npc.dialogue` tenu avec le plus long lexique | après 5 ; avec 7 |
| 7 | godot-dev | `main/theme_library.gd` (+ scène) ; onglet dans `main/home_screen.gd` ; champ « Thème » des formulaires des paramètres et de la conception ; `tools/flow_test.gd` : parcours T (YAML fixture en `-NoLlm`, description en LLM, similaire, version 2, jeu créé et joué une semaine) | `godot.ps1 -Check`, `-Tour` sans défaut, `-Flow -NoLlm -Themes` vert | après 5 ; avec 6 |
| 8 | ia-runtime | `gmix/tools/eval_themes.py` (`--submit`, `--collect`, comme 0014) : les 16 demandes par le vrai chemin ; latence p95 de `npc.dialogue` avec lexique ; rapport dans `ai/evals/results/themes-<date>/` | 16 thèmes vérifiés sur 16 ; T0 ≥ 10/14 hors piégés ; 2 sans flux physique annoncés ; médiane sous 5 min, maximum sous 30 min | après 6, 7 |
| 9 | game-designer | audit de 4 thèmes T0 (hôpital, restaurant, distribution, coopérative) et de 2 jeux joués : projection juste du métier, textes et PNJ fidèles au moteur, `unmet` honnête, provenance `genere` affichée ; `docs/audits/themes-0017.md` | 0 phrase contraire au moteur ; défauts écrits | après 8 ; avec 9b |
| 9b | assets-3d | `GET /themes/assets-missing` après l'étape 8 : les 5 manques les plus fréquents importés ou fabriqués si la licence le permet (`ai/assets.yaml`, `godot/assets/`) | `assets.ps1 -SyncDb` et `godot.ps1 -Check` verts ; manques restants listés | après 8 ; avec 9 |
| 10 | documentaliste | `CLAUDE.md`, `docs/prompt-projet.md`, EX-01 et nouvelle exigence « thèmes » de `docs/cahier-des-attentes.md`, `docs/game-design.md` (d.10) ; `docs/architecture.md`, `docs/roles.md`, `docs/ai-runtime.md`, `godot/README.md`, `docs/equipe/reprise.md` | Grep de l'ancienne formulation de l'exigence n° 1 sans résultat hors historique | après 9, 9b |
| 11 | qa-reviewer | `test.ps1 -Integration` ; `godot.ps1 -Check`, `-Tour`, `-Flow -NoLlm -Themes`, `-Flow -Themes` ; `smoke.ps1` ; à la main : fichier de thème supprimé puis API relancée (fichier refait), worker tué pendant un job de thème (repris), même demande envoyée deux fois (1 seul job), deux demandes « hôpital » différentes (2 thèmes, aucune proposition) | tout vert, ou écarts écrits tels quels | toujours en dernier |

## Décisions de l'utilisateur (à poser, étape 0)

- **U1, partage** : un thème partagé est lisible et utilisable par tous les formateurs, et modifiable par son
  propriétaire et l'admin. La recherche de doublons ne voit que les thèmes visibles. Recommandé : oui (la
  confidentialité d'un formateur prime sur la chasse aux doublons entre thèmes privés).
- **U2, YAML écrit à la main** par le formateur (toute clé sauf 4, vérifié F1 à F10). Recommandé : oui, pour le
  formateur et l'admin.
- **U3, seuils prudents et provisoires** (0,92 demande, 0,90 contenu, 0,55 assets), recalibrés à l'étape 3d :
  aucune proposition sur des demandes du même secteur qui diffèrent, quitte à manquer quelques paraphrases.
  Recommandé : oui.
- **U4, métier sans flux physique** : le thème est généré sur l'activité de flux la plus proche, annoncée. Le
  formateur peut refuser, puis reformuler. Recommandé : oui (l'autre voie est un nouveau moteur de service, hors de
  ce chantier).
