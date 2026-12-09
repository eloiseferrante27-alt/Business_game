"""Équipe de conception (ADR 0013, annexe §5 ter) : `run_design` enchaîne les 8 étapes, sans base ni Kafka.

Étapes IA (une tâche chacune, sur `small`) : domaine, concept (`factory.design`), monde, personnages, parcours, puis
`design.fact_check` si activée. Étapes de code : simulation, placement, contrôle. Chaque étape IA a 2 réparations,
60 s et un repli ; le job entier 600 s, après quoi les étapes IA restantes passent en repli (le job réussit).
Le brief est une donnée non fiable : une injection lexicale met toutes les étapes IA en repli. Les pièces pures
(schémas, complétions, replis) sont dans `gmix.game.design_pipeline`.
"""

import asyncio
import copy
import time
from collections.abc import Awaitable, Callable
from contextlib import contextmanager
from dataclasses import asdict, dataclass, field
from typing import TYPE_CHECKING, Any

from gmix.game import design_pipeline as dp
from gmix.game.engine import GameRuleError
from gmix.game.generation import generate
from gmix.game.layout import check_placement
from gmix.game.npc import looks_like_injection
from gmix.game.spec import GameParams, default_params, load_pack
from gmix.llm.factory_design import FactoryDesign, design_factory
from gmix.llm.ollama import OllamaError
from gmix.llm.pack_design import THEME, design_pack, world_assets
from gmix.llm.prompts import load_prompt
from gmix.llm.service import BudgetExceeded, LLMService, ModelUnavailable
from gmix.llm.tokens import estimate_tokens
from gmix.settings import get_settings

if TYPE_CHECKING:
    from gmix.rag.excerpts import ExcerptHit

MAX_REPAIRS = 2
EXCERPT_TOKENS = 700  # passages du formateur dans un prompt : passages entiers, 700 jetons au plus
PCT = {"domaine": 10, "pack": 12, "assets": 17, "concept": 20, "simulation": 35, "monde": 45, "placement": 55,
       "personnages": 65, "parcours": 75, "controle": 90}  # fmt: skip
MAX_FACT_CHECKS = 8
Progress = Callable[[str, int, int], Awaitable[None]]  # (étape, pourcentage, appel de l'étape : 1 à 3)


async def _noop(*_a: object) -> None:
    return None


@dataclass
class DesignInput:
    brief: str
    audience: str
    keep: dict[str, Any]  # design.fixed + players_min, players_max
    pack: str  # pack du formulaire : repli de l'étape 1
    packs: list[str]  # packs permis ; [pack] si le domaine est imposé
    excerpts: list["ExcerptHit"]  # passages validés trouvés par le worker ; [] sans document
    seed: int
    generate_pack: bool = False  # l'IA réécrit le pack depuis le template usine (gmix.llm.pack_design)


@dataclass
class DesignResult:
    spec: dict[str, Any]  # SimSpec valide, `design` toujours présent
    sections: dict[str, str]  # Section -> SectionMode
    stages_ms: dict[str, int]
    unmet: list[str]
    reasons: list[str]  # réparations et replis, en français
    warnings: list[str]
    attempts: int  # appels au modèle, réparations comprises
    model: str | None
    tokens: int
    duration_ms: int
    pack: str = ""
    fallback: bool = False  # concept en repli (sens de generation.completed.fallback)
    world_assets: list[dict[str, Any]] = field(default_factory=list)  # modèles 3D des produits et du décor
    pack_sections: dict[str, str] = field(default_factory=dict)  # section du pack généré -> « ia » ou « repli »


def _clean(text: str) -> str:
    return text.replace("<<<", "").replace(">>>", "")


def _fit(hits: list["ExcerptHit"]) -> list["ExcerptHit"]:
    """Passages entiers qui tiennent dans EXCERPT_TOKENS (les premiers, les mieux classés)."""
    out, used = [], 0
    for h in hits:
        used += estimate_tokens(_excerpt_line(h))
        if used > EXCERPT_TOKENS:
            break
        out.append(h)
    return out


def _excerpt_line(h: "ExcerptHit") -> str:
    return _clean(f"[{h.id}] {h.title}, passage {h.n} : {h.text}")


def _excerpts_text(hits: list["ExcerptHit"]) -> str:
    return "\n".join(_excerpt_line(h) for h in hits) or "aucun"


class _Run:
    def __init__(self, llm: LLMService, inp: DesignInput, progress: Progress, step_s: float, job_s: float) -> None:
        self.llm, self.inp, self.progress, self.step_s = llm, inp, progress, step_s
        self.started = time.monotonic()
        self.job_end = self.started + job_s
        self.injection = looks_like_injection(inp.brief)
        self.brief = _clean(inp.brief)
        self.reasons: list[str] = []
        self.warnings: list[str] = []
        self.stages_ms: dict[str, int] = {}
        self.prompts: dict[str, int] = {}
        self.tokens = {"prompt": 0, "completion": 0}
        self.attempts = 0
        self.model: str | None = None
        self.placement_ms = 0
        if self.injection:
            self.reasons.append("brief écarté : tentative d'injection détectée, étapes IA en repli")

    def ai_ok(self) -> bool:
        if not self.injection and time.monotonic() >= self.job_end:
            self.reasons.append("plafond du job atteint : étapes IA restantes en repli")
            self.injection = True  # un seul message ; les étapes suivantes sautent l'appel
        return not self.injection

    @contextmanager
    def timed(self, stage: str):  # type: ignore[no-untyped-def]
        t = time.monotonic()
        try:
            yield
        finally:
            self.stages_ms[stage] = self.stages_ms.get(stage, 0) + int((time.monotonic() - t) * 1000)

    def _usage(self, usage: Any) -> None:
        self.model = usage.model or self.model
        self.tokens["prompt"] += usage.prompt_tokens
        self.tokens["completion"] += usage.completion_tokens

    async def ask(self, stage: str, task: str, variables: dict[str, str], schema: dict[str, Any],
                  check: Callable[[dict[str, Any], bool], tuple[Any, list[str]]], step_s: float | None = None
                  ) -> Any:  # fmt: skip
        """Appel contraint avec 2 réparations, borné par l'étape (60 s) et le job. None : repli (raison notée).
        `check(data, final)` -> (valeur, écarts) ; `final` : dernier essai."""
        if not self.ai_ok():
            return None
        prompt = load_prompt(task)
        self.prompts[task] = prompt.version
        base = prompt.render(**variables)
        messages = base
        end = min(time.monotonic() + (step_s or self.step_s), self.job_end)
        for attempt in range(MAX_REPAIRS + 1):
            left = end - time.monotonic()
            if left <= 0:
                self.reasons.append(f"{task} : délai dépassé, repli")
                return None
            self.attempts += 1
            await self.progress(stage, PCT[stage], attempt + 1)
            try:
                result = await asyncio.wait_for(self.llm.structured(task, messages, schema, seed=self.inp.seed), left)
            except TimeoutError:
                self.reasons.append(f"{task} : délai dépassé, repli")
                return None
            except (ModelUnavailable, BudgetExceeded) as exc:
                self.reasons.append(f"{task} : {type(exc).__name__} ({str(exc)[:120]}), repli")
                return None
            except OllamaError as exc:
                errors = ["la réponse n'a pas pu être produite ; réponds plus brièvement"]
                self.reasons.append(f"{task} tentative {attempt + 1} : OllamaError ({str(exc)[:120]})")
            else:
                self._usage(result.usage)
                if result.data is None:
                    errors = [f"JSON {result.error}"]
                else:
                    value, errors = await asyncio.to_thread(check, result.data, attempt == MAX_REPAIRS)
                    if not errors:
                        return value
                self.reasons.append(f"{task} tentative {attempt + 1} : " + " | ".join(errors))
            messages = prompt.render_repair(base, "\n".join(f"- {e}" for e in errors))
        self.reasons.append(f"{task} : repli après {MAX_REPAIRS + 1} tentatives")
        return None


def _lines(pairs: Any) -> str:
    return "\n".join(f"- {k} : {v}" for k, v in pairs) or "aucun"


async def run_design(
    llm: LLMService,
    inp: DesignInput,
    *,
    progress: Progress,
    step_s: float = 60.0,
    job_s: float = 600.0,
    fact_check: bool | None = None,
    old: dict[str, Any] | None = None,
    only: str | None = None,
    note: str | None = None,
) -> DesignResult:
    """Spec complète avec `design`, toujours valide (`SimSpec`) : sorties du modèle sinon replis, section par section.
    Lève seulement si même les replis ne passent pas `SimSpec` (le worker publie alors `generation.failed`).
    `fact_check` : None = réglage `gmix_design_fact_check` (activé : série FC passée le 08/12).
    `old` et `only` (voir `regenerate_section`) : spec existante dont seule l'étape `only` est rejouée ; les autres
    sections sont reprises de `old`, une étape en échec laisse l'ancienne section en place."""
    # pack généré : cinq appels de plus, sur le modèle 7b ; reste sous max_poll_interval du worker (15 min)
    run = _Run(llm, inp, progress, step_s, max(job_s, 840.0) if inp.generate_pack else job_s)
    redo = old is not None
    sections: dict[str, str] = dict(old["design"]["origin"]["sections"]) if redo else {}
    before = dict(sections)
    shown = _fit(inp.excerpts)

    def own(step: str) -> bool:  # l'étape est-elle jouée ? (toujours, sauf pour une régénération d'une autre section)
        return not redo or only == step

    def note_of(step: str) -> str:
        return note if own(step) and redo and note else "aucune"

    # 1. domaine : le modèle n'est appelé que s'il y a un choix (2 packs ou plus) ou des passages à trier
    pack_id, retained = inp.pack, []
    if redo:
        pack_id, retained = old["params"]["pack"], [e["id"] for e in old.get("trainer_excerpts", [])]
    with run.timed("domaine"):
        if redo:
            pass
        elif len(inp.packs) >= 2 or shown:
            ctx = dp.domain_context(inp.packs)
            variables = {"brief": run.brief, "excerpts": _excerpts_text(shown),
                         "packs": "\n".join(f"- {c['id']} : {c['label']} — {c['description']} (modules : "
                                            f"{', '.join(c['modules'])})" for c in ctx)}  # fmt: skip
            ids = [h.id for h in shown]
            raw = await run.ask("domaine", "design.domain", variables, dp.domain_schema(inp.packs, ids),
                                lambda d, _final: (d, []))  # fmt: skip
            pack_id, retained = dp.domain_choice(raw, inp.packs, inp.pack, ids)
            sections["domain"] = "ia" if raw is not None else "repli"
        else:
            sections["domain"] = "repli"
    generated, assets, pack_sections = None, [], {}
    if inp.generate_pack and not redo and pack_id == "usine" and run.ai_ok():
        with run.timed("pack"):
            generated, pack_sections = await design_pack(run, run.brief)
        if generated is not None:
            pack_id = generated
            with run.timed("assets"):
                assets = await world_assets(run, generated)
    keep, warns = dp.revalidate_keep(inp.keep, pack_id)
    run.warnings += warns
    if generated is not None:
        keep["theme"] = THEME  # le pack généré n'a qu'un secteur
    pack = load_pack(pack_id)
    base_params = default_params(pack_id)

    # 2. concept : `factory.design` (ses propres réparations et son repli), plafonné par l'étape
    def fallback_params() -> dict[str, Any]:
        return GameParams.model_validate({**base_params, "seed": inp.seed, **keep}).model_dump(mode="json")

    concept: FactoryDesign | None = None
    with run.timed("concept"):
        if own("concept") and run.ai_ok():
            await progress("concept", PCT["concept"], 1)
            current = {k: v for k, v in old["params"].items() if k not in keep} if redo else None
            try:
                concept = await asyncio.wait_for(
                    design_factory(
                        llm, inp.brief, seed=inp.seed, pack_id=pack_id, keep=keep, note=note, current=current
                    ),
                    min(step_s, max(run.job_end - time.monotonic(), 0.001)),
                )
            except TimeoutError:
                run.reasons.append("factory.design : délai dépassé, repli")
    if concept is not None:
        run.reasons += concept.reasons
        run.attempts += concept.attempts
        run.model = concept.model or run.model
        run.tokens["prompt"] += concept.prompt_tokens
        run.tokens["completion"] += concept.completion_tokens
        run.prompts["factory.design"] = concept.prompt_version
    if redo and (not own("concept") or concept is None or concept.fallback):  # section gardée : spec d'origine
        params, unmet = copy.deepcopy(old["params"]), list(old["design"]["unmet"])
    else:
        params = concept.params if concept is not None and not concept.fallback else fallback_params()
        unmet = concept.unmet if concept is not None else []
        sections["concept"] = "ia" if concept is not None and not concept.fallback else "repli"
        if redo:  # le plan du monde reste celui de l'ancienne spec (un plan devenu faux est replié au contrôle)
            params |= {k: old["params"].get(k) for k in ("world_plan", "ambiance")}

    # 3. simulation
    await progress("simulation", PCT["simulation"], 1)
    with run.timed("simulation"):
        try:
            base = await asyncio.to_thread(generate, GameParams(**params))
        except (GameRuleError, ValueError) as exc:
            run.reasons.append(f"simulation refusée ({str(exc)[:120]}) : paramètres par défaut du pack")
            params, sections["concept"] = fallback_params(), "repli"
            base = await asyncio.to_thread(generate, GameParams(**params))

    # 4 et 5. monde, puis placement (un plan refusé revient en réparation de l'étape 4)
    if own("world"):
        sections["world"] = "repli"
    world_schema = dp.world_schema(pack, keep.get("buildings"))
    with run.timed("monde"):
        if world_schema is not None and own("world"):
            variables = {
                "brief": run.brief, "current": "aucune", "note": note_of("world"),
                "departments": _lines((d["id"], d["label"]) for d in dp.interior_departments(pack)),
                "archetypes": _lines((a["id"], f"{a['label']}, pièces : " + "; ".join(
                    f"{r['label']} ({', '.join(r['departments'])})" for r in a["rooms"])) for a in dp.archetypes(pack)),
                "zoning": "\n".join(f"- {t}" for t in dp.zoning_text(pack)) or "aucune",
                "ambiances": _lines((k, v["label"]) for k, v in pack.get("ambiances", {}).items()),
            }  # fmt: skip

            def check_world(data: dict[str, Any], _final: bool) -> tuple[Any, list[str]]:
                fields, errors = dp.complete_world(data, pack, params)
                if errors:
                    return None, errors
                t = time.monotonic()
                candidate = None
                try:
                    candidate = generate(GameParams(**(params | fields)))
                    errors = check_placement(candidate, pack)
                except ValueError as exc:  # LayoutError, GameRuleError, GameParams
                    errors = [f"plan du monde refusé : {str(exc)[:200]}"]
                run.placement_ms += int((time.monotonic() - t) * 1000)
                return (fields, candidate), errors

            planned = await run.ask("monde", "design.world", variables, world_schema, check_world)
            if planned is not None:
                (fields, base), sections["world"] = planned, "ia"
                params = params | fields
            elif redo:
                sections["world"] = before["world"]  # l'ancien plan reste
            else:
                params = params | dp.fallback_world()  # plan vide : programme de référence (`base` est déjà celui-là)
    if run.placement_ms:
        run.stages_ms["monde"] = max(run.stages_ms["monde"] - run.placement_ms, 0)
        run.stages_ms["placement"] = run.placement_ms
        await progress("placement", PCT["placement"], 1)

    # 6. personnages
    cast = dp.fallback_cast()
    tones = pack["agent_tones"][params["agent_tone"]]
    with run.timed("personnages"):
        agents = dp.cast_agents(base)
        old_cast = [c for c in old["design"]["cast"] if c["agent_id"] in {a["id"] for a in agents}] if redo else []

        def check_cast(data: dict[str, Any], _final: bool) -> tuple[Any, list[str]]:
            found, errors = dp.complete_cast(data, base, pack)
            titles = [c["name"].lower() for c in found]
            errors += [f"nom en double : {n}" for n in sorted({n for n in titles if titles.count(n) > 1})]
            return (None, errors) if errors else (found, [])

        variables = {
            "brief": run.brief, "tone": tones["label"], "current": "aucune", "note": note_of("cast"),
            "agents": _lines((a["id"], f"{a['job']}, {a['department_id'] or 'sans département'}") for a in agents),
            "personalities": _lines(
                (p, pack["personalities"][p]["label"]) for p in dp.allowed_personalities(base, pack)
            ),
        }  # fmt: skip
        found = await run.ask("personnages", "design.cast", variables, dp.cast_schema(base, pack), check_cast) \
            if own("cast") else None  # fmt: skip
        if redo and found is None:  # section gardée, ou régénération en échec : l'ancien cast reste
            cast, sections["cast"] = old_cast, before["cast"]
        else:
            sections["cast"] = "ia" if found is not None else "repli"
            cast = found if found is not None else cast

    # 7. parcours
    played = dp.played_notions(base, pack)
    chosen = [h for h in shown if h.id in retained]
    journey, journey_hits = dp.fallback_journey(base, pack), [asdict(h) for h in chosen]
    with run.timed("parcours"):

        def check_journey(data: dict[str, Any], final: bool) -> tuple[Any, list[str]]:
            found, errors, warns = dp.complete_journey(data, base, pack, [h.id for h in chosen], strict=not final)
            if errors:
                return None, errors
            run.warnings += warns
            return found, []

        variables = {
            "brief": run.brief, "audience": inp.audience, "excerpts": _excerpts_text(chosen),
            "indicators": "\n".join(f"- {i}" for i in dp.allowed_indicators(base)),
            "modules": "\n".join(f"- {m['title']} ; notions : " + ", ".join(
                f"{n['id']} ({n['label']})" for n in played if m["id"] in n["module_ids"]) for m in base["modules"]),
        }  # fmt: skip
        found = await run.ask("parcours", "design.journey", variables,
                              dp.journey_schema(base, pack, [h.id for h in chosen]), check_journey) \
            if own("journey") else None  # fmt: skip
        if redo and found is None:  # section gardée, ou régénération en échec : l'ancien parcours reste
            sections["journey"] = before["journey"]
            if before["journey"] == "ia":
                d = old["design"]
                journey = {"title": old["meta"]["title"], "context": d["context"], "objectives": d["objectives"],
                           "debrief": d["debrief"]}  # fmt: skip
                journey_hits = list(old.get("trainer_excerpts", []))
            else:
                journey_hits = []
        else:
            sections["journey"] = "ia" if found is not None else "repli"
        if redo and found is None:
            pass
        elif found is not None:
            journey = found
        else:
            journey_hits = []

    def assemble() -> dict[str, Any]:
        spec = dp.apply_cast(base, cast, pack)
        if sections["journey"] == "ia":
            spec["meta"]["title"] = journey["title"]
        spec["trainer_excerpts"] = dp.cited_excerpts(journey["objectives"], journey_hits)
        spec["design"] = dp.build_design(
            brief=inp.brief,
            audience=inp.audience,
            keep=keep,
            journey=journey,
            cast=cast,
            sections=dict(sections),
            seed=inp.seed,
            pack_id=pack_id,
            unmet=unmet,
            model=run.model,
            prompts=run.prompts,
            tokens=run.tokens,
            duration_ms=int((time.monotonic() - run.started) * 1000),
            stages_ms=run.stages_ms,
            repairs=run.reasons,
            warnings=run.warnings,
        )
        return spec

    # 8. contrôle : design.fact_check (si activée) puis SimSpec, placement et jouabilité ; section fautive : repli
    enabled = get_settings().gmix_design_fact_check if fact_check is None else fact_check
    with run.timed("controle"):
        await progress("controle", PCT["controle"], 1)
        if not enabled:
            run.warnings.append("design.fact_check non activée : les textes conçus ne sont pas relus par le modèle")
        elif own("journey") and sections["journey"] == "ia" and await _contradicts(run, base, journey, journey_hits):
            journey, journey_hits, sections["journey"] = dp.fallback_journey(base, pack), [], "repli"
        spec, errors = {}, {}
        for _ in range(3):
            spec = assemble()
            errors = await asyncio.to_thread(dp.section_errors, spec)
            if not errors:
                break
            run.reasons += [f"contrôle {s} : {'; '.join(m)[:200]}" for s, m in errors.items()]
            if "world" in errors and sections["world"] == "ia":
                params |= dp.fallback_world()
                base, sections["world"] = await asyncio.to_thread(generate, GameParams(**params)), "repli"
                cast, sections["cast"] = dp.fallback_cast(), "repli"  # les PNJ du nouveau plan peuvent différer
            elif "cast" in errors and cast:
                cast, sections["cast"] = dp.fallback_cast(), "repli"
            elif "journey" in errors and sections["journey"] == "ia":
                journey, journey_hits, sections["journey"] = dp.fallback_journey(base, pack), [], "repli"
            else:
                break
        # jouabilité en pilote automatique : signalée, jamais bloquante (dépend de la graine)
        playable = {s: m for s, m in errors.items() if s == "concept" and m[0].startswith("la partie en pilote")}
        run.warnings += [m for ms in playable.values() for m in ms]
        if hard := {s: m for s, m in errors.items() if s not in playable}:
            raise ValueError(f"spec refusée même avec les replis : {hard}")
    spec["design"]["origin"]["stages_ms"] = run.stages_ms  # durée de l'étape contrôle comprise
    spec["design"]["origin"]["duration_ms"] = int((time.monotonic() - run.started) * 1000)
    return DesignResult(
        spec=copy.deepcopy(spec),
        sections=dict(sections),
        stages_ms=dict(run.stages_ms),
        unmet=list(unmet),
        reasons=run.reasons,
        warnings=run.warnings[:30],
        attempts=run.attempts,
        model=run.model,
        tokens=sum(run.tokens.values()),
        duration_ms=spec["design"]["origin"]["duration_ms"],
        pack=pack_id,
        fallback=sections["concept"] == "repli",
        world_assets=assets,
        pack_sections=pack_sections,
    )


SECTIONS = ("concept", "world", "cast", "journey")


async def regenerate_section(
    llm: LLMService,
    spec: dict[str, Any],
    section: str,
    inp: DesignInput,
    *,
    progress: Progress = _noop,
    note: str | None = None,
    step_s: float = 60.0,
    job_s: float = 600.0,
) -> DesignResult:
    """Rejoue la seule étape `section` (`concept`, `world`, `cast` ou `journey`) d'une spec conçue (`spec.design`
    présent), avec ses 2 réparations et son repli ; les autres sections sont reprises de `spec`. Un échec laisse
    l'ancienne section (raison dans `reasons`). `inp` : brief, public, `keep` et graine du jeu ; `note` : consigne du
    formateur pour `concept`, `world` ou `cast`. Lève ValueError : `section` inconnue, ou `spec` sans `design`."""
    if section not in SECTIONS:
        raise ValueError(f"section inconnue : {section} (attendu : {', '.join(SECTIONS)})")
    if not (spec.get("design") or {}).get("origin"):
        raise ValueError("la spec n'a pas été conçue par l'équipe de conception (pas de `design`)")
    return await run_design(llm, inp, progress=progress, step_s=step_s, job_s=job_s, old=spec, only=section, note=note)


async def _contradicts(run: _Run, spec: dict[str, Any], journey: dict[str, Any], hits: list[dict[str, Any]]) -> bool:
    """Un texte conçu (objectif ou question) affirme-t-il autre chose que sa notion ou son passage ?"""
    notions = {n["id"]: f"{n['title']} : {n['text']}" for n in spec["notions"]}
    passages = {h["id"]: h["text"] for h in hits}
    questions = {q["objective_id"]: q["text"] for q in journey["debrief"]}
    checks = 0
    for o in journey["objectives"]:
        source = "\n".join(passages[x] for x in o["excerpt_ids"] if x in passages) or notions[o["notion_ids"][0]]
        for text in (o["text"], questions.get(o["id"], "")):
            if not text or checks >= MAX_FACT_CHECKS:
                continue
            checks += 1
            schema = dp._obj({"fidele": {"type": "boolean"}})
            verdict = await run.ask("controle", "design.fact_check", {"source": _clean(source), "text": text}, schema,
                                    lambda d, _f: (d.get("fidele") is False, []))  # fmt: skip
            if verdict:
                run.reasons.append(f"design.fact_check : « {text[:60]} » affirme autre chose que sa source, repli")
                return True
    return False
