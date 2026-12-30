"""Deterministic procedural UV-mapped 3D mesh generator for VTX JS - Luna.

Industrial design aligned with VTX JS-Series (JS-Nevaldi, VTX-E, VTX Meridian):
- UV-mapped watertight .obj meshes (v, vt, vn) verified in MuJoCo (+X fwd, +Y left, +Z up)
- Zero-gap flush control surfaces: straight trailing-edge wing/H-stab/V-stab hinge coves
  matched precisely to the MuJoCo hinge lines, rounded airfoil leading edges tucked cleanly
  inside each cove, plus aerodynamic under-wing actuator/hinge fairings
- Sculpted chined VTX fuselage, aggressive twin-duct cowling with LED eyebrow blades,
  swept upturned VTX-E blended winglets, glowing cyan contour rails, scimitar prop blades,
  and sculpted wheel spats with dual cyan/amber rim halos
"""

from __future__ import annotations

import json
import math
from pathlib import Path

import mujoco
import numpy as np


# ---------------------------------------------------------------------------
# Airfoil & UV-Mapped Lofting Helpers
# ---------------------------------------------------------------------------

def naca_4digit(m: float, p: float, t: float, n_pts: int = 32) -> tuple[np.ndarray, np.ndarray]:
    """Closed 2D NACA 4-digit airfoil loop (x_norm in [0, 1] from TE=0 to LE=1, z_norm)."""
    beta = np.linspace(0.0, np.pi, n_pts)
    xc = 0.5 * (1.0 - np.cos(beta))  # 0 at LE, 1 at TE

    yt = 5.0 * t * (
        0.2969 * np.sqrt(np.clip(xc, 0.0, 1.0))
        - 0.1260 * xc
        - 0.3516 * xc**2
        + 0.2843 * xc**3
        - 0.1036 * xc**4
    )

    if m == 0.0 or p == 0.0:
        yc = np.zeros_like(xc)
        dyc = np.zeros_like(xc)
    else:
        yc = np.where(
            xc < p,
            (m / p**2) * (2.0 * p * xc - xc**2),
            (m / (1.0 - p) ** 2) * ((1.0 - 2.0 * p) + 2.0 * p * xc - xc**2),
        )
        dyc = np.where(
            xc < p,
            (2.0 * m / p**2) * (p - xc),
            (2.0 * m / (1.0 - p) ** 2) * (p - xc),
        )

    theta = np.arctan(dyc)
    xu = xc - yt * np.sin(theta)
    zu = yc + yt * np.cos(theta)
    xl = xc + yt * np.sin(theta)
    zl = yc - yt * np.cos(theta)

    # MuJoCo +X forward: LE = 1.0, TE = 0.0
    xu_mj = 1.0 - xu
    xl_mj = 1.0 - xl

    x_loop = np.concatenate([xu_mj[::-1], xl_mj[1:-1]])
    z_loop = np.concatenate([zu[::-1], zl[1:-1]])
    return x_loop, z_loop


def control_surface_profile(chord: float, le_overhang: float, half_thick: float) -> tuple[np.ndarray, np.ndarray]:
    """Smooth airfoil-section control surface with rounded cylindrical LE tucked into wing cove."""
    # Upper & lower profile from TE (-chord) -> rounded hinge nose (+le_overhang) -> TE
    angs = np.linspace(-math.pi / 2.0, math.pi / 2.0, 11)
    x_nose = le_overhang * np.cos(angs)
    z_nose = half_thick * np.sin(angs)
    # Tapered aft upper & lower curves from x=0 to x=-chord
    t_aft = np.linspace(0.0, 1.0, 7)[1:]
    x_up = -chord * t_aft
    z_up = half_thick * (1.0 - t_aft) ** 0.85
    x_lo = -chord * t_aft[::-1]
    z_lo = -half_thick * (1.0 - t_aft[::-1]) ** 0.85

    x_loop = np.concatenate([x_up[::-1], x_nose[::-1], x_lo[::-1]])
    z_loop = np.concatenate([z_up[::-1], z_nose[::-1], z_lo[::-1]])
    return x_loop, z_loop


def write_obj_with_normals(
    path: Path,
    vertices: np.ndarray,
    faces: np.ndarray,
    name: str,
    uvs: np.ndarray | None = None,
) -> dict:
    """Compute smooth vertex normals, remove degenerate triangles, and write UV-mapped .obj."""
    verts = np.asarray(vertices, dtype=np.float64)
    tris = np.asarray(faces, dtype=np.int64)

    v0 = verts[tris[:, 0]]
    v1 = verts[tris[:, 1]]
    v2 = verts[tris[:, 2]]
    cross = np.cross(v1 - v0, v2 - v0)
    areas = 0.5 * np.linalg.norm(cross, axis=1)
    valid = areas > 1e-10
    tris = tris[valid].copy()

    # Enforce outward winding on every closed connected component (prevents inside-out backface culling in Three.js/VTX)
    q = np.round(verts, 5)
    umap: dict[tuple[float, float, float], int] = {}
    vid = np.empty(len(verts), dtype=np.int64)
    for i, pt in enumerate(map(tuple, q)):
        if pt not in umap:
            umap[pt] = len(umap)
        vid[i] = umap[pt]
    v2f: dict[int, list[int]] = {}
    for fi, (a, b, c) in enumerate(tris):
        for u in (int(vid[a]), int(vid[b]), int(vid[c])):
            v2f.setdefault(u, []).append(fi)
    seen = np.zeros(len(tris), dtype=bool)
    for fi in range(len(tris)):
        if seen[fi]:
            continue
        stack = [fi]
        seen[fi] = True
        comp: list[int] = []
        while stack:
            cur = stack.pop()
            comp.append(cur)
            a, b, c = tris[cur]
            for u in (int(vid[a]), int(vid[b]), int(vid[c])):
                for nb in v2f[u]:
                    if not seen[nb]:
                        seen[nb] = True
                        stack.append(nb)
        comp_arr = np.array(comp, dtype=np.int64)
        p0, p1, p2 = verts[tris[comp_arr, 0]], verts[tris[comp_arr, 1]], verts[tris[comp_arr, 2]]
        sv = float(np.sum(np.einsum("ij,ij->i", p0, np.cross(p1, p2))) / 6.0)
        if sv < -1e-9:
            tris[comp_arr, 1], tris[comp_arr, 2] = tris[comp_arr, 2].copy(), tris[comp_arr, 1].copy()

    cross = np.cross(verts[tris[:, 1]] - verts[tris[:, 0]], verts[tris[:, 2]] - verts[tris[:, 0]])
    v_norms = np.zeros_like(verts)
    for k in range(3):
        np.add.at(v_norms, tris[:, k], cross)
    norms_len = np.linalg.norm(v_norms, axis=1, keepdims=True)
    norms_len = np.where(norms_len < 1e-12, 1.0, norms_len)
    v_norms = v_norms / norms_len

    lines = [f"# VTX JS - Luna mesh: {name}", f"o {name}"]
    for vx, vy, vz in verts:
        lines.append(f"v {vx:.6f} {vy:.6f} {vz:.6f}")

    if uvs is not None:
        uv_arr = np.asarray(uvs, dtype=np.float64)
        for u, v in uv_arr:
            lines.append(f"vt {u:.6f} {v:.6f}")
    for nx, ny, nz in v_norms:
        lines.append(f"vn {nx:.6f} {ny:.6f} {nz:.6f}")

    if uvs is not None:
        for a, b, c in tris:
            ia, ib, ic = a + 1, b + 1, c + 1
            lines.append(f"f {ia}/{ia}/{ia} {ib}/{ib}/{ib} {ic}/{ic}/{ic}")
    else:
        for a, b, c in tris:
            ia, ib, ic = a + 1, b + 1, c + 1
            lines.append(f"f {ia}//{ia} {ib}//{ib} {ic}//{ic}")

    path.write_text("\n".join(lines) + "\n", encoding="utf-8")

    vmin = verts.min(axis=0).tolist()
    vmax = verts.max(axis=0).tolist()
    return {
        "file": path.name,
        "vertices": int(len(verts)),
        "faces": int(len(tris)),
        "bbox_min": [round(float(x), 4) for x in vmin],
        "bbox_max": [round(float(x), 4) for x in vmax],
    }


def loft_sections_uv(
    sections: list[np.ndarray],
    uv_sections: list[np.ndarray] | None = None,
    cap_start: bool = True,
    cap_end: bool = True,
    closed_ring: bool = True,
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Loft a list of 3D ring sections with seamless UV seam duplication."""
    n_sec = len(sections)
    m_pts = len(sections[0])

    if closed_ring:
        # Duplicate vertex 0 at end of ring so UV can run smoothly 0.0 -> 1.0 with zero seam tearing
        ring_len = m_pts + 1
        sec_ext = [np.vstack([s, s[0:1]]) for s in sections]
        if uv_sections is None:
            uv_ext = []
            for i in range(n_sec):
                u_val = i / max(1, n_sec - 1)
                vs = np.linspace(0.0, 1.0, ring_len)
                uv_ext.append(np.column_stack([np.full(ring_len, u_val), vs]))
        else:
            uv_ext = [
                uv if len(uv) == ring_len else np.vstack([uv, uv[0:1]])
                for uv in uv_sections
            ]
    else:
        ring_len = m_pts
        sec_ext = list(sections)
        if uv_sections is None:
            uv_ext = []
            for i in range(n_sec):
                u_val = i / max(1, n_sec - 1)
                vs = np.linspace(0.0, 1.0, ring_len)
                uv_ext.append(np.column_stack([np.full(ring_len, u_val), vs]))
        else:
            uv_ext = list(uv_sections)

    verts = np.vstack(sec_ext)
    uvs = np.vstack(uv_ext)
    faces = []

    for i in range(n_sec - 1):
        r0 = i * ring_len
        r1 = (i + 1) * ring_len
        for j in range(ring_len - 1):
            a = r0 + j
            b = r0 + j + 1
            c = r1 + j + 1
            d = r1 + j
            faces.append([a, b, c])
            faces.append([a, c, d])

    if cap_start:
        c_start = np.mean(sections[0], axis=0)
        uv_s = np.mean(uv_ext[0], axis=0)
        idx_s = len(verts)
        verts = np.vstack([verts, c_start[None, :]])
        uvs = np.vstack([uvs, uv_s[None, :]])
        for j in range(ring_len - 1):
            faces.append([idx_s, j + 1, j])

    if cap_end:
        c_end = np.mean(sections[-1], axis=0)
        uv_e = np.mean(uv_ext[-1], axis=0)
        idx_e = len(verts)
        verts = np.vstack([verts, c_end[None, :]])
        uvs = np.vstack([uvs, uv_e[None, :]])
        r_last = (n_sec - 1) * ring_len
        for j in range(ring_len - 1):
            faces.append([idx_e, r_last + j, r_last + j + 1])

    return verts, np.array(faces, dtype=np.int64), uvs


def loft_sections(
    sections: list[np.ndarray],
    cap_start: bool = True,
    cap_end: bool = True,
) -> tuple[np.ndarray, np.ndarray]:
    """Backward-compatible wrapper returning (verts, faces) without UVs."""
    verts, faces, _ = loft_sections_uv(sections, cap_start=cap_start, cap_end=cap_end)
    return verts, faces


def superellipse_ring(
    x: float,
    yc: float,
    zc: float,
    half_w: float,
    half_h_top: float,
    half_h_bot: float,
    p_top: float = 2.2,
    p_bot: float = 2.8,
    n_ring: int = 32,
    start_angle: float = -math.pi / 2.0,
    chine: float = 0.0,
) -> np.ndarray:
    """Create a sculpted aerospace cross-section ring at X=x (optional VTX shoulder chine crease)."""
    angles = np.linspace(start_angle, start_angle + 2.0 * math.pi, n_ring, endpoint=False)
    pts = np.zeros((n_ring, 3), dtype=np.float64)
    for k, ang in enumerate(angles):
        ca = math.cos(ang)
        sa = math.sin(ang)
        p = p_top if sa >= 0.0 else p_bot
        hh = half_h_top if sa >= 0.0 else half_h_bot
        # Subtle aerodynamic VTX side-chine widening along mid-flank
        w_boost = 1.0 + chine * (math.exp(-((sa + 0.12) / 0.35) ** 2))
        y = yc + half_w * w_boost * math.copysign(abs(ca) ** (2.0 / p), ca)
        z = zc + hh * math.copysign(abs(sa) ** (2.0 / p), sa)
        pts[k] = [x, y, z]
    return pts


def _fuselage_dims(x: float) -> tuple[float, float, float, float, float, float, float]:
    """Exact fuselage cross-section parameters (hw, ht, hb, zc, pt, pb, chine) at station x."""
    if x >= 0.35:
        t = (x - 0.35) / (1.55 - 0.35)
        hw = 0.63 * (1.0 - 0.15 * t)
        ht = 0.72 * (1.0 - 0.23 * t)
        hb = 0.64 * (1.0 - 0.13 * t)
        zc = 0.04 - 0.06 * t
        return hw, ht, hb, zc, 2.5, 3.2, 0.055 * (1.0 - 0.4 * t)
    if x >= -0.85:
        return 0.63, 0.72, 0.64, 0.04, 2.5, 3.2, 0.055
    if x >= -1.85:
        # Smooth sculpted VTX fastback transition behind cabin
        t = (-0.85 - x) / (-0.85 - (-1.85))
        s = 0.5 * (1.0 - math.cos(math.pi * t))
        hw = 0.63 * (1.0 - 0.25 * s)
        ht = 0.72 * (1.0 - 0.36 * s)
        hb = 0.64 * (1.0 - 0.20 * s)
        zc = 0.04 + 0.04 * s
        return hw, ht, hb, zc, 2.3, 2.8, 0.055 * (1.0 - 0.5 * s)
    t = (-1.85 - x) / (-1.85 - (-5.20))
    hw = 0.4725 * (1.0 - 0.89 * t)
    ht = 0.4608 * (1.0 - 0.70 * t)
    hb = 0.5120 * (1.0 - 0.78 * t)
    zc = 0.08 + 0.14 * t
    return hw, ht, hb, zc, 2.1, 2.1, 0.028 * (1.0 - t)


# ---------------------------------------------------------------------------
# Individual Part Generators
# ---------------------------------------------------------------------------

def build_fuselage(out_dir: Path) -> dict:
    """64-station sculpted VTX JS-Luna fuselage with UV-mapped petrol-teal carbon skin."""
    xs = np.linspace(-5.20, 1.55, 64)
    sections = []
    uv_sections = []
    n_ring = 64
    vs = np.linspace(0.0, 1.0, n_ring + 1)
    for x in xs:
        hw, ht, hb, zc, pt, pb, chine = _fuselage_dims(float(x))
        ring = superellipse_ring(float(x), 0.0, zc, hw, ht, hb, pt, pb, n_ring=n_ring, start_angle=-math.pi / 2.0, chine=chine)
        sections.append(ring)
        u_val = (float(x) - (-5.20)) / (1.55 - (-5.20))
        uv_sections.append(np.column_stack([np.full(n_ring + 1, u_val), vs]))

    verts, faces, uvs = loft_sections_uv(sections, uv_sections=uv_sections, cap_start=True, cap_end=True, closed_ring=True)
    return write_obj_with_normals(out_dir / "fuselage_body.obj", verts, faces, "fuselage_body", uvs=uvs)


def build_cowling(out_dir: Path) -> list[dict]:
    """Aggressive sculpted VTX cowling, twin angular intakes, lower diffuser scoop, and LED eyebrow blades."""
    results = []

    # 1. Main sculpted chined cowling (x=+1.50..+2.50)
    xs = np.linspace(1.50, 2.50, 22)
    sections = []
    for x in xs:
        t = (float(x) - 1.50) / (2.50 - 1.50)
        s = t**1.30
        hw = 0.545 * (1.0 - 0.66 * s)
        ht = 0.560 * (1.0 - 0.68 * s)
        hb = 0.560 * (1.0 - 0.68 * s)
        zc = -0.02 - 0.025 * s
        sections.append(superellipse_ring(float(x), 0.0, zc, hw, ht, hb, 2.6, 3.0, n_ring=40, chine=0.06 * (1.0 - 0.7 * t)))
    v, f, uv = loft_sections_uv(sections, cap_start=True, cap_end=True)
    results.append(write_obj_with_normals(out_dir / "cowling_main.obj", v, f, "cowling_main", uvs=uv))

    # 2. Recessed matte-carbon anti-glare hood deck (x=+1.32..+2.45)
    xs_ag = np.linspace(1.32, 2.45, 16)
    sec_ag = []
    for x in xs_ag:
        t = max(0.0, (float(x) - 1.50) / (2.50 - 1.50))
        s = t**1.30
        hw = 0.552 * (1.0 - 0.66 * s)
        ht = 0.568 * (1.0 - 0.68 * s)
        zc = -0.02 - 0.025 * s
        angs = np.linspace(math.radians(44), math.radians(136), 16)
        ring = []
        for ang in angs:
            ca, sa = math.cos(ang), math.sin(ang)
            y = hw * math.copysign(abs(ca) ** (2.0 / 2.6), ca)
            z = zc + ht * math.copysign(abs(sa) ** (2.0 / 2.6), sa)
            ring.append([float(x), y, z])
        for ang in angs[::-1]:
            ca, sa = math.cos(ang), math.sin(ang)
            y = (hw - 0.015) * math.copysign(abs(ca) ** (2.0 / 2.6), ca)
            z = zc + (ht - 0.015) * math.copysign(abs(sa) ** (2.0 / 2.6), sa)
            ring.append([float(x), y, z])
        sec_ag.append(np.array(ring))
    v, f, uv = loft_sections_uv(sec_ag, cap_start=True, cap_end=True)
    results.append(write_obj_with_normals(out_dir / "cowling_antiglare.obj", v, f, "cowling_antiglare", uvs=uv))

    # 3. Sculpted twin angular nose air-intakes + lower chin aero splitter scoop
    parts_v, parts_f, parts_uv, off = [], [], [], 0
    for y_side in (-0.16, 0.16):
        s0 = superellipse_ring(2.38, y_side, -0.03, 0.088, 0.052, 0.052, 3.5, 3.5, 16)
        s1 = superellipse_ring(2.50, y_side, -0.03, 0.078, 0.044, 0.044, 3.5, 3.5, 16)
        vv, ff, uvv = loft_sections_uv([s0, s1], cap_start=True, cap_end=True)
        parts_v.append(vv); parts_f.append(ff + off); parts_uv.append(uvv); off += len(vv)
    s0 = superellipse_ring(2.05, 0.0, -0.36, 0.18, 0.052, 0.048, 3.2, 3.2, 18)
    s1 = superellipse_ring(2.45, 0.0, -0.25, 0.13, 0.040, 0.038, 3.2, 3.2, 18)
    vv, ff, uvv = loft_sections_uv([s0, s1], cap_start=True, cap_end=True)
    parts_v.append(vv); parts_f.append(ff + off); parts_uv.append(uvv)
    results.append(
        write_obj_with_normals(
            out_dir / "cowling_intake.obj",
            np.vstack(parts_v),
            np.vstack(parts_f),
            "cowling_intake",
            uvs=np.vstack(parts_uv),
        )
    )

    # 4. Signature VTX Vader-Brand Glowing Solar-Amber LED Nose Eyebrow Blades (twin angled light bars)
    eb_v, eb_f, eb_uv, off = [], [], [], 0
    for sgn in (1.0, -1.0):
        sec_eb = []
        for t in np.linspace(0.0, 1.0, 10):
            x = 2.46 - 0.56 * t
            y = sgn * (0.14 + 0.34 * t)
            z = 0.04 + 0.18 * t
            sec_eb.append(superellipse_ring(x, y, z, 0.018, 0.016, 0.016, 2.5, 2.5, 10))
        vv, ff, uvv = loft_sections_uv(sec_eb, cap_start=True, cap_end=True)
        eb_v.append(vv); eb_f.append(ff + off); eb_uv.append(uvv); off += len(vv)
    results.append(
        write_obj_with_normals(
            out_dir / "cowling_amber_leds.obj",
            np.vstack(eb_v),
            np.vstack(eb_f),
            "cowling_amber_leds",
            uvs=np.vstack(eb_uv),
        )
    )
    return results


def build_windshield_and_cockpit(out_dir: Path) -> list[dict]:
    """Flush panoramic dark-tinted greenhouse canopy + base interior."""
    results = []
    xs = np.linspace(-0.80, 1.48, 18)
    sections = []
    for x in xs:
        if x > 0.70:
            t = (float(x) - 0.70) / (1.48 - 0.70)
            hw = 0.635 * (1.0 - 0.18 * t)
            ht = 0.725 * (1.0 - 0.28 * t)
            zc = 0.05 - 0.05 * t
        else:
            hw, ht, zc = 0.635, 0.725, 0.05
        angs = np.linspace(math.radians(15), math.radians(165), 20)
        ring = []
        for ang in angs:
            ca, sa = math.cos(ang), math.sin(ang)
            y = (hw + 0.012) * math.copysign(abs(ca) ** (2.0 / 2.5), ca)
            z = zc + (ht + 0.012) * math.copysign(abs(sa) ** (2.0 / 2.5), sa)
            ring.append([float(x), y, z])
        for ang in angs[::-1]:
            ca, sa = math.cos(ang), math.sin(ang)
            y = (hw + 0.004) * math.copysign(abs(ca) ** (2.0 / 2.5), ca)
            z = zc + (ht + 0.004) * math.copysign(abs(sa) ** (2.0 / 2.5), sa)
            ring.append([float(x), y, z])
        sections.append(np.array(ring))
    v, f, uv = loft_sections_uv(sections, cap_start=True, cap_end=True)
    results.append(write_obj_with_normals(out_dir / "windshield_glass.obj", v, f, "windshield_glass", uvs=uv))
    return results


def build_wings_and_surfaces(out_dir: Path) -> list[dict]:
    """NACA 2412 wings with ZERO-GAP straight trailing-edge hinge cove, flush ailerons/flaps,
    under-wing actuator fairings, and swept upturned VTX-E blended winglets.
    """
    results = []
    xl, zl = naca_4digit(0.02, 0.4, 0.12, n_pts=28)
    x_te_cove = -0.745  # Straight rear-spar hinge cove matching MuJoCo flap & aileron hinges at x=-0.76!

    def wing_x_le(ay: float) -> float:
        if ay <= 2.30:
            return x_te_cove + 1.54  # +0.795 m
        t = (ay - 2.30) / (5.15 - 2.30)
        return x_te_cove + (1.54 - 0.32 * t)  # tapers smoothly from 1.54 m to 1.22 m chord

    for side, sgn in (("left", 1.0), ("right", -1.0)):
        # 1. Fixed wing main panel (|y| = 0 .. 5.15 m), trailing edge flush at x = -0.745 m!
        ys = np.linspace(0.0, sgn * 5.15, 18)
        sections = []
        uv_sections = []
        for y in ys:
            ay = abs(float(y))
            x_le = wing_x_le(ay)
            chord = x_le - x_te_cove
            px = x_te_cove + xl * chord
            pz = zl * chord
            py = np.full_like(px, float(y))
            ring = np.column_stack([px, py, pz])
            u_span = (1.0 - ay / 5.15) if side == "left" else (ay / 5.15)
            v_chord = xl.copy()  # 0 at TE, 1 at LE
            if sgn < 0:
                ring = ring[::-1]
                v_chord = v_chord[::-1]
            sections.append(ring)
            uv_r = np.column_stack([np.full(len(ring) + 1, u_span), np.concatenate([v_chord, v_chord[0:1]])])
            uv_sections.append(uv_r)
        v, f, uv = loft_sections_uv(sections, uv_sections=uv_sections, cap_start=True, cap_end=True, closed_ring=True)
        results.append(write_obj_with_normals(out_dir / f"wing_{side}.obj", v, f, f"wing_{side}", uvs=uv))

        # 2. Sculpted Swept-Upward VTX-E Blended Winglet (|y| = 5.15 .. 5.65 m, z = 0 .. +0.52 m)
        n_wl = 12
        sec_wl = []
        uv_wl = []
        x_le_tip = wing_x_le(5.15)
        for k in range(n_wl):
            t = k / float(n_wl - 1)
            # Smooth quarter-ellipse transition curving cleanly upward like VTX-E winglets
            ang = t * math.pi * 0.47
            dy = 0.48 * math.sin(ang)
            dz = 0.54 * (1.0 - math.cos(ang))
            y = sgn * (5.15 + dy)
            chord = 1.22 * (1.0 - 0.66 * t)
            x_le_local = x_le_tip - 0.68 * (t**1.15)
            x_te_local = x_le_local - chord
            # Rotate local airfoil cross-section normal along the winglet curve
            px = x_te_local + xl * chord
            py_loc = -sgn * zl * chord * math.sin(ang) + y
            pz_loc = zl * chord * math.cos(ang) + dz
            ring = np.column_stack([px, py_loc, pz_loc])
            v_c = xl.copy()
            if sgn < 0:
                ring = ring[::-1]
                v_c = v_c[::-1]
            sec_wl.append(ring)
            uv_wl.append(np.column_stack([np.full(len(ring) + 1, t), np.concatenate([v_c, v_c[0:1]])]))
        v, f, uv = loft_sections_uv(sec_wl, uv_sections=uv_wl, cap_start=True, cap_end=True, closed_ring=True)
        results.append(write_obj_with_normals(out_dir / f"wingtip_{side}.obj", v, f, f"wingtip_{side}", uvs=uv))

        # Glowing VTX Solar-Amber/Cyan edge-lit strip along winglet leading edge
        sec_wg = []
        for k in range(n_wl):
            t = k / float(n_wl - 1)
            ang = t * math.pi * 0.47
            y = sgn * (5.15 + 0.48 * math.sin(ang))
            dz = 0.54 * (1.0 - math.cos(ang))
            x_le_local = x_le_tip - 0.68 * (t**1.15)
            sec_wg.append(superellipse_ring(x_le_local + 0.015, y, dz, 0.022, 0.022, 0.022, 2.2, 2.2, 10))
        v, f, uv = loft_sections_uv(sec_wg, cap_start=True, cap_end=True)
        results.append(write_obj_with_normals(out_dir / f"winglet_glow_{side[0]}.obj", v, f, f"winglet_glow_{side[0]}", uvs=uv))

        # 3. ZERO-GAP Aileron (hinge at x=0 in ail_body [x=-0.76], rounded LE extends to +0.048 inside wing cove!)
        x_ail, z_ail = control_surface_profile(chord=0.34, le_overhang=0.048, half_thick=0.042)
        ys_ail = np.linspace(-1.13, 1.13, 8)
        sec_ail, uv_ail = [], []
        for y in ys_ail:
            ring = np.column_stack([x_ail, np.full_like(x_ail, float(y)), z_ail])
            u_a = (float(y) + 1.13) / 2.26
            v_a = (x_ail - (-0.34)) / (0.048 - (-0.34))
            sec_ail.append(ring)
            uv_ail.append(np.column_stack([np.full(len(ring) + 1, u_a), np.concatenate([v_a, v_a[0:1]])]))
        v, f, uv = loft_sections_uv(sec_ail, uv_sections=uv_ail, cap_start=True, cap_end=True, closed_ring=True)
        results.append(write_obj_with_normals(out_dir / f"aileron_{side}.obj", v, f, f"aileron_{side}", uvs=uv))

        # 4. ZERO-GAP Flap (hinge at x=0 in flap_body [x=-0.76], rounded LE extends to +0.048 inside wing cove!)
        x_flp, z_flp = control_surface_profile(chord=0.38, le_overhang=0.048, half_thick=0.050)
        ys_flp = np.linspace(-1.03, 1.03, 8)
        sec_flp, uv_flp = [], []
        for y in ys_flp:
            ring = np.column_stack([x_flp, np.full_like(x_flp, float(y)), z_flp])
            u_f = (float(y) + 1.03) / 2.06
            v_f = (x_flp - (-0.38)) / (0.048 - (-0.38))
            sec_flp.append(ring)
            uv_flp.append(np.column_stack([np.full(len(ring) + 1, u_f), np.concatenate([v_f, v_f[0:1]])]))
        v, f, uv = loft_sections_uv(sec_flp, uv_sections=uv_flp, cap_start=True, cap_end=True, closed_ring=True)
        results.append(write_obj_with_normals(out_dir / f"flap_{side}.obj", v, f, f"flap_{side}", uvs=uv))

        # 5. Aerodynamic Under-Wing Flap-Track & Aileron-Actuator Hinge Canoes (4 per wing, bridging the hinge seam)
        hc_v, hc_f, hc_uv, off = [], [], [], 0
        for ay_h in (1.15, 2.25, 3.30, 4.50):
            y_h = sgn * ay_h
            sec_hc = []
            for tx in np.linspace(0.0, 1.0, 7):
                xh = -0.46 - 0.44 * tx
                rad = 0.032 * math.sin(math.pi * max(0.05, min(0.95, tx))) ** 0.75
                sec_hc.append(superellipse_ring(xh, y_h, -0.055, rad * 0.75, rad * 0.9, rad, 2.2, 2.2, 12))
            vv, ff, uvv = loft_sections_uv(sec_hc, cap_start=True, cap_end=True)
            hc_v.append(vv); hc_f.append(ff + off); hc_uv.append(uvv); off += len(vv)
        results.append(
            write_obj_with_normals(
                out_dir / f"wing_hinges_{side[0]}.obj",
                np.vstack(hc_v),
                np.vstack(hc_f),
                f"wing_hinges_{side[0]}",
                uvs=np.vstack(hc_uv),
            )
        )

        # 6. Streamlined VTX Wing Bracing Strut (airfoil profile, ~0.10 m chord)
        p0 = np.array([0.15, sgn * 0.60, -0.44])
        p1 = np.array([0.15, sgn * 2.85, 0.66])
        axis_yz = (p1 - p0) / np.linalg.norm(p1 - p0)
        n_yz = np.array([0.0, -axis_yz[2], axis_yz[1]])
        sec_st = []
        angs = np.linspace(0.0, 2.0 * math.pi, 18, endpoint=False)
        for t in np.linspace(0.0, 1.0, 8):
            c = p0 + t * (p1 - p0)
            ring = np.zeros((18, 3), dtype=np.float64)
            for k, ang in enumerate(angs):
                dx = 0.052 * math.cos(ang)
                dn = 0.016 * math.sin(ang) * (1.0 - 0.32 * math.cos(ang))
                ring[k] = c + np.array([dx, 0.0, 0.0]) + dn * n_yz
            sec_st.append(ring)
        v, f, uv = loft_sections_uv(sec_st, cap_start=True, cap_end=True)
        results.append(write_obj_with_normals(out_dir / f"strut_{side}.obj", v, f, f"strut_{side}", uvs=uv))

    return results


def build_tail(out_dir: Path) -> list[dict]:
    """ZERO-GAP NACA 0012 H-stab + flush elevator, and vertical-cove V-stab + flush rudder."""
    results = []
    xl, zl = naca_4digit(0.0, 0.0, 0.12, n_pts=24)

    # 1. H-stab (span 3.40 m, straight trailing edge right at elevator hinge cove x=-0.45 m!)
    ys = np.linspace(-1.70, 1.70, 14)
    sec_h, uv_h = [], []
    x_te_h = -0.45
    for y in ys:
        t = abs(float(y)) / 1.70
        x_le_h = 0.56 - 0.36 * t  # sleek swept-back VTX trapezoidal stabilizer
        chord = x_le_h - x_te_h
        px = x_te_h + xl * chord
        pz = zl * chord
        py = np.full_like(px, float(y))
        ring = np.column_stack([px, py, pz])
        sec_h.append(ring)
        u_h = (float(y) + 1.70) / 3.40
        uv_h.append(np.column_stack([np.full(len(ring) + 1, u_h), np.concatenate([xl, xl[0:1]])]))
    v, f, uv = loft_sections_uv(sec_h, uv_sections=uv_h, cap_start=True, cap_end=True, closed_ring=True)
    results.append(write_obj_with_normals(out_dir / "h_stab.obj", v, f, "h_stab", uvs=uv))

    # 2. ZERO-GAP Elevator (hinge at x=0 in elev_body [x=-0.46], rounded LE at +0.038 tucked inside cove!)
    sec_el, uv_el = [], []
    for y in np.linspace(-1.64, 1.64, 10):
        t = abs(float(y)) / 1.64
        c_el = 0.36 * (1.0 - 0.20 * t)
        x_e, z_e = control_surface_profile(chord=c_el, le_overhang=0.038, half_thick=0.038 * (1.0 - 0.25 * t))
        ring = np.column_stack([x_e, np.full_like(x_e, float(y)), z_e])
        u_e = (float(y) + 1.64) / 3.28
        v_e = (x_e - (-c_el)) / (0.038 - (-c_el))
        sec_el.append(ring)
        uv_el.append(np.column_stack([np.full(len(ring) + 1, u_e), np.concatenate([v_e, v_e[0:1]])]))
    v, f, uv = loft_sections_uv(sec_el, uv_sections=uv_el, cap_start=True, cap_end=True, closed_ring=True)
    results.append(write_obj_with_normals(out_dir / "elevator.obj", v, f, "elevator", uvs=uv))

    # 3. V-stab (height 1.58 m, strictly VERTICAL hinge cove at x=-0.805 m matching rud_body at x=-0.82!)
    zs = np.linspace(0.0, 1.58, 14)
    sec_v, uv_v = [], []
    x_te_v = -0.805
    tan_sweep = math.tan(math.radians(31.0))
    for z in zs:
        t = float(z) / 1.58
        x_le_v = 0.68 - float(z) * tan_sweep
        chord = x_le_v - x_te_v
        px = x_te_v + xl * chord
        py = zl * chord
        pz = np.full_like(px, float(z))
        ring = np.column_stack([px, py, pz])
        sec_v.append(ring)
        uv_v.append(np.column_stack([np.full(len(ring) + 1, t), np.concatenate([xl, xl[0:1]])]))
    v, f, uv = loft_sections_uv(sec_v, uv_sections=uv_v, cap_start=True, cap_end=True, closed_ring=True)
    results.append(write_obj_with_normals(out_dir / "v_stab.obj", v, f, "v_stab", uvs=uv))

    # 4. ZERO-GAP Rudder (hinge at x=0 in rud_body [x=-0.82], rounded LE at +0.038 tucked inside vertical cove!)
    sec_rud, uv_rud = [], []
    for z in np.linspace(0.0, 1.52, 10):
        t = float(z) / 1.52
        c_rud = 0.40 * (1.0 - 0.28 * t)
        x_r, y_r = control_surface_profile(chord=c_rud, le_overhang=0.038, half_thick=0.036 * (1.0 - 0.25 * t))
        ring = np.column_stack([x_r, y_r, np.full_like(x_r, float(z))])
        v_r = (x_r - (-c_rud)) / (0.038 - (-c_rud))
        sec_rud.append(ring)
        uv_rud.append(np.column_stack([np.full(len(ring) + 1, t), np.concatenate([v_r, v_r[0:1]])]))
    v, f, uv = loft_sections_uv(sec_rud, uv_sections=uv_rud, cap_start=True, cap_end=True, closed_ring=True)
    results.append(write_obj_with_normals(out_dir / "rudder.obj", v, f, "rudder", uvs=uv))

    return results


def build_propeller(out_dir: Path) -> list[dict]:
    """Sleek parabolic VTX carbon spinner + glowing amber collar ring + scimitar twisted blades."""
    results = []

    # 1. Elongated parabolic spinner (length 0.36 m, base radius 0.18 m)
    xs = np.linspace(0.0, 0.36, 18)
    sec_sp = []
    for x in xs:
        t = float(x) / 0.36
        r = 0.18 * math.sqrt(max(1e-4, 1.0 - t**1.55))
        sec_sp.append(superellipse_ring(float(x), 0.0, 0.0, r, r, r, 2.0, 2.0, 28))
    v, f, uv = loft_sections_uv(sec_sp, cap_start=True, cap_end=True)
    results.append(write_obj_with_normals(out_dir / "prop_spinner.obj", v, f, "prop_spinner", uvs=uv))

    # 2. Glowing VTX Solar-Amber collar ring around spinner base
    sec_sr = []
    for x in (0.015, 0.055):
        t = x / 0.36
        r = 0.183 * math.sqrt(max(1e-4, 1.0 - t**1.55))
        sec_sr.append(superellipse_ring(x, 0.0, 0.0, r, r, r, 2.0, 2.0, 28))
    v, f, uv = loft_sections_uv(sec_sr, cap_start=True, cap_end=True)
    results.append(write_obj_with_normals(out_dir / "prop_spinner_ring.obj", v, f, "prop_spinner_ring", uvs=uv))

    # 3. 2 twisted scimitar-swept carbon blades
    xl, zl = naca_4digit(0.02, 0.4, 0.12, n_pts=20)
    rs = np.linspace(0.12, 0.95, 16)
    for b_idx, sgn in ((1, 1.0), (2, -1.0)):
        sec_b = []
        for r in rs:
            t = (float(r) - 0.12) / (0.95 - 0.12)
            chord = 0.175 * (0.62 + 0.58 * math.sin(math.pi * (0.14 + 0.76 * t)))
            pitch = math.radians(40.0 - 25.0 * t)
            scimitar_sweep = 0.045 * (t**2.2) * sgn
            bx = (xl - 0.5) * chord
            by = zl * chord
            rx = bx * math.cos(pitch) - by * math.sin(pitch)
            ry = bx * math.sin(pitch) + by * math.cos(pitch) + scimitar_sweep
            rz = np.full_like(rx, sgn * float(r))
            ring = np.column_stack([rx, ry, rz])
            if sgn < 0:
                ring = ring[::-1]
            sec_b.append(ring)
        v, f, uv = loft_sections_uv(sec_b, cap_start=True, cap_end=True)
        results.append(write_obj_with_normals(out_dir / f"prop_blade_{b_idx}.obj", v, f, f"prop_blade_{b_idx}", uvs=uv))

    return results


def build_gear_and_stripes(out_dir: Path) -> list[dict]:
    """Sculpted VTX wheel spats, glowing cyan/amber rim halos, aero gear legs & flush glowing contour rails."""
    results = []

    # 1. Sleek razor-tailed VTX aerodynamic wheel spats + glowing cyan arch accents
    for name, length, r_max in (("wheel_pant_nose", 0.58, 0.125), ("wheel_pant_l", 0.68, 0.145), ("wheel_pant_r", 0.68, 0.145)):
        xs = np.linspace(-length * 0.58, length * 0.42, 16)
        sec_wp = []
        for x in xs:
            t = (float(x) + length * 0.58) / length
            scale = math.sin(math.pi * min(0.99, max(0.01, t))) ** 0.72
            z_off = 0.05 - 0.03 * (1.0 - t)
            sec_wp.append(superellipse_ring(float(x), 0.0, z_off, r_max * 0.84 * scale, r_max * 1.05 * scale, r_max * 0.48 * scale, 2.4, 2.8, 22))
        v, f, uv = loft_sections_uv(sec_wp, cap_start=True, cap_end=True)
        results.append(write_obj_with_normals(out_dir / f"{name}.obj", v, f, name, uvs=uv))

        # Glowing Electric-Cyan aero edge stripe hugging the wheel spat
        stripe_name = name.replace("wheel_pant", "wheel_pant_stripe")
        sec_ws = []
        for x in np.linspace(-length * 0.52, length * 0.36, 12):
            t = (float(x) + length * 0.58) / length
            scale = math.sin(math.pi * min(0.98, max(0.02, t))) ** 0.72
            z_off = 0.055 - 0.03 * (1.0 - t)
            sec_ws.append(superellipse_ring(float(x), 0.0, z_off, r_max * 0.88 * scale, 0.016, 0.016, 2.4, 2.4, 14))
        v, f, uv = loft_sections_uv(sec_ws, cap_start=True, cap_end=True)
        results.append(write_obj_with_normals(out_dir / f"{stripe_name}.obj", v, f, stripe_name, uvs=uv))

    # 2. Glowing VTX Solar-Amber wheel rim halo rings (exact JS-Nevaldi & VTX Brand signature!)
    for name, r_ring in (("wheel_halo_nose", 0.125), ("wheel_halo_main", 0.148)):
        hv, hf, huv, off = [], [], [], 0
        for y_side in (-0.072, 0.072):
            angs = np.linspace(0.0, 2.0 * math.pi, 28, endpoint=False)
            sec_ring = []
            for a in angs:
                cx, cz = r_ring * math.cos(a), r_ring * math.sin(a)
                # Circular tube cross-section around rim
                tube_angs = np.linspace(0.0, 2.0 * math.pi, 8, endpoint=False)
                ring_pts = []
                for ta in tube_angs:
                    dr = 0.011 * math.cos(ta)
                    dy = 0.009 * math.sin(ta)
                    ring_pts.append([(r_ring + dr) * math.cos(a), y_side + dy, (r_ring + dr) * math.sin(a)])
                sec_ring.append(np.array(ring_pts))
            sec_ring.append(sec_ring[0].copy())
            vv, ff, uvv = loft_sections_uv(sec_ring, cap_start=False, cap_end=False)
            hv.append(vv); hf.append(ff + off); huv.append(uvv); off += len(vv)
        results.append(
            write_obj_with_normals(
                out_dir / f"{name}.obj",
                np.vstack(hv),
                np.vstack(hf),
                name,
                uvs=np.vstack(huv),
            )
        )

    # 3. Sculpted aerodynamic main gear legs (swept aft & wide 3.04m track to bolt cleanly into hubs at x=-0.38, y=+-1.52, z=-0.93)
    for side, sgn in (("l", 1.0), ("r", -1.0)):
        sec_leg = []
        angs = np.linspace(0.0, 2.0 * math.pi, 14, endpoint=False)
        for t in np.linspace(0.0, 1.0, 10):
            tf = float(t)
            x_c = -0.22 - 0.16 * tf
            y_c = sgn * (0.42 + 1.10 * tf)
            z_c = -0.46 - 0.47 * (tf ** 1.15)
            hx = 0.068 * (1.0 - 0.26 * tf)
            ht = 0.015 * (1.0 - 0.18 * tf)
            ring = np.zeros((14, 3), dtype=np.float64)
            for k, ang in enumerate(angs):
                ca, sa = math.cos(ang), math.sin(ang)
                dx = hx * math.copysign(abs(ca) ** 0.5, ca)
                dz = ht * math.copysign(abs(sa) ** 0.5, sa)
                ring[k] = [x_c + dx, y_c, z_c + dz]
            sec_leg.append(ring)
        v, f, uv = loft_sections_uv(sec_leg, cap_start=True, cap_end=True)
        results.append(write_obj_with_normals(out_dir / f"main_gear_leg_{side}.obj", v, f, f"main_gear_leg_{side}", uvs=uv))

    # 4. Flush Glowing Electric-Cyan Fuselage Contour Light-Rails (computed directly on _fuselage_dims so ZERO clipping!)
    for side, sgn in (("l", 1.0), ("r", -1.0)):
        xs = np.linspace(-4.70, 1.50, 32)
        sec_st = []
        for x in xs:
            hw, ht, hb, zc, pt, pb, chine = _fuselage_dims(float(x))
            t = (float(x) + 4.70) / (1.50 + 4.70)
            # Sweeping JS-Nevaldi light contour along the lower chine
            sa = -0.32 + 0.24 * math.sin(math.pi * min(1.0, t * 1.1))
            ca = math.sqrt(max(0.01, 1.0 - sa * sa))
            p = pt if sa >= 0 else pb
            hh = ht if sa >= 0 else hb
            w_boost = 1.0 + chine * math.exp(-((sa + 0.12) / 0.35) ** 2)
            y_surf = sgn * (hw * w_boost * (ca ** (2.0 / p)) + 0.014)
            z_surf = zc + hh * math.copysign(abs(sa) ** (2.0 / p), sa)
            sec_st.append(superellipse_ring(float(x), y_surf, z_surf, 0.012, 0.015, 0.015, 2.2, 2.2, 10))
        v, f, uv = loft_sections_uv(sec_st, cap_start=True, cap_end=True)
        results.append(write_obj_with_normals(out_dir / f"fuselage_stripe_{side}.obj", v, f, f"fuselage_stripe_{side}", uvs=uv))

    return results


def build_vtx_livery_accents(out_dir: Path) -> list[dict]:
    """VTX JS signature sculptural accents: hood chevron, dorsal aero scoop, glowing V-stab LE blade, canopy frame, chrome detail."""
    results = []

    # 1. Sculpted hollow twin-arm VTX metallic-amber V-chevron emblem on upper cowling deck
    ch_v, ch_f, ch_uv, off = [], [], [], 0
    for sgn in (1.0, -1.0):
        sec_arm = []
        for x in np.linspace(1.72, 2.38, 10):
            t = (float(x) - 1.72) / (2.38 - 1.72)
            y_arm = sgn * (0.24 * (1.0 - 0.92 * t))
            z_top = 0.51 - 0.28 * t
            sec_arm.append(superellipse_ring(float(x), y_arm, z_top, 0.022, 0.012, 0.010, 2.6, 2.6, 10))
        vv, ff, uvv = loft_sections_uv(sec_arm, cap_start=True, cap_end=True)
        ch_v.append(vv); ch_f.append(ff + off); ch_uv.append(uvv); off += len(vv)
    results.append(
        write_obj_with_normals(
            out_dir / "vtx_nose_chevron.obj", np.vstack(ch_v), np.vstack(ch_f), "vtx_nose_chevron", uvs=np.vstack(ch_uv)
        )
    )

    # 2. Glowing VTX Electric-Cyan vertical stabilizer leading-edge light blade
    sec_vs = []
    tan_sweep = math.tan(math.radians(31.0))
    for z in np.linspace(0.08, 1.56, 12):
        x_le = 0.68 - float(z) * tan_sweep
        sec_vs.append(superellipse_ring(x_le + 0.005, 0.0, float(z), 0.022, 0.024, 0.024, 2.2, 2.2, 12))
    v, f, uv = loft_sections_uv(sec_vs, cap_start=True, cap_end=True)
    results.append(write_obj_with_normals(out_dir / "vstab_accent.obj", v, f, "vstab_accent", uvs=uv))

    # 3. Sleek metallic canopy A-pillars (anchored flush into lowered glare shield) & B-pillars
    cf_v, cf_f, cf_uv, off = [], [], [], 0
    for y_pil in (-0.42, 0.0, 0.42):
        p0 = superellipse_ring(1.16, y_pil * 1.06, 0.21, 0.013, 0.013, 0.013, 2.2, 2.2, 10)
        p1 = superellipse_ring(0.72, y_pil * 1.15, 0.72, 0.014, 0.014, 0.014, 2.2, 2.2, 10)
        vv, ff, uvv = loft_sections_uv([p0, p1], cap_start=True, cap_end=True)
        cf_v.append(vv); cf_f.append(ff + off); cf_uv.append(uvv); off += len(vv)
    for y_b in (-0.62, 0.62):
        p0 = superellipse_ring(-0.05, y_b, 0.18, 0.016, 0.016, 0.016, 2.2, 2.2, 10)
        p1 = superellipse_ring(-0.05, y_b * 0.96, 0.70, 0.016, 0.016, 0.016, 2.2, 2.2, 10)
        vv, ff, uvv = loft_sections_uv([p0, p1], cap_start=True, cap_end=True)
        cf_v.append(vv); cf_f.append(ff + off); cf_uv.append(uvv); off += len(vv)
    results.append(
        write_obj_with_normals(
            out_dir / "canopy_frame.obj", np.vstack(cf_v), np.vstack(cf_f), "canopy_frame", uvs=np.vstack(cf_uv)
        )
    )

    # 4. Twin curved brushed-titanium exhaust stacks under cowling
    ex_v, ex_f, ex_uv, off = [], [], [], 0
    for ys in (-0.17, 0.17):
        s0 = superellipse_ring(1.75, ys, -0.52, 0.026, 0.026, 0.026, 2.0, 2.0, 12)
        s1 = superellipse_ring(1.26, ys * 1.12, -0.60, 0.026, 0.026, 0.026, 2.0, 2.0, 12)
        vv, ff, uvv = loft_sections_uv([s0, s1], cap_start=True, cap_end=True)
        ex_v.append(vv); ex_f.append(ff + off); ex_uv.append(uvv); off += len(vv)
    results.append(
        write_obj_with_normals(
            out_dir / "exhaust_pipes.obj", np.vstack(ex_v), np.vstack(ex_f), "exhaust_pipes", uvs=np.vstack(ex_uv)
        )
    )

    # 5. Under-wing L-shaped pitot probe
    p0 = superellipse_ring(0.10, 2.20, 0.56, 0.008, 0.008, 0.008, 2.0, 2.0, 8)
    p1 = superellipse_ring(0.10, 2.20, 0.44, 0.008, 0.008, 0.008, 2.0, 2.0, 8)
    v1, f1, uv1 = loft_sections_uv([p0, p1], cap_start=True, cap_end=True)
    p2 = superellipse_ring(0.10, 2.20, 0.44, 0.007, 0.007, 0.007, 2.0, 2.0, 8)
    p3 = superellipse_ring(0.32, 2.20, 0.44, 0.005, 0.005, 0.005, 2.0, 2.0, 8)
    v2, f2, uv2 = loft_sections_uv([p2, p3], cap_start=True, cap_end=True)
    results.append(
        write_obj_with_normals(
            out_dir / "pitot_tube.obj", np.vstack([v1, v2]), np.vstack([f1, f2 + len(v1)]), "pitot_tube", uvs=np.vstack([uv1, uv2])
        )
    )

    # 6. Swept blade VHF comms antenna
    a0 = superellipse_ring(-1.25, 0.0, 0.62, 0.012, 0.025, 0.025, 2.2, 2.2, 10)
    a1 = superellipse_ring(-1.55, 0.0, 0.94, 0.008, 0.015, 0.015, 2.2, 2.2, 10)
    v, f, uv = loft_sections_uv([a0, a1], cap_start=True, cap_end=True)
    results.append(write_obj_with_normals(out_dir / "vhf_antenna.obj", v, f, "vhf_antenna", uvs=uv))

    # 7. Sculpted VTX Wing-Root Center Spine & Aero Roof Scoop (blends high wing smoothly into cabin roof)
    sec_wr = []
    for x, hw, hh, zc in [
        (-1.15, 0.22, 0.05, 0.62),
        (-0.72, 0.56, 0.09, 0.66),
        (0.05, 0.62, 0.11, 0.68),
        (0.74, 0.54, 0.08, 0.66),
        (0.95, 0.26, 0.04, 0.63),
    ]:
        sec_wr.append(superellipse_ring(x, 0.0, zc, hw, hh, hh * 0.6, 2.6, 2.6, 18))
    v, f, uv = loft_sections_uv(sec_wr, cap_start=True, cap_end=True)
    results.append(write_obj_with_normals(out_dir / "wing_root_fairing.obj", v, f, "wing_root_fairing", uvs=uv))

    return results


def verify_meshes_in_mujoco(out_dir: Path, entries: list[dict]) -> None:
    """Load every generated .obj in MuJoCo to guarantee zero degenerate/invalid meshes."""
    asset_lines = [f'<mesh name="m_{i}" file="{e["file"]}" inertia="shell"/>' for i, e in enumerate(entries)]
    geom_lines = [f'<geom type="mesh" mesh="m_{i}" contype="0" conaffinity="0" mass="0"/>' for i in range(len(entries))]
    xml = (
        f'<mujoco><compiler meshdir="{out_dir.as_posix()}" angle="radian"/>'
        f'<asset>{"".join(asset_lines)}</asset>'
        f'<worldbody>{"".join(geom_lines)}</worldbody></mujoco>'
    )
    mujoco.MjModel.from_xml_string(xml)


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent.parent
    out_dir = repo_root / "assets" / "luna" / "meshes"
    out_dir.mkdir(parents=True, exist_ok=True)

    entries: list[dict] = []
    entries.append(build_fuselage(out_dir))
    entries.extend(build_cowling(out_dir))
    entries.extend(build_windshield_and_cockpit(out_dir))
    entries.extend(build_wings_and_surfaces(out_dir))
    entries.extend(build_tail(out_dir))
    entries.extend(build_propeller(out_dir))
    entries.extend(build_gear_and_stripes(out_dir))
    entries.extend(build_vtx_livery_accents(out_dir))

    verify_meshes_in_mujoco(out_dir, entries)

    manifest = {
        "aircraft": "VTX JS - Luna",
        "coordinate_system": "+X forward, +Y left, +Z up (meters)",
        "mesh_count": len(entries),
        "meshes": entries,
    }
    manifest_path = out_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Generated and verified {len(entries)} UV-mapped VTX JS meshes in {out_dir}")


if __name__ == "__main__":
    main()
