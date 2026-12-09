"""Worker de conception d'usine par l'IA (ADR 0010 annexe §7, ADR 0008 annexe §5).

Lancement : scripts\\worker.ps1 generation   (ou python -m gmix.workers.generation)
Commande `generation.requested` (topic generation.commands) -> run_design / regenerate_section (design_team)
-> jeu `draft` + job `succeeded`, événements sur generation.events. Rejouable : un job qui n'est plus `queued`
est ignoré. Le brief n'est jamais journalisé (empreinte `brief_sha256` seulement).
"""

import hashlib
import logging
import uuid
from typing import Any

from sqlalchemy import or_, select, update

from gmix.db import get_sessionmaker
from gmix.db.models import BusinessGame, GameDocument, GameStatus, GenerationJob, JobStatus
from gmix.game.generation import autopilot_check, unsourced
from gmix.game.layout import recompile_layout
from gmix.game.learning import compatible_plan, from_design
from gmix.game.spec import FACTORY_SECTIONS, SimSpec, load_pack
from gmix.llm.design_team import DesignInput, regenerate_section, run_design
from gmix.llm.factory_design import design_schema
from gmix.llm.service import LLMService
from gmix.messaging.envelope import Envelope
from gmix.messaging.kafka import EventProducer, consume
from gmix.messaging.topics import GENERATION_COMMANDS, GENERATION_EVENTS
from gmix.rag.excerpts import ExcerptHit, search_excerpts
from gmix.workers.runtime import run_worker

log = logging.getLogger("gmix.worker.generation")
SOURCE = "worker-generation"
INTERRUPTED = "Conception interrompue : relancez la conception."


async def _set_job(job_id: uuid.UUID, **values: Any) -> None:
    async with get_sessionmaker()() as session:
        await session.execute(update(GenerationJob).where(GenerationJob.id == job_id).values(**values))
        await session.commit()


async def _fail(job_id: uuid.UUID, game_id: uuid.UUID, stage: str, error: str, emit) -> None:  # noqa: ANN001
    """Job en `failed` ; le jeu repasse en `draft` s'il a une spec, sinon `failed`."""
    await _set_job(job_id, status=JobStatus.FAILED, stage=stage, error=error)
    async with get_sessionmaker()() as session:
        game = await session.get(BusinessGame, game_id)
        if game is not None:
            game.status = GameStatus.DRAFT if game.spec else GameStatus.FAILED
            await session.commit()
    await emit("generation.failed", {"job_id": str(job_id), "game_id": str(game_id), "stage": stage, "error": error})


# section de l'API -> étape de design_team (ADR 0013 annexe §5 ter)
STEP_OF_SECTION = {"entreprise": "concept", "objectifs": "concept", "personnages": "cast", "monde": "world"}


def _keep(game: BusinessGame, section: str | None) -> tuple[dict[str, Any], str]:
    """Clés imposées au modèle et pack. `design` : `fixed` + joueurs ; `regenerate_<s>` : les params hors section,
    plus les clés de la section que le modèle ne produit pas (ex. `company_name`)."""
    if section is None:
        p = game.params or {}
        return (p.get("fixed") or {}) | {k: p[k] for k in ("players_min", "players_max") if k in p}, p.get(
            "pack", "usine"
        )
    params = (game.spec or {}).get("params") or {}
    pack_id = params.get("pack", "usine")
    produced = set(design_schema(load_pack(pack_id))["properties"])
    redo = FACTORY_SECTIONS[section] & produced
    return {k: v for k, v in params.items() if k not in redo}, pack_id


def _with_learning(spec: dict[str, Any]) -> tuple[dict[str, Any], dict[str, Any]]:
    """Ajoute la couche pédagogique tirée des objectifs conçus (L7, PED-01) ; un objectif sans action jouable est listé
    « non couvert ». Facultative : une erreur la retire sans bloquer le jeu. Renvoie (spec, résumé de relecture)."""
    block, warnings = from_design(spec)
    warnings += compatible_plan(spec, spec.get("params", {}).get("event_plan") or [])[1]
    if block is None:
        spec.pop("learning", None)
        return spec, {"objectives": [], "warnings": warnings}
    try:
        spec = SimSpec.model_validate(spec | {"learning": block}).model_dump(mode="json")
    except ValueError as exc:
        spec.pop("learning", None)
        return spec, {"objectives": [], "warnings": [*warnings, f"suivi pédagogique retiré : {str(exc)[:160]}"]}
    return spec, {"objectives": [o["id"] for o in block["objectives"]], "warnings": warnings}


async def _excerpts(llm: LLMService, game_id: uuid.UUID, brief: str) -> list[ExcerptHit]:
    """Passages validés des documents du jeu proches du brief ; [] sans document."""
    async with get_sessionmaker()() as session:
        ids = list(await session.scalars(select(GameDocument.document_id).where(GameDocument.game_id == game_id)))
        if not ids:
            return []
        return await search_excerpts(
            session, query_vector=await llm.embed_query(brief), query_text=brief, document_ids=ids
        )


async def _design(event, llm, emit, progress, job_id, game, request, seed) -> None:  # noqa: ANN001
    """Conception complète par l'équipe d'agents (`run_design`, ADR 0013 T9)."""
    game_id = game.id
    try:
        params = game.params or {}
        keep, pack_id = _keep(game, None)
        inp = DesignInput(
            brief=game.brief, audience=params.get("audience", "licence"), keep=keep, pack=pack_id,
            packs=request.get("packs") or [pack_id], excerpts=await _excerpts(llm, game_id, game.brief), seed=seed,
            generate_pack=True,
        )  # fmt: skip
        res = await run_design(llm, inp, progress=progress)
        res.spec, learning_review = _with_learning(res.spec)
        async with get_sessionmaker()() as session:
            game = await session.get(BusinessGame, game_id)
            game.spec, game.title = res.spec, res.spec["meta"]["title"][:200]
            game.params = res.spec["params"]
            game.spec_version = (game.spec_version or 0) + 1
            if res.pack and res.pack != pack_id:
                game.domain_slug = load_pack(res.pack).get("domain", game.domain_slug)
            game.status = GameStatus.DRAFT
            game.review = {"autopilot": autopilot_check(res.spec), "unsourced": unsourced(res.spec),
                           "fallback": res.fallback, "reasons": res.reasons, "unmet": res.unmet,
                           "attempts": res.attempts, "warnings": res.warnings, "world_assets": res.world_assets,
                           "pack_sections": res.pack_sections, "learning": learning_review}  # fmt: skip
            await session.commit()
        usage = {"design": {"model": res.model, "tokens": res.tokens, "ms": res.duration_ms, "attempts": res.attempts,
                            "fallback": res.fallback, "reasons": res.reasons, "unmet": res.unmet, "pack": res.pack,
                            "sections": res.sections, "pack_sections": res.pack_sections, "stages_ms": res.stages_ms,
                            "warnings": res.warnings,
                            "brief_sha256": hashlib.sha256(game.brief.encode()).hexdigest()}}  # fmt: skip
        await _set_job(job_id, status=JobStatus.SUCCEEDED, stage="done", progress=100, usage=usage)
    except Exception as exc:
        log.exception("conception %s en échec", job_id)
        await _fail(job_id, game_id, "design", f"La conception a échoué ({type(exc).__name__}). Réessayez.", emit)
        return
    await emit("generation.completed", {
        "job_id": str(job_id), "game_id": str(game_id), "title": res.spec["meta"]["title"], "pack": res.pack,
        "sections": res.sections, "fallback": res.fallback, "unmet": res.unmet, "attempts": res.attempts,
        "duration_ms": res.duration_ms, "tokens": res.tokens,
    })  # fmt: skip


async def process(event: Envelope, llm: LLMService, producer: Any) -> None:
    """Traite une commande ; ne lève que pour un message illisible (-> DLQ)."""
    try:
        job_id, game_id = uuid.UUID(event.payload["job_id"]), uuid.UUID(event.payload["game_id"])
    except (KeyError, ValueError, TypeError) as exc:
        raise ValueError("commande de conception illisible") from exc

    async def emit(kind: str, payload: dict[str, Any]) -> None:
        await producer.publish(GENERATION_EVENTS, event.reply(kind, SOURCE, payload))

    async def progress(stage: str, pct: int, attempt: int = 1) -> None:
        await _set_job(job_id, stage=stage, progress=pct)
        await emit("generation.progress", {"job_id": str(job_id), "game_id": str(game_id), "stage": stage,
                                           "progress": pct, "attempt": attempt})  # fmt: skip

    async with get_sessionmaker()() as session:  # prise du job : seul un job `queued` est traité
        claimed = await session.execute(
            update(GenerationJob)
            .where(GenerationJob.id == job_id, GenerationJob.status == JobStatus.QUEUED)
            .values(status=JobStatus.RUNNING, stage="brief", progress=5)
            .returning(GenerationJob.request, GenerationJob.kind)
        )
        row = claimed.first()
        await session.commit()
        game = await session.get(BusinessGame, game_id)
    if row is None or game is None:
        log.info("job %s ignoré (déjà traité ou jeu absent)", job_id)
        return
    request, job_kind = row[0] or {}, row[1]
    seed = int(request.get("seed", 0))
    section = (request.get("sections") or [None])[0] if job_kind.startswith("regenerate_") else None
    if section is None:
        await _design(event, llm, emit, progress, job_id, game, request, seed)
        return
    try:
        await progress("concept", 10)
        old = game.spec or {}
        keep, pack_id = _keep(game, section)
        params = game.params or {}
        inp = DesignInput(
            brief=game.brief, audience=params.get("audience", "licence"), keep=keep, pack=pack_id,
            packs=[pack_id], excerpts=await _excerpts(llm, game_id, game.brief), seed=seed,
        )  # fmt: skip
        res = await regenerate_section(
            llm, old, STEP_OF_SECTION[section], inp, progress=progress, note=request.get("note")
        )
        spec, dropped = res.spec, []
        if old.get("layout_edits") and spec.get("departments"):
            spec, dropped = recompile_layout(spec, load_pack(spec["meta"]["pack"]), old["layout_edits"])
            gone = {r["index"] for r in dropped}
            spec["layout_edits"] = [e for i, e in enumerate(old["layout_edits"]) if i not in gone]
        spec, learning_review = _with_learning(spec)
        await progress("checks", 90)
        review = {"autopilot": autopilot_check(spec), "unsourced": unsourced(spec), "fallback": res.fallback,
                  "reasons": res.reasons, "unmet": res.unmet, "attempts": res.attempts,
                  "section": section, "dropped": dropped, "learning": learning_review}  # fmt: skip
        async with get_sessionmaker()() as session:
            game = await session.get(BusinessGame, game_id)
            review = (game.review or {}) | review  # `brief` jamais touché ; `review` fusionnée (ADR 0012 §1)
            game.spec, game.title = spec, spec["meta"]["title"][:200]
            game.params = spec["params"]
            game.spec_version = (game.spec_version or 0) + 1
            game.status, game.review = GameStatus.DRAFT, review
            await session.commit()
        usage = {"design": {"model": res.model, "tokens": res.tokens, "ms": res.duration_ms, "attempts": res.attempts,
                            "fallback": res.fallback, "reasons": res.reasons, "unmet": res.unmet,
                            "sections": res.sections, "warnings": res.warnings,
                            "brief_sha256": hashlib.sha256(game.brief.encode()).hexdigest()}}  # fmt: skip
        await _set_job(job_id, status=JobStatus.SUCCEEDED, stage="done", progress=100, usage=usage)
    except Exception as exc:
        log.exception("conception %s en échec", job_id)
        await _fail(job_id, game_id, "design", f"La conception a échoué ({type(exc).__name__}). Réessayez.", emit)
        return
    await emit("generation.completed", {
        "job_id": str(job_id), "game_id": str(game_id), "title": spec["meta"]["title"],
        "fallback": res.fallback, "unmet": res.unmet, "attempts": res.attempts,
        "duration_ms": res.duration_ms, "tokens": res.tokens,
    })  # fmt: skip


async def recover(producer: Any) -> None:
    """Au démarrage : les jobs restés `running` (worker arrêté) passent en `failed`."""
    async with get_sessionmaker()() as session:
        stuck = (await session.execute(
            select(GenerationJob.id, GenerationJob.business_game_id, GenerationJob.requested_by)
            .where(
                GenerationJob.status == JobStatus.RUNNING,
                or_(GenerationJob.kind == "design", GenerationJob.kind.like("regenerate\\_%")),
            )
        )).all()  # fmt: skip
    for job_id, game_id, user_id in stuck:
        event = Envelope(type="generation.requested", source=SOURCE, correlation_id=game_id, client_id=str(user_id),
                         payload={})  # fmt: skip

        async def emit(kind: str, payload: dict[str, Any], event: Envelope = event) -> None:
            await producer.publish(GENERATION_EVENTS, event.reply(kind, SOURCE, payload))

        await _fail(job_id, game_id, "interrupted", INTERRUPTED, emit)


async def main() -> None:
    producer = EventProducer()
    await producer.start()

    async def handle(event: Envelope) -> None:
        llm = LLMService.from_settings()
        try:
            await process(event, llm, producer)
        finally:
            await llm.aclose()

    try:
        await recover(producer)
        await consume(
            [GENERATION_COMMANDS], handle, group_id="worker-generation", dlq=producer,
            max_poll_interval_ms=15 * 60_000,
        )  # fmt: skip
    finally:
        await producer.stop()


if __name__ == "__main__":
    run_worker(main)
