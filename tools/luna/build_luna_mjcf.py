"""Compile VTX JS - Luna MJCF model from spec JSON and procedural mesh manifest.

Pure native MuJoCo physics (ZERO scripted forces):
- <compiler angle="radian" coordinate="local" inertiafromgeom="false"/>
- <option timestep="0.0025" integrator="implicitfast" solver="Newton" density="1.225" viscosity="1.8e-5"/>
- Visual .obj meshes in group="0" (contype="0" conaffinity="0" fluidshape="none" mass="0")
- Calibrated aerodynamic ellipsoids + contact wheels + oleo suspension in group="3"
- Multi-segment radial blade-element geoms (3 ellipsoid segments per propeller blade)
"""
from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any
import xml.etree.ElementTree as ET

REPO_ROOT = Path(__file__).resolve().parents[2]
SPEC_PATH = REPO_ROOT / "specs" / "vtx_js_luna_spec.json"
MANIFEST_PATH = REPO_ROOT / "assets" / "luna" / "meshes" / "manifest.json"
OUT_XML_PATH = REPO_ROOT / "models" / "vtx_js_luna.xml"


def _fmt(vals: list[float] | tuple[float, ...]) -> str:
    return " ".join(f"{v:.6g}" for v in vals)


def _add_mesh_asset(asset_el: ET.Element, name: str, rel_file: str) -> None:
    ET.SubElement(asset_el, "mesh", name=name, file=rel_file, inertia="shell")


def _add_visual_mesh(
    parent: ET.Element,
    name: str,
    mesh_name: str,
    material: str,
    pos: tuple[float, float, float] = (0.0, 0.0, 0.0),
    euler: tuple[float, float, float] = (0.0, 0.0, 0.0),
) -> None:
    ET.SubElement(
        parent,
        "geom",
        name=name,
        type="mesh",
        mesh=mesh_name,
        material=material,
        pos=_fmt(pos),
        euler=_fmt(euler),
        group="0",
        contype="0",
        conaffinity="0",
        fluidshape="none",
        mass="0",
    )


def _opt_out_inertia_fluid(
    parent: ET.Element,
    name: str,
    size: tuple[float, float, float] = (0.002, 0.002, 0.002),
    fluidcoef: tuple[float, float, float, float, float] = (0.0, 0.0, 0.0, 0.0, 0.0),
) -> None:
    ET.SubElement(
        parent,
        "geom",
        name=name,
        type="ellipsoid",
        size=_fmt(size),
        fluidshape="ellipsoid",
        fluidcoef=_fmt(fluidcoef),
        group="3",
        contype="0",
        conaffinity="0",
        mass="0",
    )


def build_mjcf(
    spec_path: Path = SPEC_PATH,
    manifest_path: Path = MANIFEST_PATH,
    out_path: Path = OUT_XML_PATH,
    overrides: dict[str, Any] | None = None,
) -> Path:
    overrides = overrides or {}
    spec = json.loads(spec_path.read_text(encoding="utf-8")) if spec_path.exists() else {}
    manifest = json.loads(manifest_path.read_text(encoding="utf-8")) if manifest_path.exists() else {"meshes": {}}

    # Calibrated defaults (can be overridden by spec or calibration loop)
    mass_kg = float(overrides.get("mass_kg", spec.get("mass_kg", 940.0)))
    cg = tuple(overrides.get("cg_m", spec.get("cg_m", [0.04, 0.0, -0.04])))
    inertia = tuple(overrides.get("diaginertia", spec.get("diaginertia", [1220.0, 1480.0, 2320.0])))

    wing_inc_rad = float(overrides.get("wing_incidence_rad", math.radians(2.5)))
    wing_dih_rad = float(overrides.get("wing_dihedral_rad", math.radians(3.0)))
    hstab_inc_rad = float(overrides.get("hstab_incidence_rad", math.radians(-3.0)))

    wing_fluid = overrides.get("wing_fluidcoef", [0.022, 0.002, 0.55, 1.50, 0.0])
    tail_fluid = overrides.get("tail_fluidcoef", [0.020, 0.002, 0.48, 1.50, 0.0])
    ctrl_fluid = overrides.get("ctrl_fluidcoef", [0.024, 0.002, 0.30, 1.45, 0.0])
    elev_fluid = overrides.get("elev_fluidcoef", [0.022, 0.002, 0.25, 1.95, 0.0])
    fuse_fluid = overrides.get("fuse_fluidcoef", [0.040, 0.005, 0.35, 0.04, 0.0])
    prop_kutta = float(overrides.get("prop_kutta", 1.55))
    prop_pitch_scale = float(overrides.get("prop_pitch_scale", 0.85))

    oleo_k = float(overrides.get("oleo_stiffness", 36000.0))
    oleo_c = float(overrides.get("oleo_damping", 4600.0))

    root = ET.Element("mujoco", model="vtx_js_luna")
    ET.SubElement(
        root,
        "compiler",
        angle="radian",
        coordinate="local",
        inertiafromgeom="auto",
        meshdir="../assets/luna/meshes",
    )
    ET.SubElement(
        root,
        "option",
        timestep="0.0025",
        gravity="0 0 -9.81",
        density="1.225",
        viscosity="1.8e-5",
        wind="0 0 0",
        integrator="implicitfast",
        solver="Newton",
        iterations="50",
        tolerance="1e-8",
    )
    ET.SubElement(root, "statistic", extent="12.0", center="0 0 1.2")
    visual = ET.SubElement(root, "visual")
    ET.SubElement(visual, "global", offwidth="1920", offheight="1080")
    ET.SubElement(visual, "quality", shadowsize="8192", offsamples="8")
    ET.SubElement(visual, "map", znear="0.01", zfar="400", fogstart="120", fogend="340")
    ET.SubElement(visual, "rgba", haze="0.52 0.70 0.88 1")
    ET.SubElement(visual, "headlight", ambient="0.28 0.31 0.36", diffuse="0.42 0.44 0.48", specular="0.18 0.18 0.20")

    # Defaults
    default = ET.SubElement(root, "default")
    ET.SubElement(default, "joint", damping="0.35", armature="0.01")
    ET.SubElement(default, "geom", condim="3", friction="0.85 0.005 0.0001", contype="1", conaffinity="1")

    aero_def = ET.SubElement(default, "default", **{"class": "aero_surface"})
    ET.SubElement(
        aero_def,
        "geom",
        type="ellipsoid",
        fluidshape="ellipsoid",
        fluidcoef=_fmt(wing_fluid),
        group="3",
        contype="0",
        conaffinity="0",
        mass="0.05",
    )

    ctrl_def = ET.SubElement(default, "default", **{"class": "control_surface"})
    ET.SubElement(ctrl_def, "joint", type="hinge", limited="true", damping="0.18", stiffness="0.0")
    ET.SubElement(
        ctrl_def,
        "geom",
        type="ellipsoid",
        fluidshape="ellipsoid",
        fluidcoef=_fmt(ctrl_fluid),
        group="3",
        contype="0",
        conaffinity="0",
        mass="0.05",
    )

    wheel_def = ET.SubElement(default, "default", **{"class": "wheel"})
    ET.SubElement(wheel_def, "joint", type="hinge", axis="0 1 0", damping="0.04", armature="0.005")
    ET.SubElement(
        wheel_def,
        "geom",
        type="cylinder",
        fromto="0 -0.065 0 0 0.065 0",
        friction="0.9 0.005 0.0001",
        rgba="0.12 0.12 0.14 1",
        group="3",
        mass="0.05",
    )

    # Assets
    asset = ET.SubElement(root, "asset")
    ET.SubElement(
        asset,
        "texture",
        name="sky_tex",
        type="skybox",
        builtin="gradient",
        rgb1="0.05 0.13 0.32",
        rgb2="0.60 0.72 0.85",
        width="512",
        height="512",
    )
    ET.SubElement(asset, "texture", name="turf_tex", type="2d", file="../assets/luna/textures/vtx_airfield_turf.png")
    ET.SubElement(asset, "material", name="runway_mat", texture="turf_tex", texrepeat="60 60", reflectance="0.04")
    ET.SubElement(asset, "texture", name="asphalt_tex", type="2d", file="../assets/luna/textures/vtx_asphalt_runway.png")
    ET.SubElement(asset, "material", name="asphalt_mat", texture="asphalt_tex", texrepeat="24 2", reflectance="0.12", specular="0.45", shininess="0.55")
    ET.SubElement(asset, "texture", name="carbon_tex", type="2d", file="../assets/luna/textures/vtx_carbon_weave.png")
    ET.SubElement(asset, "material", name="vtx_obsidian", texture="carbon_tex", texrepeat="3 3", rgba="0.95 1.0 1.0 1", reflectance="0.16", specular="0.92", shininess="0.94")
    ET.SubElement(asset, "material", name="vtx_petrol_carbon", texture="carbon_tex", texrepeat="4 4", rgba="1 1 1 1", reflectance="0.18", specular="0.94", shininess="0.95")
    ET.SubElement(asset, "material", name="vtx_slate", rgba="0.16 0.24 0.32 1", specular="0.72", shininess="0.84")
    ET.SubElement(asset, "texture", name="titanium_tex", type="2d", file="../assets/luna/textures/vtx_titanium_skin.png")
    ET.SubElement(asset, "material", name="vtx_titanium", texture="titanium_tex", texrepeat="2 2", reflectance="0.16", specular="0.82", shininess="0.88")
    ET.SubElement(asset, "texture", name="luna_fuse_tex", type="2d", file="../assets/luna/textures/vtx_luna_fuselage.png")
    ET.SubElement(asset, "material", name="vtx_luna_fuselage", texture="luna_fuse_tex", reflectance="0.18", specular="0.92", shininess="0.94")
    ET.SubElement(asset, "texture", name="luna_wing_l_tex", type="2d", file="../assets/luna/textures/vtx_luna_wing_l.png")
    ET.SubElement(asset, "material", name="vtx_luna_wing_l", texture="luna_wing_l_tex", reflectance="0.14", specular="0.78", shininess="0.86")
    ET.SubElement(asset, "texture", name="luna_wing_r_tex", type="2d", file="../assets/luna/textures/vtx_luna_wing_r.png")
    ET.SubElement(asset, "material", name="vtx_luna_wing_r", texture="luna_wing_r_tex", reflectance="0.14", specular="0.78", shininess="0.86")
    ET.SubElement(asset, "texture", name="luna_hstab_tex", type="2d", file="../assets/luna/textures/vtx_luna_hstab.png")
    ET.SubElement(asset, "material", name="vtx_luna_hstab", texture="luna_hstab_tex", reflectance="0.14", specular="0.78", shininess="0.86")
    ET.SubElement(asset, "texture", name="luna_vstab_tex", type="2d", file="../assets/luna/textures/vtx_luna_vstab.png")
    ET.SubElement(asset, "material", name="vtx_luna_vstab", texture="luna_vstab_tex", reflectance="0.16", specular="0.90", shininess="0.92")
    ET.SubElement(asset, "texture", name="ctrl_amber_tex", type="2d", file="../assets/luna/textures/vtx_control_amber.png")
    ET.SubElement(asset, "material", name="vtx_ctrl_amber", texture="ctrl_amber_tex", specular="0.88", shininess="0.92", emission="0.10")
    ET.SubElement(asset, "texture", name="ctrl_carbon_tex", type="2d", file="../assets/luna/textures/vtx_control_carbon.png")
    ET.SubElement(asset, "material", name="vtx_ctrl_carbon", texture="ctrl_carbon_tex", specular="0.86", shininess="0.90")
    ET.SubElement(asset, "texture", name="tower_tex", type="2d", file="../assets/luna/textures/vtx_tower_facade.png")
    ET.SubElement(asset, "material", name="tower_mat", texture="tower_tex", texrepeat="2 6", specular="0.85", shininess="0.90", emission="0.22")
    ET.SubElement(asset, "material", name="vtx_gold", rgba="0.95 0.56 0.10 1", specular="0.88", shininess="0.92", emission="0.18")
    ET.SubElement(asset, "material", name="vtx_gold_glow", rgba="1.0 0.60 0.10 1", specular="0.92", shininess="0.95", emission="0.78")
    ET.SubElement(asset, "material", name="vtx_amber_led", rgba="1.0 0.54 0.08 1", specular="0.95", shininess="0.96", emission="0.94")
    ET.SubElement(asset, "material", name="vtx_cyan", rgba="0.18 0.94 0.92 1", specular="0.90", shininess="0.94", emission="0.60")
    ET.SubElement(asset, "material", name="vtx_cyan_led", rgba="0.14 0.98 0.96 1", specular="0.95", shininess="0.96", emission="0.94")
    ET.SubElement(asset, "material", name="vtx_lime", rgba="0.83 0.96 0.42 1", specular="0.55", shininess="0.75", emission="0.28")
    ET.SubElement(asset, "material", name="vtx_crimson", rgba="0.88 0.14 0.16 1", specular="0.75", shininess="0.88")
    ET.SubElement(asset, "material", name="silver_white", rgba="0.80 0.84 0.89 1", specular="0.65", shininess="0.80")
    ET.SubElement(asset, "material", name="crimson_red", rgba="0.88 0.14 0.16 1", specular="0.75", shininess="0.88")
    ET.SubElement(asset, "material", name="amber_orange", rgba="0.96 0.56 0.08 1", specular="0.78", shininess="0.86")
    ET.SubElement(asset, "material", name="matte_black", rgba="0.08 0.10 0.13 1", specular="0.38", shininess="0.48")
    ET.SubElement(asset, "material", name="canopy_glass", rgba="0.06 0.18 0.28 0.24", specular="0.96", shininess="0.96")
    ET.SubElement(asset, "material", name="dark_metal", rgba="0.26 0.32 0.38 1", specular="0.84", shininess="0.90")
    ET.SubElement(asset, "material", name="prop_blade_mat", texture="carbon_tex", texrepeat="2 2", rgba="0.55 0.65 0.72 1", specular="0.82", shininess="0.88")

    for disp_name, tex_file in (
        ("unified_avionics", "../assets/luna/textures/vtx_unified_avionics.png"),
        ("pfd_disp", "../assets/luna/textures/vtx_pfd_display.png"),
        ("mfd_disp", "../assets/luna/textures/vtx_mfd_display.png"),
        ("center_disp", "../assets/luna/textures/vtx_center_stack.png"),
    ):
        ET.SubElement(asset, "texture", name=f"{disp_name}_tex", type="2d", file=tex_file)
        ET.SubElement(asset, "material", name=f"{disp_name}_mat", texture=f"{disp_name}_tex", emission="0.72", specular="0.15", shininess="0.25")

    meshes_raw = manifest.get("meshes", [])
    if isinstance(meshes_raw, list):
        meshes_info = {Path(m["file"]).stem: m for m in meshes_raw}
    else:
        meshes_info = meshes_raw
    for m_name, m_meta in meshes_info.items():
        rel_file = m_meta.get("file", f"{m_name}.obj")
        _add_mesh_asset(asset, m_name, rel_file)

    # Worldbody
    worldbody = ET.SubElement(root, "worldbody")
    ET.SubElement(
        worldbody,
        "light",
        pos="140 -190 105",
        dir="-0.45 0.60 -0.42",
        directional="true",
        diffuse="0.96 0.86 0.72",
        specular="0.68 0.60 0.48",
    )
    ET.SubElement(
        worldbody,
        "light",
        pos="-100 130 80",
        dir="0.45 -0.52 -0.48",
        directional="true",
        diffuse="0.34 0.56 0.78",
        specular="0.26 0.36 0.44",
    )
    ET.SubElement(
        worldbody,
        "light",
        pos="0 0 -45",
        dir="0 0 1",
        directional="true",
        diffuse="0.18 0.24 0.30",
        specular="0.10 0.14 0.18",
    )
    ET.SubElement(
        worldbody,
        "geom",
        name="ground",
        type="plane",
        size="4000 4000 0.1",
        material="runway_mat",
        condim="3",
        friction="0.85 0.005 0.0001",
    )

    # Visual Airfield Reference Scenery (contype="0" conaffinity="0" fluidshape="none" mass="0")
    ET.SubElement(worldbody, "geom", name="runway_asphalt", type="box", pos="600 0 0.01", size="800 18 0.01", material="asphalt_mat", contype="0", conaffinity="0", fluidshape="none", mass="0")
    ET.SubElement(worldbody, "geom", name="taxiway", type="box", pos="350 -36 0.01", size="500 7 0.01", material="asphalt_mat", contype="0", conaffinity="0", fluidshape="none", mass="0")
    for lx in range(-180, 1400, 80):
        for ly in (-18.5, 18.5):
            ET.SubElement(worldbody, "geom", name=f"rwy_edge_{lx}_{int(ly)}", type="sphere", pos=f"{lx} {ly} 0.20", size="0.22", material="vtx_gold_glow", contype="0", conaffinity="0", fluidshape="none", mass="0")
    for ly in range(-16, 17, 4):
        ET.SubElement(worldbody, "geom", name=f"rwy_green_{ly}", type="sphere", pos=f"-192 {ly} 0.22", size="0.24", material="vtx_cyan", contype="0", conaffinity="0", fluidshape="none", mass="0")
    # 4-light PAPI approach indicator beside touchdown zone
    for pi, (py, pmat) in enumerate([(-23.0, "vtx_titanium"), (-25.5, "vtx_titanium"), (-28.0, "vtx_crimson"), (-30.5, "vtx_crimson")]):
        ET.SubElement(worldbody, "geom", name=f"papi_{pi}", type="sphere", pos=f"-80 {py} 0.45", size="0.32", material=pmat, contype="0", conaffinity="0", fluidshape="none", mass="0")
    # Shimmering Meridian River Waterway
    ET.SubElement(worldbody, "geom", name="meridian_river", type="box", pos="950 115 0.008", size="1600 38 0.008", rgba="0.10 0.26 0.44 1", contype="0", conaffinity="0", fluidshape="none", mass="0")
    # VTX Meridian Architectural Skyline — multi-tiered glass spires with glowing vertical Gold & Cyan edge ribs
    tower_specs = [
        (380, 210, 115, 16, "vtx_gold_glow"), (465, 250, 165, 15, "vtx_cyan"),
        (540, 195, 92, 17, "vtx_gold_glow"),  (620, 240, 195, 16, "vtx_gold_glow"),
        (710, 200, 130, 15, "vtx_cyan"),      (800, 260, 225, 18, "vtx_gold_glow"),
        (900, 205, 145, 16, "vtx_cyan"),      (995, 245, 178, 17, "vtx_gold_glow"),
        (1100, 215, 120, 15, "vtx_cyan"),     (1220, 260, 210, 18, "vtx_gold_glow"),
        (1350, 220, 140, 16, "vtx_cyan"),
        (410, -210, 105, 15, "vtx_cyan"),     (500, -250, 175, 16, "vtx_gold_glow"),
        (590, -195, 128, 15, "vtx_cyan"),     (685, -245, 205, 17, "vtx_gold_glow"),
        (780, -205, 140, 15, "vtx_cyan"),     (880, -255, 185, 16, "vtx_gold_glow"),
        (985, -215, 112, 15, "vtx_cyan"),     (1090, -250, 160, 16, "vtx_gold_glow"),
        (1210, -220, 135, 15, "vtx_cyan"),    (1330, -255, 190, 17, "vtx_gold_glow"),
    ]
    for bi, (bx, by, bh, bw, rib_mat) in enumerate(tower_specs):
        # Lower podium / main shaft
        h1 = bh * 0.68
        h2 = bh * 0.32
        ET.SubElement(worldbody, "geom", name=f"sky_t1_{bi}", type="box", pos=f"{bx} {by} {h1/2:.1f}", size=f"{bw} {bw} {h1/2:.1f}", material="tower_mat", contype="0", conaffinity="0", fluidshape="none", mass="0")
        # Stepped sleek upper tier
        bw2 = bw * 0.72
        ET.SubElement(worldbody, "geom", name=f"sky_t2_{bi}", type="box", pos=f"{bx} {by} {h1 + h2/2:.1f}", size=f"{bw2:.1f} {bw2:.1f} {h2/2:.1f}", material="tower_mat", contype="0", conaffinity="0", fluidshape="none", mass="0")
        # Glowing horizontal setback & crown rings
        ET.SubElement(worldbody, "geom", name=f"sky_band_{bi}", type="box", pos=f"{bx} {by} {h1:.1f}", size=f"{bw+0.6:.1f} {bw+0.6:.1f} 0.75", material=rib_mat, contype="0", conaffinity="0", fluidshape="none", mass="0")
        ET.SubElement(worldbody, "geom", name=f"sky_crown_{bi}", type="box", pos=f"{bx} {by} {bh + 0.6:.1f}", size=f"{bw2+0.5:.1f} {bw2+0.5:.1f} 0.85", material=rib_mat, contype="0", conaffinity="0", fluidshape="none", mass="0")
        # Glowing vertical architectural corner light ribs facing the airfield
        face_y = by - bw if by > 0 else by + bw
        for sx in (-bw, bw):
            ET.SubElement(worldbody, "geom", name=f"sky_rib_{bi}_{int(sx)}", type="box", pos=f"{bx + sx:.1f} {face_y:.1f} {h1/2:.1f}", size=f"0.65 0.65 {h1/2:.1f}", material=rib_mat, contype="0", conaffinity="0", fluidshape="none", mass="0")
        # Rooftop tapered spire on tallest landmark towers
        if bh >= 165:
            ET.SubElement(worldbody, "geom", name=f"sky_spire_{bi}", type="capsule", fromto=f"{bx} {by} {bh + 1.0:.1f} {bx} {by} {bh + 28.0:.1f}", size="0.85", material=rib_mat, contype="0", conaffinity="0", fluidshape="none", mass="0")
    for idx in range(0, 24):
        ET.SubElement(worldbody, "geom", name=f"rwy_cl_{idx}", type="box", pos=f"{-150 + idx * 55} 0 0.022", size="12 0.35 0.005", rgba="0.92 0.92 0.90 1", contype="0", conaffinity="0", fluidshape="none", mass="0")
    # Threshold 09 bars
    for y_off in (-12, -8, -4, 4, 8, 12):
        ET.SubElement(worldbody, "geom", name=f"rwy_thresh_{y_off}", type="box", pos=f"-180 {y_off} 0.022", size="14 0.9 0.005", rgba="0.95 0.95 0.95 1", contype="0", conaffinity="0", fluidshape="none", mass="0")
    # Hangar & Control Tower (VTX Meridian airfield landmarks)
    ET.SubElement(worldbody, "geom", name="hangar_main", type="box", pos="120 -75 7", size="22 16 7", material="vtx_slate", contype="0", conaffinity="0", fluidshape="none", mass="0")
    ET.SubElement(worldbody, "geom", name="hangar_accent", type="box", pos="120 -58.8 12.2", size="22 0.4 0.8", material="vtx_gold_glow", contype="0", conaffinity="0", fluidshape="none", mass="0")
    ET.SubElement(worldbody, "geom", name="tower_shaft", type="box", pos="190 -75 11", size="4 4 11", material="vtx_slate", contype="0", conaffinity="0", fluidshape="none", mass="0")
    ET.SubElement(worldbody, "geom", name="tower_cab", type="box", pos="190 -75 23.5", size="5.8 5.8 2.2", material="vtx_cyan", contype="0", conaffinity="0", fluidshape="none", mass="0")
    ET.SubElement(worldbody, "geom", name="tower_beacon", type="sphere", pos="190 -75 27.5", size="0.85", material="vtx_crimson", contype="0", conaffinity="0", fluidshape="none", mass="0")
    # Distant horizon hills (buried centers so they look like rolling hills)
    for h_i, (hx, hy, hz, hs) in enumerate([(1800, 750, -24, "520 360 72"), (2100, -780, -24, "540 360 75"), (-1200, 800, -24, "480 320 65")]):
        ET.SubElement(worldbody, "geom", name=f"hill_{h_i}", type="ellipsoid", pos=f"{hx} {hy} {hz}", size=hs, rgba="0.20 0.34 0.24 1", contype="0", conaffinity="0", fluidshape="none", mass="0")

    airframe = ET.SubElement(worldbody, "body", name="luna_airframe", pos="0 0 1.22")
    ET.SubElement(airframe, "freejoint", name="root")
    ET.SubElement(airframe, "inertial", pos=_fmt(cg), mass=f"{mass_kg:.4f}", diaginertia=_fmt(inertia))

    # Physics fuselage ellipsoid (group 3)
    ET.SubElement(
        airframe,
        "geom",
        name="fuse_aero",
        type="ellipsoid",
        pos="-0.75 0 0.05",
        size="3.10 0.62 0.66",
        fluidshape="ellipsoid",
        fluidcoef=_fmt(fuse_fluid),
        group="3",
        contype="0",
        conaffinity="0",
        mass="0",
    )

    # Interior Cockpit Dome Light (illuminates glass panel, yokes, throttle quadrant, seats)
    ET.SubElement(
        airframe,
        "light",
        name="cockpit_dome_light",
        pos="0.52 0.28 0.42",
        dir="0.62 -0.30 -0.52",
        directional="false",
        diffuse="0.92 0.95 1.0",
        specular="0.72 0.76 0.82",
        cutoff="80",
    )
    ET.SubElement(
        airframe,
        "light",
        name="cockpit_accent_light",
        pos="0.60 -0.32 0.26",
        dir="0.60 0.35 -0.35",
        directional="false",
        diffuse="0.45 0.62 0.72",
        specular="0.55 0.65 0.75",
        cutoff="75",
    )

    # Named Cameras inside luna_airframe (wide panoramic windshield sightline + lower, compact 3D recessed avionics)
    ET.SubElement(airframe, "camera", name="cockpit_pilot", pos="0.22 0.05 0.37", xyaxes="0 -1 0 0.14 0 0.990", fovy="68")
    ET.SubElement(airframe, "camera", name="cockpit_avionics", pos="0.46 0.02 0.15", xyaxes="0 -1 0 0.10 0 0.995", fovy="58")
    ET.SubElement(airframe, "camera", name="belly_cam", pos="-0.3 0 -0.62", xyaxes="0 -1 0 1 0 0", fovy="75")

    # Visual fuselage, VTX JS-Series Petrol-Carbon / Electric-Cyan / Solar-Amber livery & 3D cabin meshes (group 0)
    for m_name, mat in (
        ("fuselage_body", "vtx_luna_fuselage"),
        ("cowling_main", "vtx_petrol_carbon"),
        ("cowling_antiglare", "matte_black"),
        ("cowling_intake", "dark_metal"),
        ("cowling_amber_leds", "vtx_amber_led"),
        ("vtx_nose_chevron", "vtx_amber_led"),
        ("windshield_glass", "canopy_glass"),
        ("canopy_frame", "vtx_titanium"),
        ("exhaust_pipes", "dark_metal"),
        ("pitot_tube", "dark_metal"),
        ("vhf_antenna", "vtx_petrol_carbon"),
        ("wing_root_fairing", "vtx_petrol_carbon"),
        ("fuselage_stripe_l", "vtx_cyan_led"),
        ("fuselage_stripe_r", "vtx_cyan_led"),
        ("strut_left", "vtx_petrol_carbon"),
        ("strut_right", "vtx_petrol_carbon"),
        ("main_gear_leg_l", "dark_metal"),
        ("main_gear_leg_r", "dark_metal"),
        ("cockpit_floor_tub", "vtx_slate"),
        ("cockpit_sidewalls", "vtx_petrol_carbon"),
        ("instrument_panel", "matte_black"),
        ("avionics_binnacle", "vtx_petrol_carbon"),
        ("avionics_hardware_metal", "vtx_titanium"),
        ("avionics_hardware_glow", "vtx_amber_led"),
        ("glare_shield", "vtx_petrol_carbon"),
        ("seat_pilot", "vtx_slate"),
        ("seat_copilot", "vtx_slate"),
        ("center_pedestal", "vtx_slate"),
    ):
        if m_name in meshes_info:
            _add_visual_mesh(airframe, f"vis_{m_name}", m_name, mat)

    # Compact Recessed Single OLED Glass Display (set 5.5 cm DEEP inside the sculpted 3D avionics_binnacle cavity!)
    # Sits lower (z=0.110) and ~45% more compact (0.262 x 0.066) surrounded by 3D walls, 3D knobs, 3D dials & 3D switches
    ET.SubElement(
        airframe,
        "geom",
        name="vis_unified_avionics_bezel",
        type="box",
        pos="1.072 0.070 0.110",
        xyaxes="0 -1 0 0.08 0 0.9968",
        size="0.270 0.070 0.003",
        material="dark_metal",
        group="0",
        contype="0",
        conaffinity="0",
        fluidshape="none",
        mass="0",
    )
    ET.SubElement(
        airframe,
        "geom",
        name="vis_unified_avionics",
        type="box",
        pos="1.068 0.070 0.110",
        xyaxes="0 -1 0 0.08 0 0.9968",
        size="0.262 0.064 0.004",
        material="unified_avionics_mat",
        group="0",
        contype="0",
        conaffinity="0",
        fluidshape="none",
        mass="0",
    )
    # Recessed dark dial backing discs & glowing cyan tick rings inside the 3 physical 3D standby instrument bezels
    for gi, (gy, gz) in enumerate(((-0.28, 0.142), (-0.37, 0.142), (-0.325, 0.072))):
        ET.SubElement(airframe, "geom", name=f"vis_stby_face_{gi}", type="cylinder", pos=_fmt((1.028, gy, gz)), euler="0 1.5708 0", size="0.025 0.002", material="matte_black", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
        ET.SubElement(airframe, "geom", name=f"vis_stby_ring_{gi}", type="cylinder", pos=_fmt((1.026, gy, gz)), euler="0 1.5708 0", size="0.021 0.001", material="vtx_cyan", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
        ET.SubElement(airframe, "geom", name=f"vis_stby_inner_{gi}", type="cylinder", pos=_fmt((1.025, gy, gz)), euler="0 1.5708 0", size="0.018 0.001", material="matte_black", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")

    # Recessed Electric-Cyan ambient edge strip tucked cleanly beneath the lower contoured glare-shield lip
    ET.SubElement(airframe, "geom", name="vis_glareshield_cyan", type="box", pos="1.005 0.0 0.197", size="0.006 0.44 0.003", material="vtx_cyan_led", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
    # Recessed glowing cyan sill strips along left/right enclosed cockpit bolsters
    for s_lbl, s_y in (("l", 0.505), ("r", -0.505)):
        ET.SubElement(airframe, "geom", name=f"vis_cabin_sill_cyan_{s_lbl}", type="box", pos=_fmt((0.68, s_y, 0.12)), size="0.46 0.004 0.004", material="vtx_cyan_led", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")

    # Static prop/mixture levers & trim wheel on sculpted center pedestal
    if "prop_lever" in meshes_info:
        _add_visual_mesh(airframe, "vis_prop_lever", "prop_lever", "vtx_cyan", pos=(0.86, 0.0, -0.09))
    if "mixture_lever" in meshes_info:
        _add_visual_mesh(airframe, "vis_mixture_lever", "mixture_lever", "vtx_crimson", pos=(0.86, -0.028, -0.09))
    if "trim_wheel" in meshes_info:
        _add_visual_mesh(airframe, "vis_trim_wheel", "trim_wheel", "dark_metal", pos=(0.82, 0.055, -0.16))

    # Tail White Nav Light (winglet tip nav lights mounted directly on wing_left / wing_right)
    ET.SubElement(airframe, "geom", name="nav_light_tail", type="sphere", pos="-5.18 0 0.28", size="0.04", rgba="1.0 1.0 1.0 1", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")

    # Live Animated Cockpit Controls (Yokes, Rudder Pedals, Throttle & Flap Levers — physics bodies invariant, visuals ergonomically lowered)
    for y_side, y_pos in (("pilot", 0.25), ("copilot", -0.25)):
        yp_body = ET.SubElement(airframe, "body", name=f"yoke_{y_side}_pitch_body", pos=_fmt((0.80, y_pos, 0.04)))
        ET.SubElement(yp_body, "inertial", pos="0 0 0", mass="0.02", diaginertia="0.0005 0.0005 0.0005")
        ET.SubElement(yp_body, "joint", name=f"yoke_{y_side}_pitch", type="slide", axis="1 0 0", limited="true", range="-0.08 0.08", damping="0.5")
        _opt_out_inertia_fluid(yp_body, f"fluid_optout_yp_{y_side}")
        ET.SubElement(yp_body, "geom", name=f"vis_yoke_shaft_{y_side}", type="capsule", fromto="0.0 0 -0.065 0.28 0 -0.065", size="0.013", material="dark_metal", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
        yr_body = ET.SubElement(yp_body, "body", name=f"yoke_{y_side}_roll_body", pos="0 0 0")
        ET.SubElement(yr_body, "inertial", pos="0 0 0", mass="0.02", diaginertia="0.0005 0.0005 0.0005")
        ET.SubElement(yr_body, "joint", name=f"yoke_{y_side}_roll", type="hinge", axis="1 0 0", limited="true", range="-0.75 0.75", damping="0.2")
        _opt_out_inertia_fluid(yr_body, f"fluid_optout_yr_{y_side}")
        if "yoke_wheel" in meshes_info:
            _add_visual_mesh(yr_body, f"vis_yoke_{y_side}", "yoke_wheel", "vtx_petrol_carbon", pos=(0.0, 0.0, -0.065))
            ET.SubElement(yr_body, "geom", name=f"vis_yoke_badge_{y_side}", type="box", pos="-0.012 0 -0.065", size="0.004 0.020 0.010", material="vtx_amber_led", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")

    for r_side, r_y in (("l", 0.30), ("r", 0.18)):
        rp_body = ET.SubElement(airframe, "body", name=f"rudder_pedal_{r_side}_body", pos=_fmt((1.05, r_y, -0.26)))
        ET.SubElement(rp_body, "inertial", pos="0 0 0", mass="0.02", diaginertia="0.0005 0.0005 0.0005")
        ET.SubElement(rp_body, "joint", name=f"rudder_pedal_{r_side}_jnt", type="slide", axis="1 0 0", limited="true", range="-0.06 0.06", damping="0.5")
        _opt_out_inertia_fluid(rp_body, f"fluid_optout_rp_{r_side}")
        if "rudder_pedal" in meshes_info:
            _add_visual_mesh(rp_body, f"vis_rudder_pedal_{r_side}", "rudder_pedal", "vtx_titanium")

    thr_body = ET.SubElement(airframe, "body", name="throttle_lever_body", pos="0.86 0.035 -0.06")
    ET.SubElement(thr_body, "inertial", pos="0 0 0", mass="0.02", diaginertia="0.0005 0.0005 0.0005")
    ET.SubElement(thr_body, "joint", name="throttle_lever_jnt", type="hinge", axis="0 1 0", limited="true", range="-0.45 0.45", damping="0.2")
    _opt_out_inertia_fluid(thr_body, "fluid_optout_thr")
    if "throttle_lever" in meshes_info:
        _add_visual_mesh(thr_body, "vis_throttle_lever", "throttle_lever", "vtx_amber_led", pos=(0.0, 0.0, -0.03))

    flp_body = ET.SubElement(airframe, "body", name="flap_lever_body", pos="0.86 -0.055 -0.08")
    ET.SubElement(flp_body, "inertial", pos="0 0 0", mass="0.02", diaginertia="0.0005 0.0005 0.0005")
    ET.SubElement(flp_body, "joint", name="flap_lever_jnt", type="hinge", axis="0 1 0", limited="true", range="-0.55 0.55", damping="0.2")
    _opt_out_inertia_fluid(flp_body, "fluid_optout_flp")
    if "flap_lever" in meshes_info:
        _add_visual_mesh(flp_body, "vis_flap_lever", "flap_lever", "vtx_titanium", pos=(0.0, 0.0, -0.02))

    # Left & Right High Wings (group 3 aero + group 0 VTX-E UV livery, upturned winglets & hinge canoes)
    for side, y_sign, ail_name, flap_name in (
        ("left", 1.0, "aileron_l", "flap_l"),
        ("right", -1.0, "aileron_r", "flap_r"),
    ):
        w_body = ET.SubElement(
            airframe,
            "body",
            name=f"wing_{side}",
            pos=_fmt((0.05, y_sign * 2.75, 0.68)),
            euler=_fmt((y_sign * wing_dih_rad, -wing_inc_rad, 0.0)),
        )
        ET.SubElement(w_body, "geom", name=f"wing_{side}_aero", **{"class": "aero_surface"}, size="0.745 2.65 0.089")
        wing_mat = "vtx_luna_wing_l" if side == "left" else "vtx_luna_wing_r"
        if f"wing_{side}" in meshes_info:
            _add_visual_mesh(w_body, f"vis_wing_{side}", f"wing_{side}", wing_mat, pos=(0.0, -y_sign * 2.75, 0.0))
        if f"wingtip_{side}" in meshes_info:
            _add_visual_mesh(w_body, f"vis_wingtip_{side}", f"wingtip_{side}", "vtx_petrol_carbon", pos=(0.0, -y_sign * 2.75, 0.0))
        if f"winglet_glow_{side[0]}" in meshes_info:
            _add_visual_mesh(w_body, f"vis_winglet_glow_{side[0]}", f"winglet_glow_{side[0]}", "vtx_amber_led", pos=(0.0, -y_sign * 2.75, 0.0))
        if f"wing_hinges_{side[0]}" in meshes_info:
            _add_visual_mesh(w_body, f"vis_wing_hinges_{side[0]}", f"wing_hinges_{side[0]}", "dark_metal", pos=(0.0, -y_sign * 2.75, 0.0))
        # Flush-bolted winglet tip LED nav strobe (Port Red, Starboard Green)
        nav_rgba = "1.0 0.12 0.12 1" if side == "left" else "0.12 1.0 0.35 1"
        ET.SubElement(w_body, "geom", name=f"nav_light_{side}", type="sphere", pos=_fmt((-0.21, y_sign * 2.88, 0.49)), size="0.036", rgba=nav_rgba, group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")

        # Aileron (ZERO-GAP flush metallic VTX Solar-Amber with carbon hinge cuff)
        ail_body = ET.SubElement(w_body, "body", name=f"{ail_name}_body", pos=_fmt((-0.76, y_sign * 1.15, 0.0)))
        ET.SubElement(ail_body, "inertial", pos="-0.10 0 0", mass="1.8", diaginertia="0.05 0.05 0.05")
        ET.SubElement(ail_body, "joint", name=ail_name, **{"class": "control_surface"}, axis="0 1 0", range="-0.384 0.384", armature="0.12")
        ET.SubElement(ail_body, "geom", name=f"{ail_name}_aero", **{"class": "control_surface"}, pos="-0.17 0 0", size="0.17 1.08 0.03")
        if f"aileron_{side}" in meshes_info:
            _add_visual_mesh(ail_body, f"vis_{ail_name}", f"aileron_{side}", "vtx_ctrl_amber")

        # Flap (ZERO-GAP flush VTX Petrol-Carbon with Solar-Amber trailing edge)
        flap_body = ET.SubElement(w_body, "body", name=f"{flap_name}_body", pos=_fmt((-0.76, -y_sign * 1.05, 0.0)))
        ET.SubElement(flap_body, "inertial", pos="-0.10 0 0", mass="1.8", diaginertia="0.05 0.05 0.05")
        ET.SubElement(flap_body, "joint", name=flap_name, **{"class": "control_surface"}, axis="0 1 0", range="-0.5236 0", armature="0.12")
        ET.SubElement(flap_body, "geom", name=f"{flap_name}_aero", **{"class": "control_surface"}, pos="-0.19 0 0", size="0.19 0.98 0.03")
        if f"flap_{side}" in meshes_info:
            _add_visual_mesh(flap_body, f"vis_{flap_name}", f"flap_{side}", "vtx_ctrl_carbon")

    # Horizontal Stabilizer & ZERO-GAP Elevator
    h_stab = ET.SubElement(airframe, "body", name="h_stab", pos="-4.55 0 0.24", euler=_fmt((0.0, -hstab_inc_rad, 0.0)))
    ET.SubElement(h_stab, "geom", name="h_stab_aero", **{"class": "aero_surface"}, size="0.46 1.70 0.055", fluidcoef=_fmt(tail_fluid))
    if "h_stab" in meshes_info:
        _add_visual_mesh(h_stab, "vis_h_stab", "h_stab", "vtx_luna_hstab")
    elev_body = ET.SubElement(h_stab, "body", name="elevator_body", pos="-0.46 0 0")
    ET.SubElement(elev_body, "inertial", pos="-0.10 0 0", mass="2.2", diaginertia="0.08 0.08 0.08")
    ET.SubElement(elev_body, "joint", name="elevator", **{"class": "control_surface"}, axis="0 1 0", range="-0.4363 0.4363", armature="0.12")
    ET.SubElement(elev_body, "geom", name="elevator_aero", **{"class": "control_surface"}, pos="-0.20 0 0", size="0.20 1.64 0.03", fluidcoef=_fmt(elev_fluid))
    if "elevator" in meshes_info:
        _add_visual_mesh(elev_body, "vis_elevator", "elevator", "vtx_ctrl_amber")

    # Vertical Stabilizer & ZERO-GAP Rudder (Petrol-Carbon Fin + Silver/Amber V-Chevron + Cyan LED Blade)
    v_stab = ET.SubElement(airframe, "body", name="v_stab", pos="-4.45 0 0.22")
    ET.SubElement(v_stab, "geom", name="v_stab_aero", **{"class": "aero_surface"}, pos="-0.15 0 0.75", size="0.55 0.065 0.75", fluidcoef=_fmt(tail_fluid))
    if "v_stab" in meshes_info:
        _add_visual_mesh(v_stab, "vis_v_stab", "v_stab", "vtx_luna_vstab")
    if "vstab_accent" in meshes_info:
        _add_visual_mesh(v_stab, "vis_vstab_accent", "vstab_accent", "vtx_cyan_led")
    rud_body = ET.SubElement(v_stab, "body", name="rudder_body", pos="-0.82 0 0.04")
    ET.SubElement(rud_body, "inertial", pos="-0.10 0 0", mass="2.2", diaginertia="0.08 0.08 0.08")
    ET.SubElement(rud_body, "joint", name="rudder", **{"class": "control_surface"}, axis="0 0 1", range="-0.4363 0.4363", armature="0.12")
    ET.SubElement(rud_body, "geom", name="rudder_aero", **{"class": "control_surface"}, pos="-0.18 0 0.68", size="0.18 0.03 0.68")
    if "rudder" in meshes_info:
        _add_visual_mesh(rud_body, "vis_rudder", "rudder", "vtx_ctrl_amber")

    # Propeller Hub + Multi-Segment Radial Blade-Element Geoms (calibrated 180hp ~2600N static / ~1300N cruise thrust)
    prop_hub = ET.SubElement(airframe, "body", name="propeller_hub", pos="2.52 0 -0.02")
    ET.SubElement(prop_hub, "joint", name="propeller", type="hinge", axis="1 0 0", damping="0.015", armature="0.06")
    if "prop_spinner" in meshes_info:
        _add_visual_mesh(prop_hub, "vis_prop_spinner", "prop_spinner", "vtx_petrol_carbon")
    if "prop_spinner_ring" in meshes_info:
        _add_visual_mesh(prop_hub, "vis_prop_spinner_ring", "prop_spinner_ring", "vtx_amber_led")
    for b_idx, z_sign in ((1, 1.0), (2, -1.0)):
        if f"prop_blade_{b_idx}" in meshes_info:
            _add_visual_mesh(prop_hub, f"vis_prop_blade_{b_idx}", f"prop_blade_{b_idx}", "prop_blade_mat")
        # VTX Electric-Cyan & Solar-Amber propeller safety tip band
        ET.SubElement(prop_hub, "geom", name=f"vis_prop_tip_{b_idx}", type="box", pos=_fmt((0.0, 0.0, z_sign * 0.91)), size="0.008 0.042 0.045", material="vtx_amber_led", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
        for seg_idx, (r_mid, pitch_deg, chord_half, span_half) in enumerate(
            [(0.28, 34.0, 0.068, 0.13), (0.56, 24.0, 0.074, 0.13), (0.82, 17.0, 0.058, 0.12)],
            start=1,
        ):
            pitch_rad = math.radians(pitch_deg * prop_pitch_scale) * z_sign
            ET.SubElement(
                prop_hub,
                "geom",
                name=f"prop_b{b_idx}_s{seg_idx}",
                type="ellipsoid",
                pos=_fmt((0.0, 0.0, z_sign * r_mid)),
                euler=_fmt((0.0, 0.0, pitch_rad)),
                size=_fmt((0.014, chord_half, span_half)),
                fluidshape="ellipsoid",
                fluidcoef=_fmt((0.025, 0.006, 0.30, prop_kutta, 0.0)),
                group="3",
                contype="0",
                conaffinity="0",
                mass="0.05",
            )

    # Tricycle Landing Gear: Raymer-optimal 2.16m wheelbase (0.42m aft of CG = 19.4% nose load) x 3.04m wide track + Oleo + Disc Brakes
    nose_gear = ET.SubElement(airframe, "body", name="nose_gear", pos="1.78 0 -0.84")
    ET.SubElement(nose_gear, "inertial", pos="0 0 0", mass="10.0", diaginertia="0.2 0.2 0.2")
    ET.SubElement(nose_gear, "joint", name="nose_steer", type="hinge", axis="0 0 1", limited="true", range="-0.4363 0.4363", damping="4.0")
    _opt_out_inertia_fluid(nose_gear, "fluid_optout_nose_gear")
    ET.SubElement(nose_gear, "geom", name="vis_nose_strut", type="capsule", fromto="0 0 0.44 0 0 -0.18", size="0.032", material="dark_metal", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
    nose_oleo = ET.SubElement(nose_gear, "body", name="nose_oleo", pos="0 0 -0.18")
    ET.SubElement(nose_oleo, "inertial", pos="0 0 0", mass="8.0", diaginertia="0.15 0.15 0.15")
    ET.SubElement(nose_oleo, "joint", name="nose_oleo_slide", type="slide", axis="0 0 1", limited="true", range="-0.12 0.12", stiffness=f"{oleo_k}", damping=f"{oleo_c}")
    _opt_out_inertia_fluid(nose_oleo, "nose_pant_aero", size=(0.28, 0.09, 0.11), fluidcoef=(0.04, 0.005, 0.1, 0.0, 0.0))
    if "wheel_pant_nose" in meshes_info:
        _add_visual_mesh(nose_oleo, "vis_wheel_pant_nose", "wheel_pant_nose", "vtx_petrol_carbon")
    if "wheel_pant_stripe_nose" in meshes_info:
        _add_visual_mesh(nose_oleo, "vis_wheel_pant_stripe_nose", "wheel_pant_stripe_nose", "vtx_cyan_led")
    nose_wheel = ET.SubElement(nose_oleo, "body", name="nose_wheel_body", pos="0 0 0")
    ET.SubElement(nose_wheel, "joint", name="nose_wheel", **{"class": "wheel"})
    ET.SubElement(nose_wheel, "geom", name="nose_wheel_geom", **{"class": "wheel"}, size="0.17")
    _opt_out_inertia_fluid(nose_wheel, "fluid_optout_nose_wheel")
    ET.SubElement(nose_wheel, "geom", name="vis_nose_tire", type="cylinder", fromto="0 -0.065 0 0 0.065 0", size="0.17", rgba="0.08 0.09 0.11 1", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
    ET.SubElement(nose_wheel, "geom", name="vis_nose_hub", type="cylinder", fromto="0 -0.068 0 0 0.068 0", size="0.082", material="dark_metal", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
    if "wheel_halo_nose" in meshes_info:
        _add_visual_mesh(nose_wheel, "vis_wheel_halo_nose", "wheel_halo_nose", "vtx_amber_led")

    for side, y_pos in (("l", 1.52), ("r", -1.52)):
        mg_body = ET.SubElement(airframe, "body", name=f"main_gear_{side}", pos=_fmt((-0.38, y_pos, -0.93)))
        ET.SubElement(mg_body, "inertial", pos="0 0 0", mass="12.0", diaginertia="0.25 0.25 0.25")
        ET.SubElement(mg_body, "joint", name=f"main_oleo_{side}", type="slide", axis="0 0 1", limited="true", range="-0.12 0.12", stiffness=f"{oleo_k}", damping=f"{oleo_c}")
        _opt_out_inertia_fluid(mg_body, f"main_pant_aero_{side}", size=(0.28, 0.09, 0.11), fluidcoef=(0.04, 0.005, 0.1, 0.0, 0.0))
        if f"wheel_pant_{side}" in meshes_info:
            _add_visual_mesh(mg_body, f"vis_wheel_pant_{side}", f"wheel_pant_{side}", "vtx_petrol_carbon")
        if f"wheel_pant_stripe_{side}" in meshes_info:
            _add_visual_mesh(mg_body, f"vis_wheel_pant_stripe_{side}", f"wheel_pant_stripe_{side}", "vtx_cyan_led")
        mw_body = ET.SubElement(mg_body, "body", name=f"main_wheel_{side}_body", pos="0 0 0")
        ET.SubElement(mw_body, "joint", name=f"main_wheel_{side}", **{"class": "wheel"})
        ET.SubElement(mw_body, "geom", name=f"main_wheel_{side}_geom", **{"class": "wheel"}, size="0.20")
        _opt_out_inertia_fluid(mw_body, f"fluid_optout_main_wheel_{side}")
        ET.SubElement(mw_body, "geom", name=f"vis_main_tire_{side}", type="cylinder", fromto="0 -0.065 0 0 0.065 0", size="0.20", rgba="0.08 0.09 0.11 1", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
        ET.SubElement(mw_body, "geom", name=f"vis_main_hub_{side}", type="cylinder", fromto="0 -0.068 0 0 0.068 0", size="0.088", material="dark_metal", group="0", contype="0", conaffinity="0", fluidshape="none", mass="0")
        if "wheel_halo_main" in meshes_info:
            _add_visual_mesh(mw_body, f"vis_wheel_halo_{side}", "wheel_halo_main", "vtx_amber_led")

    # Kinematic equality linkages: live cockpit yokes, pedals & flap lever mirror control surfaces natively
    equality = ET.SubElement(root, "equality")
    for y_side in ("pilot", "copilot"):
        ET.SubElement(equality, "joint", joint1=f"yoke_{y_side}_pitch", joint2="elevator", polycoef="0 -0.16 0 0 0")
        ET.SubElement(equality, "joint", joint1=f"yoke_{y_side}_roll", joint2="aileron_l", polycoef="0 -1.6 0 0 0")
    ET.SubElement(equality, "joint", joint1="rudder_pedal_l_jnt", joint2="rudder", polycoef="0 -0.12 0 0 0")
    ET.SubElement(equality, "joint", joint1="rudder_pedal_r_jnt", joint2="rudder", polycoef="0 0.12 0 0 0")
    ET.SubElement(equality, "joint", joint1="flap_lever_jnt", joint2="flap_l", polycoef="0 -0.9 0 0 0")

    # Actuators (all angles in SI radians, stiff servos + physical wheel disc brakes)
    actuator = ET.SubElement(root, "actuator")
    ET.SubElement(actuator, "position", name="aileron_l_act", joint="aileron_l", kp="4500.0", kv="140.0", ctrlrange="-0.384 0.384")
    ET.SubElement(actuator, "position", name="aileron_r_act", joint="aileron_r", kp="4500.0", kv="140.0", ctrlrange="-0.384 0.384")
    ET.SubElement(actuator, "position", name="flap_l_act", joint="flap_l", kp="4500.0", kv="140.0", ctrlrange="-0.5236 0")
    ET.SubElement(actuator, "position", name="flap_r_act", joint="flap_r", kp="4500.0", kv="140.0", ctrlrange="-0.5236 0")
    ET.SubElement(actuator, "position", name="elevator_act", joint="elevator", kp="4500.0", kv="140.0", ctrlrange="-0.4363 0.4363")
    ET.SubElement(actuator, "position", name="rudder_act", joint="rudder", kp="4500.0", kv="140.0", ctrlrange="-0.4363 0.4363")
    ET.SubElement(actuator, "position", name="nose_steer_act", joint="nose_steer", kp="600.0", kv="30.0", ctrlrange="-0.4363 0.4363")
    ET.SubElement(actuator, "velocity", name="prop_act", joint="propeller", kv="45.0", ctrlrange="0 320")
    ET.SubElement(actuator, "position", name="throttle_lever_act", joint="throttle_lever_jnt", kp="20.0", kv="2.0", ctrlrange="-0.45 0.45")
    ET.SubElement(actuator, "motor", name="brake_l_act", joint="main_wheel_l", ctrlrange="-220 0")
    ET.SubElement(actuator, "motor", name="brake_r_act", joint="main_wheel_r", ctrlrange="-220 0")

    # Sensors
    sensor = ET.SubElement(root, "sensor")
    ET.SubElement(sensor, "framepos", name="airframe_pos", objtype="body", objname="luna_airframe")
    ET.SubElement(sensor, "framequat", name="airframe_quat", objtype="body", objname="luna_airframe")
    ET.SubElement(sensor, "framelinvel", name="airframe_vel", objtype="body", objname="luna_airframe")
    ET.SubElement(sensor, "frameangvel", name="airframe_angvel", objtype="body", objname="luna_airframe")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    ET.indent(root, space="  ")
    out_path.write_text(ET.tostring(root, encoding="unicode"), encoding="utf-8")
    return out_path


if __name__ == "__main__":
    p = build_mjcf()
    print(f"Built MJCF: {p}")
