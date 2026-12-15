"""Independent, in-memory scenic flights in the Meridian airport survey.

Only the initial airborne trim sets MuJoCo state. The circle is a reference for
the pilot. Both pilots fly by issuing the aircraft's normal control commands.
"""

from copy import copy, deepcopy
import math
from uuid import uuid4

import mujoco as mj
import numpy as np

from vtx.aircraft import Aircraft, DT
from vtx.phantom.controls import COMMAND_FIELDS, PhantomAction
from vtx.phantom.geometry import PODS
from vtx.phantom.plant import PhantomAircraft


_WORLDS = {
    "vaderland-33-playgrounds": "33.1-playgrounds-r1",
    "vaderland-33-loop-approaches": "33.1-loop-approaches-r1",
    "vaderland-33-meridian": "33.1-meridian-r7",
}
# East, north, MSL (metres), radius (metres), clockwise rate (rad/s).
_ROUTES = {"r6": (-690., -245., 68., 76., .068),
           "phantom": (700., -235., 108., 74., .069)}
_GUIDANCE_TICKS = 8  # 50 Hz guidance, 400 Hz physics


class _SurfaceIndex:
    """Restrict only the R6 max-altitude query to nearby static candidates.

    The original surface_z implementation still handles the terrain, bounds,
    cylinder and mesh tests. All collision and moving scenery stay in the plant.
    """

    def __init__(self, world):
        self.full = world
        self.local = copy(world)
        self.center = None

    def __getattr__(self, name):
        return getattr(self.full, name)

    def surface_z(self, x, y):
        if self.center is None or max(abs(x-self.center[0]), abs(y-self.center[1])) > 100:
            self.center = (x, y)

            def nearby(o):
                hx, hy = o["half"][:2]
                if o["kind"] == "cylinder":
                    hy = hx
                return abs(x-o["center"][0]) <= hx+101 and abs(y-o["center"][1]) <= hy+101

            self.local.obstacles = [o for o in self.full.obstacles if nearby(o)]
            self.local._shells = [s for s in self.full._shells if nearby(s[0])]
        return self.local.surface_z(x, y)


def _limit(x, bound):
    return float(max(-bound, min(bound, x)))


def _r6_command(held, patch):
    # Same limits as the stock Action model. Importing live_server here would
    # bring the server and its session dependencies into every offline pilot.
    keys = {"engine", "collective_deg", "tilt_deg", "cabin_deg", "cabin_level"}
    if patch.keys() - keys or not keys <= held.keys():
        raise ValueError("Unknown R6 control")
    cmd = deepcopy(held | patch)

    def bounded(value, low, high):
        return type(value) in (int, float) and low <= value <= high

    def vector(value, count):
        return isinstance(value, list) and len(value) == count

    pitch, tilt, cabin = (cmd[k] for k in ("collective_deg", "tilt_deg", "cabin_deg"))
    if not (bounded(cmd["engine"], 0, 1) and type(cmd["cabin_level"]) is bool
            and vector(pitch, 4) and all(bounded(p, 0, 30) for p in pitch)
            and vector(tilt, 4) and all(vector(t, 2) and all(bounded(u, -20.000001, 20.000001) for u in t)
                                       and math.hypot(*t) <= 20.000001 for t in tilt)
            and (vector(cabin, 2) or vector(cabin, 3))
            and all(bounded(u, -15, 15) for u in cabin[:2])
            and (len(cabin) == 2 or bounded(cabin[2], -180, 180))):
        raise ValueError("R6 control out of range")
    if len(cabin) == 2:
        cmd["cabin_deg"] = [*cabin, 0.]
    return {k: cmd[k] for k in patch}


def _phantom_command(patch):
    if patch.keys() - set(COMMAND_FIELDS) - {"airbrake"}:
        raise ValueError("Unknown Phantom control")
    if any(v is None for v in patch.values()):
        raise ValueError("Missing Phantom control value")
    action = PhantomAction.model_validate(dict(schema="phantom-fbw-1", authority="manual",
                                               reason="Local tour pilot", **patch))
    return {k: v for k, v in action.model_dump(exclude_none=True).items() if k in patch}


def validate_controls(family: str, held: dict, patch: dict) -> dict:
    """Normalize a pilot patch before enqueueing or applying it. No plant I/O."""
    if not isinstance(held, dict) or not isinstance(patch, dict):
        raise ValueError("Expected control dictionaries")
    if family == "r6":
        return _r6_command(held, patch)
    if family == "phantom":
        return _phantom_command(patch)
    raise ValueError("Unknown air tour")


class AirTour:
    def __init__(self, family, world):
        if family not in _ROUTES:
            raise ValueError("Unknown air tour")
        if world.id not in _WORLDS or _WORLDS[world.id] != world.version:
            raise ValueError("Air tours require the surveyed Meridian airport")
        self.family = family
        self.run_id = f"tour-{family}-{uuid4().hex}"
        self.cx, self.cy, self.altitude, self.radius, self.rate = _ROUTES[family]
        self.period = math.tau / self.rate
        self.speed = self.radius * self.rate
        self.manual = False
        self._ticks = 0
        self._fraction = 0.
        self._integral = [0., 0., 0.]
        self._sensors = np.random.default_rng(41031)
        if family == "r6":
            self._start_r6(world)
        else:
            self._start_phantom(world)
        self._guided_trim = deepcopy(self.aircraft.command)
        self._provenance = {k: v for k, v in self.aircraft.provenance.items() if k in (
            "revision", "airframe_variant", "render_asset", "model_xml_sha256", "config_sha256",
            "gear_variant", "physics", "physics_revision", "dt_s", "engine_power_limit_kw", "reference_rpm")}

    @property
    def t_s(self):
        return float(self.aircraft.data.time)

    def _start_r6(self, world):
        a = self.aircraft = Aircraft(world, gear_variant="critical-damping-proposal", rpm=1200.,
                                    fuel_kg=10., airframe_variant="r6", engine_power_limit_kw=300.)
        a.world = _SurfaceIndex(world)
        a.spawn(self.cx, self.cy+self.radius, self.altitude)
        d = a.data
        d.qpos[2] = self.altitude
        d.qpos[3:7] = [math.sqrt(.5), 0, 0, math.sqrt(.5)]  # R6 forward is local -Y
        d.qvel[0], d.qvel[5] = self.speed, -self.rate
        # Running governor and blade trim measured in a sustained R6 hover.
        a.engine_spool = 1.
        a.governor.integral_nm = 1535.
        for i in range(1, 5):
            sign = 1 if i % 2 else -1
            d.qvel[a.vadr[f"rotor{i}_spin"]] = sign * 1200 * math.tau / 60
            d.qvel[a.vadr[f"shaft{i}_spin"]] = sign * 6016 * math.tau / 60
        a.pitch[:] = [16.98, 17.68, 16.98, 16.28]
        a.set_command(dict(engine=1., collective_deg=a.pitch.tolist()))
        mj.mj_forward(a.model, d)

    def _start_phantom(self, world):
        a = self.aircraft = PhantomAircraft(world, variant="phantom-a10d", start_configuration="vtol")
        d, p = a.data, a.P
        d.qpos[:3] = [self.cx, self.cy+self.radius, self.altitude]
        d.qvel[0], d.qvel[5] = self.speed, -self.rate
        a.set_command(dict(stability_mode="attitude_vs", collective=1., vertical_speed_m_s=0.,
                           canard_fold="deployed"))
        mj.mj_forward(a.model, d)
        a.control_update(4*DT)
        for k, thrust in zip(PODS, a.alloc["thrust"]):
            dof = a.model.jnt_dofadr[a.jid[f"pod_{k}_fan"]]
            d.qvel[dof] = p["pods.rotor_spin_sense"][k] * a.fan.omega_for_thrust(thrust)
        a.bus.gen_power = [p["generators.power_each_w"]] * len(a.bus.gen_power)
        mj.mj_forward(a.model, d)

    def step(self, dt: float, controls: dict | None = None):
        """Advance the existing plant. A patch takes control, {} holds, None guides."""
        if not math.isfinite(dt) or dt < 0:
            raise ValueError("Invalid tour interval")
        a = self.aircraft
        if a.crashed:
            return
        if controls is not None:
            if not isinstance(controls, dict):
                raise ValueError("Expected a control patch")
            if controls:
                a.set_command(validate_controls(self.family, a.command, controls))
            self.manual = True
        elif self.manual:
            self.manual = False
            self._integral = [0., 0., 0.]
            a.set_command(deepcopy(self._guided_trim))
        count = self._fraction + dt / DT
        ticks = int(count + 1e-9)
        self._fraction = count - ticks
        for _ in range(ticks):
            if not self.manual and self._ticks % _GUIDANCE_TICKS == 0:
                self._guide()
            a.step()
            self._ticks += 1
            if a.crashed:
                break

    def _guide(self):
        d = self.aircraft.data
        phase = self.rate * self.t_s
        sn, cs = math.sin(phase), math.cos(phase)
        # World acceleration target = centripetal + position/velocity feedback.
        # The A10-D needs forward thrust to counter drag in the hover transition.
        kp, kd, drag = (.038, .38, 0.) if self.family == "r6" else (.025, .31, .675)
        ax = (drag*cs - self.speed*self.rate*sn + kp*(self.cx+self.radius*sn-d.qpos[0])
              + kd*(self.speed*cs-d.qvel[0]))
        ay = (-drag*sn - self.speed*self.rate*cs + kp*(self.cy+self.radius*cs-d.qpos[1])
              + kd*(-self.speed*sn-d.qvel[1]))
        rotation = d.xmat[self.aircraft.bids["airframe"]].reshape(3, 3)
        yaw = math.atan2(rotation[1, 0], rotation[0, 0])
        c, s = math.cos(yaw), math.sin(yaw)
        x, y = c*ax+s*ay, c*ay-s*ax
        height_error = float(self.altitude-d.qpos[2])
        if self.family == "r6":
            self._guide_r6(phase, x, y, height_error, rotation, yaw)
        else:
            self._guide_phantom(phase, x, y, height_error, yaw)

    def _guide_r6(self, phase, x, y, height, rotation, yaw):
        a = self.aircraft
        vel = a.data.qvel
        roll = math.degrees(math.atan2(rotation[2, 1], rotation[2, 2]))
        pitch = -math.degrees(math.asin(_limit(rotation[2, 0], 1)))
        wx, wy, wz = map(math.degrees, vel[3:6])
        er = roll - _limit(math.degrees(math.atan2(-y, 9.81)), 5.)
        ep = pitch - _limit(math.degrees(math.atan2(x, 9.81)), 5.)
        for i, error in enumerate((er, ep, height)):
            self._integral[i] = _limit(self._integral[i]+error*(_GUIDANCE_TICKS*DT), 1.2 if i == 2 else 1.8)
        mean = max(14.5, min(18.65, 16.98 + 1.15*height - 1.65*float(vel[2]) + .35*self._integral[2]))
        ur = _limit(-.62*er - .32*wx - .24*self._integral[0], 3.5)
        up = _limit(-.62*ep - .32*wy - .24*self._integral[1], 3.5)
        heading_error = math.degrees(math.remainder(yaw-math.pi/2+phase, math.tau))
        uy = _limit(-.85*heading_error - .55*(wz+math.degrees(self.rate)), 4.)
        a.set_command(dict(engine=1., collective_deg=[mean-up, mean+.70+ur, mean+up, mean-.70-ur],
                           tilt_deg=[[-uy, 0], [0, -uy], [uy, 0], [0, uy]], cabin_level=True))

    def _guide_phantom(self, phase, x, y, height, yaw):
        a = self.aircraft
        p, g = a.P, a.P["atmosphere.gravity_m_s2"]
        # Positive FBW pitch is nose-up. Feed back measured pitch rate to damp
        # the long-period oscillation of the aircraft's attitude controller.
        pitch = math.degrees(-math.atan2(x, g) + .4*a.data.qvel[4])
        roll = math.degrees(-math.atan2(y, g))
        pedal = math.degrees(1.44*self.rate + .4*math.remainder(yaw+phase, math.tau))
        a.set_command(dict(pitch=_limit(pitch/p["fbw.attitude_pitch_max_deg"], .85),
                           roll=_limit(roll/p["fbw.attitude_bank_max_deg"], .85),
                           yaw=_limit(pedal/p["fbw.yaw_rate_max_deg_s"], .85),
                           vertical_speed_m_s=_limit(.45*height, 2.)))

    def _r6_observation(self, truth):
        a = self.aircraft
        d, b = a.data, a.bids["airframe"]
        rot = d.xmat[b].reshape(3, 3)
        angles = [math.atan2(rot[2, 1], rot[2, 2]), -math.asin(_limit(rot[2, 0], 1)),
                  math.atan2(rot[1, 0], rot[0, 0])]
        velocity = np.empty(6)
        mj.mj_objectVelocity(a.model, d, mj.mjtObj.mjOBJ_BODY, b, velocity, 0)
        return dict(gnss_xy_m=d.xpos[b, :2].tolist(), baro_m=float(d.xpos[b, 2]),
                    radar_clearance_m=a.ground_clearance(), attitude_xyz_deg=list(map(math.degrees, angles)),
                    gyro_world_deg_s=np.degrees(velocity[:3]).tolist(), gnss_velocity_mps=velocity[3:].tolist(),
                    airspeed_mps=float(np.linalg.norm(velocity[3:]-a.wind)),
                    rotor_rpm=[abs(v)*60/math.tau for v in truth["rotor_spin_rad_s"]],
                    fuel_kg=truth["fuel_kg"], engine_shaft_kw=float(a.power["engine_w"])/1000,
                    collective_feedback_deg=a.pitch.tolist(),
                    tilt_feedback_deg=[[math.degrees(a.joint(f"nacelle{i}_{axis}")[0]) for axis in "xy"]
                                       for i in range(1, 5)],
                    cabin_feedback_deg=[math.degrees(a.joint(f"cabin_{axis}")[0]) for axis in "xyz"],
                    cabin_level_enabled=bool(a.command["cabin_level"]), cabin_level_limited=bool(a.cabin_level_limited),
                    warning_lamps=(["IMPACT"] if a.crashed else []) + (["FUEL_EXHAUSTED"] if a.fuel.sum() <= 1e-12 else []))

    def view(self):
        """One transport frame, without any live-flight identity or mutable plant references."""
        a = self.aircraft
        command = deepcopy(a.command)
        truth = dict(t_s=self.t_s, provenance=dict(self._provenance), command=command,
                     crashed=bool(a.crashed), fuel_kg=a.fuel.tolist())
        if self.family == "r6":
            # Copy just the R6 physical_snapshot fields needed by the renderer.
            # The engineering snapshot also integrates the entire model's
            # inertia, including thousands of scenery bodies, for every frame.
            d = a.data
            truth.update(body_poses={name: dict(position=d.xpos[b].tolist(),
                                                quaternion_wxyz=d.xquat[b].tolist())
                                     for name, b in a.bids.items()},
                         rotors=[dict(thrust_n=r["thrust_n"], induced_mps=r["induced_mps"]) for r in a.rotors],
                         pitch_deg=a.pitch.tolist(),
                         rotor_spin_rad_s=[float(a.joint(f"rotor{i}_spin")[1]) for i in range(1, 5)])
            obs = self._r6_observation(truth)
        else:
            source = a.physical_snapshot()
            obs = a.sensor_observation(self._sensors)
            truth.update(variant=source["variant"], config_sha256=source["config_sha256"],
                         phantom={k: v for k, v in source["phantom"].items() if k != "physics_data"},
                         fcc={k: v for k, v in (source["fcc"] or {}).items() if k in ("collective_applied", "mode")},
                         boosters=[dict(side=s["side"], thrust_n=s.get("thrust_n")) for s in source["boosters"]],
                         contact=dict(samples=deepcopy((source.get("contact") or {}).get("samples") or [])),
                         propulsors=[dict(pod=s["pod"], thrust_n=s.get("thrust_n"), v_induced=s.get("v_induced"))
                                     for s in source["propulsors"]],
                         aero=dict(surfaces=[{k: s[k] for k in ("name", "q_pa", "cl", "active") if k in s}
                                             for s in ((source.get("aero") or {}).get("surfaces") or [])
                                             if s.get("name") in ("wing_left", "wing_right")]),
                         airflow_body_m_s=(a.R().T @ a.wind - a.vel_body()).tolist(),
                         mass=dict(cg_world_m=source["mass"]["cg_world_m"]))
            truth["body_poses"] = {k: pose for k, pose in source["body_poses"].items()
                                   if k in ("airframe", "cabin") or k.startswith("pod_") and
                                   (k.endswith("_wheel") or k[4:] in PODS)}
        obs.update(t_s=self.t_s, observation_id=self._ticks)
        return dict(vehicle_family=self.family, run_id=self.run_id,
                    authority="manual" if self.manual and not a.crashed else "guided",
                    mode="inspection" if a.crashed else "live",
                    active=not a.crashed, paused=False, time_scale=1.,
                    observation=obs, rendering_truth=truth, tour_controls=deepcopy(command))
