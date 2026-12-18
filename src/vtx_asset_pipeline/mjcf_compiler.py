"""Declarative MJCF XML compiler for VTX Spec-First Asset Pipeline.

Compiles a single validated `vtx.asset.specs.*` JSON into TWO byte-deterministic XML artifacts:
1. Standalone 400 Hz MuJoCo model (`<asset_id>.xml`), compatible with MuJoCo 3.17.0 and 4.1.0.
2. Host-ready unplaced fragment (`fragments/<asset_id>.xml`, root `<mujocoinclude>`) with
   every symbol prefixed by `<asset_id>__`, explicit attributes (zero `<default>`/`class`),
   and zero `<compiler>`/`<option>`/planes/cameras/lights.
"""
from __future__ import annotations

from typing import Any
from xml.etree import ElementTree as ET

from .schema import srgb_hex_to_rgb01, validate_spec


def _fmt_vec(vals: list[float] | tuple[float, ...], prec: int = 6) -> str:
    return " ".join(f"{float(v):.{prec}f}" for v in vals)


def _fmt_float(val: float, prec: int = 6) -> str:
    return f"{float(val):.{prec}f}"


def _build_sections(
    spec: dict[str, Any],
    root: ET.Element,
    prefix: str,
) -> None:
    """Populate `<asset>`, `<worldbody>`, `<contact>`, `<equality>`, `<actuator>`, `<sensor>`."""
    bodies = spec["bodies"]

    # Collect referenced materials so `<asset>` includes only materials actually used by MJCF geoms
    used_materials: list[str] = []
    seen_mats: set[str] = set()
    for b in bodies:
        for g in b.get("collision_geoms", []):
            mname = g.get("material")
            if mname and mname not in seen_mats:
                seen_mats.add(mname)
                used_materials.append(mname)

    if used_materials:
        asset_el = ET.SubElement(root, "asset")
        for mname in used_materials:
            mdef = spec["materials"][mname]
            if "rgba" in mdef:
                rgba = [float(c) for c in mdef["rgba"]]
            else:
                rgb = srgb_hex_to_rgb01(mdef["srgb_hex"])
                rgba = [*rgb, float(mdef.get("alpha", 1.0))]
            metallic = float(mdef.get("metallic", 0.0))
            roughness = float(mdef.get("roughness", 0.5))
            emission = min(1.0, float(mdef.get("emissive_strength", 0.0)) * 0.2)
            specular = max(0.05, min(1.0, 0.3 + 0.5 * metallic + 0.2 * (1.0 - roughness)))
            shininess = max(0.05, min(1.0, 1.0 - roughness))
            ET.SubElement(
                asset_el,
                "material",
                {
                    "name": f"{prefix}{mname}",
                    "rgba": _fmt_vec(rgba, 3),
                    "specular": _fmt_float(specular, 3),
                    "shininess": _fmt_float(shininess, 3),
                    "metallic": _fmt_float(metallic, 3),
                    "roughness": _fmt_float(roughness, 3),
                    "emission": _fmt_float(emission, 3),
                },
            )

    # Index children per parent preserving exact declaration order
    children_of: dict[str, list[dict[str, Any]]] = {}
    for b in bodies:
        children_of.setdefault(b["parent"], []).append(b)

    worldbody = ET.SubElement(root, "worldbody")

    def _emit_body(parent_el: ET.Element, b: dict[str, Any]) -> None:
        b_attrs = {
            "name": f"{prefix}{b['id']}",
            "pos": _fmt_vec(b["pos_m"], 6),
        }
        if "quat" in b:
            b_attrs["quat"] = _fmt_vec(b["quat"], 6)
        b_el = ET.SubElement(parent_el, "body", b_attrs)

        # Explicit inertial (guarantees exact compiled mass/CG/SPD inertia regardless of host defaults)
        inert = b["inertial"]
        i_attrs = {
            "pos": _fmt_vec(inert.get("pos_m", [0.0, 0.0, 0.0]), 6),
            "mass": _fmt_float(inert["mass_kg"], 6),
        }
        if "fullinertia" in inert:
            i_attrs["fullinertia"] = _fmt_vec(inert["fullinertia"], 6)
        else:
            i_attrs["diaginertia"] = _fmt_vec(inert["diaginertia"], 6)
        ET.SubElement(b_el, "inertial", i_attrs)

        # Joints
        for j in b.get("joints", []):
            jtype = j["type"]
            jname = f"{prefix}{j['name']}"
            if jtype == "free":
                ET.SubElement(b_el, "freejoint", {"name": jname})
            else:
                j_attrs = {
                    "name": jname,
                    "type": jtype,
                    "axis": _fmt_vec(j["axis"], 8),
                }
                if "pos_m" in j:
                    j_attrs["pos"] = _fmt_vec(j["pos_m"], 6)
                if "ref" in j:
                    j_attrs["ref"] = _fmt_float(j["ref"], 8)
                if "range" in j:
                    j_attrs["limited"] = "true"
                    j_attrs["range"] = _fmt_vec(j["range"], 8)
                elif "limited" in j:
                    j_attrs["limited"] = "true" if j["limited"] else "false"
                if "damping" in j:
                    j_attrs["damping"] = _fmt_float(j["damping"], 6)
                if "armature" in j:
                    j_attrs["armature"] = _fmt_float(j["armature"], 6)
                if "stiffness" in j:
                    j_attrs["stiffness"] = _fmt_float(j["stiffness"], 6)
                ET.SubElement(b_el, "joint", j_attrs)

        # Geoms (explicit attributes only, density="0" mass="0" because <inertial> is authoritative)
        for g in b.get("collision_geoms", []):
            contype = int(g.get("contype", 1))
            conaffinity = int(g.get("conaffinity", 1))
            g_attrs: dict[str, str] = {
                "name": f"{prefix}{g['name']}",
                "type": g["type"],
                "group": str(int(g.get("group", 3 if contype else 2))),
                "contype": str(contype),
                "conaffinity": str(conaffinity),
                "density": "0",
                "mass": "0",
            }
            if contype != 0 or conaffinity != 0:
                g_attrs["condim"] = str(int(g.get("condim", 3)))
                g_attrs["friction"] = _fmt_vec(g.get("friction", [0.45, 0.005, 0.0005]), 4)
                g_attrs["solref"] = _fmt_vec(g.get("solref", [0.01, 1.0]), 4)
                g_attrs["solimp"] = _fmt_vec(g.get("solimp", [0.90, 0.95, 0.001]), 4)
            if "fromto" in g:
                g_attrs["fromto"] = _fmt_vec(g["fromto"], 6)
                g_attrs["size"] = _fmt_vec(
                    g["size"] if isinstance(g["size"], (list, tuple)) else [g["size"]], 6
                )
            else:
                if "pos_m" in g:
                    g_attrs["pos"] = _fmt_vec(g["pos_m"], 6)
                if "quat" in g:
                    g_attrs["quat"] = _fmt_vec(g["quat"], 6)
                elif "zaxis" in g:
                    g_attrs["zaxis"] = _fmt_vec(g["zaxis"], 6)
                g_attrs["size"] = _fmt_vec(
                    g["size"] if isinstance(g["size"], (list, tuple)) else [g["size"]], 6
                )
            if g.get("material"):
                g_attrs["material"] = f"{prefix}{g['material']}"
            elif "rgba" in g:
                g_attrs["rgba"] = _fmt_vec(g["rgba"], 3)
            ET.SubElement(b_el, "geom", g_attrs)

        # Sites
        for s in b.get("sites", []):
            s_attrs: dict[str, str] = {
                "name": f"{prefix}{s['name']}",
                "type": s.get("type", "sphere"),
                "pos": _fmt_vec(s.get("pos_m", [0.0, 0.0, 0.0]), 6),
                "size": _fmt_vec(
                    s["size"] if isinstance(s.get("size", 0.025), (list, tuple)) else [s.get("size", 0.025)],
                    4,
                ),
                "group": str(int(s.get("group", 4))),
            }
            if "zaxis" in s:
                s_attrs["zaxis"] = _fmt_vec(s["zaxis"], 6)
            if "quat" in s:
                s_attrs["quat"] = _fmt_vec(s["quat"], 6)
            if "rgba" in s:
                s_attrs["rgba"] = _fmt_vec(s["rgba"], 3)
            ET.SubElement(b_el, "site", s_attrs)

        # Recurse into child bodies
        for child in children_of.get(b["id"], []):
            _emit_body(b_el, child)

    for root_body in children_of.get("world", []):
        _emit_body(worldbody, root_body)

    # Explicit contact exclusions (BUG-01 guard)
    excludes = spec.get("contact_excludes", [])
    if excludes:
        contact_el = ET.SubElement(root, "contact")
        for idx, pair in enumerate(excludes):
            b1, b2 = pair[0], pair[1]
            ET.SubElement(
                contact_el,
                "exclude",
                {
                    "name": f"{prefix}ex_{idx:02d}_{b1}_{b2}",
                    "body1": f"{prefix}{b1}",
                    "body2": f"{prefix}{b2}",
                },
            )

    # Equality couplings (cam-coupled wing sweep/retract, welds)
    equalities = spec.get("equalities", [])
    if equalities:
        eq_el = ET.SubElement(root, "equality")
        for eq in equalities:
            etype = eq["type"]
            attrs: dict[str, str] = {"name": f"{prefix}{eq['name']}"}
            if "solref" in eq:
                attrs["solref"] = _fmt_vec(eq["solref"], 4)
            if "solimp" in eq:
                attrs["solimp"] = _fmt_vec(eq["solimp"], 4)
            if etype == "joint":
                attrs["joint1"] = f"{prefix}{eq['joint1']}"
                attrs["joint2"] = f"{prefix}{eq['joint2']}"
                attrs["polycoef"] = _fmt_vec(eq.get("polycoef", [0.0, 1.0, 0.0, 0.0, 0.0]), 8)
                ET.SubElement(eq_el, "joint", attrs)
            elif etype == "weld":
                attrs["body1"] = f"{prefix}{eq['body1']}"
                attrs["body2"] = f"{prefix}{eq['body2']}"
                ET.SubElement(eq_el, "weld", attrs)

    # Actuators
    actuators = spec.get("actuators", [])
    if actuators:
        act_el = ET.SubElement(root, "actuator")
        for act in actuators:
            atype = act["type"]
            attrs = {
                "name": f"{prefix}{act['name']}",
                "joint": f"{prefix}{act['joint']}",
            }
            if "ctrlrange" in act:
                attrs["ctrllimited"] = "true"
                attrs["ctrlrange"] = _fmt_vec(act["ctrlrange"], 8)
            elif "ctrllimited" in act:
                attrs["ctrllimited"] = "true" if act["ctrllimited"] else "false"
            if "forcerange" in act:
                attrs["forcelimited"] = "true"
                attrs["forcerange"] = _fmt_vec(act["forcerange"], 4)
            elif "forcelimited" in act:
                attrs["forcelimited"] = "true" if act["forcelimited"] else "false"
            if "kp" in act:
                attrs["kp"] = _fmt_float(act["kp"], 4)
            if "kv" in act:
                attrs["kv"] = _fmt_float(act["kv"], 4)
            if "gear" in act:
                gval = act["gear"]
                attrs["gear"] = _fmt_vec(gval, 4) if isinstance(gval, (list, tuple)) else _fmt_float(gval, 4)
            ET.SubElement(act_el, atype, attrs)

    # Sensors
    sensors = spec.get("sensors", [])
    if sensors:
        sens_el = ET.SubElement(root, "sensor")
        for s in sensors:
            stype = s["type"]
            attrs = {"name": f"{prefix}{s['name']}"}
            if stype in {"jointpos", "jointvel"}:
                attrs["joint"] = f"{prefix}{s['joint']}"
            elif stype in {"accelerometer", "gyro", "rangefinder"}:
                attrs["site"] = f"{prefix}{s['site']}"
            elif stype in {"framepos", "framequat", "framelinvel", "frameangvel"}:
                attrs["objtype"] = s.get("objtype", "site")
                attrs["objname"] = f"{prefix}{s['objname']}"
            ET.SubElement(sens_el, stype, attrs)


def _serialize_xml(root: ET.Element) -> bytes:
    ET.indent(root, space="  ")
    return (ET.tostring(root, encoding="unicode") + "\n").encode("utf-8")


def compile_standalone_mjcf(spec: dict[str, Any]) -> bytes:
    """Compile a validated VTX spec into a standalone 400 Hz MuJoCo XML."""
    validate_spec(spec)
    asset_id = spec.get("vehicle_id") or spec["asset_id"]
    phys = spec["physics"]

    root = ET.Element("mujoco", {"model": asset_id})
    ET.SubElement(
        root,
        "compiler",
        {
            "angle": "radian",
            "coordinate": "local",
            "inertiafromgeom": "false",
            "autolimits": "true",
        },
    )
    ET.SubElement(
        root,
        "option",
        {
            "timestep": _fmt_float(phys["timestep_s"], 6),
            "gravity": f"0 0 {float(phys['gravity_z_mps2']):.5f}",
            "integrator": str(phys["integrator"]),
            "cone": str(phys.get("cone", "elliptic")),
            "impratio": str(int(phys.get("impratio", 5))),
            "iterations": str(int(phys.get("iterations", 60))),
            "tolerance": f"{float(phys.get('tolerance', 1e-8)):.0e}",
            "density": "0",
            "viscosity": "0",
        },
    )
    _build_sections(spec, root, prefix="")
    return _serialize_xml(root)


def compile_fragment_mjcf(spec: dict[str, Any], fragment_prefix: str | None = None) -> bytes:
    """Compile a validated VTX spec into a host-ready `<mujocoinclude>` fragment XML."""
    validate_spec(spec)
    asset_id = spec.get("vehicle_id") or spec["asset_id"]
    prefix = (
        fragment_prefix
        or spec.get("pipeline_contract", {}).get("fragment_prefix")
        or f"{asset_id}__"
    )
    root = ET.Element("mujocoinclude")
    _build_sections(spec, root, prefix=prefix)
    return _serialize_xml(root)


def compile_mjcf(spec: dict[str, Any]) -> tuple[bytes, bytes, str]:
    """Compile both standalone and fragment MJCF XMLs from one spec.

    Returns `(standalone_xml_bytes, fragment_xml_bytes, fragment_prefix)`.
    """
    asset_id = spec.get("vehicle_id") or spec["asset_id"]
    prefix = spec.get("pipeline_contract", {}).get("fragment_prefix") or f"{asset_id}__"
    return compile_standalone_mjcf(spec), compile_fragment_mjcf(spec, prefix), prefix
