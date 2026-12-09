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


async def test_charter_is_injected_in_world_and_tablet_without_editing_vendor(client):
    paths = [SOURCE_APP / "static/game3d.html", SOURCE_APP / "static/tablet/index.html"]
    original = {path: path.read_bytes() for path in paths}
    for url in ("/amine/", "/amine/tablet"):
        response = await client.get(url)
        assert response.text.count('data-gmix-charter="2026"') == 1
        assert 'href="/amine/_branding/charter.css"' in response.text
        assert response.text.index('data-gmix-charter="2026"') < response.text.index("</head>")
        assert int(response.headers["content-length"]) == len(response.content)
        head = await client.head(url)
        assert not head.content and head.headers["content-length"] == response.headers["content-length"]
    assert {path: path.read_bytes() for path in paths} == original


async def test_charter_assets_are_local_and_cannot_expose_other_integration_files(client):
    response = await client.get("/amine/_branding/charter.css")
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/css")
    assert "#0B3B2C" in response.text and "#F4F7F2" in response.text
    assert 'url("Inter-Regular.ttf")' in response.text
    assert 'url("InterDisplay-Bold.ttf")' in response.text
    assert "canvas" not in response.text  # Styles do not change the Three.js renderer.
    head = await client.head("/amine/_branding/charter.css")
    assert head.status_code == 200 and not head.content
    assert head.headers["content-length"] == response.headers["content-length"]
    assert (await client.get("/amine/_branding/provenance.json")).status_code == 404
    assert (await client.get("/amine/_branding/%2e%2e/provenance.json")).status_code == 404
    for name in ("Inter-Regular.ttf", "Inter-SemiBold.ttf", "InterDisplay-Bold.ttf", "InterDisplay-Black.ttf"):
        font = await client.get("/amine/_branding/" + name)
        assert font.status_code == 200 and font.content.startswith(b"\x00\x01\x00\x00")
    for name in ("gmix-logo.svg", "gmix-logo-inverse.svg", "gmix-symbol.svg"):
        logo = await client.get("/amine/_branding/" + name)
        assert logo.status_code == 200 and logo.headers["content-type"].startswith("image/svg+xml")
        assert logo.content == (SOURCE_APP.parents[2] / "branding" / name).read_bytes()
