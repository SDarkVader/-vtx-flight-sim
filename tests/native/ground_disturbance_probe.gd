extends SceneTree
## No simulator or graphics window. Exercise typed solver payloads against
## a flat test surface and inspect the actual instanced batch.

const Dust := preload("res://world/ground_disturbance.gd")
const WORLD := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
var actor := Node3D.new()
var dust := Dust.new()
var failures := 0
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _ground(_p: Vector3) -> float:
	return 0.0


func _soil(_p: Vector3) -> bool:
	return true


func _exercise(view: Dictionary, mask := _soil, surface := _ground, frames := 15) -> int:
	dust.clear()
	for i in frames:
		dust.update(view, actor, 1.0 / 60.0, mask, surface)
	return dust._dust.visible_instance_count


func _run() -> void:
	root.add_child(actor)
	root.add_child(dust)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	actor.transform = Transform3D(WORLD, Vector3(12, 0, -5))
	var view := {
		"active": true, "paused": false, "time_scale": 1.0, "run_id": "ground-probe",
		"rendering_truth": {
			"t_s": 30.1,
			"body_poses": {"airframe": {"position":[20, 5, 0], "quaternion_wxyz":[1,0,0,0]}},
			"phantom": {"wheel_rad_s":[93.39, -92.83, 92.70, -92.68],
				"wheel_collision_geometry":{"FR":{"radius_m":0.55}}},
			"contact":{"samples":[{"vehicle_geom":"tyre_FR", "other_geom":"terrain",
				"normal_force_n":3893.378, "position_world_m":[21.54,3.77,0.00075]}]}
		}
	}
	var truth: Dictionary = view.rendering_truth
	var sample: Dictionary = truth.contact.samples[0]
	var initial := view.duplicate(true)
	var pose := actor.transform
	_check(_exercise(view) > 0, "Loaded rolling tyre over soil")
	_check(view == initial and actor.transform == pose, "Never mutate measurements or actor")
	var impact := Vector3(13.54, 0, -3.77)
	_check(dust._motes[0].start.distance_to(impact) < 0.001, "Correct delay and ENU mapping")
	var same := sample.duplicate()
	truth.contact.samples.append(same)
	_check(_exercise(view) > 0 and dust._sources.size() == 1, "Single source per patch")
	truth.contact.samples.pop_back()
	var paving := func(_p: Vector3) -> bool: return false
	var shoreline := func(p: Vector3) -> bool: return p.distance_to(impact) < 0.01
	var void_surface := func(_p: Vector3) -> float: return NAN
	_check(_exercise(view, paving) == 0, "Terrain collision under pavement")
	_check(_exercise(view, shoreline) == 0, "Reject particles travelling beyond a soil edge")
	_check(_exercise(view, _soil, void_surface) == 0, "Missing terrain elevation")
	for field in ["normal_force_n", "vehicle_geom", "other_geom", "position_world_m"]:
		var saved: Variant = sample[field]
		sample[field] = {"normal_force_n":0, "vehicle_geom":"car", "other_geom":"water",
			"position_world_m":[20,5,NAN]}[field]
		_check(_exercise(view) == 0, "Contact filter " + field)
		sample[field] = saved
	var speeds: Array = truth.phantom.wheel_rad_s
	for speed in [0, null, INF, "fast"]:
		speeds[1] = speed
		_check(_exercise(view) == 0, "Stationary/invalid wheel")
	speeds[1] = -94.0
	truth.contact.samples.clear()
	_check(_exercise(view) == 0, "Free-spinning wheel in the air")
	for i in 4:
		var tag: String = Dust.PODS[i]
		var side := 1.0 if tag.ends_with("L") else -1.0
		var pod := {"position":[20.0+i, 5.0+side, 1.5],
			"quaternion_wxyz":[sqrt(0.5), sqrt(0.5)*side, 0, 0]}
		truth.body_poses["pod_" + tag] = pod
		var motor := {"pod":tag, "thrust_n":3700, "v_induced":38.0, "cmd_n":5500}
		truth.propulsors = [motor]
		_check(_exercise(view) > 0, "Vertical wash " + tag)
		_check(dust._motes[0].start.distance_to(Vector3(12+i, 0, -5-side)) < 0.001, "Fan location " + tag)
		_check(_exercise(view, paving) == 0, "Mask rotor " + tag)
		motor.thrust_n = 0
		_check(_exercise(view) == 0, "Command cannot substitute for fan load " + tag)
		motor.thrust_n = 4200
		pod.position[2] = 11.0
		_check(_exercise(view) == 0, "Distant fan " + tag)
		pod.position[2] = 1.5
		pod.quaternion_wxyz = [1,0,0,0]
		_check(_exercise(view) == 0, "Horizontal fan " + tag)
	truth.erase("propulsors")
	truth.rotors = []
	for i in 4:
		truth.body_poses["rotor%d" % (i+1)] = {"position":[20+i, 5, 3], "quaternion_wxyz":[1,0,0,0]}
		truth.rotors.append({"thrust_n":3600.0,"induced_mps":14.0})
	_check(_exercise(view) > 0 and dust._sources.size() == 4, "Four measured R6 rotors")
	for i in 180:
		if i % 6 == 0:
			truth.t_s += 0.1
		dust.update(view, actor, 1.0/60.0, _soil, _ground)
	_check(dust._dust.visible_instance_count > 0 and dust._motes.size() <= Dust.LIMIT, "Bounded live batch")
	for i in 60:
		dust.update(view, actor, 1.0/60.0, _soil, _ground)
	_check(dust._dust.visible_instance_count == 0 and dust._motes.is_empty(), "Stale telemetry stays clear")
	truth.t_s += 0.1
	for i in 10:
		dust.update(view, actor, 1.0/60.0, _soil, _ground)
	_check(dust._dust.visible_instance_count > 0, "Recovery on fresh data")
	for key in ["active", "paused", "run_id", "time_scale"]:
		_exercise(view)
		var old: Variant = view[key]
		view[key] = {"active":false, "paused":true, "run_id":"new", "time_scale":0.0}[key]
		dust.update(view, actor, 0.01, _soil, _ground)
		_check(dust._dust.visible_instance_count == 0, "Reset " + key)
		view[key] = old
	_exercise(view)
	actor.position.x += 800.0
	dust.update(view, actor, 0.01, _soil, _ground)
	_check(dust._dust.visible_instance_count == 0, "Teleport reset")
	_check(_exercise({"active":true, "rendering_truth":{"t_s":2.0}}) == 0, "Legacy safe")
	_check(root.get_camera_3d() == camera, "Camera remains untouched")
	print("Ground disturbance checks: %d, failures: %d" % [checks, failures])
	quit(1 if failures > 0 else 0)
