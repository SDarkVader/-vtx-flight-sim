"""Manual Harpie release and actual actuator response on the stock Playgrounds survey."""

import asyncio
import json
from unittest.mock import patch

from fastapi import FastAPI
import numpy as np
import pytest

from harpie_study.environment import northwest_cirque_environment
from harpie_study.flight_controller import HarpieFlightController
from harpie_study.simulator import HarpieMuJoCoSimulator
from vtx.harpie_live import HarpieSession, RENDER_ASSET_SHA256, VARIANT, harpie_router, prepare_flight
from vtx.world import make_world


def request(app, method, path, payload=None):
    """Exercise the actual HTTP-shaped ASGI route without opening a socket."""
    messages = []
    body = b"" if payload is None else json.dumps(payload).encode()

    async def receive():
        return {"type": "http.request", "body": body, "more_body": False}

    async def send(message):
        messages.append(message)

    asyncio.run(app({
        "type": "http", "method": method, "scheme": "http", "path": path, "root_path": "",
        "query_string": b"", "headers": [(b"content-type", b"application/json")] if body else [],
    }, receive, send))
    return messages[0]["status"], json.loads(messages[-1]["body"])


@pytest.fixture(scope="module")
def playgrounds():
    return make_world("vaderland-33-playgrounds")


def test_manual_harpie_gate_and_direct_controls(playgrounds, tmp_path):
    stock = {"active": True}
    session = HarpieSession(lambda: tmp_path)
    app = FastAPI()
    app.include_router(harpie_router(session, lambda: playgrounds, lambda: stock["active"]))
    def get():
        return request(app, "GET", "/api/harpie")

    def post(path, payload=None):
        return request(app, "POST", path, payload)

    assert get()[1]["stage"] == "unselected"
    assert post("/api/harpie/select")[0] == 409
    assert not session.engaged
    stock["active"] = False
    ready = post("/api/harpie/select", {"weather": "calm"})[1]
    assert ready["stage"] == "ready" and ready["engaged"] and not ready["active"]
    assert ready["rendering_truth"]["variant"] == VARIANT
    assert ready["rendering_truth"]["provenance"]["render_asset_sha256"] == RENDER_ASSET_SHA256
    assert ready["harpie"]["proof"]["obstacle_count"] == 1905
    assert ready["harpie"]["proof"]["terrain_samples_shape"] == [241, 210]
    assert len(ready["rendering_truth"]["joint_rad"]) == 19
    assert ready["rendering_truth"]["position_enu_m"] == pytest.approx([-6947.20424, 6408.64220, 2177.0])
    assert np.linalg.norm(ready["rendering_truth"]["velocity_enu_m_s"]) == pytest.approx(4)
    assert ready["harpie"]["contact"]["terrain_contact"] is False
    assert session.simulator.env.terrain_world is playgrounds
    assert ready["observation"]["roll_pitch_heading_deg"][2] == pytest.approx(140.885295)
    run_id = post("/api/harpie/start")[1]["run_id"]
    assert session.active and run_id.startswith("harpie-")
    base = {"run_id": run_id, "sequence": 0}
    assert post("/api/harpie/leave")[0] == 409
    assert post("/api/harpie/command", {**base, "pitch": 1.01})[0] == 422
    assert post("/api/harpie/command", {**base, "pitch": True})[0] == 422
    assert post("/api/harpie/command", {**base, "run_id": "earlier"})[0] == 409
    assert post("/api/harpie/command", {**base, "pitch": 0.5, "roll": 0.5,
                        "yaw": 0.5, "throttle": 0.8, "posture": "swan_dive"})[0] == 200
    assert post("/api/harpie/command", base)[0] == 409
    with patch.object(HarpieFlightController, "step", side_effect=AssertionError("Autopilot used")):
        for _ in range(25):
            session.advance_wall(0.02)
    updated = get()[1]
    joint = updated["rendering_truth"]["joint_rad"]
    assert updated["observation"]["t_s"] == pytest.approx(0.5)
    assert joint["tvc_yaw_dorsal_left"] > 0.10
    assert joint["tvc_yaw_dorsal_right"] > 0.10
    assert joint["tvc_pitch_dorsal_right"] < joint["tvc_pitch_dorsal_left"] < 0
    assert joint["elevon_right_hinge"] < joint["elevon_left_hinge"] < 0
    assert joint["neck_pitch"] > 0.1
    assert updated["harpie"]["propulsion"]["total_thrust_n"] > 400
    assert updated["harpie"]["propulsion"]["fuel_burned_kg"] > 0
    assert updated["harpie"]["contact"]["terrain_contact"] is False
    assert post("/api/harpie/pause", {"run_id": run_id, "paused": True})[1]["paused"]
    session.advance_wall(0.2)
    assert session.view()["observation"]["t_s"] == pytest.approx(0.5)
    post("/api/harpie/pause", {"run_id": run_id, "paused": False})
    session.last_command_time -= 2
    session.advance_wall(0.02)
    assert session.view()["harpie"]["pause_reason"] == "control_link_expired"
    ended = post("/api/harpie/end", {"run_id": run_id})[1]
    assert ended["stage"] == "ended" and ended["harpie"]["outcome"] == "ended_by_pilot"
    assert post("/api/harpie/leave", {"run_id": "earlier"})[0] == 409
    assert post("/api/harpie/leave", {"run_id": run_id})[1]["stage"] == "unselected"
    run = tmp_path / "evidence" / "harpie-flights" / run_id
    meta = json.loads((run / "metadata.json").read_bytes())
    assert meta["variant"] == VARIANT and meta["release_speed_mps"] == 4
    rows = [json.loads(line) for line in (run / "events.jsonl").read_text(encoding="utf-8").splitlines()]
    assert rows[0]["event"] == "manual_free_release" and rows[-1]["event"] == "ended"
    assert any(row["event"] == "manual_frame" and row["controls"]["roll"] == 0.5 for row in rows)


def test_world_guard_and_archived_wind_presets(playgrounds):
    with pytest.raises(ValueError, match="pinned Vaderland Playgrounds"):
        prepare_flight(make_world("vaderland-33"), "calm")
    source = northwest_cirque_environment()
    west, north = source.launch_direction_enu
    for weather, wind, gust in (
        ("headwind", (-10 * west, -10 * north, 0), (0, 0, 0)),
        ("crosswind-gust", (-8 * north, 8 * west, 0), (-4 * north, 4 * west, -5)),
    ):
        sim, proof = prepare_flight(playgrounds, weather)
        assert sim.env.steady_wind_enu_m_s == wind
        assert sim.env.gust_amplitude_enu_m_s == gust
        assert sim.env.gust_start_s == (16 if weather == "crosswind-gust" else 0)
        assert sim.env.gust_duration_s == (3 if weather == "crosswind-gust" else 0)
        assert proof["displayed_world_sha256"] != proof["source_study_world_sha256"]
        baseline = HarpieMuJoCoSimulator(source, sim.config, release_speed_m_s=4)
        assert np.array_equal(baseline.data.qpos, sim.data.qpos)
        assert np.array_equal(baseline.data.qvel, sim.data.qvel)
        assert np.array_equal(baseline.model.hfield_data.reshape(801, 801)[531:772, 2:212],
                              sim.model.hfield_data.reshape(801, 801)[531:772, 2:212])
