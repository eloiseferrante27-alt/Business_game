import re
from typing import Any

from fastapi import APIRouter, HTTPException, status
from fastapi.responses import FileResponse
from sqlalchemy import func, select

from gmix.api.auth import Session
from gmix.db.models import KnowledgeChunk
from gmix.domains import load_domains
from gmix.llm.catalog import load_catalog
from gmix.settings import get_settings

router = APIRouter(prefix="/api/v1", tags=["catalogues"])


@router.get("/domains")
async def list_domains(session: Session) -> list[dict[str, Any]]:
    """Domaines d'expertise proposés au formateur, avec la taille de leur corpus RAG (0 : contenu non sourcé)."""
    rows = await session.execute(select(KnowledgeChunk.domain_slug, func.count()).group_by(KnowledgeChunk.domain_slug))
    chunks = dict(rows.tuples().all())
    return [
        d.model_dump(exclude={"active"}) | {"corpus_chunks": chunks.get(d.slug, 0)} for d in load_domains() if d.active
    ]


@router.get("/ai/tasks")
async def list_ai_tasks() -> dict[str, dict[str, Any]]:
    """Routage tâche IA -> modèle (lecture seule ; utile pour l'écran admin et le débogage)."""
    catalog = load_catalog()
    return {
        name: {
            "model": catalog.models[task.model].name,
            "fallback": catalog.models[task.fallback].name if task.fallback else None,
            "output": task.output,
            "description": task.description,
        }
        for name, task in catalog.tasks.items()
    }


@router.get("/world-assets/polyhaven/{asset_id}/{path:path}")
async def world_asset_file(asset_id: str, path: str) -> FileResponse:
    """Fichier d'un modèle 3D Poly Haven (CC0) mis en cache par la conception (gmix.llm.pack_design) ; public."""
    root = (get_settings().gmix_var_dir / "world_assets" / "polyhaven" / asset_id).resolve()
    target = (root / path).resolve()
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", asset_id) or root not in target.parents or not target.is_file():
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Fichier de modèle introuvable")
    return FileResponse(target)
