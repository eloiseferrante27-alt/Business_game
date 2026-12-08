# Annexe de l'ADR 0017 : contrats des thèmes

Date : 2026-12-08. À appliquer à l'étape 1 du plan (architecte : `spec.py`, `topics.py` ; backend-api :
`settings.py`), après l'étape 21 de l'ADR 0015. Rien de ce fichier n'est encore dans le code.

## §A Contrats Python

### §A.1 `backend/gmix/settings.py` (backend-api, étape 1b)

```python
gmix_themes_dir: Path = REPO_ROOT / "data" / "themes"   # GMIX_THEMES_DIR ; hors git (.gitignore : /data/)
gmix_theme_similar_request: float = 0.92    # θd, cosinus de la demande ; calibré à l'étape 3d (§F)
gmix_theme_similar_content: float = 0.90    # θc, Jaccard du contenu
gmix_theme_asset_match: float = 0.55        # θa, cosinus libellé -> asset
```

### §A.2 `backend/gmix/game/spec.py` (architecte, étape 1a)

```python
ValueStatus = Literal["source", "calibre", "exemple", "genere", "formateur"]  # genere : IA ; formateur : saisi
THEME_PACK_PATTERN = r"^th_[0-9a-f]{12}$"   # "th_" + 12 premiers hex du sha256 du contenu normalisé
PackId = Annotated[str, Field(pattern=r"^([a-z_]{2,30}|th_[0-9a-f]{12})$")]
# GameParams.pack, Meta.pack, DesignRequest.pack : Code -> PackId (aucun autre champ ne change de type)
THEME_BASES = frozenset({"usine"})
THEME_LOCKED_KEYS = frozenset({"id", "version", "engine", "domain"})
THEME_SECTOR = "principal"                  # seule entrée de `themes` d'un thème ; GameParams.theme de ses jeux
LexiconKey = Literal["machine", "matiere", "produit", "ordre", "ligne", "palette", "usine", "lot", "client",
                     "fournisseur"]  # termes génériques du moteur ; formes reconnues : themes.LEXICON_FORMS
ThemeStatus = Literal["generating", "active", "archived", "failed"]
ThemeText = Annotated[str, Field(min_length=2, max_length=60)]   # nom ou libellé ; sans chiffre (forbidden_in_text)


class LexiconEntry(BaseModel):
    singular: ThemeText
    plural: ThemeText
    feminine: bool = False                      # accords du lexique (« la », « une », participes)
    abbr: str | None = Field(default=None, min_length=1, max_length=6)   # remplace MP, PF, OF ; None : forme longue


class Notion(BaseModel):                        # existant, un champ ajouté
    ...
    status: ValueStatus = "source"              # autre que source : `citation` dit « non sourcée » et pourquoi


class CheckResult(BaseModel):                   # existant (ADR 0014 d.6), un champ ajouté (ADR 0017 d.9)
    ...
    warnings: list[str] = Field(default_factory=list, max_length=20)  # signalements : n'entrent pas dans `ok`


class ThemeRequest(BaseModel):
    """Corps de POST /themes. `name` n'entre ni dans le hash ni dans la similarité (d.5)."""
    name: str = Field(min_length=3, max_length=80)
    description: str = Field(min_length=20, max_length=2000)            # métier, services, taille
    constraints: str | None = Field(default=None, max_length=1000)
    objectives: str | None = Field(default=None, max_length=1000)       # objectifs pédagogiques
    base: Literal["usine"] = "usine"


class ThemeVersionRequest(BaseModel):
    """Corps de POST /themes/{id}/versions : une nouvelle demande (job) OU un YAML écrit à la main (synchrone)."""
    request: ThemeRequest | None = None
    yaml: str | None = Field(default=None, min_length=10, max_length=65536)
    note: str = Field(min_length=3, max_length=300)
    # validateur : exactement un des deux, sinon « une demande ou un YAML, un seul »


class ThemeDecision(BaseModel):
    action: Literal["use_existing"]
    existing_theme_id: uuid.UUID


class ThemePatch(BaseModel):
    name: str | None = Field(default=None, min_length=3, max_length=80)
    shared: bool | None = None


class ThemeUnmet(BaseModel):
    need: str = Field(min_length=3, max_length=120)          # ce que demande le formateur et que le moteur ne joue pas
    equivalent: str = Field(min_length=3, max_length=120)    # mécanisme existant le plus proche


class ThemeFrame(BaseModel):
    """Sortie de theme.frame : l'activité de flux projetée et les textes du thème (d.2)."""
    activity: str = Field(min_length=3, max_length=80)
    label: str = Field(min_length=3, max_length=40)
    description: str = Field(min_length=20, max_length=300)
    steps: list[ThemeText] = Field(min_length=4, max_length=4)          # rangs 1 à 4 des postes en série
    material: ThemeText
    product_family: ThemeText
    client_kind: ThemeText
    supplier_kind: ThemeText
    lexicon: dict[LexiconKey, LexiconEntry] = Field(default_factory=dict)
    unmet: list[ThemeUnmet] = Field(default_factory=list, max_length=3)
    no_physical_flow: bool = False              # vrai : activité de flux la plus proche, annoncée (d.3 a, U4)
    # validateur : forbidden_in_text sur chaque texte (sauf unmet) : « texte du thème : pas de chiffre »


class ThemeSupplier(BaseModel):
    name: ThemeText
    city: ThemeText
    profile: Literal["rapide", "standard", "economique"]


class ThemeProduct(BaseModel):
    name: ThemeText
    category: ThemeText
    operations: list[ThemeText] = Field(min_length=4, max_length=4)     # sur m1, m2, m3, m4 dans l'ordre
    mp_name: ThemeText
    mp_suppliers: list[tuple[ThemeText, ThemeText]] = Field(min_length=3, max_length=3)  # (nom, ville) par profil
    price: float = Field(gt=0, le=100_000)
    cost: float = Field(gt=0, le=100_000)       # coût de transformation par unité
    mp_cost: float = Field(gt=0, le=100_000)
    units_per_pallet: int = Field(ge=1, le=1000)


class ThemeMachine(BaseModel):
    label: str = Field(min_length=3, max_length=60)
    cycle_min: float = Field(ge=0.1, le=240)
    mtbf_h: float = Field(ge=1, le=2000)
    mttr_h: float = Field(ge=0.05, le=48)
    setup_min: float = Field(ge=0, le=240)
    defect_rate: float = Field(ge=0, le=0.3)


class ThemeCatalog(BaseModel):
    """Sortie de theme.catalog. Chiffres en provenance `genere` (values theme.chiffres, note = `note`)."""
    companies: list[ThemeText] = Field(min_length=1, max_length=3)
    client: ThemeText
    extra_clients: list[ThemeText] = Field(default_factory=list, max_length=3)
    extra_suppliers: list[ThemeSupplier] = Field(default_factory=list, max_length=5)
    products: list[ThemeProduct] = Field(min_length=1, max_length=3)    # noms uniques
    machines: dict[Literal["m1", "m2", "m3", "m4"], ThemeMachine]       # les 4 clés exactement
    note: str = Field(min_length=10, max_length=300)


class ThemeCast(BaseModel):
    """Sortie de theme.cast : chemin pointé d'une feuille texte de la base (themes.cast_paths) -> nouveau texte.
    Le schéma donné au modèle énumère ces chemins : aucun id, aucun champ, aucun effet n'est atteignable (F2)."""
    texts: dict[str, str] = Field(default_factory=dict, max_length=200)
    # check_overlay : chemin connu de cast_paths ; 300 caractères au plus ; sans chiffre, sauf `events.*.description`,
    # qui garde exactement les nombres de la base (« aléa <id> : nombres changés »)


class DesignRequest(BaseModel):                 # existant, un champ ajouté
    ...
    theme: ThemeRequest | None = None           # d.4 : thème résolu par l'API puis `pack` remplacé par th_… ;
                                                # avec `theme`, `pack` vaut la base (« usine »), sinon erreur
```

### §A.3 `load_pack` et `_inherit` (architecte, étape 1a)

- `load_pack(id)` avec `id` conforme à `THEME_PACK_PATTERN` : lit `gmix_themes_dir / f"{id}.yaml"` (absent :
  « pack inconnu : th_… ») avec `themes.parse_yaml` (§A.4). Le fichier est refusé si :
  - une clé de `THEME_LOCKED_KEYS` est présente : « clé verrouillée : <clé> » ;
  - `base.pack` n'est pas dans `THEME_BASES` ;
  - `themes` n'est pas dans `base.replace`, ou `list(own["themes"]) != [THEME_SECTOR]` ;
  - une clé de `lexicon` n'est pas une `LexiconKey`, ou une entrée refuse `LexiconEntry`.

  Ensuite : `_inherit`, `pack["id"] = id`, `_check_pack`. Le cache reste `@lru_cache` : un id `th_…` désigne un
  contenu unique, donc le cache ne peut pas être périmé.
- `_inherit` gagne `base.patch`, une liste de chemins pointés vers des listes d'objets à `id` de la base
  (`departments`, `modules.pilotage.actions`, `alerts`…). Chaque élément du fichier est fusionné en profondeur dans
  l'élément de même `id`. Erreurs :
  - « base patch <chemin> : id inconnu <x> » ;
  - « base patch <chemin> : pas une liste d'objets à id » ;
  - un chemin à la fois dans `patch` et dans `replace` ou `append`.
- `_check_world_keys` accepte `genere` et `formateur` comme statut de provenance, avec une note.

### §A.4 `backend/gmix/game/themes.py` (moteur-jeu, étape 3a) : signatures

```python
LEXICON_FORMS: dict[LexiconKey, tuple[str, ...]]  # formes génériques reconnues (« machine », « matière première »…)
def parse_yaml(text: str) -> dict[str, Any]       # safe ; ancre, alias et étiquette refusés ; 64 Ko ; profondeur 12
def normalize(overlay: dict, base: dict) -> dict   # d.6 ; retire les feuilles égales à la base
def content_sha256(normalized: dict) -> str        # sha256 du JSON canonique
def request_sha256(req: ThemeRequest) -> str       # {base, description, constraints, objectives}, casefold, sans nom
def request_text(req: ThemeRequest) -> str         # « Métier : … Contraintes : … Objectifs : … » (embedding)
def request_differences(new: ThemeRequest, old: ThemeRequest) -> dict[str, dict[str, list[str]]]
    # {champ: {"only_new": [...], "only_existing": [...]}}, mots pleins normalisés, 10 par liste au plus
def theme_pack_id(sha: str) -> str                 # "th_" + sha[:12]
def dump_yaml(normalized: dict) -> str             # yaml.safe_dump(sort_keys=True, allow_unicode=True, width=120)
def cast_paths(base: dict) -> dict[str, str]       # feuilles texte surchargeables -> texte de la base
def check_overlay(overlay: dict) -> list[str]      # §A.3, plus les règles de ThemeCast ; français
def compose_overlay(frame: ThemeFrame, catalog: ThemeCatalog, cast: ThemeCast, assets: dict[str, str],
                    level: Literal[0, 1, 2]) -> dict   # d.2 ; limits calculés ; values theme.* en `genere`
def content_similarity(a: dict, b: dict) -> float  # Jaccard des (chemin, valeur) hors `base`
def content_differences(a: dict, b: dict) -> list[str]   # chemins qui diffèrent, 20 au plus
def apply_lexicon(text: str, lexicon: dict[str, Any]) -> str   # mot entier, casse gardée, chiffres intacts
def write_file(directory: Path, pack_id: str, text: str) -> Path   # .tmp, fsync, os.replace
def verify_theme(pack_id: str) -> Verification     # default_params x 3 difficultés : F1-F9 ; F10 en equilibre
def sweep_orphans(directory: Path, known: set[str], min_age_s: int = 7200) -> list[str]
def ensure_files(directory: Path, rows: Iterable[tuple[str, dict, str]]) -> list[str]  # (pack_id, content, sha)
```

Les assets (`assets`, élément → id d'asset) viennent de `gmix.rag.themes.match_assets` (rag-knowledge) ; le
composeur ne fait aucun appel réseau.

## §B Base (backend-api, étape 3b)

```sql
CREATE TYPE theme_status AS ENUM ('generating', 'active', 'archived', 'failed');
CREATE TABLE game_themes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name varchar(80) NOT NULL,
  description text NOT NULL, constraints text, objectives text,
  base_pack varchar(30) NOT NULL DEFAULT 'usine',
  request_sha256 char(64) NOT NULL,
  request_embedding vector(768),                    -- NULL si rag.embed a échoué (signalé dans review)
  owner_id uuid REFERENCES users(id) ON DELETE SET NULL,
  shared boolean NOT NULL DEFAULT false,
  status theme_status NOT NULL DEFAULT 'generating',
  current_version integer,
  review jsonb NOT NULL DEFAULT '{}',               -- similar, unmet, assets_missing, warnings, replaced_by, error
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_game_themes_owner_request UNIQUE (owner_id, request_sha256)
);
CREATE TABLE game_theme_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  theme_id uuid NOT NULL REFERENCES game_themes(id) ON DELETE RESTRICT,
  version integer NOT NULL CHECK (version >= 1),
  pack_id varchar(15) NOT NULL,
  content_sha256 char(64) NOT NULL,
  path varchar(255) NOT NULL,                       -- relatif à GMIX_THEMES_DIR : th_<12 hex>.yaml
  content jsonb NOT NULL,                           -- surcharge normalisée : source de vérité du fichier
  request jsonb,                                    -- ThemeRequest de cette version ; NULL pour un YAML à la main
  level smallint NOT NULL DEFAULT 0 CHECK (level BETWEEN 0 AND 2),   -- T0 à T2
  verification jsonb NOT NULL,                      -- spec.Verification du jeu de référence
  review jsonb NOT NULL DEFAULT '{}',
  change_note varchar(300),
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_theme_version UNIQUE (theme_id, version),
  CONSTRAINT uq_theme_content UNIQUE (theme_id, content_sha256),
  CONSTRAINT ck_theme_pack_id CHECK (pack_id = 'th_' || left(content_sha256, 12))
);
CREATE INDEX ix_theme_versions_content ON game_theme_versions (content_sha256);
CREATE INDEX ix_theme_versions_pack ON game_theme_versions (pack_id);
-- immuable : déclencheur BEFORE UPDATE OR DELETE qui lève « version de thème immuable »
ALTER TABLE business_games ADD COLUMN theme_version_id uuid REFERENCES game_theme_versions(id) ON DELETE RESTRICT;
ALTER TABLE generation_jobs ADD COLUMN theme_id uuid REFERENCES game_themes(id) ON DELETE CASCADE;  -- + index
```

Champs demandés par l'utilisateur → colonnes :

| Champ demandé | Colonne |
|---|---|
| identifiant | `game_themes.id` |
| nom, description | `name`, `description` (avec `constraints`, `objectives`) |
| hash du contenu | `content_sha256` de la version courante (et `request_sha256`) |
| chemin du YAML | `path` de la version courante |
| création, modification | `created_at`, `updated_at` |
| version | `current_version` |
| statut | `status` |

`GET /themes/{id}` les rend à plat.

Transaction de `save_version` (`db/themes.py`) :

1. `SELECT … FROM game_themes WHERE id = :t FOR UPDATE` ;
2. si `content_sha256` existe dans un thème visible : on rend `identical` (thème neuf sans version : supprimé) ;
3. sinon `INSERT … VALUES (…, coalesce(max(version), 0) + 1, …) ON CONFLICT (theme_id, content_sha256) DO
   NOTHING RETURNING version` ;
4. `UPDATE game_themes SET current_version, status = 'active', review` ; commit.

Création (`POST /themes`) : `pg_advisory_xact_lock(hashtextextended('gmix.themes.create', 0))`, identique (§C),
similaires (cosinus `1 - (request_embedding <=> :v)` ≥ θd, visibles, hors `archived`, 3 au plus), `INSERT`, job,
commit, publication.

## §C Routes (backend-api, étape 4) et droits

Préfixe `/api/v1`. Joueur : **403** partout. « Visible » : propriétaire, `shared`, ou admin. Thème non visible :
**404** « Thème introuvable ». Thème visible mais non modifiable (partagé, autre formateur) : **403**.

| Route | Corps | Réponses | Formateur propriétaire | Autre formateur (partagé) | Admin |
|---|---|---|---|---|---|
| `GET /themes?status=&mine=&q=` | - | 200 liste (champs §B, `games`, `versions`) | oui | oui | tous |
| `POST /themes` | `ThemeRequest` | 200 `{outcome: "identical", theme}` ; 202 `{outcome: "created", theme_id, job_id, similar: [ThemeSimilar]}` ; 422 | oui | - | oui |
| `GET /themes/{id}` | - | 200 détail, versions, `review` | oui | oui | oui |
| `PATCH /themes/{id}` | `ThemePatch` | 200 | oui | 403 | oui |
| `GET /themes/{id}/versions/{n}/yaml` | - | 200 `text/yaml` ; 404 | oui | oui | oui |
| `POST /themes/{id}/versions` | `ThemeVersionRequest` | 202 (demande) ; 201 (YAML vérifié) ; 200 `identical` ; 422 `{detail, errors}` | oui | 403 | oui |
| `POST /themes/{id}/current` | `{version: int}` | 200 ; 404 version | oui | 403 | oui |
| `POST /themes/{id}/decision` | `ThemeDecision` | 200 (job annulé, thème `archived`, `review.replaced_by`) ; 409 « Thème déjà utilisé par un jeu » | oui | 403 | oui |
| `POST /themes/{id}/archive`, `/restore` | - | 200 | oui | 403 | oui |
| `GET /themes/{id}/job` | - | 200 (champs de 0014 d.4) ; 404 | oui | 404 | oui |
| `POST /themes/{id}/job/cancel` | - | 202 ; 409 « Aucune génération en cours » | oui | 404 | oui |
| `GET /themes/assets-missing` | - | 200 `[{label, role, best_asset, score, themes}]` | 403 | 403 | oui |
| `GET /games/options?theme=<id>&version=<n>` | - | `packs` gagne l'entrée du pack `th_…` avec `theme: {id, name, version}` | oui | oui | oui |
| `POST /games`, `POST /games/designs`, `PUT /games/{id}/params` avec `pack = th_…` | existants | 404 thème non visible ; 409 « Thème archivé » ; `theme_version_id` renseigné | oui | oui | oui |

`ThemeSimilar` = `{theme_id, name, score, kind: "demande" | "contenu", activity, products: [str],
differences: request_differences | content_differences}`.

`_pack_audit("th_…")` rend `None` : pas de porte `a_signer`.

## §D Kafka (pipeline-kafka, étape 5 ; `topics.py` : docstrings à l'étape 1a)

Aucun topic nouveau. Clé de partition : `theme_id`.

| Topic | Type | Payload |
|---|---|---|
| `gmix.generation.commands` | `theme.requested` | `job_id`, `theme_id`, `request` (ThemeRequest), `budget_s`, `resumes`, `then_design` (DesignRequest ou null), `client_id` |
| `gmix.generation.events` | `theme.progress` | `job_id`, `theme_id`, `stage` (`frame`, `catalog`, `cast`, `world`, `compose`, `verify`, `save`), `draft`, `round`, `elapsed_s`, `budget_s`, `percent` |
| `gmix.generation.events` | `theme.completed` | `job_id`, `theme_id`, `outcome` (`created`, `identical`), `version`, `pack_id`, `content_sha256`, `level` (0 à 2), `similar`, `unmet`, `assets_missing` (nombre), `verification` |
| `gmix.generation.events` | `theme.failed` | `job_id`, `theme_id`, `error`, `errors` (20 au plus) |
| `gmix.generation.events` | `theme.cancelled` | `job_id`, `theme_id`, `by`, `reason` (`cancel`, `use_existing`) |
| `gmix.audit` | `theme.created`, `theme.version_created`, `theme.current_changed`, `theme.shared`, `theme.archived`, `theme.restored`, `theme.replaced` | `theme_id`, `actor_id`, `version` s'il y a lieu |

Les événements `theme.*` de `gmix.generation.events` sont relayés au WebSocket du demandeur (0014 d.5).

## §E Exemples du test de contrat (moteur-jeu, étape 2)

Fixture : `backend/tests/fixtures/themes/sterilisation.yaml`, thème T0 d'une stérilisation centrale. Il contient
`base.patch: [departments]`, un `lexicon`, 2 produits, `machine_types` surchargés et `values.theme.chiffres` en
`genere`. Le test pointe `GMIX_THEMES_DIR` vers un dossier temporaire et y copie la fixture sous son `pack_id`
calculé.

1. `ThemeRequest` : valide ; nom de 2 caractères, description de 19 caractères ou `base: finance_entreprise` :
   erreur.
2. `PackId` : `usine` et `th_0123456789ab` valides ; `th_0123456789AB`, `th_123` et `Usine` refusés.
   `GameParams(pack=<fixture>)` : valide ; même id sans fichier : « pack inconnu ».
3. `load_pack(<fixture>)` :
   - `id` injecté ;
   - `themes` vaut `["principal"]` ;
   - 11 départements, `reception` renommé et les autres intacts ;
   - `modules` et handlers d'`usine` présents.
4. Surcharges refusées par `load_pack`, chacune avec son message :
   - avec `domain` ;
   - `themes` à 2 entrées ;
   - `patch` vers un id inconnu ;
   - `base.pack: finance_entreprise` ;
   - `base.pack: th_…` ;
   - fichier avec un alias YAML.
5. `Provenance(status="genere")` sans note : « valeur « genere » sans note d'origine » ; avec une note : valide.
6. `Notion` sans `status` : `source`. Une spec d'avant l'ADR, relue par `SimSpec` : `model_dump` puis relecture sans
   clé perdue.
7. `CheckResult` avec 21 `warnings` : erreur. `Verification` avec F8 `ok` et 2 `warnings` : `ok` vrai accepté.
8. `ThemeFrame` : 3 `steps`, une description avec un chiffre, 4 `unmet` ou une clé de lexique inconnue : erreur.
   `ThemeCatalog` : 4 produits, `defect_rate: 0.5` ou une clé `m5` : erreur.
9. `ThemeVersionRequest` avec `request` et `yaml`, ou avec aucun des deux : erreur. `DesignRequest` avec `theme` et
   `pack: finance_entreprise` : erreur ; avec `theme` et `pack: usine` : valide.
10. `generate` à chaque borne de `limits` (min, max, défaut de chaque clé, puis toutes au max), pour `usine`,
    `finance_entreprise` et la fixture : `SimSpec` relit la spec sans clé perdue ni exception ;
    `spec.meta.pack == <fixture>` ; les fixtures de `godot/scenes/tools/fixtures/` restent valides.

## §F Seuils calibrés (à remplir après l'étape 3d)

| Seuil | Provisoire | Calibré | Mesure |
|---|---|---|---|
| θd, demande | 0,92 | à mesurer | 0 proposition sur les 30 paires différentes ; paraphrases proposées : ? / 10 |
| θc, contenu | 0,90 | à mesurer | idem, sur les thèmes générés à l'étape 8 |
| θa, assets | 0,55 | à mesurer | asset de mauvais rôle : 0 ; replis : ? / 40 |
