"""Passages des documents du formateur (ADR 0013 §5 bis) : découpage pur, indexation, recherche filtrée."""

import uuid
from types import SimpleNamespace

import pytest
from sqlalchemy import delete, select, update

from gmix import storage
from gmix.db import get_sessionmaker
from gmix.db.models import DocStatus, TrainerDocument, TrainerDocumentExcerpt, User
from gmix.rag import excerpts
from gmix.rag.excerpts import MAX_EXCERPT_CHARS, index_document, search_excerpts, split_excerpts
from gmix.rag.retrieval import search


def _vec(i: int) -> list[float]:
    return [1.0 if j == i else 0.0 for j in range(768)]


class FakeLLM:
    catalog = SimpleNamespace(embedding_model=lambda: SimpleNamespace(name="fake"))

    async def embed_documents(self, texts: list[str], title: str | None = None) -> list[list[float]]:
        return [_vec(0 if "stock" in t else 1) for t in texts]


def test_split_respects_limits_and_never_overlaps() -> None:
    text = "\n\n".join(f"Phrase {i} du cours sur le stock. " * 12 for i in range(30)) + "x" * 1500
    parts = split_excerpts([(None, text)])
    assert parts and all(1 <= len(t) <= MAX_EXCERPT_CHARS for _, t in parts)
    joined = " ".join(t for _, t in parts)
    assert joined.replace(" ", "") == "".join(text.split())  # tout le texte, une seule fois


def test_split_keeps_pages_apart_and_skips_blank_ones() -> None:
    parts = split_excerpts([(1, "Court A."), (2, "  \n "), (3, "Court B.")])
    assert parts == [(1, "Court A."), (3, "Court B.")]


def test_split_markdown_and_plain_text_paragraphs() -> None:
    md = "# Titre\n\nUn paragraphe.\n\n- puce un\n- puce deux"
    assert split_excerpts([(None, md)]) == [(None, "# Titre Un paragraphe. - puce un - puce deux")]
    assert split_excerpts([(None, "")]) == []


def test_extract_then_split_for_pdf_md_txt(monkeypatch) -> None:
    for suffix in (".md", ".txt"):
        pages = excerpts.extract_pages(f"d{suffix}", "Le stock de sécurité.".encode())
        assert split_excerpts(pages) == [(None, "Le stock de sécurité.")]
    monkeypatch.setattr(excerpts, "extract_pages", lambda f, d: [(1, "Page un."), (2, "Page deux.")])
    assert split_excerpts(excerpts.extract_pages("x.pdf", b"")) == [(1, "Page un."), (2, "Page deux.")]


@pytest.fixture
async def owner():
    async with get_sessionmaker()() as session:
        user = User(username=f"t-exc-{uuid.uuid4().hex[:8]}", display_name="t", role="trainer")
        session.add(user)
        await session.commit()
        uid = user.id
    yield uid
    async with get_sessionmaker()() as session:
        await session.execute(delete(User).where(User.id == uid))
        await session.commit()


async def _doc(owner_id, data: bytes, monkeypatch, media_type="text/markdown") -> uuid.UUID:
    async with get_sessionmaker()() as session:
        doc = TrainerDocument(
            owner_id=owner_id, title="Cours", media_type=media_type, size=len(data),
            sha256=uuid.uuid4().hex + uuid.uuid4().hex, object_key="gmix-knowledge/formateur/x.md",
        )  # fmt: skip
        session.add(doc)
        await session.commit()
        return doc.id


@pytest.mark.integration
async def test_index_then_filtered_search_and_absent_from_global_search(owner, monkeypatch) -> None:
    async def fake_get(bucket: str, key: str) -> bytes:
        return b"Le stock de securite couvre la demande.\n\nLe transport maritime dure trois semaines."

    monkeypatch.setattr(storage, "get_bytes", fake_get)
    a, b = await _doc(owner, b"x", monkeypatch), await _doc(owner, b"y", monkeypatch)
    async with get_sessionmaker()() as session:
        for doc_id in (a, b):
            assert (await index_document(session, FakeLLM(), doc_id))["status"] == "ingested"  # type: ignore[arg-type]
        assert (await index_document(session, FakeLLM(), a))["status"] == "skipped"  # plus pending
        await session.commit()
    async with get_sessionmaker()() as session:
        doc = await session.get(TrainerDocument, a)
        assert doc.status == DocStatus.INGESTED and doc.chars > 0
        n = await session.scalar(select(TrainerDocumentExcerpt.n).where(TrainerDocumentExcerpt.document_id == a))
        assert n == 1  # deux paragraphes courts fusionnés en un passage
        # non validé : invisible
        assert await search_excerpts(session, query_vector=_vec(0), query_text="stock", document_ids=[a]) == []
        await session.execute(
            update(TrainerDocumentExcerpt).where(TrainerDocumentExcerpt.document_id.in_([a, b])).values(validated=True)
        )
        hits = await search_excerpts(session, query_vector=_vec(0), query_text="stock", document_ids=[a])
        assert [h.id for h in hits] == [f"{a}#1"] and hits[0].title == "Cours"
        both = await search_excerpts(session, query_vector=_vec(0), query_text="", document_ids=[a, b])
        assert {h.document_id for h in both} == {str(a), str(b)}
        assert await search_excerpts(session, query_vector=_vec(0), query_text="stock", document_ids=[]) == []
        # jamais dans search() (RAG vérifié)
        hits_all = await search(session, query_vector=_vec(0), query_text="stock", domain=None, k=50)
        assert not any("stock de securite couvre" in h.content for h in hits_all)
        await session.rollback()
    async with get_sessionmaker()() as session:
        await session.execute(delete(TrainerDocument).where(TrainerDocument.id.in_([a, b])))
        await session.commit()


@pytest.mark.integration
async def test_empty_text_is_refused(owner, monkeypatch) -> None:
    async def fake_get(bucket: str, key: str) -> bytes:
        return b" \n "

    monkeypatch.setattr(storage, "get_bytes", fake_get)
    doc_id = await _doc(owner, b"z", monkeypatch)
    async with get_sessionmaker()() as session:
        with pytest.raises(ValueError, match="sans texte"):
            await index_document(session, FakeLLM(), doc_id)  # type: ignore[arg-type]
