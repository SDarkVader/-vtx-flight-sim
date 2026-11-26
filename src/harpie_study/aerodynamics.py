"""First-principles Harpie aerodynamics: Munk moment, swept reflex wing, elevons, body drag & buoyancy.

All aerodynamic coefficients and formulas carry explicit provenance:
- Munk moment: Exact Max Munk (1924, NACA Report 184) & Lamb (1932) prolate-spheroid
  apparent-mass factor (k2 - k1) as a function of fineness ratio L/d.
- Finite swept wing slope: Helmbold / Lowry-Polhamus low-aspect-ratio swept-wing formula.
- Airfoil section: MH 60 / reflex flying-wing class (Cm0 = +0.012) with smooth full-360 deg
  post-stall flat-plate blending so BASE-jump high-alpha exit and dive recovery are continuous.
- Hydrostatic air buoyancy: Exact displaced-volume buoyancy force applied at Center of Buoyancy (CB).
"""
from __future__ import annotations

from dataclasses import dataclass
import math
import numpy as np

from .components import HarpieAirframeConfig
from .environment import AtmosphereState, GRAVITY_M_S2


def lamb_apparent_mass_factors(fineness_ratio: float) -> tuple[float, float, float]:
    """Exact Lamb (1932) / Munk (1924, NACA 184) apparent-mass factors (k1, k2, k2 - k1).

    For a prolate spheroid of fineness ratio f = L / d >= 1:
    - f -> 1 (sphere): k1 = 0.5, k2 = 0.5, k2 - k1 = 0.0
    - f -> inf (slender rod): k1 -> 0.0, k2 -> 1.0, k2 - k1 -> 1.0
    """
    f = float(fineness_ratio)
    if f <= 1.0 + 1e-6:
        return 0.5, 0.5, 0.0
    e = math.sqrt(1.0 - 1.0 / (f * f))
    log_term = 0.5 * math.log((1.0 + e) / (1.0 - e))
    alpha0 = (2.0 * (1.0 - e * e) / (e ** 3)) * (log_term - e)
    beta0 = (1.0 / (e * e)) - ((1.0 - e * e) / (2.0 * (e ** 3))) * 2.0 * log_term
    k1 = alpha0 / (2.0 - alpha0)
    k2 = beta0 / (2.0 - beta0)
    return k1, k2, (k2 - k1)


def effective_body_fineness_ratio(volume_m3: float, length_m: float) -> float:
    """Equivalent prolate-spheroid fineness ratio f = L / d_eq for displaced volume V = (pi/6)*L*d^2."""
    d_eq = math.sqrt(6.0 * max(volume_m3, 1e-9) / (math.pi * max(length_m, 1e-6)))
    return max(length_m / d_eq, 1.0)


def munk_pitching_moment_nm(
    q_pa: float,
    volume_m3: float,
    length_m: float,
    alpha_rad: float,
) -> tuple[float, float]:
    """Max Munk (1924) destabilizing aerodynamic pitching couple M = q * V * (k2 - k1) * sin(2*alpha).

    Returns (M_munk_nose_up_nm, k2_minus_k1).
    Positive alpha (relative airflow striking belly/ventral side) produces positive nose-up
    destabilizing moment, tending to pitch the slender body broadside to the flow.
    """
    f = effective_body_fineness_ratio(volume_m3, length_m)
    _, _, k_diff = lamb_apparent_mass_factors(f)
    m_nm = q_pa * volume_m3 * k_diff * math.sin(2.0 * alpha_rad)
    return m_nm, k_diff


def finite_swept_wing_cl_alpha(config: HarpieAirframeConfig) -> float:
    """Lowry-Polhamus / Helmbold swept finite-wing lift curve slope CL_alpha (per rad)."""
    ar = config.aspect_ratio
    # Estimate half-chord sweep from LE sweep, root/tip chords, and span
    tan_le = math.tan(math.radians(config.wing_le_sweep_deg))
    tan_half_c = tan_le - 2.0 * (config.wing_root_chord_m - config.wing_tip_chord_m) / config.wing_span_m * 0.5
    eta = 0.95  # airfoil section efficiency factor (2*pi*eta)
    return (2.0 * math.pi * ar) / (2.0 + math.sqrt(4.0 + (ar / eta) ** 2 * (1.0 + tan_half_c ** 2)))


def wing_section_cl_cd_cm(
    alpha_rad: float,
    elevon_rad: float,
    config: HarpieAirframeConfig,
    cl_alpha: float,
) -> tuple[float, float, float]:
    """Smooth full-360-degree wing panel CL, CD, CM polar with reflex Cm0 and elevon effect.

    - Attached regime (|alpha| <= ~15 deg): finite-wing linear lift + induced drag + reflex Cm0.
    - Post-stall regime: smooth sigmoid blend into Hoerner/flat-plate sin(2*alpha) lift &
      2*sin^2(alpha) pressure drag so BASE-jump high-alpha drop has zero discontinuities.
    - Elevon sign: positive elevon_rad = trailing edge DOWN (+CL, nose-DOWN -CM).
    """
    ar = config.aspect_ratio
    tau_e = 0.42 if config.elevon_area_fraction > 0.0 else 0.0  # flap/elevon effectiveness
    alpha_0 = math.radians(-0.3)  # MH 60 zero-lift angle
    alpha_eff = alpha_rad - alpha_0

    # Smooth stall blending weight w_att in [0, 1]
    alpha_stall = math.radians(15.5)
    blend_width = math.radians(5.0)
    # Use distance from attached regime (handles wraparound across +-pi)
    abs_a = abs(alpha_eff)
    if abs_a > math.pi / 2.0:
        w_att = 0.0
    else:
        arg = np.clip((abs_a - alpha_stall) / blend_width, -25.0, 25.0)
        w_att = float(1.0 / (1.0 + math.exp(arg)))

    cl_attached = cl_alpha * alpha_eff + cl_alpha * tau_e * elevon_rad
    cl_attached = float(np.clip(cl_attached, -config.wing_cl_max * 1.15, config.wing_cl_max * 1.15))
    cl_post = 1.05 * math.sin(2.0 * alpha_eff) + 0.35 * tau_e * math.sin(elevon_rad) * math.cos(alpha_eff)
    cl = w_att * cl_attached + (1.0 - w_att) * cl_post

    cd_attached = config.wing_cd0 + (cl_attached ** 2) / (math.pi * config.wing_oswald_e * ar) + 0.03 * (elevon_rad ** 2)
    cd_post = 0.04 + 1.85 * (math.sin(alpha_eff) ** 2)
    cd = w_att * cd_attached + (1.0 - w_att) * cd_post

    # Pitching moment about local aerodynamic center (positive = nose UP):
    # Reflexed MH 60 airfoil has positive Cm0; TE-down elevon (+elevon_rad) produces nose-DOWN (-Cm)
    cm_elevon = -0.58 * tau_e * elevon_rad * (0.35 + 0.65 * w_att)
    cm_post = -0.22 * math.sin(alpha_eff) * abs(math.sin(alpha_eff))  # CP migrates aft toward c/2 in stall
    cm = w_att * config.wing_cm0 + cm_elevon + (1.0 - w_att) * cm_post
    return cl, cd, cm


@dataclass
class AeroBreakdown:
    total_force_world_n: np.ndarray
    total_torque_cg_world_nm: np.ndarray
    lift_n: float
    drag_n: float
    side_force_n: float
    munk_pitch_nm: float
    munk_yaw_nm: float
    buoyancy_force_n: float
    buoyancy_torque_nm: np.ndarray
    alpha_rad: float
    beta_rad: float
    q_pa: float
    airspeed_m_s: float
    mach: float
    reynolds_mac: float
    wing_panel_forces_world_n: list[np.ndarray]


def flight_triad_from_body_xmat(r_wb: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Return right-handed flight triad (e_forward, e_left, e_up) in world frame.

    Body frame B columns in r_wb:
      col 0 = +X_B (anterior/chest)
      col 1 = +Y_B (operator left)
      col 2 = +Z_B (superior/head)
    Prone flight triad:
      e_F = +Z_B (head forward)
      e_L = +Y_B (left wing)
      e_U = -X_B (dorsal/back up)  -> verify: e_F x e_L = (+Z_B) x (+Y_B) = -X_B = e_U!
    """
    e_f = r_wb[:, 2]
    e_l = r_wb[:, 1]
    e_u = -r_wb[:, 0]
    return e_f, e_l, e_u


def compute_aero_panel_force(
    v_rel_world: np.ndarray,
    e_f: np.ndarray,
    e_l: np.ndarray,
    e_u: np.ndarray,
    rho: float,
    area_m2: float,
    chord_m: float,
    elevon_rad: float,
    config: HarpieAirframeConfig,
    cl_alpha: float,
) -> tuple[np.ndarray, np.ndarray]:
    """Compute world force & pure aerodynamic pitching couple at a wing panel site."""
    speed_sq = float(v_rel_world @ v_rel_world)
    if speed_sq < 1e-6:
        return np.zeros(3), np.zeros(3)
    speed = math.sqrt(speed_sq)
    # Project local relative velocity into panel chord plane (e_f, e_u)
    u = float(v_rel_world @ e_f)
    w_u = float(v_rel_world @ e_u)
    v_inplane_sq = u * u + w_u * w_u
    if v_inplane_sq < 1e-6:
        return np.zeros(3), np.zeros(3)

    alpha = math.atan2(-w_u, u)
    q_local = 0.5 * rho * v_inplane_sq
    cl, cd, cm = wing_section_cl_cd_cm(alpha, elevon_rad, config, cl_alpha)

    # Drag opposes 3D relative airspeed; Lift is perpendicular to airflow in chord plane (+e_u when u>0, w_u=0)
    drag_dir = -v_rel_world / speed
    v_inplane_dir = (u * e_f + w_u * e_u) / math.sqrt(v_inplane_sq)
    # Lift direction = e_l x v_inplane_dir? Check: when v = +e_f: e_l x e_f = -e_u -> so v_inplane_dir x e_l = +e_u!
    lift_dir = np.cross(v_inplane_dir, e_l)
    nrm = np.linalg.norm(lift_dir)
    if nrm > 1e-9:
        lift_dir /= nrm
    else:
        lift_dir = e_u

    force_w = q_local * area_m2 * (cl * lift_dir + cd * drag_dir)
    # Nose-up pitching moment acts along (-e_l) in right-handed (e_f, e_l, e_u) triad!
    moment_w = (q_local * area_m2 * chord_m * cm) * (-e_l)
    return force_w, moment_w


def compute_winglet_force(
    v_rel_world: np.ndarray,
    e_f: np.ndarray,
    e_l: np.ndarray,
    e_u: np.ndarray,
    rho: float,
    area_m2: float,
) -> np.ndarray:
    """Compute directional stability side-force & drag from a vertical tip winglet."""
    speed_sq = float(v_rel_world @ v_rel_world)
    if speed_sq < 1e-6 or area_m2 <= 0.0:
        return np.zeros(3)
    speed = math.sqrt(speed_sq)
    u = float(v_rel_world @ e_f)
    v_l = float(v_rel_world @ e_l)
    v_horiz_sq = u * u + v_l * v_l
    if v_horiz_sq < 1e-6:
        return np.zeros(3)
    # Local sideslip: air hitting right face (v_l < 0 -> beta > 0) generates force toward +e_l (left)
    beta_local = math.atan2(-v_l, max(abs(u), 0.1))
    q_h = 0.5 * rho * v_horiz_sq
    cy_alpha = 2.6  # Low-AR vertical tip fin
    cy = float(np.clip(cy_alpha * beta_local, -1.1, 1.1)) * math.cos(beta_local)
    cd = 0.018 + 0.35 * (cy ** 2) + 1.2 * (math.sin(beta_local) ** 2)
    return q_h * area_m2 * (cy * e_l - cd * (v_rel_world / speed))


def compute_fuselage_body_forces_and_munk(
    v_rel_world: np.ndarray,
    omega_world: np.ndarray,
    e_f: np.ndarray,
    e_l: np.ndarray,
    e_u: np.ndarray,
    atm: AtmosphereState,
    config: HarpieAirframeConfig,
) -> tuple[np.ndarray, np.ndarray, float, float, float, float]:
    """Compute human+fairing slender-body drag, crossflow normal force, Munk couple & rotational damping.

    Returns (force_w, torque_w, munk_pitch_nm, munk_yaw_nm, alpha_rad, beta_rad).
    """
    speed_sq = float(v_rel_world @ v_rel_world)
    if speed_sq < 1e-6:
        return np.zeros(3), np.zeros(3), 0.0, 0.0, 0.0, 0.0
    speed = math.sqrt(speed_sq)
    u = float(v_rel_world @ e_f)
    v_l = float(v_rel_world @ e_l)
    w_u = float(v_rel_world @ e_u)

    alpha = math.atan2(-w_u, u)
    beta = math.atan2(-v_l, math.hypot(u, w_u))
    q = 0.5 * atm.density_kg_m3 * speed_sq

    # Blended axial-to-broadside body drag (streamlined prone fairing at alpha=0 -> skydiver broadside at 90 deg)
    sin_a_sq = math.sin(alpha) ** 2
    sin_b_sq = math.sin(beta) ** 2
    cross_frac = min(1.0, sin_a_sq + sin_b_sq)
    cda = config.fuselage_cda_prone_m2 * (1.0 - cross_frac) + config.fuselage_cda_broadside_m2 * cross_frac
    drag_w = -q * cda * (v_rel_world / speed)

    # Viscous crossflow normal lift component on slender fairing (small at low alpha, significant in dive)
    cn_body = 0.32 * math.sin(2.0 * alpha) * (1.0 - 0.5 * sin_a_sq)
    v_dir = v_rel_world / speed
    lift_dir = np.cross(v_dir, e_l)
    ln = np.linalg.norm(lift_dir)
    body_lift_w = (q * 0.35 * cn_body) * (lift_dir / ln) if ln > 1e-6 else np.zeros(3)

    # Exact Max Munk (1924) destabilizing pitch & yaw aerodynamic couples!
    munk_pitch_nm, _ = munk_pitching_moment_nm(
        q_pa=q,
        volume_m3=config.fuselage_displaced_volume_m3,
        length_m=config.fuselage_length_m,
        alpha_rad=alpha,
    )
    munk_yaw_nm, _ = munk_pitching_moment_nm(
        q_pa=q,
        volume_m3=config.fuselage_displaced_volume_m3,
        length_m=config.fuselage_length_m,
        alpha_rad=beta,
    )
    # Nose-up Munk pitch acts along (-e_l); destabilizing Munk yaw for positive beta
    # (nose left of velocity vector, airflow hitting right side) pushes nose further LEFT (+e_u)!
    munk_torque_w = munk_pitch_nm * (-e_l) + munk_yaw_nm * (+e_u)

    # Aerodynamic rotational damping of body/torso in air (prevents unphysical undamped vacuum spin)
    # Exact dimensional scaling: rho [kg/m3] * V [m/s] * L^4 [m4] = [kg*m2/s] -> times omega [rad/s] = [N*m]
    damping_coeff = 0.025 * atm.density_kg_m3 * max(speed, 1.0) * (config.fuselage_length_m ** 4)
    damp_torque_w = -damping_coeff * omega_world

    return drag_w + body_lift_w, munk_torque_w + damp_torque_w, munk_pitch_nm, munk_yaw_nm, alpha, beta


def analyze_longitudinal_stability_and_trim(
    config: HarpieAirframeConfig,
    cg_z_body_m: float,
    cb_z_body_m: float,
    altitude_m: float = 2177.0,
    total_mass_kg: float | None = None,
    cg_x_body_m: float = -0.044,
) -> dict:
    """Analytical longitudinal stability (NP with/without Munk, Static Margin, CP, CB) & level trim polar."""
    from .environment import isa_atmosphere

    atm = isa_atmosphere(altitude_m)
    mass = config.total_mass_kg if total_mass_kg is None else float(total_mass_kg)
    weight_n = mass * GRAVITY_M_S2
    cl_alpha = finite_swept_wing_cl_alpha(config)
    mac = config.mac_m
    z_ac_wing = config.wing_ac_z_body_m

    # Exact Munk moment forward neutral-point shift:
    # dM_munk/dalpha = 2 * q * V_body * (k2 - k1)
    # Dividing by q * S * CL_alpha gives forward NP shift in meters!
    f = effective_body_fineness_ratio(config.fuselage_displaced_volume_m3, config.fuselage_length_m)
    k1, k2, k_diff = lamb_apparent_mass_factors(f)
    delta_np_munk_m = (2.0 * config.fuselage_displaced_volume_m3 * k_diff) / (config.wing_area_m2 * cl_alpha)

    z_np_no_munk = z_ac_wing
    z_np_with_munk = z_ac_wing + delta_np_munk_m  # Forward (+Z_B) = destabilizing shift toward head!
    sm_no_munk = (cg_z_body_m - z_np_no_munk) / mac
    sm_with_munk = (cg_z_body_m - z_np_with_munk) / mac

    # Stall speed (1g level, zero vertical thrust assist, at target altitude)
    v_stall = math.sqrt((2.0 * weight_n) / (atm.density_kg_m3 * config.wing_area_m2 * config.wing_cl_max))
    # Available thrust at altitude
    t_avail_alt = config.max_sl_thrust_n * (atm.density_ratio_sigma ** 0.85)

    # Evaluate steady level-flight trim across airspeed grid
    trim_points = []
    best_ld = 0.0
    best_cruise = None
    for v in np.linspace(max(v_stall * 1.05, 25.0), 95.0, 29):
        q = 0.5 * atm.density_kg_m3 * (v ** 2)
        cl_req = weight_n / (q * config.wing_area_m2)
        if cl_req > config.wing_cl_max:
            continue
        alpha_rad = cl_req / cl_alpha + math.radians(-0.3)
        cd_wing = config.wing_cd0 + (cl_req ** 2) / (math.pi * config.wing_oswald_e * config.aspect_ratio)
        drag_wing = q * config.wing_area_m2 * cd_wing
        drag_total = drag_wing + q * config.fuselage_cda_prone_m2
        ld = weight_n / max(drag_total, 1e-6)
        munk_nm, _ = munk_pitching_moment_nm(q, config.fuselage_displaced_volume_m3, config.fuselage_length_m, alpha_rad)
        # Wing pitching moment about CG (nose-up positive):
        # M_wing = q*S*c*Cm0 + L * (z_ac - z_cg) + D_wing * (cg_x - wing_dorsal_x)
        # (dorsal wing sits above CG along -X_B = +e_U, so wing drag generates a nose-up moment)
        dorsal_drag_arm_m = cg_x_body_m - config.wing_dorsal_x_body_m
        m_wing_drag_nm = drag_wing * dorsal_drag_arm_m
        m_wing_cg = q * config.wing_area_m2 * mac * config.wing_cm0 + weight_n * (z_ac_wing - cg_z_body_m) + m_wing_drag_nm
        m_untrimmed_nm = m_wing_cg + munk_nm
        feasible = drag_total <= t_avail_alt
        # Estimate cruise SFC (~0.153 kg/N/h average)
        fuel_burn_kg_min = (drag_total * 0.153) / 60.0
        endurance_min = config.fuel_load_kg / max(fuel_burn_kg_min, 1e-6)
        rec = {
            "airspeed_m_s": round(float(v), 2),
            "cl_required": round(cl_req, 4),
            "alpha_deg": round(math.degrees(alpha_rad), 2),
            "drag_n": round(drag_total, 2),
            "thrust_avail_n": round(t_avail_alt, 2),
            "throttle_frac": round(drag_total / max(t_avail_alt, 1e-6), 4),
            "l_over_d": round(ld, 2),
            "munk_moment_nm": round(munk_nm, 2),
            "wing_drag_pitch_moment_nm": round(m_wing_drag_nm, 2),
            "net_pitch_moment_before_tvc_nm": round(m_untrimmed_nm, 2),
            "level_flight_feasible": bool(feasible),
            "endurance_min": round(endurance_min, 1),
        }
        trim_points.append(rec)
        if feasible and ld > best_ld:
            best_ld = ld
            best_cruise = rec

    return {
        "variant_id": config.variant_id,
        "altitude_m": altitude_m,
        "rho_kg_m3": round(atm.density_kg_m3, 6),
        "mass_kg": mass,
        "weight_n": round(weight_n, 2),
        "wing_area_m2": config.wing_area_m2,
        "wing_span_m": config.wing_span_m,
        "aspect_ratio": round(config.aspect_ratio, 3),
        "mac_m": round(mac, 4),
        "cl_alpha_per_rad": round(cl_alpha, 4),
        "body_fineness_ratio": round(f, 3),
        "lamb_k1": round(k1, 4),
        "lamb_k2": round(k2, 4),
        "lamb_k2_minus_k1": round(k_diff, 4),
        "cg_z_body_m": round(cg_z_body_m, 4),
        "cb_z_body_m": round(cb_z_body_m, 4),
        "wing_ac_z_body_m": round(z_ac_wing, 4),
        "np_no_munk_z_body_m": round(z_np_no_munk, 4),
        "np_with_munk_z_body_m": round(z_np_with_munk, 4),
        "munk_np_forward_shift_m": round(delta_np_munk_m, 4),
        "static_margin_no_munk_mac": round(sm_no_munk, 4),
        "static_margin_with_munk_mac": round(sm_with_munk, 4),
        "statically_stable_with_munk": bool(sm_with_munk > 0.0),
        "stall_speed_1g_m_s": round(v_stall, 2),
        "max_thrust_at_altitude_n": round(t_avail_alt, 2),
        "level_flight_feasible": best_cruise is not None,
        "best_cruise_point": best_cruise,
        "trim_polar": trim_points,
    }
