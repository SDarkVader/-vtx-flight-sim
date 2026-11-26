"""Extract the original Civic Aviator into render-only, ground-relative material batches."""

import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "inputs" / "vaderland" / "civic-13.json"
OUTPUT = ROOT / "public" / "vtx-env" / "vaderland" / "meridian-aviator-geometry.js"


def render_module():
    civic = json.loads(SOURCE.read_text(encoding="utf-8"))
    parts = [row for row in civic["solids"] if row.get("motion", {}).get("name") == "aviator"]
    origin = civic["civic"]["statue"]["center"].copy()
    origin[2] = min(part["center"][2] + vertex[2] for part in parts for vertex in part["vertices"])
    batches = {}
    for part in parts:
        positions, indices = batches.setdefault(part["skin"], ([], []))
        base = len(positions) // 3
        for vertex in part["vertices"]:
            positions.extend(round(center + offset - anchor, 6)
                             for center, offset, anchor in zip(part["center"], vertex, origin))
        indices.extend(base + corner for face in part["faces"] for corner in face)
    output = ["// Original Civic Aviator from inputs/vaderland/civic-13.json.",
              "// Regenerate with scripts/extract_meridian_aviator.py.", "export default {"]
    for finish, (positions, indices) in batches.items():
        data = json.dumps({"positions": positions, "indices": indices}, separators=(",", ":"))
        output.append(f"  {json.dumps(finish)}: {data},")
    return "\n".join([*output, "};", ""])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    options = parser.parse_args()
    data = render_module()
    if options.check:
        if OUTPUT.read_text(encoding="utf-8") != data:
            raise SystemExit("The local Aviator geometry is out of date.")
    else:
        OUTPUT.write_text(data, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
