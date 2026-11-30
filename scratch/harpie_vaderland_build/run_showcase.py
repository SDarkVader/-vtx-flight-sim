"""Renders the 360-degree Filament PBR turntable showcase video (.mp4) and 2x2 keyframe sheet."""

from __future__ import annotations

import json
import os
import sys

sys.dont_write_bytecode = True

PLUGIN_DIR = r"C:\Users\steve\.gemini\config\plugins\robotics"
SHOWCASE_SCRIPTS = os.path.join(PLUGIN_DIR, r"skills\mujoco-showcase-shot\scripts")
if SHOWCASE_SCRIPTS not in sys.path:
    sys.path.insert(0, SHOWCASE_SCRIPTS)

from absl import flags
import mujoco.mjrf as mjrf
import render_showcase_shot

flags.FLAGS(sys.argv[:1])

if sys.platform == "win32":
    _orig_ctx = mjrf.Context

    def _win_opengl_ctx(cfg=None, *args, **kwargs):
        if cfg is None:
            cfg = mjrf.ContextConfig()
        cfg.graphics_api = mjrf.GraphicsApi.GRAPHICS_API_OPENGL
        return _orig_ctx(cfg, *args, **kwargs)

    mjrf.Context = _win_opengl_ctx

WORKTREE = r"C:\Users\steve\.gemini\antigravity\worktrees\-vtx-flight-sim\mujoco_foot_rotation_diagnostic"
XML_PATH = os.path.join(WORKTREE, "scratch", "harpie_vaderland", "model.xml")
OUT_MP4 = os.path.join(WORKTREE, "scratch", "harpie_vaderland_build", "harpie_vaderland_turntable.mp4")


def main() -> None:
    res = render_showcase_shot.render_showcase_shot_video(
        asset_path=XML_PATH,
        output_mp4=OUT_MP4,
        width=960,
        height=720,
        fps=30,
        duration=8.0,
        articulation_cycles=2.0,
    )
    print("[SHOWCASE OK]", json.dumps(res, indent=2, default=str))


if __name__ == "__main__":
    main()
