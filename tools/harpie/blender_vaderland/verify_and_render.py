"""Combined static hygiene, collision alignment, Blender backface diagnostic, and Filament PBR inspection."""

from __future__ import annotations

import json
import os
import sys

sys.dont_write_bytecode = True

os.environ["MUJOCO_BLENDER_BIN"] = r"C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"

PLUGIN_DIR = r"C:\Users\steve\.gemini\config\plugins\robotics"
for sub in (
    r"skills\blender-creation\scripts",
    r"skills\mujoco-audit\scripts",
    r"skills\mujoco-showcase-shot\scripts",
):
    p = os.path.join(PLUGIN_DIR, sub)
    if p not in sys.path:
        sys.path.insert(0, p)

from absl import flags
import asset_build_utils as abu
import audit_scenarios
import mujoco
import mujoco.mjrf as mjrf
import numpy as np
import render_showcase_shot

flags.FLAGS(sys.argv[:1])

# Windows MuJoCo 4.0.1 Filament wheel supports GRAPHICS_API_OPENGL (RTX GPU);
# redirect DEFAULT/VULKAN ContextConfig to OPENGL without modifying plugin files.
if sys.platform == "win32":
    _orig_ctx = mjrf.Context
    def _win_opengl_ctx(cfg=None, *args, **kwargs):
        if cfg is None:
            cfg = mjrf.ContextConfig()
        cfg.graphics_api = mjrf.GraphicsApi.GRAPHICS_API_OPENGL
        return _orig_ctx(cfg, *args, **kwargs)
    mjrf.Context = _win_opengl_ctx

WORKTREE = os.environ.get("HARPIE_WORKTREE", os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..")))
ASSET_DIR = os.environ.get("HARPIE_ASSET_DIR", os.path.join(WORKTREE, "scratch", "harpie_vaderland"))
BUILD_DIR = os.environ.get("HARPIE_BUILD_DIR", os.path.join(WORKTREE, "scratch", "harpie_vaderland_build"))
XML_PATH = os.path.join(ASSET_DIR, "model.xml")
BLEND_PATH = os.path.join(BUILD_DIR, "harpie_vaderland.blend")
BASELINE_DIR = r"C:\Users\steve\Documents\Github\vtx-harpie-cirque-results-20261126\blendstra-physics"


def main() -> None:
    print("=== 1. Static & Mesh Hygiene ===")
    hygiene = audit_scenarios.validate_static_and_mesh_hygiene(XML_PATH)
    print(f"Hygiene passed: {hygiene['passed']}")
    if hygiene.get("errors"):
        print("Hygiene ERRORS:", hygiene["errors"])
    if hygiene.get("warnings"):
        print("Hygiene WARNINGS:", hygiene["warnings"][:10])

    print("\n=== 2. MuJoCo Compile, Collision Alignment & Joint Settle ===")
    m = mujoco.MjModel.from_xml_path(XML_PATH)
    d = mujoco.MjData(m)
    mujoco.mj_forward(m, d)
    align_res = audit_scenarios.compute_collision_alignment_summary(m, d)
    print("Collision Alignment:", json.dumps(align_res, indent=2))

    # 100-step stability check
    for _ in range(100):
        mujoco.mj_step(m, d)
    max_qacc = float(np.max(np.abs(d.qacc))) if d.qacc.size else 0.0
    print(f"100-step settle max |qacc|: {max_qacc:.4f}")
    assert max_qacc < 1e4, f"Unstable joint settle: {max_qacc}"
    mujoco.mj_resetData(m, d)
    mujoco.mj_forward(m, d)

    print("\n=== 3. Blender Backface & Cavity Diagnostic ===")
    diag = abu.render_blender_diagnostic_sheet(
        blend_path=BLEND_PATH,
        out_png=os.path.join(BUILD_DIR, "blender_diag_sheet.jpg"),
        xml_path=XML_PATH,
        panel_size=480,
    )
    print("Blender Diag:", diag)
    assert not diag["has_backfaces"], f"Flipped faces: {diag['backface_pixels_per_view']}"

    print("\n=== 4. Wireframe & UV Layout Sheet ===")
    render_showcase_shot.render_wireframe_and_uv_sheet(
        XML_PATH,
        out_png=os.path.join(BUILD_DIR, "wireframe_and_uv_sheet.jpg"),
        panel_size=440,
    )

    print("\n=== 5. 6-View Filament PBR Inspection Sheet ===")
    render_showcase_shot.render_6view_inspection_sheet(
        XML_PATH,
        out_png=os.path.join(BUILD_DIR, "six_view_inspection_sheet.jpg"),
        panel_size=440,
    )

    print("\n=== 6. Baseline vs Vaderland Filament Comparison & Close-Up Details ===")
    ref_specs = [
        {
            "ref_path": os.path.join(BASELINE_DIR, "qa-front.png"),
            "label": "Front-Right 3/4 (Baseline vs Vaderland)",
            "azimuth": 145.0,
            "elevation": -18.0,
            "white_bg": False,
            "crop_boxes_norm": [
                ("Helmet, Chest Carapace & Harness", (0.34, 0.06, 0.66, 0.44)),
                ("Legs, Exo Struts & Landing Skids", (0.30, 0.54, 0.70, 0.96)),
            ],
        },
        {
            "ref_path": os.path.join(BASELINE_DIR, "qa-rear.png"),
            "label": "Rear-Left 3/4 (Baseline vs Vaderland)",
            "azimuth": 325.0,
            "elevation": -18.0,
            "white_bg": False,
            "crop_boxes_norm": [
                ("Dorsal Pack, Twin Turbojets & TVC Nozzles", (0.30, 0.14, 0.70, 0.66)),
                ("MH 60 Swept Wing, Elevon & Winglet", (0.04, 0.34, 0.48, 0.88)),
            ],
        },
    ]
    render_showcase_shot.render_side_by_side_comparison(
        XML_PATH,
        ref_specs=ref_specs,
        out_png=os.path.join(BUILD_DIR, "ref_vs_filament_comparison.jpg"),
        detail_crops_out_png=os.path.join(BUILD_DIR, "render_details_grid.jpg"),
        white_bg=False,
    )

    summary = {
        "hygiene_passed": hygiene["passed"],
        "hygiene_errors": hygiene.get("errors", []),
        "hygiene_warnings_count": len(hygiene.get("warnings", [])),
        "collision_alignment": align_res,
        "blender_has_backfaces": diag["has_backfaces"],
        "max_qacc_100_steps": max_qacc,
        "total_mass_kg": float(np.sum(m.body_mass[1:])),
        "nbody": int(m.nbody - 1),
        "njnt": int(m.njnt),
        "nu": int(m.nu),
        "nsite": int(m.nsite),
    }
    with open(os.path.join(BUILD_DIR, "verify_summary.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=2)
    print("\n=== VERIFY SUMMARY ===")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
