import hashlib
import json
import math
import os
import stat
import tempfile
from pathlib import Path

_FAMILIES = ("harpie", "ricochet", "habilis", "nevaldi-nv001")
_VERSION = 1


def _canonical(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def _identity(root, family, variant, world_sha):
    if not isinstance(root, Path):
        raise TypeError("root must be a Path")
    if any(type(s) is not str or not s for s in (family, variant, world_sha)):
        raise ValueError("invalid identity")
    if family not in _FAMILIES:
        raise ValueError("unsupported family")
    identity = [family, variant, world_sha]
    key = hashlib.sha256(_canonical(identity)).hexdigest()
    return root / ("last_departure_" + key + ".json"), identity


def _number(value):
    if type(value) not in (int, float):
        raise ValueError("expected a number")
    try:
        value = float(value)
    except OverflowError:
        raise ValueError("number out of range") from None
    if not math.isfinite(value):
        raise ValueError("non-finite number")
    return value


def _pose(xy, heading, z):
    if type(xy) is not list or len(xy) != 2:
        raise ValueError("expected [e, n]")
    return {"start": [_number(x) for x in xy],
            "heading_deg": _number(heading) % 360.0 % 360.0,
            "surface_z_m": _number(z)}


def _record(identity, pose):
    data = {"version": _VERSION, "identity": identity, "pose": pose}
    data["sha256"] = hashlib.sha256(_canonical(data)).hexdigest()
    return _canonical(data)


def save(root: Path, family: str, variant: str, world_sha: str,
         xy: list[float], heading_deg: float, surface_z_m: float) -> dict:
    path, identity = _identity(root, family, variant, world_sha)
    pose = _pose(xy, heading_deg, surface_z_m)
    payload = _record(identity, pose)
    root.mkdir(parents=True, exist_ok=True)
    tmp = tempfile.NamedTemporaryFile(dir=root, delete=False)
    try:
        with tmp:
            tmp.write(payload)
            tmp.flush()
            os.fsync(tmp.fileno())
        os.replace(tmp.name, path)
    except BaseException:
        Path(tmp.name).unlink(missing_ok=True)
        raise
    return pose


def read(root: Path, family: str, variant: str, world_sha: str) -> dict | None:
    path, identity = _identity(root, family, variant, world_sha)
    try:
        info = path.lstat()
        if not stat.S_ISREG(info.st_mode) or getattr(info, "st_file_attributes", 0) & 1024:
            return None
        flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_BINARY", 0)
        with os.fdopen(os.open(path, flags), "rb") as f:
            if not os.path.samestat(info, os.fstat(f.fileno())):
                return None
            raw = f.read(len(_canonical(identity)) + 1024)
        p = json.loads(raw)["pose"]
        pose = _pose(p["start"], p["heading_deg"], p["surface_z_m"])
        return pose if raw == _record(identity, pose) else None
    except (OSError, ValueError, TypeError, KeyError, OverflowError, RecursionError):
        return None


def remember(root, family, variant, world_sha, xy, heading, surface_z,
             velocity, attitude, supported, damaged):
    try:
        if supported is not True or damaged is not False:
            return None
        if not isinstance(velocity, list) or len(velocity) != 3:
            return None
        if not isinstance(attitude, list) or len(attitude) != 2:
            return None
        if not isinstance(xy, (list, tuple)) or len(xy) != 2:
            return None
        values = (*xy, heading, surface_z, *velocity, *attitude)
        if not all(type(v) in (int, float) and math.isfinite(v) for v in values):
            return None
        if math.hypot(*velocity) > 0.5 or any(abs(v) > 12 for v in attitude):
            return None
        return save(root, family, variant, world_sha, xy, heading, surface_z)
    except (OSError, ValueError, OverflowError, TypeError):
        return None


def parked_road(root, pin, world, view, failed):
    try:
        family = view.get("vehicle_family")
        if family not in ("habilis", "nevaldi-nv001"):
            return None
        obs = view["observation"]
        met = view["meridian_vehicle"]["telemetry"]
        xy = [float(v) for v in obs["gnss_xy_m"]]
        if len(xy) != 2 or not math.isfinite(float(obs["baro_m"])):
            return None
        roll, pitch, heading = map(float, obs["roll_pitch_heading_deg"])
        velocity = [float(v) for v in obs["velocity_world_m_s"]]
        if family == "habilis":
            supported = (0.02 < float(met["submerged_fraction"]) < 0.98
                         and float(met["keel_clearance_m"]) > 0
                         and met.get("depth_m") is not None)
        else:
            supported = (float(met["front_normal_n"]) > 0
                         and float(met["rear_normal_n"]) > 0)
        damaged = bool(failed or view.get("run_fault") or met.get("run_fault"))
        return remember(root, family, family, pin, xy, heading,
                        float(world.surface_z(*xy)), velocity, [roll, pitch],
                        bool(supported), damaged)
    except (ValueError, TypeError, AttributeError, IndexError, KeyError, OverflowError, OSError):
        return None


def parked_boat(root, pin, world, boat):
    try:
        variant = boat["profile_id"] + ":" + boat["id"]
        xy = [float(v) for v in boat["position"][:2]]
        z = float(boat["position"][2])
        heading = (90 - math.degrees(float(boat["heading_rad"]))) % 360
        q = [float(v) for v in boat["body_poses"]["airframe"]["quaternion_wxyz"]]
        norm = math.hypot(*q)
        if not math.isfinite(norm) or norm == 0:
            return None
        w, x, y, zq = (v / norm for v in q)
        roll = math.degrees(math.atan2(2 * (w*x + y*zq), 1 - 2 * (x*x + y*y)))
        pitch = math.degrees(math.asin(max(-1, min(1, 2 * (w*y - zq*x)))))
        velocity = [float(v) for v in boat["velocity_world_m_s"]]
        surface_z = float(world.surface_z(*xy))
        supported = (bool(world.mask(*xy)) and abs(z - surface_z) <= 1.5
                     and float(world.terrain_z(*xy)) < surface_z)
        damaged = bool(boat["crashed"] or boat["capsized"])
        return remember(root, "ricochet", variant, pin, xy, heading,
                        surface_z, velocity, [roll, pitch], supported, damaged)
    except (ValueError, TypeError, AttributeError, IndexError, KeyError, OverflowError, OSError):
        return None


def parked_harpie(root, pin, world, session):
    try:
        view = session.view()
        obs = view["observation"]
        roll, pitch, heading = map(float, obs["roll_pitch_heading_deg"])
        velocity = [float(v) for v in obs["gnss_velocity_mps"]]
        xy = [float(v) for v in session.simulator.data.qpos[:2].tolist()]
        contact = session.simulator.contact_summary()
        damaged = bool(contact.get("crashed") or view.get("crashed")
                       or getattr(session, "crashed", False))
        return remember(root, "harpie", "harpie", pin, xy, heading,
                        float(world.surface_z(*xy)), velocity, [roll, pitch],
                        bool(contact.get("grounded")), damaged)
    except (ValueError, TypeError, AttributeError, IndexError, KeyError, OverflowError, OSError):
        return None
