"""Worker de conception : unitaire (faux LLM, base réelle) et intégration Kafka + base."""

import asyncio
import uuid

import pytest
from sqlalchemy import delete

from gmix.db import get_engine, get_sessionmaker
from gmix.db.models import BusinessGame, GameStatus, GenerationJob, JobStatus, User, UserRole
from gmix.game.generation import generate
from gmix.game.spec import GameParams, default_params, load_pack
from gmix.llm.design_team import DesignResult
from gmix.messaging.envelope import Envelope
from gmix.rag.excerpts import ExcerptHit
from gmix.workers import generation

BRIEF = "Une usine de vélos, cadence modérée, avec des pannes machine."


class Bus:
    def __init__(self) -> None:
        self.sent: list[Envelope] = []

    async def publish(self, topic, event, key=None) -> None:  # noqa: ANN001
        self.sent.append(event)


async def _seed(session) -> tuple[uuid.UUID, uuid.UUID, uuid.UUID]:  # noqa: ANN001
    user = User(username=f"wk_{uuid.uuid4().hex[:8]}", display_name="t", role=UserRole.TRAINER)
    session.add(user)
    await session.flush()
    game = BusinessGame(
        domain_slug="supply-chain", created_by=user.id, title="t", brief=BRIEF, status=GameStatus.GENERATING
    )
    session.add(game)
    await session.flush()
    job = GenerationJob(business_game_id=game.id, kind="design", requested_by=user.id, request={"seed": 3})
    session.add(job)
    await session.commit()
    return user.id, game.id, job.id


def _command(user_id, game_id, job_id) -> Envelope:  # noqa: ANN001
    return Envelope(type="generation.requested", source="api", correlation_id=game_id, client_id=str(user_id),
                    payload={"job_id": str(job_id), "game_id": str(game_id)})  # fmt: skip


async def _run_case(monkeypatch: pytest.MonkeyPatch, mode: str = "ok") -> None:
    seen: dict = {}
    hit = ExcerptHit(id="d#1", document_id="d", title="t", n=1, page=None, text="x", score=1.0)

    async def fake_run_design(llm, inp, *, progress, **kw):  # noqa: ANN001
        seen["inp"] = inp
        await progress("domaine", 10, 1)
        spec = generate(GameParams(**default_params("usine")))
        return DesignResult(
            spec=spec,
            sections={"concept": "repli" if mode == "fallback" else "ia"},
            stages_ms={},
            unmet=[],
            reasons=[],
            warnings=[],
            attempts=2,
            model="fake",
            tokens=7,
            duration_ms=5,
            pack="finance_entreprise" if mode == "pack" else "usine",
            fallback=mode == "fallback",
        )

    async def fake_excerpts(llm, game_id, brief):  # noqa: ANN001
        return [hit]

    monkeypatch.setattr(generation, "run_design", fake_run_design)
    monkeypatch.setattr(generation, "_excerpts", fake_excerpts)
    async with get_sessionmaker()() as session:
        user_id, game_id, job_id = await _seed(session)
    bus = Bus()
    try:
        cmd = _command(user_id, game_id, job_id)
        await generation.process(cmd, None, bus)  # type: ignore[arg-type]
        await generation.process(cmd, None, bus)  # rejeu : ignoré
        types = [e.type for e in bus.sent]
        assert types[-1] == "generation.completed" and types.count("generation.completed") == 1
        assert "generation.progress" in types and seen["inp"].excerpts == [hit] and seen["inp"].brief == BRIEF
        assert all(e.client_id == str(user_id) and e.correlation_id == game_id for e in bus.sent)
        done = bus.sent[-1].payload
        assert done["sections"] and done["pack"] and done["fallback"] is (mode == "fallback")
        async with get_sessionmaker()() as session:
            game, job = await session.get(BusinessGame, game_id), await session.get(GenerationJob, job_id)
            assert (game.status, game.spec_version, job.status) == (GameStatus.DRAFT, 1, JobStatus.SUCCEEDED)
            assert job.usage["design"]["model"] == "fake" and game.review["fallback"] is (mode == "fallback")
            if mode == "pack":
                assert game.domain_slug != "supply-chain"
        with pytest.raises(ValueError):
            await generation.process(Envelope(type="x", source="t", payload={"job_id": "?"}), None, bus)  # type: ignore[arg-type]
    finally:
        async with get_sessionmaker()() as session:
            await session.execute(delete(BusinessGame).where(BusinessGame.id == game_id))
            await session.execute(delete(User).where(User.id == user_id))
            await session.commit()
        await get_engine().dispose()


@pytest.mark.integration
@pytest.mark.parametrize("mode", ["ok", "fallback", "pack"])
def test_process_with_fake_llm(monkeypatch: pytest.MonkeyPatch, mode: str) -> None:
    """Base réelle requise (PostgreSQL), pas Kafka ni Ollama."""
    asyncio.run(_run_case(monkeypatch, mode))


async def _seed_regen(kind: str, section: str) -> tuple[uuid.UUID, uuid.UUID, uuid.UUID, dict]:
    spec = generate(GameParams(**(default_params("usine") | {"company_name": "Acme Vélos", "seed": 5})))
    async with get_sessionmaker()() as session:
        user = User(username=f"wk_{uuid.uuid4().hex[:8]}", display_name="t", role=UserRole.TRAINER)
        session.add(user)
        await session.flush()
        game = BusinessGame(domain_slug="supply-chain", created_by=user.id, title="t", brief=BRIEF,
                            status=GameStatus.GENERATING, spec=spec, params=spec["params"], spec_version=1,
                            review={"attempts": 1, "keepme": 1})  # fmt: skip
        session.add(game)
        await session.flush()
        job = GenerationJob(business_game_id=game.id, kind=kind, requested_by=user.id,
                            request={"sections": [section], "seed": 9, "note": None})  # fmt: skip
        session.add(job)
        await session.commit()
        return user.id, game.id, job.id, spec


def _fake_regen(seen: dict, mode: str, other: str):
    async def fake(llm, spec, section, inp, *, progress=None, note=None, **kw):  # noqa: ANN001
        seen.update(section=section, keep=inp.keep, seed=inp.seed)
        if mode == "error":
            raise ValueError("section inconnue")
        params = default_params("usine") | {"agent_tone": other} | inp.keep
        return DesignResult(spec=generate(GameParams(**params)), sections={section: "ia"}, stages_ms={}, unmet=[],
                            reasons=["r"], warnings=[], attempts=1, model="fake", tokens=1, duration_ms=1,
                            fallback=mode == "fallback")  # fmt: skip

    return fake


async def _cleanup(user_id, game_id) -> None:  # noqa: ANN001
    async with get_sessionmaker()() as session:
        await session.execute(delete(BusinessGame).where(BusinessGame.id == game_id))
        await session.execute(delete(User).where(User.id == user_id))
        await session.commit()
    await get_engine().dispose()


async def _regen_case(monkeypatch: pytest.MonkeyPatch, mode: str, api_section: str = "personnages") -> None:
    seen: dict = {}
    other = next(t for t in load_pack("usine")["agent_tones"] if t != default_params("usine")["agent_tone"])
    monkeypatch.setattr(generation, "regenerate_section", _fake_regen(seen, mode, other))

    async def no_excerpts(llm, game_id, brief):  # noqa: ANN001
        return []

    monkeypatch.setattr(generation, "_excerpts", no_excerpts)
    user_id, game_id, job_id, spec = await _seed_regen(f"regenerate_{api_section}", api_section)
    try:
        await generation.process(_command(user_id, game_id, job_id), None, Bus())  # type: ignore[arg-type]
        async with get_sessionmaker()() as session:
            game, job = await session.get(BusinessGame, game_id), await session.get(GenerationJob, job_id)
            assert seen.get("section") == generation.STEP_OF_SECTION[api_section] if mode != "error" else True
            if mode == "error":
                assert game.spec == spec and job.status == JobStatus.FAILED
                return
            assert game.status == GameStatus.DRAFT and game.brief == BRIEF and game.review["keepme"] == 1
            assert seen["seed"] == 9 and job.status == JobStatus.SUCCEEDED
            assert game.spec_version == 2 and game.review["dropped"] == []
            assert game.review["fallback"] is (mode == "fallback")
    finally:
        await _cleanup(user_id, game_id)


@pytest.mark.integration
@pytest.mark.parametrize("mode", ["ok", "fallback", "error"])
def test_regenerate_section(monkeypatch: pytest.MonkeyPatch, mode: str) -> None:
    asyncio.run(_regen_case(monkeypatch, mode))


@pytest.mark.integration
@pytest.mark.parametrize(
    ("api", "step"),
    [("entreprise", "concept"), ("objectifs", "concept"), ("personnages", "cast"), ("monde", "world")],
)
def test_regenerate_section_names(monkeypatch: pytest.MonkeyPatch, api: str, step: str) -> None:
    assert generation.STEP_OF_SECTION[api] == step
    asyncio.run(_regen_case(monkeypatch, "ok", api))


@pytest.mark.integration
def test_regenerate_drops_stale_layout_edits(monkeypatch: pytest.MonkeyPatch) -> None:
    """Une retouche qui ne passe plus après régénération est retirée de la spec et listée dans `review.dropped`."""
    stale = {"op": "remove", "object_id": "inconnu.0"}

    async def run() -> None:
        monkeypatch.setattr(generation, "regenerate_section", _fake_regen({}, "ok", "exigeant"))

        async def no_excerpts(llm, game_id, brief):  # noqa: ANN001
            return []

        monkeypatch.setattr(generation, "_excerpts", no_excerpts)
        user_id, game_id, job_id, spec = await _seed_regen("regenerate_personnages", "personnages")
        async with get_sessionmaker()() as session:
            game = await session.get(BusinessGame, game_id)
            game.spec = spec | {"layout_edits": [stale]}
            await session.commit()
        try:
            await generation.process(_command(user_id, game_id, job_id), None, Bus())  # type: ignore[arg-type]
            async with get_sessionmaker()() as session:
                game = await session.get(BusinessGame, game_id)
                assert game.status == GameStatus.DRAFT and game.spec["layout_edits"] == []
                assert [r["index"] for r in game.review["dropped"]] == [0]
        finally:
            await _cleanup(user_id, game_id)

    asyncio.run(run())


@pytest.mark.integration
def test_design_applies_fixed(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: dict = {}

    async def fake_run_design(llm, inp, *, progress, **kw):  # noqa: ANN001
        seen["keep"] = inp.keep
        spec = generate(GameParams(**(default_params("usine") | inp.keep)))
        return DesignResult(spec=spec, sections={}, stages_ms={}, unmet=[], reasons=[], warnings=[], attempts=1,
                            model="fake", tokens=0, duration_ms=0, pack="usine")  # fmt: skip

    async def no_excerpts(llm, game_id, brief):  # noqa: ANN001
        return []

    async def run() -> None:
        monkeypatch.setattr(generation, "run_design", fake_run_design)
        monkeypatch.setattr(generation, "_excerpts", no_excerpts)
        async with get_sessionmaker()() as session:
            user_id, game_id, job_id = await _seed(session)
            game = await session.get(BusinessGame, game_id)
            game.params = {"pack": "usine", "fixed": {"weeks": 8}, "players_min": 3, "players_max": 4}
            await session.commit()
        try:
            await generation.process(_command(user_id, game_id, job_id), None, Bus())  # type: ignore[arg-type]
            assert seen["keep"] == {"weeks": 8, "players_min": 3, "players_max": 4}
            async with get_sessionmaker()() as session:
                assert (await session.get(BusinessGame, game_id)).spec["params"]["weeks"] == 8
        finally:
            async with get_sessionmaker()() as session:
                await session.execute(delete(BusinessGame).where(BusinessGame.id == game_id))
                await session.execute(delete(User).where(User.id == user_id))
                await session.commit()
            await get_engine().dispose()

    asyncio.run(run())


def test_unreadable_command_goes_to_dlq() -> None:
    with pytest.raises(ValueError):
        asyncio.run(generation.process(Envelope(type="x", source="t", payload={}), None, Bus()))  # type: ignore[arg-type]
