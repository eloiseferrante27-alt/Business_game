"""Réglages IA locaux du serveur ; les clés ne sont jamais renvoyées au client."""

import hashlib
import os
import tempfile
from pathlib import Path
from typing import Literal
from urllib.parse import urlsplit

from pydantic import BaseModel, ConfigDict, Field, SecretStr, field_validator

from gmix.settings import REPO_ROOT, get_settings

CONFIG_PATH = REPO_ROOT / "ai-settings.local.json"


class AIConfiguration(BaseModel):
    model_config = ConfigDict(extra="forbid")

    provider: Literal["ollama", "openai"] = "ollama"
    ollama_url: str = "http://localhost:11434"
    ollama_model: str = Field(default="", max_length=256)
    ollama_key: SecretStr = SecretStr("")
    api_url: str = ""
    api_model: str = Field(default="", max_length=256)
    api_key: SecretStr = SecretStr("")

    @field_validator("ollama_url", "api_url")
    @classmethod
    def endpoint(cls, value: str) -> str:
        value = value.strip().rstrip("/")
        if not value:
            return value
        parts = urlsplit(value)
        if (
            parts.scheme not in {"http", "https"}
            or not parts.hostname
            or parts.username
            or parts.password
            or parts.query
            or parts.fragment
        ):
            raise ValueError("Adresse HTTP(S) attendue, sans identifiants ni paramètres.")
        for suffix in ("/chat/completions", "/api/chat"):
            if value.endswith(suffix):
                value = value[: -len(suffix)]
        return value

    @field_validator("ollama_model", "api_model")
    @classmethod
    def trim_model(cls, value: str) -> str:
        return value.strip()

    def public(self) -> dict:
        return self.model_dump(exclude={"ollama_key", "api_key"}) | {
            "has_ollama_key": bool(self.ollama_key.get_secret_value()),
            "has_api_key": bool(self.api_key.get_secret_value()),
        }

    def private(self) -> dict:
        return self.model_dump(exclude={"ollama_key", "api_key"}) | {
            "ollama_key": self.ollama_key.get_secret_value(),
            "api_key": self.api_key.get_secret_value(),
        }

    def fingerprint(self) -> str:
        return hashlib.sha256(repr(sorted(self.private().items())).encode()).hexdigest()


class AIConfigurationUpdate(AIConfiguration):
    # null = conserver la clé de CET endpoint ; "" = supprimer, texte = remplacer.
    ollama_key: SecretStr | None = None
    api_key: SecretStr | None = None


def read_configuration(path: Path | None = None) -> AIConfiguration:
    path = path or CONFIG_PATH
    if path.exists():
        return AIConfiguration.model_validate_json(path.read_text(encoding="utf-8"))
    settings = get_settings()
    return AIConfiguration(
        provider=settings.llm_provider,
        ollama_url=settings.ollama_base_url,
        ollama_key=SecretStr(settings.ollama_api_key),
        api_url=settings.openai_base_url,
        api_model=settings.openai_model,
        api_key=SecretStr(settings.openai_api_key),
    )


def merge_configuration(update: AIConfigurationUpdate) -> AIConfiguration:
    current = read_configuration()
    values = current.private() | update.model_dump(exclude_unset=True, exclude={"ollama_key", "api_key"})
    for prefix in ("ollama", "api"):
        key = getattr(update, f"{prefix}_key")
        # Une clé enregistrée ne doit jamais être envoyée à un nouvel endpoint par inadvertance.
        values[f"{prefix}_key"] = (
            key.get_secret_value()
            if key is not None
            else getattr(current, f"{prefix}_key").get_secret_value()
            if values[f"{prefix}_url"] == getattr(current, f"{prefix}_url")
            else ""
        )
    return AIConfiguration.model_validate(values)


def save_configuration(config: AIConfiguration, path: Path | None = None) -> None:
    """Remplacement atomique : les workers relisent un fichier complet, aux prochaines demandes."""
    import json

    path = path or CONFIG_PATH
    fd, temporary = tempfile.mkstemp(prefix=".ai-settings-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            json.dump(config.private(), file, ensure_ascii=False, indent=2)
            file.write("\n")
        os.replace(temporary, path)  # mkstemp : accès propriétaire uniquement (0600 sur POSIX).
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
