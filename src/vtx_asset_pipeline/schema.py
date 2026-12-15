"""Declarative schema validation and coordinate/color utilities for VTX Spec-First Asset Pipeline.

All VTX specs author geometry, inertia, joints, and sites in right-handed Z-up metres:
    +X forward, +Y port (left), +Z up.
Binary glTF 2.0 (.glb) assets export in right-handed Y-up metres via Rx(-90 deg):
    (x, y, z)_VTX  ->  (x, z, -y)_glTF
    (x, y, z)_glTF ->  (x, -z, y)_VTX
"""
from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any

import numpy as np

# Coordinate transform matrices (column-vector convention: v_gltf = VTX_TO_GLTF @ v_vtx)
VTX_TO_GLTF = np.array(
    [
        [1.0, 0.0, 0.0],
        [0.0, 0.0, 1.0],
        [0.0, -1.0, 0.0],
    ],
    dtype=np.float64,
)
GLTF_TO_VTX = VTX_TO_GLTF.T.copy()

VALID_JOINT_TYPES = frozenset({"free", "hinge", "slide"})
VALID_COLLIDER_TYPES = frozenset({"box", "capsule", "cylinder", "sphere", "ellipsoid"})
VALID_ACTUATOR_TYPES = frozenset({"motor", "position", "velocity", "general"})
VALID_EQUALITY_TYPES = frozenset({"joint", "weld"})
VALID_SENSOR_TYPES = frozenset(
    {
        "framepos",
        "framequat",
        "framelinvel",
        "frameangvel",
        "accelerometer",
        "gyro",
        "rangefinder",
        "jointpos",
        "jointvel",
    }
)
VALID_VISUAL_GENERATORS = frozenset(
    {
        "myring_hull",
        "flush_canopy",
        "gyro_collar",
        "tapered_airfoil_wing",
        "shroud_duct",
        "prop_rotor",
        "cmg_flywheel",
        "gimbal_ring",
        "cockpit_cradle",
        "flank_decal_patch",
        "box",
        "cylinder",
        "capsule",
    }
)


def srgb_channel_to_linear(c: float) -> float:
    """Convert a single sRGB channel in [0, 1] to linear RGB (IEC 61966-2-1)."""
    c = max(0.0, min(1.0, float(c)))
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4


def srgb_hex_to_rgb01(hex_str: str) -> list[float]:
    """Parse '#RRGGBB' or 'RRGGBB' into sRGB [r, g, b] in [0, 1]."""
    cleaned = hex_str.strip().lstrip("#")
    if len(cleaned) != 6:
        raise ValueError(f"Expected 6-digit hex color, got {hex_str!r}")
    return [int(cleaned[i : i + 2], 16) / 255.0 for i in (0, 2, 4)]


def srgb_hex_to_linear_rgb(hex_str: str) -> list[float]:
    """Convert '#RRGGBB' sRGB hex string to glTF linear RGB [r, g, b]."""
    return [srgb_channel_to_linear(c) for c in srgb_hex_to_rgb01(hex_str)]


def vtx_to_gltf_vec(v: list[float] | np.ndarray) -> list[float]:
    """Transform a 3D vector from VTX Z-up (X, Y, Z) to glTF Y-up (X, Z, -Y)."""
    x, y, z = float(v[0]), float(v[1]), float(v[2])
    return [x, z, -y]


def gltf_to_vtx_vec(v: list[float] | np.ndarray) -> np.ndarray:
    """Transform a 3D vector from glTF Y-up (X, Y, Z) to VTX Z-up (X, -Z, Y)."""
    return np.array([float(v[0]), -float(v[2]), float(v[1])], dtype=np.float64)


def vtx_to_gltf_quat(q_wxyz: list[float] | np.ndarray) -> list[float]:
    """Transform unit quaternion from VTX Z-up [w, x, y, z] to glTF Y-up [qx, qy, qz, qw]."""
    w, x, y, z = [float(c) for c in q_wxyz]
    norm = math.sqrt(w * w + x * x + y * y + z * z)
    if norm < 1e-12:
        return [0.0, 0.0, 0.0, 1.0]
    w, x, y, z = w / norm, x / norm, y / norm, z / norm
    return [x, z, -y, w]


def gltf_quat_to_rotmat(q_xyzw: list[float] | np.ndarray) -> np.ndarray:
    """Convert glTF quaternion [qx, qy, qz, qw] to 3x3 rotation matrix."""
    x, y, z, w = [float(c) for c in q_xyzw]
    norm = math.sqrt(x * x + y * y + z * z + w * w)
    if norm < 1e-12:
        return np.eye(3, dtype=np.float64)
    x, y, z, w = x / norm, y / norm, z / norm, w / norm
    return np.array(
        [
            [1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y - z * w), 2.0 * (x * z + y * w)],
            [2.0 * (x * y + z * w), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z - x * w)],
            [2.0 * (x * z - y * w), 2.0 * (y * z + x * w), 1.0 - 2.0 * (x * x + y * y)],
        ],
        dtype=np.float64,
    )


def axis_angle_to_vtx_quat(axis: list[float] | np.ndarray, angle_rad: float) -> list[float]:
    """Construct VTX unit quaternion [w, x, y, z] from axis and angle in radians."""
    ax = np.asarray(axis, dtype=np.float64)
    n = float(np.linalg.norm(ax))
    if n < 1e-12:
        return [1.0, 0.0, 0.0, 0.0]
    ax = ax / n
    half = 0.5 * float(angle_rad)
    s = math.sin(half)
    return [math.cos(half), float(ax[0] * s), float(ax[1] * s), float(ax[2] * s)]


def load_spec(spec_path: str | Path) -> dict[str, Any]:
    """Load and validate a VTX declarative asset spec JSON file."""
    path = Path(spec_path)
    raw = json.loads(path.read_text(encoding="utf-8"))
    validate_spec(raw)
    return raw


def _require_vec3(val: Any, label: str) -> None:
    if not isinstance(val, (list, tuple)) or len(val) != 3:
        raise ValueError(f"{label} must be a 3-element numeric list, got {val!r}")
    for c in val:
        if not isinstance(c, (int, float)) or not math.isfinite(float(c)):
            raise ValueError(f"{label} contains non-finite component: {val!r}")


def validate_spec(spec: dict[str, Any]) -> None:
    """Validate a `vtx.asset.specs.*` declarative asset specification.

    Raises ValueError on any schema, physics, hierarchy, or reference error.
    """
    if not isinstance(spec, dict):
        raise ValueError("Spec root must be a JSON object")

    schema = spec.get("schema")
    if not isinstance(schema, str) or not schema.startswith("vtx.asset.specs."):
        raise ValueError(f"Spec 'schema' must start with 'vtx.asset.specs.', got {schema!r}")

    asset_id = spec.get("vehicle_id") or spec.get("asset_id")
    if not isinstance(asset_id, str) or not asset_id.strip():
        raise ValueError("Spec must define non-empty 'vehicle_id' or 'asset_id'")

    if not isinstance(spec.get("revision"), str) or not spec["revision"].strip():
        raise ValueError("Spec must define 'revision'")

    # Physics validation
    phys = spec.get("physics")
    if not isinstance(phys, dict):
        raise ValueError("Spec must define 'physics' block")
    dt = float(phys.get("timestep_s", 0.0))
    if not (0.0 < dt <= 0.01):
        raise ValueError(f"physics.timestep_s must be in (0, 0.01], got {dt}")
    if float(phys.get("mjcf_option_density", 0.0)) != 0.0:
        raise ValueError("BUG-02 violation: physics.mjcf_option_density must be 0.0")
    if float(phys.get("mjcf_option_viscosity", 0.0)) != 0.0:
        raise ValueError("BUG-02 violation: physics.mjcf_option_viscosity must be 0.0")
    if phys.get("integrator") not in {"implicitfast", "implicit", "Euler", "RK4"}:
        raise ValueError(f"Unsupported physics.integrator: {phys.get('integrator')!r}")

    # Materials validation
    materials = spec.get("materials")
    if not isinstance(materials, dict) or not materials:
        raise ValueError("Spec must define non-empty 'materials' palette")
    for mat_name, mat_def in materials.items():
        if not isinstance(mat_def, dict):
            raise ValueError(f"Material {mat_name!r} must be an object")
        if "srgb_hex" in mat_def:
            srgb_hex_to_linear_rgb(mat_def["srgb_hex"])
        elif "rgba" in mat_def:
            if len(mat_def["rgba"]) != 4:
                raise ValueError(f"Material {mat_name!r} rgba must have 4 elements")
        else:
            raise ValueError(f"Material {mat_name!r} needs 'srgb_hex' or 'rgba'")

    # Flank signature rules (optional, validated if present)
    flank = spec.get("flank_signature")
    if flank is not None:
        if not isinstance(flank, dict):
            raise ValueError("flank_signature must be an object")
        if not isinstance(flank.get("text"), str) or not flank["text"].strip():
            raise ValueError("flank_signature.text must be non-empty")
        mat = flank.get("material")
        if mat and mat not in materials:
            raise ValueError(f"flank_signature.material {mat!r} not found in materials")

    # Bodies validation
    bodies = spec.get("bodies")
    if not isinstance(bodies, list) or not bodies:
        raise ValueError("Spec must define non-empty 'bodies' list")

    body_ids: set[str] = set()
    body_map: dict[str, dict[str, Any]] = {}
    joint_names: set[str] = set()
    site_names: set[str] = set()
    geom_names: set[str] = set()

    for b in bodies:
        bid = b.get("id")
        if not isinstance(bid, str) or not bid.strip():
            raise ValueError(f"Body missing valid 'id': {b!r}")
        if bid in body_ids:
            raise ValueError(f"Duplicate body id {bid!r}")
        body_ids.add(bid)
        body_map[bid] = b
        _require_vec3(b.get("pos_m"), f"body[{bid}].pos_m")
        if "quat" in b:
            q = b["quat"]
            if not isinstance(q, (list, tuple)) or len(q) != 4:
                raise ValueError(f"body[{bid}].quat must be [w, x, y, z]")

        # Inertial validation (must be strictly SPD and satisfy triangle inequality)
        inertial = b.get("inertial")
        if not isinstance(inertial, dict):
            raise ValueError(f"body[{bid}] must define explicit 'inertial' block")
        mass = float(inertial.get("mass_kg", -1.0))
        if mass <= 0.0:
            raise ValueError(f"body[{bid}].inertial.mass_kg must be > 0, got {mass}")
        _require_vec3(inertial.get("pos_m", [0.0, 0.0, 0.0]), f"body[{bid}].inertial.pos_m")
        if "fullinertia" in inertial:
            fi = [float(x) for x in inertial["fullinertia"]]
            if len(fi) != 6:
                raise ValueError(f"body[{bid}].inertial.fullinertia must have 6 floats")
            mat3 = np.array(
                [
                    [fi[0], fi[3], fi[4]],
                    [fi[3], fi[1], fi[5]],
                    [fi[4], fi[5], fi[2]],
                ],
                dtype=np.float64,
            )
            eigs = np.linalg.eigvalsh(mat3)
            if eigs[0] <= 0.0:
                raise ValueError(f"body[{bid}] inertia is not SPD: eigenvalues={eigs}")
            if eigs[0] + eigs[1] < eigs[2] - 1e-9:
                raise ValueError(f"body[{bid}] inertia violates triangle inequality: {eigs}")
        elif "diaginertia" in inertial:
            di = [float(x) for x in inertial["diaginertia"]]
            if len(di) != 3 or min(di) <= 0.0:
                raise ValueError(f"body[{bid}].inertial.diaginertia invalid: {di}")
            sdi = sorted(di)
            if sdi[0] + sdi[1] < sdi[2] - 1e-9:
                raise ValueError(f"body[{bid}] diaginertia violates triangle inequality: {di}")
        else:
            raise ValueError(f"body[{bid}].inertial requires 'fullinertia' or 'diaginertia'")

        # Joints
        for j in b.get("joints", []):
            jname = j.get("name")
            jtype = j.get("type")
            if not isinstance(jname, str) or jname in joint_names:
                raise ValueError(f"Invalid or duplicate joint name {jname!r} on body {bid!r}")
            if jtype not in VALID_JOINT_TYPES:
                raise ValueError(f"Invalid joint type {jtype!r} on joint {jname!r}")
            if jtype != "free":
                _require_vec3(j.get("axis"), f"joint[{jname}].axis")
                if np.linalg.norm(j["axis"]) < 1e-9:
                    raise ValueError(f"joint[{jname}].axis cannot be zero")
            joint_names.add(jname)

        # Visual parts
        for vp in b.get("visual_parts", []):
            vtype = vp.get("type")
            if vtype not in VALID_VISUAL_GENERATORS:
                raise ValueError(f"Unknown visual_part generator {vtype!r} on body {bid!r}")

        # Collision geoms
        for cg in b.get("collision_geoms", []):
            gname = cg.get("name")
            gtype = cg.get("type")
            if not isinstance(gname, str) or gname in geom_names:
                raise ValueError(f"Invalid or duplicate geom name {gname!r} on body {bid!r}")
            if gtype not in VALID_COLLIDER_TYPES:
                raise ValueError(f"Invalid collision geom type {gtype!r} on {gname!r}")
            gmat = cg.get("material")
            if gmat and gmat not in materials:
                raise ValueError(f"Geom {gname!r} references unknown material {gmat!r}")
            geom_names.add(gname)

        # Sites
        for s in b.get("sites", []):
            sname = s.get("name")
            if not isinstance(sname, str) or sname in site_names:
                raise ValueError(f"Invalid or duplicate site name {sname!r} on body {bid!r}")
            _require_vec3(s.get("pos_m", [0.0, 0.0, 0.0]), f"site[{sname}].pos_m")
            site_names.add(sname)

    # Verify parent hierarchy is an acyclic forest rooted at "world"
    for bid, b in body_map.items():
        parent = b.get("parent")
        if parent != "world" and parent not in body_ids:
            raise ValueError(f"Body {bid!r} references unknown parent {parent!r}")
        seen = {bid}
        cur = parent
        while cur != "world":
            if cur in seen:
                raise ValueError(f"Cycle detected in body hierarchy involving {bid!r}")
            seen.add(cur)
            cur = body_map[cur]["parent"]

    # Validate equalities
    eq_names: set[str] = set()
    for eq in spec.get("equalities", []):
        ename = eq.get("name")
        etype = eq.get("type")
        if not isinstance(ename, str) or ename in eq_names:
            raise ValueError(f"Invalid or duplicate equality name {ename!r}")
        if etype not in VALID_EQUALITY_TYPES:
            raise ValueError(f"Unsupported equality type {etype!r}")
        if etype == "joint":
            for k in ("joint1", "joint2"):
                if eq.get(k) not in joint_names:
                    raise ValueError(f"Equality {ename!r} references unknown joint {eq.get(k)!r}")
        elif etype == "weld":
            for k in ("body1", "body2"):
                if eq.get(k) not in body_ids:
                    raise ValueError(f"Weld {ename!r} references unknown body {eq.get(k)!r}")
        eq_names.add(ename)

    # Validate contact excludes
    for pair in spec.get("contact_excludes", []):
        if not isinstance(pair, (list, tuple)) or len(pair) != 2:
            raise ValueError(f"contact_exclude entry must be [body1, body2], got {pair!r}")
        for bname in pair:
            if bname not in body_ids:
                raise ValueError(f"contact_exclude references unknown body {bname!r}")

    # Validate actuators
    act_names: set[str] = set()
    for act in spec.get("actuators", []):
        aname = act.get("name")
        atype = act.get("type")
        if not isinstance(aname, str) or aname in act_names:
            raise ValueError(f"Invalid or duplicate actuator name {aname!r}")
        if atype not in VALID_ACTUATOR_TYPES:
            raise ValueError(f"Invalid actuator type {atype!r}")
        if act.get("joint") not in joint_names:
            raise ValueError(f"Actuator {aname!r} references unknown joint {act.get('joint')!r}")
        act_names.add(aname)

    # Validate sensors
    sens_names: set[str] = set()
    for sens in spec.get("sensors", []):
        sname = sens.get("name")
        stype = sens.get("type")
        if not isinstance(sname, str) or sname in sens_names:
            raise ValueError(f"Invalid or duplicate sensor name {sname!r}")
        if stype not in VALID_SENSOR_TYPES:
            raise ValueError(f"Invalid sensor type {stype!r}")
        if stype in {"jointpos", "jointvel"}:
            if sens.get("joint") not in joint_names:
                raise ValueError(f"Sensor {sname!r} references unknown joint {sens.get('joint')!r}")
        elif stype in {"accelerometer", "gyro", "rangefinder"}:
            if sens.get("site") not in site_names:
                raise ValueError(f"Sensor {sname!r} references unknown site {sens.get('site')!r}")
        elif stype in {"framepos", "framequat", "framelinvel", "frameangvel"}:
            objtype = sens.get("objtype", "site")
            objname = sens.get("objname")
            if objtype == "site" and objname not in site_names:
                raise ValueError(f"Sensor {sname!r} references unknown site {objname!r}")
            elif objtype == "body" and objname not in body_ids:
                raise ValueError(f"Sensor {sname!r} references unknown body {objname!r}")
        sens_names.add(sname)

    # Optional cross-check if legacy rigid_bodies_18 summary is present
    if "rigid_bodies_18" in spec:
        summary_ids = [item["id"] for item in spec["rigid_bodies_18"]]
        declared_ids = [b["id"] for b in bodies]
        if summary_ids != declared_ids:
            raise ValueError(
                f"rigid_bodies_18 ids {summary_ids} do not match bodies ids {declared_ids}"
            )
