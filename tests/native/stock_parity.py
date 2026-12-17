"""Stock airframes against the native seat and recording policy. ASGI only."""
import asyncio
import os
from pathlib import Path
import secrets
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / f) for f in ("native/runtime", "src", "tests", ".")]


async def test(directory):
    profile = directory / "session"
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

    try:
        for family in ("r6", "phantom-a10d"):
            for record in (True, False):
                for authority in ("colin", "manual"):
                    request = dict(airframe_variant=family, departure=[-2400., 0.], destination=[300., 0.],
                                   departure_heading_deg=90., environment=meridian_grade.ENVIRONMENT,
                                   authority=authority, engineering_recording=record)
                    if family != "r6":
                        request["phantom"] = dict(start_configuration="road")
                    run = (await call("mission", request))["run_id"]
                    assert lab.paused == (authority == "colin")
                    assert (await call("view"))["recording_mode"] == ("engineering" if record else "position")
                    assert bool(lab.log_path) == record
                    if authority == "manual":
                        await call("operator", dict(run_id=run, authority="colin", paused=True))
                    await call("operator", dict(run_id=run, paused=False), 409)
                    first = await seat()
                    await s.invalidate_pilot()
                    await call("operator", dict(run_id=run, paused=False), 409)
                    second = await seat()
                    assert first["pilot_epoch"] < second["pilot_epoch"]
                    await call("operator", dict(run_id=run, paused=False))
                    sample = await call("observe")
                    if family != "r6":
                        assert set(sample["attitude_deg"]) == {"roll", "pitch", "yaw"}
                        assert set(sample["body_rates_deg_s"]) == {"p", "q", "r"}
                        assert set(sample["wing_state"]) == {"left","right"}
                    action = dict(authority="colin", expected_run_id=run, pilot_run_id=run,
                                  pilot_id="test", pilot_epoch=second["pilot_epoch"],
                                  observation_id=sample["observation_id"], reason="Offline test")
                    if family == "r6":
                        action.update(engine=.2, collective_deg=[1., 2., 3., 4.],
                                      tilt_deg=[[1., 2.], [2., 1.], [-1., 0.], [0., -1.]])
                    else:
                        action.update(schema="phantom-fbw-1", yaw=.021)
                    seq = (await call("action", action))["sequence"]
                    await call("action", action, 409)
                    for _ in range(48):
                        lab.integrate()
                    assert (await call("observe"))["control_sequence"] == seq
                    await call("operator", dict(run_id=run, authority="manual", paused=True))
                    await call("stop", dict(run_id=run))
                    from flight_archive import reviewed
                    assert reviewed(profile, run) == record
                    assert (profile / "evidence" / "flights" / run).is_dir() == record
                    print("PASS", family, authority, record, flush=True)
    finally:
        for harbour in lab._harbours.values():
            harbour.close()


if __name__ == "__main__":
    with TemporaryDirectory(ignore_cleanup_errors=True) as private:
        asyncio.run(test(Path(private)))
