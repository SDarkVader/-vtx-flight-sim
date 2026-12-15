"""
VTX JS - Nevaldi (R0.1) — Parametric 400 Hz MuJoCo MJCF XML Builder.

Generates both:
  1. Physics-only standalone MJCF (`nevaldi_<profile>_physics.xml`) with clean
     procedural visual geometry styled in the owner's distinct petrol-teal carbon,
     brushed slate-teal gunmetal, electric-teal LED, and burnt-orange glow palette.
  2. Visual-mesh-attached MJCF (`nevaldi_<profile>_visual.xml`) attaching sculpted
     per-body Blender `.obj` meshes with `contype="0" conaffinity="0" mass="0"
     density="0" group="0"` for exact bit-for-bit physics equivalence.

Key physics-honesty invariants enforced here:
  - 400 Hz exact (`dt = 0.0025 s`), `integrator="implicitfast"`, `cone="elliptic"`,
    `impratio="5"`, SI metres/kg/radians.
  - `density="0" viscosity="0"` in `<option>` so MuJoCo's built-in box-fluid model
    never double-counts explicit physical `CdA` aero drag or leaks visual-mesh
    geometry into dynamics.
  - Unlocked 6-DOF `<freejoint name="root_free"/>` on `chassis`.
  - `inertiafromgeom="true"` deriving exact composite 3D CG and full 3x3 inertia
    strictly from mass-bearing physical geometry (`group="2"` + tyres + rider).
  - Arch-clearing hull colliders (`col_hull_*`) + explicit multi-hop internal
    `<contact><exclude/>` pairs (eliminating the baseline reference script's
    112-231 mm chassis-to-tyre self-collision while keeping live hull-to-ground contact).
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Dict, List, Optional, Sequence, Tuple

from .profiles import VehicleProfile, compute_mass_budget


@dataclass(frozen=True)
class VisualMeshAttachment:
    """Single sculpted .obj visual mesh attached to a MuJoCo kinematic body."""

    body_name: str
    mesh_name: str
    file_rel: str
    geom_class: str


@dataclass(frozen=True)
class MassGeomMeta:
    """Provenance and engineering metadata for each mass-bearing MJCF geom."""

    subsystem: str
    provenance_status: str
    notes: str


MASS_GEOM_METADATA: Dict[str, MassGeomMeta] = {
    "mass_monocoque": MassGeomMeta(
        subsystem="Carbon monocoque chassis & aero fairing shell",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Remainder of vehicle_mass_kg so total vehicle mass matches R0.1 spec exactly.",
    ),
    "mass_battery_pack": MassGeomMeta(
        subsystem="HV traction & hover energy storage pack",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Low-slung central spine packaging (44.0 kg nv001 / 48.093 kg drawing_r01).",
    ),
    "mass_rear_drivetrain": MassGeomMeta(
        subsystem="Inverter, power electronics & rear drive harness",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Aft-central power electronics and inverter block.",
    ),
    "mass_lift_fl": MassGeomMeta(
        subsystem="Front-left ducted lift module (duct, motor, rotor, stator)",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Positioned at FL lift station; 0.300 m disk diameter.",
    ),
    "mass_lift_fr": MassGeomMeta(
        subsystem="Front-right ducted lift module (duct, motor, rotor, stator)",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Positioned at FR lift station; 0.300 m disk diameter.",
    ),
    "mass_lift_rl": MassGeomMeta(
        subsystem="Rear-left ducted lift module (duct, motor, rotor, stator)",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Positioned at RL lift station; 0.300 m disk diameter.",
    ),
    "mass_lift_rr": MassGeomMeta(
        subsystem="Rear-right ducted lift module (duct, motor, rotor, stator)",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Positioned at RR lift station; 0.300 m disk diameter.",
    ),
    "mass_front_steer": MassGeomMeta(
        subsystem="Upper triple clamp, steering stem, HUD & handlebars",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Rotates with j_steer about rake axis.",
    ),
    "mass_front_fork_lower": MassGeomMeta(
        subsystem="Lower telescopic fork sliders & hubless stator carrier",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Unsprung front fork assembly sliding along j_susp_front.",
    ),
    "col_front_tyre": MassGeomMeta(
        subsystem="Front hubless wheel rim, bearing ring & pneumatic tyre",
        provenance_status="PROPOSAL_R01",
        notes="Crowned ellipsoid matching spec OD and width; both mass-bearing and road-contacting.",
    ),
    "mass_rear_swingarm": MassGeomMeta(
        subsystem="Rear swingarm blades & hubless donut-motor stator ring",
        provenance_status="SYNTHETIC_UNVALIDATED",
        notes="Unsprung rear suspension carrier translating on j_susp_rear.",
    ),
    "col_rear_tyre": MassGeomMeta(
        subsystem="Rear driven hubless wheel rotor, rim & pneumatic tyre",
        provenance_status="PROPOSAL_R01",
        notes="Crowned ellipsoid matching spec OD and width; both mass-bearing and road-contacting.",
    ),
    "mass_rider_pelvis": MassGeomMeta(
        subsystem="Reference rider pelvis/hips (1.85 m, 85 kg total)",
        provenance_status="PROPOSAL_R01",
        notes="Articulated tucked sport-bike rider mass distribution.",
    ),
    "mass_rider_torso": MassGeomMeta(
        subsystem="Reference rider torso/chest",
        provenance_status="PROPOSAL_R01",
        notes="Articulated tucked sport-bike rider mass distribution.",
    ),
    "mass_rider_helmet": MassGeomMeta(
        subsystem="Reference rider head & helmet",
        provenance_status="PROPOSAL_R01",
        notes="Articulated tucked sport-bike rider mass distribution.",
    ),
    "mass_rider_leg_l": MassGeomMeta(
        subsystem="Reference rider left leg & boot",
        provenance_status="PROPOSAL_R01",
        notes="Articulated tucked sport-bike rider mass distribution.",
    ),
    "mass_rider_leg_r": MassGeomMeta(
        subsystem="Reference rider right leg & boot",
        provenance_status="PROPOSAL_R01",
        notes="Articulated tucked sport-bike rider mass distribution.",
    ),
    "mass_rider_arm_l": MassGeomMeta(
        subsystem="Reference rider left arm & glove",
        provenance_status="PROPOSAL_R01",
        notes="Articulated tucked sport-bike rider mass distribution.",
    ),
    "mass_rider_arm_r": MassGeomMeta(
        subsystem="Reference rider right arm & glove",
        provenance_status="PROPOSAL_R01",
        notes="Articulated tucked sport-bike rider mass distribution.",
    ),
}


def map_material_to_mjcf_class(material_hint: str) -> str:
    """
    Map a Blender material name or OBJ filename suffix to a zero-mass MuJoCo visual
    geom class in the distinct teal + burnt-orange palette.
    """
    s = material_hint.lower()
    if "orange" in s or "amber" in s or "plasma" in s or "vent" in s or "tail_led" in s:
        return "vis_burnt_orange"
    if "teal_led" in s or "cyan" in s or "led" in s or "glow" in s or "ring" in s or "hud" in s:
        return "vis_teal_glow"
    if "badge" in s or "decal" in s or "brand" in s or "logo" in s:
        return "vis_badge"
    if "seat" in s or "alcantara" in s or "saddle" in s:
        return "vis_seat"
    if "tyre" in s or "tire" in s or "rubber" in s:
        return "vis_tyre_mesh"
    if "dark" in s or "anodized" in s or "bearing" in s or "core" in s or "stator" in s:
        return "vis_dark_metal"
    if "gunmetal" in s or "titanium" in s or "chevron" in s or "swingarm" in s:
        return "vis_gunmetal_teal"
    if "matte" in s or "belly" in s or "duct" in s:
        return "vis_teal_matte"
    if "rider" in s or "suit" in s:
        return "vis_dark_metal"
    return "vis_teal_carbon"


def compute_hull_collider_geometry(profile: VehicleProfile) -> Dict[str, Dict[str, object]]:
    """
    Compute arch-clearing hull collision primitives strictly within the R0.1
    overall envelope (zero overlap with front/rear tyres at static sag & full steer,
    preserving lean clearance >= target_lean_deg).
    """
    p = profile
    belly_half_w = min(0.135, 0.30 * p.width_m)
    belly_z_center = p.belly_clearance_m + 0.10
    belly_half_z = 0.10

    if p.profile_id == "nv001":
        nose_fromto = (0.840, 0.0, 0.860, p.nose_x_m - 0.040, 0.0, 0.740)
        nose_radius = 0.038
        tail_fromto = (-0.820, 0.0, 0.862, p.tail_x_m + 0.040, 0.0, 0.862)
        tail_radius = 0.032
    else:
        nose_fromto = (0.840, 0.0, 0.890, p.nose_x_m - 0.040, 0.0, 0.870)
        nose_radius = 0.028
        tail_fromto = (-0.820, 0.0, 0.882, p.tail_x_m + 0.040, 0.0, 0.882)
        tail_radius = 0.032

    return {
        "col_hull_belly": {
            "type": "box",
            "pos": (0.0, 0.0, belly_z_center),
            "size": (0.68, belly_half_w, belly_half_z),
        },
        "col_hull_upper": {
            "type": "box",
            "pos": (0.0, 0.0, 0.68),
            "size": (0.72, 0.24, 0.16),
        },
        "col_hull_nose": {
            "type": "capsule",
            "fromto": nose_fromto,
            "size": nose_radius,
        },
        "col_hull_tail": {
            "type": "capsule",
            "fromto": tail_fromto,
            "size": tail_radius,
        },
    }


def _estimate_exact_longitudinal_cg(
    profile: VehicleProfile,
    budget: Dict[str, float],
    x_head: float,
    occupied: bool,
) -> float:
    """Compute exact longitudinal CG from the mass-bearing geometry positions."""
    p = profile
    ls_fl, ls_fr, ls_rl, ls_rr = p.lift_stations_xyz_m
    items: List[Tuple[float, float]] = [
        (budget["mass_monocoque"], 0.08),
        (budget["mass_battery_pack"], 0.06),
        (budget["mass_rear_drivetrain"], -0.56),
        (budget["mass_lift_fl"], ls_fl[0]),
        (budget["mass_lift_fr"], ls_fr[0]),
        (budget["mass_lift_rl"], ls_rl[0]),
        (budget["mass_lift_rr"], ls_rr[0]),
        (budget["mass_front_steer"], x_head - 0.08),
        (budget["mass_front_fork_lower"], p.front_axle_x_m),
        (budget["col_front_tyre"], p.front_axle_x_m),
        (budget["mass_rear_swingarm"], p.rear_axle_x_m + 0.28),
        (budget["col_rear_tyre"], p.rear_axle_x_m),
    ]
    if occupied:
        x_seat = -0.36 if p.profile_id == "nv001" else -0.48
        items.extend(
            [
                (budget["mass_rider_pelvis"], x_seat + 0.02),
                (budget["mass_rider_torso"], x_seat + 0.31),
                (budget["mass_rider_helmet"], x_seat + 0.66),
                (budget["mass_rider_leg_l"], x_seat + 0.13),
                (budget["mass_rider_leg_r"], x_seat + 0.13),
                (budget["mass_rider_arm_l"], 0.5 * ((x_seat + 0.44) + (x_head - 0.28))),
                (budget["mass_rider_arm_r"], 0.5 * ((x_seat + 0.44) + (x_head - 0.28))),
            ]
        )
    m_sum = sum(m for m, _ in items)
    return sum(m * x for m, x in items) / max(m_sum, 1e-9)


def build_nevaldi_mjcf(
    profile: VehicleProfile,
    occupied: bool = True,
    ground_grade_deg: float = 0.0,
    visual_meshes: Optional[Sequence[VisualMeshAttachment]] = None,
    meshdir: Optional[str] = None,
    texturedir: Optional[str] = None,
    include_contact_excludes: bool = True,
) -> str:
    """
    Construct a self-contained, SI-exact 400 Hz MuJoCo MJCF XML model for VTX JS - Nevaldi.

    When `visual_meshes` is None, generates the physics-only model with procedural teal +
    burnt-orange visuals. When `visual_meshes` is provided, attaches sculpted per-body
    `.obj` meshes with `contype="0" conaffinity="0" mass="0" density="0" group="0"`
    producing exact bit-for-bit physics equivalence.
    """
    p = profile
    use_meshes = bool(visual_meshes)
    rake_rad = math.radians(p.rake_deg)
    steer_lim_rad = math.radians(p.steering_limit_deg)

    # Steering head kinematics giving exact mechanical trail at road contact
    z_head = min(p.height_m - 0.12, 0.78)
    x_head = (p.front_axle_x_m + p.trail_m) - z_head * math.tan(rake_rad)
    fork_axis_x = -math.sin(rake_rad)
    fork_axis_z = math.cos(rake_rad)

    # Relative vector from steering head to front axle at nominal static sag (q=0)
    dx_head_to_axle = p.front_axle_x_m - x_head
    dz_head_to_axle = p.front_wheel_radius_m - z_head

    # Rear suspension pivot location (visual swingarm reference)
    x_rear_pivot = p.rear_axle_x_m + 0.56
    z_rear_pivot = p.rear_wheel_radius_m + 0.02

    # Exact mass budget (strictly summing to vehicle_mass_kg / loaded_mass_kg)
    budget = compute_mass_budget(p, occupied=occupied)
    m_total = p.loaded_mass_kg if occupied else p.vehicle_mass_kg
    weight_n = m_total * p.gravity_mps2

    # Exact static axle loads & unsprung masses for accurate q_susp == 0 preload
    cg_x_exact = _estimate_exact_longitudinal_cg(p, budget, x_head, occupied=occupied)
    frac_front = max(0.35, min(0.65, (cg_x_exact - p.rear_axle_x_m) / p.wheelbase_m))
    f_front_static = weight_n * frac_front
    f_rear_static = weight_n * (1.0 - frac_front)

    m_unsprung_f = budget["col_front_tyre"] + budget["mass_front_fork_lower"]
    m_unsprung_r = budget["col_rear_tyre"] + budget["mass_rear_swingarm"]
    k_susp_f = 34_000.0
    c_susp_f = 2_400.0
    k_susp_r = 38_000.0
    c_susp_r = 2_600.0

    # Preload springref along positive-compression slide axis (f_spring = -k*(q - springref))
    springref_f = -((f_front_static - m_unsprung_f * p.gravity_mps2) * math.cos(rake_rad)) / k_susp_f
    springref_r = -(f_rear_static - m_unsprung_r * p.gravity_mps2) / k_susp_r

    # Lift stations and rangefinder mounting height
    ls_fl, ls_fr, ls_rl, ls_rr = p.lift_stations_xyz_m
    lift_r = 0.5 * p.lift_disk_diameter_m
    rf_z = max(p.belly_clearance_m + 0.08, min(ls_fl[2], 0.34))

    # Arch-clearing hull colliders
    hull = compute_hull_collider_geometry(p)
    b_pos = hull["col_hull_belly"]["pos"]
    b_sz = hull["col_hull_belly"]["size"]
    u_pos = hull["col_hull_upper"]["pos"]
    u_sz = hull["col_hull_upper"]["size"]
    n_ft = hull["col_hull_nose"]["fromto"]
    n_r = hull["col_hull_nose"]["size"]
    t_ft = hull["col_hull_tail"]["fromto"]
    t_r = hull["col_hull_tail"]["size"]

    # Group attached meshes by body name
    meshes_by_body: Dict[str, List[VisualMeshAttachment]] = {}
    mesh_assets_xml = ""
    if visual_meshes:
        asset_lines = []
        for att in visual_meshes:
            meshes_by_body.setdefault(att.body_name, []).append(att)
            asset_lines.append(f'    <mesh name="{att.mesh_name}" file="{att.file_rel}"/>')
        mesh_assets_xml = "\n" + "\n".join(asset_lines)

    def _mesh_geoms_xml(body_name: str, indent: str) -> str:
        items = meshes_by_body.get(body_name, [])
        if not items:
            return ""
        lines = [f"{indent}<!-- Sculpted visual meshes attached to {body_name} (zero mass/collision) -->"]
        for att in items:
            lines.append(
                f'{indent}<geom name="vis_mesh_{att.mesh_name}" class="{att.geom_class}" '
                f'type="mesh" mesh="{att.mesh_name}"/>'
            )
        return "\n".join(lines)

    # Rider mass-bearing geometry (85 kg total, articulated sport-bike riding posture)
    # In visual-mesh-attached mode, place rider capsules in group="2" so hero renders show the
    # sculpted teal vehicle cleanly while preserving 100% identical compiled mass & inertia.
    rider_group = "2" if use_meshes else "0"
    rider_xml = ""
    if occupied:
        x_seat = -0.36 if p.profile_id == "nv001" else -0.48
        z_seat = p.seat_height_m
        visor_xml = ""
        if not use_meshes:
            visor_xml = f"""
      <!-- Electric-teal helmet visor accent -->
      <geom name="vis_rider_visor" class="vis_teal_glow" type="box"
            pos="{x_seat + 0.74:.3f} 0 {z_seat + 0.54:.3f}"
            size="0.035 0.075 0.028"/>"""
        rider_xml = f"""
      <!-- ================================================================ -->
      <!-- REFERENCE RIDER ({p.rider_mass_kg:.1f} kg, 1.85 m tucked sport posture) -->
      <!-- ================================================================ -->
      <geom name="mass_rider_pelvis" class="mass_rider" type="capsule"
            fromto="{x_seat - 0.08:.3f} 0 {z_seat + 0.10:.3f} {x_seat + 0.12:.3f} 0 {z_seat + 0.16:.3f}"
            size="0.135" mass="{budget['mass_rider_pelvis']:.3f}"/>
      <geom name="mass_rider_torso" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.10:.3f} 0 {z_seat + 0.18:.3f} {x_seat + 0.52:.3f} 0 {z_seat + 0.44:.3f}"
            size="0.145" mass="{budget['mass_rider_torso']:.3f}"/>
      <geom name="mass_rider_helmet" class="mass_rider" type="sphere"
            pos="{x_seat + 0.66:.3f} 0 {z_seat + 0.54:.3f}"
            size="0.115" mass="{budget['mass_rider_helmet']:.3f}"/>
      <geom name="mass_rider_leg_l" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.02:.3f} 0.15 {z_seat + 0.08:.3f} {x_seat + 0.24:.3f} 0.22 {z_seat - 0.20:.3f}"
            size="0.068" mass="{budget['mass_rider_leg_l']:.3f}"/>
      <geom name="mass_rider_leg_r" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.02:.3f} -0.15 {z_seat + 0.08:.3f} {x_seat + 0.24:.3f} -0.22 {z_seat - 0.20:.3f}"
            size="0.068" mass="{budget['mass_rider_leg_r']:.3f}"/>
      <geom name="mass_rider_arm_l" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.44:.3f} 0.18 {z_seat + 0.40:.3f} {x_head - 0.28:.3f} {0.42 * p.bar_span_m:.3f} {p.bar_height_m - 0.02:.3f}"
            size="0.048" mass="{budget['mass_rider_arm_l']:.3f}"/>
      <geom name="mass_rider_arm_r" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.44:.3f} -0.18 {z_seat + 0.40:.3f} {x_head - 0.28:.3f} {-0.42 * p.bar_span_m:.3f} {p.bar_height_m - 0.02:.3f}"
            size="0.048" mass="{budget['mass_rider_arm_r']:.3f}"/>{visor_xml}
"""

    # Procedural teal + burnt-orange visuals (used only when sculpted .obj meshes are not attached)
    def _build_wheel_visual_xml(prefix: str, radius: float, width: float) -> str:
        ring_r_outer = radius * 0.78
        ring_r_inner = radius * 0.69
        rim_half_w = width * 0.42
        segs: List[str] = []
        n_seg = 12
        seg_len_o = (math.pi * ring_r_outer / n_seg) * 0.92
        seg_len_i = (math.pi * ring_r_inner / n_seg) * 0.90
        for i in range(n_seg):
            ang = 2.0 * math.pi * i / n_seg
            pitch = -ang + math.pi * 0.5
            cx_o, cz_o = ring_r_outer * math.cos(ang), ring_r_outer * math.sin(ang)
            cx_i, cz_i = ring_r_inner * math.cos(ang), ring_r_inner * math.sin(ang)
            for side_name, sy in (("l", rim_half_w), ("r", -rim_half_w)):
                # Outer electric-teal ring
                segs.append(
                    f'          <geom name="vis_{prefix}_ring_{side_name}_{i}" class="vis_teal_glow" '
                    f'type="capsule" pos="{cx_o:.4f} {sy:.4f} {cz_o:.4f}" '
                    f'euler="0 {pitch:.4f} 0" size="0.011 {seg_len_o:.4f}"/>'
                )
                # Inner burnt-orange core accent ring
                segs.append(
                    f'          <geom name="vis_{prefix}_oring_{side_name}_{i}" class="vis_burnt_orange" '
                    f'type="capsule" pos="{cx_i:.4f} {sy * 0.84:.4f} {cz_i:.4f}" '
                    f'euler="0 {pitch:.4f} 0" size="0.008 {seg_len_i:.4f}"/>'
                )
        segs.append(
            f'          <geom name="vis_{prefix}_inner_core" class="vis_dark_metal" '
            f'type="cylinder" euler="{math.pi * 0.5:.6f} 0 0" '
            f'size="{radius * 0.63:.4f} {width * 0.22:.4f}"/>'
        )
        for i in range(4):
            ang = i * math.pi * 0.5
            mx = radius * 0.88 * math.cos(ang)
            mz = radius * 0.88 * math.sin(ang)
            segs.append(
                f'          <geom name="vis_{prefix}_tread_mk_{i}" class="vis_gunmetal_teal" '
                f'type="box" pos="{mx:.4f} 0 {mz:.4f}" euler="0 {-ang:.4f} 0" '
                f'size="0.025 {width * 0.48:.4f} 0.008"/>'
            )
        return "\n".join(segs)

    if use_meshes:
        chassis_vis_xml = _mesh_geoms_xml("chassis", "      ")
        front_steer_vis_xml = _mesh_geoms_xml("front_steer", "        ")
        front_fork_lower_vis_xml = _mesh_geoms_xml("front_fork_lower", "          ")
        front_wheel_vis_xml = _mesh_geoms_xml("front_wheel", "            ")
        rear_swingarm_vis_xml = _mesh_geoms_xml("rear_swingarm", "        ")
        rear_wheel_vis_xml = _mesh_geoms_xml("rear_wheel", "          ")
    else:
        chassis_vis_xml = f"""      <!-- ================================================================ -->
      <!-- PROCEDURAL VISUAL BODYWORK (Petrol-Teal Carbon + Burnt-Orange)   -->
      <!-- ================================================================ -->
      <geom name="vis_nose_upper" class="vis_teal_carbon" type="box"
            pos="1.10 0 0.74" euler="0 0.22 0" size="0.56 0.18 0.08"/>
      <geom name="vis_nose_beak" class="vis_teal_carbon" type="capsule"
            fromto="1.15 0 0.72 {p.nose_x_m - 0.04:.3f} 0 0.54" size="0.075"/>
      <geom name="vis_belly_core" class="vis_teal_matte" type="box"
            pos="0.00 0 {p.belly_clearance_m + 0.16:.3f}" size="0.72 0.13 0.14"/>
      <geom name="vis_flank_l" class="vis_teal_carbon" type="box"
            pos="0.10 0.21 0.54" euler="0.18 -0.06 0" size="0.86 0.06 0.16"/>
      <geom name="vis_flank_r" class="vis_teal_carbon" type="box"
            pos="0.10 -0.21 0.54" euler="-0.18 -0.06 0" size="0.86 0.06 0.16"/>
      <!-- Brushed slate-teal titanium structural frame chevrons -->
      <geom name="vis_chevron_fl" class="vis_gunmetal_teal" type="capsule"
            fromto="0.62 0.24 0.34 0.92 0.22 0.68" size="0.036"/>
      <geom name="vis_chevron_fr" class="vis_gunmetal_teal" type="capsule"
            fromto="0.62 -0.24 0.34 0.92 -0.22 0.68" size="0.036"/>
      <geom name="vis_chevron_rl" class="vis_gunmetal_teal" type="capsule"
            fromto="-0.74 0.24 0.44 -1.06 0.22 0.78" size="0.038"/>
      <geom name="vis_chevron_rr" class="vis_gunmetal_teal" type="capsule"
            fromto="-0.74 -0.24 0.44 -1.06 -0.22 0.78" size="0.038"/>
      <geom name="vis_tail_deck" class="vis_teal_carbon" type="box"
            pos="-1.12 0 0.84" euler="0 -0.04 0" size="0.52 0.15 0.05"/>
      <geom name="vis_seat_base" class="vis_seat" type="box"
            pos="-0.36 0 {p.seat_height_m - 0.03:.3f}" size="0.34 0.15 0.045"/>
      <geom name="vis_seat_bolster" class="vis_seat" type="box"
            pos="-0.68 0 {p.seat_height_m + 0.08:.3f}" euler="0 -0.58 0" size="0.14 0.15 0.04"/>
      <geom name="vis_js_nevaldi_badge_l" class="vis_badge" type="box"
            pos="0.12 0.278 0.52" size="0.22 0.004 0.024"/>
      <geom name="vis_js_nevaldi_badge_r" class="vis_badge" type="box"
            pos="0.12 -0.278 0.52" size="0.22 0.004 0.024"/>
      <!-- Electric-Teal DRL Nose Blades & Lower Sill Sweep -->
      <geom name="vis_light_nose_l" class="vis_teal_glow" type="capsule"
            fromto="1.08 0.16 0.68 {p.nose_x_m - 0.04:.3f} 0.06 0.55" size="0.014"/>
      <geom name="vis_light_nose_r" class="vis_teal_glow" type="capsule"
            fromto="1.08 -0.16 0.68 {p.nose_x_m - 0.04:.3f} -0.06 0.55" size="0.014"/>
      <geom name="vis_light_sill_l" class="vis_teal_glow" type="capsule"
            fromto="0.60 0.25 0.35 -0.62 0.25 0.48" size="0.012"/>
      <geom name="vis_light_sill_r" class="vis_teal_glow" type="capsule"
            fromto="0.60 -0.25 0.35 -0.62 -0.25 0.48" size="0.012"/>
      <!-- Burnt-Orange Chin Intake Vent Slashes, Seat Accent & Rear Tail Blade -->
      <geom name="vis_vent_orange_l" class="vis_burnt_orange" type="capsule"
            fromto="0.72 0.25 0.38 0.88 0.23 0.52" size="0.013"/>
      <geom name="vis_vent_orange_r" class="vis_burnt_orange" type="capsule"
            fromto="0.72 -0.25 0.38 0.88 -0.23 0.52" size="0.013"/>
      <geom name="vis_light_seat_l" class="vis_burnt_orange" type="capsule"
            fromto="-0.02 0.19 {p.seat_height_m + 0.02:.3f} -0.76 0.18 {p.seat_height_m + 0.16:.3f}" size="0.011"/>
      <geom name="vis_light_seat_r" class="vis_burnt_orange" type="capsule"
            fromto="-0.02 -0.19 {p.seat_height_m + 0.02:.3f} -0.76 -0.18 {p.seat_height_m + 0.16:.3f}" size="0.011"/>
      <geom name="vis_light_tail_l" class="vis_burnt_orange" type="capsule"
            fromto="-1.05 0.14 0.85 {p.tail_x_m + 0.04:.3f} 0.06 0.82" size="0.014"/>
      <geom name="vis_light_tail_r" class="vis_burnt_orange" type="capsule"
            fromto="-1.05 -0.14 0.85 {p.tail_x_m + 0.04:.3f} -0.06 0.82" size="0.014"/>
      <!-- Recessed Lift Station Duct Ring Visuals (Burnt-Orange Core + Electric-Teal Lip) -->
      <geom name="vis_duct_fl" class="vis_burnt_orange" type="cylinder"
            pos="{ls_fl[0]:.3f} {ls_fl[1]:.3f} {max(ls_fl[2], 0.38) - 0.05:.3f}" size="{lift_r * 0.74:.3f} 0.009"/>
      <geom name="vis_duct_fr" class="vis_burnt_orange" type="cylinder"
            pos="{ls_fr[0]:.3f} {ls_fr[1]:.3f} {max(ls_fr[2], 0.38) - 0.05:.3f}" size="{lift_r * 0.74:.3f} 0.009"/>
      <geom name="vis_duct_rl" class="vis_burnt_orange" type="cylinder"
            pos="{ls_rl[0]:.3f} {ls_rl[1]:.3f} {max(ls_rl[2], 0.38) - 0.05:.3f}" size="{lift_r * 0.74:.3f} 0.009"/>
      <geom name="vis_duct_rr" class="vis_burnt_orange" type="cylinder"
            pos="{ls_rr[0]:.3f} {ls_rr[1]:.3f} {max(ls_rr[2], 0.38) - 0.05:.3f}" size="{lift_r * 0.74:.3f} 0.009"/>"""

        front_steer_vis_xml = f"""        <geom name="vis_handlebar" class="vis_gunmetal_teal" type="capsule"
              fromto="-0.22 {0.48 * p.bar_span_m:.3f} {p.bar_height_m - z_head:.3f} -0.22 {-0.48 * p.bar_span_m:.3f} {p.bar_height_m - z_head:.3f}"
              size="0.022"/>
        <geom name="vis_upper_fork_l" class="vis_gunmetal_teal" type="capsule"
              fromto="0 0.14 0 {dx_head_to_axle * 0.65:.3f} 0.14 {dz_head_to_axle * 0.65:.3f}" size="0.028"/>
        <geom name="vis_upper_fork_r" class="vis_gunmetal_teal" type="capsule"
              fromto="0 -0.14 0 {dx_head_to_axle * 0.65:.3f} -0.14 {dz_head_to_axle * 0.65:.3f}" size="0.028"/>"""

        front_fork_lower_vis_xml = f"""          <geom name="vis_lower_fork_l" class="vis_dark_metal" type="capsule"
                fromto="0 0.14 0 {-dx_head_to_axle * 0.45:.3f} 0.14 {-dz_head_to_axle * 0.45:.3f}" size="0.024"/>
          <geom name="vis_lower_fork_r" class="vis_dark_metal" type="capsule"
                fromto="0 -0.14 0 {-dx_head_to_axle * 0.45:.3f} -0.14 {-dz_head_to_axle * 0.45:.3f}" size="0.024"/>"""

        front_wheel_vis_xml = _build_wheel_visual_xml("fw", p.front_wheel_radius_m, p.front_tyre_width_m)

        rear_swingarm_vis_xml = f"""        <geom name="vis_swingarm_l" class="vis_gunmetal_teal" type="capsule"
              fromto="0 0.18 0 {x_rear_pivot - p.rear_axle_x_m:.3f} 0.17 {z_rear_pivot - p.rear_wheel_radius_m:.3f}"
              size="0.032"/>
        <geom name="vis_swingarm_r" class="vis_gunmetal_teal" type="capsule"
              fromto="0 -0.18 0 {x_rear_pivot - p.rear_axle_x_m:.3f} -0.17 {z_rear_pivot - p.rear_wheel_radius_m:.3f}"
              size="0.032"/>"""

        rear_wheel_vis_xml = _build_wheel_visual_xml("rw", p.rear_wheel_radius_m, p.rear_tyre_width_m)

    # Tyre collider visual layer: group="3" when sculpted hubless wheel meshes are attached
    # (pure visibility flag; zero effect on mass, inertia, or road contact mechanics)
    tyre_group = "3" if use_meshes else "0"
    grade_rad = math.radians(ground_grade_deg)
    meshdir_attr = f' meshdir="{meshdir}"' if meshdir else ""
    texturedir_attr = f' texturedir="{texturedir}"' if texturedir else ""
    if texturedir:
        pbr_assets_xml = """    <!-- Distinct Petrol-Teal Carbon + Slate-Teal Gunmetal + Branding Decal PBR Textures -->
    <texture name="tex_teal_carbon" type="2d" file="teal_carbon_albedo.png"/>
    <texture name="tex_teal_matte" type="2d" file="teal_carbon_matte_albedo.png"/>
    <texture name="tex_gunmetal_teal" type="2d" file="gunmetal_teal_albedo.png"/>
    <texture name="tex_seat_alcantara" type="2d" file="alcantara_seat_albedo.png"/>
    <texture name="tex_tyre_rubber" type="2d" file="tyre_rubber_albedo.png"/>
    <texture name="tex_branding_decal" type="2d" file="branding_decal_vtx_nevaldi.png"/>
    <material name="mat_teal_carbon" texture="tex_teal_carbon" rgba="1.0 1.0 1.0 1.0" specular="0.58" shininess="0.68" reflectance="0.24"/>
    <material name="mat_teal_matte" texture="tex_teal_matte" rgba="1.0 1.0 1.0 1.0" specular="0.28" shininess="0.35" reflectance="0.08"/>
    <material name="mat_gunmetal_teal" texture="tex_gunmetal_teal" rgba="1.0 1.0 1.0 1.0" specular="0.72" shininess="0.78" reflectance="0.30"/>
    <material name="mat_teal_glow" rgba="0.00 0.90 0.80 1.0" emission="0.95" specular="0.85" shininess="0.90"/>
    <material name="mat_burnt_orange_glow" rgba="0.98 0.30 0.05 1.0" emission="1.00" specular="0.85" shininess="0.90"/>
    <!-- Legacy & neutral functional material slots -->
    <material name="mat_carbon" texture="tex_teal_carbon" rgba="1.0 1.0 1.0 1.0" specular="0.58" shininess="0.68" reflectance="0.24"/>
    <material name="mat_gunmetal" texture="tex_gunmetal_teal" rgba="1.0 1.0 1.0 1.0" specular="0.72" shininess="0.78" reflectance="0.30"/>
    <material name="mat_dark_metal" rgba="0.035 0.055 0.068 1.0" specular="0.32" shininess="0.42"/>
    <material name="mat_cyan_glow" rgba="0.00 0.90 0.80 1.0" emission="0.95" specular="0.85" shininess="0.90"/>
    <material name="mat_seat" texture="tex_seat_alcantara" rgba="1.0 1.0 1.0 1.0" specular="0.14" shininess="0.16"/>
    <material name="mat_tyre" texture="tex_tyre_rubber" rgba="1.0 1.0 1.0 1.0" specular="0.12" shininess="0.18"/>
    <material name="mat_rider" rgba="0.10 0.14 0.17 1.0" specular="0.25" shininess="0.25"/>
    <material name="mat_badge" texture="tex_branding_decal" rgba="1.0 1.0 1.0 1.0" emission="0.18" specular="0.82" shininess="0.82"/>"""
    else:
        pbr_assets_xml = """    <!-- Distinct Petrol-Teal Carbon + Slate-Teal Gunmetal + Electric-Teal & Burnt-Orange Glows -->
    <material name="mat_teal_carbon" rgba="0.045 0.245 0.295 1.0" specular="0.58" shininess="0.68" reflectance="0.24"/>
    <material name="mat_teal_matte" rgba="0.022 0.115 0.145 1.0" specular="0.28" shininess="0.35" reflectance="0.08"/>
    <material name="mat_gunmetal_teal" rgba="0.21 0.34 0.39 1.0" specular="0.72" shininess="0.78" reflectance="0.30"/>
    <material name="mat_teal_glow" rgba="0.00 0.90 0.80 1.0" emission="0.95" specular="0.85" shininess="0.90"/>
    <material name="mat_burnt_orange_glow" rgba="0.98 0.30 0.05 1.0" emission="1.00" specular="0.85" shininess="0.90"/>
    <!-- Legacy & neutral functional material slots -->
    <material name="mat_carbon" rgba="0.045 0.245 0.295 1.0" specular="0.58" shininess="0.68" reflectance="0.24"/>
    <material name="mat_gunmetal" rgba="0.21 0.34 0.39 1.0" specular="0.72" shininess="0.78" reflectance="0.30"/>
    <material name="mat_dark_metal" rgba="0.035 0.055 0.068 1.0" specular="0.32" shininess="0.42"/>
    <material name="mat_cyan_glow" rgba="0.00 0.90 0.80 1.0" emission="0.95" specular="0.85" shininess="0.90"/>
    <material name="mat_seat" rgba="0.07 0.10 0.11 1.0" specular="0.14" shininess="0.16"/>
    <material name="mat_tyre" rgba="0.055 0.065 0.075 1.0" specular="0.12" shininess="0.18"/>
    <material name="mat_rider" rgba="0.10 0.14 0.17 1.0" specular="0.25" shininess="0.25"/>
    <material name="mat_badge" rgba="0.72 0.88 0.90 1.0" emission="0.22" specular="0.82" shininess="0.82"/>"""

    contact_excludes_xml = ""
    if include_contact_excludes:
        contact_excludes_xml = """
  <!-- ==================================================================== -->
  <!-- INTERNAL MULTI-HOP KINEMATIC EXCLUSIONS (Preserve Hull-to-Ground!)   -->
  <!-- ==================================================================== -->
  <contact>
    <exclude body1="chassis" body2="front_wheel"/>
    <exclude body1="chassis" body2="rear_wheel"/>
    <exclude body1="chassis" body2="front_fork_lower"/>
    <exclude body1="chassis" body2="rear_swingarm"/>
    <exclude body1="front_steer" body2="front_wheel"/>
  </contact>
"""

    model_suffix = "visual" if use_meshes else "physics"
    xml = f"""<mujoco model="vtx_js_nevaldi_{p.profile_id}_{model_suffix}">
  <compiler angle="radian" coordinate="local" inertiafromgeom="true" autolimits="true"{meshdir_attr}{texturedir_attr}/>

  <!-- 400 Hz exact; density/viscosity=0 prevents MuJoCo built-in fluid drag on visual/internal geoms;
       physical directional CdA aerodynamic drag + crosswind is applied explicitly via mj_applyFT -->
  <option timestep="{p.dt:.6f}" gravity="0 0 {-p.gravity_mps2:.5f}"
          integrator="implicitfast" cone="elliptic" impratio="5"
          iterations="60" tolerance="1e-8" density="0" viscosity="0"/>

  <statistic extent="4.5" center="0 0 0.45"/>

  <visual>
    <headlight diffuse="0.65 0.72 0.78" ambient="0.28 0.33 0.38" specular="0.45 0.54 0.62"/>
    <rgba haze="0.03 0.07 0.09 1"/>
    <map znear="0.01" zfar="400"/>
    <global azimuth="140" elevation="-16" offwidth="1920" offheight="1080"/>
    <quality shadowsize="4096"/>
  </visual>

  <asset>
    <texture type="skybox" builtin="gradient" rgb1="0.03 0.08 0.11" rgb2="0.01 0.02 0.03"
             width="512" height="512"/>
    <texture name="tex_tarmac" type="2d" builtin="checker" rgb1="0.07 0.10 0.11" rgb2="0.10 0.13 0.15"
             mark="edge" markrgb="0.00 0.75 0.68" width="512" height="512"/>
    <material name="mat_tarmac" texture="tex_tarmac" texrepeat="250 250" texuniform="true"
              reflectance="0.16" specular="0.28" shininess="0.35"/>
{pbr_assets_xml}
    <material name="mat_collider" rgba="1.0 0.40 0.08 0.22"/>
    <material name="mat_mass_debug" rgba="0.15 0.90 0.45 0.20"/>{mesh_assets_xml}
  </asset>

  <default>
    <!-- Pure visual geoms: strictly zero mass, zero density, zero collision, group 0 -->
    <default class="vis_teal_carbon">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_teal_carbon"/>
    </default>
    <default class="vis_teal_matte">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_teal_matte"/>
    </default>
    <default class="vis_gunmetal_teal">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_gunmetal_teal"/>
    </default>
    <default class="vis_teal_glow">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_teal_glow"/>
    </default>
    <default class="vis_burnt_orange">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_burnt_orange_glow"/>
    </default>
    <default class="vis_carbon">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_teal_carbon"/>
    </default>
    <default class="vis_gunmetal">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_gunmetal_teal"/>
    </default>
    <default class="vis_dark_metal">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_dark_metal"/>
    </default>
    <default class="vis_cyan">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_teal_glow"/>
    </default>
    <default class="vis_seat">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_seat"/>
    </default>
    <default class="vis_badge">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_badge"/>
    </default>
    <default class="vis_tyre_mesh">
      <geom contype="0" conaffinity="0" mass="0" density="0" group="0" material="mat_tyre"/>
    </default>
    <!-- Mass-bearing internal packaging geoms: zero collision, group 2 -->
    <default class="mass_internal">
      <geom contype="0" conaffinity="0" group="2" material="mat_mass_debug"/>
    </default>
    <default class="mass_rider">
      <geom contype="0" conaffinity="0" group="{rider_group}" material="mat_rider"/>
    </default>
    <!-- Arch-clearing hull collision envelope: zero mass, live ground contact, group 3 -->
    <default class="hull_collider">
      <geom contype="1" conaffinity="1" mass="0" density="0" group="3" material="mat_collider"
            friction="0.45 0.01 0.005" solref="0.01 1.0" solimp="0.9 0.95 0.001"/>
    </default>
    <!-- Physical crowned pneumatic tyres: both mass-bearing and road-contacting -->
    <default class="tyre_collider">
      <geom contype="1" conaffinity="1" group="{tyre_group}" material="mat_tyre" condim="4"
            friction="1.20 0.018 0.006" solref="0.008 0.85" solimp="0.92 0.97 0.001"/>
    </default>
  </default>

  <worldbody>
    <light name="sun_main" pos="15 -12 30" dir="-0.3 0.2 -1.0" directional="true"
           diffuse="0.85 0.90 0.95" specular="0.48 0.54 0.62" castshadow="true"/>
    <light name="rim_teal" pos="-8 10 8" dir="0.5 -0.6 -0.5" directional="false"
           diffuse="0.10 0.45 0.50" specular="0.18 0.58 0.62"/>
    <light name="rim_orange" pos="6 8 4" dir="-0.4 -0.6 -0.3" directional="false"
           diffuse="0.38 0.16 0.06" specular="0.45 0.20 0.08"/>

    <!-- Road / Proving Ground Plane -->
    <geom name="ground" type="plane" pos="0 0 0" euler="0 {-grade_rad:.6f} 0"
          size="2500 2500 0.1" material="mat_tarmac" condim="4"
          friction="1.15 0.015 0.005" solref="0.008 0.90" solimp="0.92 0.97 0.001"/>

    <!-- Distance reference pylons along X axis -->
    <geom name="marker_0m" class="vis_teal_glow" type="box" pos="0 8.0 0.02" size="0.15 1.5 0.02"/>
    <geom name="marker_100m" class="vis_teal_glow" type="box" pos="100 8.0 0.02" size="0.15 1.5 0.02"/>
    <geom name="marker_250m" class="vis_teal_glow" type="box" pos="250 8.0 0.02" size="0.15 1.5 0.02"/>
    <geom name="marker_500m" class="vis_teal_glow" type="box" pos="500 8.0 0.02" size="0.15 1.5 0.02"/>

    <!-- ================================================================== -->
    <!-- VTX JS - NEVALDI CHASSIS (Datum: X forward, Y left, Z up on road)  -->
    <!-- ================================================================== -->
    <body name="chassis" pos="0 0 0">
      <freejoint name="root_free"/>

      <!-- Reference Sites: IMU, CG/Balance, Hover Vector Thrust, Lift Stations -->
      <site name="imu_site" pos="0 0 {p.seat_height_m:.3f}" size="0.025" rgba="1 0.8 0 0.8"/>
      <site name="cg_ref_site" pos="{p.assumed_loaded_cg_xyz_m[0]:.3f} 0 {p.assumed_loaded_cg_xyz_m[2]:.3f}"
            size="0.03" rgba="1 0.50 0.10 0.9"/>
      <site name="hover_thrust_site" pos="0 0 0.52" size="0.025" rgba="0.0 0.90 0.80 0.8"/>

      <!-- Four Independent Hover Lift Force Application Stations -->
      <site name="lift_fl" pos="{ls_fl[0]:.3f} {ls_fl[1]:.3f} {ls_fl[2]:.3f}" size="0.035" rgba="0.98 0.35 0.08 0.9"/>
      <site name="lift_fr" pos="{ls_fr[0]:.3f} {ls_fr[1]:.3f} {ls_fr[2]:.3f}" size="0.035" rgba="0.98 0.35 0.08 0.9"/>
      <site name="lift_rl" pos="{ls_rl[0]:.3f} {ls_rl[1]:.3f} {ls_rl[2]:.3f}" size="0.035" rgba="0.98 0.35 0.08 0.9"/>
      <site name="lift_rr" pos="{ls_rr[0]:.3f} {ls_rr[1]:.3f} {ls_rr[2]:.3f}" size="0.035" rgba="0.98 0.35 0.08 0.9"/>

      <!-- Four Downward Surface-Clearance Rangefinders (outside wheel tracks, +Z down) -->
      <site name="rf_fl" pos="{ls_fl[0]:.3f} {ls_fl[1]:.3f} {rf_z:.3f}" zaxis="0 0 -1" size="0.015" rgba="0.0 0.95 0.78 0.8"/>
      <site name="rf_fr" pos="{ls_fr[0]:.3f} {ls_fr[1]:.3f} {rf_z:.3f}" zaxis="0 0 -1" size="0.015" rgba="0.0 0.95 0.78 0.8"/>
      <site name="rf_rl" pos="{ls_rl[0]:.3f} {ls_rl[1]:.3f} {rf_z:.3f}" zaxis="0 0 -1" size="0.015" rgba="0.0 0.95 0.78 0.8"/>
      <site name="rf_rr" pos="{ls_rr[0]:.3f} {ls_rr[1]:.3f} {rf_z:.3f}" zaxis="0 0 -1" size="0.015" rgba="0.0 0.95 0.78 0.8"/>

      <!-- ================================================================ -->
      <!-- MASS-BEARING CHASSIS PACKAGING GEOMETRY (Inertia derived here)   -->
      <!-- ================================================================ -->
      <geom name="mass_monocoque" class="mass_internal" type="box"
            pos="0.08 0 0.62" size="0.98 0.16 0.16" mass="{budget['mass_monocoque']:.4f}"/>
      <geom name="mass_battery_pack" class="mass_internal" type="box"
            pos="0.06 0 0.36" size="0.58 0.13 0.11" mass="{budget['mass_battery_pack']:.3f}"/>
      <geom name="mass_rear_drivetrain" class="mass_internal" type="box"
            pos="-0.56 0 0.44" size="0.26 0.14 0.12" mass="{budget['mass_rear_drivetrain']:.3f}"/>
      <geom name="mass_lift_fl" class="mass_internal" type="cylinder"
            pos="{ls_fl[0]:.3f} {ls_fl[1]:.3f} {max(ls_fl[2], 0.38):.3f}"
            size="{lift_r:.3f} 0.055" mass="{budget['mass_lift_fl']:.3f}"/>
      <geom name="mass_lift_fr" class="mass_internal" type="cylinder"
            pos="{ls_fr[0]:.3f} {ls_fr[1]:.3f} {max(ls_fr[2], 0.38):.3f}"
            size="{lift_r:.3f} 0.055" mass="{budget['mass_lift_fr']:.3f}"/>
      <geom name="mass_lift_rl" class="mass_internal" type="cylinder"
            pos="{ls_rl[0]:.3f} {ls_rl[1]:.3f} {max(ls_rl[2], 0.38):.3f}"
            size="{lift_r:.3f} 0.055" mass="{budget['mass_lift_rl']:.3f}"/>
      <geom name="mass_lift_rr" class="mass_internal" type="cylinder"
            pos="{ls_rr[0]:.3f} {ls_rr[1]:.3f} {max(ls_rr[2], 0.38):.3f}"
            size="{lift_r:.3f} 0.055" mass="{budget['mass_lift_rr']:.3f}"/>
{rider_xml}
      <!-- ================================================================ -->
      <!-- ARCH-CLEARING HULL COLLISION ENVELOPE (Zero Tyre Self-Overlap)   -->
      <!-- ================================================================ -->
      <geom name="col_hull_belly" class="hull_collider" type="box"
            pos="{b_pos[0]:.3f} {b_pos[1]:.3f} {b_pos[2]:.3f}"
            size="{b_sz[0]:.3f} {b_sz[1]:.3f} {b_sz[2]:.3f}"/>
      <geom name="col_hull_upper" class="hull_collider" type="box"
            pos="{u_pos[0]:.3f} {u_pos[1]:.3f} {u_pos[2]:.3f}"
            size="{u_sz[0]:.3f} {u_sz[1]:.3f} {u_sz[2]:.3f}"/>
      <geom name="col_hull_nose" class="hull_collider" type="capsule"
            fromto="{n_ft[0]:.3f} {n_ft[1]:.3f} {n_ft[2]:.3f} {n_ft[3]:.3f} {n_ft[4]:.3f} {n_ft[5]:.3f}"
            size="{n_r:.3f}"/>
      <geom name="col_hull_tail" class="hull_collider" type="capsule"
            fromto="{t_ft[0]:.3f} {t_ft[1]:.3f} {t_ft[2]:.3f} {t_ft[3]:.3f} {t_ft[4]:.3f} {t_ft[5]:.3f}"
            size="{t_r:.3f}"/>

{chassis_vis_xml}

      <!-- ================================================================ -->
      <!-- FRONT STEERING ASSEMBLY, TELESCOPIC SUSPENSION & FRONT WHEEL     -->
      <!-- ================================================================ -->
      <body name="front_steer" pos="{x_head:.4f} 0 {z_head:.4f}">
        <joint name="j_steer" type="hinge" axis="{fork_axis_x:.6f} 0 {fork_axis_z:.6f}"
               limited="true" range="{-steer_lim_rad:.6f} {steer_lim_rad:.6f}" damping="6.0" armature="0.04"/>
        <geom name="mass_front_steer" class="mass_internal" type="box"
              pos="-0.08 0 0.04" size="0.14 {0.42 * p.bar_span_m:.3f} 0.08" mass="{budget['mass_front_steer']:.3f}"/>
{front_steer_vis_xml}

        <!-- Lower Telescopic Fork Slider (q=0 at nominal static sag) -->
        <body name="front_fork_lower" pos="{dx_head_to_axle:.4f} 0 {dz_head_to_axle:.4f}">
          <joint name="j_susp_front" type="slide" axis="{fork_axis_x:.6f} 0 {fork_axis_z:.6f}"
                 limited="true" range="-0.055 0.095"
                 stiffness="{k_susp_f:.1f}" damping="{c_susp_f:.1f}" springref="{springref_f:.5f}"/>
          <geom name="mass_front_fork_lower" class="mass_internal" type="box"
                pos="0 0 0.08" size="0.06 0.14 0.14" mass="{budget['mass_front_fork_lower']:.3f}"/>
{front_fork_lower_vis_xml}

          <!-- Front Wheel (Crowned Ellipsoid Collider + Hubless Visuals) -->
          <body name="front_wheel" pos="0 0 0">
            <joint name="j_front_wheel" type="hinge" axis="0 1 0" damping="0.005" armature="0.06"/>
            <geom name="col_front_tyre" class="tyre_collider" type="ellipsoid"
                  size="{p.front_wheel_radius_m:.4f} {0.5 * p.front_tyre_width_m:.4f} {p.front_wheel_radius_m:.4f}"
                  mass="{budget['col_front_tyre']:.3f}"/>
{front_wheel_vis_xml}
          </body>
        </body>
      </body>

      <!-- ================================================================ -->
      <!-- REAR SUSPENSION CARRIER & DRIVEN REAR WHEEL                      -->
      <!-- ================================================================ -->
      <body name="rear_swingarm" pos="{p.rear_axle_x_m:.4f} 0 {p.rear_wheel_radius_m:.4f}">
        <joint name="j_susp_rear" type="slide" axis="0 0 1"
               limited="true" range="-0.055 0.095"
               stiffness="{k_susp_r:.1f}" damping="{c_susp_r:.1f}" springref="{springref_r:.5f}"/>
        <geom name="mass_rear_swingarm" class="mass_internal" type="box"
              pos="0.28 0 0.02" size="0.30 0.18 0.06" mass="{budget['mass_rear_swingarm']:.3f}"/>
{rear_swingarm_vis_xml}

        <!-- Rear Driven Wheel (Crowned Ellipsoid Collider + Hubless Visuals) -->
        <body name="rear_wheel" pos="0 0 0">
          <joint name="j_rear_wheel" type="hinge" axis="0 1 0" damping="0.005" armature="0.08"/>
          <geom name="col_rear_tyre" class="tyre_collider" type="ellipsoid"
                size="{p.rear_wheel_radius_m:.4f} {0.5 * p.rear_tyre_width_m:.4f} {p.rear_wheel_radius_m:.4f}"
                mass="{budget['col_rear_tyre']:.3f}"/>
{rear_wheel_vis_xml}
        </body>
      </body>
    </body>
  </worldbody>
{contact_excludes_xml}
  <!-- ==================================================================== -->
  <!-- NATIVE ACTUATORS (Road Drive/Brake/Steer + 4 Spooled Hover Stations) -->
  <!-- ==================================================================== -->
  <actuator>
    <position name="act_steer" joint="j_steer" kp="1800" kv="110"
              ctrllimited="true" ctrlrange="{-steer_lim_rad:.6f} {steer_lim_rad:.6f}"
              forcelimited="true" forcerange="-380 380"/>

    <motor name="act_rear_drive" joint="j_rear_wheel" gear="1"
           ctrllimited="true" ctrlrange="{-p.rear_brake_max_torque_nm:.1f} {p.rear_motor_peak_torque_nm:.1f}"/>

    <motor name="act_front_brake" joint="j_front_wheel" gear="1"
           ctrllimited="true" ctrlrange="{-p.front_brake_max_torque_nm:.1f} {p.front_brake_max_torque_nm:.1f}"/>

    <!-- Explicit Bounded Low-Speed Balance Assist (N*m, strictly zeroed >= 6.0 m/s) -->
    <general name="act_balance_roll" site="cg_ref_site" gear="0 0 0 1 0 0"
             ctrllimited="true" ctrlrange="-450 450" gaintype="fixed" gainprm="1" biastype="none"/>

    <!-- Four Independent Spooled Hover Lift Force Stations (filterexact, tau = 0.06 s) -->
    <general name="act_lift_fl" site="lift_fl" gear="0 0 1 0 0 0"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="0 {p.max_station_thrust_n:.1f}"
             ctrllimited="true" ctrlrange="0 {p.max_station_thrust_n:.1f}"
             gaintype="fixed" gainprm="1" biastype="none"/>
    <general name="act_lift_fr" site="lift_fr" gear="0 0 1 0 0 0"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="0 {p.max_station_thrust_n:.1f}"
             ctrllimited="true" ctrlrange="0 {p.max_station_thrust_n:.1f}"
             gaintype="fixed" gainprm="1" biastype="none"/>
    <general name="act_lift_rl" site="lift_rl" gear="0 0 1 0 0 0"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="0 {p.max_station_thrust_n:.1f}"
             ctrllimited="true" ctrlrange="0 {p.max_station_thrust_n:.1f}"
             gaintype="fixed" gainprm="1" biastype="none"/>
    <general name="act_lift_rr" site="lift_rr" gear="0 0 1 0 0 0"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="0 {p.max_station_thrust_n:.1f}"
             ctrllimited="true" ctrlrange="0 {p.max_station_thrust_n:.1f}"
             gaintype="fixed" gainprm="1" biastype="none"/>

    <!-- Bounded Horizontal Hover Vector Drive & Yaw Control (zero in ROAD mode) -->
    <general name="act_hover_surge" site="hover_thrust_site" gear="1 0 0 0 0 0"
             dyntype="filterexact" dynprm="0.08"
             actlimited="true" actrange="-1200 1800"
             ctrllimited="true" ctrlrange="-1200 1800"
             gaintype="fixed" gainprm="1" biastype="none"/>
    <general name="act_hover_yaw" site="hover_thrust_site" gear="0 0 0 0 0 1"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="-350 350"
             ctrllimited="true" ctrlrange="-350 350"
             gaintype="fixed" gainprm="1" biastype="none"/>
  </actuator>

  <!-- ==================================================================== -->
  <!-- NATIVE SENSOR SUITE (IMU, Pose, 4 Surface Rangefinders, Joints)      -->
  <!-- ==================================================================== -->
  <sensor>
    <framepos name="sens_pos" objtype="site" objname="imu_site"/>
    <framequat name="sens_quat" objtype="site" objname="imu_site"/>
    <framelinvel name="sens_linvel" objtype="site" objname="imu_site"/>
    <frameangvel name="sens_angvel" objtype="site" objname="imu_site"/>
    <accelerometer name="sens_accel" site="imu_site"/>
    <gyro name="sens_gyro" site="imu_site"/>
    <rangefinder name="sens_rf_fl" site="rf_fl" cutoff="6.0"/>
    <rangefinder name="sens_rf_fr" site="rf_fr" cutoff="6.0"/>
    <rangefinder name="sens_rf_rl" site="rf_rl" cutoff="6.0"/>
    <rangefinder name="sens_rf_rr" site="rf_rr" cutoff="6.0"/>
    <jointpos name="sens_steer_pos" joint="j_steer"/>
    <jointpos name="sens_susp_f" joint="j_susp_front"/>
    <jointpos name="sens_susp_r" joint="j_susp_rear"/>
    <jointvel name="sens_wheel_f_vel" joint="j_front_wheel"/>
    <jointvel name="sens_wheel_r_vel" joint="j_rear_wheel"/>
  </sensor>
</mujoco>
"""
    return xml


def discover_visual_mesh_attachments(
    profile_id: str,
    mesh_dir: str,
    manifest: Optional[Dict[str, object]] = None,
) -> List[VisualMeshAttachment]:
    """
    Build the ordered list of sculpted per-body `.obj` attachments for `profile_id`
    from `asset_build_manifest.json` (if present) or by scanning `mesh_dir`.
    """
    import os

    known_bodies = (
        "front_fork_lower",
        "front_steer",
        "front_wheel",
        "rear_swingarm",
        "rear_wheel",
        "chassis",
    )

    attachments: List[VisualMeshAttachment] = []
    seen_files = set()

    # 1. Try reading explicit manifest entries if available
    if isinstance(manifest, dict):
        # Support multiple reasonable manifest layouts from blender-artist
        candidate_lists = []
        for key in ("mujoco_meshes", "visual_meshes", "obj_exports"):
            val = manifest.get(key)
            if isinstance(val, dict):
                prof_val = val.get(profile_id)
                if isinstance(prof_val, list):
                    candidate_lists.append(prof_val)
                elif isinstance(prof_val, dict):
                    for body_k, items in prof_val.items():
                        if isinstance(items, list):
                            for it in items:
                                if isinstance(it, dict):
                                    candidate_lists.append([{**it, "body": it.get("body", body_k)}])
                                elif isinstance(it, str):
                                    candidate_lists.append([{"body": body_k, "file": it}])
            elif isinstance(val, list):
                candidate_lists.append(val)
        profiles_map = manifest.get("profiles")
        if isinstance(profiles_map, dict) and isinstance(profiles_map.get(profile_id), dict):
            prof_obj = profiles_map[profile_id]
            for key in ("mujoco_meshes", "obj_meshes", "visual_meshes"):
                if isinstance(prof_obj.get(key), list):
                    candidate_lists.append(prof_obj[key])

        for clist in candidate_lists:
            for entry in clist:
                if not isinstance(entry, dict):
                    continue
                if entry.get("profile") and entry.get("profile") != profile_id:
                    continue
                raw_file = str(entry.get("file") or entry.get("filename") or entry.get("path") or "")
                if not raw_file.lower().endswith(".obj"):
                    continue
                fname = os.path.basename(raw_file)
                full_path = os.path.join(mesh_dir, fname)
                if not os.path.isfile(full_path) or fname in seen_files:
                    continue
                body = str(entry.get("body") or entry.get("mujoco_body") or "")
                if body not in known_bodies:
                    for kb in known_bodies:
                        if fname.startswith(kb + "_"):
                            body = kb
                            break
                if body not in known_bodies:
                    continue
                mat_hint = str(entry.get("material") or entry.get("mjcf_class") or fname)
                geom_class = (
                    mat_hint
                    if mat_hint.startswith("vis_")
                    else map_material_to_mjcf_class(mat_hint)
                )
                mesh_name = os.path.splitext(fname)[0]
                attachments.append(
                    VisualMeshAttachment(
                        body_name=body,
                        mesh_name=mesh_name,
                        file_rel=fname,
                        geom_class=geom_class,
                    )
                )
                seen_files.add(fname)

    # 2. Fallback / supplement: scan mesh_dir directly for any remaining *.obj files
    if os.path.isdir(mesh_dir):
        for fname in sorted(os.listdir(mesh_dir)):
            if not fname.lower().endswith(".obj") or fname in seen_files:
                continue
            body = ""
            for kb in known_bodies:
                if fname.startswith(kb + "_") or fname == f"{kb}.obj":
                    body = kb
                    break
            if not body:
                continue
            mesh_name = os.path.splitext(fname)[0]
            geom_class = map_material_to_mjcf_class(fname)
            attachments.append(
                VisualMeshAttachment(
                    body_name=body,
                    mesh_name=mesh_name,
                    file_rel=fname,
                    geom_class=geom_class,
                )
            )
            seen_files.add(fname)

    return attachments
