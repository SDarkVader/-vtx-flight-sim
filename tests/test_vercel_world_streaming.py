"""Exercise hosted JSON streaming and authentication in-process."""

import asyncio
from pathlib import Path
import runpy
import sys
from types import SimpleNamespace

from fastapi.responses import JSONResponse
import pytest

from vtx import live_server


def request(app, path, query=b"", headers=()):
    messages = []

    async def receive():
        return {"type": "http.request", "body": b"", "more_body": False}

    async def send(message):
        messages.append(message)

    scope = {
        "type": "http", "asgi": {"version": "3.0", "spec_version": "2.4"},
        "http_version": "1.1", "method": "GET", "scheme": "https", "path": path,
        "query_string": query, "headers": list(headers), "root_path": "",
    }
    asyncio.run(app(scope, receive, send))
    start = messages[0]
    return start["status"], dict(start["headers"]), messages[1:]


@pytest.fixture
def hosted_app(monkeypatch):
    landscape = {"label": "Lanterne · côtes", "heights": [[-123.456789] * 256] * 1600}
    alternate_world = SimpleNamespace(public=lambda: landscape)

    def model(world, boat_id):
        assert world is alternate_world and boat_id == "ricochet-marina"
        return landscape

    lab = SimpleNamespace(
        world_snapshot=lambda: landscape, airport_harbour_world=lambda: alternate_world,
        harbour_session=SimpleNamespace(model=model),
    )
    monkeypatch.setattr(live_server, "lab", lab)
    monkeypatch.setattr(live_server, "world_fingerprint", lambda _: "test-world")
    monkeypatch.setattr(live_server, "_access_token", "test-access-token")
    monkeypatch.setattr(live_server.app.router, "routes", list(live_server.app.routes))
    monkeypatch.setattr(sys, "path", sys.path.copy())
    entrypoint = Path(__file__).resolve().parents[1] / "vercel_app.py"
    return runpy.run_path(str(entrypoint))["app"], landscape


@pytest.mark.parametrize(("path", "query"), [
    ("/api/world", b""),
    ("/api/harbour/world", b""),
    ("/api/harbour/model", b"boatId=ricochet-marina&airport=true"),
])
def test_large_json_routes_stream_and_keep_authentication(hosted_app, path, query):
    app, landscape = hosted_app
    assert request(app, path, query)[0] == 401
    auth = [(b"authorization", b"Bearer test-access-token")]
    status, headers, messages = request(app, path, query, auth)

    assert status == 200
    assert headers[b"content-type"] == b"application/json"
    assert b"content-length" not in headers
    chunks = [message["body"] for message in messages if message.get("body")]
    assert len(chunks) > 1 and not messages[-1].get("more_body", False)
    expected = dict(landscape, displayed_world_sha256="test-world") if path.endswith("/harbour/world") else landscape
    expected_bytes = JSONResponse(expected).body
    assert len(expected_bytes) > 4_500_000
    assert b"".join(chunks) == expected_bytes


def test_model_query_validation_is_retained(hosted_app):
    app, _ = hosted_app
    auth = [(b"authorization", b"Bearer test-access-token")]
    assert request(app, "/api/harbour/model", headers=auth)[0] == 422
