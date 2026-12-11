"""Verify Northwest Cirque scenery and MuJoCo contacts in an isolated fixture."""

from __future__ import annotations

import argparse
from dataclasses import asdict
import json
import math
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

import mujoco
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "src"))

from vtx.live_server import world_fingerprint
from vtx.mission_selection import MapPoint
from vtx.phantom.plant import PhantomAircraft
from vtx.cirque_stage import (
    AIRBORNE_ROUTE, ARRIVAL_GROUND_M, ARRIVAL_XY, BASE_FINGERPRINT, BASE_WORLD,
    BENCH_FINISH_XY, BENCH_WIDTH_M, LEDGE_HALF_M, LEDGE_ID, LEDGE_TOP_M, LEDGE_XY,
    LEG_WIDTHS_M, ROCK_STEP_ID, ROCK_STEP_WIDTH_M, STAGE_FINGERPRINT, STAGE_KEY,
)
from vtx.world import make_world


MIN_CLEARANCE_M = 16.0
PROBE_RADIUS_M = 0.12



def ledge_terrain_extents(world):
    x, y = LEDGE_XY
    low = np.array([x - LEDGE_HALF_M, y - LEDGE_HALF_M])
    high = np.array([x + LEDGE_HALF_M, y + LEDGE_HALF_M])
    minimum, maximum = math.inf, -math.inf
    for indices in terrain_cells(world, low, high):
        for triangle in terrain_triangles(world, *indices):
            clipped = clip_rectangle(triangle, low[0], high[0], low[1], high[1])
            if clipped:
                minimum = min(minimum, *(vertex[2] for vertex in clipped))
                maximum = max(maximum, *(vertex[2] for vertex in clipped))
    return minimum, maximum


def terrain_cells(world, low, high):
    step = 2.0 * world.half / (world.n - 1)
    lower = np.clip(np.floor((low + world.half) / step).astype(int), 0, world.n - 2)
    upper = np.clip(np.floor((high + world.half) / step).astype(int), 0, world.n - 2)
    return (
        (column, row, step)
        for row in range(lower[1], upper[1] + 1)
        for column in range(lower[0], upper[0] + 1)
    )


def terrain_triangles(world, column, row, step):
    x, y = column * step - world.half, row * step - world.half
    samples = world.heights
    a = (x, y, samples[row, column])
    b = (x + step, y, samples[row, column + 1])
    c = (x + step, y + step, samples[row + 1, column + 1])
    d = (x, y + step, samples[row + 1, column])
    return (a, b, c), (a, c, d)


def clip_rectangle(vertices, s_min, s_max, w_min, w_max):
    """Intersect a planar polygon with a rectangle without discarding its height."""
    for index, cutoff, sign in ((0, s_min, 1), (0, s_max, -1), (1, w_min, 1), (1, w_max, -1)):
        if not vertices:
            break
        output = []
        previous = vertices[-1]
        before = sign * (previous[index] - cutoff)
        for vertex in vertices:
            after = sign * (vertex[index] - cutoff)
            if (before >= 0.0) != (after >= 0.0):
                fraction = before / (before - after)
                output.append(tuple(a + (b - a) * fraction for a, b in zip(previous, vertex)))
            if after >= 0.0:
                output.append(vertex)
            previous, before = vertex, after
        vertices = output
    return vertices


def measure_leg(world, start, finish, width_m):
    """Exact min over each planar terrain triangle and conservative obstacle bounds."""
    start_x, start_y, start_z = start
    end_x, end_y, end_z = finish
    length = math.hypot(end_x - start_x, end_y - start_y)
    if length == 0 or end_z >= start_z:
        raise ValueError("The Northwest Cirque air corridor must descend")
    direction = ((end_x - start_x) / length, (end_y - start_y) / length)
    across = (-direction[1], direction[0])
    xy = np.array([start[:2], finish[:2]])
    half_width = width_m * 0.5
    side = np.abs(across) * half_width
    minimum = math.inf
    minimum_at = None
    clipped_cells = 0

    def project(x, y, z):
        dx, dy = x - start_x, y - start_y
        return dx * direction[0] + dy * direction[1], dx * across[0] + dy * across[1], z

    def route_z(station):
        return start_z + (end_z - start_z) * station / length

    def intersection(vertices):
        projected = tuple(project(*vertex) for vertex in vertices)
        return clip_rectangle(projected, 0.0, length, -half_width, half_width)

    for indices in terrain_cells(world, xy.min(axis=0) - side, xy.max(axis=0) + side):
        for triangle in terrain_triangles(world, *indices):
            clipped = intersection(triangle)
            if clipped:
                clipped_cells += 1
            for station, offset, ground_z in clipped:
                clearance = route_z(station) - ground_z
                if clearance < minimum:
                    minimum = clearance
                    minimum_at = [start_x + direction[0] * station + across[0] * offset,
                                  start_y + direction[1] * station + across[1] * offset,
                                  route_z(station)]
    if not clipped_cells:
        raise ValueError("The route misses the terrain survey")

    obstacles = []
    for obstacle in world.obstacles:
        x, y, z = obstacle["center"]
        a, b, h = obstacle["half"]
        if obstacle.get("role") == "conifer":
            # Surveyed crown radius plus the original crown mesh's maximum ragged tip extent.
            crown = float(obstacle.get("crown_radius_m", 0.0)) * 1.29
            a, b = max(a, crown), max(b, crown)
        top = z + h
        bounds = ((x - a, y - b, top), (x + a, y - b, top),
                  (x + a, y + b, top), (x - a, y + b, top))
        clipped = intersection(bounds)
        if clipped:
            obstacles.append({"id": obstacle["id"],
                              "clearance_m": min(route_z(v[0]) - v[2] for v in clipped)})
    return {
        "start": list(start), "finish": list(finish),
        "horizontal_distance_m": length, "width_m": width_m,
        "horizontal_grade": (end_z - start_z) / length,
        "terrain_clearance_m": minimum,
        "terrain_clearance_point": minimum_at,
        "terrain_triangles_intersected": clipped_cells,
        "intersected_obstacle_footprints": obstacles,
    }


def make_probe(world, point, nearby):
    """Small contact fixture using actual terrain samples and local scenery bounds."""
    xml = ET.Element("mujoco", model="Northwest Cirque contact fixture")
    ET.SubElement(xml, "option", timestep="0.0025", gravity="0 0 -9.80665")
    asset = ET.SubElement(xml, "asset")
    ET.SubElement(asset, "hfield", name="survey", nrow=str(world.n), ncol=str(world.n),
                  size=f"{world.half} {world.half} {world.height_scale_m} 2")
    body = ET.SubElement(xml, "worldbody")
    ET.SubElement(body, "geom", name="terrain", type="hfield", hfield="survey",
                  contype="1", conaffinity="2")
    for obstacle in nearby:
        size = obstacle["half"]
        if obstacle["kind"] == "cylinder":
            size = (size[0], size[2])
        ET.SubElement(body, "geom", name=obstacle["id"], type=obstacle["kind"],
                      pos=" ".join(map(str, obstacle["center"])), size=" ".join(map(str, size)),
                      contype="1", conaffinity="2")
    probe = ET.SubElement(body, "body", name="probe", pos=" ".join(map(str, point)))
    ET.SubElement(probe, "freejoint")
    ET.SubElement(probe, "geom", name="probe-sphere", type="sphere", size=str(PROBE_RADIUS_M),
                  mass="1", friction="0 0 0", contype="2", conaffinity="1")
    model = mujoco.MjModel.from_xml_string(ET.tostring(xml, encoding="unicode"))
    model.hfield_data[:] = (world.heights / model.hfield_size[0, 2]).ravel()
    data = mujoco.MjData(model)
    mujoco.mj_forward(model, data)
    return model, data


def verify_support(world, xy, ground_z, name):
    model, data = make_probe(world, (*xy, ground_z + 0.5), [world.ledge, world.rock_step])
    for _ in range(600):
        mujoco.mj_step(model, data)
    force = np.zeros(6)
    normal = 0.0
    for index, contact in enumerate(data.contact[:data.ncon]):
        if model.geom(name).id in (contact.geom1, contact.geom2):
            mujoco.mj_contactForce(model, data, index, force)
            normal += float(force[0])
    bottom = float(data.qpos[2]) - PROBE_RADIUS_M
    sampled_top = world.terrain_z(*data.qpos[:2]) if name == "terrain" else ground_z
    drift = math.dist(data.qpos[:2], xy)
    if abs(bottom - sampled_top) > 0.002 or drift > 0.35 or not 9.7 < normal < 9.9:
        raise ValueError(f"Contact fixture did not settle at {name}: {bottom:.6f} m, {normal:.3f} N")
    return {"geometry": name, "point": xy, "probe_contact_z_m": bottom,
            "local_surface_z_m": sampled_top, "probe_drift_m": drift,
            "normal_force_N": normal, "simulated_seconds": data.time}


def verify_native_boxes(world):
    """Confirm the regular Phantom solver compiles the same two renderer inputs."""
    phantom = PhantomAircraft(world, variant="phantom-a10d", engines_running=False)
    mujoco.mj_forward(phantom.model, phantom.data)
    result = {}
    for obstacle in [world.ledge, world.rock_step]:
        geometry = phantom.model.geom(obstacle["id"])
        origin = np.array([*obstacle["center"][:2], LEDGE_TOP_M + 40.0])
        if obstacle["id"] == ROCK_STEP_ID:
            origin[1] = LEDGE_XY[1] + LEDGE_HALF_M + 0.4
        hit = np.zeros(1, dtype=np.int32)
        distance = mujoco.mj_ray(phantom.model, phantom.data, origin, np.array([0.0, 0.0, -1.0]),
                                 None, True, -1, hit)
        if (not np.allclose(geometry.pos, obstacle["center"], rtol=0.0, atol=1e-9)
                or not np.allclose(geometry.size, obstacle["half"], rtol=0.0, atol=1e-9)
                or geometry.id != hit[0] or abs(origin[2] - distance - LEDGE_TOP_M) > 1e-8):
            raise ValueError(f"Native scenery differs from the shared input for {obstacle['id']}")
        result[obstacle["id"]] = {"center": geometry.pos.tolist(), "half": geometry.size.tolist(),
                                  "ray_top_m": origin[2] - distance}
    return result


def verify_local_access(world):
    x, y = LEDGE_XY
    step_near = y + LEDGE_HALF_M
    step_far = world.rock_step["center"][1] + world.rock_step["half"][1]
    edges = (x - ROCK_STEP_WIDTH_M / 2.0, x + ROCK_STEP_WIDTH_M / 2.0)
    if (world.rock_step["center"][1] - world.rock_step["half"][1] != step_near
            or any(world.terrain_z(px, step_near) >= LEDGE_TOP_M for px in edges)
            or any(world.terrain_z(px, step_far) < LEDGE_TOP_M for px in edges)):
        raise ValueError("Rock step has a gap to the ledge or rock")
    rock_grade = (world.terrain_z(x, step_far + 2.0) - world.terrain_z(x, step_far)) / 2.0

    start_x, start_y = ARRIVAL_XY
    end_y = BENCH_FINISH_XY[1]
    ys = np.linspace(start_y, end_y, 181)
    half_width = BENCH_WIDTH_M / 2.0
    heights = np.array([[world.terrain_z(start_x + offset, station)
                         for offset in (-half_width, 0.0, half_width)] for station in ys])
    if any(world.harbour_overlaps(start_x, station, half_width) for station in ys):
        raise ValueError("Dry bench traverse intersects harbour water")
    nearby = []
    obstacle_gaps = []
    for obstacle in world.obstacles:
        ox, oy, _ = obstacle["center"]
        hx, hy, _ = obstacle["half"]
        crown = 1.29 * float(obstacle.get("crown_radius_m", 0.0))
        dx = max(abs(ox - start_x) - half_width - max(hx, crown), 0.0)
        dy = max(start_y - oy - max(hy, crown), oy - end_y - max(hy, crown), 0.0)
        gap = math.hypot(dx, dy)
        if gap < 8.0:
            obstacle_gaps.append(gap)
            nearby.append(obstacle)
    if not obstacle_gaps or min(obstacle_gaps) <= 0.0:
        raise ValueError("Dry bench traverse overlaps a surveyed obstacle or tree crown")
    model, data = make_probe(world, (start_x, start_y, ARRIVAL_GROUND_M + PROBE_RADIUS_M), nearby)
    max_cross_track = 0.0
    contact_steps = 0
    north_integral = 0.0
    for step in range(11200):
        target_north = min(4.0, float(end_y - data.qpos[1]) * 2.0)
        speed_error = target_north - data.qvel[1]
        north_integral = min(2.0, max(-2.0, north_integral + speed_error * model.opt.timestep))
        # Drive only in the horizontal plane. All height and contact forces are solved.
        data.xfrc_applied[1, :2] = [20.0 * (start_x - data.qpos[0]) - 8.0 * data.qvel[0],
                                    5.0 * speed_error + 4.0 * north_integral]
        mujoco.mj_step(model, data)
        max_cross_track = max(max_cross_track, abs(data.qpos[0] - start_x))
        for contact in data.contact[:data.ncon]:
            if model.geom("terrain").id not in (contact.geom1, contact.geom2):
                raise ValueError("The dry bench contact fixture struck an obstacle")
        contact_steps += data.ncon > 0
        if abs(end_y - data.qpos[1]) < 0.04 and abs(data.qvel[1]) < 0.15:
            break
    if abs(data.qpos[1] - end_y) >= 0.04 or max_cross_track >= 0.4 or contact_steps < 0.97 * (step + 1):
        raise ValueError(f"Dry bench fixture end {data.qpos[:3]}, lateral error {max_cross_track:.3f} m, "
                         f"contact fraction {contact_steps / (step + 1):.3f}")
    return {"rock_step_at_grade": rock_grade,
            "dry_bench_fixture": "1 kg, 0.12 m radius MuJoCo rolling contact probe",
            "dry_bench_length_m": end_y - start_y,
            "dry_bench_cross_track_m": max_cross_track,
            "dry_bench_sampled_longitudinal_grade": float(np.max(np.abs(np.diff(heights[:, 1])))) / 0.5,
            "dry_bench_sampled_cross_grade": float(np.max(np.abs(heights[:, 2] - heights[:, 0]))) / BENCH_WIDTH_M,
            "dry_bench_nearest_crown_margin_m": min(obstacle_gaps),
            "dry_bench_simulated_seconds": data.time,
            "dry_bench_probe_contact_fraction": contact_steps / (step + 1),
            "dry_bench_probe_end": data.qpos[:3].tolist()}


def verify():
    base = make_world(BASE_WORLD)
    baseline_hash = world_fingerprint(base)
    if baseline_hash != BASE_FINGERPRINT:
        raise ValueError(f"The exact Windows source world is required, got {baseline_hash}")
    stage = make_world(STAGE_KEY)
    stage_hash = world_fingerprint(stage)
    if stage_hash != STAGE_FINGERPRINT:
        raise ValueError(f"The stage has a different fingerprint: {stage_hash}")
    if (not np.array_equal(base.heights, stage.heights) or base.obstacles != stage.obstacles[:-2]
            or base.harbour != stage.harbour or base.water != stage.water
            or any(stage.vaderland[key] != value for key, value in base.vaderland.items() if key != "places")
            or stage.vaderland["places"][:-3] != base.vaderland["places"]):
        raise ValueError("The stage changed baseline terrain, scenery or water")
    ledge_low, ledge_high = ledge_terrain_extents(stage)
    launch = stage.validate(MapPoint(*LEDGE_XY), "departure")
    finish = stage.validate(MapPoint(*ARRIVAL_XY), "arrival")
    if ledge_high >= LEDGE_TOP_M or not launch.valid or launch.terrain_z_m != LEDGE_TOP_M:
        raise ValueError(f"Launch ledge did not pass the source support check: {launch.reason}")
    if not finish.valid or abs(finish.terrain_z_m - ARRIVAL_GROUND_M) > 1e-9:
        raise ValueError(f"Dry finish did not pass the source support check: {finish.reason}")
    legs = [measure_leg(stage, start, end, width)
            for start, end, width in zip(AIRBORNE_ROUTE[:-1], AIRBORNE_ROUTE[1:], LEG_WIDTHS_M, strict=True)]
    minimum = min(value for leg in legs for value in (
        leg["terrain_clearance_m"], *(item["clearance_m"] for item in leg["intersected_obstacle_footprints"])))
    if minimum < MIN_CLEARANCE_M:
        raise ValueError(f"The surveyed airborne profile did not clear the world: {minimum:.2f} m")
    receipt = dict(stage.vaderland["cirque_stage"])
    receipt.update(
        stage_key=stage.environment_key, stage_version=stage.version,
        stage_world_sha256=stage_hash, source_world_unchanged=True,
        ledge_source_terrain_range_m=[ledge_low, ledge_high], ledge_validator=asdict(launch),
        dry_finish_validator=asdict(finish), ledge_to_finish_relief_m=LEDGE_TOP_M - finish.terrain_z_m,
        surveyed_corridor_minimum_clearance_m=minimum, surveyed_corridor_legs=legs,
        standard_phantom_solver_geometry=verify_native_boxes(stage),
        native_contact=[verify_support(stage, LEDGE_XY, LEDGE_TOP_M, LEDGE_ID),
                        verify_support(stage, (LEDGE_XY[0], LEDGE_XY[1] + LEDGE_HALF_M + 0.4),
                                       LEDGE_TOP_M, ROCK_STEP_ID),
                        verify_support(stage, ARRIVAL_XY, ARRIVAL_GROUND_M, "terrain")],
        local_access_verification=verify_local_access(stage),
    )
    return stage, receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output_directory", type=Path)
    parser.add_argument("--export-world", action="store_true",
                        help="Write a separately keyed world snapshot for an offline renderer fixture")
    args = parser.parse_args()
    stage, receipt = verify()
    args.output_directory.mkdir(parents=True, exist_ok=True)
    output = args.output_directory / "northwest-cirque-world-verification.json"
    output.write_text(json.dumps(receipt, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    if args.export_world:
        snapshot = stage.public()
        snapshot["displayed_world_sha256"] = receipt["stage_world_sha256"]
        output_world = args.output_directory / "cirque-stage-world.json"
        output_world.write_text(json.dumps(snapshot, separators=(",", ":"), allow_nan=False) + "\n",
                                encoding="utf-8")
    print(output)


if __name__ == "__main__":
    main()
