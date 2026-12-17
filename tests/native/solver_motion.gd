extends SceneTree
## Compare GLB motion to independent MuJoCo matrices, without actor binding offsets.
const Actor = preload("res://flight/meridian_vehicle_view.gd")


const JOINT_METRES := 0.00035
const JOINT_RADIANS := 0.00002


func parent_pose(part: Node3D, parent: Node3D) -> Transform3D:
	var p := parent.global_transform
	var c := part.global_transform
	var inv := p.basis.inverse()
	return Transform3D(inv * c.basis, inv * (c.origin - p.origin))


func rotation_error(a: Basis, b: Basis) -> float:
	var q := a.orthonormalized().get_rotation_quaternion().inverse() \
		* b.orthonormalized().get_rotation_quaternion()
	return 2.0 * atan2(Vector3(q.x, q.y, q.z).length(), absf(q.w))


func check_joint(actor: Node3D, part: Node3D, key: String, spec: Dictionary,
		rests: Dictionary, excited: Dictionary) -> bool:
	var parent := actor.find_child(spec.parent, true, false) as Node3D
	if parent == null:
		return false
	var pose := parent_pose(part, parent)
	if not pose.is_finite():
		return false
	if not rests.has(key):
		rests[key] = [pose, parent.global_transform.basis.orthonormalized()]
	var rest: Transform3D = rests[key][0]
	var to_world: Basis = rests[key][1]
	var actual_r := to_world * (pose.basis.orthonormalized() \
		* rest.basis.orthonormalized().transposed()) * to_world.transposed()
	var actual_p := to_world * (pose.origin - rest.origin)

	var r: Array = spec.rotation
	var expected_r := Basis(Vector3(r[0], r[3], r[6]),
		Vector3(r[1], r[4], r[7]), Vector3(r[2], r[5], r[8]))
	var d: Array = spec.displacement
	var expected_p := Vector3(d[0], d[1], d[2])
	var angle := rotation_error(expected_r, actual_r)
	var metres := actual_p.distance_to(expected_p)
	if not is_finite(angle) or not is_finite(metres):
		return false

	match spec.kind:
		"hinge":
			if angle > JOINT_RADIANS:
				return false
			if rotation_error(Basis.IDENTITY, expected_r) > 2.0 * JOINT_RADIANS:
				excited[spec.name] = true
		"slide":
			if metres > JOINT_METRES:
				return false
			if expected_p.length() > 2.0 * JOINT_METRES:
				excited[spec.name] = true
		_:
			return false
	return true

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
	var rests := {}
	var excited := {}
	var rejected := {}
	var required: Dictionary = samples[0].relative
	if required.size() != (19 if actor.family == "habilis" else 5):
		return false
	for frame: Dictionary in samples:
		actor.update_from_view(frame.view, 0.0)
		if not actor.visible or not actor.pose_ready or frame.changes.size() != actor._bindings.size():
			return false
		for name: String in required:
			if not frame.relative.has(name):
				return false
			var spec: Dictionary = frame.relative[name]
			var node := actor.find_child(spec.body, true, false) as Node3D
			if node == null or spec.name != name or spec.body != required[name].body \
					or spec.kind != required[name].kind or spec.parent != required[name].parent \
					or not check_joint(actor, node, spec.body, spec, rests, excited):
				push_error("Joint mismatch " + name)
				return false
			# Negative control on a detached pose copy. Keep the parent's motion
			# and, for compound wings, the other degree of freedom intact.
			if excited.has(name) and not rejected.has(name):
				var parent := actor.find_child(spec.parent, true, false) as Node3D
				var rest: Transform3D = rests[spec.body][0]
				var frozen := Node3D.new()
				root.add_child(frozen)
				var pose := parent_pose(node, parent)
				if spec.kind == "slide":
					pose.origin = rest.origin
				else:
					pose.basis = rest.basis
				frozen.global_transform = parent.global_transform * pose
				var accepted := check_joint(actor, frozen, spec.body, spec, rests, {})
				frozen.free()
				if not accepted:
					rejected[name] = true
		for key: String in frame.changes:
			var part := actor.find_child(key, true, false) as Node3D
			if part == null or not part.global_transform.is_finite():
				push_error("Missing solver node " + key)
				return false
			var current := part.global_transform
			if not initial.has(key):
				initial[key] = current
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
	print(actor.family, " bodies ", initial.size(), " max m ", max_error, " max rad ", max_angle, " measured ", excited.size(), " frozen rejected ", rejected.keys())
	actor.free()
	for name: String in required:
		if not excited.has(name):
			push_error("No independent motion " + name)
		elif not rejected.has(name):
			push_error("Frozen control undetected " + name)
	return excited.size() == required.size() and rejected.size() == required.size()


func dot_row(d: Array, k: int, p: Vector3) -> float:
	return d[k] * p.x + d[k + 1] * p.y + d[k + 2] * p.z
