"""Documents du formateur liés à un jeu (ADR 0013 §5 bis, étape 3b) : lien à la conception, passages cités comparés
à la base (422), publication refusée (409) tant qu'un passage n'est pas validé. Spec écrite à la main (citation par
l'IA : T9). Nécessite la base Docker ; Kafka et RustFS sont simulés."""

import uuid
from typing import Any

import pytest
from sqlalchemy import select

from gmix.db import get_sessionmaker
from gmix.db.models import EMBED_DIM, DocStatus, GameDocument, TrainerDocument, TrainerDocumentExcerpt

from .test_documents_api import Env, _env
from .test_spec_contract import designed_spec, usine_pack  # noqa: F401

pytestmark = pytest.mark.integration
GAMES = "/api/v1/games"
TEXT = "Un passage cité tel quel."
BRIEF = "Former des étudiants au goulot et à la maintenance préventive."


async def _document(owner: uuid.UUID, status: DocStatus = DocStatus.INGESTED, validated: bool = True) -> uuid.UUID:
    doc = TrainerDocument(
        owner_id=owner, title="Cours", media_type="text/markdown", size=10, sha256=uuid.uuid4().hex + "0" * 32,
        object_key="k", status=status,
    )  # fmt: skip
    async with get_sessionmaker()() as session:
        session.add(doc)
        await session.flush()
        session.add(
            TrainerDocumentExcerpt(document_id=doc.id, n=1, text=TEXT, validated=validated, embedding=[0.0] * EMBED_DIM)
        )
        await session.commit()
        return doc.id


def _spec(doc: uuid.UUID, **changes: Any) -> dict[str, Any]:
    spec = designed_spec()
    cited = {"id": f"{doc}#1", "document_id": str(doc), "title": "Cours", "text": TEXT} | changes
    spec["trainer_excerpts"] = [cited]
    spec["design"]["objectives"][0]["excerpt_ids"] = [cited["id"]]
    return spec


async def _game(env: Env) -> str:
    """Jeu du formateur sans passage, importé, auquel on lie le document ensuite."""
    answer = await env.client.post(f"{GAMES}/import", json=designed_spec(), headers=env.heads["trainer"])
    assert answer.status_code == 201, answer.text
    return answer.json()["id"]


async def _link(game: str, doc: uuid.UUID) -> None:
    async with get_sessionmaker()() as session:
        session.add(GameDocument(game_id=uuid.UUID(game), document_id=doc))
        await session.commit()


async def test_design_links_documents_and_checks_them(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        mine = await _document(env.ids["trainer"])
        pending = await _document(env.ids["trainer"], DocStatus.PENDING)
        theirs = await _document(env.ids["other"])
        designs = f"{GAMES}/designs"
        head = env.heads["trainer"]
        body = {"pack": "usine", "brief": BRIEF, "seed": 3}
        assert (
            await env.client.post(designs, json=body | {"document_ids": [str(theirs)]}, headers=head)
        ).status_code == 404
        late = await env.client.post(designs, json=body | {"document_ids": [str(pending)]}, headers=head)
        assert late.status_code == 409 and late.json()["detail"] == "Document pas encore indexé"
        assert (
            await env.client.post(designs, json=body | {"document_ids": [str(mine)]}, headers=env.heads["player"])
        ).status_code == 403
        ok = await env.client.post(designs, json=body | {"document_ids": [str(mine)]}, headers=head)
        assert ok.status_code == 202, ok.text
        detail = await env.client.get(f"{GAMES}/{ok.json()['game_id']}", headers=head)
        assert detail.json()["document_ids"] == [str(mine)]
        assert (await env.client.get(f"{GAMES}/{ok.json()['game_id']}", headers=env.heads["other"])).status_code == 404


@pytest.mark.usefixtures("usine_pack")
async def test_spec_write_refuses_unknown_modified_or_unlinked_excerpts(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        doc = await _document(env.ids["trainer"], validated=False)
        game, head = await _game(env), env.heads["trainer"]
        url = f"{GAMES}/{game}/spec"
        unlinked = await env.client.put(url, json=_spec(doc), headers=head)
        assert unlinked.status_code == 422 and "document non lié" in unlinked.json()["detail"]["errors"][0]
        await _link(game, doc)
        assert (
            await env.client.put(url, json=_spec(doc), headers=head)
        ).status_code == 200  # brouillon : non validé accepté
        changed = await env.client.put(url, json=_spec(doc, text="Texte modifié."), headers=head)
        assert changed.status_code == 422 and "texte, titre ou page différent" in changed.json()["detail"]["errors"][0]
        retitled = await env.client.put(url, json=_spec(doc, title="Autre"), headers=head)
        assert retitled.status_code == 422
        async with get_sessionmaker()() as session:  # passage disparu de la base : inconnu
            row = await session.get(TrainerDocumentExcerpt, (doc, 1))
            await session.delete(row)
            await session.commit()
        unknown = await env.client.put(url, json=_spec(doc), headers=head)
        assert unknown.status_code == 422 and "inconnu" in unknown.json()["detail"]["errors"][0]
        imported = await env.client.post(f"{GAMES}/import", json=_spec(doc), headers=head)
        assert imported.status_code == 422 and imported.json()["detail"]["message"] == "Passages du formateur refusés"


@pytest.mark.usefixtures("usine_pack")
async def test_publish_needs_validated_excerpts(monkeypatch: pytest.MonkeyPatch) -> None:
    async with _env(monkeypatch) as env:
        doc = await _document(env.ids["trainer"], validated=False)
        game, head = await _game(env), env.heads["trainer"]
        await _link(game, doc)
        assert (await env.client.put(f"{GAMES}/{game}/spec", json=_spec(doc), headers=head)).status_code == 200
        publish = f"{GAMES}/{game}/publish"
        refused = await env.client.post(publish, headers=head)
        assert refused.status_code == 409, refused.text
        assert refused.json()["detail"]["message"] == "Passages du formateur à valider"
        assert "non validé" in refused.json()["detail"]["errors"][0]
        async with get_sessionmaker()() as session:
            row = await session.get(TrainerDocumentExcerpt, (doc, 1))
            row.validated = True
            await session.commit()
        assert (await env.client.post(publish, headers=env.heads["player"])).status_code == 403
        assert (await env.client.post(publish, headers=env.heads["other"])).status_code == 404
        done = await env.client.post(publish, headers=head)
        assert done.status_code == 200, done.text
        assert done.json()["status"] == "ready" and done.json()["spec"]["trainer_excerpts"][0]["validated"] is True
        async with get_sessionmaker()() as session:
            assert await session.scalar(select(GameDocument.game_id).where(GameDocument.game_id == uuid.UUID(game)))
