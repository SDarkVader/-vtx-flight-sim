"""Offline R02 chart, pose and wave fixtures for meridian_water.gd. No listener."""
import argparse
import json
from pathlib import Path
import shutil
import sys

import numpy as np


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--output", type=Path, required=True)
    args.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    options = args.parse_args()
    out = options.output.resolve()
    out.mkdir(exist_ok=True, parents=True)
    native = options.root.resolve() / "native"
    sys.path[:0] = [str(native / "runtime"), str(native.parent / "src")]
    from meridian_grade import make_meridian_world, PIN
    from meridian_vehicles import Vehicle, SPAWNS
    from vtx.harbour_water import HarbourWorld
    from vtx.harbour_fleet import HarbourFleet
    from vtx.harbour_session import _public_fleet
    from vtx.world import world_fingerprint

    world = make_meridian_world()
    assert world_fingerprint(world) == PIN
    chart = HarbourWorld(world)
    axis = np.linspace(-world.half, world.half, world.n)
    step = axis[1] - axis[0]
    x, y = np.meshgrid(axis[:-1] + step / 2, axis[:-1] + step / 2)
    level = world.harbour["waterLevelM"]
    depth = level - chart.terrain_z_array(x, y)
    wet = chart.mask(x, y) & (depth > 0)
    area = np.count_nonzero(wet) * step**2
    assert abs(area - 51462800) < .1 and level == 7.
    # Distributed witness points including dry ground below the datum.
    x, y, wet, bed = (v[::16, ::16] for v in (x, y, wet, level-depth))
    witnesses = np.column_stack((x.ravel(), y.ravel(), wet.ravel(), bed.ravel())).tolist()
    craft = Vehicle(native / "runtime", world, "habilis")
    craft.place(*SPAWNS["habilis"])
    shots = [craft.snapshot()]
    craft.held.update(power=.42)
    craft.advance(400)
    shots.append(craft.snapshot())
    craft.held["mode"] = True
    craft.advance(1200)
    shots.append(craft.snapshot())
    skin = Path("vehicle_packages") / shots[0]["meridian_vehicle"]["skin"]
    (out / "game" / skin.parent).mkdir(parents=True, exist_ok=True)
    shutil.copyfile(native / "runtime" / skin, out / "game" / skin)
    fleet = HarbourFleet(world, water_config=dict(water_level_m=level, wave_mode="regular",
        wave_height_m=.35, wave_period_s=3.2, wind_speed_mps=0., current_speed_mps=0.))
    packets = [_public_fleet(fleet)]
    for _ in range(80):
        fleet.step()
    packets.append(_public_fleet(fleet))
    assert all(p["water_surface"]["spacing_m"] == 2 and p["water_surface"]["samples"] == 49
               for p in packets)
    with (out / "water.json").open("w", encoding="utf-8") as file:
        json.dump(dict(heights_m=world.heights.tolist(), half_m=world.half, harbour=world.harbour,
                       world_id=world.id, world_sha256=PIN, wet_m2=area, witnesses=witnesses,
                       shots=shots, packets=packets), file, allow_nan=False, separators=(",", ":"))
    print("Measured wet area", area, "m2, Habilis lens cradle elevations",
          [s["meridian_vehicle"]["body"]["cockpit_cradle"][0][2] for s in shots])


if __name__ == "__main__":
    main()
