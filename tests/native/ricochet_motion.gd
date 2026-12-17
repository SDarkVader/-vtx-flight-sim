extends SceneTree
## Run headless with --script <this file> -- <ricochet_motion.py output>.

const Actor := preload("res://flight/road_ricochet_view.gd")
const PARTS := ["sponson_port", "sponson_stbd", "fan_rotor_port", "fan_rotor_stbd",
	"aileron_port", "aileron_stbd", "elevator", "rudder", "reverse_bucket_port",
	"reverse_bucket_stbd", "ski_port", "ski_stbd", "ski_aft"]


func _initialize() -> void:
	call_deferred("_run")


func _matches(actual: Transform3D, expected: Array) -> bool:
	if not actual.is_finite():
		return false
	for row in 3:
		if absf(actual.origin[row] - expected[row * 4 + 3]) > 0.001:
			return false
		for col in 3:
			if absf(actual.basis[col][row] - expected[row * 4 + col]) > 0.00001:
				return false
	return true


func _check(actor: Actor, hull: Dictionary) -> bool:
	var samples: Array = hull.samples
	if samples.size() != 5 or not actor.setup(samples[0].boat, hull.boat_model):
		return false
	var moved := {}
	for sample: Dictionary in samples:
		actor.update_from_view({"boat": sample.boat}, 0.0)
		if not actor.visible or not actor.pose_ready:
			return false
		for part: String in PARTS:
			var node: Node3D = actor._bodies.get(part)
			if node == null or not _matches(node.transform, sample.relative[part]):
				printerr("Pose mismatch ", part)
				return false
			var shown := false
			for child in node.get_children():
				if child is MeshInstance3D and child.mesh != null and child.is_visible_in_tree():
					shown = true
			if not shown:
				printerr("Missing mesh ", part)
				return false
			if not _matches(node.transform, samples[0].relative[part]):
				moved[part] = true
	# A frozen rudder on a moving hull must fail even if the hull itself is correct.
	var stale: Dictionary = samples[-1].boat.duplicate(true)
	stale.body_poses.rudder.quaternion_wxyz = stale.body_poses.airframe.quaternion_wxyz
	actor.update_from_view({"boat": stale}, 0.0)
	return moved.size() == PARTS.size() and actor.pose_ready and not _matches(
		actor._bodies.rudder.transform, samples[-1].relative.rudder)


func _run() -> void:
	var cases: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	for key in ["ricochet-airport", "ricochet-marina"]:
		var actor := Actor.new()
		root.add_child(actor)
		var passed := cases.has(key) and _check(actor, cases[key])
		actor.free()
		print(key, " pose parity and frozen rudder detection ", passed)
		if not passed:
			quit(1)
			return
	quit(0)
