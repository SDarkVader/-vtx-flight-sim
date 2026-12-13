#!/usr/bin/env python3
"""
Record 400 Hz MuJoCo dual-mode (Road -> Banked Lean Turn -> Hover Lift-Off ->
Hover Cruise -> Spin-Matched Touchdown -> Stop) trajectories for both R0.1
profiles (nv001 and drawing_r01), export 30 fps keyframe JSON for Blender/GLB
animation embedding, and render a 1280x720 30 fps H.264 MP4 video directly
from the 400 Hz MuJoCo visual-mesh model.
"""
from __future__ import annotations

import json
import math
import subprocess
import sys
from pathlib import Path
from typing import Dict, List

import mujoco
import numpy as np

WORKTREE_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(WORKTREE_ROOT / "src"))

from vtx.nevaldi.plant import ControlCommand, NevaldiController, NevaldiEnvironment, quat_to_euler_xyz
from vtx.nevaldi.profiles import PROFILES

DERIVED_DIR = WORKTREE_ROOT / "assets" / "derived" / "nevaldi"
MUJOCO_DIR = DERIVED_DIR / "mujoco"
IMAGES_DIR = WORKTREE_ROOT / "docs" / "nevaldi" / "images"


def schedule_dualmode_cmd(t: float, hover_gap_m: float) -> ControlCommand:
    """12.0 s continuous 400 Hz dual-mode maneuver."""
    if t < 0.8:
        return ControlCommand(target_speed_mps=0.0, brake_fraction=0.25, request_hover=False)
    if t < 3.0:
        return ControlCommand(target_speed_mps=18.0, request_hover=False)
    if t < 5.6:
        ramp = min(1.0, (t - 3.0) / 0.8)
        return ControlCommand(
            target_speed_mps=17.0,
            target_yaw_rate_radps=0.40 * ramp,
            request_hover=False,
        )
    if t < 6.4:
        return ControlCommand(target_speed_mps=15.0, target_yaw_rate_radps=0.0, request_hover=False)
    if t < 9.6:
        return ControlCommand(
            target_speed_mps=14.0,
            target_yaw_rate_radps=0.0,
            request_hover=True,
            target_hover_gap_m=hover_gap_m,
        )
    if t < 11.1:
        return ControlCommand(target_speed_mps=10.0, request_hover=False)
    return ControlCommand(target_speed_mps=0.0, brake_fraction=0.85, request_hover=False)


def run_profile_replay(profile_id: str, render_mp4: bool = False) -> Dict[str, object]:
    p = PROFILES[profile_id]
    xml_path = MUJOCO_DIR / f"nevaldi_{profile_id}_visual.xml"
    env = NevaldiEnvironment(p, occupied=True, xml_path=str(xml_path))
    ctrl = NevaldiController(env)
    env.reset()
    ctrl.reset()

    fps = 30
    duration_s = 12.0
    total_frames = int(duration_s * fps) + 1  # 361 frames (0..360)
    steps_per_frame = p.sim_rate_hz / float(fps)  # 13.3333 steps/frame

    renderer = None
    ffmpeg_proc = None
    mp4_path = IMAGES_DIR / f"nevaldi_{profile_id}_400hz_dualmode_sim.mp4"
    if render_mp4:
        IMAGES_DIR.mkdir(parents=True, exist_ok=True)
        renderer = mujoco.Renderer(env.model, height=720, width=1280)
        ffmpeg_cmd = [
            "ffmpeg",
            "-y",
            "-f", "rawvideo",
            "-vcodec", "rawvideo",
            "-pix_fmt", "rgb24",
            "-s", "1280x720",
            "-r", str(fps),
            "-i", "-",
            "-c:v", "libx264",
            "-pix_fmt", "yuv420p",
            "-crf", "20",
            "-preset", "medium",
            "-movflags", "+faststart",
            str(mp4_path),
        ]
        ffmpeg_proc = subprocess.Popen(ffmpeg_cmd, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

    cam = mujoco.MjvCamera()
    cam.type = mujoco.mjtCamera.mjCAMERA_TRACKING
    cam.trackbodyid = env.chassis_id
    cam.distance = 4.6
    cam.elevation = -14.0
    cam.azimuth = 142.0

    opt = mujoco.MjvOption()
    opt.geomgroup[0] = 1
    opt.geomgroup[1] = 0
    opt.geomgroup[2] = 0
    opt.geomgroup[3] = 0

    frames: List[Dict[str, object]] = []
    step_accum = 0.0
    sim_step = 0
    rotor_angle = 0.0
    last_fr = None

    for frame_idx in range(total_frames):
        target_step = int(round(frame_idx * steps_per_frame))
        while sim_step < target_step:
            t_now = sim_step * p.dt
            cmd = schedule_dualmode_cmd(t_now, p.hover_tyre_gap_m)
            last_fr = ctrl.step(cmd)
            lift_sum = last_fr.lift_act_fl_n + last_fr.lift_act_fr_n + last_fr.lift_act_rl_n + last_fr.lift_act_rr_n
            rotor_omega = 55.0 * math.sqrt(max(0.0, lift_sum) / max(1.0, p.peak_vertical_lift_n))
            rotor_angle += rotor_omega * p.dt
            sim_step += 1

        data = env.data
        roll, pitch, yaw = quat_to_euler_xyz(data.qpos[3:7])
        pos_z = float(data.qpos[2])
        q_steer = float(data.qpos[env.qpos_steer])
        q_susp_f = float(data.qpos[env.qpos_susp_f])
        q_susp_r = float(data.qpos[env.qpos_susp_r])
        q_fw = float(data.qpos[env.model.jnt_qposadr[env.j_fw_id]])
        q_rw = float(data.qpos[env.model.jnt_qposadr[env.j_rw_id]])
        mode_str = last_fr.mode if last_fr else "ROAD"
        speed_mps = float(math.hypot(data.qvel[0], data.qvel[1]))
        gap_m = float(last_fr.tyre_clearance_m) if last_fr else 0.0

        frames.append(
            {
                "frame": frame_idx,
                "t_s": round(frame_idx / float(fps), 4),
                "mode": mode_str,
                "speed_mps": round(speed_mps, 3),
                "tyre_clearance_m": round(gap_m, 4),
                "chassis_z_m": round(pos_z, 5),
                "roll_rad": round(roll, 5),
                "pitch_rad": round(pitch, 5),
                "yaw_rad": round(yaw, 5),
                "steer_rad": round(q_steer, 5),
                "susp_f_m": round(q_susp_f, 5),
                "susp_r_m": round(q_susp_r, 5),
                "fw_rad": round(q_fw, 5),
                "rw_rad": round(q_rw, 5),
                "rotor_rad": round(rotor_angle, 5),
            }
        )

        if renderer is not None and ffmpeg_proc is not None and ffmpeg_proc.stdin is not None:
            # Slow graceful chase camera orbit following heading
            cam.azimuth = 142.0 + math.degrees(yaw) + 14.0 * math.sin(2.0 * math.pi * frame_idx / total_frames)
            cam.elevation = -14.0 - 4.0 * math.sin(math.pi * frame_idx / total_frames)
            renderer.update_scene(data, camera=cam, scene_option=opt)
            rgb = renderer.render()
            ffmpeg_proc.stdin.write(rgb.tobytes())

    if ffmpeg_proc is not None:
        if ffmpeg_proc.stdin:
            ffmpeg_proc.stdin.close()
        err = ffmpeg_proc.stderr.read() if ffmpeg_proc.stderr else b""
        rc = ffmpeg_proc.wait()
        if rc != 0:
            raise RuntimeError(f"ffmpeg failed (rc={rc}): {err.decode('utf-8', errors='replace')}")
        print(f"[MP4] Rendered 400 Hz MuJoCo dual-mode video: {mp4_path} ({mp4_path.stat().st_size / 1024:.1f} KiB)")

    if renderer is not None:
        renderer.close()

    out_json = DERIVED_DIR / f"mujoco_replay_30fps_{profile_id}.json"
    payload = {
        "profile_id": profile_id,
        "sim_rate_hz": p.sim_rate_hz,
        "sample_fps": fps,
        "duration_s": duration_s,
        "total_frames": total_frames,
        "max_speed_mps": max(f["speed_mps"] for f in frames),
        "max_abs_roll_deg": round(max(abs(math.degrees(f["roll_rad"])) for f in frames), 2),
        "max_tyre_clearance_m": round(max(f["tyre_clearance_m"] for f in frames), 4),
        "frames": frames,
    }
    out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(
        f"[REPLAY] {profile_id}: {total_frames} frames @ {fps} fps | "
        f"max_v={payload['max_speed_mps']:.1f} m/s | max_roll={payload['max_abs_roll_deg']:.1f} deg | "
        f"max_hover_gap={payload['max_tyre_clearance_m']:.3f} m -> {out_json.name}"
    )
    return payload


def main() -> None:
    skip_mp4 = "--skip-mp4" in sys.argv
    run_profile_replay("nv001", render_mp4=not skip_mp4)
    run_profile_replay("drawing_r01", render_mp4=False)


if __name__ == "__main__":
    main()
