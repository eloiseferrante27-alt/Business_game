"""Routes /api/v1/documents (ADR 0013 §5 bis) : droits des trois rôles, codes et messages, suppression, validation.
Nécessite la base Docker ; RustFS et Kafka sont simulés (aucune indexation : le worker `rag` est testé à part)."""

import uuid
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from dataclasses import dataclass, field
from typing import Any

import httpx
import pytest
from sqlalchemy import delete, func, select

from gmix import storage
from gmix.api.auth import create_access_token
from gmix.api.main import app
from gmix.api.routes import documents
from gmix.db import get_engine, get_sessionmaker
from gmix.db.models import (
    EMBED_DIM,
    BusinessGame,
    DocStatus,
    GameStatus,
    TrainerDocument,
    TrainerDocumentExcerpt,
    User,
    UserRole,
)
from gmix.messaging.topics import AUDIT, RAG_COMMANDS
from gmix.tools.create_user import create_user

pytestmark = pytest.mark.integration
URL = "/api/v1/documents"
MD = {"Content-Type": "text/markdown; charset=utf-8"}


@dataclass
class Env:
    client: httpx.AsyncClient
    heads: dict[str, dict[str, str]]
    ids: dict[str, uuid.UUID]
    sent: list[tuple[str, str]] = field(default_factory=list)  # (topic, type)
    objects: dict[str, bytes] = field(default_factory=dict)

    async def upload(self, who: str, body: bytes = b"# Titre\n\nUn texte.", title: str = "Cours", **headers: str):
        head = self.heads[who] | (headers or MD)
        return await self.client.post(URL, params={"title": title}, content=body, headers=head)


class _FakeProducer:
    def __init__(self, env: Env, fail: bool = False) -> None:
        self.env, self.fail = env, fail

    async def publish(self, topic: Any, event: Any, key: str | None = None) -> None:
        if self.fail and topic is RAG_COMMANDS:
            raise RuntimeError("kafka")
        self.env.sent.append((topic.name, event.type))


@asynccontextmanager
async def _env(monkeypatch: pytest.MonkeyPatch) -> AsyncIterator[Env]:
    """Comptes jetables (formateur, autre formateur, joueur, admin) ; stockage et Kafka simulés."""
    suffix = uuid.uuid4().hex[:8]
    roles = {"trainer": UserRole.TRAINER, "other": UserRole.TRAINER, "player": UserRole.PLAYER, "admin": UserRole.ADMIN}
    heads, ids = {}, {}
    for name, role in roles.items():
        user = await create_user(f"{name}-{suffix}", "mdp-de-test-1", role)
        heads[name] = {"Authorization": f"Bearer {create_access_token(user)}"}
        ids[name] = user.id
    try:
        async with (
            app.router.lifespan_context(app),
            httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as client,
        ):
            env = Env(client, heads, ids)

            async def put_bytes(bucket: str, key: str, data: bytes, content_type: str = "") -> None:
                env.objects[key] = data

            async def delete_object(bucket: str, key: str) -> None:
                env.objects.pop(key, None)

            monkeypatch.setattr(storage, "put_bytes", put_bytes)
            monkeypatch.setattr(storage, "delete_object", delete_object)
            app.state.producer = _FakeProducer(env)
            yield env
            app.state.producer = None
    finally:
        async with get_sessionmaker()() as session:
            await session.execute(delete(BusinessGame).where(BusinessGame.created_by.in_(ids.values())))
            await session.execute(delete(User).where(User.username.like(f"%-{suffix}")))
            await session.commit()
        await get_engine().dispose()


async def _add_excerpt(doc_id: str, n: int = 1, validated: bool = False) -> None:
    async with get_sessionmaker()() as session:
        session.add(
            TrainerDocumentExcerpt(
                document_id=uuid.UUID(doc_id),
                n=n,
                text=f"Passage {n}",
                validated=validated,
                embedding=[0.0] * EMBED_DIM,
            )
        )
        await session.commit()


async def _publish_citing(owner: uuid.UUID, doc_id: str, n: int = 1) -> None:
    cited = [{"id": f"{doc_id}#{n}", "document_id": doc_id, "title": "Cours", "text": "x", "validated": True}]
    async with get_sessionmaker()() as session:
        session.add(
            BusinessGame(
                domain_slug="supply-chain", title="Publié", brief="b", status=GameStatus.READY, created_by=owner,
                spec={"trainer_excerpts": cited},
            )
        )  # fmt: skip
        await session.commit()


async def test_upload_created_pending_with_command_audit_and_object(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        answer = await env.upload("trainer")
        assert answer.status_code == 201, answer.text
        doc = answer.json()
        assert doc["status"] == "pending" and doc["title"] == "Cours" and doc["media_type"] == "text/markdown"
        assert doc["owner_id"] == str(env.ids["trainer"]) and doc["excerpts_count"] == 0
        assert list(env.objects) == [f"formateur/{env.ids['trainer']}/{doc['document_id']}.md"]
        assert (RAG_COMMANDS.name, "document.requested") in env.sent and (AUDIT.name, "document.uploaded") in env.sent


async def test_upload_same_file_returns_200_and_sends_nothing_new(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        first = (await env.upload("trainer")).json()
        env.sent.clear()
        again = await env.upload("trainer", title="Autre titre")
        assert again.status_code == 200 and again.json()["document_id"] == first["document_id"]
        assert env.sent == []
        # un autre formateur peut déposer le même fichier : c'est un autre document
        other = await env.upload("other")
        assert other.status_code == 201 and other.json()["document_id"] != first["document_id"]


async def test_upload_failed_document_is_requeued(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        doc = (await env.upload("trainer")).json()
        async with get_sessionmaker()() as session:
            row = await session.get(TrainerDocument, uuid.UUID(doc["document_id"]))
            row.status, row.error = DocStatus.FAILED, "PDF sans texte"
            await session.commit()
        env.sent.clear()
        again = await env.upload("trainer")
        assert again.status_code == 200 and again.json()["status"] == "pending" and again.json()["error"] is None
        assert (RAG_COMMANDS.name, "document.requested") in env.sent


async def test_upload_refusals(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        answer = await env.upload("trainer", **{"Content-Type": "image/png"})
        assert answer.status_code == 415 and answer.json()["detail"] == "Format accepté : PDF, Markdown ou texte"
        answer = await env.upload("trainer", b"x" * (documents.MAX_BYTES + 1))
        assert answer.status_code == 413 and answer.json()["detail"] == "Document trop lourd : 5 Mo au plus"
        for body, headers, message in [
            (b" \n ", MD, "Document vide"),
            (b"\xff\xfe\xfa", MD, "Texte UTF-8 attendu"),
            (b"pas un pdf", {"Content-Type": "application/pdf"}, "PDF illisible"),
        ]:
            answer = await env.upload("trainer", body, **headers)
            assert answer.status_code == 422 and answer.json()["detail"] == message
        assert env.objects == {}
        too_long = await env.client.post(
            URL, params={"title": "x" * 121}, content=b"a", headers=env.heads["trainer"] | MD
        )
        assert too_long.status_code == 422
        no_title = await env.client.post(URL, content=b"a", headers=env.heads["trainer"] | MD)
        assert no_title.status_code == 422


async def test_upload_accepts_pdf_signature_and_plain_text(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        pdf = await env.upload("trainer", b"%PDF-1.7 ...", **{"Content-Type": "application/pdf"})
        txt = await env.upload("trainer", b"\xef\xbb\xbfbonjour", **{"Content-Type": "text/plain"})
        assert (pdf.status_code, txt.status_code) == (201, 201)
        assert sorted(k.rsplit(".", 1)[1] for k in env.objects) == ["pdf", "txt"]


async def test_upload_21st_document_is_409(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        monkeypatch.setattr(documents, "MAX_DOCUMENTS", 2)
        assert [(await env.upload("trainer", f"doc {i}".encode())).status_code for i in range(2)] == [201, 201]
        answer = await env.upload("trainer", b"doc 3")
        assert answer.status_code == 409 and answer.json()["detail"] == "20 documents au plus : supprimez-en un"
        assert (await env.upload("trainer", b"doc 0")).status_code == 200  # déjà déposé : pas de refus
        assert (await env.upload("other", b"doc 3")).status_code == 201  # le plafond est par propriétaire


async def test_upload_kafka_down_is_503_and_keeps_nothing(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        app.state.producer = _FakeProducer(env, fail=True)
        answer = await env.upload("trainer")
        assert answer.status_code == 503, answer.text
        assert env.objects == {}
        async with get_sessionmaker()() as session:
            owned = (
                select(func.count()).select_from(TrainerDocument).where(TrainerDocument.owner_id == env.ids["trainer"])
            )
            assert await session.scalar(owned) == 0


async def test_upload_publishes_nothing_without_kafka_producer(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:

        async def no_producer(app_: Any) -> None:
            return None

        monkeypatch.setattr("gmix.api.deps.ensure_producer", no_producer)
        answer = await env.upload("trainer")
        assert answer.status_code == 503 and env.objects == {}


async def test_list_and_get_visibility_by_role(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        mine = (await env.upload("trainer", b"un")).json()
        theirs = (await env.upload("other", b"deux")).json()
        await _add_excerpt(mine["document_id"], 1, validated=True)
        await _add_excerpt(mine["document_id"], 2)
        listed = {w: (await env.client.get(URL, headers=env.heads[w])).json() for w in ("trainer", "other", "admin")}
        ids = {w: {d["document_id"] for d in docs} for w, docs in listed.items()}
        assert ids["trainer"] == {mine["document_id"]} and ids["other"] == {theirs["document_id"]}
        assert {mine["document_id"], theirs["document_id"]} <= ids["admin"]
        assert listed["trainer"][0]["excerpts_count"] == 2
        got = await env.client.get(f"{URL}/{mine['document_id']}", headers=env.heads["trainer"])
        body = got.json()
        assert got.status_code == 200 and [e["n"] for e in body["excerpts"]] == [1, 2]
        assert body["excerpts"][0] == {
            "id": f"{mine['document_id']}#1", "n": 1, "page": None, "text": "Passage 1", "validated": True,
        }  # fmt: skip
        assert (await env.client.get(f"{URL}/{mine['document_id']}", headers=env.heads["admin"])).status_code == 200


async def test_every_route_player_403_other_trainer_404(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        doc = (await env.upload("trainer")).json()["document_id"]
        await _add_excerpt(doc)
        calls = [
            ("GET", URL, None), ("GET", f"{URL}/{doc}", None), ("PUT", f"{URL}/{doc}/excerpts/1", {"validated": True}),
            ("DELETE", f"{URL}/{doc}", None),
        ]  # fmt: skip
        for method, url, json in calls:
            denied = await env.client.request(method, url, json=json, headers=env.heads["player"])
            assert denied.status_code == 403, (method, url)
            assert denied.json()["detail"] == "Action réservée à un autre rôle"
        upload = await env.upload("player")
        assert upload.status_code == 403
        for method, url, json in calls[1:]:
            hidden = await env.client.request(method, url, json=json, headers=env.heads["other"])
            assert hidden.status_code == 404 and hidden.json()["detail"] == "Document introuvable", (method, url)
        assert (await env.client.get(f"{URL}/{uuid.uuid4()}", headers=env.heads["trainer"])).status_code == 404
        # le document est intact, et l'admin accède à tout
        assert (await env.client.get(f"{URL}/{doc}", headers=env.heads["trainer"])).status_code == 200
        put = await env.client.put(f"{URL}/{doc}/excerpts/1", json={"validated": True}, headers=env.heads["admin"])
        assert put.status_code == 200
        assert (await env.client.delete(f"{URL}/{doc}", headers=env.heads["admin"])).status_code == 204


async def test_validate_excerpt_sets_and_clears_with_audit(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        doc = (await env.upload("trainer")).json()["document_id"]
        await _add_excerpt(doc)
        on = await env.client.put(f"{URL}/{doc}/excerpts/1", json={"validated": True}, headers=env.heads["trainer"])
        assert on.status_code == 200 and on.json() == {"id": f"{doc}#1", "validated": True}
        async with get_sessionmaker()() as session:
            row = await session.get(TrainerDocumentExcerpt, (uuid.UUID(doc), 1))
            assert row.validated and row.validated_by == env.ids["trainer"] and row.validated_at is not None
        off = await env.client.put(f"{URL}/{doc}/excerpts/1", json={"validated": False}, headers=env.heads["trainer"])
        assert off.json()["validated"] is False
        assert (AUDIT.name, "excerpt.validated") in env.sent
        missing = await env.client.put(
            f"{URL}/{doc}/excerpts/9", json={"validated": True}, headers=env.heads["trainer"]
        )
        assert missing.status_code == 404 and missing.json()["detail"] == "Passage introuvable"
        bad = await env.client.put(
            f"{URL}/{doc}/excerpts/1", json={"validated": "peut-être"}, headers=env.heads["trainer"]
        )
        assert bad.status_code == 422


async def test_unvalidate_cited_excerpt_is_409_but_validating_is_free(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        doc = (await env.upload("trainer")).json()["document_id"]
        await _add_excerpt(doc, 1, validated=True)
        await _add_excerpt(doc, 2, validated=True)
        await _publish_citing(env.ids["trainer"], doc, 1)
        blocked = await env.client.put(
            f"{URL}/{doc}/excerpts/1", json={"validated": False}, headers=env.heads["trainer"]
        )
        assert blocked.status_code == 409 and blocked.json()["detail"] == "Ce passage est cité par un jeu publié"
        free = await env.client.put(f"{URL}/{doc}/excerpts/2", json={"validated": False}, headers=env.heads["trainer"])
        assert free.status_code == 200
        keep = await env.client.put(f"{URL}/{doc}/excerpts/1", json={"validated": True}, headers=env.heads["trainer"])
        assert keep.status_code == 200


async def test_delete_removes_row_excerpts_and_object(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        doc = (await env.upload("trainer")).json()["document_id"]
        await _add_excerpt(doc)
        answer = await env.client.delete(f"{URL}/{doc}", headers=env.heads["trainer"])
        assert answer.status_code == 204 and answer.content == b""
        assert env.objects == {} and (AUDIT.name, "document.deleted") in env.sent
        async with get_sessionmaker()() as session:
            assert await session.get(TrainerDocument, uuid.UUID(doc)) is None
            left = (
                select(func.count())
                .select_from(TrainerDocumentExcerpt)
                .where(TrainerDocumentExcerpt.document_id == uuid.UUID(doc))
            )
            assert await session.scalar(left) == 0
        assert (await env.client.delete(f"{URL}/{doc}", headers=env.heads["trainer"])).status_code == 404


async def test_delete_cited_by_published_game_is_409_and_keeps_everything(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        doc = (await env.upload("trainer")).json()["document_id"]
        await _add_excerpt(doc)
        await _publish_citing(env.ids["trainer"], doc)
        answer = await env.client.delete(f"{URL}/{doc}", headers=env.heads["trainer"])
        assert answer.status_code == 409 and answer.json()["detail"] == "Document cité par un jeu publié"
        assert len(env.objects) == 1
        assert (await env.client.get(f"{URL}/{doc}", headers=env.heads["trainer"])).json()["excerpts_count"] == 1


async def test_upload_garbage_content_length_is_not_a_500(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        answer = await env.upload("trainer", **MD, **{"Content-Length": "abc"})
        assert answer.status_code < 500, answer.text
