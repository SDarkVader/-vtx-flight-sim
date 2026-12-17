"""Stock airframes against the native seat and recording policy. ASGI only."""
import asyncio
import os
from pathlib import Path
import secrets
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / f) for f in ("native/runtime", "src", "tests", ".")]


async def check(directory, phase, family):
    profile = directory / (phase * 32)
    os.environ.update(VTX_DATA_ROOT=str(profile), VTX_NATIVE_DATA_ROOT=str(directory),
                      VTX_CLOUD_ACCESS_TOKEN=secrets.token_hex(32), VTX_ENFORCE_RELEASE="0",
                      VTX_DEFAULT_ENVIRONMENT="vaderland-33-meridian", VTX_UNIFIED_VADERLAND="1",
                      VTX_RECORDING_PROFILE="compact", VTX_PLAYER_SAVE="position")
    from coastal_authority_probe import send
    import proving_access
    proving_access.register()
    import meridian_grade
    import mission_authority
    import r6_placement
    from vtx import live_server as s, player_position

    meridian_grade.register_pin()
    s._UNIFIED_WORLD = meridian_grade.ENVIRONMENT
    r6_placement.install(s)
    mission_authority.install(s, profile)
    import flight_archive
    flight_archive.install_flight_archive(s, profile)
    if "--scoped" in sys.argv:
        from pilot_fixture import secure
        send = secure(s, send)
    lab = s.lab = s.Laboratory(data_root=profile)
    lab.positions = player_position.Positions(directory / "positions")
    lab.native_pilot_gate = True

    async def call(path, *args):
        return await send(s.app, "/api/" + path, *args)

    async def seat():
        state = await call("pilot/status")
        assert state["paused"] and state["pilot_owner"] is None
        return await call("pilot/handover", dict(pilot_id="test", run_id=run, expected_epoch=state["pilot_epoch"]))


    import json
    receipt = directory / "park.json"
    try:
        if phase == "a":
            spec = dict(airframe_variant=family, departure=[-2400., 0.], destination=[300., 0.],
                        departure_heading_deg=90., environment=meridian_grade.ENVIRONMENT,
                        authority="colin", engineering_recording=True)
            if family == "phantom-a10d":
                spec["phantom"] = dict(start_configuration="road")
            run = (await call("mission", spec))["run_id"]
            await seat()
            await s.invalidate_pilot()
            grant = await seat()
            await call("save-flight", dict(run_id=run))
            receipt.write_text(json.dumps([run, grant["pilot_epoch"]]))
            print("Parked", family, run, flush=True)
            return
        run, old_epoch = json.loads(receipt.read_text())
        if family == "phantom-a10d":
            await s.model_preview(dict(airframe_variant=family, environment=meridian_grade.ENVIRONMENT,
                                       start_configuration="road"))
        await call(f"native/flight-records/{'a'*32}/{run}/restore", {})
        state = await call("pilot/status")
        assert state["paused"] and state["engineering_only"]
        assert not state["pilot_owner"] and state["pilot_epoch"] > old_epoch, state
        await call("operator", dict(run_id=run, paused=False), 409)
        await call("pilot/handover", dict(run_id=run, pilot_id="test", expected_epoch=old_epoch), 403)
        assert (await seat())["engineering_only"]
        print("PASS", family, "restored paused, engineering only, fresh seat required", flush=True)
    finally:
        if lab.audit_file:
            lab.audit_file.close()
        for harbour in lab._harbours.values():
            harbour.close()


if __name__ == "__main__":
    import subprocess
    if len(sys.argv) == 1:
        for family in ("r6", "phantom-a10d"):
            with TemporaryDirectory() as temp:
                for phase in ("a", "b"):
                    subprocess.run([sys.executable, "-B", __file__, temp, phase, family, "--scoped"], check=True)
    else:
        asyncio.run(check(Path(sys.argv[1]), sys.argv[2], sys.argv[3]))
