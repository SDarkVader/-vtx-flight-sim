#!/usr/bin/env python3
"""
Lightweight local HTTP server for the VTX JS - Nevaldi Three.js WebGL Inspection Studio.

Serves the isolated VTX Nevaldi worktree root so that:
  - /public/vendor/*            (local offline Three.js r170 ES modules & postprocessing)
  - /public/assets/*            (hero visual GLB)
  - /assets/derived/nevaldi/*   (physics-overlay GLB, drawing R0.1 GLB, manifest, textures)
  - /inputs/nevaldi/*           (compiled MuJoCo physics register & gate reports)
  - /tools/nevaldi/inspect_viewer/* (inspection studio UI)
all load cleanly from a single origin with zero CORS or CDN dependencies.

Usage:
    python3 tools/nevaldi/inspect_viewer/serve.py --port 8785
"""

from __future__ import annotations

import argparse
import http.server
import json
import mimetypes
import os
import socketserver
from pathlib import Path
from typing import Dict, Any
from urllib.parse import urlparse

WORKTREE_ROOT = Path(__file__).resolve().parents[3]

EXTRA_MIME_TYPES = {
    ".js": "application/javascript; charset=utf-8",
    ".mjs": "application/javascript; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".html": "text/html; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".glb": "model/gltf-binary",
    ".gltf": "model/gltf+json",
    ".bin": "application/octet-stream",
    ".obj": "text/plain; charset=utf-8",
    ".mtl": "text/plain; charset=utf-8",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".svg": "image/svg+xml",
    ".wasm": "application/wasm",
    ".xml": "application/xml; charset=utf-8",
}

for ext, mime in EXTRA_MIME_TYPES.items():
    mimetypes.add_type(mime, ext)


TRACKED_ARTIFACTS = {
    "nv001_visual": "public/assets/nevaldi-nv001-visual.glb",
    "nv001_physics": "assets/derived/nevaldi/nevaldi-nv001-inspection-physics.glb",
    "drawing_r01_visual": "assets/derived/nevaldi/nevaldi-drawing-r01-visual.glb",
    "physics_register": "inputs/nevaldi/nevaldi_physics_register.json",
    "asset_manifest": "assets/derived/nevaldi/asset_build_manifest.json",
}


def collect_artifact_status(root: Path) -> Dict[str, Any]:
    """Inspect presence, size, and modification time of expected Nevaldi deliverables."""
    artifacts: Dict[str, Any] = {}
    for key, rel_path in TRACKED_ARTIFACTS.items():
        full_path = root / rel_path
        if full_path.is_file():
            st = full_path.stat()
            artifacts[key] = {
                "path": f"/{rel_path}",
                "exists": True,
                "size_bytes": st.st_size,
                "mtime": st.st_mtime,
            }
        else:
            artifacts[key] = {
                "path": f"/{rel_path}",
                "exists": False,
                "size_bytes": 0,
                "mtime": None,
            }
    return {
        "service": "vtx-nevaldi-inspect-viewer",
        "worktree_root": str(root),
        "artifacts": artifacts,
    }


class NevaldiViewerHandler(http.server.SimpleHTTPRequestHandler):
    """Static file handler rooted at the worktree with /api/status and zero-cache headers."""

    def __init__(self, *args: Any, directory: str | None = None, **kwargs: Any) -> None:
        self._worktree_root = Path(directory or str(WORKTREE_ROOT)).resolve()
        super().__init__(*args, directory=str(self._worktree_root), **kwargs)

    def end_headers(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Cross-Origin-Resource-Policy", "cross-origin")
        self.send_header("Cache-Control", "no-store, must-revalidate")
        super().end_headers()

    def guess_type(self, path: str) -> str:
        suffix = Path(path).suffix.lower()
        if suffix in EXTRA_MIME_TYPES:
            return EXTRA_MIME_TYPES[suffix]
        return super().guess_type(path)

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        req_path = parsed.path

        if req_path in ("/", "/index.html"):
            self.send_response(302)
            self.send_header("Location", "/tools/nevaldi/inspect_viewer/index.html")
            self.end_headers()
            return

        if req_path == "/tools/nevaldi/inspect_viewer":
            self.send_response(302)
            self.send_header("Location", "/tools/nevaldi/inspect_viewer/index.html")
            self.end_headers()
            return

        if req_path == "/api/status":
            payload = json.dumps(collect_artifact_status(self._worktree_root), indent=2).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return

        super().do_GET()

    def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
        if os.environ.get("NEVALDI_VIEWER_QUIET") == "1":
            return
        super().log_message(format, *args)


class ReusableThreadingTCPServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Serve the VTX JS - Nevaldi Three.js WebGL Inspection Studio."
    )
    parser.add_argument("--host", default="127.0.0.1", help="Bind address (default: 127.0.0.1).")
    parser.add_argument("--port", type=int, default=8785, help="TCP port (default: 8785).")
    parser.add_argument(
        "--root",
        type=Path,
        default=WORKTREE_ROOT,
        help=f"Worktree root directory to serve (default: {WORKTREE_ROOT}).",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    root = args.root.resolve()
    if not root.is_dir():
        raise SystemExit(f"[ERROR] Root directory does not exist: {root}")

    def handler_factory(*h_args: Any, **h_kwargs: Any) -> NevaldiViewerHandler:
        return NevaldiViewerHandler(*h_args, directory=str(root), **h_kwargs)

    with ReusableThreadingTCPServer((args.host, args.port), handler_factory) as httpd:
        url = f"http://{args.host}:{args.port}/tools/nevaldi/inspect_viewer/index.html"
        print(f"[NEVALDI VIEWER] Serving worktree: {root}", flush=True)
        print(f"[NEVALDI VIEWER] Inspection Studio: {url}", flush=True)
        print(f"[NEVALDI VIEWER] Artifact status:   http://{args.host}:{args.port}/api/status", flush=True)
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\n[NEVALDI VIEWER] Shutting down cleanly.", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
