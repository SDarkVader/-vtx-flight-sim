"""Links synthesized Vaderland PBR textures into harpie_vaderland.blend, packs them,
organizes the exact MuJoCo articulated rig hierarchy, and exports Vaderland/Godot-ready GLB.
"""

from __future__ import annotations

import json
import os
import sys

sys.dont_write_bytecode = True

import bpy
from mathutils import Matrix, Quaternion, Vector

WORKTREE = os.environ.get("HARPIE_WORKTREE", os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..")))
ASSET_DIR = os.environ.get("HARPIE_ASSET_DIR", os.path.join(WORKTREE, "scratch", "harpie_vaderland"))
BUILD_DIR = os.environ.get("HARPIE_BUILD_DIR", os.path.join(WORKTREE, "scratch", "harpie_vaderland_build"))
TEX_DIR = os.path.join(ASSET_DIR, "textures")
BLEND_PATH = os.path.join(BUILD_DIR, "harpie_vaderland.blend")
GLB_PATH = os.path.join(BUILD_DIR, "harpie_vaderland.glb")


def wire_pbr_material(mat_name: str, layers: dict[str, str]) -> None:
    mat = bpy.data.materials.get(mat_name)
    if mat is None:
        mat = bpy.data.materials.new(mat_name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    out.location = (450, 0)
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.location = (120, 0)
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    def load_tex(fname: str, colorspace: str, loc: tuple[int, int]):
        img_path = os.path.join(TEX_DIR, fname)
        img = bpy.data.images.load(img_path, check_existing=True)
        img.colorspace_settings.name = colorspace
        node = nt.nodes.new("ShaderNodeTexImage")
        node.image = img
        node.location = loc
        return node

    if "rgb" in layers:
        n_rgb = load_tex(layers["rgb"], "sRGB", (-320, 260))
        nt.links.new(n_rgb.outputs["Color"], bsdf.inputs["Base Color"])
    if "metallic" in layers:
        n_met = load_tex(layers["metallic"], "Non-Color", (-320, 40))
        nt.links.new(n_met.outputs["Color"], bsdf.inputs["Metallic"])
    if "roughness" in layers:
        n_rgh = load_tex(layers["roughness"], "Non-Color", (-320, -180))
        nt.links.new(n_rgh.outputs["Color"], bsdf.inputs["Roughness"])
    if "normal" in layers:
        n_nrm = load_tex(layers["normal"], "Non-Color", (-520, -400))
        nmap = nt.nodes.new("ShaderNodeNormalMap")
        nmap.location = (-200, -400)
        nt.links.new(n_nrm.outputs["Color"], nmap.inputs["Color"])
        nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])
    if "emissive" in layers:
        n_em = load_tex(layers["emissive"], "sRGB", (-320, -620))
        if "Emission Color" in bsdf.inputs:
            nt.links.new(n_em.outputs["Color"], bsdf.inputs["Emission Color"])
            bsdf.inputs["Emission Strength"].default_value = 1.65
        elif "Emission" in bsdf.inputs:
            nt.links.new(n_em.outputs["Color"], bsdf.inputs["Emission"])
            bsdf.inputs["Emission Strength"].default_value = 1.65


def main() -> None:
    with open(os.path.join(BUILD_DIR, "harpie_build_manifest.json"), "r", encoding="utf-8") as f:
        meta = json.load(f)
    with open(os.path.join(BUILD_DIR, "harpie_tex_manifest.json"), "r", encoding="utf-8") as f:
        tex_manifest = json.load(f)

    bpy.ops.wm.open_mainfile(filepath=BLEND_PATH)

    # 1. Wire all 8 high-resolution PBR texture packs
    for m_name, layers in tex_manifest.items():
        wire_pbr_material(m_name, layers)

    # 2. Pack all textures so harpie_vaderland.blend is 100% self-contained
    bpy.ops.file.pack_all()

    # 3. Build articulated body Empty hierarchy matching MuJoCo tree (for Godot/Vaderland + Blender rigging)
    parent_map = {
        "harpie_vaderland": None,
        "fuel_tank": "harpie_vaderland",
        "head_neck": "harpie_vaderland",
        "upper_arm_l": "harpie_vaderland",
        "forearm_l": "upper_arm_l",
        "hand_l": "forearm_l",
        "upper_arm_r": "harpie_vaderland",
        "forearm_r": "upper_arm_r",
        "hand_r": "forearm_r",
        "thigh_l": "harpie_vaderland",
        "shank_l": "thigh_l",
        "foot_l": "shank_l",
        "thigh_r": "harpie_vaderland",
        "shank_r": "thigh_r",
        "foot_r": "shank_r",
        "elevon_left": "harpie_vaderland",
        "elevon_right": "harpie_vaderland",
        "pod_dorsal_left": "harpie_vaderland",
        "nozzle_dorsal_left": "pod_dorsal_left",
        "pod_dorsal_right": "harpie_vaderland",
        "nozzle_dorsal_right": "pod_dorsal_right",
    }

    bf = meta["body_frames"]
    rig_nodes: dict[str, bpy.types.Object] = {}
    for b_name, p_name in parent_map.items():
        if b_name in bpy.data.objects:
            rig_nodes[b_name] = bpy.data.objects[b_name]
            continue
        empty = bpy.data.objects.new(b_name, None)
        empty.empty_display_type = "PLAIN_AXES"
        empty.empty_display_size = 0.04
        bpy.context.scene.collection.objects.link(empty)
        w_pos = Vector(bf[b_name]["pos"])
        w_quat = Quaternion(bf[b_name]["quat_wxyz"])
        w_mat = Matrix.Translation(w_pos) @ w_quat.to_matrix().to_4x4()
        if p_name is not None:
            p_obj = rig_nodes[p_name]
            empty.parent = p_obj
            empty.matrix_local = p_obj.matrix_world.inverted() @ w_mat
        else:
            empty.matrix_world = w_mat
            empty["vtx_asset"] = "harpie_vaderland"
            empty["total_mass_kg"] = 113.0
            empty["wingspan_m"] = 3.6
            empty["stature_m"] = 1.85
        bpy.context.view_layer.update()
        rig_nodes[b_name] = empty

    # Parent every visual mesh cleanly to its owning body Empty while preserving exact world pose
    vis_meta = meta["visual_meshes"]
    for obj_name, info in vis_meta.items():
        obj = bpy.data.objects.get(obj_name)
        if obj is None:
            continue
        b_node = rig_nodes[info["body"]]
        world_m = obj.matrix_world.copy()
        obj.parent = b_node
        obj.matrix_local = b_node.matrix_world.inverted() @ world_m

    bpy.context.view_layer.update()

    # Save finalized self-contained `.blend`
    bpy.ops.wm.save_as_mainfile(filepath=BLEND_PATH)
    print(f"[BLEND OK] Saved packed & rigged {BLEND_PATH}")

    # Export clean glTF 2.0 `.glb` with embedded PBR textures for Godot/Vaderland!
    bpy.ops.export_scene.gltf(
        filepath=GLB_PATH,
        export_format="GLB",
        export_yup=True,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_extras=True,
        export_animations=False,
        export_cameras=False,
        export_lights=False,
    )
    glb_size_mb = os.path.getsize(GLB_PATH) / (1024.0 * 1024.0)
    print(f"[GLB OK] Exported {GLB_PATH} ({glb_size_mb:.2f} MB)")


if __name__ == "__main__":
    main()
