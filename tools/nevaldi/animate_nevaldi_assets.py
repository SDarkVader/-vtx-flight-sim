#!/usr/bin/env python3
"""
Embed physically grounded control & dual-mode movement animations into both
VTX JS - Nevaldi (R0.1) Blender masters (.blend) and all three glTF 2.0 (.glb)
inspection files.

Run via Blender 4.0.2:
    blender --background --python tools/nevaldi/animate_nevaldi_assets.py

Animations embedded in every .blend (NLA tracks) and exported in every .glb:
  1. 01_Full_Controls_And_DualMode_Showcase  (12.0 s @ 30 fps, default timeline)
  2. 02_Steering_Sweep                       (4.0 s  @ 30 fps)
  3. 03_Suspension_Travel                    (4.0 s  @ 30 fps)
  4. 04_Road_Drive_And_Lean                  (4.0 s  @ 30 fps)
  5. 05_Hover_Liftoff_And_Touchdown          (6.0 s  @ 30 fps)
  6. 06_MuJoCo_400Hz_Physics_DualMode        (12.0 s @ 30 fps, live 400 Hz replay)

Frame 0 and the static rest pose remain exact road-datum q=0 (tyre bottoms at Z=0).
"""
from __future__ import annotations

import hashlib
import json
import math
import struct
from pathlib import Path
from typing import Dict, List, Tuple

import bpy
from mathutils import Euler, Quaternion, Vector

WORKTREE_ROOT = Path(__file__).resolve().parents[2]
DERIVED_DIR = WORKTREE_ROOT / "assets" / "derived" / "nevaldi"
PUBLIC_ASSETS_DIR = WORKTREE_ROOT / "public" / "assets"
MANIFEST_PATH = DERIVED_DIR / "asset_build_manifest.json"

FPS = 30

PROFILE_PARAMS = {
    "nv001": {
        "blend_file": DERIVED_DIR / "nevaldi-nv001-master.blend",
        "visual_glb": PUBLIC_ASSETS_DIR / "nevaldi-nv001-visual.glb",
        "physics_glb": DERIVED_DIR / "nevaldi-nv001-inspection-physics.glb",
        "rake_deg": 22.0,
        "steer_lim_deg": 28.0,
        "hover_gap_m": 0.35,
        "front_r_m": 0.38,
        "rear_r_m": 0.41,
        "replay_json": DERIVED_DIR / "mujoco_replay_30fps_nv001.json",
    },
    "drawing_r01": {
        "blend_file": DERIVED_DIR / "nevaldi-drawing-r01-master.blend",
        "visual_glb": DERIVED_DIR / "nevaldi-drawing-r01-visual.glb",
        "physics_glb": None,
        "rake_deg": 22.0,
        "steer_lim_deg": 24.0,
        "hover_gap_m": 0.30,
        "front_r_m": 0.42,
        "rear_r_m": 0.42,
        "replay_json": DERIVED_DIR / "mujoco_replay_30fps_drawing_r01.json",
    },
}

ANIMATED_OBJECT_NAMES = [
    "chassis",
    "front_steer",
    "front_fork_lower",
    "front_wheel",
    "rear_swingarm",
    "rear_wheel",
    "vis_duct_rotor_fl",
    "vis_duct_rotor_fr",
    "vis_duct_rotor_rl",
    "vis_duct_rotor_rr",
]


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    if edge1 <= edge0:
        return 1.0 if x >= edge1 else 0.0
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def smootherstep(edge0: float, edge1: float, x: float) -> float:
    if edge1 <= edge0:
        return 1.0 if x >= edge1 else 0.0
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)


def bell(t: float, t0: float, t1: float) -> float:
    if t <= t0 or t >= t1:
        return 0.0
    u = (t - t0) / (t1 - t0)
    return 0.5 * (1.0 - math.cos(2.0 * math.pi * u))


def recenter_duct_rotors() -> None:
    """Move each duct rotor object's origin to its own shaft center without moving world vertices."""
    for tag in ("fl", "fr", "rl", "rr"):
        obj = bpy.data.objects.get(f"vis_duct_rotor_{tag}")
        if obj is None or obj.type != "MESH":
            continue
        if obj.location.length > 0.05:
            # Already recentered
            continue
        xs = [v.co.x for v in obj.data.vertices]
        ys = [v.co.y for v in obj.data.vertices]
        zs = [v.co.z for v in obj.data.vertices]
        cx = 0.5 * (min(xs) + max(xs))
        cy = 0.5 * (min(ys) + max(ys))
        cz = 0.5 * (min(zs) + max(zs))
        offset = Vector((cx, cy, cz))
        for v in obj.data.vertices:
            v.co -= offset
        obj.data.update()
        obj.location = offset


def clear_existing_animations() -> None:
    for obj in bpy.data.objects:
        if obj.animation_data is not None:
            obj.animation_data_clear()
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act, do_unlink=True)


def compute_sample_state_showcase(t: float, cfg: dict) -> dict:
    """
    01_Full_Controls_And_DualMode_Showcase (0..12.0 s):
      0.0-2.0 s : Steering sweep (0 -> +lock -> -lock -> 0)
      2.0-4.0 s : Suspension travel (+88 mm bump -> -48 mm droop -> 0)
      4.0-6.5 s : Road acceleration + -26 deg banked cornering lean & counter-steer
      6.5-10.5s : Hover lift-off (0.35/0.30 m), unloaded wheel droop, 4-duct rotor spin, pitch/roll trim
      10.5-12.0s: Spin-matched touchdown, compression settle, return to exact q=0 datum
    """
    steer_lim = math.radians(cfg["steer_lim_deg"])
    hover_h = cfg["hover_gap_m"]
    rf = cfg["front_r_m"]
    rr = cfg["rear_r_m"]

    steer = 0.0
    susp_f = 0.0
    susp_r = 0.0
    chassis_z = 0.0
    roll = 0.0
    pitch = 0.0
    yaw = 0.0

    # Phase 1: Steering sweep (0.15 -> 1.95 s)
    if 0.15 <= t <= 1.95:
        u = (t - 0.15) / 1.80
        steer = steer_lim * math.sin(2.0 * math.pi * u) * (1.0 - 0.08 * math.cos(2.0 * math.pi * u))
        if u < 0.08:
            steer *= smoothstep(0.0, 0.08, u)
        elif u > 0.92:
            steer *= smoothstep(1.0, 0.92, u)

    # Phase 2: Suspension bump & droop (2.10 -> 3.90 s)
    if 2.10 <= t <= 3.90:
        u = (t - 2.10) / 1.80
        if u < 0.5:
            # Compression bump (+88 mm)
            b = math.sin(math.pi * (u / 0.5)) ** 1.3
            susp_f = 0.088 * b
            susp_r = 0.088 * b
            chassis_z = -0.082 * b  # Chassis dips while tyres stay planted on road!
        else:
            # Rebound droop (-48 mm)
            d = math.sin(math.pi * ((u - 0.5) / 0.5)) ** 1.3
            susp_f = -0.048 * d
            susp_r = -0.048 * d
            chassis_z = +0.045 * d

    # Phase 3: Road drive + banked cornering lean (4.0 -> 6.4 s)
    if 4.0 <= t <= 6.4:
        lean_env = bell(t, 4.3, 6.2)
        roll = -math.radians(26.0) * lean_env
        # Subtle physical counter-steer / steady turn steer
        steer = math.radians(5.5) * lean_env
        # Subtle suspension compression from cornering centripetal g-load (~1.11g)
        susp_f = 0.018 * lean_env
        susp_r = 0.020 * lean_env
        chassis_z = -0.016 * lean_env

    # Phase 4 & 5: Hover lift-off, trim cruise & touchdown (6.5 -> 11.8 s)
    if 6.5 <= t <= 11.8:
        lift_up = smootherstep(6.5, 7.7, t)
        lift_down = 1.0 - smootherstep(10.2, 11.2, t)
        hover_blend = lift_up * lift_down
        # Smooth altitude hold with gentle 0.015 m hover bob
        bob = 0.014 * math.sin(2.0 * math.pi * 0.65 * (t - 7.7)) * smootherstep(7.4, 8.0, t) * (1.0 - smootherstep(9.9, 10.4, t))
        chassis_z = hover_h * hover_blend + bob

        # Unloaded wheel droop while airborne (-44 mm)
        air_droop = -0.044 * hover_blend
        # Touchdown absorption bump right at t = 11.2 -> 11.75 s
        td_bump = 0.036 * bell(t, 11.05, 11.75)
        susp_f = air_droop + td_bump
        susp_r = air_droop + td_bump * 1.05
        if td_bump > 0.0:
            chassis_z -= 0.030 * bell(t, 11.05, 11.75)

        # Forward hover cruise pitch-down (-4.2 deg) & gentle roll/yaw stabilization trim
        cruise_env = bell(t, 7.8, 10.2)
        pitch = math.radians(4.2) * cruise_env  # +Y pitch rotates nose DOWN in +X fwd / +Y left / +Z up!
        roll = math.radians(5.5) * math.sin(2.0 * math.pi * (t - 7.8) / 2.4) * cruise_env
        yaw = math.radians(6.0) * math.sin(2.0 * math.pi * (t - 7.8) / 2.4) * cruise_env

    return {
        "chassis_z": chassis_z,
        "roll": roll,
        "pitch": pitch,
        "yaw": yaw,
        "steer": steer,
        "susp_f": susp_f,
        "susp_r": susp_r,
        "road_speed": 14.0 * bell(t, 4.0, 6.6) + 7.0 * bell(t, 10.6, 11.75),
        "rotor_speed": 42.0 * (smootherstep(6.4, 7.3, t) * (1.0 - smootherstep(10.6, 11.5, t))),
    }


def compute_sample_state_steer(t: float, cfg: dict) -> dict:
    lim = math.radians(cfg["steer_lim_deg"])
    u = t / 4.0
    env = smoothstep(0.0, 0.08, u) * smoothstep(1.0, 0.92, u)
    return {
        "chassis_z": 0.0, "roll": 0.0, "pitch": 0.0, "yaw": 0.0,
        "steer": lim * math.sin(2.0 * math.pi * u) * env,
        "susp_f": 0.0, "susp_r": 0.0, "road_speed": 0.0, "rotor_speed": 0.0,
    }


def compute_sample_state_suspension(t: float, cfg: dict) -> dict:
    u = t / 4.0
    if u < 0.5:
        b = math.sin(math.pi * (u / 0.5)) ** 1.3
        sf = sr = 0.090 * b
        cz = -0.084 * b
    else:
        d = math.sin(math.pi * ((u - 0.5) / 0.5)) ** 1.3
        sf = sr = -0.050 * d
        cz = 0.047 * d
    return {
        "chassis_z": cz, "roll": 0.0, "pitch": 0.0, "yaw": 0.0,
        "steer": 0.0, "susp_f": sf, "susp_r": sr, "road_speed": 0.0, "rotor_speed": 0.0,
    }


def compute_sample_state_road_lean(t: float, cfg: dict) -> dict:
    u = t / 4.0
    env = smoothstep(0.0, 0.12, u) * smoothstep(1.0, 0.88, u)
    roll = -math.radians(28.0) * math.sin(2.0 * math.pi * u) * env
    steer = -0.22 * roll
    comp = 0.020 * abs(math.sin(2.0 * math.pi * u)) * env
    return {
        "chassis_z": -0.018 * abs(math.sin(2.0 * math.pi * u)) * env,
        "roll": roll, "pitch": 0.0, "yaw": 0.0,
        "steer": steer, "susp_f": comp, "susp_r": comp,
        "road_speed": 14.0 * env, "rotor_speed": 0.0,
    }


def compute_sample_state_hover(t: float, cfg: dict) -> dict:
    h = cfg["hover_gap_m"]
    up = smootherstep(0.3, 1.5, t)
    down = 1.0 - smootherstep(4.2, 5.3, t)
    blend = up * down
    cruise = bell(t, 1.6, 4.2)
    bob = 0.015 * math.sin(2.0 * math.pi * 0.8 * (t - 1.5)) * cruise
    td = 0.036 * bell(t, 5.15, 5.85)
    return {
        "chassis_z": h * blend + bob - 0.030 * bell(t, 5.15, 5.85),
        "roll": math.radians(5.0) * math.sin(2.0 * math.pi * (t - 1.6) / 2.6) * cruise,
        "pitch": math.radians(4.5) * cruise,
        "yaw": math.radians(5.0) * math.sin(2.0 * math.pi * (t - 1.6) / 2.6) * cruise,
        "steer": 0.0,
        "susp_f": -0.045 * blend + td,
        "susp_r": -0.045 * blend + td,
        "road_speed": 6.0 * bell(t, 4.6, 5.7),
        "rotor_speed": 46.0 * (smootherstep(0.2, 1.0, t) * (1.0 - smootherstep(4.7, 5.6, t))),
    }


def build_clip_tracks(
    clip_name: str,
    n_frames: int,
    samples: List[dict],
    objs: Dict[str, bpy.types.Object],
    base_locs: Dict[str, Vector],
    cfg: dict,
) -> None:
    """Create synchronized per-object Actions pushed onto identically named NLA tracks."""
    rake_rad = math.radians(cfg["rake_deg"])
    u_rake = Vector((-math.sin(rake_rad), 0.0, math.cos(rake_rad))).normalized()
    y_axis = Vector((0.0, 1.0, 0.0))
    z_axis = Vector((0.0, 0.0, 1.0))

    actions: Dict[str, bpy.types.Action] = {}
    for name in ANIMATED_OBJECT_NAMES:
        act = bpy.data.actions.new(name=f"{clip_name}__{name}")
        act.use_fake_user = True
        actions[name] = act

    prev_quats: Dict[str, Quaternion] = {}

    def insert_loc(obj_name: str, frame: int, loc: Vector) -> None:
        act = actions[obj_name]
        for idx in range(3):
            fc = act.fcurves.find("location", index=idx)
            if fc is None:
                fc = act.fcurves.new("location", index=idx)
            kp = fc.keyframe_points.insert(frame, float(loc[idx]), options={"FAST"})
            kp.interpolation = "LINEAR"

    def insert_quat(obj_name: str, frame: int, q: Quaternion) -> None:
        q = q.normalized()
        if obj_name in prev_quats and q.dot(prev_quats[obj_name]) < 0.0:
            q = -q
        prev_quats[obj_name] = q.copy()
        act = actions[obj_name]
        for idx in range(4):
            fc = act.fcurves.find("rotation_quaternion", index=idx)
            if fc is None:
                fc = act.fcurves.new("rotation_quaternion", index=idx)
            kp = fc.keyframe_points.insert(frame, float(q[idx]), options={"FAST"})
            kp.interpolation = "LINEAR"

    for f_idx in range(n_frames):
        s = samples[f_idx]
        # 1. Chassis: Z lift + Roll/Pitch/Yaw (intrinsic XYZ Euler -> Quaternion)
        ch_loc = base_locs["chassis"] + Vector((0.0, 0.0, s["chassis_z"]))
        ch_quat = Euler((s["roll"], s["pitch"], s["yaw"]), "XYZ").to_quaternion()
        insert_loc("chassis", f_idx, ch_loc)
        insert_quat("chassis", f_idx, ch_quat)

        # 2. Front steering: exact rotation around 22 deg rake axis
        st_quat = Quaternion(u_rake, s["steer"])
        insert_quat("front_steer", f_idx, st_quat)

        # 3. Front fork lower: exact telescopic slide along rake axis
        fl_loc = base_locs["front_fork_lower"] + u_rake * s["susp_f"]
        insert_loc("front_fork_lower", f_idx, fl_loc)

        # 4. Front wheel: spin around +Y
        fw_quat = Quaternion(y_axis, s["fw_rad"])
        insert_quat("front_wheel", f_idx, fw_quat)

        # 5. Rear swingarm: vertical slide along +Z
        rs_loc = base_locs["rear_swingarm"] + Vector((0.0, 0.0, s["susp_r"]))
        insert_loc("rear_swingarm", f_idx, rs_loc)

        # 6. Rear wheel: spin around +Y
        rw_quat = Quaternion(y_axis, s["rw_rad"])
        insert_quat("rear_wheel", f_idx, rw_quat)

        # 7. Four counter-rotating hover lift-fan rotors (FL/RR +Z, FR/RL -Z)
        for tag, sign in (("fl", 1.0), ("fr", -1.0), ("rl", -1.0), ("rr", 1.0)):
            r_name = f"vis_duct_rotor_{tag}"
            if r_name in objs:
                insert_quat(r_name, f_idx, Quaternion(z_axis, sign * s["rotor_rad"]))

    # Finalize fcurve handles and push each object's Action onto a shared-name NLA track
    for name in ANIMATED_OBJECT_NAMES:
        obj = objs.get(name)
        if obj is None:
            continue
        act = actions[name]
        for fc in act.fcurves:
            fc.update()
        if obj.animation_data is None:
            obj.animation_data_create()
        track = obj.animation_data.nla_tracks.new()
        track.name = clip_name
        strip = track.strips.new(name=clip_name, start=0, action=act)
        strip.frame_start = 0
        strip.frame_end = n_frames - 1
        strip.action_frame_start = 0
        strip.action_frame_end = n_frames - 1


def integrate_procedural_samples(eval_fn, duration_s: float, cfg: dict) -> List[dict]:
    n_frames = int(round(duration_s * FPS)) + 1
    dt = 1.0 / float(FPS)
    rf = cfg["front_r_m"]
    rr = cfg["rear_r_m"]
    fw_ang = 0.0
    rw_ang = 0.0
    rotor_ang = 0.0
    out: List[dict] = []
    for f in range(n_frames):
        t = f * dt
        s = eval_fn(t, cfg)
        if f > 0:
            fw_ang += (s["road_speed"] / rf) * dt
            rw_ang += (s["road_speed"] / rr) * dt
            rotor_ang += s["rotor_speed"] * dt
        s["fw_rad"] = fw_ang
        s["rw_rad"] = rw_ang
        s["rotor_rad"] = rotor_ang
        out.append(s)
    return out


def load_mujoco_replay_samples(replay_path: Path) -> List[dict]:
    raw = json.loads(replay_path.read_text(encoding="utf-8"))
    out: List[dict] = []
    for fr in raw["frames"]:
        # Keep yaw centered at 0 in treadmill-view mode so bike stays framed cleanly in 3D viewers,
        # while preserving exact MuJoCo Z, roll, pitch, steer, suspension, wheel spin & duct rotor spin!
        out.append(
            {
                "chassis_z": float(fr["chassis_z_m"]),
                "roll": float(fr["roll_rad"]),
                "pitch": float(fr["pitch_rad"]),
                "yaw": 0.0,
                "steer": float(fr["steer_rad"]),
                "susp_f": float(fr["susp_f_m"]),
                "susp_r": float(fr["susp_r_m"]),
                "fw_rad": float(fr["fw_rad"]),
                "rw_rad": float(fr["rw_rad"]),
                "rotor_rad": float(fr["rotor_rad"]),
            }
        )
    # Frame 0 guaranteed exact rest pose
    out[0] = {
        "chassis_z": 0.0, "roll": 0.0, "pitch": 0.0, "yaw": 0.0,
        "steer": 0.0, "susp_f": 0.0, "susp_r": 0.0, "fw_rad": 0.0, "rw_rad": 0.0, "rotor_rad": 0.0,
    }
    return out


def export_animated_glb(out_path: Path, collections: List[bpy.types.Collection]) -> Dict[str, object]:
    """Export selected collections with all 6 NLA animation clips as standard Y-up glTF 2.0 GLB."""
    bpy.ops.object.select_all(action="DESELECT")
    for col in collections:
        col.hide_viewport = False
        for obj in col.all_objects:
            obj.hide_set(False)
            obj.select_set(True)

    # Ensure all 6 NLA tracks are unmuted for export so every track exports as a named glTF clip
    for obj in bpy.data.objects:
        if obj.animation_data:
            obj.animation_data.action = None
            for tr in obj.animation_data.nla_tracks:
                tr.mute = False

    bpy.context.scene.frame_set(0)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        export_yup=True,
        export_extras=True,
        use_selection=True,
        export_cameras=False,
        export_lights=False,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_nla_strips=True,
        export_frame_step=1,
        export_force_sampling=True,
        export_optimize_animation_size=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
    )

    # Inspect exported GLB animation chunk immediately
    data = out_path.read_bytes()
    clen, _ = struct.unpack_from("<II", data, 12)
    gltf = json.loads(data[20 : 20 + clen])
    anims = []
    accessors = gltf.get("accessors", [])
    for a in gltf.get("animations", []):
        max_t = 0.0
        for samp in a.get("samplers", []):
            inp = accessors[samp["input"]]
            if "max" in inp and inp["max"]:
                max_t = max(max_t, float(inp["max"][0]))
        anims.append(
            {
                "name": a.get("name", ""),
                "channels": len(a.get("channels", [])),
                "duration_s": round(max_t, 3),
            }
        )
    return {
        "file": str(out_path.relative_to(WORKTREE_ROOT)),
        "bytes": out_path.stat().st_size,
        "sha256": sha256_file(out_path),
        "animations": anims,
    }


def process_profile(profile_id: str) -> Dict[str, object]:
    cfg = PROFILE_PARAMS[profile_id]
    blend_path: Path = cfg["blend_file"]
    print(f"\n================ ANIMATING {profile_id}: {blend_path.name} ================")
    bpy.ops.wm.open_mainfile(filepath=str(blend_path))

    recenter_duct_rotors()
    clear_existing_animations()

    objs: Dict[str, bpy.types.Object] = {}
    base_locs: Dict[str, Vector] = {}
    for name in ANIMATED_OBJECT_NAMES:
        obj = bpy.data.objects.get(name)
        if obj is None:
            raise KeyError(f"Missing expected object '{name}' in {blend_path}")
        obj.rotation_mode = "QUATERNION"
        obj.rotation_quaternion = Quaternion((1.0, 0.0, 0.0, 0.0))
        objs[name] = obj
        base_locs[name] = obj.location.copy()

    clip_specs = [
        ("01_Full_Controls_And_DualMode_Showcase", integrate_procedural_samples(compute_sample_state_showcase, 12.0, cfg)),
        ("02_Steering_Sweep", integrate_procedural_samples(compute_sample_state_steer, 4.0, cfg)),
        ("03_Suspension_Travel", integrate_procedural_samples(compute_sample_state_suspension, 4.0, cfg)),
        ("04_Road_Drive_And_Lean", integrate_procedural_samples(compute_sample_state_road_lean, 4.0, cfg)),
        ("05_Hover_Liftoff_And_Touchdown", integrate_procedural_samples(compute_sample_state_hover, 6.0, cfg)),
        ("06_MuJoCo_400Hz_Physics_DualMode", load_mujoco_replay_samples(cfg["replay_json"])),
    ]

    for clip_name, samples in clip_specs:
        build_clip_tracks(clip_name, len(samples), samples, objs, base_locs, cfg)
        print(f"  [NLA] Built '{clip_name}' ({len(samples)} frames / {(len(samples)-1)/FPS:.1f}s)")

    scene = bpy.context.scene
    scene.render.fps = FPS
    scene.frame_start = 0
    scene.frame_end = 360
    scene.frame_set(0)

    col_vis = bpy.data.collections["01_Visual_Vehicle"]
    col_rider = bpy.data.collections["02_Reference_Rider"]
    col_col = bpy.data.collections["03_Physics_Colliders"]
    col_mass = bpy.data.collections["04_Mass_Packaging_And_Sites"]

    # Export visual GLB (all 6 NLA animations)
    vis_glb_info = export_animated_glb(cfg["visual_glb"], [col_vis])
    print(f"  [GLB] {vis_glb_info['file']}: {vis_glb_info['bytes']:,} B | {len(vis_glb_info['animations'])} animations:")
    for a in vis_glb_info["animations"]:
        print(f"        - {a['name']} ({a['channels']} channels, {a['duration_s']} s)")

    glb_out = {"visual_glb": vis_glb_info}
    if cfg["physics_glb"] is not None:
        phys_glb_info = export_animated_glb(cfg["physics_glb"], [col_vis, col_rider, col_col, col_mass])
        print(f"  [GLB] {phys_glb_info['file']}: {phys_glb_info['bytes']:,} B | {len(phys_glb_info['animations'])} animations")
        glb_out["inspection_physics_glb"] = phys_glb_info

    # In the saved .blend file, mute tracks 02..06 so pressing Spacebar in Blender
    # plays '01_Full_Controls_And_DualMode_Showcase' cleanly without blending tracks!
    for name in ANIMATED_OBJECT_NAMES:
        obj = objs[name]
        if obj.animation_data:
            obj.animation_data.action = None
            for tr in obj.animation_data.nla_tracks:
                tr.mute = (tr.name != "01_Full_Controls_And_DualMode_Showcase")

    # Restore clean visibility defaults for .blend inspection and park at frame 0 (exact rest pose)
    col_rider.hide_render = True
    col_col.hide_render = True
    col_mass.hide_render = True
    scene.frame_set(0)
    bpy.ops.file.pack_all()
    bpy.ops.wm.save_as_mainfile(filepath=str(blend_path))
    # Clean any Blender .blend1 backup created by save
    backup = Path(str(blend_path) + "1")
    if backup.exists():
        backup.unlink()
    print(f"  [BLEND] Saved animated master: {blend_path.name} ({blend_path.stat().st_size:,} B)")

    return {
        "blend_bytes": blend_path.stat().st_size,
        "blend_sha256": sha256_file(blend_path),
        "glbs": glb_out,
        "animation_clips": vis_glb_info["animations"],
    }


def main() -> None:
    results = {}
    for pid in ("nv001", "drawing_r01"):
        results[pid] = process_profile(pid)

    # Update asset_build_manifest.json with refreshed SHA-256 digests and animation clips
    if MANIFEST_PATH.exists():
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        for pid, res in results.items():
            pm = manifest["profiles"][pid]
            pm["blend_master"]["bytes"] = res["blend_bytes"]
            pm["blend_master"]["sha256"] = res["blend_sha256"]
            pm["blend_master"]["animations_embedded"] = True
            pm["blend_master"]["default_timeline_action"] = "01_Full_Controls_And_DualMode_Showcase"
            pm["blend_master"]["fps"] = FPS
            pm["glbs"] = res["glbs"]
            pm["animations"] = res["animation_clips"]
        MANIFEST_PATH.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        print(f"\n[MANIFEST UPDATED] {MANIFEST_PATH}")


if __name__ == "__main__":
    main()
