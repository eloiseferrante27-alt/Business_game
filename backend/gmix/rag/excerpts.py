"""Passages des documents du formateur (ADR 0013 §5 bis) : découpage, indexation, recherche filtrée.

Table à part (`trainer_document_excerpts`) : `search()` et les PNJ ne les voient jamais.
"""

import re
import uuid
from dataclasses import dataclass

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from gmix import storage
from gmix.db.models import DocStatus, TrainerDocument, TrainerDocumentExcerpt
from gmix.llm.service import LLMService
from gmix.rag.ingest import EMBED_BATCH, extract_pages
from gmix.rag.retrieval import RRF_K
from gmix.settings import get_settings

MAX_EXCERPT_CHARS = 600
MAX_EXCERPTS = 400
MAX_DOC_CHARS = 200_000
_SUFFIX = {"application/pdf": ".pdf", "text/markdown": ".md", "text/plain": ".txt"}
_SENTENCE_END = re.compile(r"(?<=[.!?…])\s+")


@dataclass(slots=True)
class ExcerptHit:
    id: str  # <document_id>#<n>, comme TrainerExcerpt.id
    document_id: str
    title: str
    n: int
    page: int | None
    text: str
    score: float


def _cut(sentence: str) -> list[str]:
    parts: list[str] = []
    while len(sentence) > MAX_EXCERPT_CHARS:
        at = sentence.rfind(" ", 0, MAX_EXCERPT_CHARS + 1)
        at = at if at > 0 else MAX_EXCERPT_CHARS
        parts.append(sentence[:at].strip())
        sentence = sentence[at:].strip()
    return [*parts, sentence] if sentence else parts


def _units(page_text: str) -> list[str]:
    units: list[str] = []
    for block in re.split(r"\n\s*\n", page_text):
        paragraph = " ".join(block.split())
        if not paragraph:
            continue
        if len(paragraph) <= MAX_EXCERPT_CHARS:
            units.append(paragraph)
        else:
            units += [piece for s in _SENTENCE_END.split(paragraph) for piece in _cut(s)]
    return units


def split_excerpts(pages: list[tuple[int | None, str]]) -> list[tuple[int | None, str]]:
    """(page, texte) -> [(page, passage)] de 1 à 600 caractères, sans chevauchement ni passage à cheval sur 2 pages."""
    out: list[tuple[int | None, str]] = []
    for page, content in pages:
        current = ""
        for unit in _units(content):
            if current and len(current) + 1 + len(unit) <= MAX_EXCERPT_CHARS:
                current += " " + unit
            else:
                if current:
                    out.append((page, current))
                current = unit
        if current:
            out.append((page, current))
    return out


async def index_document(session: AsyncSession, llm: LLMService, document_id: uuid.UUID) -> dict:
    """Passages + embeddings d'un document `pending` (flush sans commit). ValueError : message affichable."""
    doc = await session.get(TrainerDocument, document_id)
    if doc is None or doc.status != DocStatus.PENDING:
        return {"status": "skipped"}
    bucket = get_settings().s3_bucket_knowledge
    data = await storage.get_bytes(bucket, doc.object_key.removeprefix(f"{bucket}/"))
    pages = extract_pages(f"{doc.id}{_SUFFIX.get(doc.media_type, '')}", data)
    chars = sum(len(t) for _, t in pages)
    if chars > MAX_DOC_CHARS:
        raise ValueError(f"Texte trop long : {MAX_DOC_CHARS:_} caractères au plus".replace("_", " "))
    excerpts = split_excerpts(pages)
    if not excerpts:
        raise ValueError("Document sans texte (PDF scanné ? pas d'OCR)")
    if len(excerpts) > MAX_EXCERPTS:
        raise ValueError(f"Plus de {MAX_EXCERPTS} passages : scindez le document")
    vectors: list[list[float]] = []
    for start in range(0, len(excerpts), EMBED_BATCH):
        batch = [t for _, t in excerpts[start : start + EMBED_BATCH]]
        vectors.extend(await llm.embed_documents(batch, title=doc.title))
    session.add_all(
        TrainerDocumentExcerpt(document_id=doc.id, n=n, page=page, text=text, embedding=vector)
        for n, ((page, text), vector) in enumerate(zip(excerpts, vectors, strict=True), start=1)
    )
    doc.status, doc.error, doc.chars = DocStatus.INGESTED, None, chars
    await session.flush()
    return {"status": "ingested", "excerpts": len(excerpts), "chars": chars}


async def search_excerpts(
    session: AsyncSession,
    *,
    query_vector: list[float],
    query_text: str,
    document_ids: list[uuid.UUID],
    k: int = 4,
    candidates: int = 20,
) -> list[ExcerptHit]:
    """Passages validés des seuls documents donnés (déjà autorisés par l'appelant), fusion RRF."""
    if not document_ids:
        return []
    E = TrainerDocumentExcerpt
    base = (
        select(E.document_id, E.n, E.page, E.text, TrainerDocument.title)
        .join(TrainerDocument, TrainerDocument.id == E.document_id)
        .where(E.document_id.in_(document_ids), E.validated.is_(True))
    )
    ranked: dict[tuple[uuid.UUID, int], list] = {}
    for rank, row in enumerate(
        await session.execute(base.order_by(E.embedding.cosine_distance(query_vector)).limit(candidates))
    ):
        ranked[(row.document_id, row.n)] = [row, 1 / (RRF_K + rank + 1)]
    if query_text.strip():
        tsquery = func.websearch_to_tsquery("french", query_text)
        text_rows = await session.execute(
            base.where(E.tsv.op("@@")(tsquery)).order_by(func.ts_rank_cd(E.tsv, tsquery).desc()).limit(candidates)
        )
        for rank, row in enumerate(text_rows):
            ranked.setdefault((row.document_id, row.n), [row, 0.0])[1] += 1 / (RRF_K + rank + 1)
    best = sorted(ranked.values(), key=lambda entry: entry[1], reverse=True)[:k]
    return [
        ExcerptHit(f"{r.document_id}#{r.n}", str(r.document_id), r.title, r.n, r.page, r.text, score)
        for r, score in best
    ]
