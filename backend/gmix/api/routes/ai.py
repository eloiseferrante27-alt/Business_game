"""Configuration IA par l'administrateur : enregistrement, modèles et essai réel avant utilisation."""

from typing import Annotated, Any

import httpx
from fastapi import APIRouter, Depends, HTTPException

from gmix.api.auth import require_roles
from gmix.db.models import User, UserRole
from gmix.llm.configuration import (
    AIConfiguration,
    AIConfigurationUpdate,
    merge_configuration,
    read_configuration,
    save_configuration,
)
from gmix.llm.ollama import OllamaClient, OllamaError
from gmix.llm.openai_compat import OpenAIClient

router = APIRouter(prefix="/api/v1/ai", tags=["réglages IA"])
Admin = Annotated[User, Depends(require_roles(UserRole.ADMIN))]


def validate_active(config: AIConfiguration, *, model: bool = False) -> None:
    endpoint = config.ollama_url if config.provider == "ollama" else config.api_url
    if not endpoint:
        raise HTTPException(400, "Renseignez l'adresse du serveur IA.")
    if model and config.provider == "openai" and not config.api_model:
        raise HTTPException(400, "Choisissez ou saisissez le modèle de l'API.")


def connection_error(exc: Exception) -> HTTPException:
    """Ne pas exposer les réponses brutes du fournisseur (elles peuvent contenir des secrets)."""
    message = str(exc).lower()
    if any(word in message for word in ("paused", "quota", "credit", "billing", "insufficient")):
        detail = "Clé API suspendue ou quota épuisé : vérifiez le compte chez le fournisseur."
    elif any(word in message for word in ("401", "403", "unauthorized", "invalid_api_key")):
        detail = "Clé API refusée : vérifiez la clé et ses droits chez le fournisseur."
    elif "404" in message:
        detail = "Endpoint ou modèle introuvable : vérifiez l'adresse et le nom du modèle."
    elif isinstance(exc, httpx.TimeoutException):
        detail = "Le serveur IA met trop de temps à répondre. Réessayez ou choisissez un autre modèle."
    else:
        detail = "Connexion IA impossible : vérifiez l'endpoint, le modèle et la disponibilité du fournisseur."
    return HTTPException(400, detail)


@router.get("/settings")
async def settings(user: Admin) -> dict[str, Any]:
    return read_configuration().public()


@router.put("/settings")
async def update_settings(body: AIConfigurationUpdate, user: Admin) -> dict[str, Any]:
    config = merge_configuration(body)
    validate_active(config, model=True)
    save_configuration(config)
    return config.public()


@router.post("/models")
async def models(body: AIConfigurationUpdate, user: Admin) -> dict[str, Any]:
    config = merge_configuration(body)
    validate_active(config)
    ollama = config.provider == "ollama"
    url = config.ollama_url if ollama else config.api_url
    key = (config.ollama_key if ollama else config.api_key).get_secret_value()
    try:
        async with httpx.AsyncClient(
            base_url=url, timeout=10, headers={"Authorization": f"Bearer {key}"} if key else None
        ) as client:
            response = await client.get("/api/tags" if ollama else "/models")
            if response.is_error:
                raise OllamaError(f"HTTP {response.status_code}: {response.text[:2000]}")
            data = response.json()
            entries = data.get("models" if ollama else "data", [])
            names = sorted({row["name" if ollama else "id"] for row in entries})
            return {"models": names}
    except (httpx.HTTPError, OllamaError, ValueError, KeyError, TypeError) as exc:
        raise connection_error(exc) from None


@router.post("/test")
async def test_connection(body: AIConfigurationUpdate, user: Admin) -> dict[str, Any]:
    config = merge_configuration(body)
    validate_active(config, model=True)
    local = OllamaClient(config.ollama_url, timeout_s=30, api_key=config.ollama_key.get_secret_value())
    client: OllamaClient | OpenAIClient = local
    model = config.ollama_model
    try:
        if config.provider == "openai":
            model = config.api_model
            client = OpenAIClient(
                config.api_url, config.api_key.get_secret_value(), model, local=local, serves=set(), timeout_s=30
            )
        elif not model:
            from gmix.llm.catalog import load_catalog

            catalog = load_catalog()
            model = catalog.models[catalog.task("factory.design").model].name
        result = await client.chat(
            model,
            [{"role": "user", "content": "Réponds simplement : OK"}],
            options={"num_predict": 32, "temperature": 0},
            think=False,
        )
        if not result.content.strip():
            raise HTTPException(400, "Le modèle n'a renvoyé aucun texte. Choisissez un autre modèle.")
        return {
            "ok": True,
            "model": model,
            "message": "IA fonctionnelle.",
            "reply": result.content.strip()[:200],
        }
    except (httpx.HTTPError, OllamaError, ValueError, KeyError, TypeError) as exc:
        raise connection_error(exc) from None
    finally:
        await client.aclose()
