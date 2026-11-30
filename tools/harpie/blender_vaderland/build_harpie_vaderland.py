"""Headless Blender 5.2 sculptural builder for the Vaderland-enhanced Harpie asset.

Follows blender-creation/SKILL.md & mujoco_asset_standards.md:
- Canonical right-handed SI MuJoCo frame (+X anterior/chest, +Y left, +Z up).
- Root body `harpie_vaderland` at pos=(0,0,0), quat=(1,0,0,0), boots/skids flush at z=0.000 m,
  helmet crown at z=1.850 m, wingspan 3.60 m (y in [-1.80, +1.80] m), exact 113.000 kg mass ledger.
- Pure MJZ-ready output meshes in `scratch/harpie_vaderland/meshes/`.
- Companion `.blend` and Vaderland/Godot `.glb` exported in `scratch/harpie_vaderland_build/`.
"""

from __future__ import annotations

import json
import math
import os
import sys

sys.dont_write_bytecode = True

PLUGIN_SCRIPTS = r"C:\Users\steve\.gemini\config\plugins\robotics\skills\blender-creation\scripts"
if PLUGIN_SCRIPTS not in sys.path:
    sys.path.insert(0, PLUGIN_SCRIPTS)

import bmesh
import bpy
import mathutils
from mathutils import Euler, Matrix, Quaternion, Vector

import blender_mesh_utils as bmu

WORKTREE = os.environ.get("HARPIE_WORKTREE", os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..")))
ASSET_DIR = os.environ.get("HARPIE_ASSET_DIR", os.path.join(WORKTREE, "scratch", "harpie_vaderland"))
BUILD_DIR = os.environ.get("HARPIE_BUILD_DIR", os.path.join(WORKTREE, "scratch", "harpie_vaderland_build"))
MESH_DIR = os.path.join(ASSET_DIR, "meshes")
TEX_DIR = os.path.join(ASSET_DIR, "textures")
os.makedirs(MESH_DIR, exist_ok=True)
os.makedirs(TEX_DIR, exist_ok=True)
os.makedirs(BUILD_DIR, exist_ok=True)

# ---------------------------------------------------------------------------
# Named Parameter Block P (verified against components.py & anthropometry.py)
# ---------------------------------------------------------------------------
P = dict(
    # Overall stature & wing specs (harpie_zipline_concept_config)
    suited_height_m=1.850,
    wing_span_m=3.600,
    wing_half_span_m=1.800,
    wing_area_m2=1.900,
    wing_root_chord_m=0.920,
    wing_tip_chord_m=2.0 * 1.900 / 3.600 - 0.920,  # 0.135556 m
    wing_le_sweep_deg=37.0,
    wing_root_le_z_m=1.600,
    wing_dorsal_x_m=-0.220,
    elevon_y_in_frac=0.52,   # 0.936 m
    elevon_y_out_frac=0.98,  # 1.764 m
    elevon_chord_frac=0.22,
    elevon_max_deg=25.0,
    winglet_height_m=0.215,
    winglet_cant_deg=18.0,
    # Twin dorsal micro-turbojet pods (concept_dorsal_booster)
    pod_x_m=-0.210,
    pod_y_m=0.240,
    pod_z_m=0.800,
    pod_diam_m=0.170,
    pod_len_m=0.340,
    nozzle_len_m=0.115,
    nozzle_neutral_pitch_deg=-26.5,  # about -Y_B -> tilts exhaust dorsally (-X) clear of legs
    tvc_pitch_limit_deg=35.0,
    tvc_yaw_limit_deg=15.0,
    # Dorsal spine & fuel cell
    fuel_x_m=-0.160,
    fuel_z_m=1.040,
    hook_x_m=-0.190,
    hook_z0_m=1.490,
    hook_z1_m=1.615,
    # Landing skid / boot stance
    skid_x_min_m=-0.215,
    skid_x_max_m=0.205,
    skid_half_w_in_m=0.068,
    skid_half_w_out_m=0.098,
    skid_sole_h_m=0.032,
)

# Exact 14-segment Harpy-01 rest joint centers (canonical MuJoCo frame)
JOINTS = {
    "pelvis": Vector((0.015597, 0.000000, 0.961060)),
    "spine_02": Vector((0.014885, 0.000000, 1.084013)),
    "spine_03": Vector((0.027005, -0.000010, 1.184606)),
    "neck_01": Vector((0.007140, -0.000001, 1.519152)),
    "head": Vector((0.017369, 0.000000, 1.636158)),
    "upperarm_l": Vector((0.015685, 0.181298, 1.450043)),
    "lowerarm_l": Vector((0.014202, 0.338412, 1.260042)),
    "hand_l": Vector((0.189719, 0.466141, 1.147674)),
    "thigh_l": Vector((0.013229, 0.120377, 0.935117)),
    "calf_l": Vector((0.034682, 0.171334, 0.483444)),
    "foot_l": Vector((-0.000983, 0.237300, 0.077769)),
    "upperarm_r": Vector((0.015685, -0.181298, 1.450043)),
    "lowerarm_r": Vector((0.014202, -0.338412, 1.260042)),
    "hand_r": Vector((0.189719, -0.466141, 1.147674)),
    "thigh_r": Vector((0.013229, -0.120377, 0.935117)),
    "calf_r": Vector((0.034682, -0.171334, 0.483444)),
    "foot_r": Vector((-0.000983, -0.237300, 0.077769)),
}

# Wing math helpers
HALF_SPAN = P["wing_half_span_m"]
C_ROOT = P["wing_root_chord_m"]
C_TIP = P["wing_tip_chord_m"]
TAN_LE = math.tan(math.radians(P["wing_le_sweep_deg"]))
TAN_HINGE = TAN_LE - (1.0 - P["elevon_chord_frac"]) * (C_ROOT - C_TIP) / HALF_SPAN
SWEEP_HINGE_RAD = math.atan(TAN_HINGE)


def wing_chord(y_abs: float) -> float:
    return C_ROOT + (y_abs / HALF_SPAN) * (C_TIP - C_ROOT)


def wing_z_le(y_abs: float) -> float:
    return P["wing_root_le_z_m"] - y_abs * TAN_LE


def mh60_section(s: float) -> tuple[float, float]:
    """Analytical MH 60 reflex airfoil upper (dorsal, -X) and lower (ventral, +X) offsets per unit chord.

    Returns (dx_upper_negX, dx_lower_posX) where dx_upper <= 0 (dorsal suction side)
    and dx_lower >= 0 (ventral pressure side).
    """
    s = max(0.0, min(1.0, s))
    # Thickness half-distribution (10.1% max t/c around s=0.29, finite TE 0.006 for watertightness)
    t_c = 0.105
    yt = 5.0 * t_c * (
        0.2969 * math.sqrt(max(s, 1e-9))
        - 0.1260 * s
        - 0.3516 * (s ** 2)
        + 0.2843 * (s ** 3)
        - 0.0950 * (s ** 4)
    )
    # Reflex camber line (bulges toward -X in front, reflexes slightly toward +X near TE)
    yc = 0.022 * math.sin(math.pi * (s ** 0.78)) - 0.011 * (s ** 2.6) * (1.0 - 0.35 * s)
    # Upper suction surface is toward -X, lower pressure surface toward +X
    x_upper = -(yc + yt)
    x_lower = -(yc - yt)
    return x_upper, x_lower


def mh60_ring_2d(
    chord: float,
    s_start: float = 0.0,
    s_end: float = 1.0,
    n_side: int = 12,
    min_thick: float = 0.006,
    thick_scale: float = 1.0,
    dorsal_offset: float = 0.0,
) -> list[tuple[float, float]]:
    """Returns closed CCW 2D airfoil ring of (x_offset, z_offset_from_le) points."""
    # Cosine spacing for crisp leading edge
    ts = [0.5 * (1.0 - math.cos(math.pi * i / n_side)) for i in range(n_side + 1)]
    ss = [s_start + t * (s_end - s_start) for t in ts]

    upper_pts: list[tuple[float, float]] = []
    lower_pts: list[tuple[float, float]] = []
    for s in ss:
        xu, xl = mh60_section(s)
        mid = 0.5 * (xu + xl) * chord
        half_t = max(0.5 * (xl - xu) * chord * thick_scale, 0.5 * min_thick)
        x_u = mid - half_t + dorsal_offset
        x_l = mid + half_t + dorsal_offset
        z_off = -s * chord
        upper_pts.append((x_u, z_off))
        lower_pts.append((x_l, z_off))

    # Build closed loop: LE -> upper (dorsal -X) -> TE -> lower (ventral +X) -> back to LE
    ring: list[tuple[float, float]] = []
    if s_start <= 1e-4:
        # Single nose point at LE
        nose_x = 0.5 * (upper_pts[0][0] + lower_pts[0][0])
        ring.append((nose_x, upper_pts[0][1]))
        ring.extend(upper_pts[1:])
        ring.extend(reversed(lower_pts[1:]))
    else:
        ring.extend(upper_pts)
        ring.extend(reversed(lower_pts))
    return ring


# ---------------------------------------------------------------------------
# BMesh Sculpting Helpers
# ---------------------------------------------------------------------------
def new_mesh_obj(name: str, bm: bmesh.types.BMesh, smooth: bool = True) -> bpy.types.Object:
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    if smooth:
        for p in mesh.polygons:
            p.use_smooth = True
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def loft_rings_bm(
    bm: bmesh.types.BMesh,
    rings: list[list[Vector]],
    cap_start: bool = True,
    cap_end: bool = True,
    cap_start_dome: Vector | None = None,
    cap_end_dome: Vector | None = None,
) -> list[bmesh.types.BMFace]:
    """Lofts closed loops of equal vertex count into a watertight solid in `bm`."""
    n_rings = len(rings)
    n_pts = len(rings[0])
    v_rings = [[bm.verts.new(pt) for pt in ring] for ring in rings]
    faces = []
    for r in range(n_rings - 1):
        r0 = v_rings[r]
        r1 = v_rings[r + 1]
        for i in range(n_pts):
            j = (i + 1) % n_pts
            try:
                faces.append(bm.faces.new((r0[i], r0[j], r1[j], r1[i])))
            except ValueError:
                pass
    if cap_start:
        if cap_start_dome is not None:
            vc = bm.verts.new(cap_start_dome)
            r0 = v_rings[0]
            for i in range(n_pts):
                j = (i + 1) % n_pts
                try:
                    faces.append(bm.faces.new((vc, r0[j], r0[i])))
                except ValueError:
                    pass
        else:
            try:
                faces.append(bm.faces.new(list(reversed(v_rings[0]))))
            except ValueError:
                pass
    if cap_end:
        if cap_end_dome is not None:
            vc = bm.verts.new(cap_end_dome)
            rn = v_rings[-1]
            for i in range(n_pts):
                j = (i + 1) % n_pts
                try:
                    faces.append(bm.faces.new((vc, rn[i], rn[j])))
                except ValueError:
                    pass
        else:
            try:
                faces.append(bm.faces.new(v_rings[-1]))
            except ValueError:
                pass
    return faces


def add_chamfered_box_bm(
    bm: bmesh.types.BMesh,
    center: Vector,
    half_extents: Vector,
    rot: Matrix | None = None,
    bevel_m: float = 0.008,
    segments: int = 2,
) -> None:
    tmp = bmesh.new()
    bmesh.ops.create_cube(tmp, size=2.0)
    for v in tmp.verts:
        v.co.x *= half_extents.x
        v.co.y *= half_extents.y
        v.co.z *= half_extents.z
    if bevel_m > 1e-4:
        max_b = 0.42 * min(half_extents.x, half_extents.y, half_extents.z)
        b = min(bevel_m, max_b)
        bmesh.ops.bevel(
            tmp,
            geom=tmp.edges[:],
            offset=b,
            segments=segments,
            affect="EDGES",
            clamp_overlap=True,
        )
    xf = Matrix.Translation(center) @ (rot.to_4x4() if rot is not None else Matrix.Identity(4))
    bmesh.ops.transform(tmp, matrix=xf, verts=tmp.verts[:])
    # Merge into bm
    mesh_tmp = bpy.data.meshes.new("_tmp_box")
    tmp.to_mesh(mesh_tmp)
    tmp.free()
    bm.from_mesh(mesh_tmp)
    bpy.data.meshes.remove(mesh_tmp)


def add_sculpted_limb_bm(
    bm: bmesh.types.BMesh,
    p0: Vector,
    p1: Vector,
    profile_specs: list[tuple[float, float, float, float, float]],
    n_sides: int = 20,
    cap0_ext: float = 0.015,
    cap1_ext: float = 0.015,
) -> None:
    """Lofts an anatomically contoured limb from p0 to p1.

    `profile_specs`: list of `(t, rx, ry, x_shift, y_shift)` where `t in [0, 1]`,
    local +X is forward-ish (aligned with world +X projected perpendicular to axis),
    local +Y is lateral.
    """
    axis = p1 - p0
    length = axis.length
    z_dir = axis.normalized()
    # Choose reference X orthogonal to z_dir
    ref_x = Vector((1.0, 0.0, 0.0))
    if abs(z_dir.dot(ref_x)) > 0.92:
        ref_x = Vector((0.0, 0.0, 1.0))
    y_dir = z_dir.cross(ref_x).normalized()
    x_dir = y_dir.cross(z_dir).normalized()

    rings: list[list[Vector]] = []
    for t, rx, ry, sx, sy in profile_specs:
        c = p0 + axis * t + x_dir * sx + y_dir * sy
        ring = []
        for k in range(n_sides):
            ang = math.tau * k / n_sides
            # Subtle super-ellipse organic shaping
            ca, sa = math.cos(ang), math.sin(ang)
            pt = c + x_dir * (rx * ca) + y_dir * (ry * sa)
            ring.append(pt)
        rings.append(ring)

    c0 = p0 + axis * profile_specs[0][0] + x_dir * profile_specs[0][3] + y_dir * profile_specs[0][4] - z_dir * cap0_ext
    c1 = p0 + axis * profile_specs[-1][0] + x_dir * profile_specs[-1][3] + y_dir * profile_specs[-1][4] + z_dir * cap1_ext
    loft_rings_bm(bm, rings, cap_start=True, cap_end=True, cap_start_dome=c0, cap_end_dome=c1)


def add_cylinder_bm(
    bm: bmesh.types.BMesh,
    p0: Vector,
    p1: Vector,
    r0: float,
    r1: float | None = None,
    n_sides: int = 20,
    cap_start: bool = True,
    cap_end: bool = True,
) -> None:
    if r1 is None:
        r1 = r0
    axis = p1 - p0
    z_dir = axis.normalized()
    ref = Vector((1.0, 0.0, 0.0)) if abs(z_dir.x) < 0.9 else Vector((0.0, 1.0, 0.0))
    y_dir = z_dir.cross(ref).normalized()
    x_dir = y_dir.cross(z_dir).normalized()
    rings = []
    for c, r in ((p0, r0), (p1, r1)):
        rings.append([
            c + x_dir * (r * math.cos(math.tau * k / n_sides)) + y_dir * (r * math.sin(math.tau * k / n_sides))
            for k in range(n_sides)
        ])
    loft_rings_bm(bm, rings, cap_start=cap_start, cap_end=cap_end)


def join_objects(objs: list[bpy.types.Object], name: str) -> bpy.types.Object:
    """Joins mesh objects into a single watertight mesh with clean normals."""
    bm = bmesh.new()
    for o in objs:
        tmp_mesh = o.data.copy()
        tmp_mesh.transform(o.matrix_world)
        bm.from_mesh(tmp_mesh)
        bpy.data.meshes.remove(tmp_mesh)
        bpy.data.objects.remove(o, do_unlink=True)
    return new_mesh_obj(name, bm, smooth=True)


# ---------------------------------------------------------------------------
# Sculpted Part Builders (all authored in canonical world coordinates)
# ---------------------------------------------------------------------------
def build_torso_parts() -> dict[str, bpy.types.Object]:
    """Builds root-body torso suit, chest carapace, harness, dorsal pack, chute, hook, beacon."""
    parts: dict[str, bpy.types.Object] = {}

    # 1. Sculpted anatomical flight-suit torso + pelvis + ribbed neck collar
    bm_suit = bmesh.new()
    # Cross-section specs: (z, rx_front, rx_back, ry, x_center, chest_flatten)
    torso_levels = [
        (0.845, 0.092, 0.095, 0.135, 0.010),  # crotch/pelvis base
        (0.895, 0.120, 0.125, 0.168, 0.012),  # lower hip
        (0.955, 0.126, 0.128, 0.174, 0.014),  # hip belt line
        (1.035, 0.118, 0.116, 0.156, 0.016),  # waist taper
        (1.125, 0.128, 0.122, 0.162, 0.018),  # lower ribcage
        (1.235, 0.146, 0.132, 0.184, 0.020),  # mid chest / lats
        (1.345, 0.152, 0.136, 0.206, 0.018),  # upper pectorals
        (1.430, 0.132, 0.126, 0.205, 0.014),  # shoulder line
        (1.485, 0.096, 0.098, 0.140, 0.010),  # trapezius / collarbone
        (1.525, 0.068, 0.072, 0.072, 0.008),  # neck collar base
        (1.555, 0.064, 0.068, 0.068, 0.008),  # ribbed neck gaiter rim
    ]
    n_seg = 28
    rings = []
    for z, rxf, rxb, ry, xc in torso_levels:
        ring = []
        for k in range(n_seg):
            ang = math.tau * k / n_seg
            ca, sa = math.cos(ang), math.sin(ang)
            rx = rxf if ca >= 0.0 else rxb
            # Subtle super-ellipse chest broadness
            sx = math.copysign(abs(ca) ** 0.88, ca)
            sy = math.copysign(abs(sa) ** 0.86, sa)
            # Subtle sternum valley on upper chest
            if 1.20 <= z <= 1.40 and ca > 0.7:
                sx *= 0.96 + 0.04 * (abs(sa) ** 0.7)
            ring.append(Vector((xc + rx * sx, ry * sy, z)))
        rings.append(ring)
    loft_rings_bm(
        bm_suit,
        rings,
        cap_start=True,
        cap_end=True,
        cap_start_dome=Vector((0.010, 0.0, 0.822)),
        cap_end_dome=Vector((0.008, 0.0, 1.568)),
    )
    parts["torso_suit_vis"] = new_mesh_obj("torso_suit_vis", bm_suit)

    # 2. Carbon armor: chest carapace, collarbone yoke, hip belt plates, dorsal T1100G spine pack & chute canister
    bm_carb = bmesh.new()

    # Contoured chest carapace (wrapped multi-facet armor plate across +X chest)
    chest_z = [1.14, 1.22, 1.32, 1.42, 1.47]
    chest_half_y = [0.105, 0.145, 0.165, 0.155, 0.115]
    chest_thick = [0.022, 0.026, 0.028, 0.024, 0.018]
    chest_x = [0.155, 0.168, 0.178, 0.162, 0.125]
    # Build solid curved slab by lofting outer+inner loops
    n_arc = 10
    c_rings = []
    for z, hy, th, xc in zip(chest_z, chest_half_y, chest_thick, chest_x):
        pts_out = []
        pts_in = []
        for i in range(n_arc + 1):
            u = -1.0 + 2.0 * i / n_arc  # -1..+1
            y = u * hy
            curve_drop = 0.045 * (u * u)
            # Subtle beveled chamfer on center sternum ridge
            ridge = 0.009 * (1.0 - min(abs(u) * 2.2, 1.0))
            pts_out.append(Vector((xc - curve_drop + ridge, y, z)))
            pts_in.append(Vector((xc - curve_drop - th, y * 0.94, z)))
        c_rings.append(pts_out + list(reversed(pts_in)))
    loft_rings_bm(bm_carb, c_rings, cap_start=True, cap_end=True)

    # Collarbone yoke arches connecting chest carapace to dorsal spine pack
    for sign in (1.0, -1.0):
        yoke_pts = [
            Vector((0.115, sign * 0.105, 1.460)),
            Vector((0.055, sign * 0.132, 1.505)),
            Vector((-0.030, sign * 0.142, 1.512)),
            Vector((-0.115, sign * 0.145, 1.485)),
            Vector((-0.165, sign * 0.145, 1.430)),
        ]
        for i in range(len(yoke_pts) - 1):
            add_cylinder_bm(bm_carb, yoke_pts[i], yoke_pts[i + 1], 0.022, 0.022, n_sides=12)

    # Sculpted tactical pelvic / hip load-transfer belt
    belt_rings = []
    for z, scale in ((0.915, 0.96), (0.935, 1.02), (0.975, 1.02), (0.992, 0.96)):
        ring = []
        for k in range(24):
            ang = math.tau * k / 24
            ca, sa = math.cos(ang), math.sin(ang)
            rx = (0.140 if ca >= 0 else 0.145) * scale
            ry = 0.188 * scale
            ring.append(Vector((0.014 + rx * math.copysign(abs(ca) ** 0.85, ca), ry * math.copysign(abs(sa) ** 0.85, sa), z)))
        belt_rings.append(ring)
    loft_rings_bm(bm_carb, belt_rings, cap_start=True, cap_end=True)

    # Streamlined T1100G Carbon Dorsal Spine Pack (blended chamfered aerospace fuselage)
    pack_levels = [
        # (z, x_front, x_back, y_half, y_back_half)
        (0.840, -0.080, -0.255, 0.155, 0.115),
        (0.920, -0.070, -0.285, 0.195, 0.155),
        (1.060, -0.065, -0.295, 0.215, 0.175),
        (1.240, -0.065, -0.298, 0.212, 0.172),
        (1.400, -0.072, -0.282, 0.195, 0.150),
        (1.485, -0.085, -0.250, 0.165, 0.118),
        (1.530, -0.105, -0.215, 0.120, 0.080),
    ]
    pack_rings = []
    for z, xf, xb, yh, ybh in pack_levels:
        xm = 0.5 * (xf + xb)
        ring = [
            Vector((xf, -yh * 0.78, z)),
            Vector((xm + 0.02, -yh, z)),
            Vector((xb + 0.03, -ybh, z)),
            Vector((xb, -ybh * 0.65, z)),
            Vector((xb - 0.008, 0.0, z)),
            Vector((xb, ybh * 0.65, z)),
            Vector((xb + 0.03, ybh, z)),
            Vector((xm + 0.02, yh, z)),
            Vector((xf, yh * 0.78, z)),
            Vector((xf + 0.015, 0.0, z)),
        ]
        pack_rings.append(ring)
    loft_rings_bm(
        bm_carb,
        pack_rings,
        cap_start=True,
        cap_end=True,
        cap_start_dome=Vector((-0.170, 0.0, 0.815)),
        cap_end_dome=Vector((-0.160, 0.0, 1.548)),
    )

    # Ballistic recovery parachute canister on rear of dorsal pack
    add_chamfered_box_bm(
        bm_carb,
        Vector((-0.296, 0.0, 1.245)),
        Vector((0.028, 0.125, 0.125)),
        bevel_m=0.014,
        segments=2,
    )

    # Wing-root structural carry-through saddle cheeks
    for sign in (1.0, -1.0):
        add_chamfered_box_bm(
            bm_carb,
            Vector((-0.220, sign * 0.215, 1.22)),
            Vector((0.055, 0.028, 0.24)),
            bevel_m=0.010,
        )

    parts["torso_carbon_vis"] = new_mesh_obj("torso_carbon_vis", bm_carb)

    # 3. Dorsal aero upper spine fairing cowl (Vaderland IM7 silver-white composite)
    bm_cowl = bmesh.new()
    cowl_levels = [
        (1.06, -0.285, -0.322, 0.095),
        (1.18, -0.288, -0.336, 0.105),
        (1.36, -0.278, -0.328, 0.098),
        (1.48, -0.245, -0.295, 0.078),
        (1.545, -0.200, -0.235, 0.048),
    ]
    cowl_rings = []
    for z, xf, xb, yh in cowl_levels:
        cowl_rings.append([
            Vector((xf, -yh, z)),
            Vector((xb + 0.012, -yh * 0.72, z)),
            Vector((xb, 0.0, z)),
            Vector((xb + 0.012, yh * 0.72, z)),
            Vector((xf, yh, z)),
        ])
    loft_rings_bm(bm_cowl, cowl_rings, cap_start=True, cap_end=True)
    parts["torso_cowl_vis"] = new_mesh_obj("torso_cowl_vis", bm_cowl)

    # 4. Aerospace Amber Harness Straps, Chute Pull-Tab & Dorsal Accent Trim
    bm_amb = bmesh.new()
    # Chest cross-harness bar & 4-point shoulder/lap straps
    add_chamfered_box_bm(bm_amb, Vector((0.184, 0.0, 1.185)), Vector((0.012, 0.135, 0.022)), bevel_m=0.005)
    for sign in (1.0, -1.0):
        # Upper diagonal harness strap
        add_cylinder_bm(bm_amb, Vector((0.172, sign * 0.055, 1.20)), Vector((0.145, sign * 0.115, 1.45)), 0.013, 0.013, n_sides=10)
        # Lower diagonal strap to hip belt
        add_cylinder_bm(bm_amb, Vector((0.168, sign * 0.055, 1.16)), Vector((0.135, sign * 0.135, 0.96)), 0.013, 0.013, n_sides=10)
    # Ballistic chute pull-handle & dorsal fairing accent plate
    add_chamfered_box_bm(bm_amb, Vector((-0.328, 0.0, 1.155)), Vector((0.010, 0.075, 0.016)), bevel_m=0.004)
    add_chamfered_box_bm(bm_amb, Vector((-0.335, 0.0, 1.310)), Vector((0.008, 0.088, 0.018)), bevel_m=0.004)
    # Recovery beacon housing (left/+Y asymmetric!)
    add_chamfered_box_bm(bm_amb, Vector((-0.285, 0.145, 1.415)), Vector((0.020, 0.024, 0.026)), bevel_m=0.006)
    parts["torso_amber_vis"] = new_mesh_obj("torso_amber_vis", bm_amb)

    # 5. Machined Ti-6Al-4V Hardware: Zipline Trolley Hook, Chest Quick-Release Buckle, Pod Pylons
    bm_ti = bmesh.new()
    # Zipline trolley mast + sculpted C-hook latch at z = 1.49..1.62 m
    add_cylinder_bm(bm_ti, Vector((-0.190, 0.0, 1.460)), Vector((-0.190, 0.0, 1.590)), 0.022, 0.018, n_sides=16)
    add_chamfered_box_bm(bm_ti, Vector((-0.190, 0.0, 1.500)), Vector((0.036, 0.044, 0.020)), bevel_m=0.005)
    # Hook head arch
    hook_pts = [
        Vector((-0.190, 0.0, 1.585)),
        Vector((-0.165, 0.0, 1.615)),
        Vector((-0.195, 0.0, 1.628)),
        Vector((-0.228, 0.0, 1.608)),
        Vector((-0.224, 0.0, 1.578)),
    ]
    for i in range(len(hook_pts) - 1):
        add_cylinder_bm(bm_ti, hook_pts[i], hook_pts[i + 1], 0.014, 0.013, n_sides=12)
    # Chest quick-release rotary titanium buckle
    add_cylinder_bm(bm_ti, Vector((0.180, 0.0, 1.185)), Vector((0.204, 0.0, 1.185)), 0.032, 0.028, n_sides=18)
    # Twin dorsal turbojet mounting pylon struts + hip exo anchor brackets
    for sign in (1.0, -1.0):
        add_cylinder_bm(
            bm_ti,
            Vector((-0.170, sign * 0.165, 0.960)),
            Vector((P["pod_x_m"], sign * P["pod_y_m"], P["pod_z_m"] + 0.06)),
            0.020,
            0.018,
            n_sides=14,
        )
        add_cylinder_bm(
            bm_ti,
            Vector((-0.170, sign * 0.165, 0.870)),
            Vector((P["pod_x_m"], sign * P["pod_y_m"], P["pod_z_m"] - 0.04)),
            0.016,
            0.015,
            n_sides=14,
        )
        # Hip clevis yoke on torso side (exo anchor at thigh_l/r height)
        hip_p = JOINTS[f"thigh_{'l' if sign > 0 else 'r'}"]
        add_cylinder_bm(
            bm_ti,
            Vector((-0.11, sign * 0.175, hip_p.z + 0.02)),
            Vector((hip_p.x, sign * (abs(hip_p.y) + 0.105), hip_p.z)),
            0.018,
            0.016,
            n_sides=12,
        )
    parts["torso_metal_vis"] = new_mesh_obj("torso_metal_vis", bm_ti)

    # 6. Vaderland Turquoise Telemetry Strips (chest status bar + dorsal telemetry spine + beacon emitter)
    bm_glow = bmesh.new()
    add_chamfered_box_bm(bm_glow, Vector((0.194, 0.0, 1.325)), Vector((0.006, 0.062, 0.011)), bevel_m=0.002)
    add_chamfered_box_bm(bm_glow, Vector((-0.340, 0.0, 1.245)), Vector((0.006, 0.014, 0.052)), bevel_m=0.002)
    add_chamfered_box_bm(bm_glow, Vector((-0.296, 0.145, 1.438)), Vector((0.012, 0.016, 0.010)), bevel_m=0.003)
    parts["torso_glow_vis"] = new_mesh_obj("torso_glow_vis", bm_glow)

    return parts


def build_fuel_tank_parts() -> dict[str, bpy.types.Object]:
    """Contoured external lower-dorsal fuel bladder fairing at [-0.16, 0.0, 1.04] m (4.000 kg)."""
    bm = bmesh.new()
    # Sits snugly below dorsal pack between the twin turbojets (z in [0.76, 1.06], x in [-0.27, -0.10])
    levels = [
        (0.755, -0.115, -0.230, 0.095),
        (0.810, -0.105, -0.268, 0.128),
        (0.920, -0.100, -0.278, 0.136),
        (1.030, -0.105, -0.270, 0.128),
        (1.090, -0.115, -0.240, 0.100),
    ]
    rings = []
    for z, xf, xb, yh in levels:
        rings.append([
            Vector((xf, -yh * 0.85, z)),
            Vector((0.5 * (xf + xb), -yh, z)),
            Vector((xb + 0.018, -yh * 0.78, z)),
            Vector((xb, 0.0, z)),
            Vector((xb + 0.018, yh * 0.78, z)),
            Vector((0.5 * (xf + xb), yh, z)),
            Vector((xf, yh * 0.85, z)),
        ])
    loft_rings_bm(
        bm,
        rings,
        cap_start=True,
        cap_end=True,
        cap_start_dome=Vector((-0.175, 0.0, 0.735)),
        cap_end_dome=Vector((-0.175, 0.0, 1.105)),
    )
    return {"fuel_tank_vis": new_mesh_obj("fuel_tank_vis", bm)}


def build_helmet_parts() -> dict[str, bpy.types.Object]:
    """Sculpted Vaderland aero flight helmet on head_neck (crown at z=1.850 m)."""
    parts: dict[str, bpy.types.Object] = {}
    neck_p = JOINTS["neck_01"]

    # 1. Outer aero helmet shell (amber) — contoured cranium + chin bar + rear aero ridge
    bm_shell = bmesh.new()
    # Levels from z=1.555 (chin/neck rim) up to z=1.850 (exact suited height!)
    helm_levels = [
        # (z, rxf, rxb, ry, xc, chin_pinch)
        (1.558, 0.108, 0.088, 0.086, 0.012, 0.78),
        (1.595, 0.138, 0.108, 0.106, 0.018, 0.84),
        (1.640, 0.146, 0.122, 0.114, 0.018, 0.90),
        (1.695, 0.142, 0.134, 0.116, 0.015, 0.94),
        (1.750, 0.130, 0.136, 0.112, 0.012, 0.95),
        (1.800, 0.102, 0.116, 0.092, 0.008, 0.96),
        (1.834, 0.062, 0.076, 0.058, 0.004, 0.96),
    ]
    n_seg = 28
    rings = []
    for z, rxf, rxb, ry, xc, pinch in helm_levels:
        ring = []
        for k in range(n_seg):
            ang = math.tau * k / n_seg
            ca, sa = math.cos(ang), math.sin(ang)
            rx = rxf if ca >= 0.0 else rxb
            # Sculpted aerodynamic chin bar taper + rear spoiler crest
            y_val = ry * sa * (pinch if ca > 0.35 else 1.0)
            x_val = xc + rx * ca
            # Subtle rear aero ridge at ang ~ pi
            if ca < -0.75 and 1.66 <= z <= 1.82:
                ridge = 0.022 * ((-ca - 0.75) / 0.25) ** 1.5
                x_val -= ridge
            # Slight visor recess indentation on front face (z in 1.635..1.745, ca > 0.5)
            if 1.640 <= z <= 1.740 and ca > 0.50:
                recess = 0.012 * ((ca - 0.50) / 0.50)
                x_val -= recess
            ring.append(Vector((x_val, y_val, z)))
        rings.append(ring)
    loft_rings_bm(
        bm_shell,
        rings,
        cap_start=True,
        cap_end=True,
        cap_start_dome=Vector((0.012, 0.0, 1.540)),
        cap_end_dome=Vector((0.002, 0.0, P["suited_height_m"])),  # exact z = 1.850 m!
    )
    parts["helmet_shell_vis"] = new_mesh_obj("helmet_shell_vis", bm_shell)

    # 2. Recessed Deep-Sapphire Reflective Visor (proud of recessed shell pocket, zero Z-fight)
    bm_vis = bmesh.new()
    vis_z = [1.642, 1.668, 1.700, 1.730, 1.748]
    vis_rx = [0.146, 0.153, 0.154, 0.146, 0.135]
    vis_ry = [0.106, 0.114, 0.116, 0.111, 0.100]
    vis_rings = []
    n_arc = 14
    for z, rx, ry in zip(vis_z, vis_rx, vis_ry):
        pts_out = []
        pts_in = []
        for i in range(n_arc + 1):
            ang = math.radians(-68.0 + 136.0 * i / n_arc)
            ca, sa = math.cos(ang), math.sin(ang)
            pts_out.append(Vector((0.018 + rx * ca, ry * sa, z)))
            pts_in.append(Vector((0.018 + (rx - 0.012) * ca, (ry - 0.010) * sa, z)))
        vis_rings.append(pts_out + list(reversed(pts_in)))
    loft_rings_bm(bm_vis, vis_rings, cap_start=True, cap_end=True)
    parts["helmet_visor_vis"] = new_mesh_obj("helmet_visor_vis", bm_vis)

    # 3. Carbon Brow Vent, Chin Air Grille & Crown Aero Fin
    bm_hc = bmesh.new()
    # Brow air intake scoop
    add_chamfered_box_bm(bm_hc, Vector((0.128, 0.0, 1.762)), Vector((0.022, 0.052, 0.012)), rot=Euler((0, 0.25, 0)).to_matrix(), bevel_m=0.004)
    # Chin breather grille
    add_chamfered_box_bm(bm_hc, Vector((0.148, 0.0, 1.608)), Vector((0.018, 0.044, 0.016)), rot=Euler((0, -0.22, 0)).to_matrix(), bevel_m=0.004)
    # Crown silver/carbon aero fin crest
    fin_levels = [
        (1.780, 0.055, -0.140, 0.022),
        (1.825, 0.035, -0.132, 0.018),
        (1.849, 0.005, -0.105, 0.010),
    ]
    fin_rings = []
    for z, xf, xb, yh in fin_levels:
        fin_rings.append([
            Vector((xf, -yh * 0.5, z)),
            Vector((0.5 * (xf + xb), -yh, z)),
            Vector((xb, -yh * 0.5, z)),
            Vector((xb, yh * 0.5, z)),
            Vector((0.5 * (xf + xb), yh, z)),
            Vector((xf, yh * 0.5, z)),
        ])
    loft_rings_bm(bm_hc, fin_rings, cap_start=True, cap_end=True)
    # Neck bellows inside head base
    add_cylinder_bm(bm_hc, neck_p + Vector((0, 0, -0.01)), neck_p + Vector((0, 0, 0.048)), 0.058, 0.054, n_sides=18)
    parts["helmet_carbon_vis"] = new_mesh_obj("helmet_carbon_vis", bm_hc)

    # 4. Twin Titanium Side Comms Pods
    bm_hm = bmesh.new()
    for sign in (1.0, -1.0):
        add_cylinder_bm(
            bm_hm,
            Vector((0.008, sign * 0.104, 1.685)),
            Vector((0.008, sign * 0.128, 1.685)),
            0.032,
            0.024,
            n_sides=16,
        )
        # Comms antenna stub on left side
        if sign > 0:
            add_cylinder_bm(
                bm_hm,
                Vector((-0.015, 0.118, 1.695)),
                Vector((-0.052, 0.122, 1.755)),
                0.005,
                0.003,
                n_sides=8,
            )
    parts["helmet_metal_vis"] = new_mesh_obj("helmet_metal_vis", bm_hm)

    return parts


def build_arm_parts(side: str) -> dict[str, bpy.types.Object]:
    """Sculpted upper arm + shoulder pauldron, forearm + wrist controller (L), and tactical gauntlet."""
    sign = 1.0 if side == "l" else -1.0
    p_sh = JOINTS[f"upperarm_{side}"]
    p_el = JOINTS[f"lowerarm_{side}"]
    p_wr = JOINTS[f"hand_{side}"]
    parts: dict[str, bpy.types.Object] = {}

    # --- Upper Arm ---
    bm_ua_suit = bmesh.new()
    add_sculpted_limb_bm(
        bm_ua_suit,
        p_sh,
        p_el,
        [
            (0.00, 0.064, 0.060, 0.00, 0.00),
            (0.22, 0.066, 0.062, 0.004, 0.00),
            (0.55, 0.058, 0.054, 0.003, 0.00),
            (0.85, 0.050, 0.048, 0.00, 0.00),
            (1.00, 0.047, 0.045, 0.00, 0.00),
        ],
        n_sides=20,
        cap0_ext=0.032,
        cap1_ext=0.026,
    )
    parts[f"upper_arm_{side}_suit_vis"] = new_mesh_obj(f"upper_arm_{side}_suit_vis", bm_ua_suit)

    # Molded shoulder pauldron armor (carbon + amber accent strip)
    bm_ua_carb = bmesh.new()
    arm_dir = (p_el - p_sh).normalized()
    out_dir = Vector((0.0, sign, 0.35)).normalized()
    pauld_c = p_sh + arm_dir * 0.055 + out_dir * 0.032
    pauld_rot = arm_dir.to_track_quat("-Z", "Y").to_matrix()
    add_chamfered_box_bm(bm_ua_carb, pauld_c, Vector((0.064, 0.048, 0.072)), rot=pauld_rot, bevel_m=0.022, segments=3)
    parts[f"upper_arm_{side}_carbon_vis"] = new_mesh_obj(f"upper_arm_{side}_carbon_vis", bm_ua_carb)

    bm_ua_amb = bmesh.new()
    add_chamfered_box_bm(
        bm_ua_amb,
        p_sh + arm_dir * 0.042 + out_dir * 0.055,
        Vector((0.030, 0.018, 0.048)),
        rot=pauld_rot,
        bevel_m=0.008,
        segments=2,
    )
    parts[f"upper_arm_{side}_amber_vis"] = new_mesh_obj(f"upper_arm_{side}_amber_vis", bm_ua_amb)

    # --- Forearm ---
    bm_fa_suit = bmesh.new()
    add_sculpted_limb_bm(
        bm_fa_suit,
        p_el,
        p_wr,
        [
            (0.00, 0.048, 0.046, 0.0, 0.0),
            (0.25, 0.050, 0.048, 0.002, 0.0),
            (0.65, 0.042, 0.040, 0.0, 0.0),
            (0.95, 0.038, 0.036, 0.0, 0.0),
        ],
        n_sides=18,
        cap0_ext=0.025,
        cap1_ext=0.016,
    )
    parts[f"forearm_{side}_suit_vis"] = new_mesh_obj(f"forearm_{side}_suit_vis", bm_fa_suit)

    # Molded carbon elbow guard + forearm cuff
    bm_fa_carb = bmesh.new()
    fa_dir = (p_wr - p_el).normalized()
    fa_rot = fa_dir.to_track_quat("X", "Z").to_matrix()
    # Elbow pad on dorsal-lateral side
    add_chamfered_box_bm(bm_fa_carb, p_el + Vector((-0.026, sign * 0.022, -0.012)), Vector((0.040, 0.036, 0.044)), rot=fa_rot, bevel_m=0.014, segments=2)
    # Forearm gauntlet cuff
    add_cylinder_bm(bm_fa_carb, p_el + (p_wr - p_el) * 0.62, p_el + (p_wr - p_el) * 0.96, 0.046, 0.042, n_sides=16)

    # Left forearm asymmetric wrist flight controller!
    if side == "l":
        ctrl_pos = p_el + (p_wr - p_el) * 0.78 + Vector((-0.012, 0.030, 0.022))
        add_chamfered_box_bm(bm_fa_carb, ctrl_pos, Vector((0.048, 0.028, 0.018)), rot=fa_rot, bevel_m=0.006, segments=2)

        bm_glow = bmesh.new()
        add_chamfered_box_bm(bm_glow, ctrl_pos + fa_rot @ Vector((0.0, 0.004, 0.017)), Vector((0.032, 0.018, 0.004)), rot=fa_rot, bevel_m=0.001)
        parts["wrist_controller_glow_vis"] = new_mesh_obj("wrist_controller_glow_vis", bm_glow)

        bm_w_amb = bmesh.new()
        add_chamfered_box_bm(bm_w_amb, ctrl_pos + fa_rot @ Vector((-0.034, 0.0, 0.015)), Vector((0.008, 0.022, 0.006)), rot=fa_rot, bevel_m=0.002)
        parts["wrist_controller_amber_vis"] = new_mesh_obj("wrist_controller_amber_vis", bm_w_amb)

    parts[f"forearm_{side}_carbon_vis"] = new_mesh_obj(f"forearm_{side}_carbon_vis", bm_fa_carb)

    # --- Hand (articulated tactical carbon flight gauntlet) ---
    bm_hand = bmesh.new()
    hand_com = Vector((0.239012, sign * 0.484546, 1.102593))
    h_dir = (hand_com - p_wr).normalized()
    h_rot = h_dir.to_track_quat("X", "Z").to_matrix()
    # Palm + metacarpal shell
    add_chamfered_box_bm(bm_hand, p_wr + h_dir * 0.040, Vector((0.046, 0.038, 0.022)), rot=h_rot, bevel_m=0.010, segments=2)
    # Cupped fingers cluster
    add_chamfered_box_bm(bm_hand, p_wr + h_dir * 0.088 + h_rot @ Vector((0.0, 0.0, -0.014)), Vector((0.034, 0.034, 0.018)), rot=h_rot @ Euler((0, 0.45, 0)).to_matrix(), bevel_m=0.008, segments=2)
    # Thumb
    add_cylinder_bm(bm_hand, p_wr + h_rot @ Vector((0.024, -sign * 0.032, -0.006)), p_wr + h_rot @ Vector((0.068, -sign * 0.044, -0.020)), 0.014, 0.011, n_sides=10)
    parts[f"hand_{side}_carbon_vis"] = new_mesh_obj(f"hand_{side}_carbon_vis", bm_hand)

    return parts


def build_leg_parts(side: str) -> dict[str, bpy.types.Object]:
    """Sculpted thigh + shank + boot/skid with articulated leg-mounted carbon exo struts & titanium clevises."""
    sign = 1.0 if side == "l" else -1.0
    p_hip = JOINTS[f"thigh_{side}"]
    p_kn = JOINTS[f"calf_{side}"]
    p_an = JOINTS[f"foot_{side}"]
    parts: dict[str, bpy.types.Object] = {}

    # --- Thigh ---
    bm_th_suit = bmesh.new()
    add_sculpted_limb_bm(
        bm_th_suit,
        p_hip,
        p_kn,
        [
            (0.00, 0.095, 0.088, 0.0, 0.0),
            (0.22, 0.098, 0.090, 0.006, 0.0),
            (0.55, 0.086, 0.080, 0.004, 0.0),
            (0.85, 0.072, 0.068, 0.002, 0.0),
            (1.00, 0.066, 0.064, 0.0, 0.0),
        ],
        n_sides=22,
        cap0_ext=0.040,
        cap1_ext=0.032,
    )
    parts[f"thigh_{side}_suit_vis"] = new_mesh_obj(f"thigh_{side}_suit_vis", bm_th_suit)

    # Articulated lateral carbon exo thigh strut + molded thigh armor cuff (moves with thigh!)
    bm_th_carb = bmesh.new()
    exo_hip = p_hip + Vector((0.0, sign * 0.105, 0.0))
    exo_kn = p_kn + Vector((0.0, sign * 0.088, 0.0))
    th_exo_dir = (exo_kn - exo_hip).normalized()
    th_exo_rot = th_exo_dir.to_track_quat("-Z", "Y").to_matrix()
    # Sculpted contoured carbon blade strut
    add_chamfered_box_bm(
        bm_th_carb,
        0.5 * (exo_hip + exo_kn),
        Vector((0.028, 0.013, 0.5 * (exo_kn - exo_hip).length - 0.018)),
        rot=th_exo_rot,
        bevel_m=0.006,
        segments=2,
    )
    # Contoured carbon thigh load-transfer cuff
    th_mid = p_hip.lerp(p_kn, 0.45)
    add_cylinder_bm(bm_th_carb, p_hip.lerp(p_kn, 0.36), p_hip.lerp(p_kn, 0.54), 0.092, 0.087, n_sides=20)
    # Lateral strut bridge from thigh cuff to exo blade
    add_chamfered_box_bm(bm_th_carb, th_mid + Vector((0.0, sign * 0.065, 0.0)), Vector((0.032, 0.042, 0.036)), bevel_m=0.007)
    parts[f"thigh_{side}_carbon_vis"] = new_mesh_obj(f"thigh_{side}_carbon_vis", bm_th_carb)

    # Titanium hip & upper-knee clevis bearings on thigh
    bm_th_ti = bmesh.new()
    add_cylinder_bm(bm_th_ti, exo_hip + Vector((0, -sign * 0.022, 0)), exo_hip + Vector((0, sign * 0.024, 0)), 0.032, 0.032, n_sides=18)
    add_cylinder_bm(bm_th_ti, exo_kn + Vector((0, -sign * 0.020, 0)), exo_kn + Vector((0, sign * 0.022, 0)), 0.028, 0.028, n_sides=18)
    parts[f"thigh_{side}_metal_vis"] = new_mesh_obj(f"thigh_{side}_metal_vis", bm_th_ti)

    # --- Shank ---
    bm_sh_suit = bmesh.new()
    add_sculpted_limb_bm(
        bm_sh_suit,
        p_kn,
        p_an,
        [
            (0.00, 0.064, 0.062, 0.0, 0.0),
            (0.25, 0.072, 0.066, -0.008, 0.0),  # gastrocnemius calf bulge aft
            (0.55, 0.060, 0.056, -0.004, 0.0),
            (0.85, 0.048, 0.046, 0.0, 0.0),
            (1.00, 0.046, 0.044, 0.0, 0.0),
        ],
        n_sides=20,
        cap0_ext=0.030,
        cap1_ext=0.022,
    )
    parts[f"shank_{side}_suit_vis"] = new_mesh_obj(f"shank_{side}_suit_vis", bm_sh_suit)

    # Molded knee armor, shin guard & articulated lateral carbon exo shank strut (moves with shank!)
    bm_sh_carb = bmesh.new()
    # Sculpted angular knee cap armor
    add_chamfered_box_bm(bm_sh_carb, p_kn + Vector((0.058, 0.0, 0.006)), Vector((0.030, 0.052, 0.056)), bevel_m=0.016, segments=3)
    # Contoured front shin guard
    sh_dir = (p_an - p_kn).normalized()
    sh_rot = sh_dir.to_track_quat("-Z", "Y").to_matrix()
    add_chamfered_box_bm(bm_sh_carb, p_kn.lerp(p_an, 0.50) + Vector((0.046, 0.0, 0.0)), Vector((0.024, 0.042, 0.125)), rot=sh_rot, bevel_m=0.012, segments=2)
    # Lateral exo shank strut
    exo_an = p_an + Vector((0.0, sign * 0.082, 0.005))
    sh_exo_dir = (exo_an - exo_kn).normalized()
    sh_exo_rot = sh_exo_dir.to_track_quat("-Z", "Y").to_matrix()
    add_chamfered_box_bm(
        bm_sh_carb,
        0.5 * (exo_kn + exo_an),
        Vector((0.024, 0.012, 0.5 * (exo_an - exo_kn).length - 0.016)),
        rot=sh_exo_rot,
        bevel_m=0.005,
        segments=2,
    )
    # Shank exo cuff strap
    add_cylinder_bm(bm_sh_carb, p_kn.lerp(p_an, 0.48), p_kn.lerp(p_an, 0.62), 0.064, 0.058, n_sides=18)
    add_chamfered_box_bm(bm_sh_carb, p_kn.lerp(p_an, 0.55) + Vector((0.0, sign * 0.052, 0.0)), Vector((0.026, 0.034, 0.028)), bevel_m=0.006)
    parts[f"shank_{side}_carbon_vis"] = new_mesh_obj(f"shank_{side}_carbon_vis", bm_sh_carb)

    # Titanium knee pivot cap & ankle clevis on shank
    bm_sh_ti = bmesh.new()
    add_cylinder_bm(bm_sh_ti, exo_kn + Vector((0, sign * 0.020, 0)), exo_kn + Vector((0, sign * 0.032, 0)), 0.020, 0.016, n_sides=16)
    add_cylinder_bm(bm_sh_ti, exo_an + Vector((0, -sign * 0.018, 0)), exo_an + Vector((0, sign * 0.022, 0)), 0.024, 0.024, n_sides=16)
    parts[f"shank_{side}_metal_vis"] = new_mesh_obj(f"shank_{side}_metal_vis", bm_sh_ti)

    # --- Foot: Sculpted Tactical Boot + Integrated Low-Profile Landing Skid FLUSH at z = 0.000 m ---
    bm_ft_suit = bmesh.new()
    # Sculpted tactical boot upper (z from 0.022 up to ankle 0.095 m)
    boot_levels = [
        # (z, x_rear, x_front, y_in, y_out)
        (0.022, -0.092, 0.195, 0.054, 0.060),
        (0.048, -0.088, 0.190, 0.056, 0.062),
        (0.072, -0.080, 0.140, 0.054, 0.058),
        (0.098, -0.066, 0.072, 0.050, 0.052),
    ]
    b_rings = []
    for z, xr, xf, yin, yout in boot_levels:
        ym = 0.5 * (xr + xf)
        ring = [
            Vector((p_an.x + xr, p_an.y - sign * yin * 0.72, z)),
            Vector((p_an.x + xr + 0.02, p_an.y - sign * yin, z)),
            Vector((p_an.x + ym, p_an.y - sign * yin, z)),
            Vector((p_an.x + xf - 0.025, p_an.y - sign * yin * 0.78, z)),
            Vector((p_an.x + xf, p_an.y, z)),
            Vector((p_an.x + xf - 0.025, p_an.y + sign * yout * 0.78, z)),
            Vector((p_an.x + ym, p_an.y + sign * yout, z)),
            Vector((p_an.x + xr + 0.02, p_an.y + sign * yout, z)),
            Vector((p_an.x + xr, p_an.y + sign * yout * 0.72, z)),
        ]
        if sign < 0:
            ring.reverse()
        b_rings.append(ring)
    loft_rings_bm(bm_ft_suit, b_rings, cap_start=True, cap_end=True)
    parts[f"foot_{side}_suit_vis"] = new_mesh_obj(f"foot_{side}_suit_vis", bm_ft_suit)

    # Integrated Carbon Landing Skid & Armored Toe/Heel Sole — FLAT bottom flush at z = 0.000 m!
    bm_ft_carb = bmesh.new()
    # Flat-bottomed landing skid base plate: bottom strictly at z = 0.000 m!
    x0, x1 = P["skid_x_min_m"], P["skid_x_max_m"]
    y_in = p_an.y - sign * P["skid_half_w_in_m"]
    y_out = p_an.y + sign * P["skid_half_w_out_m"]
    y_lo, y_hi = min(y_in, y_out), max(y_in, y_out)
    # Build tapered skid rail with exact z = 0.000 flat sole
    skid_z = [0.000, 0.006, 0.024, 0.032]
    skid_x_inset = [0.006, 0.000, 0.000, 0.012]
    skid_y_inset = [0.004, 0.000, 0.000, 0.008]
    sk_rings = []
    for z, xi, yi in zip(skid_z, skid_x_inset, skid_y_inset):
        sk_rings.append([
            Vector((x0 + xi, y_lo + yi, z)),
            Vector((x1 - xi, y_lo + yi, z)),
            Vector((x1 - xi, y_hi - yi, z)),
            Vector((x0 + xi, y_hi - yi, z)),
        ])
    loft_rings_bm(bm_ft_carb, sk_rings, cap_start=True, cap_end=True)
    # Armored toe cap & heel stabilizer fins
    add_chamfered_box_bm(bm_ft_carb, Vector((p_an.x + 0.165, p_an.y, 0.044)), Vector((0.038, 0.056, 0.024)), bevel_m=0.010, segments=2)
    add_chamfered_box_bm(bm_ft_carb, Vector((p_an.x - 0.145, p_an.y + sign * 0.015, 0.038)), Vector((0.062, 0.068, 0.020)), bevel_m=0.008, segments=2)
    # Ankle-to-skid lateral exo stirrup bracket
    add_chamfered_box_bm(bm_ft_carb, Vector((p_an.x, p_an.y + sign * 0.080, 0.048)), Vector((0.028, 0.015, 0.032)), bevel_m=0.005)
    parts[f"foot_{side}_carbon_vis"] = new_mesh_obj(f"foot_{side}_carbon_vis", bm_ft_carb)

    return parts


def build_wing_and_elevon_parts(side_name: str) -> dict[str, bpy.types.Object]:
    """Lofted MH 60 reflex swept flying wing, carbon LE cuff, canted winglet + nav glow, and flush elevon."""
    sign = 1.0 if side_name == "left" else -1.0
    parts: dict[str, bpy.types.Object] = {}
    x_wing = P["wing_dorsal_x_m"]
    y_el_in = P["elevon_y_in_frac"] * HALF_SPAN   # 0.936 m
    y_el_out = P["elevon_y_out_frac"] * HALF_SPAN  # 1.764 m
    s_cut = 1.0 - P["elevon_chord_frac"] - 0.015   # 0.765 -> crisp 1.5% gap before elevon hinge

    # 1. Main Lofted MH 60 Wing Skin (IM7 Silver-White Composite)
    # Part A: Inboard full-chord wing (y in [0.0, 0.936] m)
    bm_wing = bmesh.new()
    inboard_ys = [0.0, 0.12, 0.24, 0.42, 0.62, 0.80, y_el_in]
    in_rings = []
    for y_abs in inboard_ys:
        c = wing_chord(y_abs)
        z_le = wing_z_le(y_abs)
        # Slight root fairing thickness blend for structural carry-through
        t_sc = 1.18 if y_abs < 0.20 else 1.0
        pts_2d = mh60_ring_2d(c, 0.0, 1.0, n_side=12, min_thick=0.007, thick_scale=t_sc)
        ring = [Vector((x_wing + dx, sign * y_abs, z_le + dz)) for dx, dz in pts_2d]
        if sign < 0:
            ring.reverse()
        in_rings.append(ring)
    loft_rings_bm(bm_wing, in_rings, cap_start=True, cap_end=True)

    # Part B: Outboard wing ahead of elevon (y in [0.932, 1.768] m, chord 0..76.5%)
    out_ys = [y_el_in - 0.004, 1.08, 1.24, 1.42, 1.60, y_el_out + 0.004]
    out_rings = []
    for y_abs in out_ys:
        c = wing_chord(y_abs)
        z_le = wing_z_le(y_abs)
        pts_2d = mh60_ring_2d(c, 0.0, s_cut, n_side=11, min_thick=0.008)
        ring = [Vector((x_wing + dx, sign * y_abs, z_le + dz)) for dx, dz in pts_2d]
        if sign < 0:
            ring.reverse()
        out_rings.append(ring)
    loft_rings_bm(bm_wing, out_rings, cap_start=True, cap_end=True)

    # Part C: Wingtip closing bay (y in [1.760, 1.800] m, full chord)
    tip_ys = [y_el_out - 0.004, HALF_SPAN]
    tip_rings = []
    for y_abs in tip_ys:
        c = wing_chord(y_abs)
        z_le = wing_z_le(y_abs)
        pts_2d = mh60_ring_2d(c, 0.0, 1.0, n_side=10, min_thick=0.008)
        ring = [Vector((x_wing + dx, sign * y_abs, z_le + dz)) for dx, dz in pts_2d]
        if sign < 0:
            ring.reverse()
        tip_rings.append(ring)
    loft_rings_bm(bm_wing, tip_rings, cap_start=True, cap_end=True)

    # Part D: Sculpted Canted Swept Tip Winglet (seamless airfoil loft at y = +-1.800 m)
    wl_h = P["winglet_height_m"]
    cant_rad = math.radians(P["winglet_cant_deg"])
    c_tip = wing_chord(HALF_SPAN)
    z_tip_le = wing_z_le(HALF_SPAN)
    wl_rings = []
    for f in (0.0, 0.25, 0.60, 1.0):
        # Sweeps dorsally (-X), canted outward (+sign*Y), and sweeps aft (-Z)
        dx_c = -f * wl_h * math.cos(cant_rad)
        dy_c = sign * (HALF_SPAN + f * wl_h * math.sin(cant_rad) - 0.006)
        dz_le = -f * 0.055
        c_loc = c_tip * (1.02 - 0.45 * f)
        t_loc = 0.016 * (1.0 - 0.35 * f)
        # Symmetric airfoil section in Y-Z plane (thin along Y, chord along Z)
        pts_wl = []
        n_w = 8
        for i in range(n_w + 1):
            s = i / n_w
            yt = t_loc * (0.2969 * math.sqrt(max(s, 1e-6)) - 0.126 * s - 0.15 * s * s) * 2.2
            yt = max(yt, 0.004)
            pts_wl.append((yt, -s * c_loc))
        loop_2d = [(0.0, 0.0)] + pts_wl[1:] + [(-y, z) for y, z in reversed(pts_wl[1:])]
        ring = [Vector((x_wing + dx_c, dy_c + ly, z_tip_le + dz_le + lz)) for ly, lz in loop_2d]
        if sign < 0:
            ring.reverse()
        wl_rings.append(ring)
    loft_rings_bm(bm_wing, wl_rings, cap_start=True, cap_end=True)

    parts[f"wing_{side_name}_composite_vis"] = new_mesh_obj(f"wing_{side_name}_composite_vis", bm_wing)

    # 2. Reinforced T1100G Carbon Leading-Edge Cuff + Wing-Box Spar Accent
    bm_le = bmesh.new()
    le_ys = [0.16, 0.38, 0.65, 0.94, 1.25, 1.55, 1.795]
    le_rings = []
    for y_abs in le_ys:
        c = wing_chord(y_abs)
        z_le = wing_z_le(y_abs)
        pts_2d = mh60_ring_2d(c, 0.0, 0.21, n_side=9, min_thick=0.008, thick_scale=1.08)
        ring = [Vector((x_wing + dx, sign * y_abs, z_le + dz + 0.002)) for dx, dz in pts_2d]
        if sign < 0:
            ring.reverse()
        le_rings.append(ring)
    loft_rings_bm(bm_le, le_rings, cap_start=True, cap_end=True)
    parts[f"wing_{side_name}_carbon_vis"] = new_mesh_obj(f"wing_{side_name}_carbon_vis", bm_le)

    # 3. Wingtip Glowing Vaderland Turquoise Nav/Telemetry Strip
    bm_nav = bmesh.new()
    p_n0 = Vector((x_wing - 0.030, sign * (HALF_SPAN + 0.010), z_tip_le - 0.015))
    p_n1 = Vector((x_wing - wl_h * 0.88 * math.cos(cant_rad), sign * (HALF_SPAN + wl_h * 0.88 * math.sin(cant_rad)), z_tip_le - 0.052))
    add_cylinder_bm(bm_nav, p_n0, p_n1, 0.007, 0.005, n_sides=10)
    parts[f"wing_{side_name}_glow_vis"] = new_mesh_obj(f"wing_{side_name}_glow_vis", bm_nav)

    # 4. Flush Articulated Swept Elevon (22% chord, y in [0.936, 1.764] m) — Amber Composite
    bm_el = bmesh.new()
    el_ys = [y_el_in + 0.005, 1.14, 1.35, 1.56, y_el_out - 0.005]
    el_rings = []
    s_el_start = 1.0 - P["elevon_chord_frac"]  # 0.78
    for y_abs in el_ys:
        c = wing_chord(y_abs)
        z_le = wing_z_le(y_abs)
        pts_2d = mh60_ring_2d(c, s_el_start, 1.0, n_side=8, min_thick=0.007, thick_scale=1.02)
        ring = [Vector((x_wing + dx, sign * y_abs, z_le + dz)) for dx, dz in pts_2d]
        if sign < 0:
            ring.reverse()
        el_rings.append(ring)
    loft_rings_bm(bm_el, el_rings, cap_start=True, cap_end=True)
    parts[f"elevon_{side_name}_vis"] = new_mesh_obj(f"elevon_{side_name}_vis", bm_el)

    return parts


def build_turbojet_pod_and_nozzle(side_name: str) -> dict[str, bpy.types.Object]:
    """Sculpted twin dorsal micro-turbojet nacelle + compressor intake + louvered 2-axis C/SiC TVC nozzle."""
    sign = 1.0 if side_name == "left" else -1.0
    pod_c = Vector((P["pod_x_m"], sign * P["pod_y_m"], P["pod_z_m"]))
    r_pod = 0.5 * P["pod_diam_m"]   # 0.085 m
    h_pod = 0.5 * P["pod_len_m"]    # 0.170 m
    parts: dict[str, bpy.types.Object] = {}

    # 1. Contoured Carbon Nacelle Outer Shell (z from pod_z - 0.125 to pod_z + 0.145)
    bm_nac = bmesh.new()
    nac_specs = [
        (-0.125, 0.90),
        (-0.080, 0.98),
        (0.000, 1.02),
        (0.085, 1.00),
        (0.145, 0.94),
    ]
    n_seg = 24
    rings = []
    for dz, r_f in nac_specs:
        r = r_pod * r_f
        rings.append([
            pod_c + Vector((r * math.cos(math.tau * k / n_seg), r * math.sin(math.tau * k / n_seg), dz))
            for k in range(n_seg)
        ])
    loft_rings_bm(bm_nac, rings, cap_start=True, cap_end=True)
    # Subtle dorsal aero rib spine along nacelle
    add_chamfered_box_bm(bm_nac, pod_c + Vector((-r_pod * 0.88, 0.0, 0.01)), Vector((0.016, 0.016, 0.115)), bevel_m=0.005)
    parts[f"pod_dorsal_{side_name}_carbon_vis"] = new_mesh_obj(f"pod_dorsal_{side_name}_carbon_vis", bm_nac)

    # 2. Spun Titanium Intake Lip Ring + Recessed Inner Compressor Spinner + Aft Heat-Tinted Shroud
    bm_ti = bmesh.new()
    # Chamfered intake lip (outer + recessed inner throat)
    lip_specs = [
        (0.142, r_pod * 0.94),
        (0.168, r_pod * 0.91),
        (0.174, r_pod * 0.82),
        (0.166, r_pod * 0.72),
        (0.115, r_pod * 0.68),
    ]
    lip_rings = []
    for dz, r in lip_specs:
        lip_rings.append([
            pod_c + Vector((r * math.cos(math.tau * k / n_seg), r * math.sin(math.tau * k / n_seg), dz))
            for k in range(n_seg)
        ])
    loft_rings_bm(bm_ti, lip_rings, cap_start=True, cap_end=True)
    # Central conical compressor spinner inside intake
    add_cylinder_bm(bm_ti, pod_c + Vector((0, 0, 0.115)), pod_c + Vector((0, 0, 0.162)), 0.024, 0.004, n_sides=14)
    # 6 intake stator guide vanes
    for k in range(6):
        ang = math.tau * k / 6
        p_in = pod_c + Vector((0.018 * math.cos(ang), 0.018 * math.sin(ang), 0.132))
        p_out = pod_c + Vector((0.060 * math.cos(ang), 0.060 * math.sin(ang), 0.132))
        add_cylinder_bm(bm_ti, p_in, p_out, 0.004, 0.004, n_sides=6)
    # Heat-tinted stainless aft exhaust shroud collar & TVC gimbal ring
    aft_specs = [
        (-0.172, r_pod * 0.80),
        (-0.155, r_pod * 0.88),
        (-0.120, r_pod * 0.91),
    ]
    aft_rings = []
    for dz, r in aft_specs:
        aft_rings.append([
            pod_c + Vector((r * math.cos(math.tau * k / n_seg), r * math.sin(math.tau * k / n_seg), dz))
            for k in range(n_seg)
        ])
    loft_rings_bm(bm_ti, aft_rings, cap_start=True, cap_end=True)
    parts[f"pod_dorsal_{side_name}_metal_vis"] = new_mesh_obj(f"pod_dorsal_{side_name}_metal_vis", bm_ti)

    # 3. Articulated 2-Axis Louvered C/SiC CMC TVC Nozzle (built in its neutral canted world pose!)
    # Neutral pose: pivot at pod_c + (0, 0, -0.170), rotated by neutral_pitch_deg about -Y_B
    noz_pivot = pod_c + Vector((0.0, 0.0, -h_pod))
    pitch_rad = math.radians(P["nozzle_neutral_pitch_deg"])
    # Matches spec_builder.py: cy=cos(0.5*pitch), sy=-sin(0.5*pitch) -> quat (cy, 0, sy, 0)
    noz_quat = Quaternion((math.cos(0.5 * pitch_rad), 0.0, -math.sin(0.5 * pitch_rad), 0.0))
    noz_xf = Matrix.Translation(noz_pivot) @ noz_quat.to_matrix().to_4x4()

    bm_noz = bmesh.new()
    # Outer convergent-divergent louvered C/SiC nozzle shell (local Z from +0.010 down to -0.105)
    # Use 12 scalloped turkey-feather petal ridges!
    noz_specs = [
        (0.010, 0.070, 0.000),
        (-0.020, 0.072, 0.002),
        (-0.062, 0.056, 0.003),
        (-0.105, 0.061, 0.004),
        (-0.102, 0.048, 0.000),  # inner nozzle lip
        (-0.045, 0.044, 0.000),  # inner combustion liner
    ]
    n_noz = 24  # 12 petals x 2 (crest + valley)
    noz_rings = []
    for lz, r_base, amp in noz_specs:
        ring = []
        for k in range(n_noz):
            ang = math.tau * k / n_noz
            r = r_base + (amp if (k % 2 == 0) else -0.5 * amp)
            pt_local = Vector((r * math.cos(ang), r * math.sin(ang), lz))
            ring.append(noz_xf @ pt_local)
        noz_rings.append(ring)
    loft_rings_bm(bm_noz, noz_rings, cap_start=True, cap_end=True)
    # 4 external TVC actuator linkage rods around collar
    for k in range(4):
        ang = math.radians(45.0 + 90.0 * k)
        p0 = noz_xf @ Vector((0.074 * math.cos(ang), 0.074 * math.sin(ang), 0.008))
        p1 = noz_xf @ Vector((0.065 * math.cos(ang), 0.065 * math.sin(ang), -0.055))
        add_cylinder_bm(bm_noz, p0, p1, 0.005, 0.004, n_sides=8)
    parts[f"nozzle_dorsal_{side_name}_vis"] = new_mesh_obj(f"nozzle_dorsal_{side_name}_vis", bm_noz)

    return parts


# ---------------------------------------------------------------------------
# Main Assembly, UV Packing, Export (.obj + collision hulls + .blend + .glb)
# ---------------------------------------------------------------------------
def main() -> None:
    bmu.clear_scene()

    # Build all visual meshes in canonical assembled world coordinates
    all_parts: dict[str, bpy.types.Object] = {}
    all_parts.update(build_torso_parts())
    all_parts.update(build_fuel_tank_parts())
    all_parts.update(build_helmet_parts())
    for s in ("l", "r"):
        all_parts.update(build_arm_parts(s))
        all_parts.update(build_leg_parts(s))
    for s_name in ("left", "right"):
        all_parts.update(build_wing_and_elevon_parts(s_name))
        all_parts.update(build_turbojet_pod_and_nozzle(s_name))

    # Material groups (8 dedicated Vaderland PBR materials)
    mat_groups: dict[str, list[str]] = {
        "mat_flight_suit": [
            "torso_suit_vis",
            "upper_arm_l_suit_vis", "upper_arm_r_suit_vis",
            "forearm_l_suit_vis", "forearm_r_suit_vis",
            "thigh_l_suit_vis", "thigh_r_suit_vis",
            "shank_l_suit_vis", "shank_r_suit_vis",
            "foot_l_suit_vis", "foot_r_suit_vis",
        ],
        "mat_carbon_armor": [
            "torso_carbon_vis",
            "fuel_tank_vis",
            "helmet_carbon_vis",
            "upper_arm_l_carbon_vis", "upper_arm_r_carbon_vis",
            "forearm_l_carbon_vis", "forearm_r_carbon_vis",
            "hand_l_carbon_vis", "hand_r_carbon_vis",
            "thigh_l_carbon_vis", "thigh_r_carbon_vis",
            "shank_l_carbon_vis", "shank_r_carbon_vis",
            "foot_l_carbon_vis", "foot_r_carbon_vis",
            "wing_left_carbon_vis", "wing_right_carbon_vis",
            "pod_dorsal_left_carbon_vis", "pod_dorsal_right_carbon_vis",
        ],
        "mat_wing_composite": [
            "wing_left_composite_vis", "wing_right_composite_vis",
            "torso_cowl_vis",
        ],
        "mat_aerospace_amber": [
            "helmet_shell_vis",
            "torso_amber_vis",
            "upper_arm_l_amber_vis", "upper_arm_r_amber_vis",
            "wrist_controller_amber_vis",
            "elevon_left_vis", "elevon_right_vis",
        ],
        "mat_titanium_metal": [
            "torso_metal_vis",
            "helmet_metal_vis",
            "thigh_l_metal_vis", "thigh_r_metal_vis",
            "shank_l_metal_vis", "shank_r_metal_vis",
            "pod_dorsal_left_metal_vis", "pod_dorsal_right_metal_vis",
        ],
        "mat_csic_nozzle": [
            "nozzle_dorsal_left_vis", "nozzle_dorsal_right_vis",
        ],
        "mat_visor_telemetry": [
            "helmet_visor_vis",
        ],
        "mat_vaderland_glow": [
            "torso_glow_vis",
            "wrist_controller_glow_vis",
            "wing_left_glow_vis", "wing_right_glow_vis",
        ],
    }

    # Assign placeholder PBR materials (will be upgraded with high-res PNG textures too)
    mat_defaults = {
        "mat_flight_suit": dict(base_color_srgb=(32, 43, 49), roughness=0.84, metallic=0.04),
        "mat_carbon_armor": dict(base_color_srgb=(28, 34, 40), roughness=0.36, metallic=0.24),
        "mat_wing_composite": dict(base_color_srgb=(209, 218, 217), roughness=0.30, metallic=0.30),
        "mat_aerospace_amber": dict(base_color_srgb=(250, 146, 48), roughness=0.34, metallic=0.20),
        "mat_titanium_metal": dict(base_color_srgb=(143, 156, 166), roughness=0.30, metallic=0.84),
        "mat_csic_nozzle": dict(base_color_srgb=(56, 54, 61), roughness=0.52, metallic=0.42),
        "mat_visor_telemetry": dict(base_color_srgb=(35, 60, 84), roughness=0.10, metallic=0.78),
        "mat_vaderland_glow": dict(base_color_srgb=(110, 238, 215), roughness=0.24, metallic=0.10),
    }
    for m_name, obj_names in mat_groups.items():
        objs = [all_parts[n] for n in obj_names]
        bmu.assign_pbr_material(objs, name=m_name, **mat_defaults[m_name])

    # Smart UV unwrap + shared atlas packing per material group so every material has crisp, non-overlapping UVs
    for m_name, obj_names in mat_groups.items():
        objs = [all_parts[n] for n in obj_names]
        bmu.smart_uv_project(objs, angle_limit_deg=60.0, island_margin=0.015)
        if len(objs) > 1:
            bmu.pack_shared_uv_atlas(objs, margin=0.008, rotate=True, align_minimal_bbox=True, match_3d_area=True)

    # Compute exact body frames (pos, quat_wxyz) matching spec_builder.py / anthropometry.py
    y_el_in = P["elevon_y_in_frac"] * HALF_SPAN
    y_el_out = P["elevon_y_out_frac"] * HALF_SPAN
    y_el_mid = 0.5 * (y_el_in + y_el_out)
    c_el_mid = wing_chord(y_el_mid)
    z_el_hinge = wing_z_le(y_el_mid) - (1.0 - P["elevon_chord_frac"]) * c_el_mid

    pitch_rad = math.radians(P["nozzle_neutral_pitch_deg"])
    noz_quat_wxyz = (math.cos(0.5 * pitch_rad), 0.0, -math.sin(0.5 * pitch_rad), 0.0)

    def quat_about_x(angle: float) -> tuple[float, float, float, float]:
        return (math.cos(0.5 * angle), math.sin(0.5 * angle), 0.0, 0.0)

    body_frames: dict[str, tuple[tuple[float, float, float], tuple[float, float, float, float]]] = {
        "harpie_vaderland": ((0.0, 0.0, 0.0), (1.0, 0.0, 0.0, 0.0)),
        "fuel_tank": ((P["fuel_x_m"], 0.0, P["fuel_z_m"]), (1.0, 0.0, 0.0, 0.0)),
        "head_neck": (tuple(JOINTS["neck_01"]), (1.0, 0.0, 0.0, 0.0)),
        "upper_arm_l": (tuple(JOINTS["upperarm_l"]), (1.0, 0.0, 0.0, 0.0)),
        "forearm_l": (tuple(JOINTS["lowerarm_l"]), (1.0, 0.0, 0.0, 0.0)),
        "hand_l": (tuple(JOINTS["hand_l"]), (1.0, 0.0, 0.0, 0.0)),
        "upper_arm_r": (tuple(JOINTS["upperarm_r"]), (1.0, 0.0, 0.0, 0.0)),
        "forearm_r": (tuple(JOINTS["lowerarm_r"]), (1.0, 0.0, 0.0, 0.0)),
        "hand_r": (tuple(JOINTS["hand_r"]), (1.0, 0.0, 0.0, 0.0)),
        "thigh_l": (tuple(JOINTS["thigh_l"]), (1.0, 0.0, 0.0, 0.0)),
        "shank_l": (tuple(JOINTS["calf_l"]), (1.0, 0.0, 0.0, 0.0)),
        "foot_l": (tuple(JOINTS["foot_l"]), (1.0, 0.0, 0.0, 0.0)),
        "thigh_r": (tuple(JOINTS["thigh_r"]), (1.0, 0.0, 0.0, 0.0)),
        "shank_r": (tuple(JOINTS["calf_r"]), (1.0, 0.0, 0.0, 0.0)),
        "foot_r": (tuple(JOINTS["foot_r"]), (1.0, 0.0, 0.0, 0.0)),
        "elevon_left": ((P["wing_dorsal_x_m"], y_el_mid, z_el_hinge), quat_about_x(-SWEEP_HINGE_RAD)),
        "elevon_right": ((P["wing_dorsal_x_m"], -y_el_mid, z_el_hinge), quat_about_x(+SWEEP_HINGE_RAD)),
        "pod_dorsal_left": ((P["pod_x_m"], P["pod_y_m"], P["pod_z_m"]), (1.0, 0.0, 0.0, 0.0)),
        "pod_dorsal_right": ((P["pod_x_m"], -P["pod_y_m"], P["pod_z_m"]), (1.0, 0.0, 0.0, 0.0)),
        "nozzle_dorsal_left": ((P["pod_x_m"], P["pod_y_m"], P["pod_z_m"] - 0.5 * P["pod_len_m"]), noz_quat_wxyz),
        "nozzle_dorsal_right": ((P["pod_x_m"], -P["pod_y_m"], P["pod_z_m"] - 0.5 * P["pod_len_m"]), noz_quat_wxyz),
    }

    # Map every visual object to its owning MuJoCo body
    obj_to_body: dict[str, str] = {
        "torso_suit_vis": "harpie_vaderland",
        "torso_carbon_vis": "harpie_vaderland",
        "torso_cowl_vis": "harpie_vaderland",
        "torso_amber_vis": "harpie_vaderland",
        "torso_metal_vis": "harpie_vaderland",
        "torso_glow_vis": "harpie_vaderland",
        "wing_left_composite_vis": "harpie_vaderland",
        "wing_left_carbon_vis": "harpie_vaderland",
        "wing_left_glow_vis": "harpie_vaderland",
        "wing_right_composite_vis": "harpie_vaderland",
        "wing_right_carbon_vis": "harpie_vaderland",
        "wing_right_glow_vis": "harpie_vaderland",
        "fuel_tank_vis": "fuel_tank",
        "helmet_shell_vis": "head_neck",
        "helmet_visor_vis": "head_neck",
        "helmet_carbon_vis": "head_neck",
        "helmet_metal_vis": "head_neck",
        "upper_arm_l_suit_vis": "upper_arm_l",
        "upper_arm_l_carbon_vis": "upper_arm_l",
        "upper_arm_l_amber_vis": "upper_arm_l",
        "forearm_l_suit_vis": "forearm_l",
        "forearm_l_carbon_vis": "forearm_l",
        "wrist_controller_glow_vis": "forearm_l",
        "wrist_controller_amber_vis": "forearm_l",
        "hand_l_carbon_vis": "hand_l",
        "upper_arm_r_suit_vis": "upper_arm_r",
        "upper_arm_r_carbon_vis": "upper_arm_r",
        "upper_arm_r_amber_vis": "upper_arm_r",
        "forearm_r_suit_vis": "forearm_r",
        "forearm_r_carbon_vis": "forearm_r",
        "hand_r_carbon_vis": "hand_r",
        "thigh_l_suit_vis": "thigh_l",
        "thigh_l_carbon_vis": "thigh_l",
        "thigh_l_metal_vis": "thigh_l",
        "shank_l_suit_vis": "shank_l",
        "shank_l_carbon_vis": "shank_l",
        "shank_l_metal_vis": "shank_l",
        "foot_l_suit_vis": "foot_l",
        "foot_l_carbon_vis": "foot_l",
        "thigh_r_suit_vis": "thigh_r",
        "thigh_r_carbon_vis": "thigh_r",
        "thigh_r_metal_vis": "thigh_r",
        "shank_r_suit_vis": "shank_r",
        "shank_r_carbon_vis": "shank_r",
        "shank_r_metal_vis": "shank_r",
        "foot_r_suit_vis": "foot_r",
        "foot_r_carbon_vis": "foot_r",
        "elevon_left_vis": "elevon_left",
        "elevon_right_vis": "elevon_right",
        "pod_dorsal_left_carbon_vis": "pod_dorsal_left",
        "pod_dorsal_left_metal_vis": "pod_dorsal_left",
        "pod_dorsal_right_carbon_vis": "pod_dorsal_right",
        "pod_dorsal_right_metal_vis": "pod_dorsal_right",
        "nozzle_dorsal_left_vis": "nozzle_dorsal_left",
        "nozzle_dorsal_right_vis": "nozzle_dorsal_right",
    }

    def export_obj_in_body_frame(obj: bpy.types.Object, out_path: str, b_pos: tuple, b_quat_wxyz: tuple, crease_deg: float = 38.0) -> dict:
        """Non-destructively exports `obj` into the body's local (pos, quat) frame."""
        if b_quat_wxyz == (1.0, 0.0, 0.0, 0.0):
            return bmu.finalize_and_export_obj(obj, out_path, crease_deg=crease_deg, body_pos=b_pos, ensure_uvs=True)
        # Apply inverse body rotation on a temporary clone so `.blend` stays at world pose!
        inv_q = Quaternion(b_quat_wxyz).inverted()
        inv_xf = inv_q.to_matrix().to_4x4() @ Matrix.Translation(-Vector(b_pos))
        tmp_mesh = obj.data.copy()
        tmp_mesh.transform(inv_xf @ obj.matrix_world)
        tmp_obj = bpy.data.objects.new(obj.name + "_tmp_exp", tmp_mesh)
        bpy.context.scene.collection.objects.link(tmp_obj)
        try:
            stats = bmu.finalize_and_export_obj(tmp_obj, out_path, crease_deg=crease_deg, body_pos=(0.0, 0.0, 0.0), ensure_uvs=True)
        finally:
            bpy.data.objects.remove(tmp_obj, do_unlink=True)
            bpy.data.meshes.remove(tmp_mesh)
        return stats

    def export_col_in_body_frame(
        source_objs: list[bpy.types.Object],
        out_path: str,
        b_pos: tuple,
        b_quat_wxyz: tuple,
        clip_bounds_world_m: tuple[tuple[float, float, float], tuple[float, float, float]] | None = None,
        max_verts: int = 64,
    ) -> None:
        if b_quat_wxyz == (1.0, 0.0, 0.0, 0.0):
            col_o = bmu.export_convex_hull_col(
                source_objs,
                out_path,
                clip_bounds_world_m=clip_bounds_world_m,
                max_verts=max_verts,
                body_pos=b_pos,
            )
            if col_o is not None and col_o.name in bpy.data.objects:
                bpy.data.objects.remove(col_o, do_unlink=True)
            return
        # Transform source vertices into local body frame first
        inv_q = Quaternion(b_quat_wxyz).inverted()
        inv_xf = inv_q.to_matrix().to_4x4() @ Matrix.Translation(-Vector(b_pos))
        pts = []
        for so in source_objs:
            for v in so.data.vertices:
                wp = so.matrix_world @ v.co
                if clip_bounds_world_m is not None:
                    cmin, cmax = clip_bounds_world_m
                    if not (cmin[0] <= wp.x <= cmax[0] and cmin[1] <= wp.y <= cmax[1] and cmin[2] <= wp.z <= cmax[2]):
                        continue
                lp = inv_xf @ wp
                pts.append((lp.x, lp.y, lp.z))
        col_o = bmu.export_convex_hull_col(pts, out_path, max_verts=max_verts, body_pos=(0.0, 0.0, 0.0))
        if col_o is not None and col_o.name in bpy.data.objects:
            bpy.data.objects.remove(col_o, do_unlink=True)

    # Export all visual meshes
    total_tris = 0
    mesh_manifest: dict[str, dict] = {}
    for name, obj in all_parts.items():
        b_name = obj_to_body[name]
        b_pos, b_quat = body_frames[b_name]
        out_p = os.path.join(MESH_DIR, f"{name}.obj")
        stats = export_obj_in_body_frame(obj, out_p, b_pos, b_quat, crease_deg=36.0)
        total_tris += stats.get("tris", 0) + 2 * stats.get("quads", 0)
        # Find material name
        mat_name = obj.data.materials[0].name if obj.data.materials else "mat_carbon_armor"
        mesh_manifest[name] = {
            "body": b_name,
            "material": mat_name,
            "file": f"{name}.obj",
            "stats": stats,
        }

    # Export tight <=64-vertex convex collision hulls for every body
    col_specs: list[tuple[str, str, list[str], tuple | None]] = [
        # Root body: chest/pelvis, dorsal spine pack + chute, zipline hook, and 3 swept wing bays + winglet per side
        ("torso_chest_col", "harpie_vaderland", ["torso_suit_vis", "torso_carbon_vis", "torso_amber_vis"], ((-0.09, -0.25, 0.80), (0.24, 0.25, 1.56))),
        ("dorsal_spine_col", "harpie_vaderland", ["torso_carbon_vis", "torso_cowl_vis", "torso_amber_vis"], ((-0.38, -0.24, 0.80), (-0.05, 0.24, 1.56))),
        ("zipline_hook_col", "harpie_vaderland", ["torso_metal_vis"], ((-0.26, -0.06, 1.46), (-0.14, 0.06, 1.65))),
        # Left wing 3 spanwise bays + winglet
        ("wing_left_b0_col", "harpie_vaderland", ["wing_left_composite_vis", "wing_left_carbon_vis"], ((-0.45, 0.00, 0.00), (0.05, 0.48, 1.70))),
        ("wing_left_b1_col", "harpie_vaderland", ["wing_left_composite_vis", "wing_left_carbon_vis"], ((-0.45, 0.46, 0.00), (0.05, 0.94, 1.70))),
        ("wing_left_b2_col", "harpie_vaderland", ["wing_left_composite_vis", "wing_left_carbon_vis"], ((-0.45, 0.92, 0.00), (0.05, 1.795, 1.70))),
        ("winglet_left_col", "harpie_vaderland", ["wing_left_composite_vis", "wing_left_glow_vis"], ((-0.50, 1.78, 0.00), (0.05, 1.95, 0.50))),
        # Right wing 3 spanwise bays + winglet
        ("wing_right_b0_col", "harpie_vaderland", ["wing_right_composite_vis", "wing_right_carbon_vis"], ((-0.45, -0.48, 0.00), (0.05, 0.00, 1.70))),
        ("wing_right_b1_col", "harpie_vaderland", ["wing_right_composite_vis", "wing_right_carbon_vis"], ((-0.45, -0.94, 0.00), (0.05, -0.46, 1.70))),
        ("wing_right_b2_col", "harpie_vaderland", ["wing_right_composite_vis", "wing_right_carbon_vis"], ((-0.45, -1.795, 0.00), (0.05, -0.92, 1.70))),
        ("winglet_right_col", "harpie_vaderland", ["wing_right_composite_vis", "wing_right_glow_vis"], ((-0.50, -1.95, 0.00), (0.05, -1.78, 0.50))),
        # Child bodies
        ("fuel_tank_col", "fuel_tank", ["fuel_tank_vis"], None),
        ("head_neck_col", "head_neck", ["helmet_shell_vis", "helmet_visor_vis", "helmet_carbon_vis", "helmet_metal_vis"], None),
        ("upper_arm_l_col", "upper_arm_l", ["upper_arm_l_suit_vis", "upper_arm_l_carbon_vis", "upper_arm_l_amber_vis"], None),
        ("forearm_l_col", "forearm_l", ["forearm_l_suit_vis", "forearm_l_carbon_vis", "wrist_controller_glow_vis"], None),
        ("hand_l_col", "hand_l", ["hand_l_carbon_vis"], None),
        ("upper_arm_r_col", "upper_arm_r", ["upper_arm_r_suit_vis", "upper_arm_r_carbon_vis", "upper_arm_r_amber_vis"], None),
        ("forearm_r_col", "forearm_r", ["forearm_r_suit_vis", "forearm_r_carbon_vis"], None),
        ("hand_r_col", "hand_r", ["hand_r_carbon_vis"], None),
        ("thigh_l_col", "thigh_l", ["thigh_l_suit_vis", "thigh_l_carbon_vis", "thigh_l_metal_vis"], None),
        ("shank_l_col", "shank_l", ["shank_l_suit_vis", "shank_l_carbon_vis", "shank_l_metal_vis"], None),
        ("thigh_r_col", "thigh_r", ["thigh_r_suit_vis", "thigh_r_carbon_vis", "thigh_r_metal_vis"], None),
        ("shank_r_col", "shank_r", ["shank_r_suit_vis", "shank_r_carbon_vis", "shank_r_metal_vis"], None),
        # Boot uppers (analytic flat skid box at z=0.000 will be added in model.xml for dead-flat stability!)
        ("foot_l_upper_col", "foot_l", ["foot_l_suit_vis", "foot_l_carbon_vis"], ((-0.25, 0.12, 0.025), (0.25, 0.36, 0.12))),
        ("foot_r_upper_col", "foot_r", ["foot_r_suit_vis", "foot_r_carbon_vis"], ((-0.25, -0.36, 0.025), (0.25, -0.12, 0.12))),
        ("elevon_left_col", "elevon_left", ["elevon_left_vis"], None),
        ("elevon_right_col", "elevon_right", ["elevon_right_vis"], None),
        ("pod_dorsal_left_col", "pod_dorsal_left", ["pod_dorsal_left_carbon_vis", "pod_dorsal_left_metal_vis"], None),
        ("pod_dorsal_right_col", "pod_dorsal_right", ["pod_dorsal_right_carbon_vis", "pod_dorsal_right_metal_vis"], None),
        ("nozzle_dorsal_left_col", "nozzle_dorsal_left", ["nozzle_dorsal_left_vis"], None),
        ("nozzle_dorsal_right_col", "nozzle_dorsal_right", ["nozzle_dorsal_right_vis"], None),
    ]

    col_manifest: dict[str, dict] = {}
    for col_name, b_name, src_names, clip_b in col_specs:
        b_pos, b_quat = body_frames[b_name]
        out_p = os.path.join(MESH_DIR, f"{col_name}.obj")
        export_col_in_body_frame([all_parts[n] for n in src_names], out_p, b_pos, b_quat, clip_bounds_world_m=clip_b, max_verts=64)
        col_manifest[col_name] = {"body": b_name, "file": f"{col_name}.obj"}

    # Compute overall world AABB for sanity reporting
    bmin = Vector((1e9, 1e9, 1e9))
    bmax = Vector((-1e9, -1e9, -1e9))
    for obj in all_parts.values():
        for corner in obj.bound_box:
            wc = obj.matrix_world @ Vector(corner)
            bmin.x, bmin.y, bmin.z = min(bmin.x, wc.x), min(bmin.y, wc.y), min(bmin.z, wc.z)
            bmax.x, bmax.y, bmax.z = max(bmax.x, wc.x), max(bmax.y, wc.y), max(bmax.z, wc.z)

    # Save build metadata JSON for texture synthesizer & model.xml generator
    meta = {
        "P": P,
        "body_frames": {k: {"pos": list(v[0]), "quat_wxyz": list(v[1])} for k, v in body_frames.items()},
        "visual_meshes": mesh_manifest,
        "collision_meshes": col_manifest,
        "material_groups": mat_groups,
        "world_aabb_min_m": list(bmin),
        "world_aabb_max_m": list(bmax),
        "total_visual_tris_approx": total_tris,
    }
    with open(os.path.join(BUILD_DIR, "harpie_build_manifest.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2)

    # Save editable `.blend` (visual meshes in world assembled pose for diagnostic renders & later PBR linking)
    blend_path = os.path.join(BUILD_DIR, "harpie_vaderland.blend")
    bpy.ops.wm.save_as_mainfile(filepath=blend_path)
    print(f"[BUILD OK] Visual meshes: {len(all_parts)}, Collision hulls: {len(col_specs)}, Approx tris: {total_tris}")
    print(f"[BUILD OK] World AABB X=[{bmin.x:.4f}, {bmax.x:.4f}], Y=[{bmin.y:.4f}, {bmax.y:.4f}], Z=[{bmin.z:.4f}, {bmax.z:.4f}]")


if __name__ == "__main__":
    main()
