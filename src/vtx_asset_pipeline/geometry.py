"""Pure Python + NumPy procedural Z-up 3D mesh generators for VTX Spec-First Asset Pipeline.

ZERO Blender dependency. Every generator returns a dictionary mapping material name
to `MeshData` (vertices, normals, UVs, CCW triangle indices in body-local VTX Z-up metres:
+X forward, +Y port/left, +Z up).
"""
from __future__ import annotations

from dataclasses import dataclass
import math
from typing import Any

import numpy as np


@dataclass
class MeshData:
    """Indexed triangle mesh in body-local VTX Z-up coordinates (metres)."""

    positions: np.ndarray  # (N, 3) float32
    normals: np.ndarray  # (N, 3) float32
    uvs: np.ndarray  # (N, 2) float32
    indices: np.ndarray  # (3*T,) uint32

    def __post_init__(self) -> None:
        self.positions = np.ascontiguousarray(self.positions, dtype=np.float32)
        self.normals = np.ascontiguousarray(self.normals, dtype=np.float32)
        self.uvs = np.ascontiguousarray(self.uvs, dtype=np.float32)
        self.indices = np.ascontiguousarray(self.indices, dtype=np.uint32)
        if self.positions.ndim != 2 or self.positions.shape[1] != 3:
            raise ValueError(f"positions must be (N, 3), got {self.positions.shape}")
        if self.normals.shape != self.positions.shape:
            raise ValueError(f"normals shape {self.normals.shape} != positions {self.positions.shape}")
        if self.uvs.shape != (self.positions.shape[0], 2):
            raise ValueError(f"uvs shape {self.uvs.shape} invalid for N={self.positions.shape[0]}")
        if self.indices.ndim != 1 or len(self.indices) % 3 != 0:
            raise ValueError(f"indices must be 1D multiple of 3, got {self.indices.shape}")
        if not np.isfinite(self.positions).all() or not np.isfinite(self.normals).all():
            raise ValueError("Non-finite vertex positions or normals detected")


def merge_meshes(meshes: list[MeshData]) -> MeshData:
    """Concatenate multiple MeshData objects into one."""
    if not meshes:
        return MeshData(
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 2), dtype=np.float32),
            np.zeros((0,), dtype=np.uint32),
        )
    if len(meshes) == 1:
        return meshes[0]
    pos_list, nrm_list, uv_list, idx_list = [], [], [], []
    offset = 0
    for m in meshes:
        if len(m.positions) == 0 or len(m.indices) == 0:
            continue
        pos_list.append(m.positions)
        nrm_list.append(m.normals)
        uv_list.append(m.uvs)
        idx_list.append(m.indices + np.uint32(offset))
        offset += len(m.positions)
    if not pos_list:
        return MeshData(
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 2), dtype=np.float32),
            np.zeros((0,), dtype=np.uint32),
        )
    return MeshData(
        np.concatenate(pos_list, axis=0),
        np.concatenate(nrm_list, axis=0),
        np.concatenate(uv_list, axis=0),
        np.concatenate(idx_list, axis=0),
    )


def merge_material_buckets(buckets: list[dict[str, MeshData]]) -> dict[str, MeshData]:
    """Merge a list of `{material_name: MeshData}` dicts into one unified dict."""
    grouped: dict[str, list[MeshData]] = {}
    for bucket in buckets:
        for mat, mesh in bucket.items():
            if len(mesh.indices) > 0:
                grouped.setdefault(mat, []).append(mesh)
    return {mat: merge_meshes(ms) for mat, ms in grouped.items()}


def _compute_flat_or_smooth_normals(
    positions: np.ndarray, indices: np.ndarray, smooth: bool = True
) -> np.ndarray:
    """Compute area-weighted vertex normals from triangle soup."""
    pos = positions.astype(np.float64)
    tris = indices.reshape(-1, 3)
    v0 = pos[tris[:, 0]]
    v1 = pos[tris[:, 1]]
    v2 = pos[tris[:, 2]]
    fn = np.cross(v1 - v0, v2 - v0)
    if smooth:
        vn = np.zeros_like(pos)
        np.add.at(vn, tris[:, 0], fn)
        np.add.at(vn, tris[:, 1], fn)
        np.add.at(vn, tris[:, 2], fn)
    else:
        vn = np.zeros_like(pos)
        vn[tris[:, 0]] = fn
        vn[tris[:, 1]] = fn
        vn[tris[:, 2]] = fn
    norms = np.linalg.norm(vn, axis=1, keepdims=True)
    safe = np.where(norms > 1e-12, norms, 1.0)
    vn = np.where(norms > 1e-12, vn / safe, np.array([0.0, 0.0, 1.0]))
    return vn.astype(np.float32)


def _mesh_from_quad_grid(
    pts: np.ndarray,
    uvs: np.ndarray,
    normals: np.ndarray | None = None,
    mask: np.ndarray | None = None,
    flip_winding: bool = False,
) -> MeshData:
    """Build MeshData from a structured (M, K, 3) point grid and (M, K, 2) UVs.

    Default CCW triangle order for cell (i, j) is:
        (i, j) -> (i+1, j) -> (i+1, j+1)  and  (i, j) -> (i+1, j+1) -> (i, j+1)
    which yields normal along dP/di x dP/dj.
    """
    m, k, _ = pts.shape
    ii, jj = np.meshgrid(np.arange(m - 1), np.arange(k - 1), indexing="ij")
    if mask is not None:
        keep = mask.astype(bool)
        ii = ii[keep]
        jj = jj[keep]
    else:
        ii = ii.ravel()
        jj = jj.ravel()
    if len(ii) == 0:
        return MeshData(
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 2), dtype=np.float32),
            np.zeros((0,), dtype=np.uint32),
        )
    v00 = ii * k + jj
    v10 = (ii + 1) * k + jj
    v11 = (ii + 1) * k + (jj + 1)
    v01 = ii * k + (jj + 1)
    if flip_winding:
        t1 = np.stack([v00, v11, v10], axis=1)
        t2 = np.stack([v00, v01, v11], axis=1)
    else:
        t1 = np.stack([v00, v10, v11], axis=1)
        t2 = np.stack([v00, v11, v01], axis=1)
    idx_raw = np.concatenate([t1, t2], axis=0).astype(np.uint32)

    # Compact to only referenced vertices (keeps bounds & buffer sizes minimal)
    used, inv = np.unique(idx_raw, return_inverse=True)
    flat_pos = pts.reshape(-1, 3)[used]
    flat_uv = uvs.reshape(-1, 2)[used]
    comp_idx = inv.ravel().astype(np.uint32)
    if normals is not None:
        flat_nrm = normals.reshape(-1, 3)[used]
    else:
        flat_nrm = _compute_flat_or_smooth_normals(flat_pos, comp_idx, smooth=True)
    return MeshData(flat_pos, flat_nrm, flat_uv, comp_idx)


# ---------------------------------------------------------------------------
# Exact Myring (1976) 3-Segment Laminar Torpedo Profile
# ---------------------------------------------------------------------------


def myring_radius_and_slope(
    s: np.ndarray,
    length_m: float = 4.8,
    max_diameter_m: float = 0.8,
    nose_length_a_m: float = 1.632,
    nose_exponent_n: float = 1.45,
    midbody_length_b_m: float = 0.48,
    tail_length_c_m: float = 2.688,
    tail_half_angle_deg: float = 10.0,
) -> tuple[np.ndarray, np.ndarray]:
    """Evaluate exact 3-segment Myring radius r(s) and derivative dr/ds."""
    s_arr = np.asarray(s, dtype=np.float64)
    r_max = 0.5 * float(max_diameter_m)
    a = float(nose_length_a_m)
    b = float(midbody_length_b_m)
    c = float(tail_length_c_m)
    n = float(nose_exponent_n)
    tan_th = math.tan(math.radians(float(tail_half_angle_deg)))

    r = np.zeros_like(s_arr)
    dr = np.zeros_like(s_arr)

    # Segment 1: Nose (0 <= s <= a)
    m_nose = (s_arr > 0.0) & (s_arr <= a)
    if np.any(m_nose):
        sn = s_arr[m_nose]
        xi = (sn - a) / a  # in (-1, 0]
        base = np.clip(1.0 - xi * xi, 1e-12, 1.0)
        r[m_nose] = r_max * (base ** (1.0 / n))
        dr[m_nose] = r_max * (1.0 / n) * (base ** (1.0 / n - 1.0)) * (-2.0 * xi / a)

    # Nose tip slope limit (s == 0): normal points straight +X
    dr[s_arr <= 0.0] = 1e6

    # Segment 2: Parallel cylindrical midbody (a < s <= a + b)
    m_mid = (s_arr > a) & (s_arr <= a + b)
    r[m_mid] = r_max
    dr[m_mid] = 0.0

    # Segment 3: Cubic tail (a + b < s <= L)
    m_tail = (s_arr > a + b) & (s_arr <= length_m)
    if np.any(m_tail):
        u = s_arr[m_tail] - (a + b)
        c2 = 3.0 * r_max / (c * c) - tan_th / c
        c3 = 2.0 * r_max / (c * c * c) - tan_th / (c * c)
        r_tail = r_max - c2 * (u * u) + c3 * (u * u * u)
        r[m_tail] = np.clip(r_tail, 0.0, r_max)
        dr[m_tail] = -2.0 * c2 * u + 3.0 * c3 * (u * u)

    return r, dr


def _canopy_half_angle(
    s: np.ndarray,
    r: np.ndarray,
    s_min: float = 0.95,
    s_max: float = 2.20,
    max_width_m: float = 0.44,
) -> np.ndarray:
    """Angular half-width (rad from dorsal +Z) of the flush teardrop canopy at station s."""
    half_ang = np.zeros_like(s, dtype=np.float64)
    inside = (s > s_min) & (s < s_max)
    if np.any(inside):
        t = (s[inside] - s_min) / (s_max - s_min)  # 0 at fwd sill, 1 at aft sill
        # Teardrop width envelope: wider forward-mid, tapering smoothly aft
        env = np.sin(math.pi * t) ** 0.72 * (1.0 - 0.14 * t)
        env = env / max(float(np.max(env)), 1e-9)
        y_half = 0.5 * max_width_m * env
        ratio = np.clip(y_half / np.maximum(r[inside], 1e-6), 0.0, 0.92)
        half_ang[inside] = np.arcsin(ratio)
    return half_ang


def myring_hull(
    length_m: float = 4.8,
    max_diameter_m: float = 0.8,
    nose_length_a_m: float = 1.632,
    nose_exponent_n: float = 1.45,
    midbody_length_b_m: float = 0.48,
    tail_length_c_m: float = 2.688,
    tail_half_angle_deg: float = 10.0,
    n_s: int = 80,
    n_phi: int = 64,
    hero_material: str = "MAT_Habilis_TealBlue_Hero",
    belly_material: str = "MAT_Habilis_TealBlue_Deep",
    nose_tip_material: str = "MAT_Habilis_Brushed_Ti",
    nose_ring_material: str = "MAT_Habilis_Cyan_Telemetry",
    collar_recess_material: str = "MAT_Habilis_Forged_Carbon",
    tail_cone_material: str = "MAT_Habilis_Dark_Anodized",
    canopy_cutout: tuple[float, float, float] | None = (0.95, 2.20, 0.44),
    collar_s_range: tuple[float, float] | None = (2.40, 2.95),
    ventral_chines: bool = True,
) -> dict[str, MeshData]:
    """Generate the exact 3-segment Myring hull with optional ventral micro-chines & cutouts."""
    # Build non-uniform station knots capturing all key structural seams cleanly
    key_knots = [0.0, 0.015, 0.04, 0.12, 0.535, 0.560, 0.95, 1.632, 2.112, 2.20, 2.40, 2.95, 3.75, 4.35, length_m]
    base_s = np.linspace(0.0, length_m, n_s + 1)
    s_vals = np.unique(np.round(np.concatenate([base_s, key_knots]), 6))
    s_vals = s_vals[(s_vals >= 0.0) & (s_vals <= length_m)]

    phi_vals = np.linspace(-math.pi, math.pi, n_phi + 1)
    r_1d, dr_1d = myring_radius_and_slope(
        s_vals,
        length_m=length_m,
        max_diameter_m=max_diameter_m,
        nose_length_a_m=nose_length_a_m,
        nose_exponent_n=nose_exponent_n,
        midbody_length_b_m=midbody_length_b_m,
        tail_length_c_m=tail_length_c_m,
        tail_half_angle_deg=tail_half_angle_deg,
    )

    ss, pp = np.meshgrid(s_vals, phi_vals, indexing="ij")
    rr = np.broadcast_to(r_1d[:, None], ss.shape).copy()
    drr = np.broadcast_to(dr_1d[:, None], ss.shape).copy()

    # Subtle recessed seat underneath the forged-carbon gyro collar (prevents z-fighting)
    if collar_s_range is not None:
        c0, c1 = collar_s_range
        in_collar = (ss > c0 + 1e-4) & (ss < c1 - 1e-4)
        rr[in_collar] = np.maximum(rr[in_collar] - 0.004, 0.0)

    # Subtle flush ventral micro-chine rails blended smoothly into bottom tangent (Z >= -R_max)
    if ventral_chines:
        s_env = np.clip((ss - 1.50) / 0.25, 0.0, 1.0) * np.clip((3.20 - ss) / 0.25, 0.0, 1.0)
        chine_l = np.exp(-((pp - (-math.pi / 2.0 + 0.36)) / 0.075) ** 2)
        chine_r = np.exp(-((pp - (-math.pi / 2.0 - 0.36)) / 0.075) ** 2)
        # Micro-chines sit strictly inside R_max = 0.400 m by gently sculpting a 4 mm longitudinal crease
        rr = rr - 0.0045 * s_env * (chine_l + chine_r)

    x = 0.5 * length_m - ss
    y = rr * np.cos(pp)
    z = rr * np.sin(pp)
    pts = np.stack([x, y, z], axis=-1)

    # Analytic outward unit normals: proportional to (dr/ds, cos(phi), sin(phi))
    nx = drr
    ny = np.cos(pp)
    nz = np.sin(pp)
    nlen = np.sqrt(nx * nx + ny * ny + nz * nz)
    nrm = np.stack([nx / nlen, ny / nlen, nz / nlen], axis=-1)
    # Exact nose tip and tail tip normals
    nrm[0, :, :] = [1.0, 0.0, 0.0]
    nrm[-1, :, :] = [-1.0, 0.0, 0.0]

    # Clean cylindrical UVs for Stage 4 texture draping
    u = ss / length_m
    v = (pp + math.pi) / (2.0 * math.pi)
    uvs = np.stack([u, v], axis=-1)

    # Classify each cell (i, j) by its center (s_mid, phi_mid)
    s_mid = 0.5 * (s_vals[:-1] + s_vals[1:])[:, None]
    phi_mid = 0.5 * (phi_vals[:-1] + phi_vals[1:])[None, :]
    r_mid = 0.5 * (r_1d[:-1] + r_1d[1:])[:, None]

    # Exclude canopy cutout cells so flush_canopy glass reveals inner cockpit cleanly
    cutout_mask = np.zeros((len(s_vals) - 1, len(phi_vals) - 1), dtype=bool)
    if canopy_cutout is not None:
        cs0, cs1, cw = canopy_cutout
        half_ang = _canopy_half_angle(s_mid[:, 0], r_mid[:, 0], cs0, cs1, cw)[:, None]
        ang_from_top = np.abs(((phi_mid - math.pi / 2.0 + math.pi) % (2.0 * math.pi)) - math.pi)
        cutout_mask = (s_mid > cs0) & (s_mid < cs1) & (ang_from_top < half_ang)

    active = ~cutout_mask
    m_nose_tip = active & (s_mid <= 0.12)
    m_nose_ring = active & (s_mid > 0.535) & (s_mid <= 0.560)
    m_collar = active & (
        (s_mid >= collar_s_range[0]) & (s_mid <= collar_s_range[1]) if collar_s_range else False
    )
    m_tail = active & (s_mid >= 4.35)
    m_belly = (
        active
        & (~m_nose_tip)
        & (~m_nose_ring)
        & (~m_collar)
        & (~m_tail)
        & (s_mid >= 1.45)
        & (s_mid <= 3.30)
        & (np.sin(phi_mid) < -0.58)
    )
    m_hero = active & (~m_nose_tip) & (~m_nose_ring) & (~m_collar) & (~m_tail) & (~m_belly)

    buckets: dict[str, MeshData] = {}
    for mat_name, cell_mask in (
        (hero_material, m_hero),
        (belly_material, m_belly),
        (nose_tip_material, m_nose_tip),
        (nose_ring_material, m_nose_ring),
        (collar_recess_material, m_collar),
        (tail_cone_material, m_tail),
    ):
        mesh = _mesh_from_quad_grid(pts, uvs, normals=nrm, mask=cell_mask)
        if len(mesh.indices) > 0:
            if mat_name in buckets:
                buckets[mat_name] = merge_meshes([buckets[mat_name], mesh])
            else:
                buckets[mat_name] = mesh
    return buckets


def flush_canopy(
    length_m: float = 4.8,
    max_diameter_m: float = 0.8,
    nose_length_a_m: float = 1.632,
    nose_exponent_n: float = 1.45,
    midbody_length_b_m: float = 0.48,
    tail_length_c_m: float = 2.688,
    tail_half_angle_deg: float = 10.0,
    s_min: float = 0.95,
    s_max: float = 2.20,
    max_width_m: float = 0.44,
    bezel_fraction: float = 0.14,
    glass_material: str = "MAT_Habilis_Canopy_Glass",
    bezel_material: str = "MAT_Habilis_Brushed_Ti",
    n_s: int = 28,
    n_u: int = 24,
) -> dict[str, MeshData]:
    """Generate a flush dorsal teardrop polycarbonate canopy + brushed-Ti perimeter bezel."""
    s_vals = np.linspace(s_min, s_max, n_s + 1)
    r_vals, dr_vals = myring_radius_and_slope(
        s_vals,
        length_m=length_m,
        max_diameter_m=max_diameter_m,
        nose_length_a_m=nose_length_a_m,
        nose_exponent_n=nose_exponent_n,
        midbody_length_b_m=midbody_length_b_m,
        tail_length_c_m=tail_length_c_m,
        tail_half_angle_deg=tail_half_angle_deg,
    )
    # Teardrop angular envelope matching myring_hull cutout
    half_ang = _canopy_half_angle(s_vals, r_vals, s_min, s_max, max_width_m)
    # Ensure endpoints collapse cleanly to dorsal ridge
    half_ang[0] = 0.0
    half_ang[-1] = 0.0

    frac = np.linspace(-1.0, 1.0, n_u + 1)  # -1 = starboard edge, +1 = port edge
    ss = np.broadcast_to(s_vals[:, None], (len(s_vals), len(frac)))
    rr = np.broadcast_to(r_vals[:, None], ss.shape)
    drr = np.broadcast_to(dr_vals[:, None], ss.shape)
    # phi = pi/2 is +Z; phi = pi/2 - half_ang is port (+Y); phi = pi/2 + half_ang is stbd (-Y)
    # Use phi increasing from port to stbd so dP/ds x dP/dphi points strictly OUTWARD!
    phi = math.pi / 2.0 + half_ang[:, None] * frac[None, :]

    x = 0.5 * length_m - ss
    y = rr * np.cos(phi)
    z = rr * np.sin(phi)
    pts = np.stack([x, y, z], axis=-1)

    nx = drr
    ny = np.cos(phi)
    nz = np.sin(phi)
    nlen = np.sqrt(nx * nx + ny * ny + nz * nz)
    nrm = np.stack([nx / nlen, ny / nlen, nz / nlen], axis=-1)

    u = (ss - s_min) / (s_max - s_min)
    v = 0.5 * (frac[None, :] + 1.0)
    uvs = np.stack([u, np.broadcast_to(v, ss.shape)], axis=-1)

    # Split outer perimeter strip as Brushed Titanium frame bezel, interior as Lexan glass
    u_mid = 0.5 * (u[:-1, :-1] + u[1:, 1:])
    f_mid = np.abs(0.5 * (frac[:-1] + frac[1:]))[None, :]
    is_bezel = (
        (f_mid >= 1.0 - bezel_fraction)
        | (u_mid <= 0.06)
        | (u_mid >= 0.94)
    )
    is_glass = ~is_bezel

    out: dict[str, MeshData] = {}
    glass_mesh = _mesh_from_quad_grid(pts, uvs, normals=nrm, mask=is_glass)
    bezel_mesh = _mesh_from_quad_grid(pts, uvs, normals=nrm, mask=is_bezel)
    if len(glass_mesh.indices) > 0:
        out[glass_material] = glass_mesh
    if len(bezel_mesh.indices) > 0:
        out[bezel_material] = bezel_mesh
    return out


def _revolved_band(
    s_edges: list[float],
    r_offsets: list[float],
    length_m: float,
    myring_kwargs: dict[str, Any],
    n_phi: int = 64,
) -> MeshData:
    """Revolve a closed profile band around the Myring hull with given radial offsets."""
    s_arr = np.asarray(s_edges, dtype=np.float64)
    off_arr = np.asarray(r_offsets, dtype=np.float64)
    r_base, _ = myring_radius_and_slope(s_arr, length_m=length_m, **myring_kwargs)
    r_prof = np.maximum(r_base + off_arr, 0.005)
    phi = np.linspace(-math.pi, math.pi, n_phi + 1)

    ss = np.broadcast_to(s_arr[:, None], (len(s_arr), len(phi)))
    rr = np.broadcast_to(r_prof[:, None], ss.shape)
    pp = np.broadcast_to(phi[None, :], ss.shape)

    x = 0.5 * length_m - ss
    y = rr * np.cos(pp)
    z = rr * np.sin(pp)
    pts = np.stack([x, y, z], axis=-1)
    u = (ss - s_arr.min()) / max(float(s_arr.max() - s_arr.min()), 1e-6)
    v = (pp + math.pi) / (2.0 * math.pi)
    uvs = np.stack([u, v], axis=-1)
    return _mesh_from_quad_grid(pts, uvs, normals=None)


def gyro_collar(
    length_m: float = 4.8,
    max_diameter_m: float = 0.8,
    nose_length_a_m: float = 1.632,
    nose_exponent_n: float = 1.45,
    midbody_length_b_m: float = 0.48,
    tail_length_c_m: float = 2.688,
    tail_half_angle_deg: float = 10.0,
    s_start: float = 2.40,
    s_end: float = 2.95,
    collar_material: str = "MAT_Habilis_Forged_Carbon",
    clamp_material: str = "MAT_Habilis_Brushed_Ti",
    cyan_material: str = "MAT_Habilis_Cyan_Telemetry",
    amber_material: str = "MAT_Habilis_Amber_Status",
    n_phi: int = 64,
) -> dict[str, MeshData]:
    """Generate the signature mid-hull CMG gyro-ring collar with cyan LED rings & amber // slashes."""
    mkw = dict(
        max_diameter_m=max_diameter_m,
        nose_length_a_m=nose_length_a_m,
        nose_exponent_n=nose_exponent_n,
        midbody_length_b_m=midbody_length_b_m,
        tail_length_c_m=tail_length_c_m,
        tail_half_angle_deg=tail_half_angle_deg,
    )
    # Main forged-carbon collar sleeve
    collar_s = np.linspace(s_start + 0.032, s_end - 0.032, 10).tolist()
    collar_mesh = _revolved_band(
        [s_start + 0.030, *collar_s, s_end - 0.030],
        [-0.003, *([0.002] * len(collar_s)), -0.003],
        length_m,
        mkw,
        n_phi=n_phi,
    )
    # Fore & aft brushed-Ti clamp lips
    clamp_fwd = _revolved_band(
        [s_start - 0.006, s_start - 0.004, s_start + 0.012, s_start + 0.014],
        [-0.003, 0.003, 0.003, -0.003],
        length_m,
        mkw,
        n_phi=n_phi,
    )
    clamp_aft = _revolved_band(
        [s_end - 0.014, s_end - 0.012, s_end + 0.004, s_end + 0.006],
        [-0.003, 0.003, 0.003, -0.003],
        length_m,
        mkw,
        n_phi=n_phi,
    )
    # Fore & aft glacial-cyan HDR telemetry LED rings
    cyan_fwd = _revolved_band(
        [s_start + 0.014, s_start + 0.016, s_start + 0.030, s_start + 0.032],
        [-0.002, 0.0038, 0.0038, -0.002],
        length_m,
        mkw,
        n_phi=n_phi,
    )
    cyan_aft = _revolved_band(
        [s_end - 0.032, s_end - 0.030, s_end - 0.016, s_end - 0.014],
        [-0.002, 0.0038, 0.0038, -0.002],
        length_m,
        mkw,
        n_phi=n_phi,
    )

    # Twin canted warm burnt-orange status slashes (//) on BOTH port (+Y) and starboard (-Y) flanks
    amber_meshes: list[MeshData] = []
    s_mid = 0.5 * (s_start + s_end)
    for side_sign in (+1.0, -1.0):  # +1 = port (+Y, phi=0), -1 = stbd (-Y, phi=pi)
        base_phi = 0.0 if side_sign > 0 else math.pi
        for slash_offset in (-0.055, +0.055):
            # Build a curved raised slanted parallelogram conforming to the collar surface
            nv_h, nv_w = 8, 4
            h_frac = np.linspace(-1.0, 1.0, nv_h)  # vertical along flank
            w_frac = np.linspace(-1.0, 1.0, nv_w)  # width across slash
            hh, ww = np.meshgrid(h_frac, w_frac, indexing="ij")
            # Canted forward-up (+X with +Z -> smaller s with higher Z)
            s_patch = (s_mid + slash_offset) - 0.048 * hh + 0.016 * ww
            phi_delta = 0.24 * hh
            phi_patch = base_phi + side_sign * phi_delta
            r_p, _ = myring_radius_and_slope(s_patch, length_m=length_m, **mkw)
            # Slightly proud (+4.5 mm) of Myring (+2.5 mm proud of forged-carbon collar)
            r_p = r_p + 0.0045
            xp = 0.5 * length_m - s_patch
            yp = r_p * np.cos(phi_patch)
            zp = r_p * np.sin(phi_patch)
            pts_p = np.stack([xp, yp, zp], axis=-1)
            uvs_p = np.stack([0.5 * (ww + 1.0), 0.5 * (1.0 - hh)], axis=-1)
            # Orient outward normal along +Y (port) or -Y (starboard):
            # On port: dP/dh ~ (+X, 0, +Z), dP/dw ~ (-X, 0, 0) -> dP/dh x dP/dw ~ (0, -Z, 0) = -Y -> flip!
            # On stbd: dP/dh ~ (+X, 0, -Z)... wait: phi_patch = pi - 0.24*hh -> sin(phi) = +sin(0.24*hh) -> +Z!
            # Check dot product with radial outward vector automatically!
            n_trial = np.cross(pts_p[1, 0] - pts_p[0, 0], pts_p[0, 1] - pts_p[0, 0])
            outward = np.array([0.0, side_sign, 0.0])
            flip = bool(np.dot(n_trial, outward) < 0.0)
            amber_meshes.append(_mesh_from_quad_grid(pts_p, uvs_p, flip_winding=flip))

    return {
        collar_material: collar_mesh,
        clamp_material: merge_meshes([clamp_fwd, clamp_aft]),
        cyan_material: merge_meshes([cyan_fwd, cyan_aft]),
        amber_material: merge_meshes(amber_meshes),
    }


def _naca_00xx_profile(thickness_ratio: float = 0.10, n_per_side: int = 18) -> tuple[np.ndarray, np.ndarray]:
    """Closed symmetric NACA 00xx contour in normalized chord coordinates xc in [0, 1].

    Returns (xc_loop, yt_loop) ordered around the profile from TE -> upper -> LE -> lower -> TE.
    """
    # Cosine spacing for crisp leading-edge resolution
    beta = np.linspace(0.0, math.pi, n_per_side)
    xc_half = 0.5 * (1.0 - np.cos(beta))  # 0 at LE -> 1 at TE
    # Force exact knot at 0.18 chord for crisp Ti leading-edge split
    xc_half = np.unique(np.round(np.append(xc_half, 0.18), 6))
    t = float(thickness_ratio)
    yt = 5.0 * t * (
        0.2969 * np.sqrt(np.clip(xc_half, 0.0, 1.0))
        - 0.1260 * xc_half
        - 0.3516 * (xc_half**2)
        + 0.2843 * (xc_half**3)
        - 0.1036 * (xc_half**4)
    )
    yt[0] = 0.0
    yt[-1] = 0.0
    # Upper surface: TE -> LE, Lower surface: LE -> TE
    xc_upper = xc_half[::-1]
    yt_upper = yt[::-1]
    xc_lower = xc_half[1:]
    yt_lower = -yt[1:]
    return np.concatenate([xc_upper, xc_lower]), np.concatenate([yt_upper, yt_lower])


def _cap_polygon_fan(ring_pts: np.ndarray, outward_normal: np.ndarray) -> MeshData:
    """Create a watertight fan cap for a planar closed polygon ring."""
    pts = ring_pts[:-1] if np.linalg.norm(ring_pts[0] - ring_pts[-1]) < 1e-7 else ring_pts
    n = len(pts)
    if n < 3:
        return MeshData(
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 2), dtype=np.float32),
            np.zeros((0,), dtype=np.uint32),
        )
    center = pts.mean(axis=0, keepdims=True)
    all_pts = np.concatenate([center, pts], axis=0)
    # Check winding of first non-degenerate triangle
    e1 = pts[0] - center[0]
    e2 = pts[1] - center[0]
    cr = np.cross(e1, e2)
    flip = bool(np.dot(cr, outward_normal) < 0.0)
    tris = []
    for i in range(n):
        j = (i + 1) % n
        if flip:
            tris.append([0, j + 1, i + 1])
        else:
            tris.append([0, i + 1, j + 1])
    nrm_unit = outward_normal / max(float(np.linalg.norm(outward_normal)), 1e-12)
    nrms = np.broadcast_to(nrm_unit[None, :], all_pts.shape).copy()
    uvs = np.full((len(all_pts), 2), 0.5, dtype=np.float32)
    return MeshData(all_pts, nrms, uvs, np.asarray(tris, dtype=np.uint32).ravel())


def tapered_airfoil_wing(
    span_dir: list[float] | tuple[float, float, float],
    span_m: float,
    root_chord_m: float,
    tip_chord_m: float,
    thickness_ratio: float = 0.10,
    chord_dir: list[float] | tuple[float, float, float] = (1.0, 0.0, 0.0),
    hinge_chord_frac: float = 0.25,
    root_offset_m: list[float] | tuple[float, float, float] = (0.0, 0.0, 0.0),
    le_split_frac: float = 0.18,
    skin_material: str = "MAT_Habilis_TealBlue_Hero",
    le_material: str = "MAT_Habilis_Brushed_Ti",
    tip_cap_material: str | None = "MAT_Habilis_Brushed_Ti",
    nav_material: str | None = None,
    n_span: int = 12,
    n_chord: int = 18,
) -> dict[str, MeshData]:
    """Generate a swept, tapered, symmetric NACA 00xx hydrofoil wing or X-tail fin.

    Guaranteed strictly outward normals for both port (+Y), starboard (-Y), and all X-tail dihedrals.
    """
    e1 = np.asarray(chord_dir, dtype=np.float64)
    e1 /= np.linalg.norm(e1)
    s_vec = np.asarray(span_dir, dtype=np.float64)
    s_vec /= np.linalg.norm(s_vec)
    # Orthogonal component of span for thickness axis (always right-handed!)
    s_orth = s_vec - np.dot(s_vec, e1) * e1
    s_orth /= np.linalg.norm(s_orth)
    e3 = np.cross(e1, s_orth)
    e3 /= np.linalg.norm(e3)

    xc_loop, yt_loop = _naca_00xx_profile(thickness_ratio=thickness_ratio, n_per_side=n_chord)
    etas = np.linspace(0.0, 1.0, n_span + 1)
    root_p = np.asarray(root_offset_m, dtype=np.float64)

    n_k = len(xc_loop)
    pts = np.zeros((n_span + 1, n_k, 3), dtype=np.float64)
    uvs = np.zeros((n_span + 1, n_k, 2), dtype=np.float64)
    for i, eta in enumerate(etas):
        c = root_chord_m * (1.0 - eta) + tip_chord_m * eta
        origin = root_p + (eta * span_m) * s_vec
        # Leading edge at +hinge_chord_frac * c along +e1, trailing edge at -(1-hinge_chord_frac)*c
        dx = (hinge_chord_frac - xc_loop) * c
        dz = yt_loop * c
        pts[i] = origin[None, :] + dx[:, None] * e1[None, :] + dz[:, None] * e3[None, :]
        uvs[i, :, 0] = eta
        uvs[i, :, 1] = np.linspace(0.0, 1.0, n_k)

    # Check outward orientation of the lofted tube using a cell on the upper mid-chord
    mid_k = max(1, n_k // 4)
    d_eta = pts[1, mid_k] - pts[0, mid_k]
    d_k = pts[0, mid_k + 1] - pts[0, mid_k]
    n_test = np.cross(d_eta, d_k)
    # Vector from local quarter-chord center to surface point
    c_mid = pts[0].mean(axis=0)
    outward_ref = pts[0, mid_k] - c_mid
    flip = bool(np.dot(n_test, outward_ref) < 0.0)

    # Classify chord cells into Brushed Ti leading-edge strip vs Hero Teal skin
    xc_mid = 0.5 * (xc_loop[:-1] + xc_loop[1:])[None, :]
    le_mask = np.broadcast_to(xc_mid <= le_split_frac + 1e-5, (n_span, n_k - 1))
    skin_mask = ~le_mask

    buckets: list[dict[str, MeshData]] = [
        {
            le_material: _mesh_from_quad_grid(pts, uvs, mask=le_mask, flip_winding=flip),
            skin_material: _mesh_from_quad_grid(pts, uvs, mask=skin_mask, flip_winding=flip),
        }
    ]
    # Watertight root and tip caps
    cap_mat = tip_cap_material or le_material
    root_cap = _cap_polygon_fan(pts[0], -s_orth)
    tip_cap = _cap_polygon_fan(pts[-1], s_orth)
    buckets.append({cap_mat: merge_meshes([root_cap, tip_cap])})

    # Optional wingtip cyan navigation micro-bar (strictly flush with tip endplate)
    if nav_material:
        tip_origin = root_p + (span_m - 0.004) * s_vec
        nav_c = tip_chord_m * 0.45
        nav_t = max(tip_chord_m * thickness_ratio * 0.55, 0.006)
        # Small glowing bar sitting right on the wingtip mid-chord
        nav_box = _oriented_box(
            center=tip_origin + 0.05 * tip_chord_m * e1,
            axes=(e1, s_orth, e3),
            half_extents=(0.5 * nav_c, 0.0035, 0.5 * nav_t),
            material=nav_material,
        )
        buckets.append(nav_box)

    return merge_material_buckets(buckets)


def _oriented_box(
    center: np.ndarray,
    axes: tuple[np.ndarray, np.ndarray, np.ndarray],
    half_extents: tuple[float, float, float],
    material: str,
) -> dict[str, MeshData]:
    """Generate a watertight oriented box with sharp per-face outward normals."""
    u, v, w = [np.asarray(a, dtype=np.float64) / np.linalg.norm(a) for a in axes]
    # Ensure right-handed frame
    if np.dot(np.cross(u, v), w) < 0:
        w = -w
    hu, hv, hw = [float(x) for x in half_extents]
    c = np.asarray(center, dtype=np.float64)

    face_defs = [
        (+u, +v, +w, hu, hv, hw),
        (-u, -v, +w, hu, hv, hw),
        (+v, -u, +w, hv, hu, hw),
        (-v, +u, +w, hv, hu, hw),
        (+w, +u, +v, hw, hu, hv),
        (-w, +v, +u, hw, hv, hu),
    ]
    pos_list, nrm_list, uv_list, idx_list = [], [], [], []
    base = 0
    for fn, fa, fb, dn, da, db in face_defs:
        fc = c + dn * fn
        p0 = fc - da * fa - db * fb
        p1 = fc + da * fa - db * fb
        p2 = fc + da * fa + db * fb
        p3 = fc - da * fa + db * fb
        # Verify outward winding
        if np.dot(np.cross(p1 - p0, p2 - p0), fn) < 0:
            p1, p3 = p3, p1
        pos_list.extend([p0, p1, p2, p3])
        nrm_list.extend([fn, fn, fn, fn])
        uv_list.extend([(0.0, 1.0), (1.0, 1.0), (1.0, 0.0), (0.0, 0.0)])
        idx_list.extend([base, base + 1, base + 2, base, base + 2, base + 3])
        base += 4
    return {
        material: MeshData(
            np.asarray(pos_list, dtype=np.float32),
            np.asarray(nrm_list, dtype=np.float32),
            np.asarray(uv_list, dtype=np.float32),
            np.asarray(idx_list, dtype=np.uint32),
        )
    }


def shroud_duct(
    center_x_m: float = -2.14,
    length_m: float = 0.48,
    outer_diameter_m: float = 0.48,
    inner_diameter_m: float = 0.422,
    outer_material: str = "MAT_Habilis_TealBlue_Hero",
    inner_material: str = "MAT_Habilis_Forged_Carbon",
    lip_material: str = "MAT_Habilis_Cyan_Telemetry",
    strut_material: str = "MAT_Habilis_Brushed_Ti",
    strut_count: int = 4,
    strut_angles_deg: tuple[float, ...] = (45.0, 135.0, -135.0, -45.0),
    n_phi: int = 48,
) -> dict[str, MeshData]:
    """Generate an annular airfoil-profiled pump-jet diffuser shroud + glowing lip + support struts."""
    r_out = 0.5 * outer_diameter_m
    r_in = 0.5 * inner_diameter_m
    r_mid = 0.5 * (r_out + r_in)
    half_l = 0.5 * length_m

    # Closed ring cross-section (x_local, r_local) going around outer skin -> aft lip -> inner wall -> fwd lip
    # x_local in [-half_l (aft nozzle exit), +half_l (fwd intake lip)]
    prof_outer = [
        (+half_l, r_mid),
        (+half_l * 0.92, r_mid + 0.65 * (r_out - r_mid)),
        (+half_l * 0.65, r_out),
        (+half_l * 0.10, r_out),
        (-half_l * 0.55, r_out - 0.008),
        (-half_l * 0.94, r_mid + 0.35 * (r_out - r_mid)),
        (-half_l, r_mid - 0.002),
    ]
    prof_lip = [
        (-half_l, r_mid - 0.002),
        (-half_l, r_in + 0.002),
        (-half_l * 0.88, r_in),
    ]
    prof_inner = [
        (-half_l * 0.88, r_in),
        (-half_l * 0.25, r_in),
        (+half_l * 0.45, r_in + 0.004),
        (+half_l * 0.88, r_in + 0.010),
        (+half_l, r_mid),
    ]

    phi = np.linspace(-math.pi, math.pi, n_phi + 1)

    def _revolve_section(pts_xr: list[tuple[float, float]]) -> MeshData:
        xs = np.array([center_x_m + p[0] for p in pts_xr], dtype=np.float64)
        rs = np.array([p[1] for p in pts_xr], dtype=np.float64)
        xx = np.broadcast_to(xs[:, None], (len(xs), len(phi)))
        rr = np.broadcast_to(rs[:, None], xx.shape)
        pp = np.broadcast_to(phi[None, :], xx.shape)
        pts = np.stack([xx, rr * np.cos(pp), rr * np.sin(pp)], axis=-1)
        u = np.broadcast_to(np.linspace(0.0, 1.0, len(xs))[:, None], xx.shape)
        v = (pp + math.pi) / (2.0 * math.pi)
        uvs = np.stack([u, v], axis=-1)
        # Profile moves aft (-X) on outer skin (outward = +R), fwd (+X) on inner wall (outward = -R).
        # dP/di along outer is (-1, 0, 0); dP/dphi is (0, -r sin, r cos) -> cross = (0, +r cos, +r sin) = +R (OUTWARD!).
        # Along inner wall dP/di is (+1, 0, 0) -> cross = (0, -r cos, -r sin) = -R (INWARD toward axis = OUTWARD of solid wall!).
        return _mesh_from_quad_grid(pts, uvs, flip_winding=False)

    buckets: list[dict[str, MeshData]] = [
        {
            outer_material: _revolve_section(prof_outer),
            lip_material: _revolve_section(prof_lip),
            inner_material: _revolve_section(prof_inner),
        }
    ]

    # 4 slim swept support struts connecting tail cone to shroud inner barrel
    r_hub_attach = 0.045
    r_shroud_attach = r_in + 0.008
    strut_len = r_shroud_attach - r_hub_attach
    for ang_deg in strut_angles_deg[:strut_count]:
        ang = math.radians(ang_deg)
        rad_dir = np.array([0.0, math.cos(ang), math.sin(ang)], dtype=np.float64)
        tan_dir = np.array([0.0, -math.sin(ang), math.cos(ang)], dtype=np.float64)
        center = np.array([center_x_m + 0.14, 0.0, 0.0]) + (r_hub_attach + 0.5 * strut_len) * rad_dir
        buckets.append(
            _oriented_box(
                center=center,
                axes=(np.array([1.0, 0.0, 0.0]), rad_dir, tan_dir),
                half_extents=(0.055, 0.5 * strut_len, 0.008),
                material=strut_material,
            )
        )

    return merge_material_buckets(buckets)


def prop_rotor(
    blade_count: int = 7,
    rotor_diameter_m: float = 0.41,
    hub_diameter_m: float = 0.15,
    hub_length_m: float = 0.10,
    handedness: int = 1,
    blade_material: str = "MAT_Habilis_Dark_Anodized",
    hub_material: str = "MAT_Habilis_Brushed_Ti",
) -> dict[str, MeshData]:
    """Generate a helical N-blade coaxial pump-jet rotor centered at body origin (spin axis +X)."""
    r_tip = 0.5 * rotor_diameter_m
    r_hub = 0.5 * hub_diameter_m
    buckets: list[dict[str, MeshData]] = [
        cylinder(
            radius_m=r_hub,
            length_m=hub_length_m,
            axis="x",
            material=hub_material,
            n_seg=28,
        )
    ]

    # Build N skewed, twisted airfoil-like blades radially around X-axis
    n_r = 7
    r_stations = np.linspace(r_hub * 0.92, r_tip, n_r)
    xc_loop, yt_loop = _naca_00xx_profile(thickness_ratio=0.11, n_per_side=8)
    n_k = len(xc_loop)

    blade_meshes: list[MeshData] = []
    for b in range(blade_count):
        base_theta = b * (2.0 * math.pi / blade_count)
        pts = np.zeros((n_r, n_k, 3), dtype=np.float64)
        uvs = np.zeros((n_r, n_k, 2), dtype=np.float64)
        for i, r in enumerate(r_stations):
            frac = (r - r_hub * 0.92) / max(r_tip - r_hub * 0.92, 1e-6)
            chord = 0.078 * (1.0 - 0.25 * frac) * (0.85 + 0.30 * math.sin(math.pi * frac))
            # Pitch twist decreases with radius; handedness (+1 CW / -1 CCW) flips pitch direction
            pitch = handedness * math.radians(46.0 - 20.0 * frac)
            skew = handedness * 0.22 * (frac**1.4)
            th = base_theta + skew
            rad_u = np.array([0.0, math.cos(th), math.sin(th)], dtype=np.float64)
            tan_u = np.array([0.0, -math.sin(th), math.cos(th)], dtype=np.float64)
            ax_u = np.array([1.0, 0.0, 0.0], dtype=np.float64)
            # Chord direction in (ax, tan) plane
            c_dir = math.sin(pitch) * ax_u + math.cos(pitch) * tan_u
            n_dir = math.cos(pitch) * ax_u - math.sin(pitch) * tan_u
            dx = (0.45 - xc_loop) * chord
            dz = yt_loop * chord
            pts[i] = r * rad_u[None, :] + dx[:, None] * c_dir[None, :] + dz[:, None] * n_dir[None, :]
            uvs[i, :, 0] = frac
            uvs[i, :, 1] = np.linspace(0.0, 1.0, n_k)

        # Ensure outward normal
        mid_k = max(1, n_k // 4)
        n_test = np.cross(pts[1, mid_k] - pts[0, mid_k], pts[0, mid_k + 1] - pts[0, mid_k])
        flip = bool(np.dot(n_test, pts[0, mid_k] - pts[0].mean(axis=0)) < 0.0)
        blade_meshes.append(_mesh_from_quad_grid(pts, uvs, flip_winding=flip))
        # Tip cap
        rad_tip = np.array([0.0, math.cos(base_theta + handedness * 0.22), math.sin(base_theta + handedness * 0.22)])
        blade_meshes.append(_cap_polygon_fan(pts[-1], rad_tip))

    buckets.append({blade_material: merge_meshes(blade_meshes)})
    return merge_material_buckets(buckets)


def cmg_flywheel(
    outer_diameter_m: float = 0.44,
    rim_inner_diameter_m: float = 0.33,
    rim_height_m: float = 0.0441,
    web_thickness_m: float = 0.012,
    hub_radius_m: float = 0.040,
    hub_height_m: float = 0.056,
    rim_material: str = "MAT_Habilis_CMG_Rotor_Steel",
    web_material: str = "MAT_Habilis_Brushed_Ti",
    n_phi: int = 48,
) -> dict[str, MeshData]:
    """Generate a rim-weighted Maraging-300/Ti CMG flywheel centered at body origin (spin axis +Z)."""
    r_o = 0.5 * outer_diameter_m
    r_i = 0.5 * rim_inner_diameter_m
    hr = 0.5 * rim_height_m
    hw = 0.5 * web_thickness_m
    hh = 0.5 * hub_height_m

    def _revolve_rz(profile_rz: list[tuple[float, float]]) -> MeshData:
        phi = np.linspace(0.0, 2.0 * math.pi, n_phi + 1)
        rs = np.array([p[0] for p in profile_rz], dtype=np.float64)
        zs = np.array([p[1] for p in profile_rz], dtype=np.float64)
        rr = np.broadcast_to(rs[:, None], (len(rs), len(phi)))
        zz = np.broadcast_to(zs[:, None], rr.shape)
        pp = np.broadcast_to(phi[None, :], rr.shape)
        pts = np.stack([rr * np.cos(pp), rr * np.sin(pp), zz], axis=-1)
        u = np.broadcast_to(np.linspace(0.0, 1.0, len(rs))[:, None], rr.shape)
        v = pp / (2.0 * math.pi)
        uvs = np.stack([u, v], axis=-1)
        return _mesh_from_quad_grid(pts, uvs, flip_winding=False)

    # Closed CCW profile in (r, z) plane so dP/di x dP/dphi points strictly OUTWARD!
    # Check: along outer wall z increases: dP/di = (0, 0, +1), dP/dphi = (-r sin, r cos, 0)
    # cross = (-r cos, -r sin, 0) = INWARD! So reverse order (z decreases along outer wall)!
    rim_prof = [
        (r_i, +hr),
        (r_o, +hr),
        (r_o, -hr),
        (r_i, -hr),
        (r_i, +hr),
    ]
    web_prof = [
        (0.002, +hh),
        (hub_radius_m, +hh),
        (hub_radius_m, +hw),
        (r_i + 0.002, +hw),
        (r_i + 0.002, -hw),
        (hub_radius_m, -hw),
        (hub_radius_m, -hh),
        (0.002, -hh),
    ]
    return {
        rim_material: _revolve_rz(rim_prof),
        web_material: _revolve_rz(web_prof),
    }


def gimbal_ring(
    outer_radius_m: float = 0.255,
    inner_radius_m: float = 0.232,
    height_m: float = 0.036,
    plane: str = "xy",
    material: str = "MAT_Habilis_Brushed_Ti",
    n_phi: int = 40,
) -> dict[str, MeshData]:
    """Generate a titanium gimbal ring around the CMG flywheel."""
    hh = 0.5 * height_m
    prof = [
        (inner_radius_m, +hh),
        (outer_radius_m, +hh),
        (outer_radius_m, -hh),
        (inner_radius_m, -hh),
        (inner_radius_m, +hh),
    ]
    phi = np.linspace(0.0, 2.0 * math.pi, n_phi + 1)
    rs = np.array([p[0] for p in prof], dtype=np.float64)
    zs = np.array([p[1] for p in prof], dtype=np.float64)
    rr = np.broadcast_to(rs[:, None], (len(rs), len(phi)))
    zz = np.broadcast_to(zs[:, None], rr.shape)
    pp = np.broadcast_to(phi[None, :], rr.shape)
    c_p, s_p = np.cos(pp), np.sin(pp)
    if plane == "xy":
        pts = np.stack([rr * c_p, rr * s_p, zz], axis=-1)
    elif plane == "xz":
        pts = np.stack([rr * c_p, -zz, rr * s_p], axis=-1)
    else:  # yz
        pts = np.stack([zz, rr * c_p, rr * s_p], axis=-1)
    u = np.broadcast_to(np.linspace(0.0, 1.0, len(rs))[:, None], rr.shape)
    v = pp / (2.0 * math.pi)
    uvs = np.stack([u, v], axis=-1)
    return {material: _mesh_from_quad_grid(pts, uvs, flip_winding=False)}


def cockpit_cradle(
    length_m: float = 1.18,
    outer_radius_m: float = 0.34,
    frame_material: str = "MAT_Habilis_Forged_Carbon",
    ring_material: str = "MAT_Habilis_Brushed_Ti",
    seat_material: str = "MAT_Habilis_Cockpit_Trim",
    pilot_material: str = "MAT_Habilis_Pilot_Suit",
    hud_material: str = "MAT_Habilis_Cyan_Telemetry",
) -> dict[str, MeshData]:
    """Generate the roll-decoupled inner cockpit cradle, bucket seat, pilot silhouette, and AR-HUD."""
    buckets: list[dict[str, MeshData]] = []

    # Fore & aft structural slewing bearing rings (YZ plane, perpendicular to X roll axis)
    for x_off in (-0.42, +0.44):
        ring = gimbal_ring(
            outer_radius_m=outer_radius_m,
            inner_radius_m=outer_radius_m - 0.032,
            height_m=0.045,
            plane="yz",
            material=ring_material,
            n_phi=36,
        )
        # Translate along X
        for m in ring.values():
            m.positions[:, 0] += np.float32(x_off)
        buckets.append(ring)

    # Lower structural cradle keel tub & longitudinal side rails
    buckets.append(
        box(
            size_m=(length_m * 0.78, 0.38, 0.06),
            center_m=(0.0, 0.0, -0.22),
            material=frame_material,
        )
    )
    for sy in (-0.21, +0.21):
        buckets.append(
            box(
                size_m=(length_m * 0.74, 0.045, 0.14),
                center_m=(0.0, sy, -0.14),
                material=frame_material,
            )
        )

    # Reclined bucket seat pan & backrest
    buckets.append(
        box(
            size_m=(0.56, 0.34, 0.06),
            center_m=(0.12, 0.0, -0.15),
            material=seat_material,
        )
    )
    ang = math.radians(32.0)
    buckets.append(
        _oriented_box(
            center=np.array([-0.22, 0.0, -0.02]),
            axes=(
                np.array([math.cos(ang), 0.0, math.sin(ang)]),
                np.array([0.0, 1.0, 0.0]),
                np.array([-math.sin(ang), 0.0, math.cos(ang)]),
            ),
            half_extents=(0.04, 0.16, 0.24),
            material=seat_material,
        )
    )

    # Reference semi-reclined pilot torso + helmet silhouette (visible through translucent canopy!)
    buckets.append(
        capsule(
            radius_m=0.115,
            half_length_m=0.16,
            center_m=(-0.08, 0.0, 0.00),
            axis="x",
            material=pilot_material,
            n_seg=20,
        )
    )
    buckets.append(
        capsule(
            radius_m=0.102,
            half_length_m=0.015,
            center_m=(-0.18, 0.0, 0.155),
            axis="z",
            material=pilot_material,
            n_seg=24,
        )
    )

    # Glowing glacial-cyan AR-HUD visor arch forward of pilot eye-line
    buckets.append(
        box(
            size_m=(0.018, 0.28, 0.045),
            center_m=(0.24, 0.0, 0.14),
            material=hud_material,
        )
    )
    return merge_material_buckets(buckets)


def flank_decal_patch(
    length_m: float = 4.8,
    max_diameter_m: float = 0.8,
    nose_length_a_m: float = 1.632,
    nose_exponent_n: float = 1.45,
    midbody_length_b_m: float = 0.48,
    tail_length_c_m: float = 2.688,
    tail_half_angle_deg: float = 10.0,
    s_min: float = 0.70,
    s_max: float = 1.35,
    phi_half_span_rad: float = 0.22,
    phi_center_offset_rad: float = 0.02,
    radial_offset_m: float = 0.0015,
    material: str = "MAT_Habilis_Branding_Decal",
    n_s: int = 16,
    n_phi: int = 8,
) -> dict[str, MeshData]:
    """Generate curved flank decal patches 1.5 mm proud of the Myring hull on BOTH sides.

    CRITICAL UV CONTRACT:
    Both port (+Y) and starboard (-Y) patches map glTF UVs strictly left-to-right
    (u=0 left, u=1 right; v=0 top/+Z, v=1 bottom/-Z) when viewed from outside the hull
    so `VTX / JS - Habilis` NEVER mirrors on either flank!
    """
    mkw = dict(
        max_diameter_m=max_diameter_m,
        nose_length_a_m=nose_length_a_m,
        nose_exponent_n=nose_exponent_n,
        midbody_length_b_m=midbody_length_b_m,
        tail_length_c_m=tail_length_c_m,
        tail_half_angle_deg=tail_half_angle_deg,
    )
    u_lin = np.linspace(0.0, 1.0, n_s + 1)
    v_lin = np.linspace(0.0, 1.0, n_phi + 1)
    uu, vv = np.meshgrid(u_lin, v_lin, indexing="ij")

    patches: list[MeshData] = []

    # 1. PORT FLANK (+Y): looking from +Y inward toward hull with +Z UP:
    #    LEFT is +X (s_min), RIGHT is -X (s_max).
    #    TOP (+Z, v=0) is phi_center + half_span; BOTTOM (-Z, v=1) is phi_center - half_span.
    s_port = s_min + uu * (s_max - s_min)
    phi_port = phi_center_offset_rad + phi_half_span_rad * (1.0 - 2.0 * vv)
    r_p, dr_p = myring_radius_and_slope(s_port, length_m=length_m, **mkw)
    r_p = r_p + radial_offset_m
    pts_p = np.stack([0.5 * length_m - s_port, r_p * np.cos(phi_port), r_p * np.sin(phi_port)], axis=-1)
    nlen_p = np.sqrt(dr_p * dr_p + 1.0)
    nrm_p = np.stack([dr_p / nlen_p, np.cos(phi_port) / nlen_p, np.sin(phi_port) / nlen_p], axis=-1)
    uvs_p = np.stack([uu, vv], axis=-1)
    # Check winding: dP/du ~ (-1, 0, 0) [right], dP/dv ~ (0, 0, -1) [down]
    # dP/du x dP/dv = (0, -1, 0) = -Y (INWARD!) -> flip_winding=True gives +Y (OUTWARD!)
    patches.append(_mesh_from_quad_grid(pts_p, uvs_p, normals=nrm_p, flip_winding=True))

    # 2. STARBOARD FLANK (-Y): looking from -Y inward toward hull with +Z UP:
    #    LEFT is -X (s_max), RIGHT is +X (s_min).
    #    TOP (+Z, v=0) is phi = pi - (phi_center + half_span);
    #    BOTTOM (-Z, v=1) is phi = pi - (phi_center - half_span).
    s_stbd = s_max - uu * (s_max - s_min)
    phi_stbd = math.pi - (phi_center_offset_rad + phi_half_span_rad * (1.0 - 2.0 * vv))
    r_s, dr_s = myring_radius_and_slope(s_stbd, length_m=length_m, **mkw)
    r_s = r_s + radial_offset_m
    pts_s = np.stack([0.5 * length_m - s_stbd, r_s * np.cos(phi_stbd), r_s * np.sin(phi_stbd)], axis=-1)
    nlen_s = np.sqrt(dr_s * dr_s + 1.0)
    nrm_s = np.stack([dr_s / nlen_s, np.cos(phi_stbd) / nlen_s, np.sin(phi_stbd) / nlen_s], axis=-1)
    uvs_s = np.stack([uu, vv], axis=-1)
    # Check winding: dP/du ~ (+1, 0, 0) [right], dP/dv ~ (0, 0, -1) [down]
    # dP/du x dP/dv = (0, +1, 0) = +Y (INWARD!) -> flip_winding=True gives -Y (OUTWARD!)
    patches.append(_mesh_from_quad_grid(pts_s, uvs_s, normals=nrm_s, flip_winding=True))

    return {material: merge_meshes(patches)}


def box(
    size_m: tuple[float, float, float] | list[float],
    center_m: tuple[float, float, float] | list[float] = (0.0, 0.0, 0.0),
    material: str = "MAT_Habilis_Dark_Anodized",
) -> dict[str, MeshData]:
    """Generate an axis-aligned watertight box in VTX Z-up metres (`size_m` = full extents)."""
    sx, sy, sz = [float(v) for v in size_m]
    return _oriented_box(
        center=np.asarray(center_m, dtype=np.float64),
        axes=(np.array([1.0, 0.0, 0.0]), np.array([0.0, 1.0, 0.0]), np.array([0.0, 0.0, 1.0])),
        half_extents=(0.5 * sx, 0.5 * sy, 0.5 * sz),
        material=material,
    )


def cylinder(
    radius_m: float,
    length_m: float,
    center_m: tuple[float, float, float] | list[float] = (0.0, 0.0, 0.0),
    axis: str = "z",
    material: str = "MAT_Habilis_Dark_Anodized",
    n_seg: int = 28,
) -> dict[str, MeshData]:
    """Generate a capped watertight cylinder along 'x', 'y', or 'z' axis."""
    hl = 0.5 * float(length_m)
    r = float(radius_m)
    c = np.asarray(center_m, dtype=np.float64)
    phi = np.linspace(0.0, 2.0 * math.pi, n_seg + 1)
    # Side wall
    zs = np.array([+hl, -hl], dtype=np.float64)
    zz, pp = np.meshgrid(zs, phi, indexing="ij")
    cp, sp = np.cos(pp), np.sin(pp)

    def _orient(a: np.ndarray, b: np.ndarray, ax_coord: np.ndarray) -> np.ndarray:
        if axis == "z":
            return np.stack([a, b, ax_coord], axis=-1) + c
        if axis == "x":
            return np.stack([ax_coord, a, b], axis=-1) + c
        if axis == "y":
            return np.stack([b, ax_coord, a], axis=-1) + c
        raise ValueError(f"Unsupported cylinder axis: {axis!r}")

    pts = _orient(r * cp, r * sp, zz)
    nrm_side = _orient(cp, sp, np.zeros_like(zz)) - c
    u = np.broadcast_to(np.array([[0.0], [1.0]]), zz.shape)
    v = pp / (2.0 * math.pi)
    uvs = np.stack([u, v], axis=-1)
    side = _mesh_from_quad_grid(pts, uvs, normals=nrm_side, flip_winding=False)

    ax_vec = {"x": np.array([1.0, 0.0, 0.0]), "y": np.array([0.0, 1.0, 0.0]), "z": np.array([0.0, 0.0, 1.0])}[axis]
    top_cap = _cap_polygon_fan(pts[0], +ax_vec)
    bot_cap = _cap_polygon_fan(pts[1], -ax_vec)
    return {material: merge_meshes([side, top_cap, bot_cap])}


def capsule(
    radius_m: float,
    half_length_m: float,
    center_m: tuple[float, float, float] | list[float] = (0.0, 0.0, 0.0),
    axis: str = "z",
    material: str = "MAT_Habilis_Dark_Anodized",
    n_seg: int = 24,
    n_hemi: int = 8,
) -> dict[str, MeshData]:
    """Generate a smooth watertight capsule along 'x', 'y', or 'z' axis."""
    r = float(radius_m)
    hl = float(half_length_m)
    c = np.asarray(center_m, dtype=np.float64)

    # Profile from +pole -> +equator -> -equator -> -pole (monotonic decreasing axial coord)
    ang_top = np.linspace(math.pi / 2.0, 0.0, n_hemi + 1)
    ang_bot = np.linspace(0.0, -math.pi / 2.0, n_hemi + 1)
    r_prof = np.concatenate([r * np.cos(ang_top), r * np.cos(ang_bot)])
    z_prof = np.concatenate([hl + r * np.sin(ang_top), -hl + r * np.sin(ang_bot)])
    nr_prof = np.concatenate([np.cos(ang_top), np.cos(ang_bot)])
    nz_prof = np.concatenate([np.sin(ang_top), np.sin(ang_bot)])

    phi = np.linspace(0.0, 2.0 * math.pi, n_seg + 1)
    rr = np.broadcast_to(r_prof[:, None], (len(r_prof), len(phi)))
    zz = np.broadcast_to(z_prof[:, None], rr.shape)
    nrr = np.broadcast_to(nr_prof[:, None], rr.shape)
    nzz = np.broadcast_to(nz_prof[:, None], rr.shape)
    pp = np.broadcast_to(phi[None, :], rr.shape)
    cp, sp = np.cos(pp), np.sin(pp)

    def _orient(a: np.ndarray, b: np.ndarray, ax_coord: np.ndarray) -> np.ndarray:
        if axis == "z":
            return np.stack([a, b, ax_coord], axis=-1)
        if axis == "x":
            return np.stack([ax_coord, a, b], axis=-1)
        if axis == "y":
            return np.stack([b, ax_coord, a], axis=-1)
        raise ValueError(f"Unsupported capsule axis: {axis!r}")

    pts = _orient(rr * cp, rr * sp, zz) + c
    nrm = _orient(nrr * cp, nrr * sp, nzz)
    u = np.broadcast_to(np.linspace(0.0, 1.0, len(r_prof))[:, None], rr.shape)
    v = pp / (2.0 * math.pi)
    uvs = np.stack([u, v], axis=-1)
    return {material: _mesh_from_quad_grid(pts, uvs, normals=nrm, flip_winding=False)}


# ---------------------------------------------------------------------------
# Declarative Dispatcher
# ---------------------------------------------------------------------------

_GENERATORS = {
    "myring_hull": myring_hull,
    "flush_canopy": flush_canopy,
    "gyro_collar": gyro_collar,
    "tapered_airfoil_wing": tapered_airfoil_wing,
    "shroud_duct": shroud_duct,
    "prop_rotor": prop_rotor,
    "cmg_flywheel": cmg_flywheel,
    "gimbal_ring": gimbal_ring,
    "cockpit_cradle": cockpit_cradle,
    "flank_decal_patch": flank_decal_patch,
    "box": box,
    "cylinder": cylinder,
    "capsule": capsule,
}


def generate_visual_part(part_spec: dict[str, Any], root_spec: dict[str, Any] | None = None) -> dict[str, MeshData]:
    """Generate material-keyed MeshData from a declarative visual_part JSON entry."""
    kind = part_spec["type"]
    if kind not in _GENERATORS:
        raise ValueError(f"Unknown visual_part generator {kind!r}")
    params = dict(part_spec.get("params", {}))

    # Automatically inherit hull_profile_myring parameters for hull-conforming generators if omitted
    if root_spec and kind in {"myring_hull", "flush_canopy", "gyro_collar", "flank_decal_patch"}:
        hull_cfg = root_spec.get("hull_profile_myring", {})
        for key in (
            "length_m",
            "max_diameter_m",
            "nose_length_a_m",
            "nose_exponent_n",
            "midbody_length_b_m",
            "tail_length_c_m",
            "tail_half_angle_deg",
        ):
            if key in hull_cfg and key not in params:
                params[key] = hull_cfg[key]

    return _GENERATORS[kind](**params)


def generate_body_meshes(body_spec: dict[str, Any], root_spec: dict[str, Any] | None = None) -> dict[str, MeshData]:
    """Build and merge all declarative visual_parts for one rigid body."""
    parts = body_spec.get("visual_parts", [])
    buckets = [generate_visual_part(p, root_spec=root_spec) for p in parts]
    return merge_material_buckets(buckets)
