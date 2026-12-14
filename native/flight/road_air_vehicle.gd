extends Node3D
## Native presentation of Road Recovery's piloted R6 and Harpie assets.

const WORLD_FROM_VTX := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
const R6_DISPLAY := "airframe-r6-connected-r2.glb"
const R6_DISPLAY_SHA := "0e91bb0667bcc5d756ad0478a0d7bf86525263ecd2e8289d7e64fe3773186a04"
const R6_RECORDED_DISPLAY := "airframe-r6.glb"
const R6_RECORDED_SHA := "d001ae20ba7665cbdbb8e910e4006df07bc855cbcf85c58211ff81e04ac82034"
const HARPIE_DISPLAY := "harpie-3d08e6f4.glb"
const HARPIE_DISPLAY_SHA := "918dd1cd4749ad04f110c8f2a6bdc6b929a29ca4799881759eb28bf924166917"
const HARPIE_XML_SHA := "7645f07a785e7130190a0af0abfd413a01753655299a31bc7be2ae5c89a508e4"
# Trailing edge of the 3.6 m span wing in the pinned ZIPLine study.
# spec_builder.py rotates each hinge about X before applying its angle.
const HARPIE_TRAILING_SWEEP := 0.3076620480219151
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
const HarpieExhaust := preload("res://flight/harpie_exhaust.gd")
const HARPIE_ENGINE_N := 800.0
var _hinges: Dictionary = {}
var _exhaust: Array[HarpieExhaust] = []
var _motion := PackedFloat32Array()
var _eye: Node3D
var _seat_meshes: Array[MeshInstance3D] = []
var _housing_finish: Dictionary = {}
var _housings: Array[MeshInstance3D] = []
var _cutaway_materials: Dictionary = {}
var _cutaway_shader: Shader
var _cockpit := false
var _last_time: Variant
var _last_run: Variant
var _rotor_elapsed := 0.0
var _rotor_offset_s := 0.0
var _rotor_active := false
const R6_EXPOSURE_SAMPLES := 32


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


# Render-only counterpart of public/vtx-env/aircraft-look.js. The connected
# export keeps the duct vertices in CAD space and the bands in local XY.
func _argon_finish() -> Dictionary:
	var shell := ShaderMaterial.new()
	shell.shader = Shader.new()
	shell.shader.code = """
shader_type spatial;
uniform vec3 center;
varying float outer;
void vertex() {
	outer = smoothstep(-0.06, 0.14, dot(NORMAL.xy, VERTEX.xy - center.xy));
}
void fragment() {
	ALBEDO = mix(vec3(0.0037,0.0052,0.0065), vec3(0.871,0.905,0.922), outer);
	METALLIC = 0.08;
	ROUGHNESS = 0.22;
	CLEARCOAT = outer;
	CLEARCOAT_ROUGHNESS = 0.04;
}
"""
	var taxi := ShaderMaterial.new()
	taxi.shader = Shader.new()
	taxi.shader.code = """
shader_type spatial;
varying vec3 local;
void vertex() { local = VERTEX; }
void fragment() {
	// Two rows of 128 checks around the torus, filtered at distance.
	float phase = atan(local.y, local.x) * 64.0;
	float width = length(fwidth(local.xy)) * 53.3;
	float row = smoothstep(-0.002,0.002,local.z);
	float ink = smoothstep(-max(width,0.03),max(width,0.03),sin(phase));
	float yellow = mix(mix(ink,1.0-ink,row),0.5,smoothstep(1.0,3.14,width));
	ALBEDO = mix(vec3(0.005,0.006,0.007),vec3(0.913,0.479,0.0),yellow);
	ROUGHNESS = 0.5;
	METALLIC = 0.1;
}
"""
	var rim := StandardMaterial3D.new()
	rim.albedo_color = Color("#f0f4f6")
	rim.emission_enabled = true
	rim.emission = Color("#d8f7ff")
	rim.emission_energy_multiplier = 2.1
	var blade := StandardMaterial3D.new()
	blade.albedo_color = Color("#202428")
	blade.metallic = 0.55
	blade.roughness = 0.32
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color("#16324db0")
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.06
	glass.clearcoat_enabled = true
	var shoe := StandardMaterial3D.new()
	shoe.albedo_color = Color("#163047")
	shoe.emission_enabled = true
	shoe.emission = Color("#238196")
	return {"shell": shell, "taxi": taxi, "rim": rim, "blade": blade, "glass": glass, "shoe": shoe}


func _dress_duct(part: MeshInstance3D, label: String, finish: Dictionary) -> void:
	if label.contains("open annular duct"):
		var shell: ShaderMaterial = finish.shell.duplicate()
		shell.set_shader_parameter("center", part.get_aabb().get_center())
		part.material_override = shell
	elif label.begins_with("Phase2 Duct Livery Band"):
		part.position.z -= 0.335
		part.material_override = finish.taxi
	elif label.begins_with("Phase2 Duct Lip Glow"):
		part.position = Vector3(0, 0, 0.495)
		part.material_override = finish.rim
		var lower := MeshInstance3D.new()
		lower.name = "LowerLip"
		lower.mesh = part.mesh
		lower.material_override = finish.rim
		lower.position.z = 0.115
		part.get_parent().add_child(lower)
		_housings.append(lower)


func _bind_r6(recorded: bool) -> bool:
	# The 20 CAD body frames are siblings. Positions from the solver are absolute ENU.
	for child in _model.get_children():
		if child is Node3D and str(child.name) in R6_BODIES:
			_bodies[str(child.name)] = child
	if _bodies.size() != R6_BODIES.size():
		return false
	var finish := {} if recorded else _argon_finish()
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
		if not recorded:
			var source: Material = node.mesh.surface_get_material(0)
			if extras.has("pitch_axis"):
				node.material_override = finish.blade
			elif source and source.resource_name == "Laminated glazing nominal":
				node.material_override = finish.glass
			elif source and source.resource_name.ends_with("landing ground shoe pad"):
				node.material_override = finish.shoe
		if extras.has("pitch_axis"):
			var axis := _vector3(extras.pitch_axis).normalized()
			if not axis.is_finite() or axis.is_zero_approx() or body not in ["rotor1", "rotor2", "rotor3", "rotor4"]:
				return false
			if node.get_parent() != _bodies[body]:
				return false
			_blades.append({"node": node, "axis": axis, "fan": int(body.right(1)) - 1,
				"rest": node.transform, "exposure": _blade_exposure(node)})
		var id: String = extras.get("blendstra_id", "")
		if id in LEGACY_PANELS:
			node.hide()
		elif id in PILOT_SEAT_AND_STRAPS:
			_seat_meshes.append(node)
		var part_name := key.replace("_", " ")
		if body.begins_with("nacelle") or part_name.contains("open annular duct") or part_name.contains("nacelle inlet lip") or part_name.contains("pitch actuator ring") or part_name.begins_with("Phase2 Duct Livery Band") or part_name.begins_with("Phase2 Duct Lip Glow"):
			_housings.append(node)
			if not recorded:
				_dress_duct(node, part_name, finish)
	return _shafts.size() == (0 if recorded else 4) and _blades.size() == 16


func _blade_exposure(node: MeshInstance3D) -> MultiMeshInstance3D:
	# At 1200 RPM four blades cross each azimuth 80 times a second. Sample
	# the actual blade mesh through a short exposure to suppress strobing.
	var original := node.get_active_material(0) as BaseMaterial3D
	if original == null:
		return null
	var material := original.duplicate() as BaseMaterial3D
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.vertex_color_use_as_albedo = true
	var instances := MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_colors = true
	instances.mesh = node.mesh
	instances.instance_count = R6_EXPOSURE_SAMPLES
	for i in R6_EXPOSURE_SAMPLES:
		var age := float(i) / (R6_EXPOSURE_SAMPLES-1)
		instances.set_instance_color(i, Color(1, 1, 1, lerpf(1.7, 0.3, age) / R6_EXPOSURE_SAMPLES))
	var exposure := MultiMeshInstance3D.new()
	exposure.name = "MeasuredBladeExposure"
	exposure.multimesh = instances
	exposure.material_override = material
	exposure.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	exposure.hide()
	node.get_parent().add_child(exposure)
	return exposure


func _bind_harpie() -> bool:
	# Blendstra 3d08e6f4 has Y-up body nodes, including the authored elevon
	# cant and the dorsal nozzle toe. Compose local axes in MJCF joint order.
	_model.rotation.x = PI / 2.0
	var root_body := _model.find_child("harpie_vaderland", true, false) as Node3D
	if root_body == null:
		return false
	var joints := {"head_neck": [["neck_pitch", Vector3.BACK]]}
	for side: String in ["l", "r"]:
		joints["thigh_" + side] = [["hip_pitch_" + side, Vector3.FORWARD]]
		joints["shank_" + side] = [["knee_pitch_" + side, Vector3.FORWARD]]
		joints["foot_" + side] = [["ankle_pitch_" + side, Vector3.FORWARD]]
		joints["upper_arm_" + side] = [["shoulder_pitch_" + side, Vector3.FORWARD],
			["shoulder_abduct_" + side, Vector3.RIGHT if side == "l" else Vector3.LEFT]]
		joints["forearm_" + side] = [["elbow_flex_" + side, Vector3.FORWARD]]
	for side: String in ["left", "right"]:
		joints["nozzle_dorsal_" + side] = [["tvc_pitch_dorsal_" + side, Vector3.BACK],
			["tvc_yaw_dorsal_" + side, Vector3.LEFT]]
		joints["elevon_" + side] = [["elevon_" + side + "_hinge", Vector3.BACK]]
	for body: String in joints:
		var part := root_body.find_child(body, true, false) as Node3D
		if part == null:
			return false
		for pair: Array in joints[body]:
			var axis: Vector3 = pair[1]
			if body in ["elevon_left", "elevon_right"]:
				# Retain the Blendstra rest shape. Transform the physical
				# parent-frame axis into the mesh's own neutral coordinates.
				var sweep := -HARPIE_TRAILING_SWEEP if body == "elevon_left" else HARPIE_TRAILING_SWEEP
				axis = (part.quaternion.inverse() * axis.rotated(Vector3.RIGHT, sweep)).normalized()
			_hinges[pair[0]] = {"node": part, "axis": axis, "rest": part.quaternion,
				"first": pair[0] == joints[body][0][0]}
	var visor := root_body.find_child("helmet_visor_vis", true, false) as MeshInstance3D
	if visor == null or visor.get_parent() != _hinges.neck_pitch.node:
		return false
	# Vertex positions in this GLB include the original authoring offset.
	var bounds := visor.transform * visor.get_aabb()
	_eye = Node3D.new()
	_eye.name = "MeasuredVisorEye"
	visor.get_parent().add_child(_eye)
	_eye.position = bounds.get_center()
	_eye.position.x = bounds.end.x + 0.02
	_bind_harpie_supports(root_body)
	for side: String in ["left", "right"]:
		var plume := HarpieExhaust.new()
		_hinges["tvc_pitch_dorsal_" + side].node.add_child(plume)
		plume.setup(1.87 * _exhaust.size())
		_exhaust.append(plume)
	return _hinges.size() == 19


func _bind_harpie_supports(torso: Node3D) -> void:
	# The pinned GLB has boots and shanks. The study's additional rigid
	# group-2 visuals live on the torso, never on the moving ankles.
	# spec_builder.py exo_*_vis, in glTF coordinates (x, z, -y).
	var materials := {}
	for part: MeshInstance3D in torso.find_children("*", "MeshInstance3D", true, false):
		for surface in part.mesh.get_surface_count():
			var material := part.mesh.surface_get_material(surface)
			if material:
				materials[material.resource_name] = material
	var carbon := materials.get("mat_carbon_armor") as Material
	var titanium := materials.get("mat_titanium_metal") as Material
	if not carbon or not titanium:
		push_error("Pinned Harpie support materials missing")
		return
	var rail := BoxMesh.new()
	rail.size = Vector3(0.48, 0.048, 0.052)
	rail.material = carbon
	var boom := CapsuleMesh.new()
	boom.radius = 0.018
	boom.height = Vector2(0.872, 0.125).length() + 2.0 * boom.radius
	boom.material = titanium
	for side: String in ["left", "right"]:
		var lateral := -1.0 if side == "left" else 1.0
		var foot := MeshInstance3D.new()
		foot.name = "exo_skid_rail_" + side + "_vis"
		foot.mesh = rail
		foot.position = Vector3(-0.04, 0.024, lateral * 0.345)
		torso.add_child(foot)
		var top := Vector3(-0.16, 0.92, lateral * 0.22)
		var bottom := Vector3(-0.16, 0.048, lateral * 0.345)
		var strut := MeshInstance3D.new()
		strut.name = "exo_leg_boom_" + side + "_vis"
		strut.mesh = boom
		strut.position = (top + bottom) * 0.5
		strut.quaternion = Quaternion(Vector3.UP, (top - bottom).normalized())
		torso.add_child(strut)


func update_from_view(view: Dictionary, delta: float) -> void:
	var truth: Variant = view.get("rendering_truth")
	pose_ready = false
	if articulation_ready and truth is Dictionary:
		var provenance: Variant = truth.get("provenance")
		if provenance is Dictionary:
			if family == "r6" and provenance.get("airframe_variant") in ["r6", "r6-argon-20261103"] and provenance.get("render_asset") == "/assets/airframe-r6.glb":
				pose_ready = _pose_r6(truth, view, delta)
			elif family == "harpie" and truth.get("variant") == "harpie-zipline-concept" and provenance.get("variant") == truth.variant and provenance.get("render_asset") == "/assets/" + HARPIE_DISPLAY and provenance.get("render_asset_sha256") == asset_sha256 and provenance.get("model_xml_sha256") == HARPIE_XML_SHA and provenance.get("revision") == HARPIE_REVISION:
				pose_ready = _pose_harpie(truth, view)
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
	var speed: Variant = truth.get("rotor_spin_rad_s")
	var scale_value: Variant = view.get("time_scale", 1.0)
	var rate := maxf(float(scale_value), 0.) if _number(scale_value) else 0.
	var rotating: bool = view.get("active", false) and not view.get("paused", false) \
			and rate > 0. and _numbers(speed, 4) and _number(truth.get("t_s"))
	_sync_rotor_clock(truth.get("t_s"), view.get("run_id"), delta, rate, rotating)
	for body: String in R6_BODIES:
		var sample: Transform3D = measured[body]
		if _shafts.has(body):
			var shaft: Dictionary = _shafts[body]
			sample.origin += airframe.basis * (shaft.rest * shaft.center) - sample.basis * shaft.center
		if rotating and body.begins_with("rotor"):
			var angle := float(speed[int(body.right(1)) - 1]) * _rotor_offset_s
			sample.basis = sample.basis * Basis(Vector3.BACK, fmod(angle, TAU))
		_bodies[body].transform = relative * sample
	for blade in _blades:
		# In the connected GLB the CAD coordinates are offset by the mesh's
		# translation. Pitch the entire rest transform about the rotor origin.
		# The recorded asset uses the same pivot with zero mesh translation.
		var node: MeshInstance3D = blade.node
		node.transform = Transform3D(Basis(blade.axis, deg_to_rad(float(pitch[blade.fan]))), Vector3.ZERO) * blade.rest
		var exposure: MultiMeshInstance3D = blade.exposure
		if exposure == null:
			continue
		var arc := clampf(float(speed[blade.fan]) * rate * 0.010, -PI/2., PI/2.) if rotating and _rotor_elapsed < 0.12 else 0.
		exposure.visible = absf(arc) > 0.18
		node.visible = not exposure.visible
		if exposure.visible:
			for i in R6_EXPOSURE_SAMPLES:
				var angle := -arc * float(i) / (R6_EXPOSURE_SAMPLES-1)
				exposure.multimesh.set_instance_transform(i, node.transform.rotated(Vector3.BACK, angle))
	return true


func _sync_rotor_clock(stamp: Variant, run_id: Variant, delta: float, rate: float, rotating: bool) -> void:
	# Use signed measured speed only between recent snapshots. Absorb normal
	# packet jitter instead of snapping to the previous phase on each arrival.
	var dt := maxf(delta, 0.)
	if not rotating or not _rotor_active or _last_run != run_id or stamp < _last_time \
			or stamp - _last_time > 0.12 or (_rotor_elapsed >= 0.12 and stamp != _last_time):
		_rotor_elapsed = 0.
		_rotor_offset_s = 0.
	elif stamp != _last_time:
		var advance := float(stamp) - float(_last_time)
		_rotor_elapsed = 0.
		_rotor_offset_s = clampf((_rotor_offset_s + dt * rate - advance) * 0.86, -0.04 * rate, 0.04 * rate)
	else:
		var step := minf(0.12 - _rotor_elapsed, dt)
		_rotor_offset_s += step * rate
		_rotor_elapsed += step
	_last_time = stamp
	_last_run = run_id
	_rotor_active = rotating


func _pose_harpie(truth: Dictionary, view: Dictionary) -> bool:
	var pose: Variant = _pose({"position": truth.get("position_enu_m"), "quaternion_wxyz": truth.get("quaternion_wxyz")})
	var angles: Variant = truth.get("joint_rad")
	if pose == null or not angles is Dictionary:
		return false
	_motion.clear()
	for hinge: String in _hinges:
		if not _number(angles.get(hinge)):
			return false
		_motion.append(angles[hinge])
	var vehicle: Variant = view.get("harpie")
	var propulsion: Variant = vehicle.get("propulsion") if vehicle is Dictionary else null
	var engines: Variant = propulsion.get("per_engine") if propulsion is Dictionary else null
	if engines is Dictionary and _number(truth.get("t_s")):
		for name_key in ["dorsal_left", "dorsal_right"]:
			var engine: Variant = engines.get(name_key)
			var force: Variant = engine.get("thrust_n") if engine is Dictionary else null
			_motion.append(clampf(force / HARPIE_ENGINE_N, 0.0, 1.0) if _number(force) else -1.0)
		var flow := _vector3(view.get("harpie_airflow_enu_m_s"))
		if not flow.is_finite():
			flow = Vector3.ZERO
		_motion.append_array(PackedFloat32Array([flow.x, flow.y, flow.z, truth.t_s]))
	transform = Transform3D(WORLD_FROM_VTX, Vector3.ZERO) * pose
	apply_motion_channels(_motion)
	return true


func motion_channels(_view: Dictionary) -> PackedFloat32Array:
	# Cache only the raw, verified input. Playback may draw an older pose.
	return _motion if pose_ready and family == "harpie" else PackedFloat32Array()


func apply_motion_channels(values: PackedFloat32Array) -> void:
	if family != "harpie" or values.size() not in [19, 25]:
		return
	var i := 0
	for hinge: String in _hinges:
		var joint: Dictionary = _hinges[hinge]
		var node: Node3D = joint.node
		var base: Quaternion = joint.rest if joint.first else node.quaternion
		node.quaternion = base * Quaternion(joint.axis, values[i])
		i += 1
	for index in _exhaust.size():
		if values.size() == 25:
			var flow := Vector3(values[21], values[22], values[23])
			_exhaust[index].present(values[19 + index], WORLD_FROM_VTX * flow, values[24])
		else:
			_exhaust[index].hide()


func cockpit_mount() -> Node3D:
	return _hinges.neck_pitch.node if family == "harpie" else _bodies.cabin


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
	camera.global_basis = Basis.looking_at(direction, up)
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
		if enabled and housing.material_override:
			_housing_finish[housing] = housing.material_override
			housing.material_override = null
		elif not enabled and _housing_finish.has(housing):
			housing.material_override = _housing_finish[housing]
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
