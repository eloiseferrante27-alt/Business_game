"""Le projet importé reste accessible sous le serveur principal, avec ses propres URLs et sauvegardes."""

import json

import httpx
import pytest
from fastapi import FastAPI

from gmix.amine_project import SOURCE_APP, AmineProject, localize_links


@pytest.fixture
async def client(tmp_path):
    app = FastAPI()
    app.mount("/amine", AmineProject(data_dir=tmp_path))
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as client:
        yield client


async def test_imported_game_and_tablet_assets_use_the_mounted_server(client):
    page = await client.get("/amine/")
    assert page.status_code == 200
    assert 'src="/amine/static/game3d.js"' in page.text
    assert (await client.get("/amine/static/three.module.js")).status_code == 200
    script = await client.get("/amine/static/game3d.js")
    assert 'fetch("/amine/api/v2/tablet")' in script.text
    tablet = await client.get("/amine/tablet")
    assert tablet.status_code == 200
    assert 'src="/amine/static/tablet/app.js"' in tablet.text
    bridge = await client.get("/amine/static/tablet-bridge.js")
    assert 'new URL("/amine/tablet", window.location.origin)' in bridge.text
    assert 'a[href="/amine/"]' in bridge.text


async def test_imported_simulation_keeps_an_independent_save(client, tmp_path):
    response = await client.get("/amine/api/state")
    assert response.status_code == 200
    assert response.json()["schema_version"] == 3
    assert (tmp_path / "gmix.db").is_file()
    saved = json.loads((SOURCE_APP / "scenarios" / "default.json").read_text())
    assert saved  # Le scénario original n'est pas remplacé par un scénario du principal.
    assert (await client.get("/amine/health")).json() == {"status": "ok"}


async def test_transformed_assets_keep_consistent_range_and_head_headers(client):
    url = "/amine/static/tablet-bridge.js"
    full = await client.get(url)
    partial = await client.get(url, headers={"Range": "bytes=0-400"})
    assert partial.status_code == 200
    assert partial.content == full.content
    assert "content-range" not in partial.headers
    assert int(partial.headers["content-length"]) == len(partial.content)
    head = await client.head(url)
    assert head.status_code == 200
    assert not head.content
    assert head.headers["content-length"] == full.headers["content-length"]


def test_link_adapter_keeps_external_urls_fragments_and_math_unchanged():
    original = 'fetch("/api/state"); window.open(`/tablet/#surexel/${dept}`); x.split("/");'
    result = localize_links(original, "/amine")
    assert 'fetch("/amine/api/state")' in result
    assert "`/amine/tablet/#surexel/${dept}`" in result
    assert 'x.split("/")' in result
    assert localize_links('href="https://example.com/static/x" href="#kpis"', "/amine") == (
        'href="https://example.com/static/x" href="#kpis"'
    )


async def test_missing_source_reports_unavailable(tmp_path):
    app = AmineProject(source=tmp_path / "absent")
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as client:
        assert (await client.get("/")).status_code == 503
