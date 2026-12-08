"""Projet Amine importé : sous-application autonome, sans serveur ni sauvegarde partagés avec la source."""

import hashlib
import importlib
import importlib.machinery
import os
import re
import sys
import types
from pathlib import Path
from typing import Any

from starlette.responses import FileResponse, PlainTextResponse
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from gmix.settings import REPO_ROOT

SOURCE_APP = REPO_ROOT / "integrations" / "amine" / "source" / "backend" / "app"
BRANDING_DIR = REPO_ROOT / "integrations" / "amine" / "branding"
BRANDING_FILES = {
    "charter.css", "Inter-Regular.ttf", "Inter-SemiBold.ttf", "InterDisplay-Bold.ttf",
    "InterDisplay-Black.ttf", "OFL-Inter.txt", "Inter-SOURCE.txt",
    "gmix-logo.svg", "gmix-logo-inverse.svg", "gmix-symbol.svg",
}
_PATH = re.compile(r"(?P<quote>[\"'`])(?P<path>/(?:api|static|tablet)(?=[/\"'`#?]))")


def localize_links(body: str, prefix: str) -> str:
    """Conserve les sources importées intactes ; adapte seulement leurs URLs locales lors du service."""
    body = _PATH.sub(lambda match: match["quote"] + prefix + match["path"], body)
    for quote in ('"', "'", '\\"', "\\'"):
        body = body.replace(f"href={quote}/{quote}", f"href={quote}{prefix}/{quote}")
    return body


def brand_html(body: str, prefix: str) -> str:
    """Apply the current visual charter without editing imported application files."""
    stylesheet = f'<link rel="stylesheet" href="{prefix}/_branding/charter.css" data-gmix-charter="2026">'
    return re.sub(r"</head\s*>", lambda match: stylesheet + "\n" + match[0], body, count=1, flags=re.IGNORECASE)


class AmineProject:
    def __init__(self, source: Path | None = None, data_dir: Path | None = None) -> None:
        self.source = source or Path(os.getenv("GMIX_AMINE_SOURCE_DIR", str(SOURCE_APP)))
        self.data_dir = data_dir or Path(os.getenv("GMIX_AMINE_DATA_DIR", str(self.source.parent / "data")))
        self._app: ASGIApp | None = None

    def _load(self) -> ASGIApp:
        if self._app is not None:
            return self._app
        identity = hashlib.sha256(f"{self.source.resolve()}|{self.data_dir.resolve()}".encode()).hexdigest()[:16]
        name = f"_gmix_amine_{identity}"
        package = types.ModuleType(name)
        package.__path__ = [str(self.source)]
        package.__package__ = name
        package.__spec__ = importlib.machinery.ModuleSpec(name, loader=None, is_package=True)
        sys.modules[name] = package
        # Le moteur importé utilise SQLite ; ne jamais reprendre la DB de l'ancien dossier ou celle du principal.
        database: Any = importlib.import_module(name + ".database")
        database.DB_PATH = self.data_dir / "gmix.db"
        self._app = importlib.import_module(name + ".main").app
        return self._app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            return
        prefix = scope.get("root_path", "/amine").rstrip("/")
        path = scope["path"]
        relative_path = path[len(prefix):] if prefix and path.startswith(prefix + "/") else path
        if relative_path.startswith("/_branding/"):
            filename = relative_path.removeprefix("/_branding/")
            asset = BRANDING_DIR / filename
            if filename not in BRANDING_FILES or not asset.is_file():
                await PlainTextResponse("Habillage indisponible.", status_code=404)(scope, receive, send)
                return
            await FileResponse(asset)(scope, receive, send)
            return
        if not (self.source / "main.py").is_file():
            await PlainTextResponse("Projet Amine indisponible dans cette installation.", status_code=503)(
                scope, receive, send
            )
            return
        app = self._load()
        transformed_asset = path.endswith((".js", ".css", ".html")) and not path.endswith("three.module.js")
        head_asset = scope["method"] == "HEAD" and (transformed_asset or relative_path in {"/", "/tablet", "/tablet/"})
        if transformed_asset or head_asset:
            # Les plages et validateurs du fichier original ne décrivent pas le corps adapté.
            scope = dict(scope)
            scope["headers"] = [
                (key, value)
                for key, value in scope["headers"]
                if key.lower() not in {b"range", b"if-range", b"if-none-match", b"if-modified-since"}
            ]
            if head_asset:
                scope["method"] = "GET"
        start: Message | None = None
        chunks: list[bytes] = []
        rewrite = False

        async def mounted_send(message: Message) -> None:
            nonlocal start, rewrite
            if message["type"] == "http.response.start":
                headers = dict(message["headers"])
                content_type = headers.get(b"content-type", b"").decode()
                rewrite = any(kind in content_type for kind in ("text/html", "javascript", "text/css"))
                # Bibliothèque tierce : aucune URL de notre application à modifier.
                rewrite = rewrite and not scope["path"].endswith("three.module.js")
                if rewrite:
                    start = message
                    return
            elif message["type"] == "http.response.body" and rewrite:
                chunks.append(message.get("body", b""))
                if message.get("more_body", False):
                    return
                assert start is not None
                text = localize_links(b"".join(chunks).decode("utf-8"), prefix)
                if "text/html" in dict(start["headers"]).get(b"content-type", b"").decode():
                    text = brand_html(text, prefix)
                body = text.encode("utf-8")
                start["headers"] = [
                    (key, value)
                    for key, value in start["headers"]
                    if key not in {b"content-length", b"etag", b"accept-ranges", b"last-modified"}
                ] + [(b"content-length", str(len(body)).encode())]
                await send(start)
                await send({"type": "http.response.body", "body": b"" if head_asset else body})
                return
            await send(message)

        await app(scope, receive, mounted_send)
