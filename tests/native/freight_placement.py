"""Offline Meridian freight preflight including compiled aircraft placement. No clock or sockets."""
import asyncio
from copy import copy
import json
import math
import os
from pathlib import Path
import sys
import tempfile

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / "native/runtime"


def run(profile):
    sys.path[:0] = [str(RUNTIME), str(ROOT / "src"), str(ROOT)]
    os.environ.update(VTX_DATA_ROOT=str(profile), VTX_DEFAULT_ENVIRONMENT="vaderland-33-meridian",
                      VTX_UNIFIED_VADERLAND="1", VTX_ENFORCE_RELEASE="0")
    os.environ.pop("VERCEL", None)
    import proving_access
    proving_access.register()
    import meridian_grade
    import meridian_freight
    import meridian_vehicles
    import r6_placement
    from vtx import live_server as s

    meridian_grade.register_pin()
    s._UNIFIED_WORLD = meridian_grade.ENVIRONMENT
    r6_placement.install(s)
    meridian_freight.install_departures(s, ROOT)
    lab = s.get_lab()
    assert lab.data_root == profile and lab._displayed_world_sha256 == meridian_grade.PIN
    gates = lab.world.vaderland["meridian_alpine"]["checkpoints"]
    # The road points still lead to the underpasses. Their tyre rays
    # deliberately exclude the overhead station and its landing pad.
    vehicle = meridian_vehicles.Vehicle(RUNTIME, lab.world, "nevaldi-nv001")
    for gate in gates:
        a = gate["yaw_rad"]
        along = np.array([math.cos(a), math.sin(a)], dtype=np.float32)
        road = np.array(gate["center"][:2], dtype=np.float32) - 35. * along
        vehicle.place(road.astype(float).round(2).tolist(), round((90. - math.degrees(a)) % 360., 1))
        assert not vehicle.data.ncon
        vehicle.advance(40)
        assert min(vehicle.report.front_normal_n, vehicle.report.rear_normal_n) > 0.
        assert not vehicle.report.hull_contacts
    del vehicle
    print("All five NV-001 approaches supported", flush=True)
    for gate in gates:
        a = gate["yaw_rad"]
        x, y, z = gate["center"]
        right = np.array([math.sin(a), -math.cos(a)], dtype=np.float32)
        xy = (np.array([x, y], dtype=np.float32) + right * 12.5).astype(float).round(2).tolist()
        heading = round((180. - math.degrees(a)) % 360., 1)
        assert abs(lab.world.surface_z(*xy) - z - 7.60) < .001
        for variant in ("phantom-a10d", "r6"):
            print("Preview", gate["index"], variant, xy, heading, flush=True)
            request = dict(airframe_variant=variant, departure=xy, departure_heading_deg=heading,
                           environment=lab.world.id, start_configuration="vtol")
            view = asyncio.run(s.model_preview(request))
            assert view["mode"] == "inspection" and view["inspection_selection_known"]
            assert view["departure_heading_deg"] == heading
            assert view["environment"]["displayed_world_sha256"] == meridian_grade.PIN
            craft = lab.aircraft
            assert craft.data.time == 0. and not np.any(craft.data.qvel)
            assert all(c.dist >= 0. for c in craft.data.contact)
            np.testing.assert_allclose(craft.data.qpos[:2], xy, rtol=0., atol=1.e-7)
            basis = craft.data.xmat[craft.bids["airframe"]].reshape(3, 3)
            forward = -basis[:, 1] if variant == "r6" else basis[:, 0]
            actual = math.degrees(math.atan2(*forward[:2])) % 360.
            assert abs(math.remainder(actual - heading, 360.)) < .001
            if variant == "r6":
                assert craft.provenance["ledger_sha256"] == "787b032b82c724984a88df596e81708687a5ae5f4d23396113e88fc1a162ab3e"
                craft.set_command(dict(engine=1.))
            else:
                assert craft._identity["verified"] and craft.start_configuration == "vtol"
            for _ in range(400):
                craft.step()
            assert not craft.crashed
            contacts = {int(g) for c in craft.data.contact if c.efc_address >= 0 for g in c.geom}
            names = {craft.model.geom(g).name for g in contacts}
            print("Support", names, "drift", np.linalg.norm(craft.data.qpos[:2] - xy),
                  "speed", np.linalg.norm(craft.data.qvel[:3]), flush=True)
            prefix = f"alpine-{gate['index']}-" if gate["index"] else ""
            assert {prefix + "f01-throat", prefix + "f01-nose"} <= names
            if variant == "r6":
                assert set(craft.foot_geoms) <= contacts
            else:
                assert craft.support_count() == 4
            assert np.linalg.norm(craft.data.qpos[:2] - xy) < .065
            assert np.linalg.norm(craft.data.qvel[:3]) < .03
            saved = lab.inspection_path.read_bytes()
            without_solids = copy(lab.world)
            without_solids.obstacles = []
            assert not s.landing_support(without_solids, s.MapPoint(*xy), "departure", variant).valid
            blocked_offsets = {7.5: "structure", 27.5: "edge"}
            if gate["index"] == 0:
                blocked_offsets[19.5] = "cargo"  # C06 on the original F01 only
            for offset, reason in blocked_offsets.items():
                blocked = (np.array([x, y]) + right * offset).tolist()
                try:
                    asyncio.run(s.model_preview(dict(request, departure=blocked)))
                except s.HTTPException as exc:
                    assert exc.status_code == 422 and reason in exc.detail, exc
                else:
                    raise AssertionError("Blocked or unsupported departure was accepted")
                assert lab.aircraft is craft and lab.inspection_path.read_bytes() == saved
    assert s.world_fingerprint(lab.world) == meridian_grade.PIN
    assert not lab.active and lab.run_id is None and not lab.checkpoint_path.exists()
    assert not (profile / "evidence/flights").exists()
    print("PASS", meridian_grade.PIN, profile)


if __name__ == "__main__":
    run(Path(tempfile.mkdtemp(prefix="vtx-freight-")))
