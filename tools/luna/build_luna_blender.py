"""Build a clean, self-contained editable .blend AND official Khronos glTF 2.0 .glb for VTX JS - Luna.

Run directly with Blender in background mode:
  blender --background --factory-startup --python tools/luna/build_luna_blender.py

Outputs:
  - assets/luna/vtx_js_luna.blend  (full editable Blender master with packed PBR textures,
    organized Outliner Collections, MuJoCo Z-up articulated hierarchy, Principled BSDF materials,
    and studio inspection camera/lighting)
  - assets/luna/vtx_js_luna.glb    (exported via Khronos glTF Blender I/O, Y-up, clean visuals only,
    zero leaked group="3" physics geoms, Blendstra / Three.js / Godot / VTX compatible)
  - reports/luna_renders/blender_verify_*.png (Cycles renders verifying textures, UVs, and zero physics leaks)
"""
from __future__ import annotations

import json
import math
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

import bpy
import bmesh
from mathutils import Euler, Matrix, Vector

REPO_ROOT = Path(__file__).resolve().parents[2]
XML_PATH = REPO_ROOT / "models" / "vtx_js_luna.xml"
OUT_BLEND = REPO_ROOT / "assets" / "luna" / "vtx_js_luna.blend"
OUT_GLB = REPO_ROOT / "assets" / "luna" / "vtx_js_luna.glb"
RENDER_DIR = REPO_ROOT / "reports" / "luna_renders"


def _parse_floats(text: str | None, default: list[float]) -> list[float]:
    if not text:
        return list(default)
    return [float(x) for x in text.split()]


def _euler_xyz_mat(euler: list[float]) -> Matrix:
    """MuJoCo default eulerseq='xyz' -> R = Rx(a) @ Ry(b) @ Rz(c)."""
    ax, ay, az = euler[0], euler[1], euler[2]
    return Matrix.Rotation(ax, 4, "X") @ Matrix.Rotation(ay, 4, "Y") @ Matrix.Rotation(az, 4, "Z")


def _xyaxes_mat(xy: list[float]) -> Matrix:
    x = Vector(xy[:3]).normalized()
    y = Vector(xy[3:6])
    y = (y - y.dot(x) * x).normalized()
    z = x.cross(y)
    m = Matrix((
        (x.x, y.x, z.x, 0.0),
        (x.y, y.y, z.y, 0.0),
        (x.z, y.z, z.z, 0.0),
        (0.0, 0.0, 0.0, 1.0),
    ))
    return m


def _quat_wxyz_mat(q: list[float]) -> Matrix:
    from mathutils import Quaternion
    return Quaternion((q[0], q[1], q[2], q[3])).normalized().to_matrix().to_4x4()


def _elem_rot_mat(el: ET.Element) -> Matrix:
    if "quat" in el.attrib:
        return _quat_wxyz_mat(_parse_floats(el.attrib["quat"], [1, 0, 0, 0]))
    if "xyaxes" in el.attrib:
        return _xyaxes_mat(_parse_floats(el.attrib["xyaxes"], [1, 0, 0, 0, 1, 0]))
    if "euler" in el.attrib:
        return _euler_xyz_mat(_parse_floats(el.attrib["euler"], [0, 0, 0]))
    return Matrix.Identity(4)


def _fromto_xform(ft: list[float]) -> tuple[Vector, Matrix, float]:
    p0 = Vector(ft[:3])
    p1 = Vector(ft[3:6])
    mid = 0.5 * (p0 + p1)
    d = p1 - p0
    length = d.length
    if length < 1e-10:
        return mid, Matrix.Identity(4), 0.0
    z_ax = d / length
    ref = Vector((1.0, 0.0, 0.0)) if abs(z_ax.x) < 0.9 else Vector((0.0, 1.0, 0.0))
    x_ax = ref.cross(z_ax).normalized()
    y_ax = z_ax.cross(x_ax).normalized()
    R = Matrix((
        (x_ax.x, y_ax.x, z_ax.x, 0.0),
        (x_ax.y, y_ax.y, z_ax.y, 0.0),
        (x_ax.z, y_ax.z, z_ax.z, 0.0),
        (0.0, 0.0, 0.0, 1.0),
    ))
    return mid, R, 0.5 * length


def _ensure_collection(name: str, parent: bpy.types.Collection | None = None) -> bpy.types.Collection:
    col = bpy.data.collections.get(name)
    if col is None:
        col = bpy.data.collections.new(name)
        (parent or bpy.context.scene.collection).children.link(col)
    return col


def _collection_for_body(bname: str, gname: str = "") -> str:
    n = f"{bname} {gname}".lower()
    if any(k in n for k in ("cockpit", "avionics", "glare", "instrument", "seat", "pedestal", "stby", "yoke", "pedal", "throttle_lever", "flap_lever", "prop_lever", "mixture_lever", "trim_wheel", "cabin_sill")):
        return "06_Cockpit_3D_Avionics"
    if any(k in n for k in ("wing_left", "wing_right", "wingtip", "winglet", "aileron", "flap_", "wing_hinges", "nav_light_left", "nav_light_right")):
        return "02_Wings_And_Controls"
    if any(k in n for k in ("h_stab", "v_stab", "elevator", "rudder", "nav_light_tail", "vstab")):
        return "03_Empennage"
    if "prop" in n:
        return "04_Propeller"
    if any(k in n for k in ("gear", "wheel", "oleo", "tire", "hub", "nose_strut", "pant", "halo")):
        return "05_Landing_Gear"
    return "01_Airframe_Exterior"


def _load_obj_mesh(name: str, obj_path: Path) -> bpy.types.Mesh:
    """Load Wavefront .obj directly into a clean Blender Mesh with UV V-flip (MuJoCo top-down -> Blender bottom-up)."""
    verts: list[tuple[float, float, float]] = []
    vts: list[tuple[float, float]] = []
    faces: list[list[int]] = []
    face_uvs: list[list[tuple[float, float]]] = []

    for raw in obj_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        tag = parts[0]
        if tag == "v" and len(parts) >= 4:
            verts.append((float(parts[1]), float(parts[2]), float(parts[3])))
        elif tag == "vt" and len(parts) >= 3:
            # Both MuJoCo .obj and Blender use standard bottom-up OpenGL UV (v=0 bottom, v=1 top)
            vts.append((float(parts[1]), float(parts[2])))
        elif tag == "f" and len(parts) >= 4:
            f_v: list[int] = []
            f_t: list[tuple[float, float]] = []
            for tok in parts[1:]:
                comps = tok.split("/")
                vi = int(comps[0])
                vi = vi - 1 if vi > 0 else len(verts) + vi
                f_v.append(vi)
                if len(comps) >= 2 and comps[1]:
                    ti = int(comps[1])
                    ti = ti - 1 if ti > 0 else len(vts) + ti
                    f_t.append(vts[ti] if 0 <= ti < len(vts) else (0.0, 0.0))
                else:
                    f_t.append((0.0, 0.0))
            # Fan-triangulate and drop zero-area degenerate triangles
            for k in range(1, len(f_v) - 1):
                tri = [f_v[0], f_v[k], f_v[k + 1]]
                if len(set(tri)) == 3:
                    faces.append(tri)
                    face_uvs.append([f_t[0], f_t[k], f_t[k + 1]])

    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    if vts and len(mesh.polygons) == len(face_uvs):
        uv_layer = mesh.uv_layers.new(name="UVMap")
        for poly, uvs in zip(mesh.polygons, face_uvs):
            for loop_idx, uv_val in zip(poly.loop_indices, uvs):
                uv_layer.data[loop_idx].uv = uv_val

    mesh.validate(verbose=False)
    for p in mesh.polygons:
        p.use_smooth = True
    if hasattr(mesh, "use_auto_smooth"):
        mesh.use_auto_smooth = True
        mesh.auto_smooth_angle = math.radians(42.0)
    mesh.update()
    return mesh


def _make_box_mesh(name: str, hx: float, hy: float, hz: float) -> bpy.types.Mesh:
    """Create box mesh with crisp Blender-upright +Z face UVs (facing pilot on vis_unified_avionics!)."""
    faces_spec = [
        # +Z face (pilot-facing): u=0 left (-hx), u=1 right (+hx), v=1 top (+hy), v=0 bottom (-hy)
        ([(-hx, -hy, hz), (hx, -hy, hz), (hx, hy, hz), (-hx, hy, hz)], [(0, 0), (1, 0), (1, 1), (0, 1)]),
        # -Z face
        ([(hx, -hy, -hz), (-hx, -hy, -hz), (-hx, hy, -hz), (hx, hy, -hz)], [(0, 0), (1, 0), (1, 1), (0, 1)]),
        # +X face
        ([(hx, -hy, hz), (hx, -hy, -hz), (hx, hy, -hz), (hx, hy, hz)], [(0, 0), (1, 0), (1, 1), (0, 1)]),
        # -X face
        ([(-hx, -hy, -hz), (-hx, -hy, hz), (-hx, hy, hz), (-hx, hy, -hz)], [(0, 0), (1, 0), (1, 1), (0, 1)]),
        # +Y face
        ([(-hx, hy, hz), (hx, hy, hz), (hx, hy, -hz), (-hx, hy, -hz)], [(0, 0), (1, 0), (1, 1), (0, 1)]),
        # -Y face
        ([(-hx, -hy, -hz), (hx, -hy, -hz), (hx, -hy, hz), (-hx, -hy, hz)], [(0, 0), (1, 0), (1, 1), (0, 1)]),
    ]
    verts, faces, f_uvs = [], [], []
    for quad, uvs in faces_spec:
        b = len(verts)
        verts.extend(quad)
        faces.append([b, b + 1, b + 2, b + 3])
        f_uvs.append(uvs)
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    uv_layer = mesh.uv_layers.new(name="UVMap")
    for poly, uvs in zip(mesh.polygons, f_uvs):
        for li, uv_val in zip(poly.loop_indices, uvs):
            uv_layer.data[li].uv = uv_val
    mesh.validate(verbose=False)
    mesh.update()
    return mesh


def _make_cylinder_mesh(name: str, radius: float, half_len: float, segs: int = 32) -> bpy.types.Mesh:
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=segs,
        radius1=radius,
        radius2=radius,
        depth=2.0 * half_len,
    )
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = True
    if hasattr(mesh, "use_auto_smooth"):
        mesh.use_auto_smooth = True
        mesh.auto_smooth_angle = math.radians(35.0)
    mesh.update()
    return mesh


def _make_sphere_mesh(name: str, radius: float) -> bpy.types.Mesh:
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=24, v_segments=14, radius=radius)
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = True
    mesh.update()
    return mesh


def _make_capsule_mesh(name: str, radius: float, half_len: float, slices: int = 24, hemi: int = 6) -> bpy.types.Mesh:
    rings: list[tuple[float, float]] = []
    for k in range(hemi + 1):
        phi = 0.5 * math.pi * (k / hemi)
        rings.append((radius * math.sin(phi), half_len + radius * math.cos(phi)))
    for k in range(hemi + 1):
        phi = 0.5 * math.pi * (1.0 + k / hemi)
        rings.append((radius * math.sin(phi), -half_len + radius * math.cos(phi)))

    verts = []
    for r_xy, z_c in rings:
        for s in range(slices):
            a = 2.0 * math.pi * (s / slices)
            verts.append((r_xy * math.cos(a), r_xy * math.sin(a), z_c))
    faces = []
    for ri in range(len(rings) - 1):
        for s in range(slices):
            s2 = (s + 1) % slices
            a = ri * slices + s
            b = ri * slices + s2
            c = (ri + 1) * slices + s2
            d = (ri + 1) * slices + s
            faces.append([a, d, c, b])
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = True
    mesh.validate(verbose=False)
    mesh.update()
    return mesh


def _build_material(
    mat_name: str,
    mat_def: dict[str, Any] | None,
    tex_files: dict[str, Path],
    img_cache: dict[Path, bpy.types.Image],
    mat_cache: dict[tuple[Any, ...], bpy.types.Material],
    rgba_override: list[float] | None = None,
) -> bpy.types.Material:
    key = (mat_name, tuple(round(x, 4) for x in rgba_override) if rgba_override else None)
    if key in mat_cache:
        return mat_cache[key]

    rgba = list(rgba_override) if rgba_override else list((mat_def or {}).get("rgba", [0.75, 0.78, 0.82, 1.0]))
    emission = float((mat_def or {}).get("emission", 0.0))
    shininess = float((mat_def or {}).get("shininess", 0.5))
    tex_name = (mat_def or {}).get("texture")
    texrepeat = tuple((mat_def or {}).get("texrepeat", (1.0, 1.0)))

    metallic = 0.25
    roughness = max(0.12, min(0.88, 1.0 - 0.72 * shininess))
    coat = 0.0
    if mat_name in ("vtx_titanium", "dark_metal", "silver_white"):
        metallic = 0.82 if mat_name == "dark_metal" else 0.65
        roughness = 0.26
    elif mat_name in ("vtx_petrol_carbon", "vtx_obsidian", "vtx_luna_fuselage", "vtx_luna_vstab", "vtx_ctrl_carbon", "prop_blade_mat"):
        metallic = 0.22
        roughness = 0.22
        coat = 0.65
    elif mat_name in ("vtx_luna_wing_l", "vtx_luna_wing_r", "vtx_luna_hstab"):
        metallic = 0.35
        roughness = 0.26
        coat = 0.45
    elif mat_name in ("vtx_ctrl_amber", "vtx_gold", "vtx_gold_glow"):
        metallic = 0.45
        roughness = 0.24
        coat = 0.40
    elif mat_name in ("vtx_amber_led", "vtx_cyan_led", "vtx_cyan"):
        metallic = 0.10
        roughness = 0.16
    elif mat_name == "canopy_glass":
        metallic = 0.05
        roughness = 0.06
        coat = 0.80
    elif mat_name == "matte_black":
        metallic = 0.06
        roughness = 0.74
    elif mat_name == "vtx_slate":
        metallic = 0.18
        roughness = 0.44
    elif mat_name == "unified_avionics_mat":
        metallic = 0.05
        roughness = 0.14
    elif rgba_override and rgba[0] < 0.15 and rgba[1] < 0.15 and rgba[2] < 0.18:
        metallic = 0.04
        roughness = 0.82

    disp_name = mat_name if rgba_override is None else f"{mat_name}_rgba"
    mat = bpy.data.materials.new(name=disp_name)
    mat.use_nodes = True
    mat.diffuse_color = (rgba[0], rgba[1], rgba[2], rgba[3])
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (rgba[0], rgba[1], rgba[2], 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if "Coat Weight" in bsdf.inputs and coat > 0.0:
        bsdf.inputs["Coat Weight"].default_value = coat
        bsdf.inputs["Coat Roughness"].default_value = 0.08

    if rgba[3] < 0.99:
        mat.blend_method = "BLEND"
        bsdf.inputs["Alpha"].default_value = rgba[3]

    if tex_name and tex_name in tex_files and tex_files[tex_name].exists():
        tpath = tex_files[tex_name].resolve()
        if tpath not in img_cache:
            img = bpy.data.images.load(str(tpath), check_existing=True)
            img.name = tpath.stem
            img_cache[tpath] = img
        img = img_cache[tpath]

        tex_node = nt.nodes.new("ShaderNodeTexImage")
        tex_node.image = img
        tex_node.location = (-520, 220)

        if texrepeat != (1.0, 1.0):
            uv_node = nt.nodes.new("ShaderNodeTexCoord")
            uv_node.location = (-960, 220)
            map_node = nt.nodes.new("ShaderNodeMapping")
            map_node.location = (-740, 220)
            map_node.inputs["Scale"].default_value = (float(texrepeat[0]), float(texrepeat[1]), 1.0)
            nt.links.new(uv_node.outputs["UV"], map_node.inputs["Vector"])
            nt.links.new(map_node.outputs["Vector"], tex_node.inputs["Vector"])

        if any(abs(c - 1.0) > 0.02 for c in rgba[:3]):
            mix_node = nt.nodes.new("ShaderNodeMix")
            mix_node.data_type = "RGBA"
            mix_node.blend_type = "MULTIPLY"
            mix_node.inputs["Factor"].default_value = 1.0
            mix_node.inputs["B"].default_value = (rgba[0], rgba[1], rgba[2], 1.0)
            mix_node.location = (-240, 220)
            nt.links.new(tex_node.outputs["Color"], mix_node.inputs["A"])
            nt.links.new(mix_node.outputs["Result"], bsdf.inputs["Base Color"])
        else:
            nt.links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])

        if mat_name == "unified_avionics_mat":
            nt.links.new(tex_node.outputs["Color"], bsdf.inputs["Emission Color"])
            bsdf.inputs["Emission Strength"].default_value = 1.25

    if emission > 0.01 and mat_name != "unified_avionics_mat":
        bsdf.inputs["Emission Color"].default_value = (rgba[0], rgba[1], rgba[2], 1.0)
        bsdf.inputs["Emission Strength"].default_value = round(min(2.5, emission * 1.8), 3)
    elif mat_name.startswith("nav_light_"):
        bsdf.inputs["Emission Color"].default_value = (rgba[0], rgba[1], rgba[2], 1.0)
        bsdf.inputs["Emission Strength"].default_value = 2.0

    mat_cache[key] = mat
    return mat


def build_blender_scene(xml_path: Path = XML_PATH) -> dict[str, Any]:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = "VTX_JS_Luna"
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0

    tree = ET.parse(xml_path)
    root = tree.getroot()
    xml_dir = xml_path.parent
    compiler = root.find("compiler")
    meshdir = (xml_dir / (compiler.attrib.get("meshdir", ".") if compiler is not None else ".")).resolve()

    # Parse default classes so we NEVER accidentally export group="3" physics geoms!
    class_groups: dict[str, str] = {}
    default_el = root.find("default")
    if default_el is not None:
        for sub_def in default_el.findall("default"):
            cname = sub_def.attrib.get("class")
            g_def = sub_def.find("geom")
            if cname and g_def is not None and "group" in g_def.attrib:
                class_groups[cname] = g_def.attrib["group"]

    mesh_files: dict[str, Path] = {}
    tex_files: dict[str, Path] = {}
    mat_defs: dict[str, dict[str, Any]] = {}
    asset_el = root.find("asset")
    if asset_el is not None:
        for m_el in asset_el.findall("mesh"):
            mesh_files[m_el.attrib["name"]] = (meshdir / m_el.attrib["file"]).resolve()
        for t_el in asset_el.findall("texture"):
            if "file" in t_el.attrib:
                tex_files[t_el.attrib["name"]] = (xml_dir / t_el.attrib["file"]).resolve()
        for mat_el in asset_el.findall("material"):
            mname = mat_el.attrib["name"]
            mdef: dict[str, Any] = {}
            if "texture" in mat_el.attrib:
                mdef["texture"] = mat_el.attrib["texture"]
            mdef["rgba"] = _parse_floats(mat_el.attrib.get("rgba"), [1.0, 1.0, 1.0, 1.0])
            if "texrepeat" in mat_el.attrib:
                tr = _parse_floats(mat_el.attrib["texrepeat"], [1.0, 1.0])
                mdef["texrepeat"] = (tr[0], tr[1]) if len(tr) >= 2 else (1.0, 1.0)
            for attr in ("emission", "specular", "shininess", "reflectance"):
                if attr in mat_el.attrib:
                    mdef[attr] = float(mat_el.attrib[attr])
            mat_defs[mname] = mdef

    worldbody = root.find("worldbody")
    airframe_el = next(b for b in worldbody.findall("body") if b.attrib.get("name") == "luna_airframe")

    # Organized collections in Blender Outliner
    root_col = _ensure_collection("VTX_JS_Luna")
    cols = {
        k: _ensure_collection(k, root_col)
        for k in (
            "01_Airframe_Exterior",
            "02_Wings_And_Controls",
            "03_Empennage",
            "04_Propeller",
            "05_Landing_Gear",
            "06_Cockpit_3D_Avionics",
        )
    }
    studio_col = _ensure_collection("07_Studio_Camera_Lights")

    img_cache: dict[Path, bpy.types.Image] = {}
    mat_cache: dict[tuple[Any, ...], bpy.types.Material] = {}
    stats = {"bodies": 0, "obj_meshes": 0, "primitive_geoms": 0, "skipped_physics_geoms": 0}
    aircraft_objs: list[bpy.types.Object] = []

    def build_body(body_el: ET.Element, parent_obj: bpy.types.Object | None, is_root: bool = False) -> bpy.types.Object:
        stats["bodies"] += 1
        bname = body_el.attrib.get("name", f"body_{stats['bodies']}")
        col = cols[_collection_for_body(bname)]

        empty = bpy.data.objects.new(bname, None)
        empty.empty_display_type = "PLAIN_AXES"
        empty.empty_display_size = 0.12
        col.objects.link(empty)
        aircraft_objs.append(empty)

        if parent_obj is not None:
            empty.parent = parent_obj
        if is_root:
            # Ground-align lowest tire bottom (z = -1.19 m) to Z = 0.000 m in Blender Z-up
            empty.location = Vector((0.0, 0.0, 1.19))
            empty.rotation_mode = "QUATERNION"
            empty.rotation_quaternion = Matrix.Identity(4).to_quaternion()
        else:
            pos = _parse_floats(body_el.attrib.get("pos"), [0.0, 0.0, 0.0])
            R = _elem_rot_mat(body_el)
            empty.location = Vector(pos)
            empty.rotation_mode = "QUATERNION"
            empty.rotation_quaternion = R.to_quaternion()

        empty["physical_body"] = bname
        jnt_el = body_el.find("joint")
        if jnt_el is not None:
            empty["mujoco_joint"] = jnt_el.attrib.get("name", "")
            empty["mujoco_joint_type"] = jnt_el.attrib.get("type", "hinge")
            if "axis" in jnt_el.attrib:
                empty["mujoco_joint_axis"] = _parse_floats(jnt_el.attrib["axis"], [0, 1, 0])
            if "range" in jnt_el.attrib:
                empty["mujoco_joint_range"] = _parse_floats(jnt_el.attrib["range"], [0, 0])

        for g_el in body_el.findall("geom"):
            cls = g_el.attrib.get("class")
            effective_group = g_el.attrib.get("group", class_groups.get(cls, "0"))
            if effective_group != "0":
                stats["skipped_physics_geoms"] += 1
                continue

            gname = g_el.attrib.get("name", f"{bname}_geom")
            gtype = g_el.attrib.get("type", "sphere")
            mat_name = g_el.attrib.get("material", gname)
            rgba_ov = _parse_floats(g_el.attrib["rgba"], [1, 1, 1, 1]) if "rgba" in g_el.attrib else None
            mat = _build_material(mat_name, mat_defs.get(mat_name), tex_files, img_cache, mat_cache, rgba_ov)

            g_pos = Vector(_parse_floats(g_el.attrib.get("pos"), [0.0, 0.0, 0.0]))
            g_R = _elem_rot_mat(g_el)

            if gtype == "mesh":
                obj_path = mesh_files[g_el.attrib["mesh"]]
                mesh = _load_obj_mesh(gname, obj_path)
                stats["obj_meshes"] += 1
            elif gtype == "box":
                sz = _parse_floats(g_el.attrib.get("size"), [0.1, 0.1, 0.1])
                mesh = _make_box_mesh(gname, sz[0], sz[1], sz[2])
                stats["primitive_geoms"] += 1
            elif gtype == "sphere":
                sz = _parse_floats(g_el.attrib.get("size"), [0.05])
                mesh = _make_sphere_mesh(gname, sz[0])
                stats["primitive_geoms"] += 1
            elif gtype in ("cylinder", "capsule"):
                sz = _parse_floats(g_el.attrib.get("size"), [0.05, 0.1])
                rad = sz[0]
                if "fromto" in g_el.attrib:
                    g_pos, g_R, half_len = _fromto_xform(_parse_floats(g_el.attrib["fromto"], [0, 0, 0, 0, 0, 0.1]))
                else:
                    half_len = sz[1] if len(sz) >= 2 else rad
                mesh = _make_cylinder_mesh(gname, rad, half_len) if gtype == "cylinder" else _make_capsule_mesh(gname, rad, half_len)
                stats["primitive_geoms"] += 1
            else:
                continue

            mesh.materials.append(mat)
            g_col = cols[_collection_for_body(bname, gname)]
            obj = bpy.data.objects.new(gname, mesh)
            g_col.objects.link(obj)
            obj.parent = empty
            obj.location = g_pos
            obj.rotation_mode = "QUATERNION"
            obj.rotation_quaternion = g_R.to_quaternion()
            obj["physical_body"] = bname
            aircraft_objs.append(obj)

        for sub_b in body_el.findall("body"):
            build_body(sub_b, empty, is_root=False)

        return empty

    airframe_root = build_body(airframe_el, None, is_root=True)
    airframe_root["aircraft"] = "VTX JS - Luna"
    airframe_root["source_mjcf"] = "models/vtx_js_luna.xml"
    airframe_root["coordinate_frame"] = "+X forward, +Y left, +Z up (meters)"
    airframe_root["actuators"] = 11

    # Authored VTX FPV cockpit_eye camera (parented to luna_airframe, facing +X forward, included in GLB!)
    ce_data = bpy.data.cameras.new("cockpit_eye")
    ce_data.lens_unit = "FOV"
    ce_data.angle = math.radians(68.0)
    ce_data.clip_start = 0.02
    ce_data.clip_end = 2000.0
    ce_obj = bpy.data.objects.new("cockpit_eye", ce_data)
    cols["06_Cockpit_3D_Avionics"].objects.link(ce_obj)
    ce_obj.parent = airframe_root
    ce_obj.location = Vector((0.22, 0.05, 0.37))
    ce_obj.rotation_euler = Vector((1.0, 0.0, -0.06)).to_track_quat("-Z", "Y").to_euler()
    ce_obj["physical_body"] = "luna_airframe"
    ce_obj["camera_role"] = "cockpit_fpv"
    aircraft_objs.append(ce_obj)

    # Pack ALL textures into the .blend with clean relative //textures/ paths (zero host paths inside PackedFile!)
    for img in bpy.data.images:
        if img.filepath:
            src_path = Path(bpy.path.abspath(img.filepath))
            fname = img.filepath.replace("\\", "/").rsplit("/", 1)[-1]
            rel = f"//textures/{fname}"
            if src_path.is_file():
                raw = src_path.read_bytes()
                if img.packed_files:
                    img.unpack(method="REMOVE")
                img.filepath = rel
                img.filepath_raw = rel
                img.pack(data=raw, data_len=len(raw))
            else:
                img.filepath = rel
                img.filepath_raw = rel

    # Add studio lighting & inspection camera in separate collection (NOT exported to GLB)
    world = bpy.data.worlds.new("VTX_Studio_World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.045, 0.068, 0.105, 1.0)
        bg.inputs["Strength"].default_value = 0.85

    for lname, loc, energy, size, color in (
        ("VTX_Key_Sun", (8.0, -9.0, 7.5), 1400.0, 4.5, (1.0, 0.94, 0.85)),
        ("VTX_Fill_Cyan", (-7.5, 8.5, 5.0), 650.0, 5.0, (0.68, 0.88, 1.0)),
        ("VTX_Rim_Back", (-8.5, -5.0, 4.0), 550.0, 3.5, (0.85, 0.92, 1.0)),
    ):
        ldata = bpy.data.lights.new(lname, "AREA")
        ldata.energy = energy
        ldata.size = size
        ldata.color = color
        lobj = bpy.data.objects.new(lname, ldata)
        studio_col.objects.link(lobj)
        lobj.location = Vector(loc)
        lobj.rotation_euler = (Vector((-0.5, 0.0, 1.4)) - lobj.location).to_track_quat("-Z", "Y").to_euler()

    cam_data = bpy.data.cameras.new("VTX_Hero_Camera")
    cam_data.lens = 40.0
    cam_obj = bpy.data.objects.new("VTX_Hero_Camera", cam_data)
    studio_col.objects.link(cam_obj)
    cam_obj.location = Vector((7.6, -7.8, 3.4))
    cam_obj.rotation_euler = (Vector((-0.5, 0.0, 1.35)) - cam_obj.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam_obj

    # Configure Cycles CPU defaults for crisp portable preview rendering
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 32
    scene.cycles.use_denoising = False
    scene.render.resolution_x = 1280
    scene.render.resolution_y = 720
    scene.render.resolution_percentage = 100
    scene.view_settings.view_transform = "AgX"

    # 1. Save self-contained editable .blend master (zero absolute paths!)
    scene.render.filepath = "//renders/"
    OUT_BLEND.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(OUT_BLEND), compress=True, relative_remap=False)
    blend1 = OUT_BLEND.with_suffix(".blend1")
    if blend1.exists():
        blend1.unlink()

    # 2. Export clean, Blendstra/Three.js/Godot/Blender-native GLB using official Khronos glTF Blender I/O
    # Select ONLY aircraft objects + authored cockpit_eye camera (exclude studio camera & lights!)
    bpy.ops.object.select_all(action="DESELECT")
    for obj in aircraft_objs:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = airframe_root

    OUT_GLB.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(OUT_GLB),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_extras=True,
        export_cameras=True,
        export_lights=False,
        export_animations=False,
    )

    # 3. Render 2 fast Cycles verification stills directly from the saved .blend (Hero 3/4 + Starboard Side!)
    hero_png = RENDER_DIR / "blender_verify_hero34.png"
    side_png = RENDER_DIR / "blender_verify_side.png"
    if "--no-render" not in sys.argv:
        RENDER_DIR.mkdir(parents=True, exist_ok=True)
        scene.cycles.samples = 20
        scene.render.resolution_x = 960
        scene.render.resolution_y = 540

        scene.render.filepath = str(hero_png)
        bpy.ops.render.render(write_still=True)

        # Starboard profile camera to verify VTX MERIDIAN / JS - LUNA lettering & wide aft gear stance
        cam_data.lens = 50.0
        cam_obj.location = Vector((-1.1, -10.5, 1.55))
        cam_obj.rotation_euler = (Vector((-1.1, 0.0, 1.35)) - cam_obj.location).to_track_quat("-Z", "Y").to_euler()
        scene.render.filepath = str(side_png)
        bpy.ops.render.render(write_still=True)

    summary = {
        "blend_path": str(OUT_BLEND),
        "blend_size_mb": round(OUT_BLEND.stat().st_size / (1024 * 1024), 2),
        "glb_path": str(OUT_GLB),
        "glb_size_mb": round(OUT_GLB.stat().st_size / (1024 * 1024), 2),
        "materials": len(bpy.data.materials),
        "packed_images": sum(1 for i in bpy.data.images if i.packed_file),
        "hero_verify_png": str(hero_png),
        "side_verify_png": str(side_png),
        **stats,
    }
    print("LUNA_BLENDER_SUMMARY:", json.dumps(summary, indent=2))
    return summary


if __name__ == "__main__":
    build_blender_scene()
