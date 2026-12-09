"""Documents du formateur (ADR 0013 §5 bis) : dépôt en corps brut, passages à valider, suppression.
Source non vérifiée par G-mix : jamais mêlée au corpus (`knowledge_chunks`). L'indexation est faite par le
worker `rag` (commande `document.requested`), jamais dans la requête."""

import hashlib
import logging
import uuid
from datetime import UTC, datetime
from typing import Annotated, Any

from fastapi import APIRouter, HTTPException, Query, Request, Response, status
from pydantic import BaseModel, ConfigDict
from sqlalchemy import delete, func, select

from gmix import storage
from gmix.api.auth import Session, Staff
from gmix.api.deps import publish
from gmix.db.models import (
    BusinessGame,
    DocStatus,
    GameStatus,
    TrainerDocument,
    TrainerDocumentExcerpt,
    User,
    UserRole,
)
from gmix.messaging.envelope import Actor, Envelope
from gmix.messaging.topics import AUDIT, RAG_COMMANDS
from gmix.settings import get_settings

log = logging.getLogger("gmix.api")
router = APIRouter(prefix="/api/v1/documents", tags=["documents du formateur"])

MAX_BYTES = 5 * 1024 * 1024
MAX_DOCUMENTS = 20
EXTENSIONS = {"application/pdf": "pdf", "text/markdown": "md", "text/plain": "txt"}


class DocumentOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    document_id: uuid.UUID
    owner_id: uuid.UUID
    title: str
    media_type: str
    size: int
    status: DocStatus
    error: str | None
    excerpts_count: int
    chars: int
    created_at: datetime


class ExcerptOut(BaseModel):
    id: str
    n: int
    page: int | None
    text: str
    validated: bool


class DocumentDetail(DocumentOut):
    excerpts: list[ExcerptOut]


class ValidationBody(BaseModel):
    validated: bool


def _out(doc: TrainerDocument, excerpts_count: int) -> DocumentOut:
    return DocumentOut(
        document_id=doc.id, owner_id=doc.owner_id, title=doc.title, media_type=doc.media_type, size=doc.size,
        status=doc.status, error=doc.error, excerpts_count=excerpts_count, chars=doc.chars, created_at=doc.created_at,
    )  # fmt: skip


async def owned_document(session: Session, doc_id: uuid.UUID, user: User) -> TrainerDocument:
    doc = await session.get(TrainerDocument, doc_id)
    if doc is None or (user.role != UserRole.ADMIN and doc.owner_id != user.id):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document introuvable")
    return doc


async def _count(session: Session, doc_id: uuid.UUID) -> int:
    query = select(func.count()).select_from(TrainerDocumentExcerpt).where(TrainerDocumentExcerpt.document_id == doc_id)
    return await session.scalar(query) or 0


async def _cited_by_published(session: Session, doc_id: uuid.UUID, n: int | None = None) -> bool:
    """Un jeu publié (`ready`) cite le document (ou son passage n) dans `spec.trainer_excerpts`."""
    cited: dict[str, Any] = {"document_id": str(doc_id)}
    if n is not None:
        cited["id"] = f"{doc_id}#{n}"
    query = select(BusinessGame.id).where(
        BusinessGame.status == GameStatus.READY, BusinessGame.spec["trainer_excerpts"].contains([cited])
    )
    return await session.scalar(query.limit(1)) is not None


async def _audit(request: Request, actor: User, kind: str, payload: dict[str, Any]) -> None:
    envelope = Envelope(
        type=kind, source="api", actor=Actor(user_id=actor.id, role=actor.role.value), payload=payload
    )  # fmt: skip
    await publish(request, AUDIT, envelope)


async def _body(request: Request) -> bytes:
    """Corps brut, lecture arrêtée au-delà de 5 Mio (413)."""
    too_big = HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "Document trop lourd : 5 Mo au plus")
    declared = request.headers.get("content-length", "")
    if declared.isdigit() and int(declared) > MAX_BYTES:  # invalide = absent, le flux est borné ci-dessous
        raise too_big
    data = bytearray()
    async for chunk in request.stream():
        data += chunk
        if len(data) > MAX_BYTES:
            raise too_big
    return bytes(data)


def _check_content(media_type: str, data: bytes) -> None:
    unprocessable = status.HTTP_422_UNPROCESSABLE_CONTENT
    if not data.strip():
        raise HTTPException(unprocessable, "Document vide")
    if media_type == "application/pdf":
        if not data.startswith(b"%PDF-"):
            raise HTTPException(unprocessable, "PDF illisible")
        return
    try:
        data.decode("utf-8-sig")
    except UnicodeDecodeError:
        raise HTTPException(unprocessable, "Texte UTF-8 attendu") from None


@router.post("", status_code=status.HTTP_201_CREATED)
async def upload_document(
    request: Request, response: Response, actor: Staff, session: Session,
    title: Annotated[str, Query(min_length=1, max_length=120)],
) -> DocumentOut:  # fmt: skip
    """Dépose un document (corps brut). 201 `pending` ; 200 si ce propriétaire l'a déjà déposé (même sha256)."""
    media_type = request.headers.get("content-type", "").split(";")[0].strip().lower()
    if media_type not in EXTENSIONS:
        raise HTTPException(status.HTTP_415_UNSUPPORTED_MEDIA_TYPE, "Format accepté : PDF, Markdown ou texte")
    data = await _body(request)
    _check_content(media_type, data)
    sha256 = hashlib.sha256(data).hexdigest()
    existing = await session.scalar(
        select(TrainerDocument).where(TrainerDocument.owner_id == actor.id, TrainerDocument.sha256 == sha256)
    )
    doc_id = existing.id if existing else uuid.uuid4()
    if existing is None:
        total = await session.scalar(
            select(func.count()).select_from(TrainerDocument).where(TrainerDocument.owner_id == actor.id)
        )
        if (total or 0) >= MAX_DOCUMENTS:
            raise HTTPException(status.HTTP_409_CONFLICT, "20 documents au plus : supprimez-en un")
        key = f"formateur/{actor.id}/{doc_id}.{EXTENSIONS[media_type]}"
        doc = TrainerDocument(
            id=doc_id, owner_id=actor.id, title=title, media_type=media_type, size=len(data), sha256=sha256,
            object_key=key, status=DocStatus.PENDING,
        )  # fmt: skip
        bucket = get_settings().s3_bucket_knowledge
        await storage.put_bytes(bucket, key, data, media_type)
        session.add(doc)
        await session.commit()
    elif existing.status == DocStatus.FAILED:  # un document échoué est relancé
        doc = existing
        doc.status, doc.error = DocStatus.PENDING, None
        await session.commit()
    else:
        response.status_code = status.HTTP_200_OK
        return _out(existing, await _count(session, doc_id))
    if existing is not None:
        response.status_code = status.HTTP_200_OK
    command = Envelope(
        type="document.requested", source="api", correlation_id=doc.id,
        actor=Actor(user_id=actor.id, role=actor.role.value),
        payload={
            "document_id": str(doc.id), "owner_id": str(actor.id), "object_key": doc.object_key,
            "media_type": media_type, "sha256": sha256,
        },
    )  # fmt: skip
    try:
        await publish(request, RAG_COMMANDS, command, required=True)
    except Exception as exc:  # ni ligne ni objet gardés si la commande ne part pas
        if existing is None:
            await session.execute(delete(TrainerDocument).where(TrainerDocument.id == doc.id))
            await session.commit()
            await storage.delete_object(get_settings().s3_bucket_knowledge, doc.object_key)
        else:
            doc.status, doc.error = DocStatus.FAILED, "Indexation impossible : service indisponible, redéposez"
            await session.commit()
        if isinstance(exc, HTTPException):
            raise
        log.exception("Commande document.requested non publiée")
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "Kafka indisponible") from exc
    await _audit(request, actor, "document.uploaded", {"document_id": str(doc.id), "sha256": sha256, "size": doc.size})
    return _out(doc, 0)


@router.get("")
async def list_documents(actor: Staff, session: Session) -> list[DocumentOut]:
    counts = (
        select(TrainerDocumentExcerpt.document_id, func.count().label("n")).group_by(TrainerDocumentExcerpt.document_id)
    ).subquery()
    query = (
        select(TrainerDocument, func.coalesce(counts.c.n, 0))
        .outerjoin(counts, counts.c.document_id == TrainerDocument.id)
        .order_by(TrainerDocument.created_at.desc())
    )
    if actor.role != UserRole.ADMIN:
        query = query.where(TrainerDocument.owner_id == actor.id)
    return [_out(doc, n) for doc, n in (await session.execute(query)).all()]


@router.get("/{doc_id}")
async def get_document(doc_id: uuid.UUID, actor: Staff, session: Session) -> DocumentDetail:
    doc = await owned_document(session, doc_id, actor)
    rows = (
        await session.scalars(
            select(TrainerDocumentExcerpt).where(TrainerDocumentExcerpt.document_id == doc.id).order_by("n")
        )
    ).all()
    excerpts = [ExcerptOut(id=f"{doc.id}#{r.n}", n=r.n, page=r.page, text=r.text, validated=r.validated) for r in rows]
    return DocumentDetail(**_out(doc, len(rows)).model_dump(), excerpts=excerpts)


@router.put("/{doc_id}/excerpts/{n}")
async def validate_excerpt(
    doc_id: uuid.UUID, n: int, body: ValidationBody, actor: Staff, session: Session, request: Request
) -> dict[str, Any]:
    """Un clic par passage : le formateur s'engage sur ce texte. Retirer la validation d'un passage cité par un jeu
    publié est refusé (409)."""
    doc = await owned_document(session, doc_id, actor)
    excerpt = await session.get(TrainerDocumentExcerpt, (doc.id, n))
    if excerpt is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Passage introuvable")
    if not body.validated and excerpt.validated and await _cited_by_published(session, doc.id, n):
        raise HTTPException(status.HTTP_409_CONFLICT, "Ce passage est cité par un jeu publié")
    excerpt.validated = body.validated
    excerpt.validated_by = actor.id if body.validated else None
    excerpt.validated_at = datetime.now(UTC) if body.validated else None
    await session.commit()
    excerpt_id = f"{doc.id}#{n}"
    await _audit(request, actor, "excerpt.validated", {"excerpt_id": excerpt_id, "validated": body.validated})
    return {"id": excerpt_id, "validated": body.validated}


@router.delete("/{doc_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_document(doc_id: uuid.UUID, actor: Staff, session: Session, request: Request) -> Response:
    doc = await owned_document(session, doc_id, actor)
    if await _cited_by_published(session, doc.id):
        raise HTTPException(status.HTTP_409_CONFLICT, "Document cité par un jeu publié")
    key = doc.object_key
    await session.delete(doc)  # liens et passages : ON DELETE CASCADE
    await session.commit()
    try:
        await storage.delete_object(get_settings().s3_bucket_knowledge, key)
    except Exception:  # l'objet orphelin n'est lisible par aucune route
        log.exception("Objet %s non supprimé", key)
    await _audit(request, actor, "document.deleted", {"document_id": str(doc_id)})
    return Response(status_code=status.HTTP_204_NO_CONTENT)
