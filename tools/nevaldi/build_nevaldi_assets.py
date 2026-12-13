#!/usr/bin/env python3
"""
Parametric Blender 4.0.2 Master, glTF 2.0 (.glb), MuJoCo Per-Body Visual (.obj),
and Studio Cycles Render Pipeline for the VTX JS - Nevaldi (R0.1) Hover/Road Bike.

Bespoke Livery (Owner Directive):
    - Deep Metallic Petrol-Teal 2x2 Twill Carbon aero shell & nose/flank/tail bodywork
    - Darker Stealth-Teal Matte Carbon V-belly pan, underbody duct shrouds & fork arches
    - Brushed Slate-Teal Titanium (Ti-6Al-4V) cheek chevrons, rear swingarm & triple clamp
    - Dual-Tone Emissive Lighting: Electric Teal DRL/outer wheel halos/sills (#00E5CC)
      paired with Vivid Burnt-Orange glows (#FF5A14) on chin intake slashes, overhanging
      tail blade, inner hubless wheel cores, rear saddle lumbar arc, HUD highlight &
      underbody hover lift-fan plasma core rings!

Usage:
    blender --background --python tools/nevaldi/build_nevaldi_assets.py -- --profile all
    blender --background --python tools/nevaldi/build_nevaldi_assets.py -- --profile nv001 --skip-renders
    blender --background --python tools/nevaldi/build_nevaldi_assets.py -- --profile nv001 --samples 48

Coordinate Systems:
    - Blender / VTX / MuJoCo (.blend & .obj): Right-handed Z-up (+X forward, +Y left, +Z up), 1 unit = 1.0 m (SI).
    - glTF 2.0 (.glb): Standard right-handed Y-up via export_yup=True: (x, y, z)_VTX -> (x, z, -y)_glTF.
    - Road plane at Z = 0.000 m (Y_glTF = 0.000 m); datum origin midway between front/rear axle projections.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

# Ensure Blender's bundled Python 3.12 can import numpy from the project venv for io_scene_gltf2!
_VENV_SITE = Path("/home/antigravity/.venvs/nevaldi/lib/python3.12/site-packages")
if _VENV_SITE.is_dir() and str(_VENV_SITE) not in sys.path:
    sys.path.append(str(_VENV_SITE))

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

WORKTREE_ROOT = Path(__file__).resolve().parents[2]
TEX_DIR = WORKTREE_ROOT / "assets" / "derived" / "nevaldi" / "textures"
DERIVED_DIR = WORKTREE_ROOT / "assets" / "derived" / "nevaldi"
PUBLIC_ASSETS_DIR = WORKTREE_ROOT / "public" / "assets"
IMAGES_DIR = WORKTREE_ROOT / "docs" / "nevaldi" / "images"


# ==============================================================================
# 1. PARAMETRIC VEHICLE PROFILES (EXACT MATCH TO MUJOCO REFERENCE SCRIPT)
# ==============================================================================


@dataclass(frozen=True)
class VehicleProfile:
    profile_id: str
    document_ref: str
    length_m: float
    width_m: float
    height_m: float
    wheelbase_m: float
    nose_x_m: float
    tail_x_m: float
    front_axle_x_m: float
    rear_axle_x_m: float
    front_wheel_radius_m: float
    rear_wheel_radius_m: float
    front_tyre_width_m: float
    rear_tyre_width_m: float
    seat_height_m: float
    bar_span_m: float
    bar_height_m: float
    belly_clearance_m: float
    steering_limit_deg: float
    rake_deg: float
    trail_m: float
    hover_tyre_gap_m: float
    hover_gap_min_m: float
    hover_gap_max_m: float
    lift_stations_xyz_m: Tuple[
        Tuple[float, float, float],
        Tuple[float, float, float],
        Tuple[float, float, float],
        Tuple[float, float, float],
    ]
    lift_disk_diameter_m: float
    peak_vertical_lift_n: float
    max_station_thrust_n: float
    vehicle_mass_kg: float
    rider_mass_kg: float
    assumed_loaded_cg_xyz_m: Tuple[float, float, float]
    target_lean_deg: float
    sim_rate_hz: int
    footrest_xyz_m: Tuple[float, float, float]  # (+Y left side)

    @property
    def rake_rad(self) -> float:
        return math.radians(self.rake_deg)

    @property
    def z_head(self) -> float:
        return min(self.height_m - 0.12, 0.78)

    @property
    def x_head(self) -> float:
        return (self.front_axle_x_m + self.trail_m) - self.z_head * math.tan(self.rake_rad)

    @property
    def fork_axis(self) -> Tuple[float, float, float]:
        return (-math.sin(self.rake_rad), 0.0, math.cos(self.rake_rad))

    @property
    def dx_head_to_axle(self) -> float:
        return self.front_axle_x_m - self.x_head

    @property
    def dz_head_to_axle(self) -> float:
        return self.front_wheel_radius_m - self.z_head

    @property
    def x_seat_center(self) -> float:
        return -0.36 if self.profile_id == "nv001" else -0.48


PROFILES: Dict[str, VehicleProfile] = {
    "nv001": VehicleProfile(
        profile_id="nv001",
        document_ref="NV-001 / VTX_JS_Nevaldi_Parameters_R0.1.json (13 Dec 2026)",
        length_m=3.400,
        width_m=0.860,
        height_m=0.900,
        wheelbase_m=2.420,
        nose_x_m=1.730,
        tail_x_m=-1.670,
        front_axle_x_m=1.210,
        rear_axle_x_m=-1.210,
        front_wheel_radius_m=0.380,
        rear_wheel_radius_m=0.410,
        front_tyre_width_m=0.220,
        rear_tyre_width_m=0.300,
        seat_height_m=0.640,
        bar_span_m=0.840,
        bar_height_m=0.880,
        belly_clearance_m=0.180,
        steering_limit_deg=28.0,
        rake_deg=22.0,
        trail_m=0.110,
        hover_tyre_gap_m=0.350,
        hover_gap_min_m=0.150,
        hover_gap_max_m=0.700,
        lift_stations_xyz_m=(
            (0.980, 0.250, 0.250),
            (0.980, -0.250, 0.250),
            (-1.000, 0.250, 0.250),
            (-1.000, -0.250, 0.250),
        ),
        lift_disk_diameter_m=0.300,
        peak_vertical_lift_n=3971.69325,
        max_station_thrust_n=1000.0,
        vehicle_mass_kg=215.0,
        rider_mass_kg=85.0,
        assumed_loaded_cg_xyz_m=(0.000, 0.000, 0.720),
        target_lean_deg=38.66,
        sim_rate_hz=400,
        footrest_xyz_m=(-0.180, 0.260, 0.295),
    ),
    "drawing_r01": VehicleProfile(
        profile_id="drawing_r01",
        document_ref="VTX_JS-Nevaldi_R01_Engineering_Spec.txt / GA Drawing (13 Dec 2026)",
        length_m=3.400,
        width_m=0.920,
        height_m=0.920,
        wheelbase_m=2.480,
        nose_x_m=1.700,
        tail_x_m=-1.700,
        front_axle_x_m=1.240,
        rear_axle_x_m=-1.240,
        front_wheel_radius_m=0.420,
        rear_wheel_radius_m=0.420,
        front_tyre_width_m=0.180,
        rear_tyre_width_m=0.260,
        seat_height_m=0.630,
        bar_span_m=0.780,
        bar_height_m=0.900,
        belly_clearance_m=0.140,
        steering_limit_deg=24.0,
        rake_deg=22.0,
        trail_m=0.115,
        hover_tyre_gap_m=0.300,
        hover_gap_min_m=0.150,
        hover_gap_max_m=0.700,
        lift_stations_xyz_m=(
            (0.580, 0.280, 0.480),
            (0.580, -0.280, 0.480),
            (-0.620, 0.280, 0.480),
            (-0.620, -0.280, 0.480),
        ),
        lift_disk_diameter_m=0.300,
        peak_vertical_lift_n=4200.0,
        max_station_thrust_n=1050.0,
        vehicle_mass_kg=235.0,
        rider_mass_kg=85.0,
        assumed_loaded_cg_xyz_m=(-0.070, 0.000, 0.580),
        target_lean_deg=35.0,
        sim_rate_hz=400,
        footrest_xyz_m=(-0.150, 0.360, 0.280),
    ),
}


# ==============================================================================
# 2. SCENE RESET, COLLECTIONS & TEAL + BURNT-ORANGE PBR MATERIAL SYSTEM
# ==============================================================================


def clear_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    scene.unit_settings.length_unit = "METERS"


def make_collection(name: str, parent: Optional[bpy.types.Collection] = None) -> bpy.types.Collection:
    col = bpy.data.collections.new(name)
    if parent is None:
        bpy.context.scene.collection.children.link(col)
    else:
        parent.children.link(col)
    return col


def link_obj(obj: bpy.types.Object, col: bpy.types.Collection) -> bpy.types.Object:
    for c in list(obj.users_collection):
        c.objects.unlink(obj)
    col.objects.link(obj)
    return obj


def _load_image(filename: str, colorspace: str = "sRGB") -> bpy.types.Image:
    path = TEX_DIR / filename
    if not path.exists():
        raise FileNotFoundError(f"Missing texture {path}. Run generate_textures.py first.")
    img = bpy.data.images.load(str(path), check_existing=True)
    img.colorspace_settings.name = colorspace
    return img


def build_materials() -> Dict[str, bpy.types.Material]:
    mats: Dict[str, bpy.types.Material] = {}

    def new_bsdf(name: str) -> Tuple[bpy.types.Material, bpy.types.ShaderNodeBsdfPrincipled, bpy.types.NodeTree]:
        m = bpy.data.materials.new(name=name)
        m.use_nodes = True
        nt = m.node_tree
        nt.nodes.clear()
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        out.location = (520, 0)
        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
        bsdf.location = (180, 0)
        nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
        return m, bsdf, nt

    def add_tex(nt, img, loc, non_color=False):
        node = nt.nodes.new("ShaderNodeTexImage")
        node.image = img
        node.location = loc
        if non_color:
            img.colorspace_settings.name = "Non-Color"
        return node

    # 1. Deep Metallic Petrol-Teal 2x2 Twill Carbon (Main aero canopy, flanks, tail)
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Teal_Carbon_Satin")
    t_alb = add_tex(nt, _load_image("teal_carbon_albedo.png", "sRGB"), (-420, 260))
    t_rgh = add_tex(nt, _load_image("teal_carbon_roughness.png", "Non-Color"), (-420, 0), True)
    t_bmp = add_tex(nt, _load_image("teal_carbon_bump.png", "Non-Color"), (-420, -260), True)
    bump = nt.nodes.new("ShaderNodeBump")
    bump.location = (-80, -240)
    bump.inputs["Strength"].default_value = 0.24
    bump.inputs["Distance"].default_value = 0.0015
    nt.links.new(t_alb.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(t_rgh.outputs["Color"], bsdf.inputs["Roughness"])
    nt.links.new(t_bmp.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    bsdf.inputs["Metallic"].default_value = 0.30
    bsdf.inputs["Specular IOR Level"].default_value = 0.65
    bsdf.inputs["Coat Weight"].default_value = 0.80
    bsdf.inputs["Coat Roughness"].default_value = 0.07
    mats[m.name] = m

    # 2. Darker Deep-Teal Matte Structural Carbon (V-belly pan, lift shrouds, fork arches)
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Teal_Carbon_Matte")
    t_alb = add_tex(nt, _load_image("teal_carbon_matte_albedo.png", "sRGB"), (-420, 200))
    t_bmp = add_tex(nt, _load_image("teal_carbon_bump.png", "Non-Color"), (-420, -160), True)
    bump = nt.nodes.new("ShaderNodeBump")
    bump.location = (-80, -160)
    bump.inputs["Strength"].default_value = 0.28
    bump.inputs["Distance"].default_value = 0.0015
    nt.links.new(t_alb.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(t_bmp.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    bsdf.inputs["Metallic"].default_value = 0.16
    bsdf.inputs["Roughness"].default_value = 0.42
    mats[m.name] = m

    # 3. Brushed Slate-Teal Titanium Gunmetal (Cheek chevrons, rear swingarm, triple clamp, bars, rotors)
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Brushed_Gunmetal_Teal")
    t_alb = add_tex(nt, _load_image("gunmetal_teal_albedo.png", "sRGB"), (-420, 240))
    t_rgh = add_tex(nt, _load_image("gunmetal_teal_roughness.png", "Non-Color"), (-420, 0), True)
    t_bmp = add_tex(nt, _load_image("gunmetal_teal_bump.png", "Non-Color"), (-420, -240), True)
    bump = nt.nodes.new("ShaderNodeBump")
    bump.location = (-80, -220)
    bump.inputs["Strength"].default_value = 0.18
    bump.inputs["Distance"].default_value = 0.0010
    nt.links.new(t_alb.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(t_rgh.outputs["Color"], bsdf.inputs["Roughness"])
    nt.links.new(t_bmp.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    bsdf.inputs["Metallic"].default_value = 0.90
    bsdf.inputs["Anisotropic"].default_value = 0.45
    mats[m.name] = m

    # 4. Dark Teal-Anodized Aluminum / Orbital Rim Raceway
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Dark_Anodized")
    bsdf.inputs["Base Color"].default_value = (0.022, 0.056, 0.068, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.84
    bsdf.inputs["Roughness"].default_value = 0.26
    mats[m.name] = m

    # 5. Electric Teal LED Accent (#00E5CC — Front DRL blades, sills, outer wheel rings, tank rail, outer duct lips)
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Electric_Teal_LED")
    bsdf.inputs["Base Color"].default_value = (0.01, 0.86, 0.74, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = 0.10
    bsdf.inputs["Emission Color"].default_value = (0.00, 0.84, 0.72, 1.0)
    bsdf.inputs["Emission Strength"].default_value = 4.8
    mats[m.name] = m

    # 6. Vivid Burnt-Orange Emissive Glow (#FF5A14 / #E84B0A — Chin slashes, tail blade, inner wheel cores, rear lumbar arc, HUD, duct plasma cores!)
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Burnt_Orange_Glow")
    bsdf.inputs["Base Color"].default_value = (1.00, 0.26, 0.03, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = 0.10
    bsdf.inputs["Emission Color"].default_value = (1.00, 0.14, 0.015, 1.0)
    bsdf.inputs["Emission Strength"].default_value = 6.2
    mats[m.name] = m

    # 7. Matte Charcoal-Teal Alcantara Saddle (with burnt-orange contrast double-stitch)
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Alcantara_Seat")
    t_alb = add_tex(nt, _load_image("alcantara_seat_albedo.png", "sRGB"), (-400, 160))
    t_bmp = add_tex(nt, _load_image("alcantara_seat_bump.png", "Non-Color"), (-400, -140), True)
    bump = nt.nodes.new("ShaderNodeBump")
    bump.location = (-80, -140)
    bump.inputs["Strength"].default_value = 0.26
    bump.inputs["Distance"].default_value = 0.0012
    nt.links.new(t_alb.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(t_bmp.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = 0.86
    bsdf.inputs["Sheen Weight"].default_value = 0.35
    bsdf.inputs["Sheen Roughness"].default_value = 0.65
    mats[m.name] = m

    # 8. Sport Semi-Slick Tyre Rubber
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Tyre_Rubber")
    t_alb = add_tex(nt, _load_image("tyre_rubber_albedo.png", "sRGB"), (-400, 160))
    t_bmp = add_tex(nt, _load_image("tyre_rubber_bump.png", "Non-Color"), (-400, -140), True)
    bump = nt.nodes.new("ShaderNodeBump")
    bump.location = (-80, -140)
    bump.inputs["Strength"].default_value = 0.35
    bump.inputs["Distance"].default_value = 0.0025
    nt.links.new(t_alb.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(t_bmp.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = 0.58
    mats[m.name] = m

    # 9. HUD Sapphire-Teal Tinted Glass
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_HUD_Glass")
    bsdf.inputs["Base Color"].default_value = (0.010, 0.038, 0.048, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.15
    bsdf.inputs["Roughness"].default_value = 0.05
    bsdf.inputs["Coat Weight"].default_value = 1.0
    bsdf.inputs["Coat Roughness"].default_value = 0.03
    mats[m.name] = m

    # 10. Subtle Metallic Silver-Teal + Burnt-Orange Branding Decal ("VTX / JS - Nevaldi")
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Branding_Decal")
    t_dec = add_tex(nt, _load_image("branding_decal_vtx_nevaldi.png", "sRGB"), (-380, 100))
    t_dec.extension = "CLIP"
    nt.links.new(t_dec.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(t_dec.outputs["Alpha"], bsdf.inputs["Alpha"])
    nt.links.new(t_dec.outputs["Color"], bsdf.inputs["Emission Color"])
    bsdf.inputs["Metallic"].default_value = 0.65
    bsdf.inputs["Roughness"].default_value = 0.22
    bsdf.inputs["Emission Strength"].default_value = 0.42
    m.blend_method = "BLEND"
    m.use_backface_culling = False
    mats[m.name] = m

    # 11. Tactical Rider Suit (charcoal-teal armored matte)
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Rider_Suit")
    bsdf.inputs["Base Color"].default_value = (0.055, 0.090, 0.102, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.10
    bsdf.inputs["Roughness"].default_value = 0.60
    bsdf.inputs["Coat Weight"].default_value = 0.15
    mats[m.name] = m

    # 12. Semi-Transparent Orange Physics Colliders
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Collider_Orange")
    bsdf.inputs["Base Color"].default_value = (1.0, 0.42, 0.06, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.35
    bsdf.inputs["Alpha"].default_value = 0.25
    bsdf.inputs["Emission Color"].default_value = (1.0, 0.38, 0.04, 1.0)
    bsdf.inputs["Emission Strength"].default_value = 0.45
    m.blend_method = "BLEND"
    mats[m.name] = m

    # 13. Semi-Transparent Emerald Mass Packaging Blocks
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Mass_Green")
    bsdf.inputs["Base Color"].default_value = (0.14, 0.90, 0.34, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.40
    bsdf.inputs["Alpha"].default_value = 0.22
    bsdf.inputs["Emission Color"].default_value = (0.12, 0.88, 0.32, 1.0)
    bsdf.inputs["Emission Strength"].default_value = 0.35
    m.blend_method = "BLEND"
    mats[m.name] = m

    # 14. Datum / Thrust Vector Cyan Markers
    m, bsdf, nt = new_bsdf("MAT_Nevaldi_Vector_Cyan")
    bsdf.inputs["Base Color"].default_value = (0.02, 0.92, 0.84, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.20
    bsdf.inputs["Alpha"].default_value = 0.72
    bsdf.inputs["Emission Color"].default_value = (0.02, 0.92, 0.84, 1.0)
    bsdf.inputs["Emission Strength"].default_value = 2.2
    m.blend_method = "BLEND"
    mats[m.name] = m

    return mats


# ==============================================================================
# 3. HIGH-CRAFT PARAMETRIC BMESH SURFACING PRIMITIVES
# ==============================================================================


def _finalize_mesh(
    name: str,
    bm: bmesh.types.BMesh,
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    parent: Optional[bpy.types.Object] = None,
    auto_smooth_deg: float = 38.0,
    mujoco_group: Optional[str] = None,
) -> bpy.types.Object:
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()

    mesh.materials.append(mat)
    mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    if hasattr(mesh, "use_auto_smooth"):
        mesh.use_auto_smooth = True
        mesh.auto_smooth_angle = math.radians(auto_smooth_deg)
    mesh.update()

    obj = bpy.data.objects.new(name, mesh)
    link_obj(obj, col)
    if parent is not None:
        obj.parent = parent
    if mujoco_group is not None:
        obj["mujoco_mat_group"] = mujoco_group
    return obj


def _catmull_rom_vec(p0: Vector, p1: Vector, p2: Vector, p3: Vector, t: float) -> Vector:
    t2 = t * t
    t3 = t2 * t
    return 0.5 * (
        (2.0 * p1)
        + (-p0 + p2) * t
        + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
        + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
    )


def sample_spline_pts(pts: Sequence[Tuple[float, float, float]], subdivisions: int = 4) -> List[Vector]:
    vecs = [Vector(p) for p in pts]
    if len(vecs) < 2 or subdivisions <= 1:
        return vecs
    padded = [vecs[0] + (vecs[0] - vecs[1])] + vecs + [vecs[-1] + (vecs[-1] - vecs[-2])]
    out: List[Vector] = []
    for i in range(len(vecs) - 1):
        p0, p1, p2, p3 = padded[i], padded[i + 1], padded[i + 2], padded[i + 3]
        for s in range(subdivisions):
            out.append(_catmull_rom_vec(p0, p1, p2, p3, s / subdivisions))
    out.append(vecs[-1])
    return out


def sample_station_rings(
    stations: Sequence[List[Tuple[float, float, float]]],
    subdivisions: int = 3,
) -> List[List[Vector]]:
    n_pts = len(stations[0])
    n_st = len(stations)
    if subdivisions <= 1 or n_st < 2:
        return [[Vector(p) for p in ring] for ring in stations]
    rails: List[List[Vector]] = []
    for j in range(n_pts):
        rail_ctrl = [stations[i][j] for i in range(n_st)]
        rails.append(sample_spline_pts(rail_ctrl, subdivisions=subdivisions))
    n_rings = len(rails[0])
    return [[rails[j][k] for j in range(n_pts)] for k in range(n_rings)]


def build_loft_closed_rings(
    name: str,
    rings_ctrl: Sequence[List[Tuple[float, float, float]]],
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    parent: Optional[bpy.types.Object] = None,
    subdivisions: int = 3,
    uv_scale: float = 0.22,
    cap_start: bool = True,
    cap_end: bool = True,
    auto_smooth_deg: float = 36.0,
    mujoco_group: Optional[str] = None,
    uv_normalize_v: bool = False,
) -> bpy.types.Object:
    rings = sample_station_rings(rings_ctrl, subdivisions=subdivisions)
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")

    n_r = len(rings)
    n_p = len(rings[0])
    v_grid: List[List[bmesh.types.BMVert]] = []

    u_vals = [0.0]
    for i in range(1, n_r):
        c_prev = sum(rings[i - 1], Vector((0, 0, 0))) / n_p
        c_curr = sum(rings[i], Vector((0, 0, 0))) / n_p
        u_vals.append(u_vals[-1] + (c_curr - c_prev).length / uv_scale)

    v_vals_all: List[List[float]] = []
    for i in range(n_r):
        row = []
        v_row = [0.0]
        for j in range(n_p):
            row.append(bm.verts.new(rings[i][j]))
            if j > 0:
                v_row.append(v_row[-1] + (rings[i][j] - rings[i][j - 1]).length / uv_scale)
        v_row.append(v_row[-1] + (rings[i][0] - rings[i][-1]).length / uv_scale)
        if uv_normalize_v and v_row[-1] > 1e-6:
            tot = v_row[-1]
            v_row = [v / tot for v in v_row]
        v_grid.append(row)
        v_vals_all.append(v_row)

    for i in range(n_r - 1):
        for j in range(n_p):
            jn = (j + 1) % n_p
            v00 = v_grid[i][j]
            v10 = v_grid[i + 1][j]
            v11 = v_grid[i + 1][jn]
            v01 = v_grid[i][jn]
            try:
                f = bm.faces.new((v00, v10, v11, v01))
                uvs = [
                    (u_vals[i], v_vals_all[i][j]),
                    (u_vals[i + 1], v_vals_all[i + 1][j]),
                    (u_vals[i + 1], v_vals_all[i + 1][j + 1]),
                    (u_vals[i], v_vals_all[i][j + 1]),
                ]
                for loop, uv in zip(f.loops, uvs):
                    loop[uv_layer].uv = uv
            except ValueError:
                pass

    if cap_start:
        c0 = sum(rings[0], Vector((0, 0, 0))) / n_p
        vc0 = bm.verts.new(c0)
        for j in range(n_p):
            jn = (j + 1) % n_p
            try:
                f = bm.faces.new((vc0, v_grid[0][jn], v_grid[0][j]))
                for loop in f.loops:
                    co = loop.vert.co
                    loop[uv_layer].uv = (co.y / uv_scale, co.z / uv_scale)
            except ValueError:
                pass

    if cap_end:
        c1 = sum(rings[-1], Vector((0, 0, 0))) / n_p
        vc1 = bm.verts.new(c1)
        for j in range(n_p):
            jn = (j + 1) % n_p
            try:
                f = bm.faces.new((vc1, v_grid[-1][j], v_grid[-1][jn]))
                for loop in f.loops:
                    co = loop.vert.co
                    loop[uv_layer].uv = (co.y / uv_scale, co.z / uv_scale)
            except ValueError:
                pass

    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    return _finalize_mesh(name, bm, mat, col, parent=parent, auto_smooth_deg=auto_smooth_deg, mujoco_group=mujoco_group)


def build_swept_ribbon(
    name: str,
    spine_ctrl: Sequence[Tuple[float, float, float]],
    profile_2d: Sequence[Tuple[float, float]],
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    parent: Optional[bpy.types.Object] = None,
    subdivisions: int = 5,
    scale_fn: Optional[Callable[[float], Tuple[float, float]]] = None,
    ref_up: Tuple[float, float, float] = (0.0, 1.0, 0.0),
    uv_scale: float = 0.22,
    auto_smooth_deg: float = 34.0,
    mujoco_group: Optional[str] = None,
) -> bpy.types.Object:
    pts = sample_spline_pts(spine_ctrl, subdivisions=subdivisions)
    n_s = len(pts)

    tangents: List[Vector] = []
    for i in range(n_s):
        if i == 0:
            t = pts[1] - pts[0]
        elif i == n_s - 1:
            t = pts[-1] - pts[-2]
        else:
            t = pts[i + 1] - pts[i - 1]
        tangents.append(t.normalized() if t.length > 1e-8 else Vector((1, 0, 0)))

    up_v = Vector(ref_up).normalized()
    t0 = tangents[0]
    n0 = up_v - t0 * up_v.dot(t0)
    if n0.length < 1e-4:
        alt = Vector((0, 0, 1)) if abs(t0.z) < 0.9 else Vector((1, 0, 0))
        n0 = alt - t0 * alt.dot(t0)
    n0.normalize()
    b0 = t0.cross(n0).normalized()

    frames: List[Tuple[Vector, Vector]] = [(n0, b0)]
    for i in range(1, n_s):
        n_prev, _ = frames[-1]
        ti = tangents[i]
        ni = n_prev - ti * n_prev.dot(ti)
        if ni.length < 1e-5:
            ni = up_v - ti * up_v.dot(ti)
        ni.normalize()
        bi = ti.cross(ni).normalized()
        frames.append((ni, bi))

    rings_3d: List[List[Tuple[float, float, float]]] = []
    for i in range(n_s):
        s_param = i / max(n_s - 1, 1)
        su, sv = scale_fn(s_param) if scale_fn is not None else (1.0, 1.0)
        ni, bi = frames[i]
        ring = []
        for u_loc, v_loc in profile_2d:
            p = pts[i] + ni * (u_loc * su) + bi * (v_loc * sv)
            ring.append((p.x, p.y, p.z))
        rings_3d.append(ring)

    return build_loft_closed_rings(
        name=name,
        rings_ctrl=rings_3d,
        mat=mat,
        col=col,
        parent=parent,
        subdivisions=1,
        uv_scale=uv_scale,
        cap_start=True,
        cap_end=True,
        auto_smooth_deg=auto_smooth_deg,
        mujoco_group=mujoco_group,
    )


def build_revolved_y(
    name: str,
    profile_ry: Sequence[Tuple[float, float]],
    n_seg: int,
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    parent: Optional[bpy.types.Object] = None,
    uv_mode: str = "tyre",
    auto_smooth_deg: float = 42.0,
    mujoco_group: Optional[str] = None,
) -> bpy.types.Object:
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")

    n_p = len(profile_ry)
    v_cum = [0.0]
    for j in range(1, n_p):
        dr = profile_ry[j][0] - profile_ry[j - 1][0]
        dy = profile_ry[j][1] - profile_ry[j - 1][1]
        v_cum.append(v_cum[-1] + math.hypot(dr, dy))
    v_tot = max(v_cum[-1] + math.hypot(profile_ry[0][0] - profile_ry[-1][0], profile_ry[0][1] - profile_ry[-1][1]), 1e-6)
    v_norm = [v / v_tot for v in v_cum] + [1.0]

    v_grid: List[List[bmesh.types.BMVert]] = []
    for i in range(n_seg):
        ang = 2.0 * math.pi * i / n_seg
        ca, sa = math.cos(ang), math.sin(ang)
        v_grid.append([bm.verts.new((r * ca, y, r * sa)) for r, y in profile_ry])

    for i in range(n_seg):
        inext = (i + 1) % n_seg
        u0, u1 = i / n_seg, (i + 1) / n_seg
        for j in range(n_p):
            jn = (j + 1) % n_p
            f = bm.faces.new((v_grid[i][j], v_grid[inext][j], v_grid[inext][jn], v_grid[i][jn]))
            if uv_mode == "tyre":
                y_max = max(abs(p[1]) for p in profile_ry) or 0.1
                v0 = 0.5 + 0.5 * (profile_ry[j][1] / y_max)
                v1 = 0.5 + 0.5 * (profile_ry[jn][1] / y_max)
                uvs = [(u0 * 2.0, v0), (u1 * 2.0, v0), (u1 * 2.0, v1), (u0 * 2.0, v1)]
            else:
                uvs = [(u0 * 4.0, v_norm[j]), (u1 * 4.0, v_norm[j]), (u1 * 4.0, v_norm[j + 1]), (u0 * 4.0, v_norm[j + 1])]
            for loop, uv in zip(f.loops, uvs):
                loop[uv_layer].uv = uv

    return _finalize_mesh(name, bm, mat, col, parent=parent, auto_smooth_deg=auto_smooth_deg, mujoco_group=mujoco_group)


def build_revolved_z(
    name: str,
    profile_rz: Sequence[Tuple[float, float]],
    n_seg: int,
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    center: Tuple[float, float, float] = (0.0, 0.0, 0.0),
    parent: Optional[bpy.types.Object] = None,
    auto_smooth_deg: float = 38.0,
    mujoco_group: Optional[str] = None,
) -> bpy.types.Object:
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")
    cx, cy, cz = center
    n_p = len(profile_rz)
    v_grid: List[List[bmesh.types.BMVert]] = []
    for i in range(n_seg):
        ang = 2.0 * math.pi * i / n_seg
        ca, sa = math.cos(ang), math.sin(ang)
        v_grid.append([bm.verts.new((cx + r * ca, cy + r * sa, cz + z)) for r, z in profile_rz])

    for i in range(n_seg):
        inext = (i + 1) % n_seg
        u0, u1 = i / n_seg, (i + 1) / n_seg
        for j in range(n_p):
            jn = (j + 1) % n_p
            v0, v1 = j / n_p, (j + 1) / n_p
            try:
                f = bm.faces.new((v_grid[i][j], v_grid[inext][j], v_grid[inext][jn], v_grid[i][jn]))
                for loop, uv in zip(f.loops, [(u0 * 3, v0), (u1 * 3, v0), (u1 * 3, v1), (u0 * 3, v1)]):
                    loop[uv_layer].uv = uv
            except ValueError:
                pass

    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    return _finalize_mesh(name, bm, mat, col, parent=parent, auto_smooth_deg=auto_smooth_deg, mujoco_group=mujoco_group)


def build_box_mesh(
    name: str,
    center: Tuple[float, float, float],
    half_extents: Tuple[float, float, float],
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    parent: Optional[bpy.types.Object] = None,
    euler_xyz: Tuple[float, float, float] = (0.0, 0.0, 0.0),
    bevel_width: float = 0.0,
    mujoco_group: Optional[str] = None,
) -> bpy.types.Object:
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=2.0)
    bmesh.ops.scale(bm, vec=half_extents, verts=bm.verts)
    if bevel_width > 0.0:
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=bevel_width, segments=2, affect="EDGES", clamp_overlap=True)
    rot = Euler(euler_xyz, "XYZ").to_matrix().to_4x4()
    bmesh.ops.transform(bm, matrix=Matrix.Translation(center) @ rot, verts=bm.verts)
    uv_layer = bm.loops.layers.uv.new("UVMap")
    for f in bm.faces:
        for l in f.loops:
            l[uv_layer].uv = (l.vert.co.x * 4.0, l.vert.co.z * 4.0)
    return _finalize_mesh(name, bm, mat, col, parent=parent, auto_smooth_deg=35.0, mujoco_group=mujoco_group)


def build_capsule_mesh(
    name: str,
    p0: Tuple[float, float, float],
    p1: Tuple[float, float, float],
    radius: float,
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    parent: Optional[bpy.types.Object] = None,
    segments: int = 20,
    rings: int = 6,
    mujoco_group: Optional[str] = None,
) -> bpy.types.Object:
    v0, v1 = Vector(p0), Vector(p1)
    axis = v1 - v0
    length = axis.length
    mid = 0.5 * (v0 + v1)

    bm = bmesh.new()
    z_rings: List[Tuple[float, float]] = []
    for k in range(rings + 1):
        phi = -0.5 * math.pi + 0.5 * math.pi * (k / rings)
        z_rings.append((radius * math.cos(phi), -0.5 * length + radius * math.sin(phi)))
    for k in range(rings + 1):
        phi = 0.5 * math.pi * (k / rings)
        z_rings.append((radius * math.cos(phi), 0.5 * length + radius * math.sin(phi)))

    v_rows = []
    for r, z in z_rings:
        if r < 1e-6:
            v_rows.append([bm.verts.new((0.0, 0.0, z))])
        else:
            v_rows.append([bm.verts.new((r * math.cos(2.0 * math.pi * i / segments), r * math.sin(2.0 * math.pi * i / segments), z)) for i in range(segments)])

    for k in range(len(v_rows) - 1):
        r0, r1 = v_rows[k], v_rows[k + 1]
        if len(r0) == 1 and len(r1) > 1:
            for i in range(segments):
                bm.faces.new((r0[0], r1[(i + 1) % segments], r1[i]))
        elif len(r0) > 1 and len(r1) == 1:
            for i in range(segments):
                bm.faces.new((r0[i], r0[(i + 1) % segments], r1[0]))
        elif len(r0) > 1 and len(r1) > 1:
            for i in range(segments):
                inext = (i + 1) % segments
                bm.faces.new((r0[i], r0[inext], r1[inext], r1[i]))

    rot = Vector((0, 0, 1)).rotation_difference(axis.normalized()).to_matrix().to_4x4() if length > 1e-6 else Matrix.Identity(4)
    bmesh.ops.transform(bm, matrix=Matrix.Translation(mid) @ rot, verts=bm.verts)
    uv_layer = bm.loops.layers.uv.new("UVMap")
    for f in bm.faces:
        for l in f.loops:
            l[uv_layer].uv = (l.vert.co.x * 4.0, l.vert.co.z * 4.0)
    return _finalize_mesh(name, bm, mat, col, parent=parent, auto_smooth_deg=45.0, mujoco_group=mujoco_group)


def build_ellipsoid_mesh(
    name: str,
    center: Tuple[float, float, float],
    radii: Tuple[float, float, float],
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    parent: Optional[bpy.types.Object] = None,
    segments: int = 36,
    rings: int = 18,
) -> bpy.types.Object:
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segments, v_segments=rings, radius=1.0)
    bmesh.ops.scale(bm, vec=radii, verts=bm.verts)
    bmesh.ops.transform(bm, matrix=Matrix.Translation(center), verts=bm.verts)
    return _finalize_mesh(name, bm, mat, col, parent=parent, auto_smooth_deg=60.0)


def build_cylinder_mesh(
    name: str,
    center: Tuple[float, float, float],
    radius: float,
    half_height: float,
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    parent: Optional[bpy.types.Object] = None,
    segments: int = 28,
    euler_xyz: Tuple[float, float, float] = (0.0, 0.0, 0.0),
    mujoco_group: Optional[str] = None,
) -> bpy.types.Object:
    bm = bmesh.new()
    bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=segments,
        radius1=radius,
        radius2=radius,
        depth=2.0 * half_height,
    )
    rot = Euler(euler_xyz, "XYZ").to_matrix().to_4x4()
    bmesh.ops.transform(bm, matrix=Matrix.Translation(center) @ rot, verts=bm.verts)
    uv_layer = bm.loops.layers.uv.new("UVMap")
    for f in bm.faces:
        for l in f.loops:
            l[uv_layer].uv = (l.vert.co.x * 4.0, l.vert.co.y * 4.0)
    return _finalize_mesh(name, bm, mat, col, parent=parent, auto_smooth_deg=40.0, mujoco_group=mujoco_group)


def build_arrow_mesh(
    name: str,
    origin: Tuple[float, float, float],
    direction: Tuple[float, float, float],
    length: float,
    shaft_r: float,
    head_r: float,
    head_len: float,
    mat: bpy.types.Material,
    col: bpy.types.Collection,
    parent: Optional[bpy.types.Object] = None,
) -> bpy.types.Object:
    bm = bmesh.new()
    shaft_len = max(length - head_len, 0.01)
    ret1 = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=16, radius1=shaft_r, radius2=shaft_r, depth=shaft_len)
    bmesh.ops.translate(bm, vec=(0, 0, 0.5 * shaft_len), verts=ret1["verts"])
    ret2 = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=16, radius1=head_r, radius2=0.0, depth=head_len)
    bmesh.ops.translate(bm, vec=(0, 0, shaft_len + 0.5 * head_len), verts=ret2["verts"])
    d = Vector(direction).normalized()
    rot = Vector((0, 0, 1)).rotation_difference(d).to_matrix().to_4x4()
    bmesh.ops.transform(bm, matrix=Matrix.Translation(origin) @ rot, verts=bm.verts)
    return _finalize_mesh(name, bm, mat, col, parent=parent, auto_smooth_deg=40.0)


# ==============================================================================
# 4. SCULPTED OPTION-1 VEHICLE SUB-ASSEMBLIES (TEAL + BURNT-ORANGE SIGNATURE)
# ==============================================================================


def _chamfered_rect(hw: float, hh: float, ch: float) -> List[Tuple[float, float]]:
    ch = min(ch, hw * 0.45, hh * 0.45)
    return [
        (-hw + ch, -hh),
        (hw - ch, -hh),
        (hw, -hh + ch),
        (hw, hh - ch),
        (hw - ch, hh),
        (-hw + ch, hh),
        (-hw, hh - ch),
        (-hw, -hh + ch),
    ]


def _circle_2d(r: float, n: int = 10) -> List[Tuple[float, float]]:
    return [(r * math.cos(2.0 * math.pi * k / n), r * math.sin(2.0 * math.pi * k / n)) for k in range(n)]


def build_hubless_wheel_assembly(
    prefix: str,
    radius: float,
    width: float,
    parent_empty: bpy.types.Object,
    mats: Dict[str, bpy.types.Material],
    col: bpy.types.Collection,
) -> None:
    """
    Build a true HOLLOW HUBLESS wheel centered at local (0, 0, 0) spinning about Y (0, 1, 0):
    - Crowned sport pneumatic tyre matching exact outer radius R and width W (Z_bottom = -R exact!)
    - Machined dark teal-anodized orbital rim & hollow inner bearing raceway (completely hollow r < 0.59*R!)
    - Dual-Tone Signature Glow:
        * Outer continuous 360-deg Electric-Teal LED halo ring on both rim channels
        * Inner continuous 360-deg Vivid Burnt-Orange plasma rim-core ring along the hollow bore lip!
    - 12 radial brushed slate-teal titanium spin-index lugs for unmistakable rotational legibility
    """
    hw = 0.5 * width
    r_bead = 0.775 * radius
    r_led_out = 0.735 * radius
    r_led_in = 0.676 * radius
    r_core_out = 0.654 * radius
    r_bore = 0.598 * radius

    # 1. Crowned pneumatic tyre cross-section
    tyre_pts: List[Tuple[float, float]] = []
    n_tread = 19
    for k in range(n_tread):
        s = -1.0 + 2.0 * k / (n_tread - 1)
        y = s * hw
        crown_drop = (1.0 - math.sqrt(max(0.0, 1.0 - (s * 0.96) ** 2))) * (radius - 0.865 * radius) / (1.0 - math.sqrt(1.0 - 0.96 ** 2))
        tyre_pts.append((radius - crown_drop, y))
    tyre_pts.extend(
        [
            (0.835 * radius, 0.975 * hw),
            (0.802 * radius, 0.915 * hw),
            (r_bead, 0.845 * hw),
            (r_bead - 0.008, 0.780 * hw),
            (r_bead - 0.008, -0.780 * hw),
            (r_bead, -0.845 * hw),
            (0.802 * radius, -0.915 * hw),
            (0.835 * radius, -0.975 * hw),
        ]
    )
    build_revolved_y(
        name=f"vis_{prefix}_tyre",
        profile_ry=tyre_pts,
        n_seg=72,
        mat=mats["MAT_Nevaldi_Tyre_Rubber"],
        col=col,
        parent=parent_empty,
        uv_mode="tyre",
        auto_smooth_deg=55.0,
        mujoco_group="tyre",
    )

    # 2. Machined dark teal-anodized orbital rim & hollow inner stator raceway (OPEN HOLLOW CENTER!)
    rim_hw = 0.83 * hw
    recess_hw = 0.68 * hw
    bore_hw = 0.74 * hw
    rim_pts = [
        (r_bead + 0.004, rim_hw),
        (r_led_out + 0.012, rim_hw * 0.96),
        (r_led_out, recess_hw),
        (r_led_in, recess_hw),
        (r_core_out, bore_hw * 0.96),
        (r_bore, bore_hw * 0.86),
        (r_bore, -bore_hw * 0.86),
        (r_core_out, -bore_hw * 0.96),
        (r_led_in, -recess_hw),
        (r_led_out, -recess_hw),
        (r_led_out + 0.012, -rim_hw * 0.96),
        (r_bead + 0.004, -rim_hw),
        (r_bead - 0.014, -rim_hw * 0.80),
        (r_bead - 0.014, rim_hw * 0.80),
    ]
    build_revolved_y(
        name=f"vis_{prefix}_orbital_rim",
        profile_ry=rim_pts,
        n_seg=72,
        mat=mats["MAT_Nevaldi_Dark_Anodized"],
        col=col,
        parent=parent_empty,
        uv_mode="rim",
        auto_smooth_deg=35.0,
        mujoco_group="dark",
    )

    # 3A. Outer continuous 360-deg ELECTRIC TEAL LED rim ring (both faces)
    r_mid = 0.5 * (r_led_out + r_led_in)
    r_half = 0.44 * (r_led_out - r_led_in)
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        y_base = sgn * (recess_hw + 0.004)
        y_out = sgn * (recess_hw + 0.018)
        led_prof = [
            (r_mid - r_half, y_base),
            (r_mid + r_half, y_base),
            (r_mid + r_half * 0.82, y_out),
            (r_mid - r_half * 0.82, y_out),
        ]
        if sgn < 0:
            led_prof = list(reversed(led_prof))
        build_revolved_y(
            name=f"vis_{prefix}_outer_teal_ring_{side_tag}",
            profile_ry=led_prof,
            n_seg=72,
            mat=mats["MAT_Nevaldi_Electric_Teal_LED"],
            col=col,
            parent=parent_empty,
            uv_mode="rim",
            auto_smooth_deg=50.0,
            mujoco_group="teal_led",
        )

    # 3B. Inner continuous 360-deg BURNT-ORANGE plasma rim-core ring (both inner bevels + inner bore lip!)
    r_or_out = r_core_out - 0.005
    r_or_in = r_bore + 0.003
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        y_in = sgn * (bore_hw * 0.55)
        y_lip = sgn * (bore_hw * 0.94)
        orange_prof = [
            (r_bore - 0.002, y_in),
            (r_or_in, y_in),
            (r_or_out, y_lip),
            (r_bore + 0.001, y_lip + sgn * 0.005),
            (r_bore - 0.003, y_lip - sgn * 0.008),
        ]
        if sgn < 0:
            orange_prof = list(reversed(orange_prof))
        build_revolved_y(
            name=f"vis_{prefix}_inner_orange_core_{side_tag}",
            profile_ry=orange_prof,
            n_seg=72,
            mat=mats["MAT_Nevaldi_Burnt_Orange_Glow"],
            col=col,
            parent=parent_empty,
            uv_mode="rim",
            auto_smooth_deg=50.0,
            mujoco_group="orange",
        )

    # 4. 12 radial brushed slate-teal titanium spin-index lugs around rim shoulder
    bm_lugs = bmesh.new()
    n_lugs = 12
    for k in range(n_lugs):
        ang = 2.0 * math.pi * k / n_lugs
        r_lug = 0.755 * radius
        lx = r_lug * math.cos(ang)
        lz = r_lug * math.sin(ang)
        for sgn in (1.0, -1.0):
            ret = bmesh.ops.create_cube(bm_lugs, size=2.0)
            bmesh.ops.scale(bm_lugs, vec=(0.015, 0.006, 0.0055), verts=ret["verts"])
            rot = Euler((0.0, -ang, 0.0), "XYZ").to_matrix().to_4x4()
            trans = Matrix.Translation((lx, sgn * (rim_hw * 0.96), lz))
            bmesh.ops.transform(bm_lugs, matrix=trans @ rot, verts=ret["verts"])
    uv_l = bm_lugs.loops.layers.uv.new("UVMap")
    for f in bm_lugs.faces:
        for l in f.loops:
            l[uv_l].uv = (l.vert.co.x * 5.0, l.vert.co.z * 5.0)
    _finalize_mesh(
        f"vis_{prefix}_spin_lugs",
        bm_lugs,
        mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
        col,
        parent=parent_empty,
        auto_smooth_deg=35.0,
        mujoco_group="gunmetal",
    )


def build_lift_duct_nacelle(
    tag: str,
    x_pos: float,
    y_pos: float,
    z_center: float,
    disk_diam: float,
    mats: Dict[str, bpy.types.Material],
    col: bpy.types.Collection,
    parent: bpy.types.Object,
) -> None:
    """
    Build one recessed Ø0.300 m shrouded lift-fan duct nacelle:
    - Aerodynamic bellmouth shroud (deep stealth-teal matte carbon)
    - Central bullet spinner hub + 5 radial stator vanes (dark anodized)
    - 7 twisted axial fan blades (brushed slate-teal titanium)
    - Dual-Tone Hover Glow:
        * Electric-Teal outer bellmouth exit lip ring
        * Burnt-Orange inner plasma/thermal core ring glowing inside the throat!
    """
    r_throat = 0.5 * disk_diam  # 0.150 m
    r_outer = r_throat + 0.012
    r_lip = r_throat + 0.005
    h_half = 0.042

    # 1. Bellmouth shroud profile
    shroud_prof = [
        (r_throat, -h_half + 0.014),
        (r_lip, -h_half),
        (r_outer, -h_half + 0.006),
        (r_outer + 0.004, 0.0),
        (r_outer, h_half - 0.006),
        (r_lip + 0.002, h_half),
        (r_throat, h_half - 0.012),
        (r_throat - 0.003, 0.0),
    ]
    build_revolved_z(
        name=f"vis_duct_shroud_{tag}",
        profile_rz=shroud_prof,
        n_seg=36,
        mat=mats["MAT_Nevaldi_Teal_Carbon_Matte"],
        col=col,
        center=(x_pos, y_pos, z_center),
        parent=parent,
        auto_smooth_deg=40.0,
        mujoco_group="carbon_matte",
    )

    # 2A. Outer bellmouth lip glowing ELECTRIC TEAL ring
    ring_teal = [
        (r_throat + 0.001, -h_half + 0.002),
        (r_throat + 0.009, -h_half - 0.002),
        (r_throat + 0.011, -h_half + 0.006),
        (r_throat + 0.003, -h_half + 0.010),
    ]
    build_revolved_z(
        name=f"vis_duct_teal_lip_{tag}",
        profile_rz=ring_teal,
        n_seg=36,
        mat=mats["MAT_Nevaldi_Electric_Teal_LED"],
        col=col,
        center=(x_pos, y_pos, z_center),
        parent=parent,
        auto_smooth_deg=45.0,
        mujoco_group="teal_led",
    )

    # 2B. Inner throat plasma/thermal BURNT-ORANGE core ring + glowing hub collar!
    ring_orange = [
        (r_throat - 0.006, -h_half + 0.014),
        (r_throat, -h_half + 0.010),
        (r_throat + 0.001, -h_half + 0.024),
        (r_throat - 0.006, -h_half + 0.026),
    ]
    build_revolved_z(
        name=f"vis_duct_orange_core_{tag}",
        profile_rz=ring_orange,
        n_seg=36,
        mat=mats["MAT_Nevaldi_Burnt_Orange_Glow"],
        col=col,
        center=(x_pos, y_pos, z_center),
        parent=parent,
        auto_smooth_deg=45.0,
        mujoco_group="orange",
    )
    hub_orange = [
        (0.036, -0.026),
        (0.044, -0.026),
        (0.044, -0.014),
        (0.036, -0.014),
    ]
    build_revolved_z(
        name=f"vis_duct_hub_orange_{tag}",
        profile_rz=hub_orange,
        n_seg=24,
        mat=mats["MAT_Nevaldi_Burnt_Orange_Glow"],
        col=col,
        center=(x_pos, y_pos, z_center),
        parent=parent,
        auto_smooth_deg=45.0,
        mujoco_group="orange",
    )

    # 3. Central spinner hub + 5 radial stator vanes
    bm_stator = bmesh.new()
    r_hub = 0.036
    ret_h = bmesh.ops.create_cone(
        bm_stator, cap_ends=True, cap_tris=False, segments=20, radius1=r_hub * 0.85, radius2=r_hub, depth=0.056
    )
    bmesh.ops.translate(bm_stator, vec=(x_pos, y_pos, z_center), verts=ret_h["verts"])
    for k in range(5):
        ang = 2.0 * math.pi * k / 5.0 + 0.2
        ret_v = bmesh.ops.create_cube(bm_stator, size=2.0)
        vane_len = r_throat - r_hub + 0.004
        bmesh.ops.scale(bm_stator, vec=(0.5 * vane_len, 0.0045, 0.014), verts=ret_v["verts"])
        bmesh.ops.translate(bm_stator, vec=(r_hub + 0.5 * vane_len - 0.002, 0.0, -0.018), verts=ret_v["verts"])
        rot_z = Euler((0.15, 0.0, ang), "XYZ").to_matrix().to_4x4()
        bmesh.ops.transform(bm_stator, matrix=Matrix.Translation((x_pos, y_pos, z_center)) @ rot_z, verts=ret_v["verts"])
    uv_s = bm_stator.loops.layers.uv.new("UVMap")
    for f in bm_stator.faces:
        for l in f.loops:
            l[uv_s].uv = (l.vert.co.x * 5.0, l.vert.co.y * 5.0)
    _finalize_mesh(
        f"vis_duct_stator_{tag}",
        bm_stator,
        mats["MAT_Nevaldi_Dark_Anodized"],
        col,
        parent=parent,
        auto_smooth_deg=38.0,
        mujoco_group="dark",
    )

    # 4. 7 pitched axial rotor blades (brushed slate-teal titanium)
    bm_rot = bmesh.new()
    n_blades = 7
    for k in range(n_blades):
        ang = 2.0 * math.pi * k / n_blades
        r_steps = [r_hub * 0.92, r_hub + 0.33 * (r_throat - r_hub), r_hub + 0.68 * (r_throat - r_hub), r_throat - 0.006]
        chords = [0.022, 0.032, 0.038, 0.035]
        pitches = [math.radians(36), math.radians(28), math.radians(22), math.radians(17)]
        thick = 0.0032
        b_rings = []
        for r_s, ch, pit in zip(r_steps, chords, pitches):
            cp, sp = math.cos(pit), math.sin(pit)
            pts_sec = [
                (r_s, -0.5 * ch * cp, -0.5 * ch * sp + thick),
                (r_s, 0.5 * ch * cp, 0.5 * ch * sp + thick * 0.6),
                (r_s, 0.5 * ch * cp, 0.5 * ch * sp - thick * 0.6),
                (r_s, -0.5 * ch * cp, -0.5 * ch * sp - thick),
            ]
            rot_m = Euler((0.0, 0.0, ang), "XYZ").to_matrix()
            b_rings.append([bm_rot.verts.new(Vector((x_pos, y_pos, z_center + 0.008)) + (rot_m @ Vector(pt))) for pt in pts_sec])
        for i in range(len(b_rings) - 1):
            for j in range(4):
                jn = (j + 1) % 4
                bm_rot.faces.new((b_rings[i][j], b_rings[i + 1][j], b_rings[i + 1][jn], b_rings[i][jn]))
        bm_rot.faces.new((b_rings[-1][0], b_rings[-1][1], b_rings[-1][2], b_rings[-1][3]))
        bm_rot.faces.new((b_rings[0][3], b_rings[0][2], b_rings[0][1], b_rings[0][0]))

    uv_r = bm_rot.loops.layers.uv.new("UVMap")
    for f in bm_rot.faces:
        for l in f.loops:
            l[uv_r].uv = (l.vert.co.x * 6.0, l.vert.co.y * 6.0)
    _finalize_mesh(
        f"vis_duct_rotor_{tag}",
        bm_rot,
        mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
        col,
        parent=parent,
        auto_smooth_deg=40.0,
        mujoco_group="gunmetal",
    )


def _symmetric_ring(x: float, half_profile_yz: Sequence[Tuple[float, float]]) -> List[Tuple[float, float, float]]:
    pts: List[Tuple[float, float, float]] = [(x, y, z) for y, z in half_profile_yz]
    for y, z in reversed(half_profile_yz[1:-1]):
        pts.append((x, -y, z))
    return pts


def build_chassis_visuals(
    p: VehicleProfile,
    chassis_empty: bpy.types.Object,
    mats: Dict[str, bpy.types.Material],
    col: bpy.types.Collection,
) -> Dict[str, object]:
    nose_x = p.nose_x_m
    tail_x = p.tail_x_m
    fa_x = p.front_axle_x_m
    ra_x = p.rear_axle_x_m
    rf = p.front_wheel_radius_m
    rr = p.rear_wheel_radius_m
    belly_z = p.belly_clearance_m
    seat_z = p.seat_height_m
    h_max = p.height_m
    w_half_max = 0.5 * p.width_m
    lean_tan = math.tan(math.radians(p.target_lean_deg))

    w_scale = 1.0 if p.profile_id == "nv001" else 1.09
    nose_under_z = 2.0 * rf + 0.016
    nose_top_peak = min(h_max - 0.016, max(nose_under_z + 0.056, h_max - 0.025))
    tail_under_z = 2.0 * rr + 0.018
    tail_top_z = min(h_max - 0.008, tail_under_z + 0.052)

    # ------------------------------------------------------------------
    # 1. SLEEK DOUBLE-RIDGED PETROL-TEAL CARBON NOSE CANOPY
    # ------------------------------------------------------------------
    nose_stations = []
    nose_specs = [
        (nose_x, 0.548, 0.018, 0.550, 0.044, 0.556, 0.030, 0.566, 0.569),
        (nose_x - 0.07, 0.556, 0.056, 0.562, 0.118, 0.578, 0.076, 0.602, 0.609),
        (nose_x - 0.22, 0.630, 0.105, 0.602, 0.198, 0.628, 0.132, 0.674, 0.684),
        (fa_x + 0.22, nose_under_z - 0.036, 0.155, 0.655, 0.246, 0.676, 0.168, 0.746, 0.760),
        (fa_x, nose_under_z, 0.185, 0.706, 0.274, 0.722, 0.185, nose_top_peak - 0.042, nose_top_peak - 0.028),
        (p.x_head - 0.06, nose_under_z - 0.015, 0.188, 0.715, 0.282 * w_scale, 0.730, 0.188, nose_top_peak - 0.020, nose_top_peak - 0.010),
        (0.74, 0.705, 0.180, 0.705, 0.282 * w_scale, 0.718, 0.172, nose_top_peak - 0.042, nose_top_peak - 0.054),
        (0.54, 0.675, 0.158, 0.680, 0.248 * w_scale, 0.690, 0.145, 0.735, 0.732),
    ]
    for x, zb, yc, zc, yb, zbrow, yr, zr, zcr in nose_specs:
        half = [
            (0.0, zb),
            (yc, zc),
            (yb, zbrow),
            (yb * 0.94, zbrow + 0.024),
            (yr, zr),
            (0.0, zcr),
        ]
        nose_stations.append(_symmetric_ring(x, half))

    build_loft_closed_rings(
        name="vis_nose_canopy_carbon",
        rings_ctrl=nose_stations,
        mat=mats["MAT_Nevaldi_Teal_Carbon_Satin"],
        col=col,
        parent=chassis_empty,
        subdivisions=3,
        uv_scale=0.065,
        auto_smooth_deg=32.0,
        mujoco_group="carbon",
    )

    # Twin swept razor-sharp ELECTRIC TEAL DRL headlight blades under nose brow
    hl_prof = [(-0.012, -0.008), (0.016, -0.005), (0.022, 0.002), (0.006, 0.012), (-0.014, 0.008)]
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        hl_spine = [
            (nose_x - 0.022, sgn * 0.042, 0.550),
            (nose_x - 0.140, sgn * 0.155, 0.588),
            (fa_x + 0.160, sgn * 0.228, 0.634),
            (fa_x - 0.060, sgn * 0.262, 0.680),
            (p.x_head - 0.140, sgn * 0.274, 0.704),
        ]
        build_swept_ribbon(
            name=f"vis_headlight_blade_{side_tag}",
            spine_ctrl=hl_spine,
            profile_2d=hl_prof,
            mat=mats["MAT_Nevaldi_Electric_Teal_LED"],
            col=col,
            parent=chassis_empty,
            subdivisions=5,
            scale_fn=lambda s: (0.45 + 0.95 * math.sin(math.pi * s) ** 0.7, 0.55 + 0.75 * math.sin(math.pi * s) ** 0.7),
            ref_up=(0.0, sgn, 0.2),
            auto_smooth_deg=32.0,
            mujoco_group="teal_led",
        )
        # Subtle jewel-like burnt-orange cornering amber accent tucked inside the aft headlight wing!
        amber_spine = [
            (fa_x + 0.02, sgn * 0.252, 0.662),
            (fa_x - 0.10, sgn * 0.270, 0.690),
            (p.x_head - 0.16, sgn * 0.280, 0.708),
        ]
        build_swept_ribbon(
            name=f"vis_headlight_amber_accent_{side_tag}",
            spine_ctrl=amber_spine,
            profile_2d=_circle_2d(0.0065, 8),
            mat=mats["MAT_Nevaldi_Burnt_Orange_Glow"],
            col=col,
            parent=chassis_empty,
            subdivisions=4,
            ref_up=(0.0, sgn, 0.2),
            auto_smooth_deg=40.0,
            mujoco_group="orange",
        )

    # Recessed stealth-teal matte nose wheel-arch liner
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        arch_spine = [
            (nose_x - 0.06, sgn * 0.06, 0.544),
            (fa_x + 0.26, sgn * 0.17, 0.625),
            (fa_x - 0.05, sgn * 0.21, 0.684),
            (0.76, sgn * 0.23, 0.655),
        ]
        build_swept_ribbon(
            name=f"vis_nose_liner_{side_tag}",
            spine_ctrl=arch_spine,
            profile_2d=_chamfered_rect(0.024, 0.018, 0.005),
            mat=mats["MAT_Nevaldi_Teal_Carbon_Matte"],
            col=col,
            parent=chassis_empty,
            subdivisions=4,
            uv_scale=0.065,
            ref_up=(0.0, sgn, 0.0),
            auto_smooth_deg=35.0,
            mujoco_group="carbon_matte",
        )

    # ------------------------------------------------------------------
    # 2. MAIN SCULPTED PETROL-TEAL MONOCOQUE BODY + STEALTH-TEAL V-BELLY
    # ------------------------------------------------------------------
    def lean_safe_y(y_want: float, z_pt: float) -> float:
        y_lim = max(0.085, (z_pt - 0.015) / lean_tan)
        return min(y_want, y_lim, w_half_max - 0.012)

    x_chin_front = min(0.76, fa_x - rf - 0.06)
    x_seat = p.x_seat_center

    hull_specs = [
        (x_chin_front, belly_z + 0.036, 0.086, 0.300, 0.188, 0.455, 0.262 * w_scale, 0.648, 0.258 * w_scale, 0.722),
        (0.56, belly_z + 0.006, 0.102, 0.265, 0.216, 0.450, 0.308 * w_scale, 0.650, 0.285 * w_scale, 0.730),
        (0.32, belly_z, 0.110, 0.260, 0.222, 0.465, 0.324 * w_scale, 0.648, 0.268 * w_scale, 0.718),
        (0.04, belly_z, 0.112, 0.265, 0.222, 0.485, 0.324 * w_scale, 0.640, 0.246 * w_scale, 0.692),
        (x_seat + 0.16, belly_z + 0.005, 0.108, 0.275, 0.220, 0.495, 0.312 * w_scale, seat_z - 0.012, 0.224 * w_scale, seat_z - 0.024),
        (x_seat - 0.12, belly_z + 0.012, 0.105, 0.295, 0.215, 0.502, 0.302 * w_scale, seat_z - 0.008, 0.224 * w_scale, seat_z - 0.020),
        (x_seat - 0.36, belly_z + 0.042, 0.095, 0.350, 0.205, 0.535, 0.290 * w_scale, 0.745, 0.246 * w_scale, 0.805),
        (-0.84, 0.340, 0.085, 0.450, 0.190, 0.625, 0.270 * w_scale, 0.822, 0.244 * w_scale, tail_top_z - 0.012),
        (-1.02, 0.580, 0.070, 0.670, 0.155, 0.758, 0.236 * w_scale, 0.848, 0.226 * w_scale, tail_top_z),
    ]

    hull_rings = []
    for x, zk, yk, zc, yc, zm, ym, zs, ys, zt in hull_specs:
        yk_s = lean_safe_y(yk, zk)
        yc_s = lean_safe_y(yc, zc)
        ym_s = lean_safe_y(ym, zm)
        ys_s = min(ys, w_half_max - 0.015)
        half = [
            (0.0, zk),
            (yk_s, zk + 0.006),
            (yc_s, zc),
            (ym_s, zm),
            (ym_s * 0.96, zm + 0.095),
            (ys_s, zs),
            (ys_s * 0.65, zt - 0.006),
            (0.0, zt),
        ]
        hull_rings.append(_symmetric_ring(x, half))

    hull_obj = build_loft_closed_rings(
        name="vis_monocoque_hull_carbon",
        rings_ctrl=hull_rings,
        mat=mats["MAT_Nevaldi_Teal_Carbon_Satin"],
        col=col,
        parent=chassis_empty,
        subdivisions=3,
        uv_scale=0.065,
        auto_smooth_deg=34.0,
        mujoco_group="carbon",
    )

    # Dedicated darker stealth-teal matte carbon lower V-belly diffuser at exact belly_clearance_m
    belly_rings = []
    for x, zk, yk, zc, yc in [
        (x_chin_front - 0.02, belly_z + 0.032, 0.082, 0.275, 0.185),
        (0.50, belly_z + 0.002, 0.104, 0.255, 0.212),
        (0.32, belly_z, 0.108, 0.256, 0.216),
        (0.05, belly_z, 0.110, 0.258, 0.218),
        (-0.22, belly_z, 0.108, 0.262, 0.215),
        (-0.44, belly_z + 0.004, 0.104, 0.268, 0.210),
        (-0.74, belly_z + 0.048, 0.086, 0.320, 0.180),
    ]:
        yk_s = lean_safe_y(yk, zk)
        yc_s = lean_safe_y(yc, zc)
        half = [
            (0.0, zk),
            (yk_s, zk + 0.004),
            (yc_s, zc),
            (yc_s * 0.80, zc + 0.045),
            (0.0, zc + 0.055),
        ]
        belly_rings.append(_symmetric_ring(x, half))
    build_loft_closed_rings(
        name="vis_belly_pan_matte",
        rings_ctrl=belly_rings,
        mat=mats["MAT_Nevaldi_Teal_Carbon_Matte"],
        col=col,
        parent=chassis_empty,
        subdivisions=3,
        uv_scale=0.065,
        auto_smooth_deg=32.0,
        mujoco_group="carbon_matte",
    )

    # Sleek upper shoulder crease fairing tucked ABOVE the mid-flank branding panel (never occludes decal!)
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        ridge_spine = [
            (0.92, sgn * (0.262 * w_scale), 0.668),
            (0.62, sgn * (0.296 * w_scale), 0.658),
            (0.28, sgn * (0.290 * w_scale), 0.642),
            (-0.08, sgn * (0.255 * w_scale), 0.624),
        ]
        build_swept_ribbon(
            name=f"vis_aero_shoulder_{side_tag}",
            spine_ctrl=ridge_spine,
            profile_2d=_chamfered_rect(0.020, 0.024, 0.007),
            mat=mats["MAT_Nevaldi_Teal_Carbon_Satin"],
            col=col,
            parent=chassis_empty,
            subdivisions=4,
            scale_fn=lambda s: (0.65 + 0.45 * math.sin(math.pi * s) ** 0.7, 0.55 + 0.55 * math.sin(math.pi * s) ** 0.7),
            ref_up=(0.0, sgn, 0.0),
            uv_scale=0.065,
            auto_smooth_deg=34.0,
            mujoco_group="carbon",
        )

    # ------------------------------------------------------------------
    # 3. OVERHANGING PETROL-TEAL TAIL COWL & BURNT-ORANGE TAIL BLADE
    # ------------------------------------------------------------------
    tail_rings = []
    tail_specs = [
        (-0.80, 0.720, 0.175, 0.785, 0.245 * w_scale, tail_top_z - 0.015),
        (-1.02, tail_under_z - 0.025, 0.170, 0.835, 0.235 * w_scale, tail_top_z),
        (ra_x, tail_under_z, 0.165, 0.855, 0.215 * w_scale, tail_top_z),
        (tail_x + 0.24, tail_under_z + 0.004, 0.140, 0.856, 0.175 * w_scale, tail_top_z - 0.004),
        (tail_x + 0.07, tail_under_z + 0.008, 0.095, 0.858, 0.125 * w_scale, tail_top_z - 0.008),
        (tail_x, tail_under_z + 0.014, 0.048, 0.862, 0.070 * w_scale, tail_top_z - 0.014),
    ]
    for x, zu, yu, zm, ym, zt in tail_specs:
        half = [
            (0.0, zu),
            (yu, zu + 0.005),
            (ym, zm),
            (ym * 0.78, zt - 0.008),
            (0.0, zt),
        ]
        tail_rings.append(_symmetric_ring(x, half))

    build_loft_closed_rings(
        name="vis_tail_cowl_carbon",
        rings_ctrl=tail_rings,
        mat=mats["MAT_Nevaldi_Teal_Carbon_Satin"],
        col=col,
        parent=chassis_empty,
        subdivisions=3,
        uv_scale=0.065,
        auto_smooth_deg=34.0,
        mujoco_group="carbon",
    )

    # Continuous wrap-around VIVID BURNT-ORANGE overhanging tail light blade!
    tail_led_spine = [
        (-1.12, 0.208 * w_scale, tail_under_z + 0.005),
        (tail_x + 0.22, 0.158 * w_scale, tail_under_z + 0.003),
        (tail_x + 0.042, 0.088 * w_scale, tail_under_z + 0.006),
        (tail_x + 0.016, 0.0, tail_under_z + 0.007),
        (tail_x + 0.042, -0.088 * w_scale, tail_under_z + 0.006),
        (tail_x + 0.22, -0.158 * w_scale, tail_under_z + 0.003),
        (-1.12, -0.208 * w_scale, tail_under_z + 0.005),
    ]
    build_swept_ribbon(
        name="vis_tail_light_blade_orange",
        spine_ctrl=tail_led_spine,
        profile_2d=_chamfered_rect(0.015, 0.012, 0.003),
        mat=mats["MAT_Nevaldi_Burnt_Orange_Glow"],
        col=col,
        parent=chassis_empty,
        subdivisions=4,
        ref_up=(0.0, 0.0, 1.0),
        auto_smooth_deg=40.0,
        mujoco_group="orange",
    )

    # ------------------------------------------------------------------
    # 4. BOLD SWEPT BRUSHED SLATE-TEAL TITANIUM CHEEK CHEVRONS
    # ------------------------------------------------------------------
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        chev_spine = [
            (0.61, sgn * lean_safe_y(0.214, 0.235), belly_z + 0.056),
            (0.75, sgn * lean_safe_y(0.245, 0.315), 0.315),
            (0.86, sgn * (0.286 * w_scale), 0.455),
            (0.95, sgn * (0.296 * w_scale), 0.568),
            (0.88, sgn * (0.306 * w_scale), 0.620),
            (0.68, sgn * (0.312 * w_scale), 0.622),
            (0.46, sgn * (0.304 * w_scale), 0.608),
        ]
        chev_prof = _chamfered_rect(0.020, 0.042, 0.008)
        build_swept_ribbon(
            name=f"vis_gunmetal_chevron_{side_tag}",
            spine_ctrl=chev_spine,
            profile_2d=chev_prof,
            mat=mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
            col=col,
            parent=chassis_empty,
            subdivisions=5,
            scale_fn=lambda s: (0.72 + 0.48 * math.sin(math.pi * s) ** 0.6, 0.52 + 0.66 * math.sin(math.pi * s) ** 0.5),
            ref_up=(0.0, sgn, 0.0),
            uv_scale=0.14,
            auto_smooth_deg=30.0,
            mujoco_group="gunmetal",
        )
        brow_spine = [
            (0.95, sgn * (0.288 * w_scale), 0.578),
            (1.06, sgn * (0.278 * w_scale), 0.642),
            (1.22, sgn * (0.258 * w_scale), 0.676),
        ]
        build_swept_ribbon(
            name=f"vis_gunmetal_brow_trim_{side_tag}",
            spine_ctrl=brow_spine,
            profile_2d=_chamfered_rect(0.012, 0.020, 0.004),
            mat=mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
            col=col,
            parent=chassis_empty,
            subdivisions=4,
            scale_fn=lambda s: (1.0 - 0.55 * s, 1.0 - 0.60 * s),
            ref_up=(0.0, sgn, 0.0),
            uv_scale=0.14,
            auto_smooth_deg=30.0,
            mujoco_group="gunmetal",
        )

    # ------------------------------------------------------------------
    # 5. BURNT-ORANGE CHIN VENT SLASHES + ELECTRIC-TEAL LOWER SILL STRIP
    # ------------------------------------------------------------------
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        # Twin parallel angled VIVID BURNT-ORANGE chin intake vent slashes ("//")
        for idx, x0 in enumerate((0.555, 0.490)):
            y_bot = lean_safe_y(0.228, 0.238) + 0.006
            y_top = lean_safe_y(0.248, 0.286) + 0.006
            build_capsule_mesh(
                name=f"vis_chin_vent_orange_{side_tag}_{idx}",
                p0=(x0, sgn * y_bot, belly_z + 0.048),
                p1=(x0 - 0.042, sgn * y_top, belly_z + 0.112),
                radius=0.010,
                mat=mats["MAT_Nevaldi_Burnt_Orange_Glow"],
                col=col,
                parent=chassis_empty,
                segments=12,
                rings=4,
                mujoco_group="orange",
            )

        # Continuous sweeping ELECTRIC-TEAL lower-sill / flank chine LED strip
        sill_spine = [
            (0.415, sgn * (lean_safe_y(0.232, 0.240) + 0.005), belly_z + 0.056),
            (0.320, sgn * (0.280 * w_scale), 0.345),
            (0.180, sgn * (0.318 * w_scale), 0.432),
            (-0.080, sgn * (0.326 * w_scale), 0.460),
            (-0.420, sgn * (0.314 * w_scale), 0.478),
            (-0.680, sgn * (0.296 * w_scale), 0.495),
        ]
        build_swept_ribbon(
            name=f"vis_sill_light_teal_{side_tag}",
            spine_ctrl=sill_spine,
            profile_2d=_circle_2d(0.0085, 10),
            mat=mats["MAT_Nevaldi_Electric_Teal_LED"],
            col=col,
            parent=chassis_empty,
            subdivisions=5,
            ref_up=(0.0, sgn, 0.0),
            auto_smooth_deg=50.0,
            mujoco_group="teal_led",
        )

    # ------------------------------------------------------------------
    # 6. CHARCOAL-TEAL ALCANTARA SADDLE (ORANGE STITCH) + DUAL-TONE U-CONTOUR
    # ------------------------------------------------------------------
    seat_rings = []
    seat_specs = [
        (x_seat + 0.34, seat_z - 0.015, 0.115, seat_z + 0.025, 0.100, seat_z + 0.032),
        (x_seat + 0.18, seat_z - 0.030, 0.145, seat_z - 0.004, 0.125, seat_z),
        (x_seat - 0.04, seat_z - 0.032, 0.165, seat_z - 0.005, 0.140, seat_z),
        (x_seat - 0.24, seat_z - 0.024, 0.172, seat_z + 0.018, 0.148, seat_z + 0.025),
        (x_seat - 0.38, seat_z + 0.050, 0.170, seat_z + 0.125, 0.148, seat_z + 0.138),
        (x_seat - 0.48, seat_z + 0.140, 0.160, seat_z + 0.195, 0.135, seat_z + 0.208),
    ]
    for x, zb, yw, zm, yt_y, zt in seat_specs:
        half = [
            (0.0, zb),
            (yw, zb + 0.015),
            (yw, zm),
            (yt_y, zt - 0.004),
            (0.0, zt),
        ]
        seat_rings.append(_symmetric_ring(x, half))

    build_loft_closed_rings(
        name="vis_saddle_alcantara",
        rings_ctrl=seat_rings,
        mat=mats["MAT_Nevaldi_Alcantara_Seat"],
        col=col,
        parent=chassis_empty,
        subdivisions=3,
        uv_scale=0.16,
        uv_normalize_v=True,  # Aligns burnt-orange stitched seam cleanly along saddle bolster edges!
        auto_smooth_deg=42.0,
        mujoco_group="seat",
    )

    # 6A. Forward tank-to-saddle flank contour lines: ELECTRIC TEAL LED
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        fwd_rail = [
            (0.42, sgn * 0.228 * w_scale, 0.692),
            (0.18, sgn * 0.236 * w_scale, 0.688),
            (0.02, sgn * 0.224 * w_scale, 0.678),
            (x_seat + 0.22, sgn * 0.206 * w_scale, seat_z - 0.016),
            (x_seat - 0.08, sgn * 0.208 * w_scale, seat_z - 0.018),
        ]
        build_swept_ribbon(
            name=f"vis_cockpit_tank_rail_teal_{side_tag}",
            spine_ctrl=fwd_rail,
            profile_2d=_circle_2d(0.009, 10),
            mat=mats["MAT_Nevaldi_Electric_Teal_LED"],
            col=col,
            parent=chassis_empty,
            subdivisions=4,
            ref_up=(0.0, 0.0, 1.0),
            auto_smooth_deg=55.0,
            mujoco_group="teal_led",
        )

    # 6B. Rear cockpit/saddle lumbar bolster U-contour arc: VIVID BURNT-ORANGE GLOW!
    rear_bolster_arc = [
        (x_seat - 0.10, 0.209 * w_scale, seat_z - 0.016),
        (x_seat - 0.28, 0.213 * w_scale, seat_z + 0.018),
        (x_seat - 0.44, 0.209 * w_scale, seat_z + 0.160),
        (x_seat - 0.51, 0.165 * w_scale, seat_z + 0.218),
        (x_seat - 0.53, 0.0, seat_z + 0.226),
        (x_seat - 0.51, -0.165 * w_scale, seat_z + 0.218),
        (x_seat - 0.44, -0.209 * w_scale, seat_z + 0.160),
        (x_seat - 0.28, -0.213 * w_scale, seat_z + 0.018),
        (x_seat - 0.10, -0.209 * w_scale, seat_z - 0.016),
    ]
    build_swept_ribbon(
        name="vis_cockpit_lumbar_arc_orange",
        spine_ctrl=rear_bolster_arc,
        profile_2d=_circle_2d(0.0095, 10),
        mat=mats["MAT_Nevaldi_Burnt_Orange_Glow"],
        col=col,
        parent=chassis_empty,
        subdivisions=4,
        ref_up=(0.0, 0.0, 1.0),
        auto_smooth_deg=55.0,
        mujoco_group="orange",
    )

    # ------------------------------------------------------------------
    # 7. MIRRORED-SIDE READABLE BRANDING DECALS ("VTX / JS - Nevaldi")
    # ------------------------------------------------------------------
    # Exact raycast onto outer surface of vis_monocoque_hull_carbon (+4 mm proud)
    # guaranteeing zero occlusion, zero Z-fighting, and strict left-to-right readability on BOTH sides!
    bpy.context.view_layer.update()
    x_dec_f, x_dec_r = 0.44, -0.04   # 0.48 m wide decal plate
    z_dec_b, z_dec_t = 0.468, 0.588  # 0.12 m tall (exact 4:1 aspect matching 2048x512 PNG!)
    nx_d, nz_d = 16, 6

    for side_tag, sgn in (("left", 1.0), ("right", -1.0)):
        bm_dec = bmesh.new()
        uv_l = bm_dec.loops.layers.uv.new("UVMap")
        v_grid = []
        for ix in range(nx_d + 1):
            u = ix / nx_d
            # Left (+Y) camera looks -Y, camera RIGHT = -X -> U=0 at +X, U=1 at -X
            # Right (-Y) camera looks +Y, camera RIGHT = +X -> U=0 at -X, U=1 at +X
            xv = (x_dec_f * (1.0 - u) + x_dec_r * u) if sgn > 0 else (x_dec_r * (1.0 - u) + x_dec_f * u)
            row = []
            for iz in range(nz_d + 1):
                v = iz / nz_d
                zv = z_dec_b * (1.0 - v) + z_dec_t * v
                hit, loc, norm, _ = hull_obj.ray_cast(Vector((xv, sgn * 1.0, zv)), Vector((0.0, -sgn, 0.0)))
                if hit:
                    yv = loc.y + sgn * 0.0045
                else:
                    yv = sgn * (0.326 * w_scale)
                row.append(bm_dec.verts.new((xv, yv, zv)))
            v_grid.append(row)

        for ix in range(nx_d):
            u0, u1 = ix / nx_d, (ix + 1) / nx_d
            for iz in range(nz_d):
                v0, v1 = iz / nz_d, (iz + 1) / nz_d
                f = bm_dec.faces.new((v_grid[ix][iz], v_grid[ix + 1][iz], v_grid[ix + 1][iz + 1], v_grid[ix][iz + 1]))
                for loop, uv in zip(f.loops, [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]):
                    loop[uv_l].uv = uv

        _finalize_mesh(
            f"vis_branding_decal_{side_tag}",
            bm_dec,
            mats["MAT_Nevaldi_Branding_Decal"],
            col,
            parent=chassis_empty,
            auto_smooth_deg=45.0,
            mujoco_group="badge",
        )

    # ------------------------------------------------------------------
    # 8. FOUR RECESSED Ø0.300 m UNDERBODY SHROUDED LIFT-FAN NACELLES
    # ------------------------------------------------------------------
    # Positioned at EXACT (ls_x, ls_y) hardpoints!
    # On nv001 (ls_x=+0.98/-1.00), recessed cleanly into the sculpted upper cheek/haunch under-bays
    # (z=0.625 front, 0.665 rear) giving +47 mm front / +17 mm rear positive tyre clearance,
    # +300 mm lean clearance, 100% unobstructed hollow hubless wheels in side profile,
    # AND full downward unobstructed plasma thruster view from underbody!
    duct_tags = ("fl", "fr", "rl", "rr")
    duct_records = []
    for tag, (lx, ly, lz) in zip(duct_tags, p.lift_stations_xyz_m):
        if p.profile_id == "nv001":
            z_duct = 0.628 if lx > 0 else 0.668
        else:
            z_duct = lz  # drawing_r01: 0.480 m nestled cleanly in mid-body sponsons
        build_lift_duct_nacelle(
            tag=tag,
            x_pos=lx,
            y_pos=ly,
            z_center=z_duct,
            disk_diam=p.lift_disk_diameter_m,
            mats=mats,
            col=col,
            parent=chassis_empty,
        )
        # Sleek blended petrol-teal aero upper fairing cowling over each duct shoulder
        if p.profile_id == "nv001":
            sgn_d = 1.0 if ly > 0 else -1.0
            cowl_prof = [
                (0.0, 0.044),
                (0.115, 0.056),
                (0.166, 0.032),
                (0.166, 0.002),
                (0.155, -0.008),
                (0.150, 0.030),
            ]
            build_revolved_z(
                name=f"vis_duct_cowling_{tag}",
                profile_rz=cowl_prof,
                n_seg=32,
                mat=mats["MAT_Nevaldi_Teal_Carbon_Satin"],
                col=col,
                center=(lx, ly, z_duct),
                parent=chassis_empty,
                auto_smooth_deg=42.0,
                mujoco_group="carbon",
            )
        duct_records.append(
            {
                "tag": tag,
                "site_xyz_m": [lx, ly, lz],
                "nacelle_center_xyz_m": [lx, ly, z_duct],
                "throat_diam_m": p.lift_disk_diameter_m,
            }
        )

    if p.profile_id == "drawing_r01":
        for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
            sponson_spine = [
                (0.76, sgn * 0.305, 0.48),
                (0.58, sgn * 0.396, 0.48),
                (0.00, sgn * 0.365, 0.48),
                (-0.62, sgn * 0.396, 0.48),
                (-0.82, sgn * 0.305, 0.48),
            ]
            build_swept_ribbon(
                name=f"vis_duct_sponson_{side_tag}",
                spine_ctrl=sponson_spine,
                profile_2d=_chamfered_rect(0.068, 0.048, 0.016),
                mat=mats["MAT_Nevaldi_Teal_Carbon_Satin"],
                col=col,
                parent=chassis_empty,
                subdivisions=4,
                scale_fn=lambda s: (0.7 + 0.3 * math.sin(math.pi * s), 0.7 + 0.3 * math.sin(math.pi * s)),
                ref_up=(0.0, sgn, 0.0),
                uv_scale=0.065,
                auto_smooth_deg=36.0,
                mujoco_group="carbon",
            )

    # ------------------------------------------------------------------
    # 9. SLEEK TUCKED FOOTRESTS & HEEL GUARDS (LEAN-CLEAR)
    # ------------------------------------------------------------------
    fx, fy, fz = p.footrest_xyz_m
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        build_capsule_mesh(
            name=f"vis_footrest_bracket_{side_tag}",
            p0=(fx + 0.09, sgn * (fy - 0.075), fz + 0.045),
            p1=(fx, sgn * (fy - 0.035), fz),
            radius=0.013,
            mat=mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
            col=col,
            parent=chassis_empty,
            segments=12,
            rings=3,
            mujoco_group="gunmetal",
        )
        build_capsule_mesh(
            name=f"vis_footrest_peg_{side_tag}",
            p0=(fx, sgn * (fy - 0.055), fz),
            p1=(fx, sgn * (fy - 0.008), fz),
            radius=0.011,
            mat=mats["MAT_Nevaldi_Dark_Anodized"],
            col=col,
            parent=chassis_empty,
            segments=14,
            rings=4,
            mujoco_group="dark",
        )

    return {"lift_ducts": duct_records}


def build_front_steer_visuals(
    p: VehicleProfile,
    front_steer_empty: bpy.types.Object,
    mats: Dict[str, bpy.types.Material],
    col: bpy.types.Collection,
) -> None:
    rake = p.rake_rad
    dx_a = p.dx_head_to_axle
    dz_a = p.dz_head_to_axle
    z_bar_loc = p.bar_height_m - p.z_head
    half_span = 0.5 * p.bar_span_m
    x_grip = -0.24

    # 1. Billet brushed slate-teal titanium triple clamp yokes
    build_box_mesh(
        name="vis_triple_clamp_upper",
        center=(-0.03, 0.0, 0.025),
        half_extents=(0.068, 0.165, 0.018),
        mat=mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
        col=col,
        parent=front_steer_empty,
        euler_xyz=(0.0, -rake, 0.0),
        bevel_width=0.006,
        mujoco_group="gunmetal",
    )
    build_box_mesh(
        name="vis_triple_clamp_lower",
        center=(dx_a * 0.34, 0.0, dz_a * 0.34),
        half_extents=(0.055, 0.160, 0.018),
        mat=mats["MAT_Nevaldi_Dark_Anodized"],
        col=col,
        parent=front_steer_empty,
        euler_xyz=(0.0, -rake, 0.0),
        bevel_width=0.005,
        mujoco_group="dark",
    )
    build_cylinder_mesh(
        name="vis_steering_stem_nut",
        center=(-0.01, 0.0, 0.048),
        radius=0.026,
        half_height=0.012,
        mat=mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
        col=col,
        parent=front_steer_empty,
        euler_xyz=(0.0, -rake, 0.0),
        mujoco_group="gunmetal",
    )

    # 2. Digital HUD Instrument Binnacle (top edge sits cleanly at <= p.height_m!)
    # Tilted 0.34 rad with half_x=0.088 adds 0.088*sin(0.34)+0.020*cos(0.34) ~= 0.048 m above z_hud
    z_hud = (p.height_m - p.z_head) - 0.049
    build_box_mesh(
        name="vis_hud_housing",
        center=(-0.055, 0.0, z_hud),
        half_extents=(0.088, 0.095, 0.020),
        mat=mats["MAT_Nevaldi_Dark_Anodized"],
        col=col,
        parent=front_steer_empty,
        euler_xyz=(0.0, 0.34, 0.0),
        bevel_width=0.006,
        mujoco_group="dark",
    )
    build_box_mesh(
        name="vis_hud_glass",
        center=(-0.068, 0.0, z_hud + 0.014),
        half_extents=(0.068, 0.080, 0.006),
        mat=mats["MAT_Nevaldi_HUD_Glass"],
        col=col,
        parent=front_steer_empty,
        euler_xyz=(0.0, 0.34, 0.0),
        bevel_width=0.002,
        mujoco_group="dark",
    )
    build_box_mesh(
        name="vis_hud_accent_teal",
        center=(-0.036, 0.0, z_hud + 0.019),
        half_extents=(0.014, 0.066, 0.0045),
        mat=mats["MAT_Nevaldi_Electric_Teal_LED"],
        col=col,
        parent=front_steer_empty,
        euler_xyz=(0.0, 0.34, 0.0),
        bevel_width=0.002,
        mujoco_group="teal_led",
    )
    build_box_mesh(
        name="vis_hud_telemetry_orange",
        center=(-0.072, 0.0, z_hud + 0.021),
        half_extents=(0.012, 0.048, 0.0045),
        mat=mats["MAT_Nevaldi_Burnt_Orange_Glow"],
        col=col,
        parent=front_steer_empty,
        euler_xyz=(0.0, 0.34, 0.0),
        bevel_width=0.002,
        mujoco_group="orange",
    )

    # 3. Swept Handlebars, Grips & Levers
    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        bar_spine = [
            (-0.04, sgn * 0.110, 0.036),
            (-0.11, sgn * 0.195, z_bar_loc - 0.004),
            (x_grip + 0.055, sgn * (half_span * 0.64), z_bar_loc + 0.002),
            (x_grip, sgn * (half_span - 0.014), z_bar_loc - 0.004),
        ]
        build_swept_ribbon(
            name=f"vis_handlebar_arm_{side_tag}",
            spine_ctrl=bar_spine,
            profile_2d=_circle_2d(0.0145, 12),
            mat=mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
            col=col,
            parent=front_steer_empty,
            subdivisions=4,
            ref_up=(0.0, 0.0, 1.0),
            auto_smooth_deg=50.0,
            mujoco_group="gunmetal",
        )
        build_capsule_mesh(
            name=f"vis_handlebar_grip_{side_tag}",
            p0=(x_grip + 0.045, sgn * (half_span - 0.140), z_bar_loc + 0.001),
            p1=(x_grip - 0.004, sgn * (half_span - 0.018), z_bar_loc - 0.004),
            radius=0.0175,
            mat=mats["MAT_Nevaldi_Tyre_Rubber"],
            col=col,
            parent=front_steer_empty,
            segments=16,
            rings=4,
            mujoco_group="dark",
        )
        cap_y = min(half_span + 0.010, 0.5 * p.width_m) - 0.016
        build_capsule_mesh(
            name=f"vis_bar_end_cap_{side_tag}",
            p0=(x_grip - 0.002, sgn * (cap_y - 0.012), z_bar_loc - 0.004),
            p1=(x_grip - 0.006, sgn * cap_y, z_bar_loc - 0.005),
            radius=0.016,
            mat=mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
            col=col,
            parent=front_steer_empty,
            segments=14,
            rings=3,
            mujoco_group="gunmetal",
        )
        build_capsule_mesh(
            name=f"vis_hand_lever_{side_tag}",
            p0=(x_grip + 0.075, sgn * (half_span - 0.135), z_bar_loc - 0.002),
            p1=(x_grip + 0.048, sgn * (half_span - 0.032), z_bar_loc - 0.008),
            radius=0.0065,
            mat=mats["MAT_Nevaldi_Dark_Anodized"],
            col=col,
            parent=front_steer_empty,
            segments=10,
            rings=3,
            mujoco_group="dark",
        )

        # 4. Upper fork shrouds
        y_fork = 0.5 * p.front_tyre_width_m + 0.042
        build_capsule_mesh(
            name=f"vis_upper_fork_shroud_{side_tag}",
            p0=(0.0, sgn * y_fork, 0.025),
            p1=(dx_a * 0.56, sgn * y_fork, dz_a * 0.56),
            radius=0.026,
            mat=mats["MAT_Nevaldi_Teal_Carbon_Matte"],
            col=col,
            parent=front_steer_empty,
            segments=16,
            rings=4,
            mujoco_group="carbon_matte",
        )


def build_front_fork_lower_visuals(
    p: VehicleProfile,
    fork_lower_empty: bpy.types.Object,
    mats: Dict[str, bpy.types.Material],
    col: bpy.types.Collection,
) -> None:
    rf = p.front_wheel_radius_m
    hw_f = 0.5 * p.front_tyre_width_m
    y_clear = hw_f + 0.028
    dx_up = -p.dx_head_to_axle
    dz_up = -p.dz_head_to_axle

    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        arch_spine = [
            (dx_up * 0.55, sgn * (y_clear + 0.014), dz_up * 0.55),
            (0.06 * rf, sgn * (y_clear + 0.016), 0.72 * rf),
            (0.56 * rf, sgn * (y_clear + 0.012), 0.52 * rf),
            (0.84 * rf, sgn * (y_clear + 0.005), 0.16 * rf),
            (0.86 * rf, sgn * (y_clear + 0.002), -0.24 * rf),
            (0.68 * rf, sgn * (y_clear + 0.002), -0.56 * rf),
        ]
        build_swept_ribbon(
            name=f"vis_front_fork_arch_{side_tag}",
            spine_ctrl=arch_spine,
            profile_2d=_chamfered_rect(0.018, 0.032, 0.006),
            mat=mats["MAT_Nevaldi_Teal_Carbon_Matte"],
            col=col,
            parent=fork_lower_empty,
            subdivisions=5,
            scale_fn=lambda s: (0.75 + 0.35 * math.sin(math.pi * s) ** 0.6, 0.65 + 0.55 * math.sin(math.pi * s) ** 0.5),
            ref_up=(0.0, sgn, 0.0),
            auto_smooth_deg=32.0,
            mujoco_group="carbon_matte",
        )

        # Crisp electric-teal vertical fork-blade leading edge accent
        fork_led_spine = [
            (0.46 * rf, sgn * (y_clear + 0.024), 0.54 * rf),
            (0.79 * rf, sgn * (y_clear + 0.020), 0.18 * rf),
            (0.84 * rf, sgn * (y_clear + 0.016), -0.22 * rf),
            (0.68 * rf, sgn * (y_clear + 0.014), -0.52 * rf),
        ]
        build_swept_ribbon(
            name=f"vis_front_fork_led_{side_tag}",
            spine_ctrl=fork_led_spine,
            profile_2d=_circle_2d(0.0055, 8),
            mat=mats["MAT_Nevaldi_Electric_Teal_LED"],
            col=col,
            parent=fork_lower_empty,
            subdivisions=4,
            ref_up=(0.0, sgn, 0.0),
            auto_smooth_deg=45.0,
            mujoco_group="teal_led",
        )

        # Crescent orbital stator/brake caliper carrier
        cal_spine = [
            (-0.14 * rf, sgn * (hw_f + 0.012), 0.64 * rf),
            (-0.46 * rf, sgn * (hw_f + 0.012), 0.48 * rf),
            (-0.62 * rf, sgn * (hw_f + 0.012), 0.18 * rf),
        ]
        build_swept_ribbon(
            name=f"vis_front_caliper_{side_tag}",
            spine_ctrl=cal_spine,
            profile_2d=_chamfered_rect(0.015, 0.024, 0.005),
            mat=mats["MAT_Nevaldi_Dark_Anodized"],
            col=col,
            parent=fork_lower_empty,
            subdivisions=4,
            ref_up=(0.0, sgn, 0.0),
            auto_smooth_deg=35.0,
            mujoco_group="dark",
        )
        build_capsule_mesh(
            name=f"vis_front_slider_{side_tag}",
            p0=(-0.10 * rf, sgn * (y_clear + 0.014), 0.62 * rf),
            p1=(dx_up * 0.52, sgn * (y_clear + 0.014), dz_up * 0.52),
            radius=0.019,
            mat=mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
            col=col,
            parent=fork_lower_empty,
            segments=14,
            rings=3,
            mujoco_group="gunmetal",
        )


def build_rear_swingarm_visuals(
    p: VehicleProfile,
    rear_swingarm_empty: bpy.types.Object,
    mats: Dict[str, bpy.types.Material],
    col: bpy.types.Collection,
) -> None:
    rr = p.rear_wheel_radius_m
    hw_r = 0.5 * p.rear_tyre_width_m
    y_arm = hw_r + 0.044
    w_scale = 1.0 if p.profile_id == "nv001" else 1.06

    for side_tag, sgn in (("l", 1.0), ("r", -1.0)):
        # Signature wide brushed slate-teal titanium diagonal swingarm blade
        upper_blade_spine = [
            (-0.04, sgn * (y_arm + 0.012), rr + 0.020),
            (0.14, sgn * (y_arm + 0.026 * w_scale), 0.34),
            (0.32, sgn * (y_arm + 0.036 * w_scale), 0.14),
            (0.48, sgn * (y_arm + 0.028 * w_scale), -0.04),
            (0.56, sgn * (y_arm + 0.010 * w_scale), -0.08),
        ]
        build_swept_ribbon(
            name=f"vis_rear_swingarm_blade_{side_tag}",
            spine_ctrl=upper_blade_spine,
            profile_2d=_chamfered_rect(0.022, 0.058, 0.008),
            mat=mats["MAT_Nevaldi_Brushed_Gunmetal_Teal"],
            col=col,
            parent=rear_swingarm_empty,
            subdivisions=5,
            scale_fn=lambda s: (0.85 + 0.25 * math.sin(math.pi * s), 0.80 + 0.35 * math.sin(math.pi * s)),
            ref_up=(0.0, sgn, 0.0),
            uv_scale=0.20,
            auto_smooth_deg=28.0,
            mujoco_group="gunmetal",
        )

        # Lower diagonal arm
        lower_arm_spine = [
            (0.54, sgn * (y_arm + 0.010), -0.06),
            (0.36, sgn * (y_arm + 0.016), -0.14),
            (0.14, sgn * (y_arm + 0.008), -0.25),
            (-0.02, sgn * (hw_r + 0.024), -0.28),
        ]
        build_swept_ribbon(
            name=f"vis_rear_swingarm_lower_{side_tag}",
            spine_ctrl=lower_arm_spine,
            profile_2d=_chamfered_rect(0.018, 0.036, 0.006),
            mat=mats["MAT_Nevaldi_Dark_Anodized"],
            col=col,
            parent=rear_swingarm_empty,
            subdivisions=4,
            scale_fn=lambda s: (1.0 - 0.25 * s, 1.0 - 0.35 * s),
            ref_up=(0.0, sgn, 0.0),
            auto_smooth_deg=32.0,
            mujoco_group="dark",
        )

        # Vivid BURNT-ORANGE lower swingarm power-feed glow sweeping into rear Donut-Motor!
        rear_led_spine = [
            (0.49, sgn * (y_arm + 0.032), -0.03),
            (0.33, sgn * (y_arm + 0.030), -0.11),
            (0.16, sgn * (y_arm + 0.020), -0.21),
            (0.04, sgn * (hw_r + 0.026), -0.27),
        ]
        build_swept_ribbon(
            name=f"vis_rear_swingarm_orange_{side_tag}",
            spine_ctrl=rear_led_spine,
            profile_2d=_circle_2d(0.0085, 10),
            mat=mats["MAT_Nevaldi_Burnt_Orange_Glow"],
            col=col,
            parent=rear_swingarm_empty,
            subdivisions=4,
            ref_up=(0.0, sgn, 0.0),
            auto_smooth_deg=50.0,
            mujoco_group="orange",
        )

        # Crescent Donut-Motor stator carrier
        stator_spine = [
            (0.32 * rr, sgn * (hw_r + 0.015), 0.56 * rr),
            (0.60 * rr, sgn * (hw_r + 0.018), 0.28 * rr),
            (0.64 * rr, sgn * (hw_r + 0.018), -0.16 * rr),
            (0.42 * rr, sgn * (hw_r + 0.015), -0.50 * rr),
        ]
        build_swept_ribbon(
            name=f"vis_rear_stator_carrier_{side_tag}",
            spine_ctrl=stator_spine,
            profile_2d=_chamfered_rect(0.018, 0.026, 0.005),
            mat=mats["MAT_Nevaldi_Dark_Anodized"],
            col=col,
            parent=rear_swingarm_empty,
            subdivisions=4,
            ref_up=(0.0, sgn, 0.0),
            auto_smooth_deg=34.0,
            mujoco_group="dark",
        )


# ==============================================================================
# 5. REFERENCE RIDER, ALIGNED PHYSICS COLLIDERS & MASS/SITE OVERLAYS
# ==============================================================================


def build_reference_rider(
    p: VehicleProfile,
    mats: Dict[str, bpy.types.Material],
    col: bpy.types.Collection,
) -> bpy.types.Object:
    rider_root = bpy.data.objects.new("REF_RIDER_ROOT", None)
    rider_root.empty_display_type = "PLAIN_AXES"
    rider_root.empty_display_size = 0.15
    rider_root["rider_mass_kg"] = p.rider_mass_kg
    rider_root["rider_stature_m"] = 1.85
    link_obj(rider_root, col)

    xs = p.x_seat_center
    zs = p.seat_height_m
    fx, fy, fz = p.footrest_xyz_m
    x_grip_world = p.x_head - 0.24
    y_grip_world = 0.5 * p.bar_span_m - 0.075
    z_grip_world = p.bar_height_m

    suit = mats["MAT_Nevaldi_Rider_Suit"]
    dark = mats["MAT_Nevaldi_Dark_Anodized"]
    orange = mats["MAT_Nevaldi_Burnt_Orange_Glow"]

    build_capsule_mesh("rider_pelvis", (xs - 0.08, 0.0, zs + 0.09), (xs + 0.10, 0.0, zs + 0.15), 0.130, suit, col, rider_root)
    build_capsule_mesh("rider_torso", (xs + 0.09, 0.0, zs + 0.17), (xs + 0.50, 0.0, zs + 0.43), 0.142, suit, col, rider_root)
    build_capsule_mesh("rider_aero_hump", (xs + 0.14, 0.0, zs + 0.29), (xs + 0.44, 0.0, zs + 0.49), 0.075, dark, col, rider_root)
    build_capsule_mesh("rider_neck", (xs + 0.50, 0.0, zs + 0.44), (xs + 0.58, 0.0, zs + 0.51), 0.056, dark, col, rider_root)
    build_ellipsoid_mesh("rider_helmet", (xs + 0.65, 0.0, zs + 0.55), (0.142, 0.108, 0.116), suit, col, rider_root)
    build_ellipsoid_mesh("rider_visor_glass", (xs + 0.725, 0.0, zs + 0.545), (0.078, 0.088, 0.052), mats["MAT_Nevaldi_HUD_Glass"], col, rider_root)
    build_box_mesh("rider_visor_orange", (xs + 0.785, 0.0, zs + 0.548), (0.012, 0.068, 0.012), orange, col, rider_root, bevel_width=0.003)

    for tag, sgn in (("l", 1.0), ("r", -1.0)):
        sh = (xs + 0.44, sgn * 0.185, zs + 0.40)
        el = (xs + 0.52, sgn * 0.275, zs + 0.25)
        ha = (x_grip_world, sgn * y_grip_world, z_grip_world)
        build_capsule_mesh(f"rider_upper_arm_{tag}", sh, el, 0.052, suit, col, rider_root)
        build_capsule_mesh(f"rider_forearm_{tag}", el, ha, 0.042, suit, col, rider_root)
        build_ellipsoid_mesh(f"rider_glove_{tag}", ha, (0.045, 0.036, 0.034), dark, col, rider_root)

        hip = (xs + 0.01, sgn * 0.135, zs + 0.10)
        knee = (xs + 0.34, sgn * 0.255, zs - 0.06)
        ankle = (fx - 0.04, sgn * (fy - 0.025), fz + 0.04)
        toe = (fx + 0.09, sgn * (fy - 0.020), fz + 0.015)
        build_capsule_mesh(f"rider_thigh_{tag}", hip, knee, 0.076, suit, col, rider_root)
        build_capsule_mesh(f"rider_shin_{tag}", knee, ankle, 0.056, suit, col, rider_root)
        build_capsule_mesh(f"rider_boot_{tag}", ankle, toe, 0.046, dark, col, rider_root)

    return rider_root


def build_physics_colliders_overlay(
    p: VehicleProfile,
    mats: Dict[str, bpy.types.Material],
    col: bpy.types.Collection,
) -> bpy.types.Object:
    """
    Exact MuJoCo collision geoms (orange translucent) aligned 1:1 to physics-lead's
    clean arch-clearing 400 Hz MJCF build (Board #4).
    """
    root = bpy.data.objects.new("PHYSICS_COLLIDERS_ROOT", None)
    root.empty_display_type = "PLAIN_AXES"
    root.empty_display_size = 0.15
    link_obj(root, col)

    m_col = mats["MAT_Nevaldi_Collider_Orange"]

    build_ellipsoid_mesh(
        "col_front_tyre",
        (p.front_axle_x_m, 0.0, p.front_wheel_radius_m),
        (p.front_wheel_radius_m, 0.5 * p.front_tyre_width_m, p.front_wheel_radius_m),
        m_col,
        col,
        root,
    )
    build_ellipsoid_mesh(
        "col_rear_tyre",
        (p.rear_axle_x_m, 0.0, p.rear_wheel_radius_m),
        (p.rear_wheel_radius_m, 0.5 * p.rear_tyre_width_m, p.rear_wheel_radius_m),
        m_col,
        col,
        root,
    )

    belly_half_w = min(0.135, 0.30 * p.width_m)
    belly_z_center = p.belly_clearance_m + 0.10
    build_box_mesh("col_hull_belly", (0.0, 0.0, belly_z_center), (0.68, belly_half_w, 0.10), m_col, col, root)
    build_box_mesh("col_hull_upper", (0.0, 0.0, 0.68), (0.72, 0.24, 0.16), m_col, col, root)
    if p.profile_id == "nv001":
        build_capsule_mesh("col_hull_nose", (0.84, 0.0, 0.860), (1.690, 0.0, 0.740), 0.038, m_col, col, root)
        build_capsule_mesh("col_hull_tail", (-0.82, 0.0, 0.862), (-1.630, 0.0, 0.862), 0.032, m_col, col, root)
    else:
        build_capsule_mesh("col_hull_nose", (0.84, 0.0, 0.890), (1.660, 0.0, 0.870), 0.028, m_col, col, root)
        build_capsule_mesh("col_hull_tail", (-0.82, 0.0, 0.882), (-1.660, 0.0, 0.882), 0.032, m_col, col, root)

    return root


def build_mass_packaging_and_sites_overlay(
    p: VehicleProfile,
    mats: Dict[str, bpy.types.Material],
    col: bpy.types.Collection,
) -> bpy.types.Object:
    root = bpy.data.objects.new("MASS_AND_SITES_ROOT", None)
    root.empty_display_type = "PLAIN_AXES"
    root.empty_display_size = 0.15
    link_obj(root, col)

    m_mass = mats["MAT_Nevaldi_Mass_Green"]
    m_vec = mats["MAT_Nevaldi_Vector_Cyan"]
    lift_r = 0.5 * p.lift_disk_diameter_m

    build_box_mesh("mass_monocoque", (0.08, 0.0, 0.62), (0.98, 0.16, 0.16), m_mass, col, root)
    build_box_mesh("mass_battery_pack", (0.06, 0.0, 0.36), (0.58, 0.13, 0.11), m_mass, col, root)
    build_box_mesh("mass_rear_drivetrain", (-0.56, 0.0, 0.44), (0.26, 0.14, 0.12), m_mass, col, root)
    build_box_mesh("mass_front_steer", (p.x_head - 0.08, 0.0, p.z_head + 0.04), (0.14, 0.42 * p.bar_span_m, 0.08), m_mass, col, root)
    build_box_mesh("mass_front_fork_lower", (p.front_axle_x_m, 0.0, p.front_wheel_radius_m + 0.08), (0.06, 0.14, 0.14), m_mass, col, root)
    build_box_mesh("mass_rear_swingarm", (p.rear_axle_x_m + 0.28, 0.0, p.rear_wheel_radius_m + 0.02), (0.30, 0.18, 0.06), m_mass, col, root)

    for tag, (lx, ly, lz) in zip(("fl", "fr", "rl", "rr"), p.lift_stations_xyz_m):
        z_m = max(lz, 0.38)
        build_cylinder_mesh(f"mass_lift_{tag}", (lx, ly, z_m), lift_r, 0.055, m_mass, col, root)
        build_arrow_mesh(f"site_lift_{tag}", (lx, ly, lz), (0.0, 0.0, 1.0), 0.26, 0.010, 0.024, 0.06, m_vec, col, root)
        rf_z = max(p.belly_clearance_m + 0.08, min(lz, 0.34))
        build_arrow_mesh(f"site_rf_{tag}", (lx, ly, rf_z), (0.0, 0.0, -1.0), rf_z - 0.02, 0.005, 0.016, 0.045, m_vec, col, root)

    build_ellipsoid_mesh("site_imu", (0.0, 0.0, p.seat_height_m), (0.030, 0.030, 0.030), m_vec, col, root)
    build_ellipsoid_mesh("site_cg_ref", p.assumed_loaded_cg_xyz_m, (0.042, 0.042, 0.042), mats["MAT_Nevaldi_Collider_Orange"], col, root)
    build_ellipsoid_mesh("site_hover_thrust", (0.0, 0.0, 0.52), (0.028, 0.028, 0.028), m_vec, col, root)

    return root


# ==============================================================================
# 6. KINEMATIC HIERARCHY & COMPLETE VEHICLE ASSEMBLY
# ==============================================================================


def build_vehicle_scene(p: VehicleProfile) -> Tuple[Dict[str, bpy.types.Collection], Dict[str, bpy.types.Object], Dict[str, object]]:
    clear_scene()
    mats = build_materials()

    col_vis = make_collection("01_Visual_Vehicle")
    col_rider = make_collection("02_Reference_Rider")
    col_coll = make_collection("03_Physics_Colliders")
    col_mass = make_collection("04_Mass_Packaging_And_Sites")
    col_studio = make_collection("05_Studio_Lighting_And_Cameras")
    collections = {
        "visual": col_vis,
        "rider": col_rider,
        "colliders": col_coll,
        "mass_sites": col_mass,
        "studio": col_studio,
    }

    def make_empty(name: str, loc: Tuple[float, float, float], parent: Optional[bpy.types.Object], extras: Dict[str, object]) -> bpy.types.Object:
        e = bpy.data.objects.new(name, None)
        e.empty_display_type = "PLAIN_AXES"
        e.empty_display_size = 0.14
        e.location = loc
        link_obj(e, col_vis)
        if parent is not None:
            e.parent = parent
        for k, v in extras.items():
            e[k] = v
        return e

    root_e = make_empty(
        "VTX_NEVALDI_ROOT",
        (0.0, 0.0, 0.0),
        None,
        {
            "profile_id": p.profile_id,
            "document_ref": p.document_ref,
            "livery": "petrol_teal_carbon_burnt_orange_glow",
            "units": "m",
            "coordinate_basis": "VTX_Z_UP_X_FWD_Y_LEFT_EXPORTED_GLTF_Y_UP",
            "sim_rate_hz": p.sim_rate_hz,
            "visual_only": True,
            "wheelbase_m": p.wheelbase_m,
            "length_m": p.length_m,
            "width_m": p.width_m,
            "height_m": p.height_m,
        },
    )

    chassis_e = make_empty(
        "chassis",
        (0.0, 0.0, 0.0),
        root_e,
        {"mujoco_body": "chassis", "mujoco_joint": "root_free", "joint_type": "free"},
    )

    front_steer_e = make_empty(
        "front_steer",
        (p.x_head, 0.0, p.z_head),
        chassis_e,
        {
            "mujoco_body": "front_steer",
            "mujoco_joint": "j_steer",
            "joint_type": "hinge",
            "axis_parent": list(p.fork_axis),
            "range_deg": [-p.steering_limit_deg, p.steering_limit_deg],
            "rake_deg": p.rake_deg,
            "trail_m": p.trail_m,
        },
    )

    front_fork_lower_e = make_empty(
        "front_fork_lower",
        (p.dx_head_to_axle, 0.0, p.dz_head_to_axle),
        front_steer_e,
        {
            "mujoco_body": "front_fork_lower",
            "mujoco_joint": "j_susp_front",
            "joint_type": "slide",
            "axis_parent": list(p.fork_axis),
            "range_m": [-0.055, 0.095],
        },
    )

    front_wheel_e = make_empty(
        "front_wheel",
        (0.0, 0.0, 0.0),
        front_fork_lower_e,
        {
            "mujoco_body": "front_wheel",
            "mujoco_joint": "j_front_wheel",
            "joint_type": "hinge",
            "axis_parent": [0.0, 1.0, 0.0],
            "tyre_radius_m": p.front_wheel_radius_m,
            "tyre_width_m": p.front_tyre_width_m,
        },
    )

    rear_swingarm_e = make_empty(
        "rear_swingarm",
        (p.rear_axle_x_m, 0.0, p.rear_wheel_radius_m),
        chassis_e,
        {
            "mujoco_body": "rear_swingarm",
            "mujoco_joint": "j_susp_rear",
            "joint_type": "slide",
            "axis_parent": [0.0, 0.0, 1.0],
            "range_m": [-0.055, 0.095],
        },
    )

    rear_wheel_e = make_empty(
        "rear_wheel",
        (0.0, 0.0, 0.0),
        rear_swingarm_e,
        {
            "mujoco_body": "rear_wheel",
            "mujoco_joint": "j_rear_wheel",
            "joint_type": "hinge",
            "axis_parent": [0.0, 1.0, 0.0],
            "tyre_radius_m": p.rear_wheel_radius_m,
            "tyre_width_m": p.rear_tyre_width_m,
        },
    )

    bodies = {
        "VTX_NEVALDI_ROOT": root_e,
        "chassis": chassis_e,
        "front_steer": front_steer_e,
        "front_fork_lower": front_fork_lower_e,
        "front_wheel": front_wheel_e,
        "rear_swingarm": rear_swingarm_e,
        "rear_wheel": rear_wheel_e,
    }

    chassis_meta = build_chassis_visuals(p, chassis_e, mats, col_vis)
    build_front_steer_visuals(p, front_steer_e, mats, col_vis)
    build_front_fork_lower_visuals(p, front_fork_lower_e, mats, col_vis)
    build_hubless_wheel_assembly("fw", p.front_wheel_radius_m, p.front_tyre_width_m, front_wheel_e, mats, col_vis)
    build_rear_swingarm_visuals(p, rear_swingarm_e, mats, col_vis)
    build_hubless_wheel_assembly("rw", p.rear_wheel_radius_m, p.rear_tyre_width_m, rear_wheel_e, mats, col_vis)

    build_reference_rider(p, mats, col_rider)
    build_physics_colliders_overlay(p, mats, col_coll)
    build_mass_packaging_and_sites_overlay(p, mats, col_mass)

    setup_studio_lighting_and_cameras(p, col_studio)

    bpy.context.view_layer.update()
    return collections, bodies, chassis_meta


# ==============================================================================
# 7. STUDIO LIGHTING, FLOOR, COMPOSITOR BLOOM & 8 CALIBRATED CAMERAS
# ==============================================================================


def setup_studio_lighting_and_cameras(p: VehicleProfile, col: bpy.types.Collection) -> None:
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.use_denoising = False
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.adaptive_threshold = 0.022
    scene.cycles.max_bounces = 4
    scene.cycles.diffuse_bounces = 1
    scene.cycles.glossy_bounces = 3
    scene.cycles.transmission_bounces = 2
    scene.cycles.transparent_max_bounces = 5
    scene.cycles.sample_clamp_direct = 14.0
    scene.cycles.sample_clamp_indirect = 7.0
    scene.view_settings.view_transform = (
        "AgX" if "AgX" in [e.identifier for e in scene.view_settings.bl_rna.properties["view_transform"].enum_items] else "Filmic"
    )
    scene.view_settings.exposure = -0.05

    # Deep moody dark petrol-slate studio backdrop so petrol-teal weave & electric-teal/burnt-orange glows pop!
    world = bpy.data.worlds.new("Studio_World")
    scene.world = world
    world.use_nodes = True
    wnt = world.node_tree
    wnt.nodes.clear()
    bg = wnt.nodes.new("ShaderNodeBackground")
    bg.inputs["Color"].default_value = (0.004, 0.013, 0.017, 1.0)
    bg.inputs["Strength"].default_value = 0.45
    wout = wnt.nodes.new("ShaderNodeOutputWorld")
    wnt.links.new(bg.outputs["Background"], wout.inputs["Surface"])

    # Compositor FOG_GLOW bloom for jewel-like electric-teal & burnt-orange LED halation
    scene.use_nodes = True
    cnt = scene.node_tree
    cnt.nodes.clear()
    rl = cnt.nodes.new("CompositorNodeRLayers")
    glare = cnt.nodes.new("CompositorNodeGlare")
    glare.glare_type = "FOG_GLOW"
    glare.quality = "HIGH"
    glare.threshold = 1.25
    glare.size = 7
    glare.mix = -0.18
    comp = cnt.nodes.new("CompositorNodeComposite")
    cnt.links.new(rl.outputs["Image"], glare.inputs["Image"])
    cnt.links.new(glare.outputs["Image"], comp.inputs["Image"])

    # Dark wet-gloss reflective studio floor reflecting BOTH teal curves and burnt-orange/teal glows!
    m_floor = bpy.data.materials.new("MAT_Studio_Floor")
    m_floor.use_nodes = True
    fbsdf = m_floor.node_tree.nodes.get("Principled BSDF")
    fbsdf.inputs["Base Color"].default_value = (0.004, 0.010, 0.013, 1.0)
    fbsdf.inputs["Metallic"].default_value = 0.22
    fbsdf.inputs["Roughness"].default_value = 0.09
    fbsdf.inputs["Coat Weight"].default_value = 0.78
    fbsdf.inputs["Coat Roughness"].default_value = 0.03

    bm_fl = bmesh.new()
    bmesh.ops.create_grid(bm_fl, x_segments=2, y_segments=2, size=22.0)
    bmesh.ops.translate(bm_fl, vec=(0.0, 0.0, -0.0005), verts=bm_fl.verts)
    _finalize_mesh("Studio_Reflective_Floor", bm_fl, m_floor, col, auto_smooth_deg=60.0)

    def add_area(name: str, loc: Tuple[float, float, float], target: Tuple[float, float, float],
                 energy: float, color: Tuple[float, float, float], size_x: float, size_y: float,
                 visible_glossy: bool = True) -> bpy.types.Object:
        ld = bpy.data.lights.new(name, type="AREA")
        ld.shape = "RECTANGLE"
        ld.size = size_x
        ld.size_y = size_y
        ld.energy = energy
        ld.color = color
        lo = bpy.data.objects.new(name, ld)
        lo.location = loc
        direction = Vector(target) - Vector(loc)
        lo.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        lo.visible_camera = False
        lo.visible_glossy = visible_glossy
        link_obj(lo, col)
        return lo

    # Sleek high automotive overhead softbox strip (razor-sharp highlight along nose, spine & tail!)
    add_area("LIGHT_Overhead_Strip", (0.0, 0.0, 4.2), (0.0, 0.0, 0.45), 420.0, (0.86, 0.96, 1.0), 5.0, 0.65)
    # Balanced neutral-cool key softboxes revealing deep petrol-teal carbon weave & silver-teal branding on BOTH sides
    add_area("LIGHT_Key_Left", (2.8, 3.8, 2.3), (0.15, 0.0, 0.48), 460.0, (0.94, 0.99, 1.0), 2.8, 1.3)
    add_area("LIGHT_Key_Right", (2.6, -3.8, 2.3), (0.15, 0.0, 0.48), 460.0, (0.94, 0.99, 1.0), 2.8, 1.3)
    # Rear electric-teal & subtle burnt-amber rim kickers separating silhouette cleanly from dark backdrop
    add_area("LIGHT_Rim_Teal_Rear", (-3.8, 2.2, 1.9), (-0.4, 0.0, 0.55), 320.0, (0.08, 0.90, 0.82), 2.4, 1.1)
    add_area("LIGHT_Rim_Amber_Rear", (-3.8, -2.2, 1.8), (-0.5, 0.0, 0.55), 220.0, (1.0, 0.34, 0.10), 2.2, 1.0)
    # Underbody inspection fill (HIDDEN during normal above-ground renders; enabled ONLY for CAM_Underbody_Ducts!)
    under_l = add_area("LIGHT_Under_Fill", (0.2, 0.0, -2.5), (0.0, 0.0, 0.45), 340.0, (0.65, 0.92, 0.98), 3.6, 1.8, visible_glossy=False)
    under_l.hide_render = True

    def add_cam(name: str, loc: Tuple[float, float, float], target: Tuple[float, float, float],
                lens: float = 55.0, ortho: bool = False, ortho_scale: float = 4.2) -> None:
        cd = bpy.data.cameras.new(name)
        if ortho:
            cd.type = "ORTHO"
            cd.ortho_scale = ortho_scale
        else:
            cd.type = "PERSP"
            cd.lens = lens
        cd.clip_start = 0.05
        cd.clip_end = 100.0
        co = bpy.data.objects.new(name, cd)
        co.location = loc
        direction = Vector(target) - Vector(loc)
        co.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        link_obj(co, col)

    add_cam("CAM_Hero_34_Front", (4.05, 2.75, 1.12), (0.04, 0.0, 0.42), lens=48.0)
    add_cam("CAM_Profile_Left", (0.03, 6.25, 0.46), (0.03, 0.0, 0.44), lens=58.0)
    add_cam("CAM_Profile_Right", (0.03, -6.25, 0.46), (0.03, 0.0, 0.44), lens=58.0)
    add_cam("CAM_Rear_34", (-3.90, 2.60, 1.15), (-0.08, 0.0, 0.44), lens=48.0)
    add_cam("CAM_Top_Plan", (0.03, 0.0, 5.20), (0.03, 0.0, 0.40), ortho=True, ortho_scale=4.15)
    add_cam("CAM_Front_Ortho", (4.50, 0.0, 0.48), (0.0, 0.0, 0.48), ortho=True, ortho_scale=1.65)
    add_cam("CAM_Underbody_Ducts", (2.15, 2.40, -1.65), (0.0, 0.0, 0.45), lens=40.0)
    add_cam("CAM_Physics_Overlay", (3.85, 3.05, 1.50), (0.0, 0.0, 0.56), lens=46.0)


# ==============================================================================
# 8. DETERMINISTIC EXPORTS (BLEND, GLB, PER-BODY MUJOCO OBJ) & MANIFEST
# ==============================================================================


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def compute_collection_metrics(col: bpy.types.Collection) -> Dict[str, object]:
    deps = bpy.context.evaluated_depsgraph_get()
    min_v = Vector((1e9, 1e9, 1e9))
    max_v = Vector((-1e9, -1e9, -1e9))
    total_tris = 0
    total_verts = 0
    mesh_count = 0

    for obj in col.objects:
        if obj.type != "MESH":
            continue
        mesh_count += 1
        eval_obj = obj.evaluated_get(deps)
        mesh = eval_obj.to_mesh()
        mesh.calc_loop_triangles()
        total_tris += len(mesh.loop_triangles)
        total_verts += len(mesh.vertices)
        mw = eval_obj.matrix_world
        for v in mesh.vertices:
            w = mw @ v.co
            min_v.x = min(min_v.x, w.x)
            min_v.y = min(min_v.y, w.y)
            min_v.z = min(min_v.z, w.z)
            max_v.x = max(max_v.x, w.x)
            max_v.y = max(max_v.y, w.y)
            max_v.z = max(max_v.z, w.z)
        eval_obj.to_mesh_clear()

    ext = max_v - min_v
    return {
        "mesh_objects": mesh_count,
        "vertices": total_verts,
        "triangles": total_tris,
        "bbox_vtx_zup_min_m": [round(min_v.x, 5), round(min_v.y, 5), round(min_v.z, 5)],
        "bbox_vtx_zup_max_m": [round(max_v.x, 5), round(max_v.y, 5), round(max_v.z, 5)],
        "extents_vtx_zup_m": [round(ext.x, 5), round(ext.y, 5), round(ext.z, 5)],
        "expected_bbox_gltf_yup_min_m": [round(min_v.x, 5), round(min_v.z, 5), round(-max_v.y, 5)],
        "expected_bbox_gltf_yup_max_m": [round(max_v.x, 5), round(max_v.z, 5), round(-min_v.y, 5)],
    }


def export_glb_collections(out_path: Path, collections_to_export: Sequence[bpy.types.Collection]) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    for col in collections_to_export:
        col.hide_viewport = False
        col.hide_render = False
        for obj in col.objects:
            obj.hide_viewport = False
            obj.hide_set(False)
            obj.select_set(True)

    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_extras=True,
        export_apply=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_texcoords=True,
        export_normals=True,
        export_tangents=False,
    )


def export_mujoco_per_body_objs(
    p: VehicleProfile,
    bodies: Dict[str, bpy.types.Object],
    col_vis: bpy.types.Collection,
) -> List[Dict[str, object]]:
    """
    Export clean, triangulated Wavefront .obj meshes per kinematic MuJoCo body and per material group,
    separating teal carbon, matte teal carbon, brushed slate-teal gunmetal, dark metal,
    electric-teal LED, burnt-orange glow, seat, badge, and tyre channels cleanly!
    """
    out_dir = DERIVED_DIR / "mujoco_meshes" / p.profile_id
    out_dir.mkdir(parents=True, exist_ok=True)
    for old in out_dir.glob("*.obj"):
        old.unlink()

    body_names = ["chassis", "front_steer", "front_fork_lower", "front_wheel", "rear_swingarm", "rear_wheel"]
    mat_group_to_mjcf_class = {
        "carbon": "vis_teal_carbon",
        "carbon_matte": "vis_teal_matte",
        "gunmetal": "vis_gunmetal_teal",
        "dark": "vis_dark_metal",
        "teal_led": "vis_teal_glow",
        "orange": "vis_burnt_orange_glow",
        "seat": "vis_seat",
        "badge": "vis_badge",
        "tyre": "vis_tyre",
    }
    mat_group_to_mjcf_mat = {
        "carbon": "mat_teal_carbon",
        "carbon_matte": "mat_teal_matte",
        "gunmetal": "mat_gunmetal_teal",
        "dark": "mat_dark_metal",
        "teal_led": "mat_teal_glow",
        "orange": "mat_burnt_orange_glow",
        "seat": "mat_seat",
        "badge": "mat_badge",
        "tyre": "mat_tyre",
    }

    deps = bpy.context.evaluated_depsgraph_get()
    exported_records: List[Dict[str, object]] = []

    for bname in body_names:
        body_obj = bodies[bname]
        inv_body = body_obj.matrix_world.inverted()

        grouped: Dict[str, List[bpy.types.Object]] = {}
        for obj in col_vis.objects:
            if obj.type != "MESH" or obj.parent != body_obj:
                continue
            grp = obj.get("mujoco_mat_group", "carbon")
            grouped.setdefault(grp, []).append(obj)

        for grp, objs in sorted(grouped.items()):
            filename = f"{bname}_{grp}.obj"
            out_file = out_dir / filename

            verts_out: List[Tuple[float, float, float]] = []
            norms_out: List[Tuple[float, float, float]] = []
            uvs_out: List[Tuple[float, float]] = []
            faces_out: List[Tuple[Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int]]] = []

            min_l = Vector((1e9, 1e9, 1e9))
            max_l = Vector((-1e9, -1e9, -1e9))

            for obj in objs:
                eval_obj = obj.evaluated_get(deps)
                mesh = eval_obj.to_mesh()
                mesh.calc_loop_triangles()
                mesh.calc_normals_split()

                m_rel = inv_body @ eval_obj.matrix_world
                n_mat = m_rel.to_3x3().inverted_safe().transposed()
                uv_active = mesh.uv_layers.active.data if mesh.uv_layers.active else None
                v_base = len(verts_out)

                for v in mesh.vertices:
                    co = m_rel @ v.co
                    verts_out.append((co.x, co.y, co.z))
                    min_l.x = min(min_l.x, co.x)
                    min_l.y = min(min_l.y, co.y)
                    min_l.z = min(min_l.z, co.z)
                    max_l.x = max(max_l.x, co.x)
                    max_l.y = max(max_l.y, co.y)
                    max_l.z = max(max_l.z, co.z)

                for tri in mesh.loop_triangles:
                    tri_refs = []
                    for li in tri.loops:
                        loop = mesh.loops[li]
                        vi = v_base + loop.vertex_index + 1
                        n_vec = (n_mat @ loop.normal).normalized()
                        norms_out.append((n_vec.x, n_vec.y, n_vec.z))
                        ni = len(norms_out)
                        if uv_active is not None:
                            uv = uv_active[li].uv
                            uvs_out.append((uv.x, uv.y))
                        else:
                            uvs_out.append((0.0, 0.0))
                        ti = len(uvs_out)
                        tri_refs.append((vi, ti, ni))
                    faces_out.append((tri_refs[0], tri_refs[1], tri_refs[2]))

                eval_obj.to_mesh_clear()

            with out_file.open("w", encoding="utf-8") as fh:
                fh.write(f"# VTX JS - Nevaldi ({p.profile_id}) MuJoCo local-frame visual mesh\n")
                fh.write(f"# Body: {bname} | Material group: {grp} | Frame: local Z-up metres\n")
                fh.write(f"o {bname}_{grp}\n")
                for vx, vy, vz in verts_out:
                    fh.write(f"v {vx:.6f} {vy:.6f} {vz:.6f}\n")
                for tu, tv in uvs_out:
                    fh.write(f"vt {tu:.5f} {tv:.5f}\n")
                for nx, ny, nz in norms_out:
                    fh.write(f"vn {nx:.5f} {ny:.5f} {nz:.5f}\n")
                for (v0, t0, n0), (v1, t1, n1), (v2, t2, n2) in faces_out:
                    fh.write(f"f {v0}/{t0}/{n0} {v1}/{t1}/{n1} {v2}/{t2}/{n2}\n")

            exported_records.append(
                {
                    "file": str(out_file.relative_to(WORKTREE_ROOT)),
                    "mesh_name": f"mesh_{bname}_{grp}",
                    "mujoco_body": bname,
                    "material_group": grp,
                    "mujoco_class": mat_group_to_mjcf_class.get(grp, "vis_teal_carbon"),
                    "mujoco_material": mat_group_to_mjcf_mat.get(grp, "mat_teal_carbon"),
                    "vertices": len(verts_out),
                    "triangles": len(faces_out),
                    "local_bbox_min_m": [round(min_l.x, 5), round(min_l.y, 5), round(min_l.z, 5)],
                    "local_bbox_max_m": [round(max_l.x, 5), round(max_l.y, 5), round(max_l.z, 5)],
                    "sha256": sha256_file(out_file),
                }
            )

    return exported_records


def render_studio_views(
    collections: Dict[str, bpy.types.Collection],
    samples: int = 48,
    views_filter: Optional[List[str]] = None,
) -> List[Dict[str, object]]:
    IMAGES_DIR.mkdir(parents=True, exist_ok=True)
    scene = bpy.context.scene
    floor_obj = bpy.data.objects.get("Studio_Reflective_Floor")
    under_light = bpy.data.objects.get("LIGHT_Under_Fill")

    render_plan = [
        ("render_hero_34_front.png", "CAM_Hero_34_Front", 1600, 900, samples, False, True),
        ("render_profile_left.png", "CAM_Profile_Left", 1600, 900, samples, False, True),
        ("render_profile_right.png", "CAM_Profile_Right", 1600, 900, samples, False, True),
        ("render_rear_34.png", "CAM_Rear_34", 1280, 720, samples, False, True),
        ("render_top_plan.png", "CAM_Top_Plan", 1280, 720, max(32, samples - 8), False, True),
        ("render_front_ortho.png", "CAM_Front_Ortho", 1280, 720, max(32, samples - 8), False, True),
        ("render_underbody_ducts.png", "CAM_Underbody_Ducts", 1280, 720, max(36, samples - 8), False, False),
        ("render_physics_overlay.png", "CAM_Physics_Overlay", 1280, 720, max(36, samples - 8), True, True),
    ]

    results = []
    for fname, cam_name, rx, ry, spp, show_overlays, show_floor in render_plan:
        if views_filter and fname not in views_filter:
            continue
        cam = bpy.data.objects[cam_name]
        scene.camera = cam
        scene.render.resolution_x = rx
        scene.render.resolution_y = ry
        scene.render.resolution_percentage = 100
        scene.cycles.samples = spp

        collections["visual"].hide_render = False
        collections["rider"].hide_render = not show_overlays
        collections["colliders"].hide_render = not show_overlays
        collections["mass_sites"].hide_render = not show_overlays
        collections["studio"].hide_render = False
        if floor_obj is not None:
            floor_obj.hide_render = not show_floor
        if under_light is not None:
            under_light.hide_render = show_floor  # ONLY active when floor is hidden (underbody shot)!

        out_path = IMAGES_DIR / fname
        scene.render.filepath = str(out_path)
        t0 = time.time()
        bpy.ops.render.render(write_still=True)
        dt = time.time() - t0
        print(f"[RENDER] {fname} ({rx}x{ry} @ {spp}spp) completed in {dt:.1f}s")
        results.append(
            {
                "file": str(out_path.relative_to(WORKTREE_ROOT)),
                "camera": cam_name,
                "resolution": [rx, ry],
                "samples": spp,
                "overlays_enabled": show_overlays,
                "render_time_s": round(dt, 2),
                "sha256": sha256_file(out_path),
            }
        )

    collections["rider"].hide_render = True
    collections["colliders"].hide_render = True
    collections["mass_sites"].hide_render = True
    if floor_obj is not None:
        floor_obj.hide_render = False
    if under_light is not None:
        under_light.hide_render = True
    return results


def audit_hardpoints(p: VehicleProfile, bodies: Dict[str, bpy.types.Object], vis_metrics: Dict[str, object]) -> Dict[str, object]:
    bpy.context.view_layer.update()
    fw_pos = bodies["front_wheel"].matrix_world.translation
    rw_pos = bodies["rear_wheel"].matrix_world.translation
    fs_pos = bodies["front_steer"].matrix_world.translation
    fl_pos = bodies["front_fork_lower"].matrix_world.translation
    rs_pos = bodies["rear_swingarm"].matrix_world.translation

    bmin = vis_metrics["bbox_vtx_zup_min_m"]
    bmax = vis_metrics["bbox_vtx_zup_max_m"]
    ext = vis_metrics["extents_vtx_zup_m"]

    def mm_err(actual: Sequence[float], target: Sequence[float]) -> float:
        return round(math.sqrt(sum((a - t) ** 2 for a, t in zip(actual, target))) * 1000.0, 4)

    fw_target = [p.front_axle_x_m, 0.0, p.front_wheel_radius_m]
    rw_target = [p.rear_axle_x_m, 0.0, p.rear_wheel_radius_m]
    fs_target = [p.x_head, 0.0, p.z_head]

    fw_tyre = bpy.data.objects["vis_fw_tyre"]
    rw_tyre = bpy.data.objects["vis_rw_tyre"]
    fw_z_min = min((fw_tyre.matrix_world @ v.co).z for v in fw_tyre.data.vertices)
    rw_z_min = min((rw_tyre.matrix_world @ v.co).z for v in rw_tyre.data.vertices)
    fw_y_ext = max((fw_tyre.matrix_world @ v.co).y for v in fw_tyre.data.vertices) - min((fw_tyre.matrix_world @ v.co).y for v in fw_tyre.data.vertices)
    rw_y_ext = max((rw_tyre.matrix_world @ v.co).y for v in rw_tyre.data.vertices) - min((rw_tyre.matrix_world @ v.co).y for v in rw_tyre.data.vertices)

    belly = bpy.data.objects["vis_belly_pan_matte"]
    belly_z_min = min((belly.matrix_world @ v.co).z for v in belly.data.vertices)

    seat = bpy.data.objects["vis_saddle_alcantara"]
    seat_top_pts = [
        (seat.matrix_world @ v.co).z
        for v in seat.data.vertices
        if abs((seat.matrix_world @ v.co).x - p.x_seat_center) < 0.12 and abs((seat.matrix_world @ v.co).y) < 0.04
    ]
    seat_z_meas = max(seat_top_pts) if seat_top_pts else p.seat_height_m

    return {
        "front_axle_world_m": [round(fw_pos.x, 5), round(fw_pos.y, 5), round(fw_pos.z, 5)],
        "front_axle_error_mm": mm_err([fw_pos.x, fw_pos.y, fw_pos.z], fw_target),
        "rear_axle_world_m": [round(rw_pos.x, 5), round(rw_pos.y, 5), round(rw_pos.z, 5)],
        "rear_axle_error_mm": mm_err([rw_pos.x, rw_pos.y, rw_pos.z], rw_target),
        "front_steer_pivot_world_m": [round(fs_pos.x, 5), round(fs_pos.y, 5), round(fs_pos.z, 5)],
        "front_steer_pivot_error_mm": mm_err([fs_pos.x, fs_pos.y, fs_pos.z], fs_target),
        "front_fork_lower_world_m": [round(fl_pos.x, 5), round(fl_pos.y, 5), round(fl_pos.z, 5)],
        "rear_swingarm_world_m": [round(rs_pos.x, 5), round(rs_pos.y, 5), round(rs_pos.z, 5)],
        "wheelbase_measured_m": round(fw_pos.x - rw_pos.x, 5),
        "wheelbase_error_mm": round(abs((fw_pos.x - rw_pos.x) - p.wheelbase_m) * 1000.0, 4),
        "front_tyre_bottom_z_m": round(fw_z_min, 5),
        "rear_tyre_bottom_z_m": round(rw_z_min, 5),
        "front_tyre_width_measured_m": round(fw_y_ext, 5),
        "rear_tyre_width_measured_m": round(rw_y_ext, 5),
        "belly_clearance_measured_m": round(belly_z_min, 5),
        "belly_clearance_error_mm": round(abs(belly_z_min - p.belly_clearance_m) * 1000.0, 3),
        "seat_height_measured_m": round(seat_z_meas, 5),
        "seat_height_error_mm": round(abs(seat_z_meas - p.seat_height_m) * 1000.0, 3),
        "overall_length_measured_m": ext[0],
        "overall_length_error_mm": round(abs(ext[0] - p.length_m) * 1000.0, 3),
        "nose_x_measured_m": bmax[0],
        "tail_x_measured_m": bmin[0],
        "overall_width_measured_m": ext[1],
        "overall_width_delta_mm": round((ext[1] - p.width_m) * 1000.0, 3),
        "overall_height_measured_m": ext[2],
        "overall_height_delta_mm": round((ext[2] - p.height_m) * 1000.0, 3),
    }


def collect_node_hierarchy(root_obj: bpy.types.Object) -> Dict[str, object]:
    def rec(obj: bpy.types.Object) -> Dict[str, object]:
        extras = {k: (list(v) if hasattr(v, "to_list") else v) for k, v in obj.items() if not k.startswith("_")}
        node = {
            "name": obj.name,
            "type": obj.type,
            "local_pos_vtx_m": [round(obj.location.x, 5), round(obj.location.y, 5), round(obj.location.z, 5)],
            "world_pos_vtx_m": [round(c, 5) for c in obj.matrix_world.translation],
            "extras": extras,
        }
        children = [rec(c) for c in obj.children if c.type == "EMPTY"]
        mesh_children = [c.name for c in obj.children if c.type == "MESH"]
        if mesh_children:
            node["mesh_children"] = sorted(mesh_children)
        if children:
            node["kinematic_children"] = children
        return node

    return rec(root_obj)


def collect_material_table() -> List[Dict[str, object]]:
    rows = []
    for m in sorted(bpy.data.materials, key=lambda x: x.name):
        if not m.name.startswith("MAT_Nevaldi_"):
            continue
        bsdf = m.node_tree.nodes.get("Principled BSDF") if m.use_nodes else None
        row = {
            "name": m.name,
            "blend_method": getattr(m, "blend_method", "OPAQUE"),
            "textures": sorted({n.image.name for n in m.node_tree.nodes if n.type == "TEX_IMAGE" and n.image}) if m.use_nodes else [],
        }
        if bsdf is not None:
            row["metallic"] = round(float(bsdf.inputs["Metallic"].default_value), 3)
            row["roughness"] = round(float(bsdf.inputs["Roughness"].default_value), 3)
            row["alpha"] = round(float(bsdf.inputs["Alpha"].default_value), 3)
            row["emission_strength"] = round(float(bsdf.inputs["Emission Strength"].default_value), 3)
            ec = bsdf.inputs["Emission Color"].default_value
            row["emission_color_rgb"] = [round(float(ec[0]), 3), round(float(ec[1]), 3), round(float(ec[2]), 3)]
        rows.append(row)
    return rows


def build_profile_deliverables(
    profile_id: str,
    do_renders: bool = True,
    samples: int = 48,
    views_filter: Optional[List[str]] = None,
) -> Dict[str, object]:
    p = PROFILES[profile_id]
    print(f"\n================ BUILDING PROFILE: {profile_id} ================")
    collections, bodies, chassis_meta = build_vehicle_scene(p)

    bpy.ops.file.pack_all()

    vis_metrics = compute_collection_metrics(collections["visual"])
    hardpoints = audit_hardpoints(p, bodies, vis_metrics)
    hierarchy = collect_node_hierarchy(bodies["VTX_NEVALDI_ROOT"])
    mat_table = collect_material_table()

    blend_name = "nevaldi-nv001-master.blend" if profile_id == "nv001" else "nevaldi-drawing-r01-master.blend"
    blend_path = DERIVED_DIR / blend_name
    blend_path.parent.mkdir(parents=True, exist_ok=True)
    collections["rider"].hide_render = True
    collections["colliders"].hide_render = True
    collections["mass_sites"].hide_render = True
    bpy.ops.wm.save_as_mainfile(filepath=str(blend_path))
    print(f"[SAVED] {blend_path} ({blend_path.stat().st_size / 1024:.1f} KiB)")

    vis_glb_path = (PUBLIC_ASSETS_DIR / "nevaldi-nv001-visual.glb") if profile_id == "nv001" else (DERIVED_DIR / "nevaldi-drawing-r01-visual.glb")
    export_glb_collections(vis_glb_path, [collections["visual"]])
    print(f"[EXPORTED] {vis_glb_path} ({vis_glb_path.stat().st_size / 1024:.1f} KiB)")

    glb_outputs: Dict[str, object] = {
        "visual_glb": {
            "file": str(vis_glb_path.relative_to(WORKTREE_ROOT)),
            "bytes": vis_glb_path.stat().st_size,
            "sha256": sha256_file(vis_glb_path),
        }
    }

    if profile_id == "nv001":
        phys_glb_path = DERIVED_DIR / "nevaldi-nv001-inspection-physics.glb"
        export_glb_collections(
            phys_glb_path,
            [collections["visual"], collections["rider"], collections["colliders"], collections["mass_sites"]],
        )
        print(f"[EXPORTED] {phys_glb_path} ({phys_glb_path.stat().st_size / 1024:.1f} KiB)")
        glb_outputs["inspection_physics_glb"] = {
            "file": str(phys_glb_path.relative_to(WORKTREE_ROOT)),
            "bytes": phys_glb_path.stat().st_size,
            "sha256": sha256_file(phys_glb_path),
        }

    mujoco_objs = export_mujoco_per_body_objs(p, bodies, collections["visual"])
    print(f"[EXPORTED] {len(mujoco_objs)} per-body MuJoCo visual .obj meshes for {profile_id}")

    renders = []
    if do_renders and profile_id == "nv001":
        renders = render_studio_views(collections, samples=samples, views_filter=views_filter)

    return {
        "profile_id": profile_id,
        "document_ref": p.document_ref,
        "livery": "Distinct Deep Petrol-Teal Carbon + Brushed Slate-Teal Titanium + Electric-Teal & Burnt-Orange Emissive Glows",
        "blend_master": {
            "file": str(blend_path.relative_to(WORKTREE_ROOT)),
            "bytes": blend_path.stat().st_size,
            "sha256": sha256_file(blend_path),
            "packed_textures": True,
            "collections": [
                "01_Visual_Vehicle",
                "02_Reference_Rider",
                "03_Physics_Colliders",
                "04_Mass_Packaging_And_Sites",
                "05_Studio_Lighting_And_Cameras",
            ],
        },
        "glbs": glb_outputs,
        "visual_metrics": vis_metrics,
        "hardpoint_audit": hardpoints,
        "kinematic_hierarchy": hierarchy,
        "lift_ducts": chassis_meta["lift_ducts"],
        "materials": mat_table,
        "mujoco_visual_meshes": mujoco_objs,
        "renders": renders,
    }


def main() -> None:
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []

    parser = argparse.ArgumentParser(description="Build VTX JS - Nevaldi Blender, GLB, MuJoCo OBJ, and Cycles renders.")
    parser.add_argument("--profile", choices=["nv001", "drawing_r01", "all"], default="all")
    parser.add_argument("--skip-renders", action="store_true")
    parser.add_argument("--samples", type=int, default=48)
    parser.add_argument("--views", nargs="*", default=None, help="Optional subset of render filenames to render.")
    args = parser.parse_args(argv)

    target_profiles = ["nv001", "drawing_r01"] if args.profile == "all" else [args.profile]
    manifest_path = DERIVED_DIR / "asset_build_manifest.json"
    existing_manifest = {}
    if manifest_path.exists():
        try:
            existing_manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        except Exception:
            existing_manifest = {}

    profiles_out = existing_manifest.get("profiles", {})
    for pid in target_profiles:
        prev = profiles_out.get(pid, {})
        res = build_profile_deliverables(pid, do_renders=not args.skip_renders, samples=args.samples, views_filter=args.views)
        if args.skip_renders and prev.get("renders"):
            res["renders"] = prev["renders"]
        profiles_out[pid] = res

    textures_info = []
    for tf in sorted(TEX_DIR.glob("*.png")):
        textures_info.append(
            {
                "file": str(tf.relative_to(WORKTREE_ROOT)),
                "bytes": tf.stat().st_size,
                "sha256": sha256_file(tf),
            }
        )

    manifest = {
        "schema": "vtx.nevaldi.asset_build_manifest.v1",
        "livery_palette": {
            "primary_shell": "Deep Metallic Petrol-Teal 2x2 Twill Carbon (#0B4B58 - #1E8294)",
            "secondary_structure": "Darker Stealth-Teal Matte Carbon (#05222A - #0E4250)",
            "metal_trim": "Brushed Slate-Teal Ti-6Al-4V Gunmetal (#3D5C66 - #78A6B2)",
            "emissive_teal": "Electric Teal LED (#00E5CC, strength 4.8)",
            "emissive_burnt_orange": "Vivid Burnt-Orange Glow (#FF5A14, strength 6.2)",
        },
        "blender_version": ".".join(str(x) for x in bpy.app.version),
        "coordinate_convention": {
            "blend_and_mujoco_obj": "+X forward, +Y left (port), +Z up, road Z=0, units=m (SI)",
            "gltf_glb": "glTF 2.0 Y-up via export_yup=True: (x, y, z)_VTX -> (x, z, -y)_glTF, road Y_glTF=0",
        },
        "textures": textures_info,
        "profiles": profiles_out,
    }
    manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"\n[MANIFEST] Written {manifest_path}")


if __name__ == "__main__":
    main()
