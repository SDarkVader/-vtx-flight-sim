"""Stationary survey and tyre checks for every NV-001 Cathedral Speedway start."""
import math
from pathlib import Path
import sys

import mujoco as mj
import numpy as np


def main():
    root = Path(__file__).resolve().parents[2]
    runtime = root / "native/runtime"
    sys.path[:0] = [str(runtime), str(root / "src")]
    import meridian_grade
    import meridian_vehicles
    from vtx.cathedral_speedway import BOUNDS, STEP
    from vtx.world import world_fingerprint

    world = meridian_grade.make_meridian_world()
    assert world_fingerprint(world) == meridian_grade.PIN
    vehicle = meridian_vehicles.Vehicle(runtime, world, "nevaldi-nv001")
    routes = [r for r in world.vaderland["cathedral_speedway"]["routes"] if r["startable"]]
    assert len(routes) == 11
    model = vehicle.model
    group = np.array([0, 0, 0, 0, 0, 1], dtype=np.uint8)
    hit = np.zeros(1, dtype=np.int32)
    for panel in (False, True):
        for route in routes:
            xy, heading = route["start"], route["heading_deg"]
            if panel:
                xy = [round(t, 2) for t in xy]
                heading = round(heading, 1) % 360
            vehicle.place(xy, heading)
            data = vehicle.data
            assert not any(vehicle.held.values())
            yaw = math.radians(90. - heading)
            axle = 1.21 * np.array([math.cos(yaw), math.sin(yaw)])
            z = sum(world.terrain_z(*(xy + side * axle)) for side in (-1, 1)) * .5 + .012
            assert abs(data.qpos[2] - z) < .001, route["name"]
            surface = 3000. - mj.mj_ray(model, data, np.array([*xy, 3000.]),
                                          np.array([0., 0., -1.]), group, True, -1, hit)
            assert abs(surface - world.terrain_z(*xy)) < .001
            assert model.geom(hit[0]).name == world.contact_hfield
            vehicle.advance(40)
            assert vehicle.report.hull_contacts == 0
            assert min(vehicle.report.front_normal_n, vehicle.report.rear_normal_n) > 0.
            assert np.linalg.norm(data.qpos[:2] - xy) < .002
            tyres = set()
            for c in data.contact:
                if c.efc_address < 0:
                    continue
                names = {model.geom(int(j)).name for j in c.geom}
                assert world.contact_hfield in names
                tyres.update(names - {world.contact_hfield})
                grip = world._grip_at((c.pos[0] - BOUNDS[0]) / STEP, (c.pos[1] - BOUNDS[1]) / STEP)
                assert abs(c.friction[0] - grip) < 1e-6
            assert tyres == {"col_front_tyre", "col_rear_tyre"}
    print("PASS", len(routes) * 2, "Speedway starts with both tyres on surveyed contact geometry")


if __name__ == "__main__":
    main()
