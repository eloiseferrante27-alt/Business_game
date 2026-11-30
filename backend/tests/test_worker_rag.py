"""Worker rag : base réelle, index_document remplacé (S3 et embeddings hors sujet ici)."""

import asyncio
import uuid

import pytest
from sqlalchemy import delete

from gmix.db import get_engine, get_sessionmaker
from gmix.db.models import DocStatus, TrainerDocument, User, UserRole
from gmix.messaging.envelope import Envelope
from gmix.workers import rag

pytestmark = pytest.mark.integration


class Bus:
    def __init__(self) -> None:
        self.sent: list[Envelope] = []

    async def publish(self, topic, event, key=None) -> None:  # noqa: ANN001
        self.sent.append(event)


async def _seed() -> tuple[uuid.UUID, uuid.UUID]:
    async with get_sessionmaker()() as session:
        user = User(username=f"rg_{uuid.uuid4().hex[:8]}", display_name="t", role=UserRole.TRAINER)
        session.add(user)
        await session.flush()
        doc = TrainerDocument(owner_id=user.id, title="t", media_type="text/plain", size=1,
                              sha256=uuid.uuid4().hex + uuid.uuid4().hex, object_key="formateur/x/y.txt")  # fmt: skip
        session.add(doc)
        await session.commit()
        return user.id, doc.id


def _cmd(doc_id) -> Envelope:  # noqa: ANN001
    return Envelope(
        type="document.requested", source="api", correlation_id=doc_id, payload={"document_id": str(doc_id)}
    )


async def _run_case(monkeypatch: pytest.MonkeyPatch) -> None:
    calls = {"n": 0, "raise": None}

    async def fake_index(session, llm, document_id):  # noqa: ANN001
        calls["n"] += 1
        doc = await session.get(TrainerDocument, document_id)
        if doc.status != DocStatus.PENDING:
            return {"status": "skipped"}
        if calls["raise"]:
            raise calls["raise"]
        doc.status, doc.chars = DocStatus.INGESTED, 12
        return {"status": "ingested", "excerpts": 2, "chars": 12}

    monkeypatch.setattr(rag, "index_document", fake_index)
    user_id, ok = await _seed()
    _, bad = await _seed()
    _, down = await _seed()
    bus = Bus()
    try:
        await rag.process(_cmd(ok), None, bus)  # type: ignore[arg-type]
        await rag.process(_cmd(ok), None, bus)  # rejeu : ignoré, un seul événement
        assert [e.type for e in bus.sent] == ["document.indexed"]
        assert bus.sent[0].payload == {"document_id": str(ok), "excerpts": 2, "chars": 12}

        calls["raise"] = ValueError("Document sans texte (PDF scanné ? pas d'OCR)")
        await rag.process(_cmd(bad), None, bus)  # type: ignore[arg-type]
        calls["raise"] = RuntimeError("s3 down")
        await rag.process(_cmd(down), None, bus)  # type: ignore[arg-type]
        assert [e.type for e in bus.sent[1:]] == ["document.failed"] * 2
        async with get_sessionmaker()() as session:
            assert (await session.get(TrainerDocument, ok)).status == DocStatus.INGESTED
            d = await session.get(TrainerDocument, bad)
            assert (d.status, d.error) == (DocStatus.FAILED, "Document sans texte (PDF scanné ? pas d'OCR)")
            d = await session.get(TrainerDocument, down)
            assert (d.status, d.error) == (DocStatus.FAILED, rag.UNAVAILABLE)

        with pytest.raises(ValueError):  # illisible -> la DLQ de consume()
            await rag.process(Envelope(type="x", source="t", payload={"document_id": "?"}), None, bus)  # type: ignore[arg-type]
    finally:
        async with get_sessionmaker()() as session:
            await session.execute(delete(User).where(User.username.like("rg\\_%")))  # cascade sur les documents
            await session.commit()
        await get_engine().dispose()


def test_rag_worker(monkeypatch: pytest.MonkeyPatch) -> None:
    asyncio.run(_run_case(monkeypatch))
