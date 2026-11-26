"""Procedural MuJoCo MjSpec authoring for the articulated Harpie wearable jet-wing & cliff test scene.

Follows MuJoCo Asset Construction Standards & MjSpec Editing guidelines strictly:
- Canonical right-handed SI frame (+X forward/anterior, +Y left, +Z up/superior, radians).
- Reusable asset spec (`build_harpie_asset_spec`) has semantic root body matching modelname at zero
  transform (`pos=[0,0,0], quat=[1,0,0,0]`) and NO `<freejoint/>`, with boots & skids flush at z=0.0 m.
- Explicit default classes: `visual` (group=2, contype=0, conaffinity=0, density=0, mass=0) and
  `collision` (group=3, contype=2, conaffinity=1, visible semi-transparent rgba alpha in [0.40, 0.55]).
- Complete 1:1 visual-to-collision coverage across all 28 bodies (swept 4-bay tapered wings, flush
  winglets, flush swept elevons, hands, fuel bladder, exoskeleton booms/skids, pods & C/SiC nozzles).
- Semantic aero/propulsion/IMU/CB sites in group=4 with visible semi-transparent rgba.
- Exact 14-segment de Leva (1996) / Harpy-01 anthropometric masses & inertia tensors on articulated
  human bodies, dynamic `fuel_tank` body, swept reflex wings with actuated elevons, and
  configuration-specific thrust-vectoring pods.
- Scene assembly (`build_harpie_scene_spec`) uses `scene.attach(asset_spec, frame=..., prefix=...)`
  after adding `<freejoint/>` in memory to the attached copy.
"""
from __future__ import annotations

import math
import mujoco
import numpy as np

from .anthropometry import (
    REST_JOINT_CENTERS_BODY_M,
    compute_assembly_cg_and_cb,
    operator_segments,
)
from .components import (
    ACTUATOR_CATALOG,
    HarpieAirframeConfig,
    harpie_mk2_ground_up_config,
    pod_mount_layout,
    wing_trapezoid_strips,
)
from .environment import CliffEnvironmentConfig, GRAVITY_M_S2, SIM_TIMESTEP_S, northwest_cirque_environment


def harpie_root_body_name(config: HarpieAirframeConfig) -> str:
    """Canonical semantic root body & model name for a Harpie variant."""
    return config.variant_id.replace("-", "_")


def _box_diaginertia(mass: float, hx: float, hy: float, hz: float) -> list[float]:
    lx, ly, lz = 2.0 * hx, 2.0 * hy, 2.0 * hz
    return [
        mass * (ly * ly + lz * lz) / 12.0,
        mass * (lx * lx + lz * lz) / 12.0,
        mass * (lx * lx + ly * ly) / 12.0,
    ]


def _cylinder_diaginertia(mass: float, radius: float, half_length: float) -> list[float]:
    length = 2.0 * half_length
    ixx = mass * (3.0 * radius * radius + length * length) / 12.0
    izz = 0.5 * mass * radius * radius
    return [ixx, ixx, izz]


def _combine_inertial_items(items: list[tuple[float, np.ndarray, np.ndarray]]) -> tuple[float, np.ndarray, list[float]]:
    """Combine multiple (mass, com_3, inertia_3x3_at_com) items via parallel-axis theorem.

    Returns (total_mass, composite_com, [Ixx, Iyy, Izz, Ixy, Ixz, Iyz]).
    """
    total_m = sum(m for m, _, _ in items)
    com = sum(m * c for m, c, _ in items) / total_m
    i_tot = np.zeros((3, 3), dtype=float)
    for m, c, imat in items:
        r = c - com
        i_tot += imat + m * (float(r @ r) * np.eye(3) - np.outer(r, r))
    full = [
        float(i_tot[0, 0]),
        float(i_tot[1, 1]),
        float(i_tot[2, 2]),
        float(i_tot[0, 1]),
        float(i_tot[0, 2]),
        float(i_tot[1, 2]),
    ]
    return total_m, com, full


def _quat_about_x(angle_rad: float) -> list[float]:
    return [math.cos(0.5 * angle_rad), math.sin(0.5 * angle_rad), 0.0, 0.0]


def _add_position_servo(
    spec: mujoco.MjSpec,
    name: str,
    joint_name: str,
    kp: float,
    kv: float,
    torque_limit_nm: float,
    ctrl_range: tuple[float, float],
) -> None:
    act = spec.add_actuator(
        name=name,
        target=joint_name,
        trntype=mujoco.mjtTrn.mjTRN_JOINT,
    )
    act.set_to_position(kp=kp, kv=kv)
    act.forcelimited = True
    act.forcerange = [-torque_limit_nm, torque_limit_nm]
    act.ctrllimited = True
    act.ctrlrange = [ctrl_range[0], ctrl_range[1]]


def build_harpie_asset_spec(config: HarpieAirframeConfig | None = None) -> mujoco.MjSpec:
    """Build reusable, standalone MuJoCo MjSpec for the articulated Harpie wearable jet-wing.

    Zero transform on root body (named identically to `spec.modelname`), NO `<freejoint/>`,
    boots and exoskeleton standing skids flush at z = 0.000 m.
    """
    cfg = harpie_mk2_ground_up_config() if config is None else config
    segments = {
        segment.id: segment
        for segment in operator_segments(cfg.operator_mass_kg, cfg.trunk_density_kg_m3)
    }
    pods = pod_mount_layout(cfg)
    concept_geometry = cfg.folded_width_target_m is not None
    root_name = harpie_root_body_name(cfg)
    spec = mujoco.MjSpec()
    spec.modelname = root_name
    spec.compiler.degree = False
    spec.compiler.autolimits = True
    spec.compiler.inertiafromgeom = mujoco.mjtInertiaFromGeom.mjINERTIAFROMGEOM_FALSE
    spec.compiler.balanceinertia = True

    # Default hierarchy matching MuJoCo asset standards
    root_cls = spec.default
    harpie_cls = spec.add_default("harpie", root_cls)
    harpie_cls.joint.damping = [0.25, 0.0, 0.0]
    harpie_cls.joint.armature = 0.015
    harpie_cls.joint.frictionloss = 0.02

    vis_cls = spec.add_default("visual", harpie_cls)
    vis_cls.geom.group = 2
    vis_cls.geom.contype = 0
    vis_cls.geom.conaffinity = 0
    vis_cls.geom.density = 0.0
    vis_cls.geom.mass = 0.0

    col_cls = spec.add_default("collision", harpie_cls)
    col_cls.geom.group = 3
    col_cls.geom.contype = 2
    col_cls.geom.conaffinity = 1
    col_cls.geom.condim = 4
    col_cls.geom.density = 0.0
    col_cls.geom.mass = 0.0
    col_cls.geom.friction = [0.90, 0.015, 0.003]
    col_cls.geom.solref = [0.008, 1.0]
    col_cls.geom.solimp = [0.95, 0.995, 0.001, 0.5, 2.0]
    col_cls.geom.rgba = [0.20, 0.75, 0.35, 0.45]

    # Materials (clean opaque visual PBR styling)
    spec.add_material(name="nomex_graphite", rgba=[0.14, 0.19, 0.23, 1.0], roughness=0.78, metallic=0.05)
    spec.add_material(name="t1100g_carbon", rgba=[0.10, 0.12, 0.14, 1.0], roughness=0.35, metallic=0.25)
    spec.add_material(name="im7_wing_shell", rgba=[0.84, 0.88, 0.89, 1.0], roughness=0.28, metallic=0.35)
    spec.add_material(name="aerospace_amber", rgba=[0.96, 0.55, 0.14, 1.0], roughness=0.38, metallic=0.20)
    spec.add_material(name="ti64_hardware", rgba=[0.56, 0.61, 0.65, 1.0], roughness=0.32, metallic=0.80)
    spec.add_material(name="csic_cmc_nozzle", rgba=[0.22, 0.21, 0.24, 1.0], roughness=0.55, metallic=0.45)
    spec.add_material(name="helmet_visor", rgba=[0.09, 0.20, 0.32, 1.0], roughness=0.12, metallic=0.70)

    # ---- ROOT BODY (semantic name matching modelname, zero pos/quat, NO freejoint!) ----
    # Carries human trunk (36.941 kg) + dorsal exoskeleton spine + avionics + ballistic chute + TPS + fuel hardware dry
    torso = spec.worldbody.add_body(name=root_name, pos=[0.0, 0.0, 0.0])
    trunk_seg = segments["trunk"]
    torso_items = [
        (trunk_seg.mass_kg, np.array(trunk_seg.com_body_m), trunk_seg.inertia_matrix()),
        (cfg.exoskeleton_spine_mass_kg, np.array([-0.14, 0.0, 1.15]), np.diag(_box_diaginertia(cfg.exoskeleton_spine_mass_kg, 0.08, 0.22, 0.36))),
        (cfg.avionics_battery_mass_kg, np.array([-0.17, 0.0, 1.32]), np.diag(_box_diaginertia(cfg.avionics_battery_mass_kg, 0.06, 0.14, 0.08))),
        (cfg.ballistic_chute_mass_kg, np.array([-0.22, 0.0, 1.24]), np.diag(_box_diaginertia(cfg.ballistic_chute_mass_kg, 0.09, 0.14, 0.14))),
        (cfg.thermal_protection_mass_kg, np.array([-0.06, 0.0, 0.85]), np.diag(_box_diaginertia(cfg.thermal_protection_mass_kg, 0.12, 0.20, 0.40))),
        (cfg.fuel_system_dry_mass_kg, np.array([cfg.fuel_tank_x_body_m, 0.0, cfg.fuel_tank_z_body_m]), np.diag(_box_diaginertia(cfg.fuel_system_dry_mass_kg, 0.09, 0.16, 0.22))),
    ]
    t_mass, t_com, t_full_i = _combine_inertial_items(torso_items)
    torso.mass = t_mass
    torso.ipos = t_com.tolist()
    torso.fullinertia = t_full_i

    # Torso visual & tightly matched collision geoms
    torso.add_geom(vis_cls, name="torso_chest_vis", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.015, 0.0, 0.98, 0.015, 0.0, 1.44], size=[0.175, 0.0, 0.0], material="nomex_graphite")
    torso.add_geom(col_cls, name="torso_chest_col", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.015, 0.0, 0.98, 0.015, 0.0, 1.44], size=[0.175, 0.0, 0.0])
    torso.add_geom(vis_cls, name="dorsal_spine_pack_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-0.17, 0.0, 1.18], size=[0.11, 0.21, 0.31], material="t1100g_carbon")
    torso.add_geom(col_cls, name="dorsal_spine_pack_col", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-0.17, 0.0, 1.18], size=[0.11, 0.21, 0.31], rgba=[0.25, 0.55, 0.90, 0.45])
    torso.add_geom(vis_cls, name="dorsal_fairing_accent_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-0.277, 0.0, 1.20], size=[0.004, 0.12, 0.22], material="aerospace_amber")
    if concept_geometry:
        hook_mount = [-0.19, 0.0, 1.49]
        hook_tip = [-0.19, 0.0, 1.61]
        torso.add_geom(vis_cls, name="zipline_hook_vis", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[*hook_mount, *hook_tip], size=[0.034, 0.0, 0.0], material="ti64_hardware")
        torso.add_geom(col_cls, name="zipline_hook_col", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[*hook_mount, *hook_tip], size=[0.034, 0.0, 0.0])
        torso.add_site(name="zipline_trolley_site", group=4, type=mujoco.mjtGeom.mjGEOM_SPHERE, pos=hook_tip, size=[0.026, 0.0, 0.0], rgba=[0.95, 0.55, 0.15, 0.45])
        torso.add_geom(vis_cls, name="chest_harness_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[0.181, 0.0, 1.17], size=[0.013, 0.13, 0.027], material="aerospace_amber")
        torso.add_geom(vis_cls, name="recovery_chute_enclosure_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-0.275, 0.0, 1.24], size=[0.024, 0.14, 0.125], material="t1100g_carbon")
        torso.add_geom(col_cls, name="recovery_chute_enclosure_col", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-0.275, 0.0, 1.24], size=[0.024, 0.14, 0.125])
        torso.add_geom(vis_cls, name="recovery_beacon_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-0.29, 0.13, 1.36], size=[0.018, 0.025, 0.026], material="aerospace_amber")

    # Rigid T1100G/Ti-6Al-4V exoskeleton standing skids (outboard of boots at y = +-0.345 m,
    # soles flush at z = 0.000 m, X-footprint [-0.28, +0.20] m centered on composite CG!)
    for side_name, sign in (("left", 1.0), ("right", -1.0)):
        torso.add_geom(vis_cls, name=f"exo_skid_rail_{side_name}_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-0.04, sign * 0.345, 0.024], size=[0.24, 0.026, 0.024], material="t1100g_carbon")
        torso.add_geom(col_cls, name=f"exo_skid_rail_{side_name}_col", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-0.04, sign * 0.345, 0.024], size=[0.24, 0.026, 0.024], rgba=[0.90, 0.80, 0.15, 0.55])
        torso.add_geom(vis_cls, name=f"exo_leg_boom_{side_name}_vis", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[-0.16, sign * 0.22, 0.92, -0.16, sign * 0.345, 0.048], size=[0.018, 0.0, 0.0], material="ti64_hardware")
        torso.add_geom(col_cls, name=f"exo_leg_boom_{side_name}_col", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[-0.16, sign * 0.22, 0.92, -0.16, sign * 0.345, 0.048], size=[0.018, 0.0, 0.0], rgba=[0.25, 0.55, 0.90, 0.45])

    # Semantic reference sites on torso (group=4, visible semi-transparent)
    torso.add_site(name="imu_hg4930_site", group=4, type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-0.16, 0.0, 1.30], size=[0.032, 0.025, 0.018], rgba=[0.95, 0.25, 0.25, 0.45])
    torso.add_site(name="fuselage_aero_cp", group=4, type=mujoco.mjtGeom.mjGEOM_SPHERE, pos=[-0.05, 0.0, 1.04], size=[0.04, 0.0, 0.0], rgba=[0.15, 0.80, 0.85, 0.40])
    cb_audit = compute_assembly_cg_and_cb(cfg)
    torso.add_site(name="buoyancy_cb_site", group=4, type=mujoco.mjtGeom.mjGEOM_SPHERE, pos=cb_audit["cb_body_m"], size=[0.04, 0.0, 0.0], rgba=[0.20, 0.60, 0.95, 0.45])

    # ---- DYNAMIC FUEL TANK BODY (welded child body on dorsal spine so fuel mass depletes cleanly) ----
    fuel_body = torso.add_body(name="fuel_tank", pos=[cfg.fuel_tank_x_body_m, 0.0, cfg.fuel_tank_z_body_m])
    m_fuel_init = max(cfg.fuel_load_kg, 1e-4)
    fuel_body.mass = m_fuel_init
    fuel_body.ipos = [0.0, 0.0, 0.0]
    fuel_body.inertia = _box_diaginertia(m_fuel_init, 0.075, 0.145, 0.195)
    fuel_body.add_geom(vis_cls, name="fuel_bladder_vis", type=mujoco.mjtGeom.mjGEOM_BOX, size=[0.075, 0.145, 0.195], material="aerospace_amber")
    fuel_body.add_geom(col_cls, name="fuel_bladder_col", type=mujoco.mjtGeom.mjGEOM_BOX, size=[0.075, 0.145, 0.195], rgba=[0.95, 0.55, 0.15, 0.45])

    # ---- HEAD & NECK (de Leva segment 2) ----
    # Axis [0, -1, 0]: positive neck_pitch extends head DORSALLY (-X_B) so visor looks FORWARD (+Z_B) in prone flight!
    neck_p = np.array(REST_JOINT_CENTERS_BODY_M["neck_01"])
    head_seg = segments["head_neck"]
    head_body = torso.add_body(name="head_neck", pos=neck_p.tolist())
    head_body.add_joint(name="neck_pitch", type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, -1.0, 0.0], range=[math.radians(-30.0), math.radians(50.0)], damping=[2.0, 0.0, 0.0], armature=0.02, frictionloss=0.02)
    head_body.mass = head_seg.mass_kg
    head_body.ipos = (np.array(head_seg.com_body_m) - neck_p).tolist()
    head_body.fullinertia = list(head_seg.fullinertia_body)
    helmet_half_height = 0.145
    if cfg.suited_height_target_m is not None:
        helmet_half_height = cfg.suited_height_target_m - neck_p[2] - 0.15
    head_body.add_geom(vis_cls, name="helmet_shell_vis", type=mujoco.mjtGeom.mjGEOM_ELLIPSOID, pos=[0.01, 0.0, 0.15], size=[0.135, 0.115, helmet_half_height], material="aerospace_amber")
    head_body.add_geom(vis_cls, name="helmet_visor_vis", type=mujoco.mjtGeom.mjGEOM_ELLIPSOID, pos=[0.08, 0.0, 0.15], size=[0.08, 0.095, 0.065], material="helmet_visor")
    head_body.add_geom(col_cls, name="helmet_col", type=mujoco.mjtGeom.mjGEOM_ELLIPSOID, pos=[0.02, 0.0, 0.15], size=[0.142, 0.115, helmet_half_height], rgba=[0.95, 0.55, 0.15, 0.45])
    _add_position_servo(spec, "act_neck_pitch", "neck_pitch", kp=60.0, kv=8.0, torque_limit_nm=35.0, ctrl_range=(math.radians(-30.0), math.radians(50.0)))

    # ---- ARTICULATED ARMS (upper_arm -> forearm -> hand, L & R) ----
    for side, sign in (("l", 1.0), ("r", -1.0)):
        p_sh = np.array(REST_JOINT_CENTERS_BODY_M[f"upperarm_{side}"])
        p_el = np.array(REST_JOINT_CENTERS_BODY_M[f"lowerarm_{side}"])
        p_wr = np.array(REST_JOINT_CENTERS_BODY_M[f"hand_{side}"])

        ua_seg = segments[f"upper_arm_{side}"]
        ua_body = torso.add_body(name=f"upper_arm_{side}", pos=p_sh.tolist())
        ua_body.add_joint(name=f"shoulder_pitch_{side}", type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 1.0, 0.0], range=[math.radians(-150.0), math.radians(45.0)], damping=[3.0, 0.0, 0.0], armature=0.03, frictionloss=0.02)
        ua_body.add_joint(name=f"shoulder_abduct_{side}", type=mujoco.mjtJoint.mjJNT_HINGE, axis=[sign, 0.0, 0.0], range=[math.radians(-20.0), math.radians(90.0)], damping=[3.0, 0.0, 0.0], armature=0.03, frictionloss=0.02)
        ua_body.mass = ua_seg.mass_kg
        ua_body.ipos = (np.array(ua_seg.com_body_m) - p_sh).tolist()
        ua_body.fullinertia = list(ua_seg.fullinertia_body)
        el_rel = p_el - p_sh
        ua_body.add_geom(vis_cls, name=f"upper_arm_{side}_vis", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.0, 0.0, 0.0, *el_rel.tolist()], size=[0.052, 0.0, 0.0], material="nomex_graphite")
        ua_body.add_geom(col_cls, name=f"upper_arm_{side}_col", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.0, 0.0, 0.0, *el_rel.tolist()], size=[0.052, 0.0, 0.0], rgba=[0.25, 0.55, 0.90, 0.45])
        _add_position_servo(spec, f"act_shoulder_pitch_{side}", f"shoulder_pitch_{side}", kp=85.0, kv=12.0, torque_limit_nm=65.0, ctrl_range=(math.radians(-150.0), math.radians(45.0)))
        _add_position_servo(spec, f"act_shoulder_abduct_{side}", f"shoulder_abduct_{side}", kp=75.0, kv=10.0, torque_limit_nm=55.0, ctrl_range=(math.radians(-20.0), math.radians(90.0)))

        fa_seg = segments[f"forearm_{side}"]
        fa_body = ua_body.add_body(name=f"forearm_{side}", pos=el_rel.tolist())
        fa_body.add_joint(name=f"elbow_flex_{side}", type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 1.0, 0.0], range=[math.radians(-135.0), math.radians(5.0)], damping=[2.0, 0.0, 0.0], armature=0.02, frictionloss=0.02)
        fa_body.mass = fa_seg.mass_kg
        fa_body.ipos = (np.array(fa_seg.com_body_m) - p_el).tolist()
        fa_body.fullinertia = list(fa_seg.fullinertia_body)
        wr_rel = p_wr - p_el
        fa_body.add_geom(vis_cls, name=f"forearm_{side}_vis", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.0, 0.0, 0.0, *wr_rel.tolist()], size=[0.042, 0.0, 0.0], material="nomex_graphite")
        fa_body.add_geom(col_cls, name=f"forearm_{side}_col", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.0, 0.0, 0.0, *wr_rel.tolist()], size=[0.042, 0.0, 0.0], rgba=[0.25, 0.55, 0.90, 0.45])
        if concept_geometry and side == "l":
            controller_pos = 0.82 * wr_rel + np.array([0.018, 0.023, 0.0])
            fa_body.add_geom(vis_cls, name="wrist_controller_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=controller_pos.tolist(), size=[0.040, 0.035, 0.026], material="aerospace_amber")
            fa_body.add_geom(col_cls, name="wrist_controller_col", type=mujoco.mjtGeom.mjGEOM_BOX, pos=controller_pos.tolist(), size=[0.040, 0.035, 0.026])
        _add_position_servo(spec, f"act_elbow_flex_{side}", f"elbow_flex_{side}", kp=60.0, kv=8.0, torque_limit_nm=45.0, ctrl_range=(math.radians(-135.0), math.radians(5.0)))

        ha_seg = segments[f"hand_{side}"]
        ha_body = fa_body.add_body(name=f"hand_{side}", pos=wr_rel.tolist())
        ha_body.mass = ha_seg.mass_kg
        ha_body.ipos = (np.array(ha_seg.com_body_m) - p_wr).tolist()
        ha_body.fullinertia = list(ha_seg.fullinertia_body)
        ha_body.add_geom(vis_cls, name=f"hand_{side}_vis", type=mujoco.mjtGeom.mjGEOM_SPHERE, pos=ha_body.ipos, size=[0.048, 0.0, 0.0], material="t1100g_carbon")
        ha_body.add_geom(col_cls, name=f"hand_{side}_col", type=mujoco.mjtGeom.mjGEOM_SPHERE, pos=ha_body.ipos, size=[0.048, 0.0, 0.0], rgba=[0.25, 0.55, 0.90, 0.45])

    # ---- ARTICULATED LEGS (thigh -> shank -> foot, L & R) ----
    for side, sign in (("l", 1.0), ("r", -1.0)):
        p_hip = np.array(REST_JOINT_CENTERS_BODY_M[f"thigh_{side}"])
        p_kn = np.array(REST_JOINT_CENTERS_BODY_M[f"calf_{side}"])
        p_an = np.array(REST_JOINT_CENTERS_BODY_M[f"foot_{side}"])

        th_seg = segments[f"thigh_{side}"]
        th_body = torso.add_body(name=f"thigh_{side}", pos=p_hip.tolist())
        th_body.add_joint(name=f"hip_pitch_{side}", type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 1.0, 0.0], range=[math.radians(-110.0), math.radians(25.0)], damping=[6.0, 0.0, 0.0], armature=0.06, frictionloss=0.02)
        th_body.mass = th_seg.mass_kg
        th_body.ipos = (np.array(th_seg.com_body_m) - p_hip).tolist()
        th_body.fullinertia = list(th_seg.fullinertia_body)
        kn_rel = p_kn - p_hip
        th_body.add_geom(vis_cls, name=f"thigh_{side}_vis", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.0, 0.0, 0.0, *kn_rel.tolist()], size=[0.082, 0.0, 0.0], material="nomex_graphite")
        th_body.add_geom(col_cls, name=f"thigh_{side}_col", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.0, 0.0, 0.0, *kn_rel.tolist()], size=[0.082, 0.0, 0.0], rgba=[0.20, 0.75, 0.35, 0.45])
        _add_position_servo(spec, f"act_hip_pitch_{side}", f"hip_pitch_{side}", kp=1400.0, kv=140.0, torque_limit_nm=260.0, ctrl_range=(math.radians(-110.0), math.radians(25.0)))

        sh_seg = segments[f"shank_{side}"]
        sh_body = th_body.add_body(name=f"shank_{side}", pos=kn_rel.tolist())
        sh_body.add_joint(name=f"knee_pitch_{side}", type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 1.0, 0.0], range=[math.radians(-5.0), math.radians(120.0)], damping=[4.0, 0.0, 0.0], armature=0.04, frictionloss=0.02)
        sh_body.mass = sh_seg.mass_kg
        sh_body.ipos = (np.array(sh_seg.com_body_m) - p_kn).tolist()
        sh_body.fullinertia = list(sh_seg.fullinertia_body)
        an_rel = p_an - p_kn
        sh_body.add_geom(vis_cls, name=f"shank_{side}_vis", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.0, 0.0, 0.0, *an_rel.tolist()], size=[0.056, 0.0, 0.0], material="nomex_graphite")
        sh_body.add_geom(col_cls, name=f"shank_{side}_col", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[0.0, 0.0, 0.0, *an_rel.tolist()], size=[0.056, 0.0, 0.0], rgba=[0.20, 0.75, 0.35, 0.45])
        _add_position_servo(spec, f"act_knee_pitch_{side}", f"knee_pitch_{side}", kp=1400.0, kv=140.0, torque_limit_nm=260.0, ctrl_range=(math.radians(-5.0), math.radians(120.0)))

        ft_seg = segments[f"foot_{side}"]
        ft_body = sh_body.add_body(name=f"foot_{side}", pos=an_rel.tolist())
        ft_body.add_joint(name=f"ankle_pitch_{side}", type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 1.0, 0.0], range=[math.radians(-25.0), math.radians(40.0)], damping=[2.0, 0.0, 0.0], armature=0.02, frictionloss=0.02)
        ft_body.mass = ft_seg.mass_kg
        ft_body.ipos = (np.array(ft_seg.com_body_m) - p_an).tolist()
        ft_body.fullinertia = list(ft_seg.fullinertia_body)
        sole_half_z = 0.5 * p_an[2]
        ft_body.add_geom(vis_cls, name=f"boot_{side}_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[0.0, 0.0, -sole_half_z], size=[0.180, 0.064, sole_half_z], material="t1100g_carbon")
        ft_body.add_geom(col_cls, name=f"boot_{side}_col", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[0.0, 0.0, -sole_half_z], size=[0.180, 0.064, sole_half_z], rgba=[0.90, 0.80, 0.15, 0.55])
        _add_position_servo(spec, f"act_ankle_pitch_{side}", f"ankle_pitch_{side}", kp=1200.0, kv=120.0, torque_limit_nm=220.0, ctrl_range=(math.radians(-25.0), math.radians(40.0)))

    # ---- SWEPT TAPERED REFLEX FLYING WING (4 contiguous swept bays/side + flush winglets + flush swept elevons) ----
    half_span = 0.5 * cfg.wing_span_m
    tan_le = math.tan(math.radians(cfg.wing_le_sweep_deg))
    c_r, c_t = cfg.wing_root_chord_m, cfg.wing_tip_chord_m
    tan_mid = tan_le - 0.5 * (c_r - c_t) / half_span
    tan_te = tan_le - (c_r - c_t) / half_span
    sweep_mid_rad = math.atan(tan_mid)
    sweep_te_rad = math.atan(tan_te)
    strips = wing_trapezoid_strips(cfg)
    el_info = strips["elevon"]
    has_elevons = cfg.elevon_area_fraction > 0.0 and cfg.elevon_max_deg > 0.0
    actuator = ACTUATOR_CATALOG[cfg.actuator_id]
    elev_lim = math.radians(cfg.elevon_max_deg)

    def _chord_at(y_abs: float) -> float:
        return c_r + (y_abs / half_span) * (c_t - c_r)

    def _z_le_at(y_abs: float) -> float:
        return cfg.wing_root_le_z_body_m - y_abs * tan_le

    # 4 spanwise bays per half-wing following exact taper & sweep, trimmed ahead of elevon on bays 2 & 3
    bay_defs = [
        ("b0", 0.00, 0.27, False),
        ("b1", 0.25, 0.53, False),
        ("b2", 0.51, 0.77, has_elevons),
        ("b3", 0.75, 1.00, has_elevons),
    ]

    for side_name, sign in (("left", 1.0), ("right", -1.0)):
        wing_com = np.array([cfg.wing_dorsal_x_body_m, sign * cfg.y_mac_m, cfg.wing_ac_z_body_m - 0.04])
        wing_body = torso.add_body(name=f"wing_{side_name}", pos=wing_com.tolist())
        m_panel = 0.5 * cfg.wing_total_mass_kg * (0.93 if has_elevons else 1.0)
        wing_body.mass = m_panel
        wing_body.ipos = [0.0, 0.0, 0.0]
        wing_body.inertia = _box_diaginertia(m_panel, 0.045, 0.5 * half_span, 0.5 * cfg.mac_m)

        for bay_tag, f0, f1, trim_for_elevon in bay_defs:
            y0, y1 = f0 * half_span, f1 * half_span
            y_mid = 0.5 * (y0 + y1)
            dy = y1 - y0
            c_loc = _chord_at(y_mid)
            chord_used = c_loc * (1.0 - cfg.elevon_area_fraction) if trim_for_elevon else c_loc
            z_mid = _z_le_at(y_mid) - 0.5 * chord_used
            # Slight overlap along span eliminates ray gaps between adjacent swept bays
            hy_box = 0.5 * (dy / max(math.cos(sweep_mid_rad), 0.5)) + 0.008
            hz_box = 0.5 * chord_used * math.cos(sweep_mid_rad)
            bay_pos = [0.0, sign * y_mid - wing_com[1], z_mid - wing_com[2]]
            bay_quat = _quat_about_x(-sign * sweep_mid_rad)
            wing_body.add_geom(
                vis_cls,
                name=f"wing_{side_name}_{bay_tag}_vis",
                type=mujoco.mjtGeom.mjGEOM_BOX,
                pos=bay_pos,
                quat=bay_quat,
                size=[0.034, hy_box, hz_box],
                material="im7_wing_shell",
            )
            wing_body.add_geom(
                col_cls,
                name=f"wing_{side_name}_{bay_tag}_col",
                type=mujoco.mjtGeom.mjGEOM_BOX,
                pos=bay_pos,
                quat=bay_quat,
                size=[0.036, hy_box, hz_box],
                rgba=[0.25, 0.55, 0.90, 0.42],
            )

        # Carbon leading-edge / main box spar accent strip running cleanly along quarter-chord sweep
        tan_c4 = tan_le - 0.25 * (c_r - c_t) / half_span
        sweep_c4_rad = math.atan(tan_c4)
        y_sp_mid = 0.5 * half_span
        z_sp_mid = _z_le_at(y_sp_mid) - 0.28 * _chord_at(y_sp_mid)
        wing_body.add_geom(
            vis_cls,
            name=f"wing_{side_name}_spar_vis",
            type=mujoco.mjtGeom.mjGEOM_BOX,
            pos=[0.0, sign * y_sp_mid - wing_com[1], z_sp_mid - wing_com[2]],
            quat=_quat_about_x(-sign * sweep_c4_rad),
            size=[0.0355, 0.49 * half_span / math.cos(sweep_c4_rad), 0.055],
            material="t1100g_carbon",
        )

        # Flush Tip Winglet (attached directly to wingtip at y = +-half_span, full tip chord + collider!)
        tip_y_rel = sign * half_span - wing_com[1]
        tip_z_mid = _z_le_at(half_span) - 0.5 * c_t
        tip_z_rel = tip_z_mid - wing_com[2]
        wl_hx = 0.11 if cfg.winglet_area_each_m2 >= 0.08 else 0.06
        wl_hz = 0.48 * c_t
        wing_body.add_geom(vis_cls, name=f"winglet_{side_name}_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-wl_hx + 0.02, tip_y_rel, tip_z_rel], size=[wl_hx, 0.014, wl_hz], material="aerospace_amber")
        wing_body.add_geom(col_cls, name=f"winglet_{side_name}_col", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-wl_hx + 0.02, tip_y_rel, tip_z_rel], size=[wl_hx, 0.014, wl_hz], rgba=[0.95, 0.55, 0.15, 0.45])
        wing_body.add_site(name=f"winglet_{side_name}_site", group=4, type=mujoco.mjtGeom.mjGEOM_BOX, pos=[-wl_hx + 0.02, tip_y_rel, tip_z_rel], size=[0.04, 0.015, 0.06], rgba=[0.95, 0.55, 0.15, 0.40])

        # Exact area-weighted inner & outer trapezoidal aerodynamic center sites (matches analytical MAC c/4 < 1 mm)
        for strip_key in ("in", "out"):
            st = strips["inner" if strip_key == "in" else "outer"]
            pos_rel = [0.0, sign * st["y_ac_m"] - wing_com[1], st["z_ac_m"] - wing_com[2]]
            wing_body.add_site(
                name=f"wing_ac_{side_name}_{strip_key}",
                group=4,
                type=mujoco.mjtGeom.mjGEOM_SPHERE,
                pos=pos_rel,
                size=[0.035, 0.0, 0.0],
                rgba=[0.15, 0.80, 0.85, 0.40],
            )

        # Flush Swept Actuated Elevon child body on trailing edge of outer strip (with visual + collision box!)
        if has_elevons:
            el_half_c = 0.5 * el_info["chord_m"]
            el_half_b = 0.5 * el_info["span_m"] / max(math.cos(sweep_te_rad), 0.5)
            el_body = wing_body.add_body(
                name=f"elevon_{side_name}",
                pos=[0.0, sign * el_info["y_mid_m"] - wing_com[1], el_info["z_hinge_m"] - wing_com[2]],
                quat=_quat_about_x(-sign * sweep_te_rad),
            )
            # Axis [0, -1, 0]: positive angle rotates trailing edge (-Z_B) ventrally (+X_B = TE down)
            el_body.add_joint(
                name=f"elevon_{side_name}_hinge",
                type=mujoco.mjtJoint.mjJNT_HINGE,
                axis=[0.0, -1.0, 0.0],
                range=[-elev_lim, elev_lim],
                damping=[0.4, 0.0, 0.0],
                armature=0.005,
                frictionloss=0.02,
            )
            m_el = 0.5 * cfg.wing_total_mass_kg * 0.07
            el_body.mass = m_el
            el_body.ipos = [0.0, 0.0, -el_half_c]
            el_body.inertia = _box_diaginertia(m_el, 0.016, el_half_b, el_half_c)
            el_body.add_geom(vis_cls, name=f"elevon_{side_name}_vis", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[0.0, 0.0, -el_half_c], size=[0.016, el_half_b, el_half_c], material="aerospace_amber")
            el_body.add_geom(col_cls, name=f"elevon_{side_name}_col", type=mujoco.mjtGeom.mjGEOM_BOX, pos=[0.0, 0.0, -el_half_c], size=[0.016, el_half_b, el_half_c], rgba=[0.95, 0.55, 0.15, 0.48])
            _add_position_servo(
                spec,
                name=f"act_elevon_{side_name}",
                joint_name=f"elevon_{side_name}_hinge",
                kp=120.0,
                kv=8.0,
                torque_limit_nm=actuator.peak_torque_nm,
                ctrl_range=(-elev_lim, elev_lim),
            )

    # ---- VECTORED-THRUST PODS AND 2-AXIS GIMBAL NOZZLES ----
    tvc_mass_each = cfg.tvc_hardware_mass_total_kg / len(pods)
    tvc_p_lim = max(math.radians(cfg.tvc_pitch_limit_deg), 1e-4)
    tvc_y_lim = max(math.radians(cfg.tvc_yaw_limit_deg), 1e-4)

    for pod in pods:
        pod_name = pod["name"]
        eng_spec = pod["spec"]
        pod_pos = list(pod["pos"])
        cant_rad = pod["cant_rad"]
        strut_root = list(pod["strut_root"])

        torso.add_geom(vis_cls, name=f"strut_{pod_name}_vis", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[*strut_root, *pod_pos], size=[0.018, 0.0, 0.0], material="ti64_hardware")
        torso.add_geom(col_cls, name=f"strut_{pod_name}_col", type=mujoco.mjtGeom.mjGEOM_CAPSULE, fromto=[*strut_root, *pod_pos], size=[0.018, 0.0, 0.0], rgba=[0.25, 0.55, 0.90, 0.45])

        pod_body = torso.add_body(name=f"pod_{pod_name}", pos=pod_pos)
        m_engine_core = eng_spec.dry_mass_kg + 0.65 * tvc_mass_each
        pod_body.mass = m_engine_core
        pod_body.ipos = [0.0, 0.0, 0.0]
        pod_body.inertia = _cylinder_diaginertia(m_engine_core, 0.5 * eng_spec.diameter_m, 0.5 * eng_spec.length_m)
        pod_body.add_geom(vis_cls, name=f"engine_{pod_name}_vis", type=mujoco.mjtGeom.mjGEOM_CYLINDER, size=[0.5 * eng_spec.diameter_m, 0.45 * eng_spec.length_m, 0.0], material="ti64_hardware")
        pod_body.add_geom(col_cls, name=f"engine_{pod_name}_col", type=mujoco.mjtGeom.mjGEOM_CYLINDER, size=[0.5 * eng_spec.diameter_m, 0.45 * eng_spec.length_m, 0.0], rgba=[0.95, 0.55, 0.15, 0.45])

        # 2-axis C/SiC CMC Thrust-Vectoring Nozzle child body at aft exit of engine
        nozzle_z_rel = -0.50 * eng_spec.length_m
        pitch = pod.get("neutral_pitch_rad", 0.0)
        cx, sx, _, _ = _quat_about_x(cant_rad)
        cy, sy = math.cos(0.5 * pitch), -math.sin(0.5 * pitch)
        nozzle_quat = [cx * cy, sx * cy, cx * sy, sx * sy]
        noz_body = pod_body.add_body(name=f"nozzle_{pod_name}", pos=[0.0, 0.0, nozzle_z_rel], quat=nozzle_quat)
        # Joint 1: tvc_pitch about [0, -1, 0]: positive delta tilts thrust (+Z_B) dorsally (-X_B = +e_U)
        noz_body.add_joint(name=f"tvc_pitch_{pod_name}", type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, -1.0, 0.0], range=[-tvc_p_lim, tvc_p_lim], damping=[0.25, 0.0, 0.0], armature=0.008, frictionloss=0.02)
        # Joint 2: tvc_yaw about [-1, 0, 0]: positive delta tilts thrust (+Z_B) leftward (+Y_B = +e_L)
        noz_body.add_joint(name=f"tvc_yaw_{pod_name}", type=mujoco.mjtJoint.mjJNT_HINGE, axis=[-1.0, 0.0, 0.0], range=[-tvc_y_lim, tvc_y_lim], damping=[0.25, 0.0, 0.0], armature=0.008, frictionloss=0.02)
        m_noz = 0.35 * tvc_mass_each
        noz_body.mass = m_noz
        noz_body.ipos = [0.0, 0.0, -0.04]
        noz_body.inertia = _cylinder_diaginertia(m_noz, 0.42 * eng_spec.diameter_m, 0.05)
        noz_body.add_geom(vis_cls, name=f"nozzle_{pod_name}_vis", type=mujoco.mjtGeom.mjGEOM_CYLINDER, pos=[0.0, 0.0, -0.04], size=[0.42 * eng_spec.diameter_m, 0.055, 0.0], material="csic_cmc_nozzle")
        noz_body.add_geom(col_cls, name=f"nozzle_{pod_name}_col", type=mujoco.mjtGeom.mjGEOM_CYLINDER, pos=[0.0, 0.0, -0.04], size=[0.42 * eng_spec.diameter_m, 0.055, 0.0], rgba=[0.95, 0.55, 0.15, 0.45])
        # Nozzle exit site: local +Z axis is the exact instantaneous 3D thrust force direction!
        noz_body.add_site(name=f"nozzle_exit_{pod_name}", group=4, type=mujoco.mjtGeom.mjGEOM_CYLINDER, pos=[0.0, 0.0, -0.08], size=[0.035, 0.02, 0.0], rgba=[0.95, 0.25, 0.25, 0.45])

        _add_position_servo(spec, f"act_tvc_pitch_{pod_name}", f"tvc_pitch_{pod_name}", kp=140.0, kv=9.0, torque_limit_nm=actuator.peak_torque_nm, ctrl_range=(-tvc_p_lim, tvc_p_lim))
        _add_position_servo(spec, f"act_tvc_yaw_{pod_name}", f"tvc_yaw_{pod_name}", kp=140.0, kv=9.0, torque_limit_nm=actuator.peak_torque_nm, ctrl_range=(-tvc_y_lim, tvc_y_lim))

    # ---- SENSORS (Honeywell HG4930 IMU + live subtree COM) ----
    spec.add_sensor(name="imu_accel", type=mujoco.mjtSensor.mjSENS_ACCELEROMETER, objtype=mujoco.mjtObj.mjOBJ_SITE, objname="imu_hg4930_site")
    spec.add_sensor(name="imu_gyro", type=mujoco.mjtSensor.mjSENS_GYRO, objtype=mujoco.mjtObj.mjOBJ_SITE, objname="imu_hg4930_site")
    spec.add_sensor(name="imu_quat", type=mujoco.mjtSensor.mjSENS_FRAMEQUAT, objtype=mujoco.mjtObj.mjOBJ_SITE, objname="imu_hg4930_site")
    spec.add_sensor(name="imu_vel", type=mujoco.mjtSensor.mjSENS_VELOCIMETER, objtype=mujoco.mjtObj.mjOBJ_SITE, objname="imu_hg4930_site")
    spec.add_sensor(name="harpie_com", type=mujoco.mjtSensor.mjSENS_SUBTREECOM, objtype=mujoco.mjtObj.mjOBJ_BODY, objname=root_name)

    return spec


def _add_surveyed_terrain(scene: mujoco.MjSpec, env: CliffEnvironmentConfig) -> None:
    world = env.terrain_world
    assert world is not None
    lowest = float(world.heights.min())
    vertical_span = float(world.heights.max()) - lowest
    # MjSpec normalizes inline hfield data by its own extrema. The geom datum
    # and vertical size restore physical elevations in the compiled scene.
    scene.add_hfield(
        name="cirque_terrain", size=[world.half, world.half, vertical_span, 2.0],
        nrow=world.n, ncol=world.n, userdata=world.heights.ravel(),
    )
    scene.worldbody.add_geom(
        name="terrain", type=mujoco.mjtGeom.mjGEOM_HFIELD, hfieldname="cirque_terrain",
        pos=[0.0, 0.0, lowest], group=0, contype=1, conaffinity=2,
        condim=4, friction=[0.85, 0.015, 0.003], solref=[0.012, 1.0],
        solimp=[0.95, 0.999, 0.003, 0.5, 2.0], margin=0.001,
        material="cliff_rock",
    )
    for obstacle in env.survey_obstacles():
        kind = obstacle["kind"]
        if "motion" in obstacle or kind not in ("box", "cylinder"):
            raise ValueError(f"Unsupported Cirque obstacle {obstacle['id']}: {kind}")
        hx, hy, hz = obstacle["half"]
        shape = mujoco.mjtGeom.mjGEOM_BOX if kind == "box" else mujoco.mjtGeom.mjGEOM_CYLINDER
        scene.worldbody.add_geom(
            name=obstacle["id"], type=shape,
            pos=obstacle["center"], size=[hx, hy, hz] if kind == "box" else [hx, hz, 0.0],
            group=0, contype=1, conaffinity=2, condim=4,
            friction=[0.85, 0.015, 0.003], solref=[0.012, 1.0],
            solimp=[0.95, 0.999, 0.003, 0.5, 2.0], margin=0.001,
        )


def build_harpie_scene_spec(
    env: CliffEnvironmentConfig | None = None,
    config: HarpieAirframeConfig | None = None,
    spawn_pos_enu: tuple[float, float, float] | None = None,
    spawn_quat_wxyz: tuple[float, float, float, float] | None = None,
) -> mujoco.MjSpec:
    """Compose the full MuJoCo BASE-jump test scene via `MjSpec.attach()` with freejoint."""
    env_cfg = northwest_cirque_environment() if env is None else env
    air_cfg = harpie_mk2_ground_up_config() if config is None else config

    scene = mujoco.MjSpec()
    scene.modelname = f"{harpie_root_body_name(air_cfg)}_scene"
    scene.compiler.degree = False
    scene.compiler.autolimits = True
    scene.compiler.inertiafromgeom = mujoco.mjtInertiaFromGeom.mjINERTIAFROMGEOM_FALSE
    scene.compiler.balanceinertia = True

    scene.option.timestep = SIM_TIMESTEP_S
    scene.option.gravity = [0.0, 0.0, -GRAVITY_M_S2]
    scene.option.integrator = mujoco.mjtIntegrator.mjINT_IMPLICITFAST
    scene.option.cone = mujoco.mjtCone.mjCONE_ELLIPTIC
    scene.option.impratio = 10.0

    # Scene terrain & cliff materials
    scene.add_material(name="cliff_rock", rgba=[0.36, 0.40, 0.44, 1.0], roughness=0.90, metallic=0.02)
    scene.add_material(name="valley_floor", rgba=[0.28, 0.37, 0.28, 1.0], roughness=0.95, metallic=0.0)
    scene.add_material(name="ledge_top", rgba=[0.42, 0.47, 0.52, 1.0], roughness=0.85, metallic=0.05)

    # Lights for inspection / Studio viewing
    scene.worldbody.add_light(
        name="sun_light",
        pos=[env_cfg.ledge_center_xy_m[0] + 200.0, env_cfg.ledge_center_xy_m[1] - 150.0,
             env_cfg.ledge_top_z_m + 600.0],
        dir=[-0.3, 0.2, -0.9],
        type=mujoco.mjtLightType.mjLIGHT_DIRECTIONAL,
    )

    # The surveyed ledge uses the native surface coefficients. Only the
    # synthetic skidway overrides friction for the original slide experiment.
    surveyed = env_cfg.terrain_world is not None
    lx, ly = env_cfg.ledge_center_xy_m
    hx, hy = env_cfg.ledge_half_xy_m
    hz = 0.5 * env_cfg.ledge_thickness_m
    scene.worldbody.add_geom(
        name="launch_ledge",
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=[lx, ly, env_cfg.ledge_top_z_m - hz],
        size=[hx, hy, hz],
        contype=1,
        conaffinity=2,
        group=0,
        condim=4,
        priority=0 if surveyed else 1,
        friction=[0.85, 0.015, 0.003] if surveyed else [0.06, 0.005, 0.001],
        solref=[0.012, 1.0] if surveyed else [0.025, 1.0],
        solimp=[0.95, 0.999, 0.003, 0.5, 2.0] if surveyed else [0.9, 0.95, 0.001, 0.5, 2.0],
        margin=0.001 if surveyed else 0.0,
        material="ledge_top",
    )

    if surveyed:
        _add_surveyed_terrain(scene, env_cfg)
    else:
        # Synthetic backing and flat floor are kept out of the surveyed scene.
        assert env_cfg.cliff_face_x_m is not None
        cliff_h = env_cfg.ledge_top_z_m - env_cfg.ledge_thickness_m - env_cfg.valley_floor_z_m
        if cliff_h > 1.0:
            scene.worldbody.add_geom(
                name="cliff_massif",
                type=mujoco.mjtGeom.mjGEOM_BOX,
                pos=[env_cfg.cliff_face_x_m - 202.0, ly, env_cfg.valley_floor_z_m + 0.5 * cliff_h],
                size=[200.0, 800.0, 0.5 * cliff_h],
                contype=1,
                conaffinity=2,
                group=0,
                material="cliff_rock",
            )
        vx0, vx1 = env_cfg.valley_extent_x_m
        vy0, vy1 = env_cfg.valley_extent_y_m
        scene.worldbody.add_geom(
            name="valley_floor",
            type=mujoco.mjtGeom.mjGEOM_BOX,
            pos=[0.5 * (vx0 + vx1), 0.5 * (vy0 + vy1), env_cfg.valley_floor_z_m - 10.0],
            size=[0.5 * (vx1 - vx0), 0.5 * (vy1 - vy0), 10.0],
            contype=1,
            conaffinity=2,
            group=0,
            condim=4,
            friction=[0.90, 0.02, 0.005],
            material="valley_floor",
        )

    asset_spec = build_harpie_asset_spec(air_cfg)
    root_body = asset_spec.worldbody.first_body()
    root_body.add_freejoint(name="free")

    if spawn_pos_enu is None:
        spawn_pos_enu = (*env_cfg.launch_spawn_xy_m, env_cfg.ledge_top_z_m - 0.0001)
    if spawn_quat_wxyz is None:
        half_yaw = env_cfg.launch_heading_rad / 2.0
        spawn_quat_wxyz = (math.cos(half_yaw), 0.0, 0.0, math.sin(half_yaw))

    spawn_frame = scene.worldbody.add_frame(pos=spawn_pos_enu, quat=spawn_quat_wxyz)
    scene.attach(asset_spec, frame=spawn_frame, prefix="harpie_")
    return scene
