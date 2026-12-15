"""Offline NV-001 dynamic acceptance probe. Pass a new directory for test traces.

Run from the integrated checkout with its native runtime and pinned packages.
No game instance, recorder or session directory is required.
"""
import argparse
import csv
import json
import math
from pathlib import Path
import sys

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "native/runtime"
sys.path[:0] = [str(ROOT/"src"), str(RUNTIME)]
import meridian_grade
import meridian_vehicles as mv
from meridian_crossing import AXIS, LEFT
from vtx.world import world_fingerprint


def _longest_run(mask):
    edges = np.diff(np.r_[0, mask.astype(int), 0])
    return int(max(np.where(edges == -1)[0]-np.where(edges == 1)[0], default=0))


def _run(vehicle, world, path, direction, power):
    info = world.vaderland["meridian_crossing"]
    origin = np.asarray(info["crossing_xy"])
    along = AXIS * direction
    underneath = direction == 0
    if underneath:
        key = next(r for r in world.vaderland["routes"] if r["name"] == "Meridian Avenue")
        x, y = np.asarray(key["points"])[:, :2].T
        begin = np.array([np.interp(2400., y, x), 2400.])
        end = np.array([np.interp(2650., y, x), 2650.])
        along = (end-begin)/np.linalg.norm(end-begin)
    else:
        begin = origin - 270.*along
        end = origin + 257.*along
    across = np.array([-along[1], along[0]])
    heading = math.degrees(math.atan2(*along)) % 360.
    vehicle.place(begin.tolist(), heading)
    vehicle.held = mv.NEUTRAL | dict(power=power)
    trace = []
    for _ in range(50*mv.HZ):
        vehicle.advance(1)
        data, report = vehicle.data, vehicle.report
        pos = data.qpos[:3].copy()
        station = (pos[:2]-origin) @ along
        offset = (pos[:2]-begin) @ across
        trace.append((data.time, station, offset, *pos, data.qvel[:2] @ along, data.qvel[2],
                      report.front_normal_n, report.rear_normal_n, report.hull_contacts,
                      report.susp_f_m, report.susp_r_m, report.pitch_deg))
        if (pos[:2]-end) @ along >= 0 or abs(offset) > 7. or report.hull_contacts:
            break
    with path.open("x", newline="", encoding="utf8") as stream:
        out = csv.writer(stream)
        out.writerow(("seconds", "station_m", "cross_m", "east_m", "north_m", "z_m",
                      "speed_mps", "climb_mps", "front_N", "rear_N", "hull_hits", "front_m",
                      "rear_m", "pitch_deg"))
        out.writerows(trace)
    a = np.asarray(trace)
    # Exclude the initial drop to the tyres at spawn. Include both ramp toes.
    flight = a[a[:, 0] >= .8]
    gap = (flight[:, 8:10] < 1.)
    unsupported = _longest_run(gap.all(1)) / mv.HZ
    wheel_gaps = [_longest_run(t) / mv.HZ for t in gap.T]
    result = dict(name=path.stem, power=power, heading_deg=heading, start_en=begin.tolist(),
                  ticks=len(a), duration_s=data.time, end_station_m=station,
                  cross_track_max_m=float(abs(a[:, 2]).max()),
                  mean_speed_mps=float(flight[:, 6].mean()), max_speed_mps=float(a[:, 6].max()),
                  peak_pitch_deg=float(abs(a[:, 13]).max()), max_wheel_gaps_s=wheel_gaps,
                  longest_both_unloaded_s=unsupported, hull_hits=int(a[:, 10].sum()),
                  min_N=flight[:, 8:10].min(0).tolist(), max_N=flight[:, 8:10].max(0).tolist(),
                  stroke_range_m=np.ptp(flight[:, 11:13], axis=0).tolist())
    low = min(trace, key=lambda sample: abs(sample[1]))
    result["center_height_above_ground_m"] = low[5] - world.terrain_z(low[3], low[4])
    result["passed"] = bool((pos[:2]-end) @ along >= 0 and not result["hull_hits"]
                            and max(wheel_gaps) == 0 and result["cross_track_max_m"] < 6.
                            and ((0. < result["center_height_above_ground_m"] < 2.) if underneath
                                 else 12.5 < result["center_height_above_ground_m"] < 15.))
    print(json.dumps(result), flush=True)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    directory = parser.parse_args().output
    directory.mkdir(parents=True, exist_ok=False)
    world = meridian_grade.make_meridian_world()
    pin = world_fingerprint(world)
    assert pin == meridian_grade.PIN
    vehicle = mv.Vehicle(RUNTIME, world, "nevaldi-nv001")
    info = world.vaderland["meridian_crossing"]
    print("Survey", pin, "Vehicle", vehicle.rig["commit"], "XML", vehicle.rig["model_xml_sha256"], flush=True)
    for i in (0, 4, 15, 33, 46, 52, 73, 88, 92):
        p = np.array(info["points"][i])
        vehicle.place(p[:2].tolist(), info["heading_deg"])
        assert vehicle.data.ncon == 0
    for side in (-1, 1):
        pt = np.array(info["crossing_xy"]) + side*LEFT*(info["widths_m"][46]/2-.24)
        try:
            vehicle.place(pt.tolist(), info["heading_deg"])
        except ValueError:
            pass
        else:
            raise AssertionError("Rail placement accepted")
    print("Placement probes passed", flush=True)
    results = []
    for name, direction, power in (("east", 1, .7), ("west", -1, 1.), ("under", 0, 1.)):
        results.append(_run(vehicle, world, directory/(name+".csv"), direction, power))
    (directory/"summary.json").write_text(json.dumps(dict(world=pin, vehicle=vehicle.rig["commit"],
                                              hz=mv.HZ, runs=results), indent=2), encoding="utf8")
    if not all(item["passed"] for item in results):
        raise SystemExit("A dynamic probe failed, inspect the full-rate wheel traces.")


if __name__ == "__main__":
    main()
