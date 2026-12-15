"""Phantom fly-by-wire: one action schema for human and AI, allocation, disclosed augmentation, PTI.

Schema "phantom-fbw-1" (POST /api/action). Every optional field defaults to "hold" (the previous
command is kept). Sign conventions (pilot-facing): pitch +1 = nose up, roll +1 = right side down,
yaw +1 = nose right; arrays are in physical order FL, FR, RL, RR / left, right (left = +Y).

Stability modes (disclosed, bounded, logged separately from the pilot):
  off            - stick = normalised differential moment demand
  rate_damping   - off + rate damping on sensed body rates
  attitude       - stick = bank/pitch command, pedal = yaw-rate command; PD attitude loops (default: both the
                   vertical and the runway take-off hold in it; a vertical take-off in rate_damping flips)
  attitude_vs    - attitude + vertical-speed command/hold: the pilot sets climb rate, the FCC
                   moves collective around a mass-based trim estimate within vs_authority,
                   using a LEAKY integrator so the mode can never act as an altitude hold.
No altitude, position or velocity hold exists; no pose is ever written.
PTI (step, doublet, 3211, sweep) is armed by the pilot, executed by the FCC on one axis, added at
the stick, and logged as PTI, not piloting; it auto-stops at the bank/pitch limit lines.
"""
from __future__ import annotations
import math
from typing import Literal
import numpy as np
from pydantic import BaseModel, ConfigDict, Field, field_validator
from .geometry import PODS, SIDE, FRONT

PHANTOM_SCHEMA = 'phantom-fbw-1'
MODES = ('off', 'rate_damping', 'attitude', 'attitude_vs')


class PTI(BaseModel):
    model_config = ConfigDict(extra='forbid', allow_inf_nan=False)
    command: Literal['arm', 'abort'] = 'arm'
    axis: Literal['roll', 'pitch', 'yaw', 'heave'] = 'pitch'
    type: Literal['step', 'doublet', '3211', 'sweep'] = 'doublet'
    amplitude: float = Field(default=0.1, ge=-0.5, le=0.5)
    pulse_s: float = Field(default=1.0, ge=0.05, le=20)
    f0_hz: float = Field(default=0.1, ge=0.01, le=10)
    f1_hz: float = Field(default=2.0, ge=0.01, le=10)
    duration_s: float = Field(default=20.0, ge=0.1, le=120)


def _fixed(n, lo, hi, name):
    def chk(v):
        if v is None:
            return v
        if len(v) != n or any(not (lo <= x <= hi) for x in v):
            raise ValueError(f'{name}: {n} values each {lo}..{hi}')
        return v
    return chk


class PhantomAction(BaseModel):
    model_config = ConfigDict(extra='forbid', allow_inf_nan=False)
    schema_: Literal['phantom-fbw-1'] = Field(alias='schema')
    authority: str
    observation_id: int | None = None
    pilot_id: str | None = None
    pilot_epoch: int | None = None
    pilot_run_id: str | None = None
    expected_run_id: str | None = None
    reason: str = Field(min_length=3, max_length=2000)
    engine: float | None = Field(default=None, ge=0, le=1)
    collective: float | None = Field(default=None, ge=0, le=1)
    vertical_speed_m_s: float | None = Field(default=None, ge=-3, le=3)
    pitch: float | None = Field(default=None, ge=-1, le=1)
    roll: float | None = Field(default=None, ge=-1, le=1)
    yaw: float | None = Field(default=None, ge=-1, le=1)
    stability_mode: Literal['off', 'rate_damping', 'attitude', 'attitude_vs'] | None = None
    pod_tilt_deg: list[float] | None = None
    flap_deg: list[float] | None = None
    aileron_trim_deg: list[float] | None = None
    canard_pitch_deg: list[float] | None = None
    canard_fold: Literal['deployed', 'folded'] | None = None
    booster_throttle: list[float] | None = None
    wheel_drive: list[float] | None = None
    brake: list[float] | None = None
    leg_extension_m: list[float] | None = None
    wing: Literal['hold', 'deploy', 'stow'] | None = None
    airbrake: Literal['on', 'off'] | None = None   # transition ECU (fbw_transition overlay): fan-assisted air-braking into hover
    pti: PTI | None = None

    _t = field_validator('pod_tilt_deg')(classmethod(lambda c, v: _fixed(4, 0, 90, 'pod_tilt_deg')(v)))
    _f = field_validator('flap_deg')(classmethod(lambda c, v: _fixed(2, -5, 35, 'flap_deg')(v)))
    _a = field_validator('aileron_trim_deg')(classmethod(lambda c, v: _fixed(2, -20, 20, 'aileron_trim_deg')(v)))
    _c = field_validator('canard_pitch_deg')(classmethod(lambda c, v: _fixed(2, -20, 25, 'canard_pitch_deg')(v)))
    _b = field_validator('booster_throttle')(classmethod(lambda c, v: _fixed(2, 0, 1, 'booster_throttle')(v)))
    _w = field_validator('wheel_drive')(classmethod(lambda c, v: _fixed(4, -1, 1, 'wheel_drive')(v)))
    _k = field_validator('brake')(classmethod(lambda c, v: _fixed(4, 0, 1, 'brake')(v)))
    _l = field_validator('leg_extension_m')(classmethod(lambda c, v: _fixed(4, 0, 0.52, 'leg_extension_m')(v)))


COMMAND_FIELDS = ('engine', 'collective', 'vertical_speed_m_s', 'pitch', 'roll', 'yaw', 'stability_mode', 'pod_tilt_deg', 'flap_deg', 'aileron_trim_deg',
                  'canard_pitch_deg', 'canard_fold', 'booster_throttle', 'wheel_drive', 'brake', 'leg_extension_m', 'wing')


def default_command(start='vtol'):
    return dict(engine=1.0, collective=0.0, vertical_speed_m_s=0.0, pitch=0.0, roll=0.0, yaw=0.0, stability_mode='attitude',
                pod_tilt_deg=[90.0] * 4 if start == 'vtol' else [0.0] * 4, flap_deg=[0.0, 0.0], aileron_trim_deg=[0.0, 0.0],
                canard_pitch_deg=[0.0, 0.0], canard_fold='folded', booster_throttle=[0.0, 0.0], wheel_drive=[0.0] * 4, brake=[1.0] * 4,
                leg_extension_m=[0.52] * 4 if start == 'vtol' else [0.0] * 4, wing='hold')


class PTIGenerator:
    def __init__(self):
        self.active = None; self.t0 = 0.0; self.log = []

    def arm(self, spec: dict, t):
        self.active = dict(spec); self.t0 = t
        self.log.append(dict(event='pti_start', t_s=t, spec=spec))

    def abort(self, t, why):
        if self.active:
            self.log.append(dict(event='pti_stop', t_s=t, reason=why, spec=self.active))
        self.active = None

    def value(self, t):
        if not self.active:
            return None, 0.0
        s = self.active; tau = t - self.t0; A = s['amplitude']; p = s['pulse_s']
        if s['type'] == 'step':
            seq, total = [1], p
        elif s['type'] == 'doublet':
            seq, total = [1, -1], 2 * p
        elif s['type'] == '3211':
            seq, total = [1] * 3 + [-1] * 2 + [1] + [-1], 7 * p
        else:
            total = s['duration_s']
            if tau > total:
                self.abort(t, 'complete'); return None, 0.0
            k = (s['f1_hz'] - s['f0_hz']) / total
            return s['axis'], A * math.sin(2 * math.pi * (s['f0_hz'] * tau + 0.5 * k * tau * tau))
        if tau > total:
            self.abort(t, 'complete'); return None, 0.0
        return s['axis'], A * seq[min(int(tau / p), len(seq) - 1)]


class FlightControl:
    """FCC: pilot command -> per-effector targets. Uses sensed state and declared mass properties only."""

    def __init__(self, P, fan, n_gen_power_w):
        self.P = P; self.fan = fan
        self.cmd = default_command()
        self.vs_int = 0.0
        self.pti = PTIGenerator()
        self.last = {}
        self.pod_x = {k: (P['pods.hinge_x_front_m'] if FRONT[k] else P['pods.hinge_x_rear_m']) for k in PODS}
        # transition ECU (opt-in, fbw_transition overlay): filtered estimate of the vertical force carried by
        # everything except the lift fans (wing/hull lift, booster), from the vertical-acceleration sensor
        self.transition = P.get('fbw_transition.enabled', 0.0) > 0.5
        self.other_lift_est_n = 0.0
        self.ecu_vz_prev = None
        self.lift_axis_active = False
        self.pre_airbrake_mode = None
        self.ecu_pitch_offset = 0.0     # rad: wing unloading while the fans sit on their braking floor
        self.ecu_airbrake_factor = 1.0  # 0..1: stabilator airbrake share left after attitude priority

    def ecu_state(self):
        return dict(other_lift_est_n=self.other_lift_est_n, ecu_vz_prev=self.ecu_vz_prev, ecu_pitch_offset=self.ecu_pitch_offset,
                    ecu_airbrake_factor=self.ecu_airbrake_factor, pre_airbrake_mode=self.pre_airbrake_mode, lift_axis_active=self.lift_axis_active)

    def restore_ecu_state(self, s):
        # Earlier checkpoints did not retain the mode displaced by braking.
        fallback = 'attitude' if self.airbrake_engaged() and self.cmd['stability_mode'] == 'attitude_vs' else None
        self.lift_axis_active = (s or {}).get('lift_axis_active', False)
        self.pre_airbrake_mode = (s or {}).get('pre_airbrake_mode', fallback)
        if s:
            self.other_lift_est_n = float(s['other_lift_est_n']); self.ecu_vz_prev = s['ecu_vz_prev']
            self.ecu_pitch_offset = float(s.get('ecu_pitch_offset', 0.0)); self.ecu_airbrake_factor = float(s.get('ecu_airbrake_factor', 1.0))

    def airbrake_engaged(self):
        return self.transition and self.cmd.get('airbrake') == 'on'

    def transition_weight(self, sensed):
        """0 in hover -> 1 once the wing carries meaningful load (dynamic-pressure ramp); 0 when the ECU is off."""
        if not self.transition or not sensed.get('airborne', False):
            return 0.0
        q0, q1 = self.P['fbw_transition.q_ramp_pa']
        return float(np.clip((sensed.get('qdyn', 0.0) - q0) / (q1 - q0), 0.0, 1.0))

    def forward_braking_weight(self, sensed):
        """Fade the nose-up braking demand before crossing into reverse."""
        forward = max(0.0, sensed['u_ground'])
        q_forward = 0.5 * self.P['atmosphere.density_kg_m3'] * forward ** 2
        low, high = self.P['fbw_transition.q_ramp_pa']
        return min(self.transition_weight(sensed), max(0.0, (q_forward - low) / (high - low)))

    def update_lift_estimate(self, sensed, mass_kg, g):
        """Vertical force carried by everything except the lift fans (wing, hull, canards, boosters):
        m (a_z + g) - fan vertical thrust, from the vertical-speed sensor (differentiated) and fan rpm / pod angle.
        Measured, so it needs no aerodynamic model; low-pass filtered. Zero on the ground."""
        if not sensed.get('airborne', False) or 'fan_vertical_n' not in sensed:
            self.other_lift_est_n = 0.0; self.ecu_vz_prev = None; return
        dt = 0.01
        if self.ecu_vz_prev is None:     # first airborne sample: start from the unaccelerated balance, not from zero
            self.ecu_vz_prev = sensed['vz']; self.other_lift_est_n = mass_kg * g - sensed['fan_vertical_n']; return
        az = (sensed['vz'] - self.ecu_vz_prev) / dt
        self.ecu_vz_prev = sensed['vz']
        raw = mass_kg * (az + g) - sensed['fan_vertical_n']
        self.other_lift_est_n += (raw - self.other_lift_est_n) * min(1.0, dt / self.P['fbw_transition.lift_estimate_tau_s'])

    def wingborne_blend(self, sensed):
        """0 (hover gains) -> 1 (wing-borne gains) with dynamic pressure; 0 unless the control_effectors overlay is on."""
        P = self.P
        if P.get('fbw_wingborne.enabled', 0.0) <= 0.5:
            return 0.0
        q0, q1 = P['fbw_wingborne.q_blend_pa']
        return float(np.clip((sensed.get('qdyn', 0.0) - q0) / (q1 - q0), 0.0, 1.0))

    def apply(self, action: dict, t):
        braking = self.airbrake_engaged()
        was_vs = self.cmd['stability_mode'] == 'attitude_vs'
        chosen_mode = action.get('stability_mode')
        if braking and chosen_mode is not None:
            self.pre_airbrake_mode = None  # The pilot now owns the mode.
        for k in COMMAND_FIELDS:
            if action.get(k) is not None:
                self.cmd[k] = action[k]
        if action.get('airbrake') is not None and self.transition:
            self.cmd['airbrake'] = action['airbrake']
            if action['airbrake'] == 'on':
                # ECU configuration for fan-assisted braking (written into the held command, so it is visible and the
                # pilot can override any of it afterwards): pods facing down, boosters off, vertical-speed hold armed.
                if not braking and chosen_mode is None:
                    self.pre_airbrake_mode = self.cmd['stability_mode']
                    self.cmd['stability_mode'] = 'attitude_vs'
                self.cmd.update(pod_tilt_deg=[90.0] * 4, booster_throttle=[0.0, 0.0],
                                collective=0.5 if not braking else self.cmd['collective'],
                                vertical_speed_m_s=self.cmd['vertical_speed_m_s'] if braking or action.get('vertical_speed_m_s') is not None else 0.0)
            elif braking and self.pre_airbrake_mode is not None:
                self.cmd['stability_mode'] = self.pre_airbrake_mode
                self.pre_airbrake_mode = None
        if self.transition:
            # Absolute lift lever in assisted flight. Keyboard rate commands
            # remain authoritative until the pilot moves the lever again.
            c = self.cmd
            if c['stability_mode'] != 'attitude_vs':
                if was_vs and action.get('collective') is None and self.last.get('mode') == 'attitude_vs':
                    c['collective'] = self.last['collective_applied']
                self.lift_axis_active = False
            elif action.get('vertical_speed_m_s') is not None or not was_vs or (not braking and self.airbrake_engaged()):
                self.lift_axis_active = action.get('collective') is not None
                if action.get('collective') is None and (not was_vs or action.get('vertical_speed_m_s') is not None or c['collective'] <= 0.05):
                    c['collective'] = 0.5
                    if action.get('vertical_speed_m_s') is None:
                        c['vertical_speed_m_s'] = 0.0
            elif action.get('collective') is not None:
                self.lift_axis_active = True
                lever = c['collective'] - 0.5
                c['vertical_speed_m_s'] = lever * (2.0 if lever < 0 else 6.0)
        if action.get('pti'):
            p = action['pti']
            if p.get('command') == 'abort':
                self.pti.abort(t, 'pilot abort')
            else:
                self.pti.arm({k: v for k, v in p.items() if k != 'command'}, t)

    def update(self, t, sensed, mass_kg, cg_x, g, fan_enabled, thrust_avail):
        """sensed: roll, pitch_up, yaw (rad); p, q_up, r_left (rad/s body); vz (m/s up). Returns allocation dict."""
        P = self.P; c = self.cmd; mode = c['stability_mode']
        stick = dict(roll=c['roll'], pitch=c['pitch'], yaw=c['yaw'], heave=0.0)
        pti_axis, pti_val = self.pti.value(t)
        lim = P['fbw.pti_attitude_limits_deg']
        if pti_axis and (abs(math.degrees(sensed['roll'])) > lim[0] or abs(math.degrees(sensed['pitch_up'])) > lim[1]):
            self.pti.abort(t, 'limit line reached'); pti_axis, pti_val = None, 0.0
        if pti_axis:
            stick[pti_axis] = stick[pti_axis] + pti_val
        # moment demands (normalised -1..1 of moment authority): x roll-right, y nose-up, z nose-right
        aug = np.zeros(3); pil = np.zeros(3)
        kd = P['fbw.rate_damping_gain_s']; ka = P['fbw.attitude_gain']
        rates = np.array([sensed['p'], sensed['q_up'], -sensed['r_left']])   # roll-right, nose-up, nose-right
        if mode in ('off', 'rate_damping'):
            pil[:] = [stick['roll'], stick['pitch'], stick['yaw']]
            if mode == 'rate_damping':
                aug = -np.array(kd) * rates
        else:
            s_wb = self.wingborne_blend(sensed)
            bank_max = P['fbw.attitude_bank_max_deg'] + (s_wb * (P['fbw_wingborne.bank_max_deg'] - P['fbw.attitude_bank_max_deg']) if s_wb > 0 else 0.0)
            phi_c = stick['roll'] * math.radians(bank_max)
            th_c = stick['pitch'] * math.radians(P['fbw.attitude_pitch_max_deg'])
            r_c = stick['yaw'] * math.radians(P['fbw.yaw_rate_max_deg_s'])
            w_tr = self.transition_weight(sensed)
            if w_tr > 0:   # transition ECU: coordinated-turn yaw rate for the sensed bank, r = g sin(phi) cos(theta) / V
                v_air = max(math.sqrt(2.0 * sensed['qdyn'] / P['atmosphere.density_kg_m3']), P['fbw_transition.coordination_min_speed_m_s'])
                r_c += w_tr * P['atmosphere.gravity_m_s2'] * math.sin(sensed['roll']) * math.cos(sensed['pitch_up']) / v_air
            if self.airbrake_engaged() and sensed.get('airborne', False):
                # braking attitude with the stick centred, fading to level hover trim as the wing unloads
                # Vertical and lateral airflow can keep dynamic pressure high
                # after the vehicle has stopped moving forward.
                braking = self.forward_braking_weight(sensed)
                th_c += braking * (math.radians(P['fbw_transition.braking_pitch_deg']) + self.ecu_pitch_offset)
                # hover drift damping (translational-rate damping, engaged air-brake only): centred stick = zero ground
                # velocity; tilt opposite the heading-frame ground velocity, faded in as the wing-borne regime ends
                k = 1.0 - braking; kv = P['fbw_transition.hover_drift_gain_rad_per_m_s']; lim_v = math.radians(P['fbw_transition.hover_drift_tilt_max_deg'])
                # Anticipate arrest while the fuselage still carries nose-up pitch.
                # Use measured ground speed, pitch and pitch rate, with bounded trim.
                speed = sensed['u_ground']
                lead = sensed['pitch_up'] + 0.3 * sensed['q_up']
                # Retain half gain on a forward approach. With the A10-D's
                # continuous hover inflow, fade back to the declared drift
                # gain in both directions once braking unloads the wing.
                forward_gain = (1.0 - 0.5 * braking) if P.requested_variant == 'phantom-a10d' else 0.5
                correction = kv * (speed if speed < 0.0 else forward_gain * speed) - max(0.0, lead) * 1.7
                th_c += k * float(np.clip(correction, -3 * lim_v, lim_v))
                phi_c += (1.0 - w_tr) * float(np.clip(kv * sensed.get('v_ground_left', 0.0), -lim_v, lim_v))
            ka_ = list(ka); kd_ = list(kd)
            if s_wb > 0:   # wing-borne law (control_effectors overlay): gains scheduled on dynamic pressure
                W = P['fbw_wingborne.attitude_gain']; Wd = P['fbw_wingborne.rate_gain_s']
                ka_ = [ka[i] + s_wb * (W[i] - ka[i]) for i in range(2)]
                kd_ = [kd[i] + s_wb * (Wd[i] - kd[i]) for i in range(3)]
            aug[0] = ka_[0] * (phi_c - sensed['roll']) - kd_[0] * rates[0]
            aug[1] = ka_[1] * (th_c - sensed['pitch_up']) - kd_[1] * rates[1]
            aug[2] = kd_[2] * 2 * (r_c - rates[2])
            if s_wb > 0:   # sideslip feedback: nose toward the relative wind (+beta = moving left -> nose left)
                aug[2] -= s_wb * P['fbw_wingborne.beta_gain_per_rad'] * sensed.get('beta', 0.0)
        aa = P['fbw.augmentation_authority_fraction'] / P['fbw.moment_authority_fraction']
        aug = np.clip(aug, -aa if mode in ('off', 'rate_damping') else -1, aa if mode in ('off', 'rate_damping') else 1)
        demand = np.clip(pil + aug, -1, 1)
        # collective / vertical speed
        T_rated = 4 * self.fan.thrust_max
        lift_relief = 0.0
        if self.transition:
            self.update_lift_estimate(sensed, mass_kg, g)
            lift_relief = self.transition_weight(sensed) * max(0.0, self.other_lift_est_n)
        trim = max(0.0, mass_kg * g - lift_relief) / max(math.cos(sensed['roll']) * math.cos(sensed['pitch_up']), 0.5) / T_rated
        vs_contrib = 0.0
        if mode == 'attitude_vs':
            dt = 0.01
            err = c['vertical_speed_m_s'] + (stick['heave'] * P['fbw.vs_max_m_s']) - sensed['vz']
            self.vs_int += (err - self.vs_int / P['fbw.vs_leak_tau_s']) * dt
            vs_contrib = float(np.clip(P['fbw.vs_kp_per_m_s'] * err + P['fbw.vs_ki_per_m'] * self.vs_int, -P['fbw.vs_authority'], P['fbw.vs_authority']))
            enabled = c['collective'] > 0.05 or (self.lift_axis_active and sensed.get('airborne', False))
            if not enabled and self.lift_axis_active:
                self.vs_int = 0.0
            coll = float(np.clip(trim + vs_contrib, 0, 1)) if enabled else 0.0
            if self.airbrake_engaged() and sensed.get('airborne', False) and enabled:
                # braking floor: the fans keep a minimum collective (their ram drag is the brake, their differential the
                # pitch/roll authority). If the floor over-lifts, the wing is unloaded by pitching down (vertical speed
                # then held through pitch, as in a conventional transition); the offset relaxes as the wing unloads.
                floor = P['fbw_transition.brake_collective_floor']
                deficit = max(0.0, floor - (trim + vs_contrib))
                tgt = -float(np.clip(P['fbw_transition.unload_pitch_rad_per_collective'] * deficit, 0.0, math.radians(P['fbw_transition.unload_pitch_max_deg'])))
                self.ecu_pitch_offset += (tgt - self.ecu_pitch_offset) * min(1.0, dt / P['fbw_transition.unload_pitch_tau_s'])
                coll = max(coll, floor)
            else:
                self.ecu_pitch_offset = 0.0
        else:
            self.ecu_pitch_offset = 0.0
            self.vs_int = 0.0
            coll = float(np.clip(c['collective'] + stick['heave'], 0, 1))
        # allocation: trim shares from declared CG (hover pitch trim from front/rear differential only)
        xf, xr = P['pods.hinge_x_front_m'], P['pods.hinge_x_rear_m']
        f = float(np.clip((cg_x - xr) / (xf - xr), 0.05, 0.95))
        share = {k: (f if FRONT[k] else 1 - f) / 2 for k in PODS}
        total = coll * T_rated
        auth = P['fbw.moment_authority_fraction'] * self.fan.thrust_max
        T = {}
        for k in PODS:
            d = demand[0] * SIDE[k] * 0.5 + demand[1] * (1 if FRONT[k] else -1) * 0.5    # roll right: left pods up
            T[k] = share[k] * total + d * auth * (coll > 0.02)
        # attitude-priority desaturation (disclosed): reduce collective part if a pod exceeds its limit
        sat = False
        over = max(T[k] / max(thrust_avail[k], 1.0) for k in PODS)
        if over > 1:
            sat = True
            diff = {k: T[k] - share[k] * total for k in PODS}
            room = min((thrust_avail[k] - diff[k]) / max(share[k] * total, 1e-6) for k in PODS)
            room = float(np.clip(room, 0, 1))
            T = {k: max(0.0, share[k] * total * room + diff[k]) for k in PODS}
        T = {k: max(0.0, T[k]) if fan_enabled[k] else 0.0 for k in PODS}
        # yaw: reaction-torque differential (spin senses) + diagonal tilt-back
        spin = P['pods.rotor_spin_sense']
        yaw_split = demand[2] * 0.15
        for k in PODS:
            # nose right = negative z moment; rotor reaction on body = -spin sense * Q
            T[k] *= (1 + yaw_split * spin[k]) if T[k] > 0 else 1
        tilt_back = demand[2] * P['fbw.yaw_tilt_authority_deg']
        tilt = list(c['pod_tilt_deg'])
        for i, k in enumerate(PODS):
            # nose right: tilt back FR and RL (their outboard force gives -z moment)
            diag = 1 if k in ('FR', 'RL') else -1
            back = max(0.0, tilt_back * diag)
            tilt[i] = float(np.clip(tilt[i] - back, 0, 90))
        # surfaces: pilot + trim; roll -> ailerons, pitch -> canards (effect physical, nil at zero airspeed)
        ail = [c['aileron_trim_deg'][0] + 20 * demand[0], c['aileron_trim_deg'][1] - 20 * demand[0]]
        can = [c['canard_pitch_deg'][i] + 15 * demand[1] for i in range(2)]
        brake_w = 0.0; stab_airbrake = None
        if self.airbrake_engaged() and sensed.get('airborne', False):
            # air-brake surfaces, scheduled with the wing-borne weight so they retract into the hover:
            # both ailerons trailing edge up (spoilerons: dump wing lift onto the fans, whose ram drag brakes the
            # aircraft), roll differential kept on top; DRS stabilator trailing edge up as a drag brake (its
            # nose-up moment is held by the canard / fan pitch loop).
            brake_w = self.forward_braking_weight(sensed)
            sp = brake_w * P['fbw_transition.spoileron_deg']
            ail = [ail[0] - sp, ail[1] - sp]
            # attitude priority: the stabilator airbrake retracts (filtered) while nose-down pitch demand is large
            tgt = float(np.clip(1.0 + 2.0 * min(float(demand[1]), 0.0), 0.0, 1.0))
            self.ecu_airbrake_factor += (tgt - self.ecu_airbrake_factor) * min(1.0, 0.01 / P['fbw_transition.airbrake_priority_tau_s'])
            stab_airbrake = brake_w * self.ecu_airbrake_factor * P['fbw_transition.stab_airbrake_te_up_deg']
        else:
            self.ecu_airbrake_factor = 1.0
        self.last = dict(mode=mode, pilot_moment=pil.tolist(), augmentation_moment=aug.tolist(), moment_demand=demand.tolist(),
                         collective_cmd=c['collective'], collective_applied=coll, vs_cmd=c['vertical_speed_m_s'], vs_contribution=vs_contrib, vs_integrator=self.vs_int,
                         trim_collective_estimate=trim, trim_front_share=f,
                         **({'transition_weight': self.transition_weight(sensed), 'other_lift_estimate_n': self.other_lift_est_n,
                             'lift_relief_n': lift_relief, 'airbrake': self.cmd.get('airbrake', 'off'), 'airbrake_weight': brake_w,
                             'stab_airbrake_te_up_deg': stab_airbrake,
                             'yaw_rate_cmd_deg_s': math.degrees(r_c) if mode in ('attitude', 'attitude_vs') else None,
                             'attitude_cmd_deg': [math.degrees(phi_c), math.degrees(th_c)] if mode in ('attitude', 'attitude_vs') else None}
                            if self.transition else {}), pti_axis=pti_axis, pti_value=pti_val, pod_thrust_cmd=[T[k] for k in PODS],
                         saturated=sat, tilt_cmd=tilt, aileron_cmd=ail, canard_cmd=can)
        return dict(thrust=[T[k] for k in PODS], tilt_deg=tilt, aileron_deg=[float(np.clip(a, -20, 20)) for a in ail],
                    canard_deg=[float(np.clip(x, -20, 25)) for x in can])

    def lease_failsafe(self):
        """5 s without a command: cut collective, boosters, wheel drive; brakes on; hold the rest."""
        self.lift_axis_active = False
        self.cmd.update(collective=0.0, vertical_speed_m_s=0.0, booster_throttle=[0.0, 0.0], wheel_drive=[0.0] * 4, brake=[1.0] * 4)
        self.pti.abort(0.0, 'lease expired')
