#!/usr/bin/env python3
"""
VTX (Vaderland) — City Core & VFR Landmark Kit (Headless Blender 5.3.1 Builder)
Generates high-craft beveled glTF 2.0 (.glb) assets + 1:1 Z-up MuJoCo MJCF collision manifest
designed directly for native Godot 4.7.2 Forward+ Vulkan (parallax interior glass, wet asphalt
decks, triplanar alloy/slate PBR, AGX HDR emissive bloom) & 400 Hz MuJoCo flight clearance.

Architectural Language:
  - FREIGHT 01: Battered concrete piers with recessed amber uplight pockets, cantilevered wet
    asphalt VTOL helipads with glowing landing rings + H/02 markings + cyan approach chevrons,
    cable-stayed gantry/cradle stays, tucked glass VTX dispatch booths.
  - Meridian Boulevard: Chamfered high-rises with double-height street colonnades, 3D metallic
    mullions, deep rhythmic bronze/stone horizontal cornices, dark diagrid sky-lobby bands, and
    wet reflective asphalt boulevards with dashed white lane lines + cyan/violet guide ribbons.
  - AIRPORT LANDING: Exposed open-web steel Warren/X roof trusses, chamfered columns with warm
    bronze/amber capital collar bands, cut granite plinths.

Blender Z-up == MuJoCo Z-up (1:1 coordinates). glTF export automatically converts to Godot Y-up.

Run:
    blender --background --factory-startup --disable-autoexec --python-exit-code 1 --python tools/blender_build_vaderland_city.py -- --out FRESH_DIRECTORY --reference-manifest ORIGINAL_MANIFEST
"""

import argparse
from pathlib import Path
import json
import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

# ---------------------------------------------------------------------------
# Shared VTX PBR Material Slot Contract (11 Canonical + 2 Architectural Trim)
# ---------------------------------------------------------------------------
MATERIALS_SPEC = {
    "MAT_STEEL_GUNMETAL": {"base": (0.050, 0.058, 0.070, 1.0), "metallic": 0.85, "roughness": 0.38},
    "MAT_STEEL_FRAME": {"base": (0.145, 0.160, 0.180, 1.0), "metallic": 0.78, "roughness": 0.34},
    "MAT_CONCRETE_CAST": {"base": (0.150, 0.162, 0.180, 1.0), "metallic": 0.0, "roughness": 0.82},
    "MAT_CONCRETE_DARK": {"base": (0.072, 0.080, 0.095, 1.0), "metallic": 0.0, "roughness": 0.86},
    "MAT_STONE_PLINTH": {"base": (0.240, 0.250, 0.270, 1.0), "metallic": 0.04, "roughness": 0.72},
    "MAT_BRONZE_TRIM": {"base": (0.540, 0.410, 0.250, 1.0), "metallic": 0.84, "roughness": 0.30},
    "MAT_DECK_ASPHALT": {"base": (0.065, 0.072, 0.085, 1.0), "metallic": 0.0, "roughness": 0.34},
    "MAT_GLASS_PARALLAX": {
        "base": (0.015, 0.022, 0.034, 1.0), "metallic": 0.08, "roughness": 0.06,
        "emissive": (0.60, 0.38, 0.16, 1.0), "emissive_strength": 1.8,
    },
    "MAT_EMISSIVE_AMBER": {
        "base": (1.0, 0.64, 0.18, 1.0), "metallic": 0.0, "roughness": 0.25,
        "emissive": (1.0, 0.60, 0.14, 1.0), "emissive_strength": 6.0,
    },
    "MAT_EMISSIVE_CYAN": {
        "base": (0.12, 0.86, 1.0, 1.0), "metallic": 0.0, "roughness": 0.25,
        "emissive": (0.12, 0.86, 1.0, 1.0), "emissive_strength": 5.5,
    },
    "MAT_EMISSIVE_VIOLET": {
        "base": (0.66, 0.28, 1.0, 1.0), "metallic": 0.0, "roughness": 0.25,
        "emissive": (0.66, 0.28, 1.0, 1.0), "emissive_strength": 5.5,
    },
    "MAT_EMISSIVE_RED": {
        "base": (1.0, 0.10, 0.12, 1.0), "metallic": 0.0, "roughness": 0.25,
        "emissive": (1.0, 0.08, 0.10, 1.0), "emissive_strength": 7.0,
    },
    "MAT_PAINT_WHITE": {"base": (0.86, 0.88, 0.91, 1.0), "metallic": 0.0, "roughness": 0.52},
}


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def build_material_library():
    mats = {}
    for name, spec in MATERIALS_SPEC.items():
        mat = bpy.data.materials.new(name=name)
        if bpy.app.version < (5, 0, 0):
            mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        bsdf.inputs["Base Color"].default_value = spec["base"]
        bsdf.inputs["Metallic"].default_value = spec["metallic"]
        bsdf.inputs["Roughness"].default_value = spec["roughness"]
        if "emissive" in spec:
            if "Emission Color" in bsdf.inputs:
                bsdf.inputs["Emission Color"].default_value = spec["emissive"]
            elif "Emission" in bsdf.inputs:
                bsdf.inputs["Emission"].default_value = spec["emissive"]
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = spec["emissive_strength"]
        mats[name] = mat
    return mats


# ---------------------------------------------------------------------------
# Headless Architectural BMesh + MuJoCo Z-Up Collider Builder
# ---------------------------------------------------------------------------
class CityAssetBuilder:
    def __init__(self, name, mat_lib):
        self.name = name
        self.mat_lib = mat_lib
        self.mat_order = []
        self.mat_index = {}
        self.bm = bmesh.new()
        self.colliders = []

    def _get_mat_idx(self, mat_name):
        if mat_name not in self.mat_index:
            self.mat_index[mat_name] = len(self.mat_order)
            self.mat_order.append(mat_name)
        return self.mat_index[mat_name]

    def add_collider_box(self, pos, size, quat=(1.0, 0.0, 0.0, 0.0), tag="structure"):
        self.colliders.append({
            "type": "box",
            "pos": [float(pos[0]), float(pos[1]), float(pos[2])],
            "size": [float(size[0]), float(size[1]), float(size[2])],
            "quat": [float(quat[0]), float(quat[1]), float(quat[2]), float(quat[3])],
            "tag": tag,
        })

    def _merge_tmp(self, tmp, mat_name, uv_scale=0.125, smooth=False):
        mat_idx = self._get_mat_idx(mat_name)
        tmp.verts.index_update()
        tmp.normal_update()
        uv_layer = self.bm.loops.layers.uv.verify()

        vmap = {}
        for v in tmp.verts:
            vmap[v.index] = self.bm.verts.new(v.co)

        for f in tmp.faces:
            try:
                nf = self.bm.faces.new([vmap[v.index] for v in f.verts])
            except ValueError:
                continue
            nf.material_index = mat_idx
            nf.smooth = smooth
            n = f.normal
            ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
            for loop in nf.loops:
                co = loop.vert.co
                if az >= ax and az >= ay:
                    u, vc = co.x * uv_scale, co.y * uv_scale
                elif ax >= ay:
                    u, vc = co.y * uv_scale, co.z * uv_scale
                else:
                    u, vc = co.x * uv_scale, co.z * uv_scale
                loop[uv_layer].uv = (u, vc)

        tmp.free()

    def add_box(self, mat_name, cx, cy, cz, sx, sy, sz, bevel=0.12, segments=1, uv_scale=0.125):
        tmp = bmesh.new()
        bmesh.ops.create_cube(tmp, size=1.0)
        bmesh.ops.scale(tmp, vec=(sx, sy, sz), verts=tmp.verts)
        b_eff = min(bevel, min(sx, sy, sz) * 0.22)
        if b_eff > 0.004:
            bmesh.ops.bevel(
                tmp,
                geom=list(tmp.edges),
                offset=b_eff,
                offset_type="OFFSET",
                segments=segments,
                profile=0.5,
                affect="EDGES",
                clamp_overlap=True,
            )
        bmesh.ops.translate(tmp, vec=(cx, cy, cz), verts=tmp.verts)
        self._merge_tmp(tmp, mat_name, uv_scale=uv_scale, smooth=False)

    def add_chamfered_prism(self, mat_name, cx, cy, z0, z1, wx, wy, chamfer=2.2, bevel=0.12, uv_scale=0.125):
        """Extrudes an 8-sided chamfered-corner architectural tower massing prism (Meridian style)."""
        hx, hy = wx * 0.5, wy * 0.5
        c = min(chamfer, hx * 0.35, hy * 0.35)
        pts = [
            (cx - hx + c, cy - hy),
            (cx + hx - c, cy - hy),
            (cx + hx, cy - hy + c),
            (cx + hx, cy + hy - c),
            (cx + hx - c, cy + hy),
            (cx - hx + c, cy + hy),
            (cx - hx, cy + hy - c),
            (cx - hx, cy - hy + c),
        ]
        tmp = bmesh.new()
        bot_v = [tmp.verts.new((px, py, z0)) for px, py in pts]
        top_v = [tmp.verts.new((px, py, z1)) for px, py in pts]
        tmp.faces.new(list(reversed(bot_v)))
        tmp.faces.new(top_v)
        n = len(pts)
        for i in range(n):
            j = (i + 1) % n
            tmp.faces.new((bot_v[i], bot_v[j], top_v[j], top_v[i]))
        bmesh.ops.recalc_face_normals(tmp, faces=list(tmp.faces))
        b_eff = min(bevel, c * 0.35, (z1 - z0) * 0.15)
        if b_eff > 0.01:
            bmesh.ops.bevel(
                tmp,
                geom=list(tmp.edges),
                offset=b_eff,
                offset_type="OFFSET",
                segments=1,
                profile=0.5,
                affect="EDGES",
                clamp_overlap=True,
            )
        self._merge_tmp(tmp, mat_name, uv_scale=uv_scale, smooth=False)

    def add_battered_pier(self, mat_name, cx, cy, z0, z1, bot_wx, bot_wy, top_wx, top_wy, bevel=0.18, uv_scale=0.125):
        """Creates a sculpted tapered/battered concrete pier or buttress (FREIGHT 01 DNA)."""
        bx, by = bot_wx * 0.5, bot_wy * 0.5
        tx, ty = top_wx * 0.5, top_wy * 0.5
        tmp = bmesh.new()
        b_pts = [
            tmp.verts.new((cx - bx, cy - by, z0)),
            tmp.verts.new((cx + bx, cy - by, z0)),
            tmp.verts.new((cx + bx, cy + by, z0)),
            tmp.verts.new((cx - bx, cy + by, z0)),
        ]
        t_pts = [
            tmp.verts.new((cx - tx, cy - ty, z1)),
            tmp.verts.new((cx + tx, cy - ty, z1)),
            tmp.verts.new((cx + tx, cy + ty, z1)),
            tmp.verts.new((cx - tx, cy + ty, z1)),
        ]
        tmp.faces.new(list(reversed(b_pts)))
        tmp.faces.new(t_pts)
        for i in range(4):
            j = (i + 1) % 4
            tmp.faces.new((b_pts[i], b_pts[j], t_pts[j], t_pts[i]))
        bmesh.ops.recalc_face_normals(tmp, faces=list(tmp.faces))
        b_eff = min(bevel, min(bot_wx, bot_wy, top_wx, top_wy) * 0.18)
        if b_eff > 0.01:
            bmesh.ops.bevel(
                tmp,
                geom=list(tmp.edges),
                offset=b_eff,
                offset_type="OFFSET",
                segments=1,
                profile=0.5,
                affect="EDGES",
                clamp_overlap=True,
            )
        self._merge_tmp(tmp, mat_name, uv_scale=uv_scale, smooth=False)

    def add_beam(self, mat_name, a, b, width, height, bevel=0.06, add_col=False, col_tag="structure"):
        va, vb = Vector(a), Vector(b)
        delta = vb - va
        length = delta.length
        if length < 1e-4:
            return
        mid = (va + vb) * 0.5
        quat = delta.normalized().to_track_quat("Z", "Y")
        rot_m = quat.to_matrix().to_4x4()

        tmp = bmesh.new()
        bmesh.ops.create_cube(tmp, size=1.0)
        bmesh.ops.scale(tmp, vec=(width, height, length), verts=tmp.verts)
        b_eff = min(bevel, min(width, height) * 0.2)
        if b_eff > 0.004:
            bmesh.ops.bevel(
                tmp,
                geom=list(tmp.edges),
                offset=b_eff,
                offset_type="OFFSET",
                segments=1,
                profile=0.5,
                affect="EDGES",
                clamp_overlap=True,
            )
        bmesh.ops.transform(tmp, matrix=Matrix.Translation(mid) @ rot_m, verts=tmp.verts)
        self._merge_tmp(tmp, mat_name, uv_scale=0.2, smooth=False)

        if add_col:
            self.add_collider_box(
                (mid.x, mid.y, mid.z),
                (width, height, length),
                quat=(quat.w, quat.x, quat.y, quat.z),
                tag=col_tag,
            )

    def add_cylinder(self, mat_name, cx, cy, z0, r_bot, r_top, height, segs=16, rot_deg=0.0, smooth=False):
        tmp = bmesh.new()
        bmesh.ops.create_cone(
            tmp,
            cap_ends=True,
            cap_tris=False,
            segments=segs,
            radius1=r_bot,
            radius2=r_top,
            depth=height,
        )
        m = Matrix.Translation((cx, cy, z0 + height * 0.5)) @ Matrix.Rotation(math.radians(rot_deg), 4, "Z")
        bmesh.ops.transform(tmp, matrix=m, verts=tmp.verts)
        self._merge_tmp(tmp, mat_name, uv_scale=0.125, smooth=smooth)

    def add_window_quad(self, p0, p1, p2, p3, bay_w=3.5, bay_h=3.6):
        """
        Adds an un-beveled glazing quad with exact parallax UVs:
        1.0 UV unit == 1 room bay (bay_w x bay_h), matching vtx_parallax_interior.gdshader!
        p0 -> p1 is bottom edge (left to right from outside), p2 -> p3 is top edge.
        """
        mat_idx = self._get_mat_idx("MAT_GLASS_PARALLAX")
        uv_layer = self.bm.loops.layers.uv.verify()
        v0 = self.bm.verts.new(p0)
        v1 = self.bm.verts.new(p1)
        v2 = self.bm.verts.new(p2)
        v3 = self.bm.verts.new(p3)
        f = self.bm.faces.new((v0, v1, v2, v3))
        f.material_index = mat_idx
        f.smooth = False
        u_tiles = max(1.0, round((Vector(p1) - Vector(p0)).length / bay_w))
        v_tiles = max(1.0, round((Vector(p3) - Vector(p0)).length / bay_h))
        uvs = [(0.0, 0.0), (u_tiles, 0.0), (u_tiles, v_tiles), (0.0, v_tiles)]
        for loop, uv in zip(f.loops, uvs):
            loop[uv_layer].uv = uv

    def add_architectural_facade(
        self,
        cx,
        cy,
        z0,
        z1,
        wx,
        wy,
        chamfer=2.2,
        bay_w=3.5,
        bay_h=3.6,
        cornice_every=4,
        cornice_mat="MAT_BRONZE_TRIM",
        mullion_mat="MAT_STEEL_FRAME",
        spandrel_mat="MAT_STEEL_GUNMETAL",
        add_diagrid=False,
        amber_cove_cornice=False,
    ):
        """
        Wraps all 4 main faces of a chamfered tower tier with:
          - Un-beveled MAT_GLASS_PARALLAX quads (exact 1.0 UV = 1 room bay)
          - Proud 3D vertical metallic mullions on every bay line
          - Rhythmic horizontal spandrel rails & deep projecting bronze/stone cornices every ~14 m
          - Optional full 3D external diagrid steel bracing
        """
        h = z1 - z0
        zc = 0.5 * (z0 + z1)
        hx = wx * 0.5
        hy = wy * 0.5
        # Keep glazing strictly inside the chamfered flat faces
        mx = max(1.0, hx - chamfer - 0.65)
        my = max(1.0, hy - chamfer - 0.65)
        gz_out = 0.08  # sits cleanly proud of core face

        # 1. Exact parallax window quads on all 4 vertical faces
        if mx > 1.2:
            self.add_window_quad((cx - mx, cy - hy - gz_out, z0), (cx + mx, cy - hy - gz_out, z0), (cx + mx, cy - hy - gz_out, z1), (cx - mx, cy - hy - gz_out, z1), bay_w, bay_h)
            self.add_window_quad((cx + mx, cy + hy + gz_out, z0), (cx - mx, cy + hy + gz_out, z0), (cx - mx, cy + hy + gz_out, z1), (cx + mx, cy + hy + gz_out, z1), bay_w, bay_h)
        if my > 1.2:
            self.add_window_quad((cx + hx + gz_out, cy - my, z0), (cx + hx + gz_out, cy + my, z0), (cx + hx + gz_out, cy + my, z1), (cx + hx + gz_out, cy - my, z1), bay_w, bay_h)
            self.add_window_quad((cx - hx - gz_out, cy + my, z0), (cx - hx - gz_out, cy - my, z0), (cx - hx - gz_out, cy - my, z1), (cx - hx - gz_out, cy + my, z1), bay_w, bay_h)

        # 2. Proud 3D vertical metallic mullions aligned to room bay lines
        if mx > 1.2:
            nx = max(2, int(round((2.0 * mx) / bay_w)))
            for i in range(nx + 1):
                px = cx - mx + (2.0 * mx) * (i / nx)
                is_major = (i == 0 or i == nx or i % 2 == 0)
                mw = 0.34 if is_major else 0.18
                md = 0.42 if is_major else 0.26
                self.add_box(mullion_mat, px, cy - hy - md * 0.45, zc, mw, md, h + 0.2, bevel=0.02)
                self.add_box(mullion_mat, px, cy + hy + md * 0.45, zc, mw, md, h + 0.2, bevel=0.02)
        if my > 1.2:
            ny = max(2, int(round((2.0 * my) / bay_w)))
            for i in range(ny + 1):
                py = cy - my + (2.0 * my) * (i / ny)
                is_major = (i == 0 or i == ny or i % 2 == 0)
                mw = 0.34 if is_major else 0.18
                md = 0.42 if is_major else 0.26
                self.add_box(mullion_mat, cx + hx + md * 0.45, py, zc, md, mw, h + 0.2, bevel=0.02)
                self.add_box(mullion_mat, cx - hx - md * 0.45, py, zc, md, mw, h + 0.2, bevel=0.02)

        # 3. Rhythmic horizontal spandrels & deep projecting bronze/stone cornices
        floors = max(1, int(round(h / bay_h)))
        for f_idx in range(0, floors + 1):
            zf = z0 + h * (f_idx / floors)
            if f_idx == 0 or f_idx == floors or (cornice_every > 0 and f_idx % cornice_every == 0):
                # Deep chamfered architectural cornice ledge wrapping full perimeter
                self.add_chamfered_prism(
                    cornice_mat, cx, cy, zf - 0.32, zf + 0.32, wx + 1.15, wy + 1.15, chamfer=chamfer + 0.25, bevel=0.06
                )
                if amber_cove_cornice and f_idx > 0 and f_idx < floors:
                    self.add_box("MAT_EMISSIVE_AMBER", cx, cy - hy - 0.46, zf - 0.38, 2.0 * mx, 0.12, 0.12, bevel=0.0)
                    self.add_box("MAT_EMISSIVE_AMBER", cx, cy + hy + 0.46, zf - 0.38, 2.0 * mx, 0.12, 0.12, bevel=0.0)
                    self.add_box("MAT_EMISSIVE_AMBER", cx + hx + 0.46, cy, zf - 0.38, 0.12, 2.0 * my, 0.12, bevel=0.0)
                    self.add_box("MAT_EMISSIVE_AMBER", cx - hx - 0.46, cy, zf - 0.38, 0.12, 2.0 * my, 0.12, bevel=0.0)
            elif f_idx % 2 == 0:
                # Secondary horizontal spandrel transom beam
                self.add_chamfered_prism(
                    spandrel_mat, cx, cy, zf - 0.18, zf + 0.18, wx + 0.56, wy + 0.56, chamfer=chamfer + 0.1, bevel=0.03
                )

        # 4. Optional full 3D external diagrid steel exoskeleton
        if add_diagrid:
            diag_bands = max(1, int(round(h / 24.0)))
            band_h = h / diag_bands
            for bi in range(diag_bands):
                bz0 = z0 + bi * band_h
                bz1 = bz0 + band_h
                for sy in (-1, 1):
                    yp = cy + sy * (hy + 0.42)
                    self.add_beam("MAT_STEEL_FRAME", (cx - mx, yp, bz0), (cx, yp, bz1), 0.52, 0.44, bevel=0.04)
                    self.add_beam("MAT_STEEL_FRAME", (cx + mx, yp, bz0), (cx, yp, bz1), 0.52, 0.44, bevel=0.04)
                    self.add_beam("MAT_STEEL_FRAME", (cx, yp, bz0), (cx - mx, yp, bz1), 0.52, 0.44, bevel=0.04)
                    self.add_beam("MAT_STEEL_FRAME", (cx, yp, bz0), (cx + mx, yp, bz1), 0.52, 0.44, bevel=0.04)
                for sx in (-1, 1):
                    xp = cx + sx * (hx + 0.42)
                    self.add_beam("MAT_STEEL_FRAME", (xp, cy - my, bz0), (xp, cy, bz1), 0.44, 0.52, bevel=0.04)
                    self.add_beam("MAT_STEEL_FRAME", (xp, cy + my, bz0), (xp, cy, bz1), 0.44, 0.52, bevel=0.04)
                    self.add_beam("MAT_STEEL_FRAME", (xp, cy, bz0), (xp, cy - my, bz1), 0.44, 0.52, bevel=0.04)
                    self.add_beam("MAT_STEEL_FRAME", (xp, cy, bz0), (xp, cy + my, bz1), 0.44, 0.52, bevel=0.04)

    def add_street_colonnade(self, cx, cy, z0, z_top, wx, wy, chamfer=2.4, bay_spacing=6.4):
        """
        Double-height ground-floor street retail arcade (Meridian Boulevard + AIRPORT LANDING):
        granite plinth + recessed illuminated storefront + perimeter columns with bronze/amber capitals.
        """
        h = z_top - z0
        zc = 0.5 * (z0 + z_top)
        # Cut granite street plinth with subtle bronze reveal
        self.add_chamfered_prism("MAT_STONE_PLINTH", cx, cy, z0 - 0.1, z0 + 0.9, wx + 2.2, wy + 2.2, chamfer=chamfer + 0.5, bevel=0.08)
        self.add_chamfered_prism("MAT_BRONZE_TRIM", cx, cy, z0 + 0.88, z0 + 1.04, wx + 1.85, wy + 1.85, chamfer=chamfer + 0.4, bevel=0.02)

        # Recessed illuminated retail core behind the colonnade
        rw_x, rw_y = wx - 3.6, wy - 3.6
        self.add_chamfered_prism("MAT_CONCRETE_DARK", cx, cy, z0 + 0.8, z_top, rw_x, rw_y, chamfer=max(0.8, chamfer - 0.8), bevel=0.1)
        self.add_architectural_facade(
            cx, cy, z0 + 1.0, z_top - 0.6, rw_x, rw_y,
            chamfer=max(0.8, chamfer - 0.8), bay_w=3.4, bay_h=4.2, cornice_every=0,
            cornice_mat="MAT_BRONZE_TRIM", mullion_mat="MAT_BRONZE_TRIM",
        )

        # Deep overhanging colonnade soffit cornice
        self.add_chamfered_prism("MAT_STEEL_GUNMETAL", cx, cy, z_top - 1.1, z_top + 0.35, wx + 1.2, wy + 1.2, chamfer=chamfer + 0.25, bevel=0.10)
        self.add_chamfered_prism("MAT_BRONZE_TRIM", cx, cy, z_top - 1.22, z_top - 1.02, wx + 1.35, wy + 1.35, chamfer=chamfer + 0.28, bevel=0.02)

        # Perimeter freestanding chamfered columns with AIRPORT LANDING amber capital collars
        hx, hy = wx * 0.5 - 0.35, wy * 0.5 - 0.35
        span_x = max(2.0, wx - 2.0 * chamfer - 1.2)
        span_y = max(2.0, wy - 2.0 * chamfer - 1.2)
        nx = max(2, int(round(span_x / bay_spacing)))
        ny = max(2, int(round(span_y / bay_spacing)))

        col_pts = []
        for i in range(nx + 1):
            px = cx - span_x * 0.5 + span_x * (i / nx)
            col_pts.append((px, cy - hy))
            col_pts.append((px, cy + hy))
        for j in range(ny + 1):
            py = cy - span_y * 0.5 + span_y * (j / ny)
            col_pts.append((cx - hx, py))
            col_pts.append((cx + hx, py))

        for px, py in col_pts:
            self.add_box("MAT_STEEL_FRAME", px, py, zc, 0.92, 0.92, h - 0.8, bevel=0.08)
            self.add_box("MAT_STONE_PLINTH", px, py, z0 + 1.35, 1.18, 1.18, 0.90, bevel=0.06)
            self.add_box("MAT_BRONZE_TRIM", px, py, z_top - 1.35, 1.12, 1.12, 0.30, bevel=0.02)
            self.add_box("MAT_EMISSIVE_AMBER", px, py, z_top - 1.56, 1.04, 1.04, 0.14, bevel=0.0)

    def add_open_web_truss_canopy(self, cx, cy, z_base, span_x=22.0, depth_y=7.5, height=7.2, truss_h=0.95):
        """AIRPORT LANDING-style exposed open-web steel Warren truss entrance canopy."""
        z_truss = z_base + height
        # Granite arrival plinth
        self.add_box("MAT_STONE_PLINTH", cx, cy, z_base + 0.25, span_x + 2.0, depth_y + 1.6, 0.50, bevel=0.06)
        self.add_box("MAT_BRONZE_TRIM", cx, cy - depth_y * 0.5 - 0.72, z_base + 0.48, span_x + 1.8, 0.14, 0.08, bevel=0.0)

        # 4 chamfered canopy columns with bronze/amber capital collar bands
        col_xs = (-span_x * 0.45, -span_x * 0.15, span_x * 0.15, span_x * 0.45)
        for kx in col_xs:
            for ky in (-depth_y * 0.42, depth_y * 0.42):
                self.add_box("MAT_STEEL_GUNMETAL", cx + kx, cy + ky, z_base + height * 0.5, 0.56, 0.56, height, bevel=0.06)
                self.add_box("MAT_BRONZE_TRIM", cx + kx, cy + ky, z_truss - 0.45, 0.68, 0.68, 0.22, bevel=0.02)
                self.add_box("MAT_EMISSIVE_AMBER", cx + kx, cy + ky, z_truss - 0.62, 0.64, 0.64, 0.10, bevel=0.0)

        # Roof fascia deck + bronze accent lip
        self.add_box("MAT_STEEL_GUNMETAL", cx, cy, z_truss + truss_h + 0.18, span_x + 0.8, depth_y + 0.8, 0.34, bevel=0.06)
        self.add_box("MAT_BRONZE_TRIM", cx, cy - depth_y * 0.5 - 0.42, z_truss + truss_h + 0.22, span_x + 0.9, 0.12, 0.14, bevel=0.0)
        self.add_box("MAT_EMISSIVE_AMBER", cx, cy, z_truss + truss_h - 0.06, span_x - 1.2, 0.18, 0.10, bevel=0.0)

        # Exposed open-web steel Warren trusses on front & rear eaves
        bays = 10
        dx = span_x / bays
        for sy in (-depth_y * 0.42, depth_y * 0.42):
            yp = cy + sy
            self.add_box("MAT_STEEL_FRAME", cx, yp, z_truss, span_x, 0.18, 0.16, bevel=0.02)
            self.add_box("MAT_STEEL_FRAME", cx, yp, z_truss + truss_h, span_x, 0.18, 0.16, bevel=0.02)
            for i in range(bays):
                x0 = cx - span_x * 0.5 + i * dx
                x1 = x0 + dx
                if i % 2 == 0:
                    self.add_beam("MAT_STEEL_FRAME", (x0, yp, z_truss), (x1, yp, z_truss + truss_h), 0.10, 0.10, bevel=0.01)
                else:
                    self.add_beam("MAT_STEEL_FRAME", (x0, yp, z_truss + truss_h), (x1, yp, z_truss), 0.10, 0.10, bevel=0.01)

    def add_railing_span(self, a, b, height=1.1, spacing=2.8):
        va, vb = Vector(a), Vector(b)
        steps = max(1, int(round((vb - va).length / spacing)))
        for i in range(steps + 1):
            p = va.lerp(vb, i / steps)
            self.add_box("MAT_STEEL_GUNMETAL", p.x, p.y, p.z + height * 0.5, 0.10, 0.10, height, bevel=0.01)
        # Top handrail + 2 tension cables
        self.add_beam("MAT_BRONZE_TRIM", va + Vector((0, 0, height)), vb + Vector((0, 0, height)), 0.09, 0.08, bevel=0.01)
        self.add_beam("MAT_STEEL_FRAME", va + Vector((0, 0, height * 0.62)), vb + Vector((0, 0, height * 0.62)), 0.04, 0.04, bevel=0.0)
        self.add_beam("MAT_STEEL_FRAME", va + Vector((0, 0, height * 0.30)), vb + Vector((0, 0, height * 0.30)), 0.04, 0.04, bevel=0.0)

    def add_arched_streetlight(self, x, y, z_base, span_y=4.8, height=8.2):
        """Sleek boulevard twin-arm metallic lamp standard with dual amber HDR luminaires."""
        self.add_box("MAT_STEEL_GUNMETAL", x, y, z_base + 0.45, 0.52, 0.52, 0.90, bevel=0.05)
        self.add_cylinder("MAT_STEEL_FRAME", x, y, z_base + 0.85, 0.22, 0.14, height - 0.85, segs=8)
        for sy in (-1, 1):
            p_root = (x, y, z_base + height - 0.55)
            p_knee = (x, y + sy * span_y * 0.28, z_base + height + 0.25)
            p_tip = (x, y + sy * span_y * 0.48, z_base + height + 0.15)
            self.add_beam("MAT_STEEL_FRAME", p_root, p_knee, 0.14, 0.14, bevel=0.02)
            self.add_beam("MAT_STEEL_FRAME", p_knee, p_tip, 0.12, 0.12, bevel=0.02)
            self.add_box("MAT_STEEL_GUNMETAL", x, p_tip[1], p_tip[2] + 0.06, 0.45, 0.95, 0.14, bevel=0.02)
            self.add_box("MAT_EMISSIVE_AMBER", x, p_tip[1], p_tip[2] - 0.04, 0.38, 0.82, 0.09, bevel=0.0)

    def add_freight01_helipad(self, cx, cy, z_base, radius=9.2):
        """
        FREIGHT 01-grade rooftop VTOL helipad (exact collider preserved at z_base + 0.44, h=0.88):
        16-sided cantilevered beveled steel collar, wet-asphalt landing deck, glowing 24-segment
        amber/white touch-down ring, flush H + 02 stencil, twin cyan approach chevrons, and
        segmented cyan/amber perimeter deck lip lights — 100% unobstructed vertical descent funnel!
        """
        # Cantilevered beveled deck collar + underside support ribs
        self.add_cylinder("MAT_STEEL_GUNMETAL", cx, cy, z_base, radius - 0.25, radius + 0.35, 0.80, segs=16, rot_deg=11.25)
        self.add_cylinder("MAT_DECK_ASPHALT", cx, cy, z_base + 0.80, radius - 0.45, radius - 0.45, 0.08, segs=16, rot_deg=11.25)
        # Exact MuJoCo collider preserved verbatim (top Z = z_base + 0.88 = 64.88 m)
        self.add_collider_box((cx, cy, z_base + 0.44), (radius * 1.88, radius * 1.88, 0.88), tag="helipad")

        # Inlaid strips are nearly flush. Keep the pad within 4 mm
        # of its surveyed Z, with separate strata for crossing paint.
        zh = z_base + 0.882
        # 24-segment glowing amber/white circular touchdown ring (r = 6.0 m)
        ring_segs = 24
        r_ring = radius * 0.66
        for i in range(ring_segs):
            a0 = 2.0 * math.pi * i / ring_segs
            a1 = 2.0 * math.pi * (i + 1) / ring_segs
            p0 = (cx + r_ring * math.cos(a0), cy + r_ring * math.sin(a0), zh)
            p1 = (cx + r_ring * math.cos(a1), cy + r_ring * math.sin(a1), zh)
            self.add_beam("MAT_EMISSIVE_AMBER", p0, p1, 0.24, 0.002, bevel=0.0)
            q0 = (cx + (r_ring + 0.42) * math.cos(a0), cy + (r_ring + 0.42) * math.sin(a0), zh)
            q1 = (cx + (r_ring + 0.42) * math.cos(a1), cy + (r_ring + 0.42) * math.sin(a1), zh)
            self.add_beam("MAT_PAINT_WHITE", q0, q1, 0.14, 0.002, bevel=0.0)

        # Flush white H center emblem + crosshair ticks
        self.add_box("MAT_PAINT_WHITE", cx - 1.85, cy, zh, 0.68, 4.8, 0.002, bevel=0.0)
        self.add_box("MAT_PAINT_WHITE", cx + 1.85, cy, zh, 0.68, 4.8, 0.002, bevel=0.0)
        self.add_box("MAT_PAINT_WHITE", cx, cy, zh, 3.02, 0.68, 0.002, bevel=0.0)
        for ang_deg in (0, 90, 180, 270):
            rad = math.radians(ang_deg)
            p0 = (cx + (r_ring - 1.0) * math.cos(rad), cy + (r_ring - 1.0) * math.sin(rad), zh)
            p1 = (cx + (r_ring + 0.9) * math.cos(rad), cy + (r_ring + 0.9) * math.sin(rad), zh)
            self.add_beam("MAT_PAINT_WHITE", p0, p1, 0.20, 0.004, bevel=0.0)

        # Two digits on the far side of the H. Separate strokes and mitred
        # clearances keep their tops off the ring, H and crosshair planes.
        for x, digit in ((cx - 0.61, "abcdef"), (cx + 0.61, "abged")):
            yy = cy + 3.62
            for stroke, dx, dy in (("a",0,.69),("b",.36,.345),("c",.36,-.345),
                                   ("d",0,-.69),("e",-.36,-.345),("f",-.36,.345),("g",0,0)):
                if stroke not in digit:
                    continue
                horizontal = dx == 0
                self.add_box("MAT_PAINT_WHITE", x+dx, yy+dy, zh, .82 if horizontal else .14,
                             .14 if horizontal else .53, .002, bevel=0.0)

        # Twin FREIGHT-01 cyan approach chevron arrows on the south approach lip (-Y)
        for dy_off in (-7.25, -8.05):
            self.add_beam("MAT_EMISSIVE_CYAN", (cx - 1.3, cy + dy_off - 0.45, zh), (cx, cy + dy_off + 0.30, zh), 0.28, 0.002, bevel=0.0)
            self.add_beam("MAT_EMISSIVE_CYAN", (cx + 1.3, cy + dy_off - 0.45, zh), (cx, cy + dy_off + 0.30, zh), 0.28, 0.002, bevel=0.0)

        # Segmented cyan (south/east) and amber (north/west) perimeter lip light bars
        for i in range(16):
            a0 = math.radians(i * 22.5 + 11.25)
            a1 = math.radians((i + 1) * 22.5 + 11.25)
            am = 0.5 * (a0 + a1)
            mat_lip = "MAT_EMISSIVE_CYAN" if math.sin(am) < 0.1 else "MAT_EMISSIVE_AMBER"
            p0 = (cx + (radius + 0.34) * math.cos(a0), cy + (radius + 0.34) * math.sin(a0), z_base + 0.73)
            p1 = (cx + (radius + 0.34) * math.cos(a1), cy + (radius + 0.34) * math.sin(a1), z_base + 0.73)
            self.add_beam(mat_lip, p0, p1, 0.14, 0.12, bevel=0.0)

    def finalize_object(self):
        mesh = bpy.data.meshes.new(f"{self.name}_mesh")
        self.bm.to_mesh(mesh)
        self.bm.free()
        for mat_name in self.mat_order:
            mesh.materials.append(self.mat_lib[mat_name])
        obj = bpy.data.objects.new(self.name, mesh)
        bpy.context.collection.objects.link(obj)
        return obj


# ---------------------------------------------------------------------------
# 1. VFR Landmark: Oculus Ring Tower (260 m, 27.0 m open fly-through aperture)
# ---------------------------------------------------------------------------
def build_oculus_tower(mat_lib):
    b = CityAssetBuilder("vtx_landmark_oculus_tower", mat_lib)

    # Embedded foundation skirt (-8 m) + stepped chamfered podium (0..38 m) + Meridian street colonnade
    b.add_box("MAT_CONCRETE_DARK", 0, 0, -4.0, 52.0, 52.0, 8.0, bevel=0.25)
    b.add_street_colonnade(0, 0, 0.0, 10.5, 46.0, 46.0, chamfer=3.2, bay_spacing=6.4)
    b.add_chamfered_prism("MAT_CONCRETE_CAST", 0, 0, 10.5, 37.6, 46.0, 46.0, chamfer=3.2, bevel=0.20)
    b.add_architectural_facade(
        0, 0, 11.4, 36.2, 46.0, 46.0, chamfer=3.2, bay_w=3.8, bay_h=3.6,
        cornice_every=3, cornice_mat="MAT_BRONZE_TRIM", mullion_mat="MAT_STEEL_FRAME",
    )
    b.add_chamfered_prism("MAT_STEEL_GUNMETAL", 0, 0, 37.6, 39.4, 48.2, 48.2, chamfer=3.5, bevel=0.16)
    b.add_chamfered_prism("MAT_BRONZE_TRIM", 0, 0, 39.2, 39.6, 48.6, 48.6, chamfer=3.5, bevel=0.04)
    # AIRPORT LANDING open-web steel entrance canopy on South avenue approach
    b.add_open_web_truss_canopy(0.0, -26.8, 0.0, span_x=24.0, depth_y=7.2, height=7.4, truss_h=0.95)
    b.add_collider_box((0, 0, 19.0), (47.0, 47.0, 38.0), tag="podium")

    # Main chamfered vertical tower shaft (38..184 m) split by 2 dark louvered diagrid sky-lobby bands
    shaft_bands = [(39.4, 93.0), (100.0, 141.0), (148.0, 183.5)]
    b.add_chamfered_prism("MAT_STEEL_GUNMETAL", 0, 0, 39.4, 183.5, 32.0, 32.0, chamfer=2.6, bevel=0.22)
    for z0, z1 in shaft_bands:
        b.add_architectural_facade(
            0, 0, z0 + 1.2, z1 - 1.2, 32.0, 32.0, chamfer=2.6, bay_w=3.5, bay_h=3.6,
            cornice_every=4, cornice_mat="MAT_BRONZE_TRIM", mullion_mat="MAT_STEEL_FRAME",
            amber_cove_cornice=True,
        )
    b.add_collider_box((0, 0, 111.0), (33.5, 33.5, 146.0), tag="shaft")

    # Dark recessed Meridian-style diagrid mechanical sky-lobby transfer bands at z=96m & z=144m
    for zm in (96.5, 144.5):
        b.add_chamfered_prism("MAT_CONCRETE_DARK", 0, 0, zm - 3.5, zm + 3.5, 31.2, 31.2, chamfer=2.6, bevel=0.12)
        b.add_chamfered_prism("MAT_STEEL_FRAME", 0, 0, zm - 3.8, zm - 3.1, 35.6, 35.6, chamfer=3.0, bevel=0.14)
        b.add_chamfered_prism("MAT_STEEL_FRAME", 0, 0, zm + 3.1, zm + 3.8, 35.6, 35.6, chamfer=3.0, bevel=0.14)
        b.add_chamfered_prism("MAT_BRONZE_TRIM", 0, 0, zm - 3.9, zm - 3.7, 36.0, 36.0, chamfer=3.0, bevel=0.02)
        b.add_chamfered_prism("MAT_BRONZE_TRIM", 0, 0, zm + 3.7, zm + 3.9, 36.0, 36.0, chamfer=3.0, bevel=0.02)
        # Exposed X-diagrid trusses inside the sky-lobby band
        for sy in (-1, 1):
            yp = sy * 16.0
            for xi in (-11.0, -3.6, 3.6):
                b.add_beam("MAT_STEEL_FRAME", (xi, yp, zm - 3.1), (xi + 7.2, yp, zm + 3.1), 0.42, 0.36, bevel=0.03)
                b.add_beam("MAT_STEEL_FRAME", (xi + 7.2, yp, zm - 3.1), (xi, yp, zm + 3.1), 0.42, 0.36, bevel=0.03)
        for sx in (-1, 1):
            xp = sx * 16.0
            for yi in (-11.0, -3.6, 3.6):
                b.add_beam("MAT_STEEL_FRAME", (xp, yi, zm - 3.1), (xp, yi + 7.2, zm + 3.1), 0.36, 0.42, bevel=0.03)
                b.add_beam("MAT_STEEL_FRAME", (xp, yi + 7.2, zm - 3.1), (xp, yi, zm + 3.1), 0.36, 0.42, bevel=0.03)

    # Full-height external structural exoskeleton corner fins + warm amber vertical accent strips
    for sx in (-1, 1):
        for sy in (-1, 1):
            b.add_box("MAT_STEEL_FRAME", sx * 15.8, sy * 15.8, 111.5, 2.4, 2.4, 145.0, bevel=0.16)
            b.add_box("MAT_BRONZE_TRIM", sx * 16.9, sy * 15.8, 111.5, 0.45, 0.90, 144.0, bevel=0.04)
            b.add_box("MAT_EMISSIVE_AMBER", sx * 17.25, sy * 15.8, 111.5, 0.24, 0.32, 138.0, bevel=0.0)

    # Signature 32-Segment Chamfered Oculus Ring Crown (center Z = 212 m, clear aperture ~27.0 m!)
    # Exact collider geometry preserved: 16 segments with width=tube_depth(16.0) along Y, height=tube_radial(5.4) radially!
    ring_cz = 212.0
    r_mid = 16.5
    tube_radial = 5.4
    tube_depth = 16.0

    # Twin tapered cable-stayed cradle buttresses (FREIGHT 01 pylon/cable language)
    for sx in (-1, 1):
        b.add_beam("MAT_STEEL_GUNMETAL", (sx * 14.5, 0, 182.0), (sx * 16.5, 0, 200.0), 14.0, 4.6, bevel=0.22, add_col=True, col_tag="ring_cradle")
        b.add_battered_pier("MAT_STEEL_FRAME", sx * 16.2, 0.0, 181.5, 195.0, 5.2, 15.6, 3.6, 13.6, bevel=0.16)
        # Diagonal steel tension stays bracing the Oculus ring down to shaft corners
        for sy in (-7.2, 7.2):
            b.add_beam("MAT_BRONZE_TRIM", (sx * 16.2, sy, 183.5), (sx * 19.6, sy * 0.72, 204.5), 0.26, 0.26, bevel=0.02)
            b.add_beam("MAT_STEEL_FRAME", (sx * 16.2, sy * 0.85, 183.5), (sx * 18.8, sy * 0.55, 199.0), 0.22, 0.22, bevel=0.02)

    # 16 exact MuJoCo ring colliders (guaranteed >= 26.9 m clear fly-through!)
    col_segs = 16
    for i in range(col_segs):
        a0 = 2.0 * math.pi * i / col_segs
        a1 = 2.0 * math.pi * (i + 1) / col_segs
        p0 = Vector((r_mid * math.cos(a0), 0.0, ring_cz + r_mid * math.sin(a0)))
        p1 = Vector((r_mid * math.cos(a1), 0.0, ring_cz + r_mid * math.sin(a1)))
        delta = p1 - p0
        mid = (p0 + p1) * 0.5
        quat = delta.normalized().to_track_quat("Z", "Y")
        b.add_collider_box((mid.x, mid.y, mid.z), (tube_depth, tube_radial, delta.length), quat=(quat.w, quat.x, quat.y, quat.z), tag="oculus_ring")

    # Continuous inner metal tube behind the separate removable cassettes.
    # Straight segments alone would leave daylight through the outer joints.
    sleeve = bmesh.new()
    rings = []
    for i in range(64):
        a = math.tau * i / 64
        rings.append([sleeve.verts.new((r*math.cos(a), y, ring_cz+r*math.sin(a)))
                      for r,y in ((13.84,-7.72),(19.12,-7.72),(19.12,7.72),(13.84,7.72))])
    for i, row in enumerate(rings):
        prev = rings[i-1]
        for j in range(4):
            sleeve.faces.new((prev[j-1],row[j-1],row[j],prev[j]))
    bmesh.ops.recalc_face_normals(sleeve,faces=list(sleeve.faces))
    b._merge_tmp(sleeve,"MAT_STEEL_GUNMETAL")

    # 32-segment visual chamfered Oculus Ring + inner tunnel ribs + bronze trim + cyan/amber halos
    vis_segs = 32
    for i in range(vis_segs):
        a0 = 2.0 * math.pi * i / vis_segs
        a1 = 2.0 * math.pi * (i + 1) / vis_segs
        am = 0.5 * (a0 + a1)
        p0 = (r_mid * math.cos(a0), 0.0, ring_cz + r_mid * math.sin(a0))
        p1 = (r_mid * math.cos(a1), 0.0, ring_cz + r_mid * math.sin(a1))
        b.add_beam("MAT_STEEL_GUNMETAL", p0, p1, tube_depth, tube_radial, bevel=0.22, add_col=False)

        # Outer bronze architectural fascia ribs
        r_br = 19.35
        b0 = (r_br * math.cos(a0), 0.0, ring_cz + r_br * math.sin(a0))
        b1 = (r_br * math.cos(a1), 0.0, ring_cz + r_br * math.sin(a1))
        b.add_beam("MAT_BRONZE_TRIM", b0, b1, 14.8, 0.36, bevel=0.04)

        # Inner tunnel structural acoustic rib baffles every 2nd segment (flush at r=13.75, zero aperture loss)
        if i % 2 == 0:
            r_rib = 13.85
            rp0 = (r_rib * math.cos(am), -7.4, ring_cz + r_rib * math.sin(am))
            rp1 = (r_rib * math.cos(am), 7.4, ring_cz + r_rib * math.sin(am))
            b.add_beam("MAT_STEEL_FRAME", rp0, rp1, 0.36, 0.34, bevel=0.03)

        # Glowing inner cyan aperture halo strips (both front & rear tunnel lips)
        r_in = 13.81  # retain a clear radius of 13.5 m at chord centres
        q0 = (r_in * math.cos(a0), 7.9, ring_cz + r_in * math.sin(a0))
        q1 = (r_in * math.cos(a1), 7.9, ring_cz + r_in * math.sin(a1))
        b.add_beam("MAT_EMISSIVE_CYAN", q0, q1, 0.36, 0.42, bevel=0.0)
        b.add_beam("MAT_EMISSIVE_CYAN", (q0[0], -7.9, q0[2]), (q1[0], -7.9, q1[2]), 0.36, 0.42, bevel=0.0)

        # Warm amber outer crown light strip
        r_out = 19.65
        o0 = (r_out * math.cos(a0), 0.0, ring_cz + r_out * math.sin(a0))
        o1 = (r_out * math.cos(a1), 0.0, ring_cz + r_out * math.sin(a1))
        b.add_beam("MAT_EMISSIVE_AMBER", o0, o1, 1.3, 0.38, bevel=0.0)

    # Twin open-lattice aviation obstruction masts (z = 232..258 m)
    for sx in (-4.5, 4.5):
        b.add_cylinder("MAT_STEEL_FRAME", sx, 0.0, 230.45, 0.52, 0.16, 27.55, segs=8)
        for mz in (238.0, 245.0, 252.0):
            b.add_box("MAT_BRONZE_TRIM", sx, 0.0, mz, 0.95, 0.95, 0.18, bevel=0.02)
        b.add_box("MAT_EMISSIVE_RED", sx, 0.0, 258.5, 0.80, 0.80, 1.15, bevel=0.05)

    return b


# ---------------------------------------------------------------------------
# 2. VFR Landmark: VTX Central Spire (310 m with Diagrid + Twin Flared V-Fins)
# ---------------------------------------------------------------------------
def build_central_spire(mat_lib):
    b = CityAssetBuilder("vtx_landmark_central_spire", mat_lib)

    # Foundation + Chamfered Armored Podium (0..44 m) with Meridian double-height colonnade
    b.add_box("MAT_CONCRETE_DARK", 0, 0, -4.0, 56.0, 56.0, 8.0, bevel=0.25)
    b.add_street_colonnade(0, 0, 0.0, 11.0, 50.0, 50.0, chamfer=3.6, bay_spacing=6.6)
    b.add_chamfered_prism("MAT_CONCRETE_CAST", 0, 0, 11.0, 44.0, 50.0, 50.0, chamfer=3.6, bevel=0.22)
    b.add_architectural_facade(
        0, 0, 12.0, 42.5, 50.0, 50.0, chamfer=3.6, bay_w=3.8, bay_h=3.6,
        cornice_every=3, cornice_mat="MAT_BRONZE_TRIM", mullion_mat="MAT_STEEL_FRAME",
    )
    b.add_collider_box((0, 0, 22.0), (50.5, 50.5, 44.0), tag="podium")

    # 3 Chamfered stepped monolith tiers (44..245 m) with full 3D external diagrid exoskeleton & battered buttresses
    tiers = [
        (44.0, 118.0, 38.0, 38.0, 3.0),
        (118.0, 188.0, 30.0, 30.0, 2.5),
        (188.0, 245.0, 22.0, 22.0, 2.0),
    ]
    for z0, z1, wx, wy, ch in tiers:
        h = z1 - z0
        zc = (z0 + z1) * 0.5
        b.add_chamfered_prism("MAT_STEEL_GUNMETAL", 0, 0, z0, z1, wx, wy, chamfer=ch, bevel=0.22)
        b.add_architectural_facade(
            0, 0, z0 + 2.4, z1 - 2.4, wx, wy, chamfer=ch, bay_w=3.4, bay_h=3.6,
            cornice_every=4, cornice_mat="MAT_BRONZE_TRIM", mullion_mat="MAT_STEEL_FRAME",
            add_diagrid=True, amber_cove_cornice=True,
        )
        b.add_collider_box((0, 0, zc), (wx + 1.0, wy + 1.0, h), tag="shaft_tier")

        # Battered structural corner/flank buttresses (FREIGHT 01 sculptural concrete/steel ribs)
        for sx in (-1, 1):
            b.add_battered_pier("MAT_STEEL_FRAME", sx * (wx * 0.5 + 0.55), 0.0, z0, z1, 2.4, wy * 0.36, 1.5, wy * 0.26, bevel=0.14)
        # Sky-terrace setback crown ledge with recessed amber cove wash
        b.add_chamfered_prism("MAT_BRONZE_TRIM", 0, 0, z1 - 1.1, z1 + 0.3, wx + 1.8, wy + 1.8, chamfer=ch + 0.3, bevel=0.06)
        b.add_chamfered_prism("MAT_EMISSIVE_AMBER", 0, 0, z1 - 1.5, z1 - 1.0, wx + 1.4, wy + 1.4, chamfer=ch + 0.2, bevel=0.0)

    # Signature VTX Twin Flared Sculpted Amber V-Fins (245..310 m) with exposed inner truss ribs
    for sx in (-1, 1):
        b.add_beam("MAT_STEEL_GUNMETAL", (sx * 4.5, 0.0, 244.0), (sx * 16.5, 0.0, 308.0), 4.2, 9.0, bevel=0.22, add_col=True, col_tag="vtx_fin")
        # Bronze outer spine armor rib
        b.add_beam("MAT_BRONZE_TRIM", (sx * 6.8, 0.0, 245.0), (sx * 18.6, 0.0, 308.5), 1.4, 2.6, bevel=0.06)
        # Glowing inner amber blade channel
        b.add_beam("MAT_EMISSIVE_AMBER", (sx * 2.5, 0.0, 246.0), (sx * 14.0, 0.0, 306.0), 1.4, 7.2, bevel=0.0)
        # Exposed open-web steel cross-ties along each fin inner spine
        for k in range(6):
            t = (k + 1) / 7.0
            fx = sx * (4.5 + 12.0 * t)
            fz = 244.0 + 64.0 * t
            b.add_box("MAT_STEEL_FRAME", fx, 0.0, fz, 1.8, 9.6, 0.48, bevel=0.04)
        b.add_box("MAT_EMISSIVE_RED", sx * 16.6, 0.0, 309.5, 1.15, 1.15, 1.65, bevel=0.05)

    # Central roof crown skylight spine between the V-fins
    b.add_chamfered_prism("MAT_STEEL_FRAME", 0, 0, 245.0, 250.5, 14.0, 14.0, chamfer=1.6, bevel=0.14)
    b.add_box("MAT_BRONZE_TRIM", 0, 0, 250.60, 10.0, 10.0, 0.35, bevel=0.04)

    return b


# ---------------------------------------------------------------------------
# 3. VFR Landmark: Valley Arch Viaduct (96 m wide x 62 m tall clear fly-through)
# ---------------------------------------------------------------------------
def build_valley_arch(mat_lib):
    b = CityAssetBuilder("vtx_landmark_valley_arch", mat_lib)
    span_half = 52.0
    deck_z = 78.0

    # Sculpted battered mountain-anchored concrete abutments (FREIGHT 01 pier language)
    for sx in (-1, 1):
        ax = sx * (span_half + 12.0)
        b.add_battered_pier("MAT_CONCRETE_DARK", ax, 0.0, -12.0, deck_z, 26.0, 24.0, 23.2, 21.4, bevel=0.35)
        b.add_box("MAT_STONE_PLINTH", ax, 0.0, deck_z - 3.6, 24.4, 22.4, 2.2, bevel=0.14)
        b.add_box("MAT_STEEL_FRAME", ax - sx * 11.7, 0.0, deck_z * 0.5, 1.4, 22.8, deck_z, bevel=0.14)
        # Recessed vertical architectural relief pockets + glowing amber uplight washes (FREIGHT 01 DNA!)
        for sy in (-7.2, 7.2):
            b.add_box("MAT_BRONZE_TRIM", ax - sx * 12.1, sy, deck_z * 0.48, 0.55, 2.4, deck_z * 0.82, bevel=0.05)
            b.add_box("MAT_EMISSIVE_AMBER", ax - sx * 12.35, sy, deck_z * 0.48, 0.28, 1.15, deck_z * 0.72, bevel=0.0)
        b.add_collider_box((ax, 0.0, (deck_z - 12.0) * 0.5), (24.0, 22.0, deck_z + 12.0), tag="abutment")

    # 14 exact MuJoCo arch rib colliders (preserves exact verified 95m x 67m VFR clearance!)
    arch_h = 66.0
    col_segs = 14
    for i in range(col_segs):
        t0 = -1.0 + 2.0 * i / col_segs
        t1 = -1.0 + 2.0 * (i + 1) / col_segs
        x0, x1 = t0 * span_half, t1 * span_half
        z0 = arch_h * (1.0 - t0 * t0) + 4.0
        z1 = arch_h * (1.0 - t1 * t1) + 4.0
        for sy in (-7.2, 7.2):
            va, vb = Vector((x0, sy, z0)), Vector((x1, sy, z1))
            delta = vb - va
            mid = (va + vb) * 0.5
            quat = delta.normalized().to_track_quat("Z", "Y")
            b.add_collider_box((mid.x, mid.y, mid.z), (4.0, 4.4, delta.length), quat=(quat.w, quat.x, quat.y, quat.z), tag="arch_rib")

    # 24-segment smooth twin parabolic concrete box-arch ribs + lateral underside steel X-bracing + cross-braced spandrels
    vis_segs = 24
    for i in range(vis_segs):
        t0 = -1.0 + 2.0 * i / vis_segs
        t1 = -1.0 + 2.0 * (i + 1) / vis_segs
        x0, x1 = t0 * span_half, t1 * span_half
        z0 = arch_h * (1.0 - t0 * t0) + 4.0
        z1 = arch_h * (1.0 - t1 * t1) + 4.0
        for sy in (-7.2, 7.2):
            b.add_beam("MAT_CONCRETE_CAST", (x0, sy, z0), (x1, sy, z1), 4.0, 4.4, bevel=0.22, add_col=False)
            b.add_beam("MAT_BRONZE_TRIM", (x0, sy + (2.15 if sy > 0 else -2.15), z0), (x1, sy + (2.15 if sy > 0 else -2.15), z1), 0.25, 0.65, bevel=0.02)
            b.add_beam("MAT_EMISSIVE_AMBER", (x0, sy, z0 - 2.32), (x1, sy, z1 - 2.32), 0.36, 0.24, bevel=0.0)

        # Lateral steel K/X-bracing struts tying the two parallel arch ribs together overhead
        if i % 2 == 0:
            xm, zm = 0.5 * (x0 + x1), 0.5 * (z0 + z1)
            b.add_beam("MAT_STEEL_FRAME", (x0, -7.2, z0), (x0, 7.2, z0), 0.85, 0.85, bevel=0.06)
            b.add_beam("MAT_STEEL_FRAME", (x0, -7.2, z0), (x1, 7.2, z1), 0.45, 0.45, bevel=0.04)
            b.add_beam("MAT_STEEL_FRAME", (x0, 7.2, z0), (x1, -7.2, z1), 0.45, 0.45, bevel=0.04)

            # Paired cross-braced steel spandrel columns tying arch ribs up to viaduct deck girder
            if deck_z - zm > 4.5:
                col_h = deck_z - 1.8 - zm
                for sy in (-7.2, 7.2):
                    b.add_box("MAT_STEEL_GUNMETAL", xm, sy, zm + col_h * 0.5, 1.5, 1.5, col_h, bevel=0.08)
                    b.add_box("MAT_BRONZE_TRIM", xm, sy, deck_z - 2.6, 1.75, 1.75, 0.35, bevel=0.03)
                # Transverse X-brace between paired spandrel columns when tall enough
                if col_h > 12.0:
                    b.add_beam("MAT_STEEL_FRAME", (xm, -7.2, zm + 2.0), (xm, 7.2, deck_z - 3.5), 0.42, 0.42, bevel=0.03)
                    b.add_beam("MAT_STEEL_FRAME", (xm, 7.2, zm + 2.0), (xm, -7.2, deck_z - 3.5), 0.42, 0.42, bevel=0.03)

    # Upper dual-carriageway cantilevered wet-asphalt viaduct deck (152 m span, 20.6 m wide)
    b.add_box("MAT_STEEL_GUNMETAL", 0.0, 0.0, deck_z - 1.65, 152.0, 20.6, 3.1, bevel=0.22)
    b.add_box("MAT_BRONZE_TRIM", 0.0, -10.32, deck_z - 0.55, 152.0, 0.18, 0.42, bevel=0.02)
    b.add_box("MAT_BRONZE_TRIM", 0.0, 10.32, deck_z - 0.55, 152.0, 0.18, 0.42, bevel=0.02)
    b.add_box("MAT_DECK_ASPHALT", 0.0, 0.0, deck_z + 0.04, 152.0, 18.2, 0.32, bevel=0.0)
    b.add_collider_box((0.0, 0.0, deck_z - 1.5), (152.0, 20.6, 3.4), tag="viaduct_deck")

    # Crisp white dashed lane markings on both carriageways
    for lane_y in (-4.8, 4.8):
        for dx in range(-68, 69, 10):
            b.add_box("MAT_PAINT_WHITE", float(dx), lane_y, deck_z + 0.201, 4.2, 0.24, 0.002, bevel=0.0)

    # Guardrails, pedestrian cable railings + semantic cyan/violet transit guide strips
    for sy, mat_e in [(-9.4, "MAT_EMISSIVE_CYAN"), (9.4, "MAT_EMISSIVE_VIOLET")]:
        b.add_box("MAT_CONCRETE_DARK", 0.0, sy, deck_z + 0.72, 152.0, 0.85, 1.05, bevel=0.08)
        b.add_box(mat_e, 0.0, sy * 0.90, deck_z + 0.34, 152.0, 0.24, 0.16, bevel=0.0)
        b.add_box(mat_e, 0.0, sy + (0.46 if sy > 0 else -0.46), deck_z - 1.2, 152.0, 0.16, 0.28, bevel=0.0)
        b.add_railing_span((-74.0, sy, deck_z + 1.24), (74.0, sy, deck_z + 1.24), height=0.85, spacing=8.0)
    b.add_box("MAT_CONCRETE_DARK", 0.0, 0.0, deck_z + 0.65, 152.0, 0.95, 1.0, bevel=0.08)

    for lx in range(-64, 65, 16):
        b.add_arched_streetlight(float(lx), 0.0, deck_z + 0.9, span_y=5.2, height=8.0)

    return b


# ---------------------------------------------------------------------------
# 4. Modular Coastal Causeway Span (48 m length, sculpted -24 m hammerhead piers)
# ---------------------------------------------------------------------------
def build_causeway_segment(mat_lib):
    b = CityAssetBuilder("vtx_causeway_segment", mat_lib)
    length, width = 48.0, 18.4

    # Chamfered cantilevered wing-box concrete girder (top at Z = 0.0 for clean snapping)
    b.add_box("MAT_CONCRETE_CAST", 0, 0, -1.15, length, width, 2.1, bevel=0.18)
    b.add_box("MAT_CONCRETE_DARK", 0, 0, -2.35, length, width - 5.2, 0.95, bevel=0.14)
    b.add_box("MAT_BRONZE_TRIM", 0, -width * 0.5 - 0.04, -0.35, length, 0.14, 0.28, bevel=0.02)
    b.add_box("MAT_BRONZE_TRIM", 0, width * 0.5 + 0.04, -0.35, length, 0.14, 0.28, bevel=0.02)
    b.add_box("MAT_DECK_ASPHALT", 0, 0, -0.08, length, width - 2.0, 0.16, bevel=0.0)
    b.add_collider_box((0, 0, -1.3), (length, width, 2.6), tag="causeway_deck")

    # Crisp white dashed highway lane markings
    for lane_y in (-4.4, 4.4):
        for dx in (-18.0, -6.0, 6.0, 18.0):
            b.add_box("MAT_PAINT_WHITE", dx, lane_y, 0.001, 4.4, 0.22, 0.002, bevel=0.0)

    # Twin sculpted hammerhead concrete pier bents extending to Z = -24 m (FREIGHT 01 pier DNA)
    for px in (-14.0, 14.0):
        b.add_battered_pier("MAT_CONCRETE_CAST", px, 0, -4.6, -2.2, 2.8, width - 5.0, 3.6, width - 1.8, bevel=0.16)
        b.add_box("MAT_STEEL_FRAME", px, 0, -11.0, 1.4, 9.2, 1.2, bevel=0.08)
        for py in (-5.6, 5.6):
            b.add_battered_pier("MAT_CONCRETE_DARK", px, py, -24.0, -4.4, 3.2, 3.2, 2.4, 2.4, bevel=0.16)
            # Recessed glowing amber uplight coves on pier faces
            b.add_box("MAT_EMISSIVE_AMBER", px, py + (1.42 if py > 0 else -1.42), -8.5, 0.45, 0.18, 6.2, bevel=0.0)
            b.add_collider_box((px, py, -14.0), (2.6, 2.6, 20.0), tag="pier")

    # Crash barriers + continuous cyan & violet coastal highway light ribbons
    for sy, mat_e in [(-8.6, "MAT_EMISSIVE_CYAN"), (8.6, "MAT_EMISSIVE_VIOLET")]:
        b.add_box("MAT_CONCRETE_DARK", 0, sy, 0.55, length, 0.78, 1.1, bevel=0.08)
        b.add_box(mat_e, 0, sy * 0.91, 0.18, length, 0.24, 0.16, bevel=0.0)
        b.add_box(mat_e, 0, sy + (0.44 if sy > 0 else -0.44), -0.85, length, 0.16, 0.30, bevel=0.0)

    # Center divider + arched twin boulevard streetlights
    b.add_box("MAT_CONCRETE_DARK", 0, 0, 0.50, length, 0.88, 1.0, bevel=0.08)
    for lx in (-16.0, 0.0, 16.0):
        b.add_arched_streetlight(lx, 0.0, 0.8, span_y=4.8, height=7.6)

    return b


# ---------------------------------------------------------------------------
# 5. Modular Urban Canyon Tower A (180 m Chamfered Meridian Corporate High-Rise)
# ---------------------------------------------------------------------------
def build_canyon_tower_a(mat_lib):
    b = CityAssetBuilder("vtx_canyon_tower_a", mat_lib)
    b.add_box("MAT_CONCRETE_DARK", 0, 0, -2.0, 38.0, 38.0, 4.0, bevel=0.2)

    # Double-height street colonnade retail arcade (0..9.6 m)
    b.add_street_colonnade(0, 0, 0.0, 9.6, 36.0, 36.0, chamfer=2.6, bay_spacing=6.0)

    tiers = [
        (9.6, 32.0, 36.0, 36.0, 2.6, "MAT_CONCRETE_CAST"),
        (32.0, 74.0, 30.0, 30.0, 2.4, "MAT_STEEL_GUNMETAL"),
        (80.5, 124.0, 30.0, 30.0, 2.4, "MAT_STEEL_GUNMETAL"),
        (124.0, 180.0, 22.0, 24.0, 2.0, "MAT_STEEL_GUNMETAL"),
    ]
    for z0, z1, wx, wy, ch, body_mat in tiers:
        b.add_chamfered_prism(body_mat, 0, 0, z0, z1, wx, wy, chamfer=ch, bevel=0.20)
        b.add_architectural_facade(
            0, 0, z0 + 1.0, z1 - 1.2, wx, wy, chamfer=ch, bay_w=3.4, bay_h=3.6,
            cornice_every=4, cornice_mat="MAT_BRONZE_TRIM", mullion_mat="MAT_STEEL_FRAME",
        )
        # Proud metallic corner pilasters with warm vertical trim
        for sx in (-1, 1):
            for sy in (-1, 1):
                b.add_box("MAT_STEEL_FRAME", sx * (wx * 0.5 - 0.55), sy * (wy * 0.5 - 0.55), 0.5 * (z0 + z1), 1.9, 1.9, (z1 - z0) + 0.3, bevel=0.14)

    # Dark recessed mechanical diagrid sky-band at z = 74..80.5 m (Meridian silhouette!)
    b.add_chamfered_prism("MAT_CONCRETE_DARK", 0, 0, 74.0, 80.5, 29.0, 29.0, chamfer=2.4, bevel=0.10)
    b.add_chamfered_prism("MAT_BRONZE_TRIM", 0, 0, 73.8, 74.3, 31.6, 31.6, chamfer=2.6, bevel=0.04)
    b.add_chamfered_prism("MAT_BRONZE_TRIM", 0, 0, 80.2, 80.7, 31.6, 31.6, chamfer=2.6, bevel=0.04)
    for sy in (-1, 1):
        yp = sy * 14.8
        for xi in (-9.6, -3.2, 3.2):
            b.add_beam("MAT_STEEL_FRAME", (xi, yp, 74.3), (xi + 6.4, yp, 80.2), 0.36, 0.32, bevel=0.03)
            b.add_beam("MAT_STEEL_FRAME", (xi + 6.4, yp, 74.3), (xi, yp, 80.2), 0.36, 0.32, bevel=0.03)

    # In the supplied layout the upper shaft has a 3 m setback on each side
    # of the bridge. Carry its threshold back to the shaft with a glazed
    # connector and a pair of knee braces. The east copy rotates by 180 deg.
    # The supplied collision boxes remain untouched. Docking returns are trim.
    for sy in (-1, 1):
        b.add_beam("MAT_STEEL_FRAME", (15.0, sy*2.6, 41.2), (17.95, sy*2.6, 45.4), 0.48, 0.52)
        b.add_box("MAT_BRONZE_TRIM", 17.77, sy*3.09, 47.6, .46, .31, 5.2)
        sides = (15.0, 17.87) if sy < 0 else (17.87, 15.0)
        a, c = sides
        b.add_window_quad((a,sy*2.85,45.82),(c,sy*2.85,45.82),
                          (c,sy*2.85,49.44),(a,sy*2.85,49.44))
    b.add_box("MAT_STEEL_GUNMETAL", 16.45, 0, 45.47, 3.1, 6.34, .92)
    b.add_box("MAT_STEEL_GUNMETAL", 16.45, 0, 49.79, 3.1, 6.62, .8)
    b.add_box("MAT_CONCRETE_DARK", 16.4, 0, 47.55, 2.4, 4.75, 4.1)

    # Exact MuJoCo tier colliders preserved verbatim
    for idx, (z0, z1, wx, wy) in enumerate([
        (0.0, 32.0, 36.0, 36.0),
        (32.0, 124.0, 30.0, 30.0),
        (124.0, 180.0, 22.0, 24.0),
    ]):
        b.add_collider_box((0, 0, (z0 + z1) * 0.5), (wx + 0.6, wy + 0.6, z1 - z0), tag=f"tier_{idx}")

    # Louvered rooftop mechanical crown screen + bronze fascia + twin aviation beacons
    b.add_chamfered_prism("MAT_CONCRETE_DARK", 0, 0, 180.0, 186.0, 16.0, 18.0, chamfer=1.6, bevel=0.16)
    for lz in (181.2, 182.6, 184.0, 185.4):
        b.add_chamfered_prism("MAT_STEEL_FRAME", 0, 0, lz - 0.16, lz + 0.16, 16.9, 18.9, chamfer=1.7, bevel=0.03)
    b.add_chamfered_prism("MAT_BRONZE_TRIM", 0, 0, 185.8, 186.3, 17.2, 19.2, chamfer=1.7, bevel=0.04)
    b.add_collider_box((0, 0, 183.0), (16.0, 18.0, 6.0), tag="penthouse")
    for sx in (-9.5, 9.5):
        b.add_cylinder("MAT_STEEL_FRAME", sx, 0, 180.0, 0.28, 0.10, 14.0, segs=8)
        b.add_box("MAT_EMISSIVE_RED", sx, 0, 194.3, 0.60, 0.60, 0.80, bevel=0.04)
    return b


# ---------------------------------------------------------------------------
# 6. Modular Urban Canyon Tower B (125 m Setback + FREIGHT-01 Rooftop H-Pad)
# ---------------------------------------------------------------------------
def build_canyon_tower_b(mat_lib):
    b = CityAssetBuilder("vtx_canyon_tower_b", mat_lib)
    b.add_box("MAT_CONCRETE_DARK", 0, 0, -2.0, 44.0, 38.0, 4.0, bevel=0.2)

    # Double-height street colonnade + chamfered wide podium (0..64 m)
    b.add_street_colonnade(0, 0, 0.0, 9.6, 42.0, 36.0, chamfer=2.6, bay_spacing=6.2)
    b.add_chamfered_prism("MAT_CONCRETE_CAST", 0, 0, 9.6, 64.0, 42.0, 36.0, chamfer=2.6, bevel=0.20)
    b.add_architectural_facade(
        0, 0, 10.6, 62.6, 42.0, 36.0, chamfer=2.6, bay_w=3.5, bay_h=3.6,
        cornice_every=4, cornice_mat="MAT_BRONZE_TRIM", mullion_mat="MAT_STEEL_FRAME",
    )
    b.add_collider_box((0, 0, 32.0), (42.4, 36.4, 64.0), tag="podium")

    # Offset north upper slab (64..125 m) leaving wide unobstructed VTOL descent funnel on south deck
    b.add_chamfered_prism("MAT_STEEL_GUNMETAL", 0, 9.5, 64.0, 125.0, 36.0, 16.0, chamfer=2.0, bevel=0.20)
    b.add_architectural_facade(
        0, 9.5, 66.2, 123.0, 36.0, 16.0, chamfer=2.0, bay_w=3.4, bay_h=3.6,
        cornice_every=4, cornice_mat="MAT_BRONZE_TRIM", mullion_mat="MAT_STEEL_FRAME",
        amber_cove_cornice=True,
    )
    b.add_collider_box((0, 9.5, 94.5), (36.4, 16.4, 61.0), tag="upper_slab")
    b.add_chamfered_prism("MAT_BRONZE_TRIM", 0, 9.5, 124.2, 125.1, 37.2, 17.2, chamfer=2.2, bevel=0.06)
    b.add_box("MAT_EMISSIVE_AMBER", 0, 9.5, 124.0, 36.8, 16.8, 0.35, bevel=0.0)
    b.add_box("MAT_EMISSIVE_RED", -17.5, 17.5, 125.5, 0.65, 0.65, 0.85, bevel=0.04)
    b.add_box("MAT_EMISSIVE_RED", 17.5, 17.5, 125.5, 0.65, 0.65, 0.85, bevel=0.04)

    # Dispatch booth offset to the west of the entire descent funnel.
    b.add_box("MAT_STEEL_GUNMETAL", -13.5, 0.8, 66.2, 6.2, 2.2, 4.4, bevel=0.08)
    b.add_window_quad((-16.2, -0.36, 64.8), (-10.8, -0.36, 64.8), (-10.8, -0.36, 67.8), (-16.2, -0.36, 67.8), 2.7, 3.0)
    b.add_box("MAT_BRONZE_TRIM", -13.5, 0.8, 68.5, 6.6, 2.6, 0.22, bevel=0.02)
    b.add_box("MAT_EMISSIVE_AMBER", -13.5, -0.38, 68.1, 5.4, 0.14, 0.16, bevel=0.0)

    # Open unobstructed FREIGHT-01-grade Argon R6 rooftop VTOL landing pad on south shelf (Z = 64.0..64.88 m)
    b.add_freight01_helipad(0.0, -8.5, 64.0, radius=9.2)
    b.add_railing_span((-20.4, -17.5, 64.0), (-11.0, -17.5, 64.0))
    b.add_railing_span((11.0, -17.5, 64.0), (20.4, -17.5, 64.0))
    b.add_railing_span((-20.4, -17.5, 64.0), (-20.4, 0.5, 64.0))
    b.add_railing_span((20.4, -17.5, 64.0), (20.4, 0.5, 64.0))
    return b


# ---------------------------------------------------------------------------
# 7. Modular 42 m Urban Canyon Skybridge (AIRPORT LANDING Open-Web Truss Gallery)
# ---------------------------------------------------------------------------
def build_canyon_skybridge(mat_lib):
    b = CityAssetBuilder("vtx_canyon_skybridge", mat_lib)
    length, width, height = 42.0, 6.4, 5.2

    # Chamfered steel bottom box-girder + recessed warm linear soffit lighting + underside cross-ribs
    b.add_box("MAT_STEEL_GUNMETAL", 0, 0, 0.50, length, width, 0.86, bevel=0.10)
    b.add_box("MAT_BRONZE_TRIM", 0, -width * 0.5 - 0.04, 0.50, length, 0.12, 0.24, bevel=0.02)
    b.add_box("MAT_BRONZE_TRIM", 0, width * 0.5 + 0.04, 0.50, length, 0.12, 0.24, bevel=0.02)
    b.add_box("MAT_EMISSIVE_AMBER", 0, 0, 0.035, length - 2.0, 0.45, 0.07, bevel=0.0)
    for rx in range(-18, 19, 6):
        b.add_box("MAT_STEEL_FRAME", float(rx), 0, 0.11, 0.42, width - 0.4, 0.22, bevel=0.02)

    # Upper roof fascia + bronze crown trim
    b.add_box("MAT_STEEL_GUNMETAL", 0, 0, height - 0.40, length, width + 0.35, 0.80, bevel=0.10)
    b.add_box("MAT_BRONZE_TRIM", 0, -width * 0.5 - 0.20, height - 0.22, length + 0.2, 0.14, 0.20, bevel=0.02)
    b.add_box("MAT_BRONZE_TRIM", 0, width * 0.5 + 0.20, height - 0.22, length + 0.2, 0.14, 0.20, bevel=0.02)
    b.add_collider_box((0, 0, height * 0.5), (length, width, height), tag="skybridge")

    # Recessed parallax glazed corridor walls + vertical mullions
    b.add_window_quad((-20.2, -2.85, 0.92), (20.2, -2.85, 0.92), (20.2, -2.85, height - 0.82), (-20.2, -2.85, height - 0.82), 3.4, 3.5)
    b.add_window_quad((20.2, 2.85, 0.92), (-20.2, 2.85, 0.92), (-20.2, 2.85, height - 0.82), (20.2, 2.85, height - 0.82), 3.4, 3.5)
    for bay in range(13):
        mx = -20.2 + 40.4 * bay / 12
        b.add_box("MAT_BRONZE_TRIM", float(mx), -2.92, height * 0.5, 0.14, 0.14, height - 1.65, bevel=0.01)
        b.add_box("MAT_BRONZE_TRIM", float(mx), 2.92, height * 0.5, 0.14, 0.14, height - 1.65, bevel=0.01)

    # True 7-bay 3D external open-web Warren/X steel truss with top/bottom chords & glowing guide strips
    bays = 7
    bay_len = length / bays
    for sy, edge_mat in [(-3.28, "MAT_EMISSIVE_CYAN"), (3.28, "MAT_EMISSIVE_AMBER")]:
        b.add_box("MAT_STEEL_FRAME", 0, sy, 0.55, length, 0.34, 0.26, bevel=0.03)
        b.add_box("MAT_STEEL_FRAME", 0, sy, height - 0.55, length, 0.34, 0.26, bevel=0.03)
        for i in range(bays):
            x0 = -length * 0.5 + i * bay_len
            x1 = x0 + bay_len
            b.add_beam("MAT_STEEL_FRAME", (x0, sy, 0.45), (x0, sy, height - 0.45), 0.36, 0.36, bevel=0.03)
            b.add_beam("MAT_STEEL_FRAME", (x0, sy, 0.55), (x1, sy, height - 0.55), 0.28, 0.26, bevel=0.03)
            b.add_beam("MAT_STEEL_FRAME", (x1, sy, 0.55), (x0, sy, height - 0.55), 0.28, 0.26, bevel=0.03)
        b.add_beam("MAT_STEEL_FRAME", (length * 0.5, sy, 0.45), (length * 0.5, sy, height - 0.45), 0.36, 0.36, bevel=0.03)
        b.add_box(edge_mat, 0, sy, 0.16, length - 1.0, 0.18, 0.22, bevel=0.0)
    return b


# ---------------------------------------------------------------------------
# Slice Assembly Layout (Z-up meters: 42 m primary avenue + waterfront basin)
# ---------------------------------------------------------------------------
SLICE_PLACEMENTS = [
    ("OCULUS_01", "vtx_landmark_oculus_tower", (0.0, 140.0, 0.0), 0.0),
    ("SPIRE_01", "vtx_landmark_central_spire", (-95.0, 95.0, 0.0), 0.0),
    ("VALLEY_ARCH_01", "vtx_landmark_valley_arch", (0.0, -180.0, 0.0), 0.0),
    ("TOWER_A_W1", "vtx_canyon_tower_a", (-39.0, 0.0, 0.0), 0.0),
    ("TOWER_A_E1", "vtx_canyon_tower_a", (39.0, 0.0, 0.0), 180.0),
    ("TOWER_B_W2", "vtx_canyon_tower_b", (-42.0, -68.0, 0.0), 0.0),
    ("TOWER_B_E2", "vtx_canyon_tower_b", (42.0, -68.0, 0.0), 0.0),
    ("SKYBRIDGE_01", "vtx_canyon_skybridge", (0.0, 0.0, 45.0), 0.0),
    ("CAUSEWAY_W", "vtx_causeway_segment", (-48.0, 210.0, 12.0), 0.0),
    ("CAUSEWAY_C", "vtx_causeway_segment", (0.0, 210.0, 12.0), 0.0),
    ("CAUSEWAY_E", "vtx_causeway_segment", (48.0, 210.0, 12.0), 0.0),
]


def export_selected_glb(objs, filepath):
    bpy.ops.object.select_all(action="DESELECT")
    for obj in objs:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_materials="EXPORT",
        export_normals=True,
        export_texcoords=True,
    )


COLLIDER_TAG_RGBA = {
    "podium": "0.24 0.27 0.32 1",
    "shaft": "0.14 0.17 0.22 1",
    "shaft_tier": "0.16 0.20 0.26 1",
    "ring_cradle": "0.28 0.33 0.40 1",
    "oculus_ring": "0.18 0.72 0.88 1",
    "vtx_fin": "0.95 0.60 0.16 1",
    "abutment": "0.20 0.22 0.26 1",
    "arch_rib": "0.78 0.56 0.24 1",
    "viaduct_deck": "0.18 0.21 0.26 1",
    "causeway_deck": "0.22 0.25 0.30 1",
    "pier": "0.14 0.16 0.19 1",
    "tier_0": "0.26 0.29 0.34 1",
    "tier_1": "0.19 0.23 0.29 1",
    "tier_2": "0.15 0.19 0.26 1",
    "penthouse": "0.34 0.22 0.24 1",
    "upper_slab": "0.18 0.24 0.32 1",
    "helipad": "0.94 0.72 0.18 1",
    "skybridge": "0.52 0.36 0.86 1",
    "structure": "0.30 0.34 0.40 1",
}


def write_mujoco_city(out_dir, assets_meta):
    xml = [
        '<!-- VTX Vaderland City Slice — 1:1 Z-Up MuJoCo 3.17.0 Collision Manifest -->',
        '<mujoco model="vaderland_city_slice">',
        '  <compiler angle="degree" coordinate="local"/>',
        '  <option timestep="0.0025" gravity="0 0 -9.81"/>',
        '  <visual>',
        '    <global offwidth="1920" offheight="1080"/>',
        '    <headlight ambient="0.32 0.36 0.44" diffuse="0.78 0.82 0.90" specular="0.35 0.38 0.44"/>',
        '    <rgba haze="0.05 0.08 0.14 1"/>',
        '    <map znear="0.2" zfar="1400"/>',
        '  </visual>',
        '  <asset>',
        '    <texture name="skybox" type="skybox" builtin="gradient" rgb1="0.08 0.13 0.24" rgb2="0.02 0.03 0.06" width="512" height="512"/>',
        '    <texture name="basin_grid" type="2d" builtin="checker" rgb1="0.07 0.08 0.11" rgb2="0.10 0.12 0.16" width="512" height="512" mark="edge" markrgb="0.18 0.22 0.28"/>',
        '    <material name="mat_basin_ground" texture="basin_grid" texrepeat="60 60" texuniform="true" reflectance="0.06" roughness="0.82" metallic="0.05"/>',
        '  </asset>',
        '  <worldbody>',
        '    <light name="city_key" pos="180 -240 340" dir="-0.4 0.5 -0.75" diffuse="0.82 0.86 0.96" specular="0.30 0.34 0.42"/>',
        '    <light name="city_rim" pos="-240 220 220" dir="0.6 -0.5 -0.45" diffuse="0.65 0.40 0.22" specular="0.18 0.12 0.08"/>',
        '    <camera name="canyon_hero" pos="215 -395 190" xyaxes="0.868 0.496 0.000 -0.140 0.245 0.959"/>',
        '    <camera name="canyon_approach" pos="0 -145 58" xyaxes="1.000 0.000 0.000 0.000 0.200 0.980"/>',
        '    <camera name="valley_arch_cam" pos="95 -285 68" xyaxes="0.740 0.673 0.000 -0.105 0.116 0.988"/>',
        '    <geom name="basin_ground" type="plane" pos="0 0 0" size="500 500 0.1" material="mat_basin_ground"/>',
    ]
    manifest = {"coordinate_system": "Blender_Z_up_equals_MuJoCo_Z_up", "assets": {}, "placements": []}

    for name, info in assets_meta.items():
        manifest["assets"][name] = {
            "glb": f"{name}.glb",
            "verts": info["verts"],
            "tris": info["tris"],
            "colliders": info["colliders"],
        }

    for inst_id, asset_name, (px, py, pz), yaw_deg in SLICE_PLACEMENTS:
        info = assets_meta[asset_name]
        xml.append(f'    <body name="{inst_id}" pos="{px:.3f} {py:.3f} {pz:.3f}" euler="0 0 {yaw_deg:.2f}">')
        for ci, c in enumerate(info["colliders"]):
            cx, cy, cz = c["pos"]
            sx, sy, sz = c["size"]
            qw, qx, qy, qz = c["quat"]
            rgba = COLLIDER_TAG_RGBA.get(c["tag"], COLLIDER_TAG_RGBA["structure"])
            xml.append(
                f'      <geom name="{inst_id}_{c["tag"]}_{ci}" type="box" '
                f'pos="{cx:.3f} {cy:.3f} {cz:.3f}" '
                f'size="{sx * 0.5:.3f} {sy * 0.5:.3f} {sz * 0.5:.3f}" '
                f'quat="{qw:.5f} {qx:.5f} {qy:.5f} {qz:.5f}" rgba="{rgba}"/>'
            )
        xml.append('    </body>')
        manifest["placements"].append({
            "id": inst_id,
            "asset": asset_name,
            "pos_zup": [px, py, pz],
            "yaw_deg": yaw_deg,
        })

    xml.extend(['  </worldbody>', '</mujoco>', ''])
    with open(os.path.join(out_dir, "vaderland_city_mujoco.xml"), "w", encoding="utf-8") as f:
        f.write("\n".join(xml))
    with open(os.path.join(out_dir, "vaderland_city_manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)


def setup_slice_dusk_stage():
    """Configure dusk world, lighting, and hero camera for the city slice .blend."""
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0

    world = bpy.data.worlds.new("Vaderland_Dusk_World")
    scene.world = world
    if bpy.app.version < (5, 0, 0):
        world.use_nodes = True
    if world.node_tree is not None:
        bg = world.node_tree.nodes.get("Background")
        if bg is not None:
            bg.inputs["Color"].default_value = (0.016, 0.026, 0.056, 1.0)
            bg.inputs["Strength"].default_value = 0.80

    sun_data = bpy.data.lights.new("Vaderland_Moonlight_Key", type="SUN")
    sun_data.energy = 2.6
    sun_data.color = (0.72, 0.82, 1.0)
    sun_obj = bpy.data.objects.new("Vaderland_Moonlight_Key", sun_data)
    sun_obj.rotation_euler = (math.radians(46), math.radians(14), math.radians(30))
    bpy.context.collection.objects.link(sun_obj)

    rim_data = bpy.data.lights.new("Vaderland_Horizon_Rim", type="SUN")
    rim_data.energy = 1.5
    rim_data.color = (1.0, 0.58, 0.26)
    rim_obj = bpy.data.objects.new("Vaderland_Horizon_Rim", rim_data)
    rim_obj.rotation_euler = (math.radians(74), math.radians(-10), math.radians(-145))
    bpy.context.collection.objects.link(rim_obj)

    cam_data = bpy.data.cameras.new("Vaderland_Hero_Camera")
    cam_data.lens = 24.0
    cam_data.clip_start = 0.5
    cam_data.clip_end = 2500.0
    cam_obj = bpy.data.objects.new("Vaderland_Hero_Camera", cam_data)
    cam_pos = Vector((230.0, -405.0, 215.0))
    target = Vector((-18.0, 35.0, 125.0))
    cam_obj.location = cam_pos
    cam_obj.rotation_euler = (target - cam_pos).to_track_quat("-Z", "Y").to_euler()
    bpy.context.collection.objects.link(cam_obj)
    scene.camera = cam_obj
    return cam_obj


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    parser.add_argument("--reference-manifest", required=True, type=Path)
    args = parser.parse_args(argv)
    original = json.loads(args.reference_manifest.read_bytes())
    if args.reference_manifest.resolve().parent == Path(args.out).resolve():
        raise ValueError("Export into a separate directory")
    os.makedirs(args.out, exist_ok=True)

    reset_scene()
    bpy.context.preferences.filepaths.save_version = 0
    mat_lib = build_material_library()

    builders = [
        build_oculus_tower(mat_lib),
        build_central_spire(mat_lib),
        build_valley_arch(mat_lib),
        build_causeway_segment(mat_lib),
        build_canyon_tower_a(mat_lib),
        build_canyon_tower_b(mat_lib),
        build_canyon_skybridge(mat_lib),
    ]

    proto_objs = {}
    assets_meta = {}
    for b in builders:
        if b.colliders != original["assets"][b.name]["colliders"]:
            raise ValueError(f"Collider drift on {b.name}")
        obj = b.finalize_object()
        glb_path = os.path.join(args.out, f"{b.name}.glb")
        export_selected_glb([obj], glb_path)
        v_cnt = len(obj.data.vertices)
        t_cnt = sum(len(p.vertices) - 2 for p in obj.data.polygons)
        proto_objs[b.name] = obj
        assets_meta[b.name] = {"verts": v_cnt, "tris": t_cnt, "colliders": b.colliders}
        print(f"EXPORTED {glb_path} ({v_cnt} verts, {t_cnt} tris, {len(b.colliders)} MuJoCo colliders)")

    # Build full Vaderland urban canyon + waterfront slice GLB using linked mesh instances
    slice_objs = []
    # Meridian Boulevard wet asphalt 42 m primary avenue + dashed lane markings + granite curbs + cyan/violet ribbons
    avenue = CityAssetBuilder("vaderland_avenue_floor", mat_lib)
    # Stop at the Oculus arrival forecourt. Extending straight through its
    # podium created coplanar asphalt on the plinth and an inaccessible spur.
    road_end = 108.8
    road_span = 210.0 + road_end
    road_center = (road_end - 210.0)/2
    avenue.add_box("MAT_DECK_ASPHALT", 0, road_center, -0.10, 40.0, road_span, 0.20, bevel=0.0, uv_scale=0.05)
    for sx in (-20.0, 20.0):
        avenue.add_box("MAT_STONE_PLINTH", sx, road_center, 0.14, 1.2, road_span, 0.36, bevel=0.04)
    avenue.add_box("MAT_EMISSIVE_CYAN", -19.2, road_center, 0.012, 0.35, road_span, 0.024, bevel=0.0)
    avenue.add_box("MAT_EMISSIVE_VIOLET", 19.2, road_center, 0.012, 0.35, road_span, 0.024, bevel=0.0)
    # Dashed white Meridian Boulevard lane markings (4 lanes)
    for lx in (-9.6, 0.0, 9.6):
        for ly in range(-190, 100, 16):
            avenue.add_box("MAT_PAINT_WHITE", lx, float(ly), 0.001, 0.28, 5.4, 0.002, bevel=0.0)
    avenue.add_box("MAT_PAINT_WHITE", 0, road_end-4., .001, 38., .35, .002, bevel=0.)
    slice_objs.append(avenue.finalize_object())

    for inst_id, asset_name, pos, yaw_deg in SLICE_PLACEMENTS:
        src = proto_objs[asset_name]
        inst = bpy.data.objects.new(inst_id, src.data)
        inst.location = pos
        inst.rotation_euler = (0.0, 0.0, math.radians(yaw_deg))
        bpy.context.collection.objects.link(inst)
        slice_objs.append(inst)

    slice_path = os.path.join(args.out, "vaderland_city_slice.glb")
    export_selected_glb(slice_objs, slice_path)
    print(f"EXPORTED {slice_path} ({len(slice_objs)} placed objects)")

    write_mujoco_city(args.out, assets_meta)
    exported = json.loads((Path(args.out)/"vaderland_city_manifest.json").read_bytes())
    if exported["placements"] != original["placements"] or exported["assets"].keys()!=original["assets"].keys():
        raise ValueError("Slice layout changed")
    mjcf = "vaderland_city_mujoco.xml"
    if (Path(args.out)/mjcf).read_bytes() != args.reference_manifest.with_name(mjcf).read_bytes():
        raise ValueError("Generated collision XML differs from reference")
    print(f"WROTE vaderland_city_mujoco.xml & manifest into {args.out}")

    # Remove unplaced origin prototypes before saving clean city slice .blend
    for obj in proto_objs.values():
        bpy.data.objects.remove(obj, do_unlink=True)

    basin = CityAssetBuilder("vaderland_basin_ground", mat_lib)
    basin.add_box("MAT_CONCRETE_DARK", 0, 10.0, -0.35, 700.0, 700.0, 0.50, bevel=0.0, uv_scale=0.02)
    basin.finalize_object()

    setup_slice_dusk_stage()
    bpy.context.view_layer.update()

    blend_path = os.path.join(args.out, "vaderland_city_slice.blend")
    bpy.ops.wm.save_as_mainfile(filepath=blend_path)
    print(f"SAVED {blend_path}")


if __name__ == "__main__":
    main()
