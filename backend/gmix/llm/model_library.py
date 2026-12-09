"""Catalogue public et téléchargements Ollama supervisés (aucune commande shell).

Le suivi est borné et local au processus API. Après redémarrage, l'inventaire Ollama
reste la source de vérité ; un pull interrompu peut être relancé depuis l'interface.
"""

import asyncio
import json
import re
import uuid
from dataclasses import dataclass, field
from typing import Any

import httpx

from gmix.llm.configuration import AIConfiguration

HF_ROOT = "https://huggingface.co"
REPO_PATTERN = r"[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*"
FILE_PATTERN = r"[A-Za-z0-9][A-Za-z0-9_.-]*\.gguf"
OLLAMA_PATTERN = r"(?:[A-Za-z0-9_-]+/)?[A-Za-z0-9][A-Za-z0-9_.-]*(?::[A-Za-z0-9][A-Za-z0-9_.-]*)?"
# Repères de départ, pas un classement ni une garantie de qualité. Tailles du registre au 08/12/2026.
SUGGESTIONS = [
    {
        "id": "qwen2.5:7b",
        "label": "Qwen 2.5 · 7B",
        "size": 4_700_000_000,
        "note": "Point de départ · scénarios et JSON · mémoire indicative 8–12 Go",
    },
    {
        "id": "qwen2.5:3b",
        "label": "Qwen 2.5 · 3B",
        "size": 1_900_000_000,
        "note": "Léger · dialogues courts · mémoire indicative 4–6 Go",
    },
    {
        "id": "qwen2.5:14b",
        "label": "Qwen 2.5 · 14B",
        "size": 9_000_000_000,
        "note": "Plus volumineux · scénarios complexes · mémoire indicative 16–24 Go",
    },
]


class LibraryError(ValueError):
    """Message public contrôlé, jamais une réponse brute contenant des secrets."""


async def _hub(path: str, params: dict | None = None) -> Any:
    async with httpx.AsyncClient(timeout=20) as client:
        response = await client.get(HF_ROOT + path, params=params)
        if response.status_code == 429:
            raise LibraryError("Hugging Face limite les recherches. Réessayez dans un instant.")
        if response.status_code in (401, 403):
            raise LibraryError("Ce dépôt demande une autorisation. Choisissez un modèle public sans accès restreint.")
        if response.is_error:
            raise LibraryError("Catalogue indisponible ou dépôt introuvable sur Hugging Face.")
        return response.json()


async def search_huggingface(query: str) -> list[dict]:
    data = await _hub(
        "/api/models",
        {"search": query, "filter": "gguf", "sort": "downloads", "direction": -1, "limit": 20, "full": "true"},
    )
    if not isinstance(data, list):
        raise LibraryError("Réponse du catalogue illisible.")
    result = []
    for row in data:
        repo = row.get("id", "")
        if not re.fullmatch(REPO_PATTERN, repo) or row.get("private") or row.get("gated"):
            continue
        if row.get("pipeline_tag") not in (None, "text-generation", "text2text-generation"):
            continue
        result.append(
            {
                "id": repo,
                "label": repo,
                "downloads": row.get("downloads", 0),
                "url": HF_ROOT + "/" + repo,
                "note": "GGUF · compatibilité à vérifier avec Tester l’IA",
            }
        )
    return result


async def huggingface_files(repo: str) -> list[dict]:
    if not re.fullmatch(REPO_PATTERN, repo) or ".." in repo:
        raise LibraryError("Identifiant Hugging Face invalide.")
    data = await _hub("/api/models/" + repo, {"blobs": "true"})
    if data.get("private") or data.get("gated"):
        raise LibraryError("Le téléchargement intégré accepte les dépôts publics sans accès restreint.")
    result = []
    for row in data.get("siblings", []):
        name = row.get("rfilename", "")
        # Écarter projecteurs multimodaux et poids découpés : ils ne sont pas des modèles autonomes.
        if (
            not re.fullmatch(FILE_PATTERN, name)
            or ".." in name
            or "mmproj" in name.lower()
            or re.search(r"-\d{5}-of-\d{5}", name)
        ):
            continue
        size = row.get("size") or (row.get("lfs") or {}).get("size") or 0
        result.append(
            {
                "id": f"hf.co/{repo}:{name}",
                "label": name,
                "size": size,
                "note": "Q4_K_M · compromis taille/qualité" if "q4_k_m" in name.lower() else "GGUF",
            }
        )
    return sorted(result, key=lambda row: ("q4_k_m" not in row["label"].lower(), row["size"], row["label"]))


async def validate_download(model: str) -> None:
    if model.startswith("hf.co/"):
        repo, separator, filename = model[6:].partition(":")
        if not separator or not re.fullmatch(FILE_PATTERN, filename):
            raise LibraryError("Choisissez un fichier GGUF dans le catalogue Hugging Face.")
        if model not in {row["id"] for row in await huggingface_files(repo)}:
            raise LibraryError("Ce fichier GGUF autonome n’est plus disponible dans le dépôt.")
    elif not re.fullmatch(OLLAMA_PATTERN, model) or ".." in model or model.endswith("cloud"):
        raise LibraryError("Nom Ollama invalide. Utilisez un modèle local, par exemple qwen2.5:7b.")


def download_error(exc: Exception) -> str:
    message = str(exc).lower()
    if "space" in message or "disk full" in message:
        return "Espace disque insuffisant sur le serveur Ollama."
    if any(term in message for term in ("401", "403", "unauthorized", "denied")):
        return "Accès refusé : vérifiez le serveur Ollama et choisissez un modèle public."
    if any(term in message for term in ("404", "not found", "does not exist")):
        return "Modèle introuvable. Vérifiez son nom dans le catalogue."
    if any(term in message for term in ("unsupported", "not supported", "architecture")):
        return "Modèle non pris en charge : mettez Ollama à jour ou choisissez un autre modèle."
    return "Téléchargement interrompu. Vérifiez Ollama et la connexion, puis réessayez."


@dataclass
class Download:
    model: str
    endpoint: str
    id: str = field(default_factory=lambda: str(uuid.uuid4()))
    status: str = "running"
    message: str = "Connexion à Ollama…"
    completed: int = 0
    total: int = 0
    task: asyncio.Task | None = field(default=None, repr=False)

    def public(self) -> dict:
        return {
            "id": self.id,
            "model": self.model,
            "endpoint": self.endpoint,
            "status": self.status,
            "message": self.message,
            "completed": self.completed,
            "total": self.total,
        }


class DownloadManager:
    def __init__(self) -> None:
        self.jobs: dict[str, Download] = {}

    def start(self, model: str, config: AIConfiguration) -> Download:
        active = [job for job in self.jobs.values() if job.status == "running"]
        for job in active:
            if job.endpoint == config.ollama_url:
                if job.model == model:
                    return job
                raise LibraryError("Un téléchargement est déjà en cours sur ce serveur Ollama.")
        if len(active) >= 2:
            raise LibraryError("Deux téléchargements sont déjà en cours. Attendez leur fin.")
        for key in list(self.jobs):
            if len(self.jobs) < 32:
                break
            if self.jobs[key].status != "running":
                del self.jobs[key]
        job = Download(model=model, endpoint=config.ollama_url)
        self.jobs[job.id] = job
        job.task = asyncio.create_task(self._run(job, config), name="ollama-download-" + job.id)
        return job

    def cancel(self, job: Download) -> None:
        if job.status == "running":
            job.status, job.message = "cancelled", "Téléchargement annulé. Vous pouvez le relancer."
            if job.task:
                job.task.cancel()

    async def close(self) -> None:
        tasks = [job.task for job in self.jobs.values() if job.task and not job.task.done()]
        for job in self.jobs.values():
            self.cancel(job)
        await asyncio.gather(*tasks, return_exceptions=True)

    async def _run(self, job: Download, config: AIConfiguration) -> None:
        key = config.ollama_key.get_secret_value()
        try:
            async with asyncio.timeout(6 * 3600):
                async with httpx.AsyncClient(
                    base_url=config.ollama_url,
                    timeout=httpx.Timeout(120, connect=10),
                    headers={"Authorization": f"Bearer {key}"} if key else {},
                ) as client:
                    async with client.stream(
                        "POST", "/api/pull", json={"model": job.model, "stream": True}
                    ) as response:
                        if response.is_error:
                            # Status only: provider body may contain credentials.
                            raise LibraryError(str(response.status_code))
                        async for line in response.aiter_lines():
                            if not line.strip():
                                continue
                            event = json.loads(line)
                            if event.get("error"):
                                raise LibraryError(str(event["error"]))
                            status = event.get("status", "")
                            if status == "success":
                                job.status, job.message = "succeeded", "Modèle installé."
                                return
                            if status.startswith("pulling"):
                                job.message = "Téléchargement…"
                            elif "verifying" in status:
                                job.message = "Vérification du modèle…"
                            else:
                                job.message = "Préparation du modèle…"
                            if event.get("total"):
                                job.total = max(0, int(event["total"]))
                                job.completed = min(job.total, max(0, int(event.get("completed", 0))))
                        raise LibraryError("stream ended before success")
        except asyncio.CancelledError:
            job.status, job.message = "cancelled", "Téléchargement annulé. Vous pouvez le relancer."
            raise
        except Exception as exc:
            job.status, job.message = "failed", download_error(exc)


manager = DownloadManager()
