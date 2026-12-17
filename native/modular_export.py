"""Partition Godot's verified export without re-importing or renaming resources."""
from collections import defaultdict
from hashlib import md5, sha256
from pathlib import Path
from struct import Struct, pack, unpack_from
import json

HEADER = Struct("<4sIIIIIQQ")
ENTRY = Struct("<QQ16sI")


def contents(blob):
    magic, version, major, minor, patch, flags, base, index = HEADER.unpack_from(blob)
    if (magic, version, major, minor, patch, flags) != (b"GDPC", 4, 4, 7, 2, 2):
        raise ValueError("Unexpected Godot PCK format")
    count, = unpack_from("<I", blob, index)
    pos = index + 4
    result = {}
    for _ in range(count):
        length, = unpack_from("<I", blob, pos)
        pos += 4
        name = blob[pos:pos + length].rstrip(b"\0").decode()
        pos += length
        offset, size, checksum, flags = ENTRY.unpack_from(blob, pos)
        pos += ENTRY.size
        data = blob[base + offset:base + offset + size]
        if name in result or flags or len(data) != size or md5(data).digest() != checksum:
            raise ValueError("Invalid exported resource " + name)
        result[name] = data
    return blob[:base], result


def packed(header, files):
    body = bytearray(header)
    table = bytearray(pack("<I", len(files)))
    for name, payload in sorted(files.items()):
        raw = name.encode()
        raw += b"\0" * (-len(raw) % 4)
        table += pack("<I", len(raw)) + raw
        table += ENTRY.pack(len(body)-len(header), len(payload), md5(payload).digest(), 0)
        body += payload
        body += b"\0" * (-len(body) % 32)
    body[32:40] = pack("<Q", len(body))
    return body + table


def pack_name(path):
    if path.startswith(("radio/", "audio/")):
        return "audio"
    if path.startswith("flight/") or "phantom-a10b-visual.glb-" in path:
        return "vehicles"
    if path.startswith(("world/", "shaders/")) or (
            path.startswith(".godot/imported/") and "vtx_loading_boot" not in path):
        return "environment"
    return "interface"


def split(directory):
    main = directory / "VTX Native Flight.pck"
    header, files = contents(main.read_bytes())
    groups = defaultdict(dict)
    for name, data in files.items():
        groups[pack_name(name)][name] = data
    if set(groups) != {"audio", "environment", "vehicles", "interface"}:
        raise ValueError("Incomplete Godot components")
    for key, group in groups.items():
        target = main if key == "interface" else directory / f"{key}.pck"
        target.write_bytes(packed(header, group))
        if contents(target.read_bytes())[1] != group:
            raise ValueError("PCK split lost resources")


def component(path):
    if path.startswith(("devtools/", "game/tools/vtx_pilot")):
        return "developer-tools"
    if path == "audio.pck" or path.lower().endswith((".ogg", ".wav", ".mp3", ".flac")):
        return "audio"
    if path == "vehicles.pck" or path.startswith("game/vehicle_packages/"):
        return "vehicles"
    if path.startswith(("game/public/assets/", "game/inputs/", "game/evidence/")):
        if any(x in path.lower() for x in ("phantom", "airframe", "harpie", "ricochet", "r6", "argon")):
            return "vehicles"
    if path == "environment.pck" or path.startswith(("game/assets/", "game/public/assets/",
            "game/station_contacts", "game/ovb_sites", "game/scenarios", "game/meridian_")):
        return "environment"
    if path.startswith(("runtime/", "game/src/", "game/")):
        return "physics"
    if path == "VTX Native Flight.pck":
        return "interface"
    return "engine"


def inventory(files):
    groups = defaultdict(dict)
    for name, digest in files.items():
        groups[component(name)][name] = digest
    deps = {"interface": ["engine", "vehicles", "environment", "audio"], "physics": ["vehicles", "environment"],
            "developer-tools": ["physics", "interface"], "vehicles": ["engine"],
            "environment": ["engine"], "audio": ["engine"], "engine": []}
    if set(groups) != set(deps):
        raise ValueError("Expected all seven R10 component groups")
    versions = {k: sha256(json.dumps(v, sort_keys=True).encode()).hexdigest() for k,v in groups.items()}
    return {k: {"version": versions[k], "requires": {dep: versions[dep] for dep in deps[k]},
                "files": sorted(v)} for k,v in groups.items()}
