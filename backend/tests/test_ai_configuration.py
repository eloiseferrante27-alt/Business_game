"""Réglages IA : droits, secrets, endpoints, erreurs fournisseur et routage des prochaines demandes."""

import json
import os
import uuid
from types import SimpleNamespace
from typing import Any

import httpx
import pytest
from pydantic import SecretStr

from gmix.api import auth
from gmix.api.main import app
from gmix.db.models import User, UserRole
from gmix.llm import configuration
from gmix.llm.catalog import load_catalog
from gmix.llm.configuration import AIConfiguration, AIConfigurationUpdate, merge_configuration, save_configuration
from gmix.llm.service import LLMService

HTTPClient = httpx.AsyncClient


@pytest.fixture(autouse=True)
def isolated_settings(tmp_path, monkeypatch):
    monkeypatch.setattr(configuration, "CONFIG_PATH", tmp_path / "ai-settings.local.json")
    monkeypatch.setattr(
        configuration,
        "get_settings",
        lambda: SimpleNamespace(
            llm_provider="ollama",
            ollama_base_url="http://localhost:11434",
            ollama_api_key="",
            openai_base_url="",
            openai_model="",
            openai_api_key="",
        ),
    )
    user = User(id=uuid.uuid4(), username="admin", display_name="Admin", role=UserRole.ADMIN)
    app.dependency_overrides[auth.current_user] = lambda: user
    yield user
    app.dependency_overrides.pop(auth.current_user, None)


@pytest.fixture
async def client():
    async with HTTPClient(transport=httpx.ASGITransport(app=app), base_url="http://app.test") as client:
        yield client


def mock_provider(monkeypatch, handler):
    monkeypatch.setattr(
        httpx, "AsyncClient", lambda **kwargs: HTTPClient(**kwargs, transport=httpx.MockTransport(handler))
    )


async def test_save_masks_secrets_and_survives_reload(client):
    response = await client.put(
        "/api/v1/ai/settings",
        json={
            "provider": "openai",
            "api_url": "https://provider.test/v1/chat/completions/",
            "api_model": "chat-model",
            "api_key": "private-key",
        },
    )
    assert response.status_code == 200
    assert response.json()["api_url"] == "https://provider.test/v1"
    assert response.json()["has_api_key"] is True
    assert "private-key" not in response.text and "api_key" not in response.json()
    settings = configuration.read_configuration()
    assert settings.api_key.get_secret_value() == "private-key"
    assert "private-key" not in repr(settings)
    assert (await client.get("/api/v1/ai/settings")).json() == response.json()
    if os.name == "posix":
        assert configuration.CONFIG_PATH.stat().st_mode & 0o777 == 0o600


def test_keys_are_preserved_only_for_the_same_endpoint_and_can_be_cleared():
    save_configuration(AIConfiguration(api_url="https://first.test/v1", api_key=SecretStr("secret")))
    same = merge_configuration(AIConfigurationUpdate(api_url="https://first.test/v1/", api_key=None))
    assert same.api_key.get_secret_value() == "secret"
    changed = merge_configuration(AIConfigurationUpdate(api_url="https://other.test/v1"))
    assert changed.api_key.get_secret_value() == ""
    removed = merge_configuration(AIConfigurationUpdate(api_key=""))
    assert removed.api_key.get_secret_value() == ""


@pytest.mark.parametrize("role", [UserRole.PLAYER, UserRole.TRAINER])
async def test_settings_are_admin_only(client, isolated_settings, role):
    isolated_settings.role = role
    for method, path in [("GET", "settings"), ("PUT", "settings"), ("POST", "models"), ("POST", "test")]:
        response = await client.request(method, f"/api/v1/ai/{path}", json={} if method != "GET" else None)
        assert response.status_code == 403
    assert not configuration.CONFIG_PATH.exists()


async def test_anonymous_cannot_read_configuration(client):
    app.dependency_overrides.pop(auth.current_user)
    assert (await client.get("/api/v1/ai/settings")).status_code == 401


@pytest.mark.parametrize("url", ["file:///tmp/config", "https://user:secret@provider.test", "https://a.test?key=x"])
async def test_invalid_endpoints_do_not_save(client, url):
    response = await client.put("/api/v1/ai/settings", json={"ollama_url": url})
    assert response.status_code == 422
    assert not configuration.CONFIG_PATH.exists()


async def test_active_api_requires_endpoint_and_model(client):
    for data in [{"provider": "openai"}, {"provider": "openai", "api_url": "https://p.test/v1"}]:
        assert (await client.put("/api/v1/ai/settings", json=data)).status_code == 400
    assert not configuration.CONFIG_PATH.exists()


@pytest.mark.parametrize(
    "provider, data, path, expected",
    [
        ("ollama", {"models": [{"name": "z:1"}, {"name": "a:2"}]}, "/api/tags", ["a:2", "z:1"]),
        ("openai", {"data": [{"id": "chat-b"}, {"id": "chat-a"}]}, "/v1/models", ["chat-a", "chat-b"]),
    ],
)
async def test_lists_real_models_without_saving(client, monkeypatch, provider, data, path, expected):
    requests = []

    def handler(request):
        requests.append(request)
        return httpx.Response(200, json=data)

    mock_provider(monkeypatch, handler)
    response = await client.post(
        "/api/v1/ai/models",
        json={
            "provider": provider,
            "api_url": "https://p.test/v1",
            "api_key": "candidate-key",
        },
    )
    assert response.status_code == 200 and response.json()["models"] == expected
    assert requests[0].url.path == path
    if provider == "openai":
        assert requests[0].headers["Authorization"] == "Bearer candidate-key"
    assert not configuration.CONFIG_PATH.exists()


async def test_saved_key_is_not_sent_to_changed_endpoint(client, monkeypatch):
    save_configuration(AIConfiguration(api_url="https://old.test/v1", api_key=SecretStr("secret")))

    def handler(request):
        assert "authorization" not in request.headers
        return httpx.Response(200, json={"data": []})

    mock_provider(monkeypatch, handler)
    response = await client.post("/api/v1/ai/models", json={"provider": "openai", "api_url": "https://new.test/v1"})
    assert response.status_code == 200


async def test_test_sends_a_real_chat_request_without_saving(client, monkeypatch):
    def handler(request):
        assert request.url.path == "/v1/chat/completions"
        assert json.loads(request.content)["model"] == "chosen-model"
        return httpx.Response(200, json={"choices": [{"message": {"content": "OK"}}]})

    mock_provider(monkeypatch, handler)
    response = await client.post(
        "/api/v1/ai/test",
        json={
            "provider": "openai",
            "api_url": "https://p.test/v1",
            "api_model": "chosen-model",
            "api_key": "secret",
        },
    )
    assert response.status_code == 200 and response.json()["ok"] is True
    assert response.json()["model"] == "chosen-model"
    assert response.json()["reply"] == "OK"
    assert not configuration.CONFIG_PATH.exists()


async def test_empty_model_reply_is_not_reported_as_functional(client, monkeypatch):
    mock_provider(monkeypatch, lambda request: httpx.Response(200, json={"choices": [{"message": {"content": ""}}]}))
    response = await client.post(
        "/api/v1/ai/test",
        json={
            "provider": "openai",
            "api_url": "https://p.test/v1",
            "api_model": "chosen-model",
        },
    )
    assert response.status_code == 400
    assert "aucun texte" in response.json()["detail"]


@pytest.mark.parametrize(
    "status, error, expected",
    [
        (500, "API key is paused: private-key", "suspendue"),
        (401, "private-key is invalid", "refusée"),
        (404, "private-key model missing", "introuvable"),
    ],
)
async def test_provider_errors_are_actionable_and_do_not_expose_secrets(client, monkeypatch, status, error, expected):
    mock_provider(monkeypatch, lambda request: httpx.Response(status, json={"error": error}))
    for path in ("models", "test"):
        response = await client.post(
            f"/api/v1/ai/{path}",
            json={
                "provider": "openai",
                "api_url": "https://p.test/v1",
                "api_model": "m",
                "api_key": "private-key",
            },
        )
        assert response.status_code == 400 and expected in response.json()["detail"]
        assert "private-key" not in response.text


async def test_next_request_uses_saved_model_and_does_not_mutate_catalog(monkeypatch):
    calls: list[dict[str, Any]] = []

    def handler(request):
        if request.url.path == "/api/tags":
            return httpx.Response(200, json={"models": [{"name": "chosen:1"}]})
        body = json.loads(request.content)
        calls.append(body)
        return httpx.Response(200, json={"message": {"content": "Bonjour"}, "model": body["model"]})

    mock_provider(monkeypatch, handler)
    original = load_catalog().model_dump()
    previous = LLMService.from_settings(with_cache=False)
    try:
        save_configuration(AIConfiguration(ollama_model="chosen:1"))
        current = LLMService.from_settings(with_cache=False)
        try:
            await current.text("npc.bark", [{"role": "user", "content": "Bonjour"}])
            assert calls[-1]["model"] == "chosen:1"
            assert previous.catalog.model_dump() == original
            assert load_catalog().model_dump() == original
        finally:
            await current.aclose()
    finally:
        await previous.aclose()


async def test_cache_is_scoped_to_provider_endpoint(monkeypatch):
    rows = {}

    async def get(key):
        return rows.get(key)

    async def put(key, task, usage, response):
        rows[key] = response

    def handler(request):
        if request.url.path == "/api/tags":
            return httpx.Response(200, json={"models": [{"name": "qwen2.5:1.5b"}]})
        return httpx.Response(200, json={"message": {"content": request.url.host}})

    mock_provider(monkeypatch, handler)
    cache = SimpleNamespace(get=get, put=put)
    config = AIConfiguration(ollama_model="qwen2.5:1.5b")
    save_configuration(config)
    first = LLMService.from_settings(with_cache=False)
    first.cache = cache
    messages = [{"role": "user", "content": "Bonjour"}]
    task = first.catalog.tasks["npc.bark"]
    task.cache = True
    await first.text("npc.bark", messages)
    save_configuration(config.model_copy(update={"ollama_url": "http://other.test:11434"}))
    second = LLMService.from_settings(with_cache=False)
    second.cache = cache
    second.catalog.tasks["npc.bark"].cache = True
    result = await second.text("npc.bark", messages)
    assert not result.cached and result.content == "other.test"
    await first.aclose()
    await second.aclose()
