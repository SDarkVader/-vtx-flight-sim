"""Bake the Road renderer's Meridian Market footways from the reviewed 33.1 survey.

Requires Shapely 2.1.2 for editing the presentation only. Canonical terrain,
route, obstacle and lot data are read from the stock environment and never edited.
"""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

from shapely import constrained_delaunay_triangles, get_parts, normalize, union_all
from shapely.geometry import LineString, Point, Polygon, box

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src"))
from vtx.world import make_world, world_fingerprint


RENDERER = ROOT / "public/vtx-env/vaderland"
CANONICAL = "vaderland-33"
PLAYGROUNDS = "vaderland-33-playgrounds"
WORLD_PINS = {
    CANONICAL: "3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed",
    PLAYGROUNDS: "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c",
}
FORMER_GRID = re.compile(r"(North street|Terrace) \d+$")
MIN_AREA = 1e-7
ROUNDTRIP_AREA_M2 = .02


def load_streets():
    routes = []
    fingerprints = {}
    for filename, export in (("meridian-street-plan.js", "MERIDIAN_STREET_PLAN"),
                             ("meridian-crescent-routes.js", "MERIDIAN_CRESCENT_ROUTES")):
        source = (RENDERER / filename).read_bytes()
        fingerprints[filename] = hashlib.sha256(source).hexdigest()
        parsed, _ = json.JSONDecoder().raw_decode(source.decode("utf-8").split(f"export const {export} = ", 1)[1])
        routes.extend(parsed)
    return routes, fingerprints


def corridor(route, line):
    return line.buffer(route["width_m"] / 2, quad_segs=5,
                       join_style="mitre" if route.get("mitre") else "round")


def frontage(lot, half_width, reach):
    return Polygon([
        [door + distance * forward + offset * across
         for door, forward, across in zip(lot["door"], lot["front"], lot["axis"])]
        for distance, offset in ((-.35, -half_width), (reach, -half_width),
                                 (reach, half_width), (-.35, half_width))
    ])


def protected_market_access(quarter):
    protection = []
    for lot in quarter["lots"]:
        width = lot["width"] / 2
        protection.append(frontage(lot, width, 3.6))
        protection.append(frontage(lot, min(width, 5), 6.6))
    for walker in quarter["people"]:
        path = [[coordinate + sign * offset for coordinate, offset in zip(walker["center"], walker["a"])]
                for sign in (-1, 1)]
        protection.append(LineString(path).buffer(Point(walker["b"]).distance(Point(0, 0)) + .65,
                                                quad_segs=4))
    protection.extend(Point(stall["xy"]).buffer(4, quad_segs=5) for stall in quarter["stalls"])
    protection.extend(Point(table).buffer(1.85, quad_segs=5) for table in quarter["cafe_tables"])
    return union_all(protection)


def split_pavement(world):
    quarter = world.vaderland["quarter"]
    district = box(*quarter["bounds_m"])
    near = district.buffer(140)
    retired, active = [], []
    replacement, street_hashes = load_streets()
    for route in [*world.vaderland["routes"], *replacement]:
        line = LineString(route["points"])
        if line.intersects(near):
            target = retired if FORMER_GRID.fullmatch(route["name"]) else active
            target.append(corridor(route, line))
    # The original market survey extended each carriageway by 8.5 m. Allow for
    # its millimetre quantization and preserve the same margin at active roads.
    active_buffer = union_all(active).buffer(8.6, quad_segs=5)
    retired_buffer = union_all(retired).buffer(8.55, quad_segs=5)
    market_access = protected_market_access(quarter)
    subtraction = retired_buffer.difference(union_all([active_buffer, market_access]))

    kept = []
    clipped = []
    points = []
    point_ids = {}
    source = [Polygon(triangle) for triangle in quarter["paving"]]
    original = union_all(source)
    decoded = []
    removed_count = 0
    clipped_count = 0
    degenerate_count = 0
    for index, triangle in enumerate(source):
        if triangle.area < MIN_AREA:
            degenerate_count += 1
            continue
        surviving = triangle.difference(subtraction)
        if surviving.area < MIN_AREA:
            removed_count += 1
            continue
        if triangle.area - surviving.area < MIN_AREA:
            kept.append(index)
            decoded.append(triangle)
            continue
        clipped_count += 1
        # Preserve unchanged vertices and triangulation. Retriangulate only
        # intersected original triangles so the existing drape stays identical.
        for part in get_parts(constrained_delaunay_triangles(normalize(surviving))):
            corners = tuple((round(x, 6), round(y, 6)) for x, y in list(part.exterior.coords)[:3])
            face = Polygon(corners)
            if face.area < MIN_AREA:
                continue
            ids = []
            for corner in corners:
                if corner not in point_ids:
                    point_ids[corner] = len(points)
                    points.append(corner)
                ids.append(point_ids[corner])
            clipped.append(ids)
            decoded.append(face)

    result = union_all(decoded)
    ideal = original.difference(subtraction)
    active_area = original.intersection(active_buffer)
    access_area = original.intersection(market_access)
    errors = {
        "roundtrip_m2": result.symmetric_difference(ideal).area,
        "active_envelope_lost_m2": active_area.difference(result).area,
        "authored_access_lost_m2": access_area.difference(result).area,
    }
    if any(error > ROUNDTRIP_AREA_M2 for error in errors.values()):
        raise ValueError(f"Meridian paving no longer preserves its original access and active roads: {errors}")
    north6 = next(route for route in world.vaderland["routes"] if route["name"] == "North street 6")
    north6_focus = corridor(north6, LineString(north6["points"])).buffer(8.60).intersection(box(-1000, 3240, -700, 3345))
    report = {
        "street_source_sha256": street_hashes,
        "source_triangles": len(source),
        "unchanged_triangles": len(kept),
        "removed_original_triangles": removed_count,
        "clipped_original_triangles": clipped_count,
        "degenerate_original_triangles": degenerate_count,
        "new_clipped_triangles": len(clipped),
        "new_clipped_points": len(points),
        "total_lots": len(quarter["lots"]),
        "lots_on_retired_alignments": sum(bool(FORMER_GRID.fullmatch(lot["street"])) for lot in quarter["lots"]),
        "pedestrian_routes": len(quarter["people"]),
        "market_stalls": len(quarter["stalls"]),
        "cafe_tables": len(quarter["cafe_tables"]),
        "original_area_m2": original.area,
        "retained_area_m2": result.area,
        "removed_area_m2": original.difference(result).area,
        "protected_active_envelope_m2": active_area.area,
        "protected_authored_access_m2": access_area.area,
        "north6_original_m2": original.intersection(north6_focus).area,
        "north6_retained_m2": result.intersection(north6_focus).area,
        **errors,
    }
    return (kept, points, clipped), report


def source_text(survey):
    def packed(name, values):
        lines = ["  " + ",".join(json.dumps(value, separators=(",", ":")) for value in values[at:at + 12])
                 for at in range(0, len(values), 12)]
        return f"  {name}: [\n" + ",\n".join(lines) + "\n  ],\n"

    kept, points, clipped = survey
    fingerprints = json.dumps(WORLD_PINS, indent=2)
    return ("// Generated by tools/vaderland/market_footways.py from the stock 33.1 survey.\n"
            f"export const MARKET_FOOTWAY_WORLD_PINS = {fingerprints};\n\n"
            "export const MARKET_FOOTWAY_SURVEY = {\n"
            + packed("retained", kept) + packed("points", points) + packed("clipped", clipped) + "};\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify the checked-in presentation export.")
    args = parser.parse_args()
    worlds = {key: make_world(key) for key in WORLD_PINS}
    for key, world in worlds.items():
        if world_fingerprint(world) != WORLD_PINS[key]:
            raise ValueError(f"Review the changed input fingerprint for {key} before baking.")
    if worlds[CANONICAL].vaderland["quarter"] != worlds[PLAYGROUNDS].vaderland["quarter"]:
        raise ValueError("The two layouts have different Meridian Market inputs.")
    survey, report = split_pavement(worlds[CANONICAL])
    path = RENDERER / "market-footway-survey.js"
    expected = source_text(survey)
    if args.check:
        if path.read_text(encoding="utf-8") != expected:
            raise ValueError(f"{path} is out of date.")
    else:
        path.write_text(expected, encoding="utf-8", newline="\n")
    print(json.dumps({**report, "export_bytes": len(expected.encode("utf-8"))}, indent=2))


if __name__ == "__main__":
    main()
