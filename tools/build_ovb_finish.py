"""Build the six Meridian finish meshes from the registered OVB R0.2 bodies.

Run with Python and NumPy. Each node uses its original ENU pivot and stays
independently detachable. All dimensions below are metres. No physics files
are written. Edit the profiles or the per-family tooling, then rebuild.
"""
import hashlib
import json
import math
from pathlib import Path
import struct

import numpy as np

ROOT = Path(__file__).resolve().parents[1] / "assets"
OVB = ROOT / "vtx_ovb"
OUT = ROOT / "vtx_cargo_finish"
SPEC = json.loads((OVB / "vtx_asset_specs_r02.json").read_bytes())
MANIFEST = json.loads((OVB / "manifest.json").read_bytes())
X, Y, Z = np.eye(3)
ZERO = np.zeros(3)
BOTH = (-1, 1)
# sRGB finish chips. glTF factors take linear values.
CHIPS = {
    "gunmetal": ("424d5a", .82, .32),
    "edge": ("929da5", .76, .28),
    "black": ("19222b", .38, .56),
    "rubber": ("10151b", .02, .72),
    "ivory": ("e7e5cf", .13, .45),
    "caution": ("ffb331", .35, .36),
    "coil": ("b77538", .73, .31),
    "contact": ("bec8d3", .86, .23),
    "C01": ("cd8731", .28, .36),
    "C02": ("718196", .71, .33),
    "C03": ("3183a1", .37, .33),
    "C04": ("4a937f", .39, .37),
    "C05": ("bb503b", .33, .39),
    "C06": ("c4822a", .32, .38),
}


def corners(w, h, cut):
    a, b = w / 2, h / 2
    t = min(cut, .85 * min(a, b))
    return [(-a+t, -b), (a-t, -b), (a, -b+t), (a, b-t),
            (a-t, b), (-a+t, b), (-a, b-t), (-a, -b+t)]


def circle(r, n=24):
    return [(math.cos(i*math.tau/n)*r, math.sin(i*math.tau/n)*r) for i in range(n)]


class Face:
    """Right-handed tool coordinate system, z pointing out of the panel."""
    def __init__(self, part, origin=ZERO, u=X, v=Y):
        self.part = part
        self.o = np.array(origin)
        self.u, self.v, self.z = u, v, np.cross(u, v)

    def polygon(self, mat, points):
        verts = np.array(points)
        normal = np.cross(verts[1]-verts[0], verts[2]-verts[0])
        norm = np.linalg.norm(normal)
        if norm < 1e-12:
            raise ValueError((mat, points))
        stream, indices = self.part.setdefault(mat, ([], []))
        start = len(stream)
        for p in verts:
            stream.append((*p, *(normal/norm)))
        for i in range(2, len(verts)):
            indices.extend([start, start+i-1, start+i])

    def loft(self, levels, caps=True):
        # Ordered cross-sections can return down into a counterbore.
        prev = None
        for mat, profile, z in levels:
            ring = [self.o + x*self.u + y*self.v + z*self.z for x, y in profile]
            if prev is None and caps:
                self.polygon(mat, ring[::-1])
            if prev is not None:
                for i in range(len(ring)):
                    self.polygon(mat, [prev[i-1], prev[i], ring[i], ring[i-1]])
            prev = ring
        if caps:
            self.polygon(mat, ring)

    def tile(self, mat, x, y, w, h, bottom, top, cut=.002, bevel=0., angle=0.):
        cs, sn = math.cos(angle), math.sin(angle)

        def loop(d):
            return [(x+a*cs-b*sn, y+a*sn+b*cs) for a, b in corners(w-2*d, h-2*d, cut)]
        bevel = min(bevel, (top-bottom)*.45, min(w, h)*.2)
        stack = [(mat, loop(0), bottom)]
        if bevel:
            stack.append((mat, loop(0), top-bevel))
        stack.append((mat, loop(bevel), top))
        self.loft(stack)

    def turn(self, x, y, levels, n=24):
        self.loft([(mat, [(x+i, y+j) for i, j in circle(r, n)], z)
                   for mat, r, z in levels])

    def stud(self, x, y, z, r):
        self.turn(x, y, [("black", r, z), ("black", r, z+r*.13),
                         ("edge", r*.75, z+r*.16), ("edge", r*.75, z+r*.36),
                         ("contact", r*.61, z+r*.45), ("edge", r*.35, z+r*.45),
                         ("black", r*.32, z+r*.25)], 6)

    def stencil(self, text, x, y, h, z):
        # Condensed industrial code. Segment gaps are actual stencil bridges.
        strokes = {"C":"afed", "0":"abcdef", "1":"bc", "2":"abged",
                   "3":"abgcd", "4":"fgbc", "5":"afgcd", "6":"afgcde"}
        layout = [(.26, .94), (.47, .72), (.47, .26), (.26, .04),
                  (.05, .26), (.05, .72), (.26, .49)]
        for char in text:
            for name in strokes[char]:
                u, v = layout[ord(name)-97]
                w, height = (.36, .11) if name in 'adg' else (.11, .33)
                self.tile("ivory", x+u*h, y+v*h, w*h, height*h, z-.0002, z, h*.025)
            x += h*.68


def plate(f):
    # Preserve the original 160 mm square contact and 1.2 mm witness relief.
    f.tile("gunmetal", 0, 0, .16, .16, -.006, .004, .009, .0015)
    f.tile("contact", 0, 0, .153, .153, .003, .006, .008, .0007)
    f.turn(0, 0, [("gunmetal", .059, .0059), ("gunmetal", .059, .0063),
                  ("edge", .055, .0065), ("contact", .051, .0065),
                  ("gunmetal", .049, .0063), ("gunmetal", .047, .0063),
                  ("contact", .046, .0066)], 32)
    for i in BOTH:
        for j in BOTH:
            f.stud(i*.062, j*.062, .00594, .0028)
            f.tile("caution", i*.033, j*.070, .029, .005, .0059, .0072, .001)


def shell(f, code, w, h, t, kind):
    # A folded outer lip, shadow channel, inner step and recessed backing.
    m = min(w, h)
    rim = min(m*.085, .028)
    top = t*.5
    depth = .54*t
    z = top - depth
    q = m*.075
    f.loft([(mat, corners(w-2*d, h-2*d, cut*q), level) for mat, d, cut, level in [
        ("black", .001, 1, -top), ("gunmetal", 0, 1, top-t*.28),
        ("edge", .0018, 1, top-.001), ("gunmetal", rim*.68, .83, top-.001),
        ("black", rim*.86, .75, z+.001), (code, rim, .65, z)]])
    for i in BOTH:
        for j in BOTH:
            f.stud(i*(w*.5-q*1.35), j*(h*.5-rim*.34), top-.00101, min(.0021, rim*.22))
    if kind == "lid":
        # Continuous bearing below the magnet, slotted latches outboard.
        f.tile("black", 0, 0, min(w*.82, .194), min(.194, h*.84), z-.001, top-.001, .01, .002)
        f.tile("edge", 0, 0, min(w*.76, .178), min(.178, h*.81), z, top, .01, .001)
        for i in BOTH:
            if w > .33:
                f.tile("gunmetal", i*w*.353, 0, w*.105, h*.74, z-.001, top-.00035, .009, .003)
                for j in BOTH:
                    f.tile("rubber", i*w*.353, j*h*.19, w*.057, h*.195, top-.001, top, .006)
        return
    if kind == "base":
        for i in BOTH:
            f.tile("rubber", i*w*.28, 0, w*.15, h*.72, z-.001, top, .008, .002)
        return
    if code == "C02":
        for i in range(4):
            f.tile("gunmetal", (i-1.5)*w*.13, 0, w*.079, h*.64, z-.001, top-.002, .004, .002)
        for i in BOTH:
            f.tile("caution", i*w*.34, 0, .007, h*.55, z-.0001, z+.00035, .001)
        return
    # Embossed transverse corrugation, replaceable latch shoes, riveted ID plate.
    if kind == "rail":
        # Diagonal webs stiffen the recessed beam skin.
        for i in BOTH:
            for j in BOTH:
                f.tile("gunmetal", i*w*.22+j*w*.075, 0, w*.035, h*.855,
                       z-.0004, top-.001, .005, .002, i*j*.63)
    else:
        count = 4 if code == "C06" else 2
        for i in range(count):
            x = (i-(count-1)/2)*(.48*w/count)
            f.tile(code, x, -.064*h, min(.042, .26*w/count), h*.56, z-.002,
                   z+.58*depth, .009, .004)
    for i in BOTH:
        u = i*w*.328
        f.tile("black", u, 0, w*.096, h*.836, z-.0004, top-.0038, .005, .0015)
        f.tile("gunmetal", u, 0, w*.076, h*.76, z, top-.002, .006, .0018)
        f.tile("edge", u, h*.19, w*.082, h*.192, top-.0021, top-.0003, .004, .001)
        f.tile("black", u, h*.188, w*.053, h*.065, top-.0006, top, .001)
        f.tile("caution", u, -h*.26, w*.056, h*.084, top-.0021, top-.0016, .001)
    pad = min(.204*h, .11*w)
    f.tile("black", 0, h*.12, pad*2.55, pad*1.5, z-.0001, top-.0015, pad*.18, .001)
    f.stencil(code, -pad*.94, h*.12-pad*.49, pad, top-.0011)
    if code in ("C01", "C06"):
        for i in BOTH:
            f.tile("edge", i*w*.155, -h*.278, w*.084, h*.038, z-.0001, z+.66*depth, .002, .001)

def pump(part, name):
    """Split pressure jacket, impeller boss, isolator skids and tie rods."""
    if name.startswith("endcap"):
        f = Face(part, ZERO, Y if name.endswith("R") else -Y, Z)
        f.turn(0, 0, [("gunmetal", .128, -.024), ("C03", .149, -.016),
                      ("C03", .149, -.001), ("edge", .143, .003),
                      ("gunmetal", .117, .003), ("black", .108, -.004),
                      ("C03", .097, .006), ("C03", .065, .011),
                      ("edge", .06, .019), ("gunmetal", .053, .019),
                      ("black", .05, .005)], 32)
        radius = .036 if name.endswith("L") else .024
        f.turn(0, 0, [("edge", radius, .004), ("edge", radius, .021),
                      ("contact", radius-.004, .024), ("black", radius-.01, .024),
                      ("gunmetal", radius-.012, .017)], 12)
        for i in range(12):
            a = i*math.pi/6
            f.stud(.129*math.cos(a), .129*math.sin(a), .003, .0085)
    elif name.startswith("casing"):
        # Each quarter stays on its own breakaway joint, never bridge a seam.
        axis = {"F": Y, "B": -Y, "T": Z, "D": -Z}[name[-1]]
        f = Face(part, -.138*axis, Y, Z)
        a = math.atan2(axis[2], axis[1])
        arc = np.linspace(a-.775, a+.775, 13)
        for x0, x1, r, chip in [(-.27, .27, .139, "C03"),
                                 (-.263, -.23, .149, "gunmetal"),
                                 (.23, .263, .149, "gunmetal"),
                                 (-.218, -.207, .146, "edge"),
                                 (.207, .218, .146, "edge"),
                                 (-.082, .082, .146, "C03")]:
            # Individually capped segments avoid fan triangulation across voids.
            for a0, a1 in zip(arc, arc[1:]):
                def sector(radius, ang):
                    return (radius*math.cos(ang), radius*math.sin(ang))
                quad = [sector(.12 if r == .139 else .1385, a0), sector(r, a0),
                        sector(r, a1), sector(.12 if r == .139 else .1385, a1)]
                f.loft([(chip, quad, x0), (chip, quad, x1)])
        for k in BOTH:
            for i in range(-2, 3):
                angle = a+i*.257
                ray = Y*math.cos(angle)+Z*math.sin(angle)
                rib = Face(part, .138*(ray-axis), X, np.cross(ray, X))
                rib.tile("C03", k*.144, 0, .115, .013, -.003, .012, .004, .002)
        if name[-1] in "FB":
            cap = Face(part, ZERO, X if name[-1] == "B" else -X, Z)
            cap.tile("black", 0, 0, .14, .081, -.006, .016, .009, .003)
            cap.stencil("C03", -.044, -.023, .046, .0164)
    elif name.startswith("skid"):
        f = Face(part)
        f.tile("black", 0, 0, .16, .38, -.03, -.012, .016, .003)
        f.tile("C03", 0, 0, .124, .355, -.013, .026, .02, .006)
        f.tile("gunmetal", 0, 0, .098, .22, .025, .056, .01, .004)
        for i in BOTH:
            f.stud(0, .152*i, .026, .014)
    elif name == "saddle":
        f = Face(part)
        f.tile("C03", 0, 0, .18, .18, -.042, .02, .022, .008)
        f.tile("gunmetal", 0, 0, .174, .174, .018, .028, .01, .002)
    else:
        return False
    return True


def build_part(code, body):
    name = body["id"][4:]
    part = {}
    if body["role"] == "plate":
        plate(Face(part))
    elif code == "C03" and pump(part, name):
        pass
    elif name.startswith(("panel_", "armor_", "flange_", "skin_")) or name in (
            "base_bot", "base_toe", "base_F", "base_B", "base_endR", "up_top", "up_L", "up_R"):
        w, d, h = body["geoms"][0]["dims"]
        if name.endswith(("top", "toe")) or name.startswith("flange_T"):
            f = Face(part)
            if name == "base_toe" or (code == "C04" and not name.endswith("_C")):
                f.tile(code, 0, 0, w, d, -h/2, h/2-.005, .012, .004)
                for i in range(-4, 5):
                    f.tile("gunmetal", w*.098*i, 0, .022, d*.92, h/2-.006, h/2, .006, .001)
            else:
                shell(f, code, w, d, h, "lid")
        elif name.endswith("bot") or name.startswith("flange_B"):
            shell(Face(part, ZERO, X, -Y), code, w, d, h, "base")
        elif name.startswith("skin_") or name.endswith(("_F", "_B")):
            front = "_F" in name
            shell(Face(part, ZERO, -X if front else X, Z), code, w, h, d,
                  "rail" if code == "C04" else "side")
        else:
            shell(Face(part, ZERO, -Y if name.endswith("_L") else Y, Z), code, d, h, w, "side")
    else:
        for g in body["geoms"]:
            origin = np.array(g["offset"])
            w, d, h = g["dims"]
            if g["type"] == "strut":
                axis = np.array(g["dir"])
                axis /= np.linalg.norm(axis)
                f = Face(part, origin, np.cross(Y, axis), Y)
                f.tile("edge", 0, 0, w, d, -h/2, h/2, w*.25, .001)
            elif code == "C03":
                r = min(d, h)*.5
                Face(part, origin, Y, Z).turn(0, 0, [("edge", r, -w/2), ("gunmetal", r, w/2)], 16)
            else:
                color = "coil" if g["mat"] == "mat_int_core" else "gunmetal"
                Face(part, origin).tile(color, 0, 0, w, d, -h/2, h/2, .005, .002)
    return part


def build(cargo, source):
    code = cargo["code"]
    binary = bytearray()
    gltf = {"asset": {"version": "2.0", "generator": "VTX / R02 cargo tooling"},
            "scene": 0, "scenes": [{"nodes": list(range(len(cargo["parts"])))}],
            "nodes": [], "meshes": [], "materials": [], "accessors": [], "bufferViews": []}
    palette = {}
    points = []
    triangles = 0

    def add(values, kind, ty, target, bounds=False):
        while len(binary) % 4:
            binary.append(0)
        raw = values.tobytes()
        view = {"buffer": 0, "byteOffset": len(binary), "byteLength": len(raw), "target": target}
        acc = {"bufferView": len(gltf["bufferViews"]), "componentType": ty,
               "count": len(values), "type": kind}
        if bounds:
            acc.update(min=values.min(axis=0).tolist(), max=values.max(axis=0).tolist())
        binary.extend(raw)
        gltf["bufferViews"].append(view)
        gltf["accessors"].append(acc)
        return len(gltf["accessors"])-1

    for body in cargo["parts"]:
        x, y, z = body["pos"]
        node = {"name": body["id"], "mesh": len(gltf["meshes"]), "translation": [x, z, -y],
                "extras": {"mass_kg": body["mass_kg"], "role": body["role"]}}
        primitives = []
        for chip, (verts, inds) in build_part(code, body).items():
            if chip not in palette:
                palette[chip] = len(palette)
                color, metallic, roughness = CHIPS[chip]
                rgb = [(v/255)**2.2 for v in bytes.fromhex(color)]
                gltf["materials"].append({"name": "VTX_"+chip, "pbrMetallicRoughness": {
                    "baseColorFactor": rgb+[1.], "metallicFactor": metallic,
                    "roughnessFactor": roughness}})
            arr = np.array(verts, dtype="<f4")
            points.append(arr[:, :3]+body["pos"])
            arr = arr[:, [0, 2, 1, 3, 5, 4]]
            arr[:, [2, 5]] *= -1
            assert len(arr) < 65536 and np.isfinite(arr).all()
            primitives.append({"attributes": {
                "POSITION": add(arr[:, :3], "VEC3", 5126, 34962, True),
                "NORMAL": add(arr[:, 3:], "VEC3", 5126, 34962)},
                "material": palette[chip], "indices": add(np.array(inds, dtype="<u2"), "SCALAR", 5123, 34963)})
            triangles += len(inds)//3
        gltf["nodes"].append(node)
        gltf["meshes"].append({"name": body["id"], "primitives": primitives})
    pts = np.concatenate(points)
    for end, value in (("min", pts.min(axis=0)), ("max", pts.max(axis=0))):
        err = np.max(np.abs(value-source["bounds_enu_m"][end]))
        assert err < .00001, (code, end, value, err)
    while len(binary) % 4:
        binary.append(0)
    gltf["buffers"] = [{"byteLength": len(binary)}]
    meta = json.dumps(gltf, separators=(",", ":")).encode()
    meta += b" "*(-len(meta) % 4)
    payload = (struct.pack("<4sIII4s", b"glTF", 2, 28+len(meta)+len(binary), len(meta), b"JSON") +
               meta + struct.pack("<I4s", len(binary), b"BIN\0") + binary)
    (OUT / (code+".glb")).write_bytes(payload)
    print(code, len(gltf["nodes"]), triangles, len(payload), hashlib.sha256(payload).hexdigest())


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    entries = {a["id"]: a for a in MANIFEST["assets"]}
    for model in SPEC["cargo_assets"]:
        build(model, entries[model["code"]])
