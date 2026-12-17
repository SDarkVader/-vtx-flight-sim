extends SceneTree
## Compare GLB motion to independent MuJoCo matrices, without actor binding offsets.
const Actor = preload("res://flight/meridian_vehicle_view.gd")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var cases: Array = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	if cases.size() != 2:
		quit(1)
		return
	for samples: Array in cases:
		if not check_case(samples):
			quit(1)
			return
	quit(0)


func check_case(samples: Array) -> bool:
	var actor := Actor.new()
	if samples.size() != 5 or not actor.setup(samples[0].view):
		actor.free()
		return false
	root.add_child(actor)
	var initial := {}
	var max_error := 0.0
	var max_angle := 0.0
	var articulated := {}
	var base_local := {}
	for frame: Dictionary in samples:
		actor.update_from_view(frame.view, 0.0)
		if not actor.visible or not actor.pose_ready or frame.changes.size() != actor._bindings.size():
			return false
		for key: String in frame.changes:
			var part := actor.find_child(key, true, false) as Node3D
			if part == null or not part.global_transform.is_finite():
				push_error("Missing solver node " + key)
				return false
			var current := part.global_transform
			var local := actor.global_transform.affine_inverse() * current
			if not initial.has(key):
				initial[key] = current
				base_local[key] = local
			var rest: Transform3D = base_local[key]
			if not rest.basis.is_equal_approx(local.basis):
				articulated[key] = true
			var a: Transform3D = initial[key]
			var d: Array = frame.changes[key]
			var expected := Basis.IDENTITY
			var sq := 0.0
			for row in 3:
				var k := row * 4
				var err := dot_row(d, k, a.origin) + float(d[k + 3]) - current.origin[row]
				sq += err * err
				for col in 3:
					expected[col][row] = dot_row(d, k, a.basis[col])
			var q := expected.orthonormalized().get_rotation_quaternion().inverse() * current.basis.orthonormalized().get_rotation_quaternion()
			var angle := 2.0 * atan2(Vector3(q.x, q.y, q.z).length(), absf(q.w))
			if not is_finite(angle) or not is_finite(sq) or sqrt(sq) > 0.005 or angle > 0.00002:
				push_error("%s error %f m %f rad" % [key, sqrt(sq), angle])
				return false
			max_error = maxf(max_error, sqrt(sq))
			max_angle = maxf(max_angle, angle)
	print(actor.family, " bodies ", initial.size(), " max m ", max_error, " max rad ", max_angle, " relative motion ", articulated.keys())
	actor.free()
	return articulated.size() >= 2


func dot_row(d: Array, k: int, p: Vector3) -> float:
	return d[k] * p.x + d[k + 1] * p.y + d[k + 2] * p.z

