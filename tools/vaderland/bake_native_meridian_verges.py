"""Repaint the Native Meridian terrain from the current surveyed road edges."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import struct
import zlib

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
PUBLIC = ROOT / "public/vtx-env/vaderland"
SOURCE = PUBLIC / "civic-meridian.png"
OUTPUT = ROOT / "native/world/surface_textures/civic-meridian.png"
BOUNDS = (-3600, 500, 3300, 6200)
RETIRE = re.compile(r"^(North street|Terrace) \d+$")
CANONICAL = "3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed"
TRIAL = "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c"


def read_plan(filename):
    source = (PUBLIC / filename).read_text(encoding="utf-8")
    return json.loads(source.split(" = ", maxsplit=1)[1].strip().removesuffix(";"))


def read_source():
    data = SOURCE.read_bytes()
    offset = 8
    zdata = []
    while offset < len(data):
        size, key = struct.unpack_from(">I4s", data, offset)
        block = data[offset + 8:offset + 8 + size]
        if key == b"IHDR":
            width, height, bits, color, _, _, interlace = struct.unpack(">IIBBBBB", block)
            if (bits, color, interlace) != (8, 2, 0):
                raise ValueError("Unsupported source texture format")
        elif key == b"IDAT":
            zdata.append(block)
        offset += size + 12
    rows = np.frombuffer(zlib.decompress(b"".join(zdata)), dtype=np.uint8).reshape(height, width * 3 + 1)
    if np.any(rows[:, 0]):
        raise ValueError("Expected the original unfiltered survey export")
    return rows[:, 1:].reshape(height, width, 3)[::-1].copy()


def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))


def write_bytes(image):
    height, width = image.shape[:2]
    raw = b"".join(b"\0" + row.tobytes() for row in image[::-1])
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def repaint(world):
    if world.get("displayed_world_sha256") not in (CANONICAL, TRIAL):
        raise ValueError("Expected the exact reviewed Vaderland world survey")
    image = read_source()
    half = float(world["half_m"])
    n = image.shape[0]
    axis = np.linspace(-half, half, n)
    step = axis[1] - axis[0]
    verge = np.zeros((n, n), dtype=float)
    xmin, ymin, xmax, ymax = BOUNDS
    base = [route for route in world["vaderland"]["routes"] if not RETIRE.fullmatch(route["name"])]
    routes = base + read_plan("meridian-street-plan.js") + read_plan("meridian-crescent-routes.js")
    for route in routes:
        if "deck_z_m" in route or route["kind"] in ("track", "indoor", "tunnel", "vertical-loop"):
            continue
        radius = route["width_m"] * 0.5
        reach = radius + 9
        for a, b in zip(route["points"], route["points"][1:]):
            lo = np.minimum(a, b) - reach
            hi = np.maximum(a, b) + reach
            if hi[0] < xmin or lo[0] > xmax or hi[1] < ymin or lo[1] > ymax:
                continue
            i, j = np.clip(np.floor((lo + half) / step).astype(int), 0, n - 1)
            k, l = np.clip(np.ceil((hi + half) / step).astype(int), 0, n - 1)
            sx, sy = axis[i:k + 1][None, :] - a[0], axis[j:l + 1][:, None] - a[1]
            dx, dy = b[0] - a[0], b[1] - a[1]
            square = dx * dx + dy * dy
            if square == 0:
                continue
            t = np.clip((sx * dx + sy * dy) / square, 0, 1)
            distance = np.hypot(sx - dx * t, sy - dy * t)
            lip = np.clip((radius + 9 - distance) / 9, 0, 1)
            patch = verge[j:l + 1, i:k + 1]
            np.maximum(patch, lip * lip * (3 - 2 * lip) * 0.53, out=patch)

    east = axis[None, :]
    north = axis[:, None]
    margin = np.minimum(np.minimum(east - xmin, xmax - east), np.minimum(north - ymin, ymax - north))
    weight = np.clip(margin / 40, 0, 1)
    original = image[:, :, 0].astype(float)
    # The authored raster guarantees road halo <= 0.75 and lot bases == 0.86.
    # Keep the original lot foundations and its untouched separate path channel.
    paint = np.maximum(np.where(original > 191, original, 0), verge * 255)
    image[:, :, 0] = np.rint(original * (1 - weight) + paint * weight).astype(np.uint8)
    return write_bytes(image)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("worlds", type=Path, nargs="+")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    payloads = [repaint(json.loads(path.read_text(encoding="utf-8"))) for path in args.worlds]
    if any(blob != payloads[0] for blob in payloads):
        raise ValueError("The two city coverage rasters differ")
    payload = payloads[0]
    if args.check:
        if OUTPUT.read_bytes() != payload:
            raise ValueError("Native civic terrain is out of date")
    else:
        OUTPUT.write_bytes(payload)
    print(hashlib.sha256(payload).hexdigest())


if __name__ == "__main__":
    main()
