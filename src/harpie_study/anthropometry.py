"""14-segment Harpy-01 anthropometric model, mass properties, and simulation load screens.

Exact segment masses, rest joint centers, segment COMs and rotated local inertia tensors
are imported directly from the verified Harpy_01_Engineering_Pack.zip
(SHA-256 709262492d6e3381d511e32dd42c620e5aa868c4c3360209f652e050ebf41d7e) and transformed
orthogonally from Blendstra source axes (X=left, Y=posterior, Z=superior) to canonical
right-handed MuJoCo standing body axes (+X=anterior/chest, +Y=left, +Z=superior/head):
    R_src_to_body = [[0, -1, 0], [1, 0, 0], [0, 0, 1]], det = +1.
"""
from __future__ import annotations

from dataclasses import dataclass, replace
import math
import numpy as np

from .components import HarpieAirframeConfig, pod_mount_layout, wing_trapezoid_strips
from .environment import GRAVITY_M_S2, RHO_SL_KG_M3, isa_atmosphere


R_SRC_TO_BODY = np.array([[0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]], dtype=float)

# Exact transformed rest joint centers in canonical MuJoCo standing body frame (+X anterior, +Y left, +Z up)
REST_JOINT_CENTERS_BODY_M: dict[str, tuple[float, float, float]] = {
    "pelvis": (0.015597, 0.000000, 0.961060),
    "spine_02": (0.014885, 0.000000, 1.084013),
    "spine_03": (0.027005, -0.000010, 1.184606),
    "neck_01": (0.007140, -0.000001, 1.519152),
    "head": (0.017369, 0.000000, 1.636158),
    "upperarm_l": (0.015685, 0.181298, 1.450043),
    "lowerarm_l": (0.014202, 0.338412, 1.260042),
    "hand_l": (0.189719, 0.466141, 1.147674),
    "thigh_l": (0.013229, 0.120377, 0.935117),
    "calf_l": (0.034682, 0.171334, 0.483444),
    "foot_l": (-0.000983, 0.237300, 0.077769),
    "upperarm_r": (0.015685, -0.181298, 1.450043),
    "lowerarm_r": (0.014202, -0.338412, 1.260042),
    "hand_r": (0.189719, -0.466141, 1.147674),
    "thigh_r": (0.013229, -0.120377, 0.935117),
    "calf_r": (0.034682, -0.171334, 0.483444),
    "foot_r": (-0.000983, -0.237300, 0.077769),
}


@dataclass(frozen=True)
class HumanSegment:
    id: str
    mass_kg: float
    tissue_density_kg_m3: float  # Dempster/Clauser/NASA HIDH segment tissue density (for CB)
    com_body_m: tuple[float, float, float]
    fullinertia_body: tuple[float, float, float, float, float, float]  # Ixx, Iyy, Izz, Ixy, Ixz, Iyz

    @property
    def displaced_volume_m3(self) -> float:
        return self.mass_kg / self.tissue_density_kg_m3

    def inertia_matrix(self) -> np.ndarray:
        ixx, iyy, izz, ixy, ixz, iyz = self.fullinertia_body
        return np.array(
            [[ixx, ixy, ixz], [ixy, iyy, iyz], [ixz, iyz, izz]],
            dtype=float,
        )


# Exact 14-segment 85.0000 kg male de Leva (1996) / Harpy-01 anthropometric table.
# Tissue densities from NASA HIDH / Dempster (1955) / Clauser (1969): trunk ~1030 (lungs),
# head ~1110, limbs ~1070-1100 kg/m3.
HUMAN_SEGMENTS_85KG: tuple[HumanSegment, ...] = (
    HumanSegment("trunk", 36.9410, 1030.0, (0.014626, 0.000000, 1.228110), (1.443591, 1.256078, 0.383231, 0.000000, 0.000000, 0.000000)),
    HumanSegment("head_neck", 5.8990, 1110.0, (0.015685, 0.000000, 1.671426), (0.035798, 0.038684, 0.026549, 0.000000, 0.000000, 0.000000)),
    HumanSegment("upper_arm_l", 2.3035, 1070.0, (0.014829, 0.271984, 1.340374), (0.011373, 0.007437, 0.006191, 0.000030, -0.000037, 0.003259)),
    HumanSegment("forearm_l", 1.3770, 1130.0, (0.094483, 0.396835, 1.208645), (0.003657, 0.004671, 0.004921, -0.001900, 0.001671, 0.000973)),
    HumanSegment("thigh_l", 12.0360, 1050.0, (0.022014, 0.141244, 0.750157), (0.269286, 0.267073, 0.058496, -0.001132, 0.010035, 0.023835)),
    HumanSegment("shank_l", 3.6805, 1090.0, (0.019007, 0.200326, 0.305150), (0.039218, 0.037105, 0.007566, 0.000455, -0.002801, 0.004934)),
    HumanSegment("hand_l", 0.5185, 1160.0, (0.239012, 0.484546, 1.102593), (0.001101, 0.001056, 0.001103, -0.000176, 0.000431, -0.000023)),
    HumanSegment("foot_l", 1.1645, 1100.0, (0.114852, 0.237300, 0.045131), (0.001233, 0.004812, 0.005295, 0.000000, 0.000000, 0.000000)),
    HumanSegment("upper_arm_r", 2.3035, 1070.0, (0.014829, -0.271984, 1.340374), (0.011373, 0.007437, 0.006191, -0.000030, -0.000037, -0.003259)),
    HumanSegment("forearm_r", 1.3770, 1130.0, (0.094483, -0.396835, 1.208645), (0.003657, 0.004671, 0.004921, 0.001900, 0.001671, -0.000973)),
    HumanSegment("thigh_r", 12.0360, 1050.0, (0.022014, -0.141244, 0.750157), (0.269286, 0.267073, 0.058496, 0.001132, 0.010035, -0.023835)),
    HumanSegment("shank_r", 3.6805, 1090.0, (0.019007, -0.200326, 0.305150), (0.039218, 0.037105, 0.007566, -0.000455, -0.002801, -0.004934)),
    HumanSegment("hand_r", 0.5185, 1160.0, (0.239012, -0.484546, 1.102593), (0.001101, 0.001056, 0.001103, 0.000176, 0.000431, 0.000023)),
    HumanSegment("foot_r", 1.1645, 1100.0, (0.114852, -0.237300, 0.045131), (0.001233, 0.004812, 0.005295, 0.000000, 0.000000, 0.000000)),
)


def operator_segments(
    mass_kg: float = 85.0,
    trunk_density_kg_m3: float = 1030.0,
) -> tuple[HumanSegment, ...]:
    """Scale the reference rig at fixed stature and joint geometry."""
    if mass_kg == 85.0 and trunk_density_kg_m3 == 1030.0:
        return HUMAN_SEGMENTS_85KG
    if not (math.isfinite(mass_kg) and mass_kg > 0.0):
        raise ValueError("Operator mass must be positive and finite")
    if not (math.isfinite(trunk_density_kg_m3) and trunk_density_kg_m3 > 0.0):
        raise ValueError("Operator trunk density must be positive and finite")
    mass_scale = mass_kg / 85.0
    return tuple(
        replace(
            segment,
            mass_kg=mass_scale * segment.mass_kg,
            tissue_density_kg_m3=(
                trunk_density_kg_m3 if segment.id == "trunk" else segment.tissue_density_kg_m3
            ),
            fullinertia_body=tuple(mass_scale * value for value in segment.fullinertia_body),
        )
        for segment in HUMAN_SEGMENTS_85KG
    )


def operator_standing_cg_cb_inertia(
    mass_kg: float = 85.0,
    trunk_density_kg_m3: float = 1030.0,
) -> dict:
    """Compute exact 14-segment standing operator mass, CG, CB, volume & composite inertia."""
    segments = operator_segments(mass_kg, trunk_density_kg_m3)
    total_m = sum(s.mass_kg for s in segments)
    total_v = sum(s.displaced_volume_m3 for s in segments)
    cg = sum(s.mass_kg * np.array(s.com_body_m) for s in segments) / total_m
    cb = sum(s.displaced_volume_m3 * np.array(s.com_body_m) for s in segments) / total_v

    i_total = np.zeros((3, 3), dtype=float)
    for s in segments:
        r = np.array(s.com_body_m) - cg
        i_total += s.inertia_matrix() + s.mass_kg * (float(r @ r) * np.eye(3) - np.outer(r, r))

    eigvals = np.linalg.eigvalsh(i_total)
    return {
        "mass_kg": total_m,
        "displaced_volume_m3": total_v,
        "cg_body_m": cg.tolist(),
        "cb_body_m": cb.tolist(),
        "cb_minus_cg_body_m": (cb - cg).tolist(),
        "inertia_cg_body_kg_m2": i_total.tolist(),
        "principal_moments_kg_m2": eigvals.tolist(),
        "positive_definite": bool(np.all(eigvals > 0.0)),
    }


def compute_assembly_cg_and_cb(
    config: HarpieAirframeConfig,
    fuel_kg: float | None = None,
) -> dict:
    """Analytical standing-pose CG, CB, buoyancy force & volume audit for full Harpie assembly.

    Uses the exact same single-source-of-truth component layout as `spec_builder.py`,
    and uses the true 14-segment operator CB (`op['cb_body_m']`) for displaced air volume
    so analytical CG matches MuJoCo `data.subtree_com` to < 0.5 mm.
    """
    m_fuel = config.fuel_load_kg if fuel_kg is None else max(0.0, float(fuel_kg))
    op = operator_standing_cg_cb_inertia(config.operator_mass_kg, config.trunk_density_kg_m3)
    strips = wing_trapezoid_strips(config)
    pods = pod_mount_layout(config)

    tvc_each = config.tvc_hardware_mass_total_kg / len(pods)
    has_elevons = config.elevon_area_fraction > 0.0 and config.elevon_max_deg > 0.0
    el_info = strips["elevon"]
    sweep_te_rad = math.atan(
        math.tan(math.radians(config.wing_le_sweep_deg))
        - 2.0 * (config.wing_root_chord_m - config.wing_tip_chord_m) / config.wing_span_m
    )

    # Each entry: (label, mass_kg, displaced_vol_m3, cg_pos_body_m, cb_pos_body_m)
    items: list[tuple[str, float, float, np.ndarray, np.ndarray]] = [
        ("operator_14seg", op["mass_kg"], op["displaced_volume_m3"], np.array(op["cg_body_m"]), np.array(op["cb_body_m"])),
        ("exoskeleton_spine", config.exoskeleton_spine_mass_kg, 0.012, np.array([-0.14, 0.0, 1.15]), np.array([-0.14, 0.0, 1.15])),
        ("avionics_battery", config.avionics_battery_mass_kg, 0.004, np.array([-0.17, 0.0, 1.32]), np.array([-0.17, 0.0, 1.32])),
        ("ballistic_chute", config.ballistic_chute_mass_kg, 0.009, np.array([-0.22, 0.0, 1.24]), np.array([-0.22, 0.0, 1.24])),
        ("thermal_protection", config.thermal_protection_mass_kg, 0.014, np.array([-0.06, 0.0, 0.85]), np.array([-0.06, 0.0, 0.85])),
        ("fuel_system_dry", config.fuel_system_dry_mass_kg, 0.004, np.array([config.fuel_tank_x_body_m, 0.0, config.fuel_tank_z_body_m]), np.array([config.fuel_tank_x_body_m, 0.0, config.fuel_tank_z_body_m])),
        # Fuel bladder sits inside fixed dorsal fairing cavity; external displaced cavity volume is ~0.022 m3
        ("fuel_jet_a1", m_fuel, 0.022, np.array([config.fuel_tank_x_body_m, 0.0, config.fuel_tank_z_body_m]), np.array([config.fuel_tank_x_body_m, 0.0, config.fuel_tank_z_body_m])),
    ]

    for side_name, sign in (("left", 1.0), ("right", -1.0)):
        wing_pos = np.array([config.wing_dorsal_x_body_m, sign * config.y_mac_m, config.wing_ac_z_body_m - 0.04])
        m_panel = 0.5 * config.wing_total_mass_kg * (0.93 if has_elevons else 1.0)
        items.append((f"wing_{side_name}", m_panel, 0.050, wing_pos, wing_pos))
        if has_elevons:
            m_el = 0.5 * config.wing_total_mass_kg * 0.07
            el_com = np.array([
                config.wing_dorsal_x_body_m,
                sign * (el_info["y_mid_m"] - 0.5 * el_info["chord_m"] * math.sin(sweep_te_rad)),
                el_info["z_hinge_m"] - 0.5 * el_info["chord_m"] * math.cos(sweep_te_rad),
            ])
            items.append((f"elevon_{side_name}", m_el, 0.002, el_com, el_com))

    for pod in pods:
        spec = pod["spec"]
        pos = np.array(pod["pos"], dtype=float)
        vol_pod = (
            math.pi * (0.5 * spec.diameter_m) ** 2 * spec.length_m
            if config.arm_engine_id is None
            else (0.0045 if pod["name"].startswith("arm") else 0.0068)
        )
        m_core = spec.dry_mass_kg + 0.65 * tvc_each
        m_noz = 0.35 * tvc_each
        # Match the nozzle body's local -Z offset after neutral pitch and outward cant.
        cant = pod["cant_rad"]
        pitch = pod.get("neutral_pitch_rad", 0.0)
        noz_offset = np.array([
            0.04 * math.sin(pitch),
            0.04 * math.sin(cant) * math.cos(pitch),
            -0.50 * spec.length_m - 0.04 * math.cos(cant) * math.cos(pitch),
        ])
        noz_com = pos + noz_offset
        items.append((f"pod_{pod['name']}", m_core, 0.85 * vol_pod, pos, pos))
        items.append((f"nozzle_{pod['name']}", m_noz, 0.15 * vol_pod, noz_com, noz_com))

    total_m = sum(m for _, m, _, _, _ in items)
    total_v = sum(v for _, _, v, _, _ in items)
    cg = sum(m * p_cg for _, m, _, p_cg, _ in items) / total_m
    cb = sum(v * p_cb for _, _, v, _, p_cb in items) / total_v

    atm_2177 = isa_atmosphere(2177.0)
    return {
        "total_mass_kg": total_m,
        "fuel_mass_kg": m_fuel,
        "total_displaced_volume_m3": total_v,
        "cg_body_m": cg.tolist(),
        "cb_body_m": cb.tolist(),
        "cb_minus_cg_body_m": (cb - cg).tolist(),
        "sea_level_buoyancy_n": RHO_SL_KG_M3 * total_v * GRAVITY_M_S2,
        "cirque_2177m_buoyancy_n": atm_2177.density_kg_m3 * total_v * GRAVITY_M_S2,
    }


def evaluate_pilot_g_loads(
    specific_force_body_m_s2: np.ndarray,
) -> dict:
    """Convert body-frame specific force (a_inertial - g) to directional acceleration ratios.

    Body frame B: +X_B anterior (chest), +Y_B left, +Z_B superior (head).
    - Gx = +f_x / g: +Gx eyeballs-in (back-to-chest), -Gx eyeballs-out (chest-to-back, prone pullout!)
    - Gy = +f_y / g: lateral acceleration
    - Gz = +f_z / g: +Gz eyeballs-down (headward accel, G-LOC risk), -Gz eyeballs-up (redout risk)
    """
    gx = float(specific_force_body_m_s2[0]) / GRAVITY_M_S2
    gy = float(specific_force_body_m_s2[1]) / GRAVITY_M_S2
    gz = float(specific_force_body_m_s2[2]) / GRAVITY_M_S2
    g_mag = math.sqrt(gx * gx + gy * gy + gz * gz)
    # Game test limits only. Apply the more conservative bound to prone pullout (-Gx).
    within_operational_envelope = (-3.5 <= gx <= 4.5) and (-1.5 <= gz <= 3.5) and (abs(gy) <= 2.0)
    within_structural_limit = g_mag <= 6.0
    return {
        "gx": gx,
        "gy": gy,
        "gz": gz,
        "g_total": g_mag,
        "within_simulation_load_limits": within_operational_envelope,
        # Compatibility field used by the original study runner and flight summaries.
        "within_nasa_prone_operational_envelope": within_operational_envelope,
        "within_6g_structural_limit": within_structural_limit,
    }


# Reference joint posture targets in radians for MuJoCo actuator servos
# Joint sign conventions (defined in spec_builder.py):
# - shoulder_pitch: hinge about +Y_B; negative raises arms forward/overhead (+Z_B)
# - shoulder_abduct: hinge about +X_B; positive/negative abducts arms laterally
# - elbow_flex: hinge about +Y_B; negative flexes forearm forward/up
# - hip_pitch: hinge about +Y_B; negative flexes thighs forward (seated), positive extends back
# - knee_pitch: hinge about +Y_B; positive flexes shanks posteriorly
# - ankle_pitch: hinge about +Y_B; positive plantarflexes (points toes aft in prone dive!)
# - neck_pitch: hinge about -Y_B; positive extends head dorsally (-X_B) so visor looks forward (+Z_B) in prone flight!
POSTURE_LIBRARY_RAD: dict[str, dict[str, float]] = {
    "standing": {
        "neck_pitch": 0.0,
        "shoulder_pitch": 0.0,
        "shoulder_abduct": 0.0,
        "elbow_flex": 0.0,
        "hip_pitch": 0.0,
        "knee_pitch": 0.0,
        "ankle_pitch": 0.0,
    },
    "swan_dive": {
        "neck_pitch": math.radians(28.0),      # Look forward along flight path
        "shoulder_pitch": math.radians(-18.0), # Slight forward sweep
        "shoulder_abduct": math.radians(8.0),  # Slight outboard clearance
        "elbow_flex": math.radians(-20.0),     # Control-grip reach
        "hip_pitch": math.radians(8.0),        # Slight skydiver arch
        "knee_pitch": math.radians(12.0),      # Slight knee bend
        "ankle_pitch": math.radians(18.0),     # Pointed streamlined boots
    },
    "horizontal_prone": {
        "neck_pitch": math.radians(32.0),      # Eyes forward on horizon
        "shoulder_pitch": math.radians(-10.0), # Arms tucked along control grips
        "shoulder_abduct": math.radians(5.0),
        "elbow_flex": math.radians(-25.0),
        "hip_pitch": math.radians(4.0),        # Sleek streamlined prone body
        "knee_pitch": math.radians(8.0),
        "ankle_pitch": math.radians(20.0),
    },
}
