"""Drive the authored Speedway routes with the stock offline MuJoCo plant.

Usage from a dependency-equipped Python environment:
    python tools/vaderland/drive_speedway.py OUTPUT --case oval --case figure-eight
    python tools/vaderland/drive_speedway.py OUTPUT --case tabletop
    python tools/vaderland/drive_speedway.py OUTPUT --world vaderland-33 --case quarry
"""
import argparse
from collections import Counter
from copy import deepcopy
from dataclasses import dataclass, replace
import hashlib
import json
import math
from pathlib import Path

import mujoco as mj
import numpy as np

from drive_pass import DT, PhantomAircraft, make_world
from time_trial import course_path
from vtx import live_server
from vtx.phantom.identity import verify


@dataclass(frozen=True)
class Case:
    speed_m_s: float
    vehicle: str = "phantom-a10c"
    boost: float = 0.0
    reverse: bool = False
    load_state: str = "nominal"
    require_jump: bool = False


SPEEDWAY = "vaderland-33-speedway"
CASES = {
    "oval": Case(32.0, "phantom-a10d", .38),
    "handling": Case(13.0),
    "dirt-west": Case(12.0),
    "dirt-east": Case(12.0),
    "figure-eight": Case(11.0),
    "mixed": Case(10.0),
    "access": Case(9.0),
    "bypass": Case(15.0),
    "network": Case(7.0, "phantom-a10d"),
    "paddock": Case(8.0),
    "oval-entry": Case(12.0),
    "west-link": Case(10.0),
    "east-link": Case(8.0),
    "handling-link": Case(7.0),
    "handling-exit": Case(7.0),
    "jump": Case(36.0, "phantom-a10d", 1.0, require_jump=True),
    "tabletop": Case(22.0),
    "recovery": Case(6.0),
    "quarry": Case(14.0),
}
SPACING_M = .4
CONTROL_STEPS = round(.04 / DT)
TRACE_STEPS = round(.12 / DT)


def route_for(world, route_id):
    if route_id != "quarry":
        rows = {row["id"]: row for row in world.vaderland["cathedral_speedway"]["routes"]}
        if route_id == "network":
            return sunset_connection(world, rows["access"])
        if route_id == "recovery":
            return recovery_connection(world, rows["jump"], rows["bypass"])
        if route_id == "tabletop":
            east = rows["dirt-east"]
            east_points = np.asarray(east["points"])
            distance = np.r_[0., np.cumsum(np.linalg.norm(np.diff(east_points[:, :2], axis=0), axis=1))]
            section = east_points[(220. <= distance) & (distance <= 515.)]
            return {**east, "id": "tabletop", "name": "East tabletop and recovery", "closed": False, "points": section}
        if route_id != "jump":
            return rows[route_id]
        stage = np.asarray(rows["jump-stage"]["points"])
        jump = rows["jump"]
        stage_m = float(np.linalg.norm(np.diff(stage[:, :2], axis=0), axis=1).sum())
        return {**jump, "points": np.vstack((stage[:-1], jump["points"])), "stage_m": stage_m}
    selected = next(row for row in world.vaderland["time_trials"] if row["course"] == "Lantern Quarry")
    points, widths = course_path(world, selected)
    return {
        "id": "quarry", "name": selected["course"], "closed": True,
        "points": np.column_stack((points, [world.terrain_z(*point) for point in points])),
        "width_m": float(min(widths)),
    }


def sunset_connection(world, access):
    """A physical turning line from the existing Sunset carriageway into the tunnel."""
    tie = np.asarray(access["points"][0][:2])
    road = next(row for row in world.vaderland["routes"] if row["name"] == "Sunset circuit")
    points = np.asarray(road["points"])
    i = int(np.argmin(np.linalg.norm(points - tie, axis=1)))
    tangent = points[i + 1] - points[i - 1]
    tangent /= np.linalg.norm(tangent)
    if tangent[0] < 0.:
        tangent = -tangent
    access_points = np.asarray(access["points"])
    j = int(np.argmin(np.abs(access_points[:, 1] - tie[1] + 12.)))
    end = access_points[j, :2]
    start = tie - tangent * 12.
    in_direction = access_points[j + 1, :2] - access_points[j - 1, :2]
    in_direction /= np.linalg.norm(in_direction)
    connector = turn_line(start, end, tangent, in_direction)
    xy = np.vstack((tie - tangent * 44., connector[:-1], access_points[j:, :2]))
    path = np.column_stack((xy, [world.terrain_z(*point) for point in xy]))
    return {**access, "id": "network", "name": "Sunset circuit to infield", "points": path}


def recovery_connection(world, jump, bypass):
    """Follow the catch slope and turn west onto the authored recovery bypass."""
    landing = np.asarray(jump["points"])
    metadata = jump["jump_features"]
    station = landing[0, 1] - landing[:, 1]
    first = int(np.argmin(np.abs(station - metadata["nominal_touchdown_s_m"])))
    last = int(np.argmin(np.abs(station - (metadata["rejoin_s_m"] - 8.))))
    approach = landing[first:last + 1, :2]
    start = approach[-1]
    link = np.asarray(bypass["points"])[::-1]
    i = int(np.argmin(np.abs(link[:, 0] - start[0] + 12.)))
    end = link[i, :2]
    tangent = link[i + 1, :2] - link[i - 1, :2]
    tangent /= np.linalg.norm(tangent)
    curve = turn_line(start, end, np.array((0., -1.)), tangent)
    xy = np.vstack((approach, curve[1:-1], link[i:i + 18, :2]))
    points = np.column_stack((xy, [world.terrain_z(*point) for point in xy]))
    return {**jump, "id": "recovery", "name": "South jump recovery to bypass", "points": points}


def turn_line(start, end, incoming, outgoing):
    controls = np.array((start, start + incoming * 6., end - outgoing * 6., end))
    u = np.linspace(0., 1., 31)[:, None]
    return ((1-u)**3*controls[0] + 3*(1-u)**2*u*controls[1] +
            3*(1-u)*u**2*controls[2] + u**3*controls[3])


def vector_route(route, reverse, course):
    points = np.asarray(route["points"], dtype=float)
    if reverse:
        points = points[::-1]
    if route["closed"] and np.linalg.norm(points[-1, :2] - points[0, :2]) > .05:
        points = np.vstack((points, points[0]))
    deltas = np.linalg.norm(np.diff(points[:, :2], axis=0), axis=1)
    points = points[np.r_[True, deltas > 1e-6]]
    distance = np.r_[0., np.cumsum(np.linalg.norm(np.diff(points[:, :2], axis=0), axis=1))]
    length = float(distance[-1])
    if course and route["closed"] and not reverse:
        gate = np.asarray(course["gates"][0]["center"][:2])
        gate_index = int(np.argmin(np.linalg.norm(points[:-1, :2] - gate, axis=1)))
        extension = int(np.searchsorted(distance, distance[gate_index] + 6.0))
        distance = np.r_[distance, length + distance[1:extension + 1]]
        points = np.vstack((points, points[1:extension + 1]))
    stations = np.r_[np.arange(0.0, distance[-1] - .001, SPACING_M), distance[-1]]
    path = np.column_stack([np.interp(stations, distance, axis) for axis in points.T])
    return stations, path, length


def set_controls(plane, steer, effort, boost):
    plane.set_command({
        "yaw": steer, "wheel_drive": [max(0.0, effort)] * 4,
        "brake": [max(0.0, -effort)] * 4, "booster_throttle": [boost] * 2,
    })


def wheel_contacts(plane, tyre_ids):
    """Return contact geoms at the solver cadence, including sub-control-step gaps."""
    wheel_support = set()
    surfaces = set()
    for pair in plane.data.contact.geom[:plane.data.ncon]:
        first, second = map(int, pair)
        if first in tyre_ids:
            wheel_support.add(first)
            surfaces.add(second)
        if second in tyre_ids:
            wheel_support.add(second)
            surfaces.add(first)
    return len(wheel_support), surfaces


def sample(plane, start_t, station, error, wheels, steer, effort, target):
    rotation = plane.R()
    return {
        "time_s": round(float(plane.data.time) - start_t, 5),
        "station_m": round(station, 3),
        "xyz_m": plane.data.qpos[:3].round(5).tolist(),
        "velocity_m_s": plane.data.qvel[:3].round(5).tolist(),
        "speed_m_s": round(float(np.linalg.norm(plane.data.qvel[:2])), 4),
        "cross_track_m": round(error, 4), "tyres_in_contact": wheels,
        "pitch_deg": round(math.degrees(math.asin(float(np.clip(rotation[2, 0], -1., 1.)))), 3),
        "roll_deg": round(math.degrees(math.atan2(rotation[2, 1], rotation[2, 2])), 3),
        "steering": steer, "drive_or_brake": effort, "target_m_s": target,
        "booster_command": plane.command["booster_throttle"][0],
    }


def drive(world, route, cfg):
    course = next((row for row in world.timing.courses if row["name"] == route["name"]), None)
    stations, path, length = vector_route(route, cfg.reverse, course)
    plane = PhantomAircraft(world, cfg.vehicle, start_configuration="road", load_state=cfg.load_state)
    identity = verify(plane, runtime_source_sha256=live_server.RUNTIME_SOURCE_SHA256)
    if identity["pinned"] and not identity["verified"]:
        raise ValueError(identity["status"])
    wheelbase = abs(plane.L.bodies["pod_FL_wheel"].anchor[0] - plane.L.bodies["pod_RL_wheel"].anchor[0])
    max_steer = math.radians(plane.P["effectors.steering.max_deg"])
    lateral_limit = plane.P["effectors.steering.lat_accel_max_g"] * 9.80665
    tyres = {plane.gid[key] for key in plane.gid if key.startswith("tyre_")}
    yaw = math.degrees(math.atan2(*(path[5, :2] - path[0, :2])[::-1]))
    plane.spawn_on_surface(*path[0], heading_deg=yaw)
    set_controls(plane, 0.0, -1.0, 0.0)
    for _ in range(round(.5 / DT)):
        plane.step()
    wheels, _ = wheel_contacts(plane, tyres)
    if wheels < 3 or plane.crashed or np.linalg.norm(plane.data.qvel[:2]) > .25:
        raise ValueError(f"Road spawn does not settle on at least three tyres (got {wheels})")

    start_t = float(plane.data.time)
    mass_kg = float(plane.model.body_mass.sum())
    surface_counts = Counter()
    friction_by_surface = {}
    counts = Counter()
    trace = []
    flight = None
    flights = []
    index = 0
    best_index = 0
    stalled_since = 0.
    error = max_error = peak_speed = 0.
    steer = effort = 0.
    status = "time limit"
    peak_hull = plane.max_nongear_impact_n
    peak_hull_contact = None
    width = float(route.get("width_m", 10.0))
    target = cfg.speed_m_s
    max_ticks = round((stations[-1] / max(4.0, target * .48) + 32.) / DT)
    for tick in range(max_ticks):
        pos = plane.data.qpos[:3]
        speed = float(np.linalg.norm(plane.data.qvel[:2]))
        now = float(plane.data.time) - start_t
        if tick % CONTROL_STEPS == 0:
            lo = max(0, index - 15)
            hi = min(len(path), index + math.ceil((6. + .15 * speed) / SPACING_M))
            index = lo + int(np.argmin(np.sum((path[lo:hi, :2] - pos[:2]) ** 2, axis=1)))
            error = float(np.linalg.norm(path[index, :2] - pos[:2]))
            if index > best_index:
                best_index = index
                stalled_since = now
            if now - stalled_since > 7.0:
                status = "stalled"
                break
            if error > width / 2 + .8:
                status = "departed route"
                break
            if stations[index] >= stations[-1] - .90:
                status = "completed"
                break
            ahead = min(len(path) - 1, index + round(float(np.clip(4.0 + .47 * speed, 6., 24.)) / SPACING_M))
            aim = path[ahead, :2] - pos[:2]
            forward = plane.R()[:2, 0].copy()
            forward /= max(1e-9, np.linalg.norm(forward))
            turn = 2 * (forward[0] * aim[1] - forward[1] * aim[0]) / max(4.0, float(aim @ aim))
            steering_limit = min(max_steer, math.atan(wheelbase * lateral_limit / max(speed * speed, 1.)))
            steer = float(np.clip(-math.atan(wheelbase * turn) / steering_limit, -1., 1.))
            reference = target
            boost = cfg.boost
            if "stage_m" in route and not cfg.reverse:
                # Enter the final approach slowly, power the straight, then lift after the lip.
                lip = route["stage_m"] + route["jump_features"]["release_s_m"]
                if stations[index] < lip - 163.:
                    reference = min(14.0, target)
                    boost = 0.0
                elif stations[index] > lip:
                    boost = 0.0
                    landing = route["stage_m"] + route["jump_features"]["nominal_touchdown_s_m"]
                    if stations[index] >= landing - 18. and plane.support_count() >= 2:
                        reference = min(target, 9.0)
            brake_limit = .95 if "stage_m" in route else .80
            effort = float(np.clip(.13 + .24 * (reference - speed), -brake_limit, 1.))
            set_controls(plane, steer, effort, max(0., effort) * boost)
            world.timing.sample(plane.data.time, pos, air_allowed=False, contact=bool(plane.support_count()))
        if plane.crashed:
            status = "collision"
            break
        wheels, contacts = wheel_contacts(plane, tyres)
        counts[wheels] += 1
        surface_counts.update(contacts)
        max_error = max(max_error, error)
        peak_speed = max(peak_speed, speed)
        if not wheels and flight is None:
            flight = {"release": sample(plane, start_t, stations[index], error, wheels, steer, effort, target),
                      "peak_altitude_m": float(pos[2])}
        if not wheels:
            flight["peak_altitude_m"] = max(flight["peak_altitude_m"], float(pos[2]))
        elif flight is not None:
            duration = now - flight["release"]["time_s"]
            if duration > .045:
                flight.update({"duration_s": round(duration, 5),
                               "touchdown": sample(plane, start_t, stations[index], error, wheels, steer, effort, target),
                               "touchdown_surfaces": sorted(plane.model.geom(i).name for i in contacts)})
                flights.append(flight)
            flight = None
        if tick % TRACE_STEPS == 0:
            trace.append(sample(plane, start_t, stations[index], error, wheels, steer, effort, target))
            for contact in plane.data.contact:
                first, second = map(int, contact.geom)
                if first in tyres or second in tyres:
                    other = second if first in tyres else first
                    friction_by_surface.setdefault(other, set()).add(round(float(contact.friction[0]), 4))
        plane.step()
        if plane.max_nongear_impact_n > peak_hull:
            peak_hull = plane.max_nongear_impact_n
            hulls = [row for row in plane.contact_samples() if not row["vehicle_geom"].startswith(("tyre_", "foot_"))]
            if hulls:
                peak_hull_contact = {
                    "time_s": float(plane.data.time - start_t),
                    "station_m": float(stations[index]),
                    **max(hulls, key=lambda row: row["normal_force_n"]),
                }

    final_wheels, _ = wheel_contacts(plane, tyres)
    trace.append(sample(plane, start_t, stations[index], error, final_wheels, steer, effort, target))
    if cfg.require_jump and status == "completed":
        lip = route["stage_m"] + route["jump_features"]["release_s_m"]
        landing = route["stage_m"] + route["jump_features"]["nominal_touchdown_s_m"] - 17.
        cleared = any(flight["duration_s"] >= .15
                      and lip - 8. <= flight["release"]["station_m"] <= lip + 15.
                      and flight["touchdown"]["station_m"] >= landing - 2.
                      for flight in flights)
        if not cleared or final_wheels < 2:
            status = "traversed without verified jump and recovery"
    if status == "completed" and peak_hull > plane.P["contact.crash_force_n"]:
        status = "completed with over-limit raw non-gear contact"
    timing = world.timing.runs.get(route["name"])
    if route["closed"] and timing is not None and not cfg.reverse and status == "completed" and not timing["laps"]:
        status = "traversed without recording timed lap"
    surfaces = Counter()
    for geom, count in surface_counts.items():
        name = plane.model.geom(geom).name
        prefix = "cathedral-speedway-bridge" if name.startswith("cathedral-speedway-bridge-") else name
        surfaces[prefix] += count
    return {
        "route": route["id"], "name": route["name"], "status": status,
        "direction": "reverse" if cfg.reverse else "forward", "vehicle": identity,
        "load_state": cfg.load_state, "initial_mass_kg": mass_kg,
        "solver_step_s": DT, "max_booster_command": cfg.boost, "target_speed_m_s": target,
        "mujoco_hfield_sha256": hashlib.sha256(np.asarray(plane.model.hfield_data, dtype="<f4").tobytes()).hexdigest(),
        "length_m": round(length, 3), "verification_finish_m": round(float(stations[-1]), 3),
        "covered_m": round(float(stations[index]), 3),
        "peak_speed_m_s": round(peak_speed, 4), "maximum_cross_track_m": round(max_error, 4),
        "steps_by_contacting_tyre_count": dict(counts), "surface_contact_steps": dict(surfaces),
        "sampled_tyre_friction_by_surface": {
            plane.model.geom(geom).name: sorted(values) for geom, values in friction_by_surface.items()
        },
        "peak_gear_contact_n": plane.max_gear_load_n, "peak_non_gear_contact_n": peak_hull,
        "raw_non_gear_contact_limit_n": plane.P["contact.crash_force_n"], "peak_non_gear_contact": peak_hull_contact,
        "airborne_sections": flights, "unrecovered_airborne_section": flight, "timing": timing,
        "hard_touchdowns": [event for event in plane.events if event.get("event") == "hard_landing"],
        "collisions": [event for event in plane.events if event.get("event") == "collision"],
        "trace": trace,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--world", default=SPEEDWAY)
    parser.add_argument("--case", choices=CASES, action="append", dest="routes",
                        help="select a route or diagnostic (default: regular candidate routes)")
    parser.add_argument("--reverse", action="store_true")
    parser.add_argument("--vehicle", choices=("phantom-a10c", "phantom-a10d"))
    parser.add_argument("--load-state", choices=("nominal", "FX-A", "FX-C"))
    parser.add_argument("--speed", type=float)
    parser.add_argument("--boost", type=float)
    parser.add_argument("--allow-rolling", action="store_true", help="accept an optional jump line driven without airtime")
    args = parser.parse_args()
    if args.speed is not None and (not math.isfinite(args.speed) or args.speed <= 0.):
        parser.error("speed must be positive and finite")
    if args.boost is not None and not 0. <= args.boost <= 1.:
        parser.error("boost must be between zero and one")
    if args.output.exists():
        parser.error("choose an unused output path")
    args.output.mkdir(parents=True)
    world = make_world(args.world, seed=41031)
    world_sha256 = live_server.world_fingerprint(world)
    hfield = np.asarray(world.heights / getattr(world, "height_scale_m", 70), dtype="<f4")
    report = {"environment": world.environment_key, "world_version": world.version, "seed": world.seed,
              "world_sha256": world_sha256, "heightfield_sha256": hashlib.sha256(hfield.tobytes()).hexdigest(),
              "runtime_sha256": live_server.RUNTIME_SOURCE_SHA256, "mujoco": mj.__version__,
              "cases": []}
    route_ids = args.routes or [key for key in CASES if key not in ("quarry", "tabletop", "jump")]
    initial_timing = deepcopy(world.timing.save())
    for route_id in route_ids:
        world.timing.restore(deepcopy(initial_timing))
        cfg = CASES[route_id]
        cfg = replace(cfg, reverse=args.reverse, load_state=args.load_state or cfg.load_state,
                      vehicle=args.vehicle or cfg.vehicle,
                      speed_m_s=cfg.speed_m_s if args.speed is None else args.speed,
                      boost=cfg.boost if args.boost is None else args.boost,
                      require_jump=cfg.require_jump and not args.allow_rolling)
        try:
            run = drive(world, route_for(world, route_id), cfg)
        except (KeyError, ValueError, StopIteration) as error:
            run = {"route": route_id, "status": "could not drive", "error": str(error), "trace": []}
        trace = run.pop("trace")
        trace_path = args.output / f"{route_id}-trace.json"
        trace_path.write_text(json.dumps(trace, allow_nan=False) + "\n", encoding="utf-8")
        report["cases"].append({**run, "trace": trace_path.name})
        (args.output / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n", encoding="utf-8")
        print({key: run[key] for key in ("route", "status", "covered_m", "maximum_cross_track_m", "error") if key in run},
              flush=True)
    assert live_server.lab is None
    return 0 if all(case["status"] == "completed" for case in report["cases"]) else 1


if __name__ == "__main__":
    raise SystemExit(main())
