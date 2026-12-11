"""Load the VTX application from its src layout on Vercel."""

from functools import wraps
import json
from pathlib import Path
import sys

from fastapi.responses import StreamingResponse
from fastapi.routing import APIRoute

sys.path.insert(0, str(Path(__file__).resolve().parent / "src"))

from vtx.live_server import app


def _json_chunks(payload):
    encoder = json.JSONEncoder(ensure_ascii=False, allow_nan=False, separators=(",", ":"))
    pending = []
    size = 0
    for part in encoder.iterencode(payload):
        pending.append(part)
        size += len(part)
        if size >= 64 * 1024:
            yield "".join(pending).encode("utf-8")
            pending.clear()
            size = 0
    if pending:
        yield "".join(pending).encode("utf-8")


def _stream_json(endpoint):
    @wraps(endpoint)
    async def stream(**params):
        payload = await endpoint(**params)
        return StreamingResponse(_json_chunks(payload), media_type="application/json")

    return stream


# These JSON views can exceed Vercel's buffered response limit. Reuse the
# original handlers and middleware, including their parameter and access checks.
_STREAMED_ROUTES = {"/api/world", "/api/harbour/world", "/api/harbour/model"}
for index, route in enumerate(app.routes):
    if isinstance(route, APIRoute) and route.path in _STREAMED_ROUTES and route.methods == {"GET"}:
        app.routes[index] = APIRoute(route.path, _stream_json(route.endpoint), methods=route.methods, name=route.name)
