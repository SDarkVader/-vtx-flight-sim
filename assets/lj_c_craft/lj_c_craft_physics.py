"""Real 6-DOF strip aerodynamics, twin-prop propulsion, and 8-station planing buoyancy
for LJ C-Craft in MuJoCo. Zero scripted flight paths or kinematic overrides.
"""

import json
import math
from pathlib import Path

import mujoco
import numpy as np


def build_test_scene(model_xml: Path, mode: str = "water") -> tuple[mujoco.MjModel, mujoco.MjData]:
    """Attach pure model.xml into a MuJoCo test scene (water | flight | runway) via MjSpec."""
    scene = mujoco.MjSpec()
    scene.modelname = f"{model_xml.parent.name}_{mode}_scene"
    scene.option.timestep = 0.0025  # 400 Hz exact solver step rate
    scene.option.gravity = [0.0, 0.0, -9.81]
    scene.option.integrator = mujoco.mjtIntegrator.mjINT_RK4
    # Keep visual near/far clip calibrated to aircraft scale (0.084 m .. 4200 m) even on 4 km amphibious ranges
    scene.stat.extent = 12.0
    scene.visual.map.znear = 0.007
    scene.visual.map.zfar = 350.0

    # Studio/outdoor sky & sun lighting
    sun = scene.worldbody.add_light()
    sun.name = "sun_key"
    sun.pos = [12.0, -10.0, 18.0]
    sun.dir = [-0.45, 0.35, -0.82]
    sun.diffuse = [0.95, 0.94, 0.90]
    sun.specular = [0.45, 0.45, 0.45]

    fill = scene.worldbody.add_light()
    fill.name = "sky_fill"
    fill.pos = [-10.0, 12.0, 10.0]
    fill.dir = [0.5, -0.5, -0.7]
    fill.diffuse = [0.35, 0.42, 0.50]

    # Checker texture & surface material
    tex = scene.add_texture()
    tex.name = "surface_tex"
    tex.type = mujoco.mjtTexture.mjTEXTURE_2D
    tex.builtin = mujoco.mjtBuiltin.mjBUILTIN_CHECKER
    tex.width = 512
    tex.height = 512
    if mode == "runway":
        tex.rgb1 = [0.22, 0.24, 0.26]
        tex.rgb2 = [0.26, 0.28, 0.30]
    else:
        tex.rgb1 = [0.02, 0.16, 0.24]
        tex.rgb2 = [0.03, 0.21, 0.30]

    mat = scene.add_material()
    mat.name = "surface_mat"
    mat.textures[mujoco.mjtTextureRole.mjTEXROLE_RGB] = "surface_tex"
    mat.texrepeat = [40.0, 40.0]
    mat.reflectance = 0.25 if mode != "runway" else 0.05
    mat.roughness = 0.25 if mode != "runway" else 0.85

    plane = scene.worldbody.add_geom()
    plane.name = "ground_or_water_plane"
    plane.type = mujoco.mjtGeom.mjGEOM_PLANE
    plane.size = [500.0, 500.0, 0.1]
    plane.material = "surface_mat"
    if mode == "full_mission":
        # Continuous amphibious test range:
        #   - Departure Runway 1: X in [-60, +420] m (hard concrete box flush at Z = 0.0)
        #   - Open Water Lagoon : X in (+420, +1650) m (buoyancy/planing active, visual water plane at Z = 0.0)
        #   - Arrival Runway 2  : X in [+1650, +3200] m (hard concrete box flush at Z = 0.0)
        plane.pos = [0.0, 0.0, 0.0]
        plane.size = [4000.0, 4000.0, 0.1]
        plane.contype = 0
        plane.conaffinity = 0

        # Departure concrete runway strip (Z top surface = 0.00 m)
        rwy1 = scene.worldbody.add_geom()
        rwy1.name = "runway_departure"
        rwy1.type = mujoco.mjtGeom.mjGEOM_BOX
        rwy1.pos = [180.0, 0.0, -0.50]
        rwy1.size = [240.0, 35.0, 0.50]
        rwy1.rgba = [0.22, 0.24, 0.27, 1.0]
        rwy1.contype = 1
        rwy1.conaffinity = 1
        rwy1.friction = [0.85, 0.02, 0.008]

        # Arrival concrete runway strip across the lagoon (X in [2200, 3800], Z top = 0.00 m)
        rwy2 = scene.worldbody.add_geom()
        rwy2.name = "runway_arrival"
        rwy2.type = mujoco.mjtGeom.mjGEOM_BOX
        rwy2.pos = [3000.0, 0.0, -0.50]
        rwy2.size = [800.0, 160.0, 0.50]
        rwy2.rgba = [0.22, 0.24, 0.27, 1.0]
        rwy2.contype = 1
        rwy2.conaffinity = 1
        rwy2.friction = [0.85, 0.02, 0.008]

        # Runway centerline markers for crisp visual speed reference
        for idx, cx in enumerate([20, 100, 180, 260, 340, 2300, 2500, 2700, 2900, 3100]):
            mk = scene.worldbody.add_geom()
            mk.name = f"rwy_mark_{idx}"
            mk.type = mujoco.mjtGeom.mjGEOM_BOX
            mk.pos = [float(cx), 0.0, 0.005]
            mk.size = [12.0, 0.6, 0.005]
            mk.rgba = [0.92, 0.94, 0.96, 1.0]
            mk.contype = 0
            mk.conaffinity = 0
    elif mode == "water":
        # Water surface is visual-only; actual buoyancy/hydrodynamics come from 8-station hull forces
        plane.pos = [0.0, 0.0, 0.0]
        plane.contype = 0
        plane.conaffinity = 0
        # Add deep seabed collision floor at z = -10 m as hard safety bound
        bed = scene.worldbody.add_geom()
        bed.name = "seabed"
        bed.type = mujoco.mjtGeom.mjGEOM_PLANE
        bed.pos = [0.0, 0.0, -10.0]
        bed.size = [500.0, 500.0, 0.1]
        bed.rgba = [0.02, 0.05, 0.08, 1.0]
    else:
        plane.pos = [0.0, 0.0, 0.0]
        plane.contype = 1
        plane.conaffinity = 1
        plane.friction = [0.85, 0.02, 0.008]

    # Attach pure asset model.xml with a root freejoint
    asset_spec = mujoco.MjSpec.from_file(str(model_xml))
    # Resolve meshdir relative to model_xml location so scene compiles from any cwd
    asset_spec.compiler.meshdir = str((model_xml.parent / "meshes").resolve())

    frame = scene.worldbody.add_frame()
    if mode == "flight":
        frame.pos = [0.0, 0.0, 15.0]
    elif mode in ("runway", "full_mission"):
        frame.pos = [0.0, 0.0, 0.90]
    else:
        frame.pos = [0.0, 0.0, 0.34]

    root_body = asset_spec.worldbody.first_body()
    attached = frame.attach_body(root_body, "", "")
    fj = attached.add_freejoint()
    fj.name = "airframe_freejoint"

    # Tracking chase camera attached to airframe
    cam = attached.add_camera()
    cam.name = "chase"
    cam.pos = [-7.5, -5.0, 2.4]
    cam.quat = [0.82, 0.25, -0.18, -0.48]

    model = scene.compile()
    data = mujoco.MjData(model)

    # Set initial physical state for the chosen test mode
    if mode == "flight":
        data.qvel[0] = 28.0  # 28 m/s airborne cruise (just above stall)
        # Pre-spin twin props to cruise RPM so thrust is immediately active
        for jname in ("prop_left_hinge", "prop_right_hinge"):
            dof = model.joint(jname).dofadr[0]
            data.qvel[dof] = 165.0
    elif mode in ("runway", "full_mission"):
        # Start with forward-raked locked 3-point gear extended and doors open on runway
        for jname, val in [
            ("gear_nose_hinge", 1.80),
            ("gear_main_left_hinge", 1.62),
            ("gear_main_right_hinge", 1.62),
            ("gear_door_left_hinge", 1.45),
            ("gear_door_right_hinge", 1.45),
        ]:
            qadr = model.joint(jname).qposadr[0]
            data.qpos[qadr] = val
            act_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, jname.replace("_hinge", ""))
            if act_id >= 0:
                data.ctrl[act_id] = val

    mujoco.mj_forward(model, data)
    return model, data


class AircraftPhysics:
    """Computes real aerodynamic, propulsion, and hydrodynamic forces from live MuJoCo state."""

    def __init__(self, model: mujoco.MjModel, spec_path: Path, enable_water: bool = True, water_x_bounds=None):
        self.model = model
        self.spec = json.loads(spec_path.read_text(encoding="utf-8"))
        self.dims = self.spec["dimensions"]
        self.aero = self.spec["aerodynamics"]
        self.buoy = self.spec["buoyancy"]
        self.enable_water = enable_water
        self.water_x_bounds = water_x_bounds  # optional (x_min, x_max) for mixed runway+lagoon scenes

        self.body_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, self.spec["name"])
        self.prop_l_site = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_SITE, "prop_left_site")
        self.prop_r_site = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_SITE, "prop_right_site")

        # Resolve joint addresses for reading REAL articulated deflections
        def _qpos_adr(jname):
            return model.joint(jname).qposadr[0]

        def _dof_adr(jname):
            return model.joint(jname).dofadr[0]

        self.q_ail_l = _qpos_adr("aileron_left_hinge")
        self.q_ail_r = _qpos_adr("aileron_right_hinge")
        self.q_flp_l = _qpos_adr("flap_left_hinge")
        self.q_flp_r = _qpos_adr("flap_right_hinge")
        self.q_elev = _qpos_adr("elevator_hinge")
        self.q_rud = _qpos_adr("rudder_hinge")
        self.dof_prop_l = _dof_adr("prop_left_hinge")
        self.dof_prop_r = _dof_adr("prop_right_hinge")

        self.stations = self.buoy["stations"]

    def _cl_with_stall(self, alpha: float, cl_offset: float, cl_max: float) -> float:
        """Linear lift curve with smooth post-stall break above alpha_stall_deg."""
        a_stall = math.radians(self.aero["alpha_stall_deg"])
        cl_lin = self.aero["cl0"] + self.aero["cl_alpha_per_rad"] * alpha + cl_offset
        if abs(alpha) <= a_stall:
            return float(np.clip(cl_lin, -1.2, cl_max))
        # Post-stall lift drop-off
        excess = abs(alpha) - a_stall
        decay = math.exp(-3.5 * excess)
        cl_peak = math.copysign(min(abs(cl_lin), cl_max), cl_lin)
        return float(cl_peak * (0.45 + 0.55 * decay))

    def step_forces(self, data: mujoco.MjData) -> dict:
        """Compute and write physical forces/torques into data.xfrc_applied[body_id]."""
        data.xfrc_applied[self.body_id, :] = 0.0

        pos_w = data.xpos[self.body_id]
        rot = data.xmat[self.body_id].reshape(3, 3)  # body -> world
        # Rigid-body velocity at body origin in world frame
        # cvel is [ang_vel_world (0:3), lin_vel_world (3:6)] around subtree com; use exact body-origin vel
        omega_w = data.cvel[self.body_id, 0:3]
        vel_com_w = data.cvel[self.body_id, 3:6]
        vel_b = rot.T @ vel_com_w   # [u_fwd, v_left, w_up]
        omega_b = rot.T @ omega_w   # [p_roll, q_pitch, r_yaw]
        u, v, w = float(vel_b[0]), float(vel_b[1]), float(vel_b[2])
        p, q_rate, r_rate = float(omega_b[0]), float(omega_b[1]), float(omega_b[2])

        force_b = np.zeros(3)
        torque_b = np.zeros(3)

        # ------------------------------------------------------------------
        # 1. THERMODYNAMICALLY CONSISTENT TWIN MOTOR-PROPELLER PROPULSION
        #    - Motor shaft actuator in model.xml: gear = 250 N*m, bearing damp = 0.04 N*m*s/rad
        #    - Aerodynamic blade load torque Q_aero = k_Q * omega^2 applied to data.qfrc_applied[dof]
        #      -> Steady state at ctrl=1.0: omega=240 rad/s, P_shaft = 60.0 kW/side (120 kW total)
        #    - Thrust bounded by BOTH actuator-disc static momentum AND useful power eta_p * P_aero / u!
        # ------------------------------------------------------------------
        data.qfrc_applied[self.dof_prop_l] = 0.0
        data.qfrc_applied[self.dof_prop_r] = 0.0

        w_l = float(data.qvel[self.dof_prop_l])
        w_r = float(data.qvel[self.dof_prop_r])
        w_max = float(self.aero["max_prop_omega_rads"])
        k_q = float(self.aero.get("prop_aero_kq_nm_per_rads2", 0.0041736))
        eta_max = float(self.aero.get("prop_max_efficiency", 0.82))
        t_static = float(self.aero["max_thrust_each_n"])
        b_bear = 0.04  # matches model.xml prop hinge damping

        # Apply real aerodynamic quadratic drag torque onto each spinning propeller shaft!
        q_aero_l = k_q * w_l * abs(w_l)
        q_aero_r = k_q * w_r * abs(w_r)
        data.qfrc_applied[self.dof_prop_l] = -q_aero_l
        data.qfrc_applied[self.dof_prop_r] = -q_aero_r

        # Actual shaft power & aero power consumed on each counter-rotating shaft
        tau_shaft_l = q_aero_l + b_bear * w_l
        tau_shaft_r = q_aero_r + b_bear * w_r
        p_aero_l = max(0.0, q_aero_l * max(0.0, w_l))
        p_aero_r = max(0.0, q_aero_r * max(0.0, w_r))
        p_shaft_l = max(0.0, tau_shaft_l * max(0.0, w_l))
        p_shaft_r = max(0.0, tau_shaft_r * max(0.0, w_r))

        u_ax = max(0.0, u)
        def _prop_thrust(w_pos: float, p_aero: float) -> float:
            if w_pos <= 0.5:
                return 0.0
            t_mom = t_static * ((w_pos / w_max) ** 2)
            t_pow = (eta_max * p_aero) / max(u_ax, 1.0) if u_ax > 1.0 else t_mom
            return float(min(t_mom, t_pow))

        thrust_l = _prop_thrust(max(0.0, w_l), p_aero_l)
        thrust_r = _prop_thrust(max(0.0, w_r), p_aero_r)

        prop_x = self.dims["prop_x_m"]
        prop_y = self.dims["prop_lateral_offset_m"]
        prop_z = self.dims["prop_z_m"]
        cant = math.radians(float(self.aero.get("thrust_cant_up_deg", 0.0)))
        t_tot = thrust_l + thrust_r
        t_x = t_tot * math.cos(cant)
        t_z = t_tot * math.sin(cant)
        force_b[0] += t_x
        force_b[2] += t_z
        # Differential thrust yaw moment: +Y left prop pushing +X produces -Z yaw (nose right)
        torque_b[2] += -(thrust_l - thrust_r) * math.cos(cant) * prop_y
        # Use ACTUAL assembled vehicle CoM (subtree_com in body frame) for exact thrust moment arm!
        com_b = rot.T @ (data.subtree_com[self.body_id] - pos_w)
        torque_b[1] += t_x * (prop_z - float(com_b[2])) - t_z * (prop_x - float(com_b[0]))

        p_prop_l = thrust_l * math.cos(cant) * u_ax
        p_prop_r = thrust_r * math.cos(cant) * u_ax
        eta_l = (p_prop_l / p_shaft_l) if p_shaft_l > 10.0 else 0.0
        eta_r = (p_prop_r / p_shaft_r) if p_shaft_r > 10.0 else 0.0

        # Prop wash velocity over decoupled tailplane & vertical fin
        rho = self.aero["rho_kgm3"]
        disc_area = math.pi * (self.dims["prop_radius_m"] ** 2)
        v_wash_l = math.sqrt(max(0.0, 2.0 * thrust_l / (rho * disc_area))) * self.aero["prop_wash_gain"]
        v_wash_r = math.sqrt(max(0.0, 2.0 * thrust_r / (rho * disc_area))) * self.aero["prop_wash_gain"]
        v_wash = 0.5 * (v_wash_l + v_wash_r)

        # ------------------------------------------------------------------
        # 2. MAIN WING PANELS (LEFT & RIGHT) WITH REAL AILERON & FLAP ANGLES
        # ------------------------------------------------------------------
        ail_l = float(data.qpos[self.q_ail_l])
        ail_r = float(data.qpos[self.q_ail_r])
        flp_l = float(data.qpos[self.q_flp_l])
        flp_r = float(data.qpos[self.q_flp_r])

        half_area = self.dims["wing_area_m2"] * 0.5
        y_mac = self.dims["wingspan_m"] * 0.23
        ar = self.dims["aspect_ratio"]
        oswald = self.aero["oswald_e"]

        for sign, ail, flp in [(+1.0, ail_l, flp_l), (-1.0, ail_r, flp_r)]:
            # Local vertical velocity at wing panel due to roll rate p
            # Positive roll (+p around +X) moves +Y (left wing) UP (+w) -> reduces alpha!
            w_loc = w + p * (sign * y_mac)
            v_loc = math.hypot(u, w_loc)
            if v_loc > 0.5:
                alpha_loc = math.atan2(-w_loc, max(abs(u), 0.5))
                # Right-hand rule:
                # - aileron axis = +Y -> +ail moves TE (-X) UP -> reduces lift (-CL)
                # - flap axis    = -Y -> +flp moves TE (-X) DOWN -> increases lift (+CL)
                cl_max = self.aero["cl_max_clean"] + (self.aero["cl_max_flaps"] - self.aero["cl_max_clean"]) * min(1.0, flp / 0.61)
                dcl_ctrl = -self.aero["aileron_dcl_per_rad"] * ail + self.aero["flap_dcl_per_rad"] * flp
                cl = self._cl_with_stall(alpha_loc, dcl_ctrl, cl_max)
                cd = self.aero["cd0"] + (cl * cl) / (math.pi * ar * oswald) + 0.04 * abs(flp)

                # Ground-effect / water-cushion lift boost when flying within ~0.5 wingspan of surface
                h_agl = max(0.0, float(pos_w[2]))
                ge_lift = 1.0 + 0.14 * math.exp(-h_agl / 2.2)
                q_dyn = 0.5 * rho * v_loc * v_loc
                lift = q_dyn * half_area * cl * ge_lift
                drag = q_dyn * half_area * cd * (1.0 - 0.10 * math.exp(-h_agl / 2.2))

                # Resolve into body X/Z
                ca, sa = math.cos(alpha_loc), math.sin(alpha_loc)
                fx = lift * sa - drag * ca
                fz = lift * ca + drag * sa
                force_b[0] += fx
                force_b[2] += fz
                # Roll moment: r x F = (0, sign*y_mac, 0) x (0, 0, fz) = (+sign * y_mac * fz, 0, 0)
                # (+Y wing lifted UP -> right wing DOWN = +p around +X!)
                torque_b[0] += sign * y_mac * fz
                # Adverse yaw from differential drag
                torque_b[2] += -sign * y_mac * fx

        # ------------------------------------------------------------------
        # 3. DECOUPLED HORIZONTAL TAILPLANE + ELEVATOR (IN PROP WASH!)
        # ------------------------------------------------------------------
        elev = float(data.qpos[self.q_elev])
        tail_arm = self.dims["tail_arm_m"]
        u_tail = max(u, 0.0) + v_wash
        # Local vertical vel at tail (-tail_arm): positive pitch rate +q (nose down) lifts tail (+w)
        w_tail = w + q_rate * tail_arm
        v_tail = math.hypot(u_tail, w_tail)
        if v_tail > 0.5:
            # Fixed horizontal stabilizer decalage (-3.0 deg) trims high-mounted twin-prop pitch moment near neutral stick
            i_ht = math.radians(float(self.aero.get("h_tail_incidence_deg", -3.0)))
            alpha_ht = math.atan2(-w_tail, max(u_tail, 0.5)) + i_ht
            # Right-hand rule: elevator axis = +Y -> +elev moves TE (-X) UP -> -CL on tail -> NOSE UP (-q_pitch)!
            cl_ht = float(np.clip(3.6 * alpha_ht - self.aero["elevator_dcl_per_rad"] * elev, -1.3, 1.3))
            q_ht = 0.5 * rho * v_tail * v_tail
            fz_ht = q_ht * self.dims["h_tail_area_m2"] * cl_ht
            fx_ht = -q_ht * self.dims["h_tail_area_m2"] * (0.02 + 0.08 * cl_ht * cl_ht)
            force_b[0] += fx_ht
            force_b[2] += fz_ht
            # Tail is at x = -tail_arm: upward force +fz_ht creates +Y (nose-down) torque = +tail_arm * fz_ht
            torque_b[1] += tail_arm * fz_ht

        # ------------------------------------------------------------------
        # 4. CENTRAL VERTICAL STABILIZER + RUDDER (IN PROP WASH!)
        # ------------------------------------------------------------------
        rud = float(data.qpos[self.q_rud])
        # Positive yaw rate +r (nose left) moves tail (-tail_arm) right (-Y)
        v_fin = v - r_rate * tail_arm
        v_vt = math.hypot(u_tail, v_fin)
        if v_vt > 0.5:
            beta_vt = math.atan2(v_fin, max(u_tail, 0.5))
            # Sideforce restoring weathervane + rudder deflection
            cy_vt = float(np.clip(-3.4 * beta_vt + self.aero["rudder_dcy_per_rad"] * rud, -1.2, 1.2))
            q_vt = 0.5 * rho * v_vt * v_vt
            fy_vt = q_vt * self.dims["v_fin_area_m2"] * cy_vt
            force_b[1] += fy_vt
            # Tail at x = -tail_arm: +Y sideforce creates -Z (nose-right) yaw torque = -tail_arm * fy_vt
            torque_b[2] += -tail_arm * fy_vt

        # Fuselage parasitic drag & mild aerodynamic angular damping
        speed = math.sqrt(u * u + v * v + w * w)
        if speed > 0.2:
            force_b[1] -= 0.5 * rho * speed * v * 1.4
            torque_b -= np.array([18.0 * p, 28.0 * q_rate, 24.0 * r_rate]) * max(1.0, speed * 0.08)

        # Convert aerodynamic + propulsion forces to world frame
        force_w = rot @ force_b
        torque_w = rot @ torque_b

        # ------------------------------------------------------------------
        # 5. 8-STATION ARCHIMEDES BUOYANCY & PLANING HYDRODYNAMICS
        # ------------------------------------------------------------------
        submerged_vol_total = 0.0
        over_water = self.enable_water and (
            self.water_x_bounds is None
            or (self.water_x_bounds[0] <= float(pos_w[0]) <= self.water_x_bounds[1])
        )
        if over_water:
            water_z = self.buoy["water_z_m"]
            rho_w = self.buoy["water_density_kgm3"]
            for st in self.stations:
                r_b = np.array(st["pos"], dtype=float)
                r_w = rot @ r_b
                pt_w = pos_w + r_w
                depth = water_z - pt_w[2]
                if depth <= 0.0:
                    continue
                frac = min(1.0, depth / st["height_m"])
                vol = st["max_vol_m3"] * frac
                submerged_vol_total += vol

                # World-frame velocity of this hull/sponson station
                v_st_w = vel_com_w + np.cross(omega_w, r_w)
                v_st_b = rot.T @ v_st_w

                # Archimedes buoyancy straight up (+Z world)
                f_st_w = np.array([0.0, 0.0, vol * rho_w * 9.81])

                # Planing hydrodynamic lift on keel/sponson skis when moving forward on water
                # V-deadrise bow/step planing lifts the hull cleanly onto the step without nose-digging!
                u_st = max(0.0, float(v_st_b[0]))
                if u_st > 1.2:
                    pitch_rad = math.asin(np.clip(rot[2, 0], -0.8, 0.8))  # +pitch = nose UP
                    planing_alpha = max(0.06, pitch_rad + 0.10)
                    f_plane = 0.5 * rho_w * (u_st * u_st) * st["planing_area_m2"] * 0.055 * planing_alpha * min(1.0, frac * 2.2)
                    f_st_w[2] += min(f_plane, 5500.0)

                # Hydrodynamic skin/form drag & vertical heave damping (keel tracks straight!)
                # Drag drops naturally as hull rises onto the step (proportional to wetted fraction!)
                drag_st_b = np.array([
                    -7.5 * v_st_b[0] * (1.0 + 0.04 * abs(v_st_b[0])) * frac,
                    -220.0 * v_st_b[1] * frac,
                    -280.0 * v_st_b[2] * frac,
                ])
                f_st_w += rot @ drag_st_b

                force_w += f_st_w
                torque_w += np.cross(r_w, f_st_w)

        data.xfrc_applied[self.body_id, 0:3] = force_w
        data.xfrc_applied[self.body_id, 3:6] = torque_w

        return {
            "speed_ms": speed,
            "u_ms": u,
            "alt_m": float(pos_w[2]),
            "thrust_l_n": thrust_l,
            "thrust_r_n": thrust_r,
            "torque_l_nm": tau_shaft_l,
            "torque_r_nm": tau_shaft_r,
            "shaft_power_l_kw": p_shaft_l / 1000.0,
            "shaft_power_r_kw": p_shaft_r / 1000.0,
            "prop_power_l_kw": p_prop_l / 1000.0,
            "prop_power_r_kw": p_prop_r / 1000.0,
            "eta_prop_l": eta_l,
            "eta_prop_r": eta_r,
            "submerged_vol_m3": submerged_vol_total,
        }
