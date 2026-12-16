"""Run directly for offline in-process Meridian roof preview and manual start checks."""
import asyncio
from copy import copy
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
    import meridian_grade, meridian_freight, r6_placement
    from vtx import live_server as s

    meridian_grade.register_pin()
    s._UNIFIED_WORLD = meridian_grade.ENVIRONMENT
    r6_placement.install(s)
    previous = s.landing_support
    meridian_freight.install_departures(s, ROOT)
    lab = s.get_lab()
    world = lab.world
    assert lab.data_root == profile and lab._displayed_world_sha256 == meridian_grade.PIN
    for variant in ("phantom-a10d", "r6"):
        tower = [116., -235.]
        market = [986.5, 3322.42]
        for xy in (tower, market):
            point = s.MapPoint(*xy)
            assert not previous(world, point, "departure", variant).valid
            assert s.landing_support(world, point, "departure", variant).valid
            assert previous(world, point, "destination", variant) == s.landing_support(
                world, point, "destination", variant)
        # A taller adjacent object still blocks the column, even on a clear flat roof.
        blocked = copy(world)
        blocked.obstacles = world.obstacles + [dict(id="obstruction", kind="box", landable=False,
                                                     center=[121., -235., 100.], half=[.2, .2, 3.])]
        assert not s.landing_support(blocked, s.MapPoint(*tower), "departure", variant).valid
        # The airport and ordinary, already usable flat roofs retain stock decisions.
        for xy in (world.default_departure, [-2971.87, 1143.26]):
            point = s.MapPoint(*xy)
            assert s.landing_support(world, point, "departure", variant) == previous(
                world, point, "departure", variant)
        heading = 37.5
        request = dict(airframe_variant=variant, departure=tower, departure_heading_deg=heading,
                       environment=world.id, start_configuration="vtol")
        view = asyncio.run(s.model_preview(request))
        craft = lab.aircraft
        print("Inspection", variant, craft.data.qpos[:3], flush=True)
        assert view["mode"] == "inspection" and view["departure_heading_deg"] == heading
        assert view["environment"]["displayed_world_sha256"] == meridian_grade.PIN
        assert not lab.active and craft.data.time == 0. and not np.any(craft.data.qvel)
        assert 98.3 < craft.data.qpos[2] < 99.3
        np.testing.assert_allclose(craft.data.qpos[:2], tower, rtol=0., atol=1.e-7)
        saved = lab.inspection_path.read_bytes()
        try:
            asyncio.run(s.model_preview(dict(request, departure=[990.45, 3322.42])))
        except s.HTTPException as exc:
            assert exc.status_code == 422, exc
            print("Unsupported edge refused", variant, exc.detail, flush=True)
        else:
            raise AssertionError("Unsupported edge accepted")
        assert lab.aircraft is craft and lab.inspection_path.read_bytes() == saved
        mission = s.Mission(airframe_variant=variant, departure=market, departure_heading_deg=heading,
                            environment=world.id, authority="manual", phantom={"start_configuration": "vtol"})
        lab.start(mission)
        craft = lab.aircraft
        assert lab.active and lab.authority == "manual" and not craft.data.ncon
        assert abs(lab.mission["departure_z_m"] - 66.461830897875) < .001
        np.testing.assert_allclose(craft.data.qpos[:2], market, rtol=0., atol=1.e-7)
        basis = craft.data.xmat[craft.bids["airframe"]].reshape(3, 3)
        forward = -basis[:, 1] if variant == "r6" else basis[:, 0]
        assert abs(math.remainder(math.degrees(math.atan2(*forward[:2])) - heading, 360.)) < .001
        if variant == "phantom-a10d":
            assert craft._identity["verified"]
        for _ in range(400):
            craft.step()
        contacts = {int(g) for c in craft.data.contact if c.efc_address >= 0 for g in c.geom}
        assert "market-block-685-roof" in {craft.model.geom(g).name for g in contacts}
        assert set(craft.foot_geoms) <= contacts if variant == "r6" else craft.support_count() == 4
        assert not craft.crashed and np.linalg.norm(craft.data.qpos[:2] - market) < .065
        print("Manual launch settled", variant, craft.data.qpos[:3], flush=True)
        lab.stop("end isolated roof test")
    assert s.world_fingerprint(world) == meridian_grade.PIN and not lab.active
    print("PASS", meridian_grade.PIN, profile)


if __name__ == "__main__":
    run(Path(tempfile.mkdtemp(prefix="vtx-roof-")))
