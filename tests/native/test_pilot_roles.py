import asyncio
import json
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi import FastAPI

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "native" / "runtime"))
import pilot_boundary


COCKPIT, PILOT, DEVELOPER = "cockpit-token", "pilot-token", "developer-token"
CLIENT, OTHER = "a" * 64, "b" * 64


def request(app, method, path, token=PILOT, body=None, client=CLIENT):
    async def invoke():
        payload = json.dumps(body).encode() if body is not None else b""
        headers = [(b"content-type", b"application/json")]
        if token is not None:
            headers.append((b"authorization", f"Bearer {token}".encode()))
        if client is not None:
            headers.append((b"x-vtx-pilot-client", client.encode()))
        scope = {
            "type": "http", "asgi": {"version": "3.0"}, "http_version": "1.1",
            "method": method, "scheme": "http", "path": path, "raw_path": path.encode(),
            "query_string": b"", "headers": headers, "root_path": "",
            "client": ("127.0.0.1", 1234), "server": ("test", 80),
        }
        sent = asyncio.Event()
        received, status, chunks = False, None, []

        async def receive():
            nonlocal received
            if not received:
                received = True
                return {"type": "http.request", "body": payload, "more_body": False}
            await sent.wait()
            return {"type": "http.disconnect"}

        async def send(message):
            nonlocal status
            if message["type"] == "http.response.start":
                status = message["status"]
            elif message["type"] == "http.response.body":
                chunks.append(message.get("body", b""))
                if not message.get("more_body", False):
                    sent.set()

        await app(scope, receive, send)
        data = b"".join(chunks)
        return status, json.loads(data) if data else None

    return asyncio.run(invoke())


def rejected(response):
    assert 400 <= response[0] < 500, response


@pytest.fixture
def simulator():
    app = FastAPI()
    state = dict(run_id="run-1", pilot_epoch=0, authority="colin", active=True,
                 paused=True, pilot_owner=None, pending_pilot=None)

    @app.get("/api/pilot/status")
    async def status():
        return state

    async def invalidate_pilot():
        state["pilot_owner"] = None
        state["pilot_epoch"] += 1

    @app.post("/api/pilot/handover")
    async def handover(body: dict):
        state["pilot_owner"] = body["pilot_id"]
        state["pilot_epoch"] += 1
        return {"pilot_epoch": state["pilot_epoch"]}

    @app.get("/api/observe")
    async def observe():
        return {**state, "observation_id": "obs-1", "t_s": 1.0,
                "gyro_body_deg_s": [0, 0, 0], "hidden_truth": 1,
                "mission": {"departure": [1, 2], "destination": [3, 4], "hidden_truth": 1}}

    @app.post("/api/action")
    async def action():
        return {"accepted": True, "sequence": 1}

    @app.get("/api/runs")
    async def runs():
        return {"private": True}

    sim = SimpleNamespace(app=app, invalidate_pilot=invalidate_pilot)
    pilot_boundary.install(sim, COCKPIT, PILOT, DEVELOPER)
    return app, state


def take_seat(app, state):
    body = dict(pilot_id="colin", run_id=state["run_id"], expected_epoch=state["pilot_epoch"])
    code, result = request(app, "POST", "/api/pilot/handover", body=body)
    assert code == 200 and result["pilot_epoch"] == state["pilot_epoch"]
    state["paused"] = False
    code, obs = request(app, "GET", "/api/observe")
    assert code == 200 and "hidden_truth" not in obs
    assert obs["mission"] == {"departure": [1, 2], "destination": [3, 4]}
    return dict(authority="colin", expected_run_id=state["run_id"], pilot_run_id=state["run_id"],
                pilot_id="colin", pilot_epoch=result["pilot_epoch"], observation_id=obs["observation_id"])


def test_pilot_roles(simulator):
    app, state = simulator
    state["hidden_truth"] = 1
    code, status = request(app, "GET", "/api/pilot/status")
    assert code == 200 and "hidden_truth" not in status
    rejected(request(app, "GET", "/api/pilot/status", token=None))
    rejected(request(app, "GET", "/api/pilot/status", client="invalid"))
    rejected(request(app, "GET", "/api/runs"))
    state["paused"] = False
    handover = dict(pilot_id="colin", run_id="run-1", expected_epoch=0)
    rejected(request(app, "POST", "/api/pilot/handover", body=handover))
    state["paused"] = True
    cmd = take_seat(app, state)
    for key in cmd:
        rejected(request(app, "POST", "/api/action", body={k: v for k, v in cmd.items() if k != key}))
    rejected(request(app, "POST", "/api/action", body=cmd, client=OTHER))
    rejected(request(app, "POST", "/api/action", body={**cmd, "pilot_run_id": "run-2"}))
    rejected(request(app, "POST", "/api/action", COCKPIT, cmd))
    assert request(app, "POST", "/api/action", body=cmd) == (200, {"accepted": True, "sequence": 1})
    rejected(request(app, "POST", "/api/action", body=cmd))


def test_diagnostics(simulator):
    app, state = simulator
    cmd = take_seat(app, state)
    path, body = "/api/native/diagnostics", {"run_id": "run-1", "inspect": True}
    rejected(request(app, "POST", path, DEVELOPER, body))
    state["paused"] = True
    for token in (PILOT, COCKPIT):
        rejected(request(app, "POST", path, token, body))
    assert request(app, "POST", path, DEVELOPER, body)[0] == 200
    assert state["pilot_owner"] is None and state["pilot_epoch"] > cmd["pilot_epoch"]
    rejected(request(app, "POST", "/api/action", body=cmd))
    assert request(app, "GET", "/api/runs", COCKPIT) == (200, {"private": True})
    assert request(app, "POST", path, DEVELOPER, {**body, "inspect": False})[0] == 200
    assert state["pilot_owner"] is None
    state["paused"] = False
    rejected(request(app, "POST", "/api/action", body=cmd))

    state["paused"] = True
    fresh = take_seat(app, state)
    rejected(request(app, "POST", "/api/action", body=cmd))
    for endpoint in ("/api/pilot/status", "/api/observe"):
        assert request(app, "GET", endpoint)[1]["engineering_only"] is True
    assert request(app, "POST", "/api/action", body=fresh)[1]["engineering_only"] is True
    state["run_id"] = "run-2"
    assert "engineering_only" not in request(app, "GET", "/api/pilot/status")[1]


def test_reobserve_does_not_reauthorize_action(simulator):
    app, state = simulator
    command = take_seat(app, state)
    assert 200 <= request(app, "POST", "/api/action", body=command)[0] < 300
    status, observation = request(app, "GET", "/api/observe")
    assert status == 200
    assert observation["observation_id"] == command["observation_id"] == "obs-1"
    rejected(request(app, "POST", "/api/action", body=command))


def test_reobserve_does_not_renew_expiration(simulator, monkeypatch):
    from types import SimpleNamespace

    app, state = simulator
    now = [100.0]
    clock = SimpleNamespace(
        monotonic=lambda: now[0],
        time=lambda: 1_700_000_000.0 + now[0],
    )
    monkeypatch.setattr(pilot_boundary, "time", clock)
    command = take_seat(app, state)
    now[0] += 5.1
    status, observation = request(app, "GET", "/api/observe")
    assert status == 200
    assert observation["observation_id"] == command["observation_id"]
    rejected(request(app, "POST", "/api/action", body=command))


def test_locked_permissions_and_mission_start_validation(simulator):
    app, state = simulator
    policy = {
        "placement": "locked", "altitude": False, "pointer": False,
        "ai": False, "recording": False,
    }
    permissions = {"owner": False, "policy": policy}
    path = "/api/native/permissions"
    rejected(request(app, "POST", path, token=DEVELOPER, body=permissions))
    permissions["locked_start"] = {"start": [1, 2], "heading_deg": 90}
    status, _ = request(app, "POST", path, token=DEVELOPER, body=permissions)
    assert 200 <= status < 300
    start = {"departure": [1, 2], "departure_heading_deg": 90}
    for body in (
        {**start, "departure": [3, 4]},
        {**start, "height_offset_m": 9},
        {**start, "placement_id": "forged"},
        {"departure": [1, 2]},
        {"departure_heading_deg": 90},
        {},
        {**start, "authority": "colin"},
        {**start, "engineering_recording": True},
    ):
        status, _ = request(app, "POST", "/api/mission", body=body)
        assert status == 403, body


def test_observe_projection_filters_nested_fields():
    data = {
        "mission": {"hidden": "secret"},
        "actuator_feedback_deg": {"rudder": 4, "hidden": "secret"},
        "surface_limits": {
            "rudder_deg": {"rate_deg_s": 12, "hidden": "secret"},
            "hidden": "secret",
        },
    }
    projected = pilot_boundary.project("/api/observe", data)
    assert "hidden" not in projected.get("mission", {})
    assert projected["actuator_feedback_deg"] == {"rudder": 4}
    limits = projected["surface_limits"]
    assert "hidden" not in limits
    assert limits["rudder_deg"]["rate_deg_s"] == 12
    assert "hidden" not in limits["rudder_deg"]



def test_structured_allowlist():
    data = {
        "attitude_deg": {"roll": 1, "pitch": -2.5, "yaw": 0, "hidden": 99},
        "body_rates_deg_s": {"p": 1.5, "q": 2, "r": -3, "junk": {"x": 1}},
        "wing_state": {"left": "up", "right": "down", "secret": "hidden"},
    }
    out = pilot_boundary.project("/api/observe", data)
    assert out["attitude_deg"] == {"roll": 1, "pitch": -2.5, "yaw": 0}
    assert out["body_rates_deg_s"] == {"p": 1.5, "q": 2, "r": -3}
    assert out["wing_state"] == {"left": "up", "right": "down"}


def test_structured_invalid_scalars():
    data = {
        "attitude_deg": {"roll": True, "pitch": float("nan"), "yaw": [1]},
        "body_rates_deg_s": {"p": float("inf"), "q": {"x": 1}, "r": "3"},
        "wing_state": {"left": False, "right": ["down"]},
    }
    out = pilot_boundary.project("/api/observe", data)
    for field in data:
        assert out[field] == {}
