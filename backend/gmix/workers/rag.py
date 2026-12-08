"""Worker d'indexation des documents du formateur (ADR 0013 annexe §5 bis, étape 6a).

Lancement : scripts\\worker.ps1 rag   (ou python -m gmix.workers.rag)
Commande `document.requested` (gmix.rag.commands) -> index_document -> commit -> `document.indexed` ou
`document.failed` (gmix.rag.events). Rejouable : un document qui n'est plus `pending` est ignoré.
"""

import logging
import uuid
from typing import Any

from sqlalchemy import update

from gmix.db import get_sessionmaker
from gmix.db.models import DocStatus, TrainerDocument
from gmix.llm.service import LLMService
from gmix.messaging.envelope import Envelope
from gmix.messaging.kafka import EventProducer, consume
from gmix.messaging.topics import RAG_COMMANDS, RAG_EVENTS
from gmix.rag.excerpts import index_document
from gmix.workers.runtime import run_worker

log = logging.getLogger("gmix.worker.rag")
SOURCE = "worker-rag"
UNAVAILABLE = "Indexation impossible : service indisponible, redéposez le document"


async def _fail(document_id: uuid.UUID, error: str) -> None:
    async with get_sessionmaker()() as session:
        await session.execute(
            update(TrainerDocument)
            .where(TrainerDocument.id == document_id, TrainerDocument.status == DocStatus.PENDING)
            .values(status=DocStatus.FAILED, error=error[:300])
        )
        await session.commit()


async def process(event: Envelope, llm: LLMService, producer: Any) -> None:
    """Traite une commande ; ne lève que pour un message illisible (-> DLQ)."""
    try:
        document_id = uuid.UUID(event.payload["document_id"])
    except (KeyError, ValueError, TypeError, AttributeError) as exc:
        raise ValueError("commande d'indexation illisible") from exc
    error = None
    try:
        async with get_sessionmaker()() as session:
            result = await index_document(session, llm, document_id)
            await session.commit()
    except ValueError as exc:
        error = str(exc)
    except Exception:
        log.exception("indexation %s en échec", document_id)
        error = UNAVAILABLE
    if error is not None:
        await _fail(document_id, error)
        await producer.publish(
            RAG_EVENTS, event.reply("document.failed", SOURCE, {"document_id": str(document_id), "error": error}),
            key=str(document_id),
        )  # fmt: skip
    elif result["status"] == "ingested":
        payload = {"document_id": str(document_id), "excerpts": result["excerpts"], "chars": result["chars"]}
        await producer.publish(RAG_EVENTS, event.reply("document.indexed", SOURCE, payload), key=str(document_id))
    else:
        log.info("document %s ignoré (déjà traité ou absent)", document_id)


async def main() -> None:
    llm = LLMService.from_settings()
    producer = EventProducer()
    await producer.start()
    try:
        await consume([RAG_COMMANDS], lambda e: process(e, llm, producer), group_id="worker-rag", dlq=producer)
    finally:
        await producer.stop()
        await llm.aclose()


if __name__ == "__main__":
    run_worker(main)
