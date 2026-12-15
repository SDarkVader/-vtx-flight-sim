extends Node3D
## Original Habilis and NV-001 skins. Every moving node uses the same packet
## as the mounted camera. The public actor basis follows Road's +X forward, +Z up.

const ENU := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
const SPECS := {
	"habilis": ["hull_outer", 18, "habilis/assets/vtx_habilis/finish/js_habilis_r01_finish.glb",
		"79cbc508a6991d559a1550399d7327c3cb07b8b901faaa78d9f40b76182948e0",
		"e857c4696e955ce3544649f61e4daf19dbe73d770b09e2ca63223218b8e93f73",
		"f4c7ccc873781e54536fb28e87b45aab12fb9441"],
	"nevaldi-nv001": ["chassis", 6, "nevaldi/public/assets/nevaldi-nv001-visual.glb",
		"c9de779c7b319071bb6561f7874cebe194fd6b09914a3f9eff5e06118a783821",
		"2c69747ac9fee79fe5ce75e7fe2689d718af3900c1629cd6b8075a438d8a6742",
		"76b89aaa7ad2e091c0e5b073141e60af1467e5b3"],
}

var articulation_ready := false
var pose_ready := false
var asset_sha256 := ""
var family := ""
var _model: Node3D
var _sparks: CPUParticles3D
var _last_scrape := -1
var _bindings: Array[Dictionary] = []
var _eye := Transform3D.IDENTITY


static func valid_identity(selected: String, rig: Dictionary) -> bool:
	if not SPECS.has(selected):
		return false
	var spec: Array = SPECS[selected]
	return rig.get("root") == spec[0] and rig.get("rest") is Dictionary and rig.rest.size() == spec[1] \
		and rig.get("skin") == spec[2] and rig.get("glb_sha256") == spec[3] \
		and rig.get("model_xml_sha256") == spec[4] and rig.get("commit") == spec[5]


static func _pose(data: Variant) -> Variant:
	if not data is Array or data.size() != 2 or not data[0] is Array or data[0].size() != 3 \
			or not data[1] is Array or data[1].size() != 4:
		return null
	for axis: Array in data:
		for value: Variant in axis:
			if not (value is float or value is int) or not is_finite(value):
				return null
	var p: Array = data[0]
	var q: Array = data[1]
	var rotation := Quaternion(q[1], q[2], q[3], q[0])
	if not rotation.is_normalized():
		return null
	return Transform3D(ENU * Basis(rotation.normalized()), ENU * Vector3(p[0], p[1], p[2]))


func setup(view: Dictionary) -> bool:
	var rig: Dictionary = view.get("meridian_vehicle", {})
	family = view.get("vehicle_family", "")
	if articulation_ready or not valid_identity(family, rig):
		return false
	var base := OS.get_environment("VTX_NATIVE_BUNDLE_ROOT")
	if base.is_empty():
		base = OS.get_executable_path().get_base_dir()
	var path := base.path_join("game/vehicle_packages").path_join(rig.skin)
	if FileAccess.get_sha256(path) != rig.glb_sha256:
		return false
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return false
	_model = doc.generate_scene(state) as Node3D
	if _model == null:
		return false
	add_child(_model)
	# setup runs before the actor enters the tree. Walk local transforms only.
	for key: String in rig.rest:
		var part := _model if _model.name == key else _model.find_child(key, true, false) as Node3D
		var rest: Variant = _pose(rig.rest[key])
		if part == null or rest == null:
			return false
		var node := part
		var bind := Transform3D.IDENTITY
		var depth := 0
		while node != self:
			depth += 1
			bind = node.transform * bind
			node = node.get_parent() as Node3D
		var source: Transform3D = rest
		source.basis = source.basis * ENU.inverse()
		_bindings.append({"key":key, "part":part, "depth":depth, "offset":source.affine_inverse()*bind})
	_bindings.sort_custom(func(a,b): return a.depth < b.depth)
	asset_sha256 = rig.glb_sha256
	articulation_ready = true
	visible = false
	return true


func update_from_view(view: Dictionary, _delta: float) -> void:
	pose_ready = false
	visible = false
	var rig: Dictionary = view.get("meridian_vehicle", {})
	if not articulation_ready or family != view.get("vehicle_family") or not valid_identity(family, rig) \
			or not rig.get("body") is Dictionary:
		return
	var measured: Dictionary = {}
	for bind in _bindings:
		var current: Variant = _pose(rig.body.get(bind.key))
		if current == null:
			return
		measured[bind.key] = current
	if not measured.has(rig.root) or (family == "habilis" and not measured.has("cockpit_cradle")):
		return
	global_transform = measured[rig.root]
	for bind in _bindings:
		var pose: Transform3D = measured[bind.key]
		pose.basis = pose.basis * ENU.inverse()
		bind.part.global_transform = pose * bind.offset
	_eye = global_transform.affine_inverse() * measured.cockpit_cradle if family == "habilis" \
		else Transform3D(Basis.IDENTITY, Vector3(.3, 0., 1.18))
	pose_ready = true
	visible = true
	if family == "nevaldi-nv001":
		_update_scrape(view, rig)


func _update_scrape(view: Dictionary, rig: Dictionary) -> void:
	if not view.get("active", false) or view.get("paused", false):
		if is_instance_valid(_sparks):
			_sparks.emitting = false
			_sparks.visible = false
		_last_scrape = -1
		return
	var hit: Variant = rig.get("scrape")
	var tick := int(rig.get("ticks", -1))
	if tick == _last_scrape or not hit is Array or hit.size() != 3:
		return
	_last_scrape = tick
	var axes: Array[Vector3] = []
	for row: Variant in hit:
		if not row is Array or row.size() != 3:
			return
		for n: Variant in row:
			if not (n is float or n is int) or not is_finite(n):
				return
		axes.append(ENU * Vector3(row[0], row[1], row[2]))
	if not axes[1].is_normalized() or axes[2].length() < 3.0:
		return
	if not is_instance_valid(_sparks):
		_sparks = CPUParticles3D.new()
		_sparks.emitting = false
		_sparks.top_level = true
		_sparks.local_coords = false
		_sparks.amount = 16
		_sparks.lifetime = 0.16
		_sparks.one_shot = true
		_sparks.explosiveness = 0.93
		_sparks.spread = 23.0
		_sparks.gravity = Vector3.DOWN * 9.81
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.012, 0.042, 0.012)
		var hot := StandardMaterial3D.new()
		hot.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		hot.albedo_color = Color(2.3, 0.84, 0.18)
		mesh.material = hot
		_sparks.mesh = mesh
		_sparks.particle_flag_align_y = true
		add_child(_sparks)
	if _sparks.emitting:
		return
	_sparks.visible = true
	_sparks.global_position = axes[0] + 0.015 * axes[1]
	_sparks.direction = (axes[1] * 0.62 - axes[2].normalized()).normalized()
	_sparks.initial_velocity_min = 1.5
	_sparks.initial_velocity_max = clampf(axes[2].length() * 0.38, 2.0, 10.0)
	_sparks.restart()
	_sparks.emitting = true


func camera_tracking_point() -> Vector3:
	return global_position + global_basis.z * (.05 if family == "habilis" else .6)


func aim_cockpit(camera: Camera3D, yaw: float, pitch: float) -> bool:
	if not pose_ready:
		return false
	var eye := global_transform * _eye
	var direction := Vector3(cos(yaw) * cos(pitch), sin(yaw) * cos(pitch), sin(pitch))
	camera.global_position = eye.origin
	camera.global_basis = Basis.looking_at(eye.basis * direction, eye.basis.z)
	return true


func set_cockpit_cutaway(enabled: bool) -> void:
	if articulation_ready:
		_model.visible = not enabled
