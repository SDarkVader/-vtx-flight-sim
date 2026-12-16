"""Isolated in-process Meridian pilot and restart checks. No sockets or provider calls."""
import asyncio
import json
import os
from pathlib import Path
import secrets
import sys
import tempfile
from unittest.mock import patch


def run(root, profile):
    runtime = root / "native/runtime"
    sys.path[:0] = [str(runtime), str(root / "src"), str(root)]
    os.environ.update(VTX_RECORDING_PROFILE="compact", VTX_PLAYER_SAVE="position",
                      VTX_DEFAULT_ENVIRONMENT="vaderland-33-meridian", VTX_UNIFIED_VADERLAND="1",
                      VTX_DATA_ROOT=str(profile / "first"), VTX_NATIVE_DATA_ROOT=str(profile),
                      VTX_CLOUD_ACCESS_TOKEN=secrets.token_hex(32), VTX_ENFORCE_RELEASE="0")
    import proving_access
    proving_access.register()
    from fastapi import HTTPException
    from fastapi.testclient import TestClient
    import meridian_grade
    import mission_authority
    import r6_placement
    from vtx import live_server as s, player_position, pilot_api_recorder

    assert Path(s.__file__).resolve() == root / "src/vtx/live_server.py"
    revisions = json.loads((root / "inputs/flight_revisions.json").read_bytes())
    assert s.RUNTIME_SOURCE_SHA256 == revisions["integrated_runtime_sha256"]
    meridian_grade.register_pin()
    s._UNIFIED_WORLD = meridian_grade.ENVIRONMENT
    r6_placement.install(s)
    mission_authority.install(s, profile / "first")
    client = TestClient(s.app)  # No lifespan or independent solver task.
    client.headers["Authorization"] = "Bearer " + os.environ["VTX_CLOUD_ACCESS_TOKEN"]

    def fresh(name):
        lab = s.lab = s.Laboratory(data_root=profile / name)
        lab.positions = player_position.Positions(profile / "positions")
        assert lab._displayed_world_sha256 == meridian_grade.PIN and not lab.active
        return lab

    def call(path, body=None, expected=200):
        response = client.get("/api/" + path) if body is None else client.post("/api/" + path, json=body)
        assert response.status_code == expected, (path, response.status_code, response.text[:512])
        return response.json()

    def no_record(*args, **kwargs):
        raise AssertionError("Position-only flight tried to open a pilot recorder")

    async def late_response(lab, change):
        # Interleave a change while the model call is outstanding.
        async def change_pilot(function, **kwargs):
            await change()
            return function(**kwargs)

        with patch.object(s.asyncio, "to_thread", change_pilot):
            try:
                await s.pilot_openai_decision(s.PilotPrompt(instruction="Report instruments"))
            except HTTPException as exc:
                assert exc.status_code == 409
            else:
                raise AssertionError("Accepted a stale model response")

    def snapshot():
        return {p.relative_to(profile): (p.stat().st_size, p.stat().st_mtime_ns)
                for p in profile.rglob("*") if p.is_file()}

    def close(lab):
        for harbour in lab._harbours.values():
            harbour.close()

    lab = fresh("first")
    try:
        for variant in ("r6", "phantom-a10d"):
            request = dict(airframe_variant=variant, departure=[-2400.123456789, .0123456789],
                           destination=[300., 0.], departure_heading_deg=89.987654321,
                           environment=meridian_grade.ENVIRONMENT, authority="manual")
            if variant != "r6":
                request["phantom"] = dict(start_configuration="road")
            with (patch.object(s, "get_recorder", no_record),
                  patch.object(pilot_api_recorder, "get_recorder", no_record),
                  patch.object(s, "openai_transport", pilot_api_recorder.simulated_transport)):
                run_id = call("mission", request)["run_id"]
                assert call("view")["recording_mode"] == "position"
                assert not lab.harbour_session.periodic
                before = snapshot()
                assert call("runs") == [] and lab.audit_file is None and lab.log_path is None
                manual = dict(authority="manual", expected_run_id=run_id, reason="Independent inputs")
                if variant == "r6":
                    manual.update(engine=.6, collective_deg=[1., 2., 3., 4.],
                                  tilt_deg=[[1., 2.], [2., 1.], [-1., 0.], [0., -1.]])
                else:
                    manual.update(schema="phantom-fbw-1", yaw=.012345, brake=[.2, .3, .4, .5])
                assert call("action", manual)["accepted"]
                call("operator", dict(authority="colin", paused=True, run_id="old"), 409)
                call("operator", dict(authority="colin", paused=True, run_id=run_id))
                assert lab.action_log[-1]["cancelled"]
                goal = call("objective", dict(text="Hold position", run_id=run_id))
                epoch = call("pilot/status")["pilot_epoch"]
                seat = call("pilot/handover", dict(pilot_id="a", expected_epoch=epoch, run_id=run_id))
                assert seat["objective"] == goal
                call("operator", dict(paused=False, run_id=run_id))
                sample = call("observe")
                action = dict(authority="colin", pilot_id="a", pilot_epoch=seat["pilot_epoch"],
                              expected_run_id=run_id, pilot_run_id=run_id, reason="Observed instruments",
                              observation_id=sample["observation_id"])
                if variant == "r6":
                    action.update(engine=.7, collective_deg=[1., 2., 3., 4.],
                                  tilt_deg=[[1., 2.], [2., 1.], [-1., 0.], [0., -1.]])
                else:
                    action.update(schema="phantom-fbw-1", yaw=.05)
                call("action", action)
                call("action", action, 409)
                replacement = call("pilot/handover", dict(
                    run_id=run_id, pilot_id="b", expected_epoch=seat["pilot_epoch"]))
                assert lab.action_log[-1]["cancelled"]
                call("action", action, 409)
                action.update(pilot_id="b", pilot_epoch=replacement["pilot_epoch"])
                call("action", action, 409)  # Even rebinding a pre-transfer sample fails.
                action.update(observation_id=call("observe")["observation_id"])
                seq = call("action", action)["sequence"]
                for _ in range(48):
                    lab.integrate()
                assert call("observe")["control_sequence"] == seq
                decision = call("pilot/openai-decision", dict(instruction="Read instruments"))
                assert decision["audit_path"] is None and decision["pilot_epoch"] == action["pilot_epoch"]
                asyncio.run(late_response(lab, lambda: s.set_objective(dict(run_id=run_id, text="Return to the pad"))))
                asyncio.run(late_response(lab, lambda: s.complete_objective(dict(id=lab.objective["id"]))))
                asyncio.run(late_response(lab, lambda: s.operator(dict(run_id=run_id, time_scale=0.5))))
                asyncio.run(late_response(lab, lambda: s.operator(dict(run_id=run_id, authority="manual", paused=True))))
                call("action", action, 409)
                assert lab.authority == "manual" and lab.paused and lab.pilot_owner is None
                call("pilot/failure", dict(run_id=run_id, pilot_id="b", pilot_epoch=action["pilot_epoch"]), 409)
                call("operator", dict(run_id=run_id, paused=False))
                assert call("view")["recording_mode"] == "position" and not lab.observations
                assert snapshot() == before and not lab.checkpoint_path.exists()
                call("restart-flight", dict(run_id=run_id, authority="colin"), 409)
                with patch.object(lab.positions, "put", side_effect=OSError("disk full")):
                    call("stop", dict(run_id=run_id), 507)
                assert lab.active and lab.paused and lab.error
                result = call("restart-flight", dict(run_id=run_id))
                assert result["run_id"] != run_id and lab.aircraft.data.time == 0.
                assert lab.mission["departure"] == result["position"]["xy_m"]
                call("stop", dict(run_id=run_id), 409)
                saved = call("save-flight", dict(run_id=result["run_id"]))
                assert lab.harbour_session.periodic
                assert saved["saved"] and saved["kind"] == "position"
                assert not (lab.data_root / "evidence/flights").exists()
                close(lab)
                lab = fresh(variant)
                preview = call("model-preview", dict(request, start_configuration="road"))
                point = preview["last_position"]
                retry = dict(request, position_sha256=point["position_sha256"], departure=[0., 0.],
                             departure_heading_deg=180., authority="colin")
                call("retry", dict(retry, position_sha256="0" * 64), 409)
                call("retry", retry)
                assert call("view")["recording_mode"] == "position"
                assert lab.mission["departure"] == saved["position"]["xy_m"]
                assert lab.aircraft.departure_heading_deg == point["heading_deg"]
                assert lab.authority == "colin" and lab.pilot_owner is None
                seat = call("pilot/handover", dict(pilot_id="b", expected_epoch=0, run_id=lab.run_id))
                lost = call("pilot/failure", dict(run_id=lab.run_id, pilot_id="b", pilot_epoch=seat["pilot_epoch"]))
                assert lost["pilot_epoch"] > seat["pilot_epoch"]
                call("pilot/handover", dict(pilot_id="b", expected_epoch=lost["pilot_epoch"], run_id=lab.run_id))
                call("action", action, 409)
                ended = call("stop", dict(run_id=lab.run_id))
                parked = call("view")
                assert parked["mode"] == "inspection" and parked["paused"] and not parked["active"]
                assert parked["run_id"] == ended["run_id"] == lab.run_id
                assert parked["end_summary"] == ended and ended["recording_profile"] == "position"
                confirmed = parked["last_position"].copy()
                assert confirmed.pop("position_sha256") == player_position.digest(ended["position"])
                assert confirmed == ended["position"] and confirmed["variant"] == variant
                assert confirmed["seed"] == parked["environment"]["seed"]
                assert confirmed["world_sha256"] == meridian_grade.PIN
                assert not (lab.data_root / "evidence/flights").exists()
            engineering = call("mission", dict(request, engineering_recording=True))
            assert call("view")["recording_mode"] == "engineering"
            call("operator", dict(authority="colin", run_id=engineering["run_id"], paused=True))
            assert call("view")["recording_mode"] == "engineering"
            call("observe")
            call("stop", dict(run_id=engineering["run_id"]))
            s.get_recorder(lab.data_root).drain()
            assert (lab.log_path / "pilot-api.jsonl").is_file()
            assert (lab.log_path / "summary.json").is_file()
            close(lab)
            lab = fresh(variant + "-next")
            print("PASS", variant, "handover, override, restart and relaunch")
    finally:
        close(lab)
        client.close()
        s.close_recorders()


if __name__ == "__main__":
    sys.dont_write_bytecode = True
    with tempfile.TemporaryDirectory(prefix="meridian-position-") as tmp:
        run(Path(__file__).resolve().parents[2], Path(tmp).resolve())
