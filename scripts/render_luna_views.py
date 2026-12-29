"""Render 8x MSAA exterior & glass-cockpit verification views for VTX JS - Luna."""
from __future__ import annotations

from pathlib import Path
import mujoco
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[1]
MODEL_PATH = REPO_ROOT / "models" / "vtx_js_luna.xml"
OUT_DIR = REPO_ROOT / "reports" / "luna_renders"


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    model = mujoco.MjModel.from_xml_path(str(MODEL_PATH))
    data = mujoco.MjData(model)
    mujoco.mj_resetData(model, data)
    data.qpos[0] = -150.0
    for _ in range(int(1.0 / model.opt.timestep)):
        mujoco.mj_step(model, data)

    renderer = mujoco.Renderer(model, height=720, width=1280)
    opt = mujoco.MjvOption()
    opt.geomgroup[3] = 0

    for name, az, el, dist in (
        ("luna_hero_three_quarter", 148.0, -14.0, 10.8),
        ("luna_rear_meridian_chase", 34.0, -14.0, 11.2),
        ("luna_side_profile", 90.0, -5.0, 11.5),
        ("luna_top_planform", 90.0, -82.0, 14.5),
        ("luna_front_prop", 180.0, -7.0, 8.8),
    ):
        cam = mujoco.MjvCamera()
        cam.lookat[:] = [data.qpos[0] - 0.5, data.qpos[1], data.qpos[2] + 0.15]
        cam.azimuth = az
        cam.elevation = el
        cam.distance = dist
        renderer.update_scene(data, camera=cam, scene_option=opt)
        Image.fromarray(renderer.render()).save(OUT_DIR / f"{name}.png")

    for cam_name in ("cockpit_pilot", "cockpit_avionics"):
        renderer.update_scene(data, camera=cam_name, scene_option=opt)
        Image.fromarray(renderer.render()).save(OUT_DIR / f"luna_{cam_name}.png")

    print(f"Rendered 7 verification views to {OUT_DIR}")


if __name__ == "__main__":
    main()
