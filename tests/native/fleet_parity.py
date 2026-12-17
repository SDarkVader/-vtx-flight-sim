"""In-process R10 native simulator checks with the authored assets. No socket or pilot service."""
import asyncio
import json
import os
from pathlib import Path
import secrets
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / "native/runtime"
sys.path[:0] = [str(RUNTIME), str(ROOT/"src"), str(ROOT/"tests"), str(ROOT)]


async def test(directory):
    os.environ.update(VTX_DATA_ROOT=str(directory), VTX_CLOUD_ACCESS_TOKEN=secrets.token_hex(32),
                      VTX_RECORDING_PROFILE="compact", VTX_PLAYER_SAVE="position")
    from coastal_authority_probe import send
    from fastapi import FastAPI
    import meridian_vehicles as fleet
    import mission_authority
    from meridian_grade import make_meridian_world

    lab = SimpleNamespace(world=make_meridian_world(), data_root=directory,
                          active=False, recovery_blocked=False)
    simulator = SimpleNamespace(app=FastAPI(), get_lab=lambda:lab, harpie_session=None,
                                _HARPIE_STOCK_MUTATIONS=set())
    simulator.parked_positions = directory / "positions"
    app = simulator.app
    fleet.install(simulator, RUNTIME)
    mission_authority.install(simulator, directory)
    if "--scoped" in sys.argv:
        from pilot_fixture import secure
        send = secure(simulator, send)

    async def update(action, status=200, **options):
        return await send(app, "/api/native/meridian-vehicle",
                          dict(family=family, action=action, **identity, **options), status)

    async def seat():
        state = await send(app, "/api/pilot/status")
        assert state["paused"] and state["pilot_owner"] is None
        return await send(app, "/api/pilot/handover",
                          dict(pilot_id="probe", run_id=state["run_id"], expected_epoch=state["pilot_epoch"]))

    for family in fleet.SPAWNS:
        identity = {}
        view = await update("select")
        for recording in (False, True):
            for authority in ("manual","colin"):
                identity = dict(generation=view["generation"], run_id=None)
                view = await update("start", authority=authority, engineering_recording=recording)
                run = identity["run_id"] = view["run_id"]
                assert view["paused"] == (authority=="colin")
                assert view["recording_mode"] == ("engineering" if recording else "off")
                if authority == "manual":
                    await update("poll", sequence=0, command={"yaw":.05})
                    view = await update("authority", authority_revision=0, authority="colin")
                assert view["paused"] and view["authority"]=="colin"
                revision = view["authority_revision"]
                await update("pause", 409, paused=False, authority_revision=revision)
                proof = await seat()
                paused = await send(app, "/api/observe")
                ready = await update("poll")
                assert ready["pilot_owner"]=="probe" and ready["t"]==view["t"]
                await update("pause", paused=False, authority_revision=revision)
                message = dict(authority="colin", schema=family+"-1", pilot_id="probe",
                    expected_run_id=run, pilot_run_id=run, pilot_epoch=proof["pilot_epoch"],
                    observation_id=paused["observation_id"], reason="Offline parity check", yaw=-.17)
                await send(app, "/api/action", message, 409)
                obs = await send(app, "/api/observe")
                assert "rendering_truth" not in obs and "body" not in obs
                message["observation_id"] = obs["observation_id"]
                receipt = await send(app, "/api/action", message)
                await send(app, "/api/action", message, 409)
                await update("poll", 409, command={"yaw":.9}, sequence=receipt["sequence"]+1)
                await asyncio.sleep(.015)
                sim = await update("poll")
                assert sim["held"]["yaw"]==-.17 and sim["t"]>ready["t"]
                await update("pause", paused=True)
                await simulator.invalidate_pilot()
                await update("pause", 409, paused=False)
                proof2 = await seat()
                assert proof2["pilot_epoch"]>proof["pilot_epoch"]
                await update("pause", paused=False)
                await send(app, "/api/action", message, 409)
                view = await update("authority", authority="manual", authority_revision=revision)
                assert view["recording_mode"] == ("engineering" if recording else "off")
                view = await update("end")
                path = directory / "evidence"/"meridian-flights"/run
                from flight_archive import reviewed
                assert reviewed(directory, run) == recording
                assert path.exists() == recording
                if recording:
                    frames = [json.loads(row) for row in (path/"frames.jsonl").read_text().splitlines()]
                    assert frames[0]["event"]=="start" and frames[-1]["event"]=="end"
                    assert any(frame["command"]["yaw"]==-.17 for frame in frames)
                assert ((directory/"pilot-decisions.jsonl").exists() and
                        run in (directory/"pilot-decisions.jsonl").read_text()) == recording
                print("PASS", family, authority, recording, flush=True)


if __name__ == "__main__":
    with TemporaryDirectory() as private:
        asyncio.run(test(Path(private)))
