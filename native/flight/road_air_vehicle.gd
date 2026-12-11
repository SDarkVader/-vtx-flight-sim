extends Node3D
## Native presentation of Road Recovery's piloted R6 and Harpie assets.

const WORLD_FROM_VTX := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
const R6_DISPLAY := "airframe-r6-connected-r2.glb"
const R6_DISPLAY_SHA := "0e91bb0667bcc5d756ad0478a0d7bf86525263ecd2e8289d7e64fe3773186a04"
const R6_RECORDED_DISPLAY := "airframe-r6.glb"
const R6_RECORDED_SHA := "d001ae20ba7665cbdbb8e910e4006df07bc855cbcf85c58211ff81e04ac82034"
const HARPIE_DISPLAY := "harpie-zipline-physics.glb"
const HARPIE_DISPLAY_SHA := "43760d2c3f1005493dfe916133f1a0fd86b065c35a0f90060487e0cee65bb5d0"
const HARPIE_XML_SHA := "7645f07a785e7130190a0af0abfd413a01753655299a31bc7be2ae5c89a508e4"
const HARPIE_REVISION := "8d04aa11346af4c8400b67574584490e479e4146"
const R6_BODIES := ["airframe", "cabin", "gear1", "gear2", "gear3", "gear4", "gear5", "gear6",
	"nacelle1", "nacelle2", "nacelle3", "nacelle4", "rotor1", "rotor2", "rotor3", "rotor4",
	"shaft1", "shaft2", "shaft3", "shaft4"]
const LEGACY_PANELS := ["c2429ce8-6150-4824-a737-11e0f6d01426", "34228c0c-4338-4907-8959-e7b1c4db6458",
	"0d53fec8-d68d-4af8-9def-a5347d5cf09f"]
const PILOT_SEAT_AND_STRAPS := ["963c37d8-0be2-448c-a668-82f1d7011cc3", "06308b39-7a36-4823-8f5a-7dd3ce9034f6",
	"bcf0647a-f78e-427a-879b-eca4b0df77ec", "39b901bd-b424-462a-b178-322ac4ef8bb8",
	"5851af17-b111-4c74-b3f2-fb0c67f26d9c", "95e06bfb-8006-4e4f-853f-898c3df9975d", "bd38666d-4b5d-4446-9c92-f51d6e1beeff"]

var asset_sha256 := ""
var articulation_ready := false
var pose_ready := false
var family := ""
var _model: Node3D
var _bodies: Dictionary[String, Node3D] = {}
var _shafts: Dictionary = {}
var _blades: Array[Dictionary] = []
var _hinges: Dictionary = {}
var _eye: Node3D
var _seat_meshes: Array[MeshInstance3D] = []
var _housings: Array[MeshInstance3D] = []
var _cutaway_materials: Dictionary = {}
var _cutaway_shader: Shader
var _cockpit := false
var _last_time: Variant
var _last_run: Variant
var _rotor_elapsed := 0.0


func setup(vehicle_family: String, asset_root: String) -> bool:
	if vehicle_family == "r6":
		return _setup_asset(vehicle_family, asset_root, R6_DISPLAY, R6_DISPLAY_SHA)
	if vehicle_family == "harpie":
		return _setup_asset(vehicle_family, asset_root, HARPIE_DISPLAY, HARPIE_DISPLAY_SHA)
	return false


func setup_recorded_r6(asset_root: String) -> bool:
	# The c3 replay path loads replayFrameAsset directly. Only the live
	# client maps the physical R6 source identity to the connected derivative.
	return _setup_asset("r6", asset_root, R6_RECORDED_DISPLAY, R6_RECORDED_SHA)


func _setup_asset(vehicle_family: String, asset_root: String, filename: String, expected_sha: String) -> bool:
	if _model != null or not asset_root.is_absolute_path():
		return false
	hide()
	family = vehicle_family
	var file := FileAccess.open(asset_root.path_join(filename), FileAccess.READ)
	if file == null:
		return false
	var bytes := file.get_buffer(file.get_length())
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(bytes)
	var actual := digest.finish().hex_encode()
	if actual != expected_sha:
		return false
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_buffer(bytes, asset_root, state) != OK:
		return false
	_model = document.generate_scene(state) as Node3D
	if _model == null:
		return false
	add_child(_model)
	articulation_ready = _bind_r6(filename == R6_RECORDED_DISPLAY) if family == "r6" else _bind_harpie()
	if articulation_ready:
		asset_sha256 = actual
	return articulation_ready


func _bind_r6(recorded: bool) -> bool:
	# The 20 CAD body frames are siblings. Positions from the solver are absolute ENU.
	for child in _model.get_children():
		if child is Node3D and str(child.name) in R6_BODIES:
			_bodies[str(child.name)] = child
	if _bodies.size() != R6_BODIES.size():
		return false
	for node: Node in _model.find_children("*", "Node3D", true, false):
		var extras: Dictionary = node.get_meta("extras", {})
		var key := str(node.name)
		if _bodies.has(key) and extras.has("vtx_spin_centre"):
			var center: Vector3 = _vector3(extras.vtx_spin_centre)
			if not center.is_finite():
				return false
			_shafts[key] = {"center": center, "rest": _bodies.airframe.basis.inverse() * _bodies[key].basis}
		if not node is MeshInstance3D:
			continue
		var body := str(extras.get("physical_body", ""))
		if extras.has("pitch_axis"):
			var axis := _vector3(extras.pitch_axis).normalized()
			if not axis.is_finite() or axis.is_zero_approx() or body not in ["rotor1", "rotor2", "rotor3", "rotor4"]:
				return false
			_blades.append({"node": node, "axis": axis, "fan": int(body.right(1)) - 1})
		var id: String = extras.get("blendstra_id", "")
		if id in LEGACY_PANELS:
			node.hide()
		elif id in PILOT_SEAT_AND_STRAPS:
			_seat_meshes.append(node)
		var part_name := key.replace("_", " ")
		if body.begins_with("nacelle") or part_name.contains("open annular duct") or part_name.contains("nacelle inlet lip") or part_name.contains("pitch actuator ring") or part_name.begins_with("Phase2 Duct Livery Band") or part_name.begins_with("Phase2 Duct Lip Glow"):
			_housings.append(node)
	return _shafts.size() == (0 if recorded else 4) and _blades.size() == 16


func _bind_harpie() -> bool:
	# The GLB carries glTF Y-up visuals inside the MuJoCo free body's Z-up frame.
	_model.rotation.x = PI / 2.0
	for node: Node3D in _model.find_children("*", "Node3D", true, false):
		var extras: Dictionary = node.get_meta("extras", {})
		var name_in_sim := str(extras.get("source_name", ""))
		match extras.get("source_kind"):
			"collision_geom", "site", "actuator", "sensor":
				node.hide()
			"hinge":
				var axis := (WORLD_FROM_VTX * _vector3(extras.get("source_axis"))).normalized()
				if not axis.is_finite() or axis.is_zero_approx() or _hinges.has(name_in_sim):
					return false
				_hinges[name_in_sim] = {"node": node, "axis": axis, "rest": node.quaternion}
			"visual_geom":
				if name_in_sim == "helmet_visor_vis":
					var size: Variant = extras.get("source_size_m")
					if not size is Array or size.is_empty() or not _number(size[0]):
						return false
					_eye = Node3D.new()
					_eye.name = "MeasuredVisorEye"
					node.get_parent().add_child(_eye)
					_eye.position = node.position + Vector3.RIGHT * (float(size[0]) + 0.02)
	return _hinges.size() == 19 and _eye != null


func update_from_view(view: Dictionary, delta: float) -> void:
	var truth: Variant = view.get("rendering_truth")
	pose_ready = false
	if articulation_ready and truth is Dictionary:
		var provenance: Variant = truth.get("provenance")
		if provenance is Dictionary:
			if family == "r6" and provenance.get("airframe_variant") in ["r6", "r6-argon-20261103"] and provenance.get("render_asset") == "/assets/airframe-r6.glb":
				pose_ready = _pose_r6(truth, view, delta)
			elif family == "harpie" and truth.get("variant") == "harpie-zipline-concept" and provenance.get("variant") == truth.variant and provenance.get("render_asset") == "/assets/" + HARPIE_DISPLAY and provenance.get("render_asset_sha256") == asset_sha256 and provenance.get("model_xml_sha256") == HARPIE_XML_SHA and provenance.get("revision") == HARPIE_REVISION:
				pose_ready = _pose_harpie(truth)
	visible = pose_ready


func _pose_r6(truth: Dictionary, view: Dictionary, delta: float) -> bool:
	var poses: Variant = truth.get("body_poses")
	var pitch: Variant = truth.get("pitch_deg")
	if not poses is Dictionary or not _numbers(pitch, 4):
		return false
	var measured: Dictionary[String, Transform3D] = {}
	for body: String in R6_BODIES:
		var pose: Variant = _pose(poses.get(body))
		if pose == null:
			return false
		measured[body] = pose
	var airframe: Transform3D = measured.airframe
	transform = Transform3D(WORLD_FROM_VTX, Vector3.ZERO) * airframe
	var relative := airframe.affine_inverse()
	if _last_time != truth.get("t_s") or _last_run != view.get("run_id"):
		_rotor_elapsed = 0.0
		_last_time = truth.get("t_s")
		_last_run = view.get("run_id")
	else:
		_rotor_elapsed = minf(0.12, _rotor_elapsed + maxf(delta, 0.0))
	var speed: Variant = truth.get("rotor_spin_rad_s")
	var rotating: bool = view.get("active", false) and not view.get("paused", false) and _numbers(speed, 4)
	for body: String in R6_BODIES:
		var sample: Transform3D = measured[body]
		if _shafts.has(body):
			var shaft: Dictionary = _shafts[body]
			sample.origin += airframe.basis * (shaft.rest * shaft.center) - sample.basis * shaft.center
		if rotating and body.begins_with("rotor"):
			var angle := float(speed[int(body.right(1)) - 1]) * _rotor_elapsed * float(view.get("time_scale", 1.0))
			sample.basis = sample.basis * Basis(Vector3.BACK, fmod(angle, TAU))
		_bodies[body].transform = relative * sample
	for blade in _blades:
		var node: Node3D = blade.node
		node.quaternion = Quaternion(blade.axis, deg_to_rad(float(pitch[blade.fan])))
	return true


func _pose_harpie(truth: Dictionary) -> bool:
	var pose: Variant = _pose({"position": truth.get("position_enu_m"), "quaternion_wxyz": truth.get("quaternion_wxyz")})
	var angles: Variant = truth.get("joint_rad")
	if pose == null or not angles is Dictionary:
		return false
	for hinge: String in _hinges:
		if not _number(angles.get(hinge)):
			return false
	transform = Transform3D(WORLD_FROM_VTX, Vector3.ZERO) * pose
	for hinge: String in _hinges:
		var joint: Dictionary = _hinges[hinge]
		var node: Node3D = joint.node
		node.quaternion = joint.rest * Quaternion(joint.axis, angles[hinge])
	return true


func aim_cockpit(camera: Camera3D, yaw: float, pitch: float) -> bool:
	if not pose_ready:
		return false
	var direction: Vector3
	var up: Vector3
	if family == "harpie":
		camera.global_position = _eye.global_position
		direction = _eye.global_basis * Vector3(cos(yaw) * cos(pitch), sin(pitch), -sin(yaw) * cos(pitch))
		up = _eye.global_basis.y
	else:
		var cabin: Transform3D = _bodies.cabin.global_transform
		camera.global_position = cabin * Vector3(-0.30, 0.02, 0.25)
		direction = cabin.basis * Vector3(sin(yaw) * cos(pitch), -cos(yaw) * cos(pitch), sin(pitch))
		up = cabin.basis.z
	camera.look_at(camera.global_position + direction, up)
	return true


func camera_tracking_point() -> Vector3:
	return global_position if family == "harpie" else global_position + Vector3.UP * 1.5


func set_cockpit_cutaway(enabled: bool) -> void:
	if _cockpit == enabled or not articulation_ready:
		return
	_cockpit = enabled
	if family == "harpie":
		_model.visible = not enabled
		return
	for mesh in _seat_meshes:
		mesh.visible = not enabled
	for housing in _housings:
		for index in housing.mesh.get_surface_count():
			var replacement: Material = null
			if enabled:
				replacement = _cutaway(housing.mesh.surface_get_material(index) as BaseMaterial3D)
			housing.set_surface_override_material(index, replacement)


func _cutaway(source: BaseMaterial3D) -> Material:
	if source == null:
		return null
	if _cutaway_materials.has(source):
		return _cutaway_materials[source]
	if _cutaway_shader == null:
		_cutaway_shader = Shader.new()
		_cutaway_shader.code = """
shader_type spatial;
render_mode cull_disabled;
uniform vec4 paint : source_color;
uniform float metal;
uniform float rough;
uniform vec4 glow : source_color;
void fragment() {
	ALBEDO = paint.rgb;
	METALLIC = metal;
	ROUGHNESS = rough;
	EMISSION = glow.rgb;
	float sight = smoothstep(0.72, 0.93, VIEW.z);
	float nearby = 1.0 - smoothstep(4.5, 5.0, length(VERTEX));
	ALPHA = paint.a * mix(1.0, 0.055, sight * nearby);
}
"""
	var material := ShaderMaterial.new()
	material.shader = _cutaway_shader
	material.set_shader_parameter("paint", source.albedo_color)
	material.set_shader_parameter("metal", source.metallic)
	material.set_shader_parameter("rough", source.roughness)
	material.set_shader_parameter("glow", source.emission * source.emission_energy_multiplier if source.emission_enabled else Color.BLACK)
	_cutaway_materials[source] = material
	return material


static func _number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func _numbers(value: Variant, count: int) -> bool:
	if not value is Array or value.size() != count:
		return false
	for component: Variant in value:
		if not _number(component):
			return false
	return true


static func _vector3(value: Variant) -> Vector3:
	return Vector3(value[0], value[1], value[2]) if _numbers(value, 3) else Vector3.INF


static func _pose(value: Variant) -> Variant:
	if not value is Dictionary or not _numbers(value.get("quaternion_wxyz"), 4):
		return null
	var position_m := _vector3(value.get("position"))
	var q: Array = value.quaternion_wxyz
	var rotation_m := Quaternion(q[1], q[2], q[3], q[0])
	if not position_m.is_finite() or rotation_m.length_squared() < 0.000001:
		return null
	return Transform3D(Basis(rotation_m.normalized()), position_m)
