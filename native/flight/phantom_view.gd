extends Node3D
## The native view uses the A10-D's pinned visual asset and MuJoCo telemetry.

const VISUAL := preload("res://flight/phantom-a10b-visual.glb")
const BoosterExhaust = preload("res://flight/booster_exhaust.gd")
const VARIANT := "phantom-a10d"
const VISUAL_URI := "/assets/phantom-a10b-visual.glb"
const AIRFRAME_RENDER_LAYER := 2
const CONFIG_SHA256 := "58d12857e3d38b50deeefa982974f4e54bd37f72823218a3e5c31b9000144ba3"
# The GLB is authored X-forward, Y-north, Z-up, matching the backend neutral rig.
# Godot's world uses East, Up, -North. This is a proper rotation.
const WORLD_FROM_VTX := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
const WHEEL_PARTS := ["AMBER_RING", "CLOSED_TYRE", "STRUCTURAL_DISK"]
# The same near-eye surfaces excluded by public/cockpit-visibility.js.
const CABIN_OBSTRUCTIONS := [
	"TUB_L_A_PILLAR_CLOSED_SHEAR_MEMBER", "TUB_R_A_PILLAR_CLOSED_SHEAR_MEMBER",
	"TUB_L_FRONT_CONTINUOUS_SHEAR_WALL", "TUB_R_FRONT_CONTINUOUS_SHEAR_WALL",
]
const HULL_OBSTRUCTION_MATERIALS := [
	"A6 VTX Phantom satin gunmetal armour", "A6 sharp black polygon windscreen",
	"A6 dark carbon structural CFRP", "A8 ventilated intake duct internal carbon liner",
]
# The original Road Phantom's linear RGB finishes and lamp outputs.
const EXTERIOR_FINISH := {
	"A6 sharp graphite armour facet": [Color(0.105, 0.12, 0.14), 0.76, 0.30],
	"A6 VTX Phantom satin gunmetal armour": [Color(0.075, 0.085, 0.105), 0.72, 0.32],
	"A6 dark carbon structural CFRP": [Color(0.035, 0.04, 0.05), 0.42, 0.40],
	"A6 dark wheel face and thrust cover": [Color(0.035, 0.04, 0.05), 0.65, 0.30],
}
const ACCENT_MATERIALS := ["A6 amber accent light", "Vaders amber luminescent edge"]

class Joint:
	var node: Node3D
	var axis: Vector3
	var rest_position: Vector3
	var rest_rotation: Quaternion
	var rest_value: float
	var slides: bool

	func apply(value: float) -> void:
		var displacement := value - rest_value
		if slides:
			node.position = rest_position + axis * displacement
		else:
			node.quaternion = Quaternion(axis, displacement) * rest_rotation

class Wheel:
	var suspension: Node3D
	var steering: Node3D
	var spin: Node3D
	var axle: Vector3

const asset_sha256 := "45364301f2950ca57e5b34ac73d29b0abe11471dd82f0fe0e5068da70418a93e"
var articulation_ready := false
var pose_ready := false
var _joints: Dictionary[String, Joint] = {}
var _wheels: Dictionary[String, Wheel] = {}
var _booster_exhausts: Dictionary[String, BoosterExhaust] = {}
var _wheel_wash := preload("res://flight/wheel_wash.gd").new()
@onready var _trails := preload("res://flight/phantom_trails.gd").new()
var _drs: Joint
var _run_id := ""
var _snapshot_time := -1.0
var _playback := preload("res://flight/pose_playback.gd").new()
var _target := Transform3D.IDENTITY
var _cabin_from_airframe: Variant = null
var _center_of_mass_from_airframe: Variant = null
var _cockpit_surfaces: Dictionary[MeshInstance3D, Dictionary] = {}
var _cockpit_mask := ShaderMaterial.new()
var _in_cockpit := false


func _ready() -> void:
	visible = false
	add_child(_trails)
	var model := VISUAL.instantiate() as Node3D
	add_child(model)
	_apply_exterior_finish(model)
	_bind_cockpit_surfaces(model)
	for child in model.find_children("*", "Node3D", true, false):
		var node := child as Node3D
		var extras: Dictionary = node.get_meta("extras", {})
		var key: String = extras.get("phantom_joint", "")
		if node.name == &"VTX_VISUAL_DRS_HINGE":
			_drs = _bind_joint(node, extras)
		if key.is_empty():
			continue
		var joint := _bind_joint(node, extras)
		if joint == null or _joints.has(key):
			push_error("Invalid Phantom GLB joint metadata: " + key)
			return
		_joints[key] = joint
		if key.begins_with("pod_"):
			var wheel := _bind_wheel(node, key)
			if wheel != null:
				_wheels[key] = wheel
	var airframe := model.find_child("airframe", true, false) as Node3D
	articulation_ready = airframe != null and _joints.size() == 28 and _wheels.size() == 4
	if not articulation_ready:
		push_error("The Phantom asset is missing its airframe, 28 joints or four tyre pivots.")
		return
	_bind_booster_exhaust(model, "left", "R")
	_bind_booster_exhaust(model, "right", "L")
	if not _wheel_wash.setup(model):
		push_error("Missing Phantom pod outlets")
	_trails.setup(model)
	# The belly camera sees through its own vehicle while all other cameras see it.
	for visual: GeometryInstance3D in model.find_children("*", "GeometryInstance3D", true, false):
		visual.set_layer_mask_value(1, false)
		visual.set_layer_mask_value(AIRFRAME_RENDER_LAYER, true)


func _apply_exterior_finish(model: Node3D) -> void:
	var finishes := {}
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		var headlamp := mesh.name.begins_with("FACE_L_AMBER_CHEVRON_LAMP") or mesh.name.begins_with("FACE_R_AMBER_CHEVRON_LAMP")
		for index in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(index) as StandardMaterial3D
			if source == null:
				continue
			var name_key := source.resource_name
			var accent := name_key in ACCENT_MATERIALS
			if not headlamp and not accent and not EXTERIOR_FINISH.has(name_key):
				continue
			var key := [source, headlamp]
			if not finishes.has(key):
				var finish := source.duplicate() as StandardMaterial3D
				if headlamp or accent:
					finish.albedo_color = (Color(0.8, 0.9, 1.0) if headlamp else Color(1.0, 0.48, 0.025)).linear_to_srgb()
					finish.emission_enabled = true
					finish.emission = (Color(0.65, 0.8, 1.0) if headlamp else Color(1.0, 0.35, 0.012)).linear_to_srgb()
					finish.emission_energy_multiplier = 1.5 if headlamp else 1.15
				else:
					var preset: Array = EXTERIOR_FINISH[name_key]
					finish.albedo_color = (preset[0] as Color).linear_to_srgb()
					finish.metallic = preset[1]
					finish.roughness = preset[2]
				finishes[key] = finish
			mesh.set_surface_override_material(index, finishes[key])


func update_from_view(view: Dictionary, delta: float) -> void:
	var payload: Variant = view.get("rendering_truth")
	var truth: Dictionary = payload if payload is Dictionary else {}
	var provenance: Variant = truth.get("provenance")
	var bodies: Variant = truth.get("body_poses")
	var airframe_world: Variant = _body_pose(bodies.get("airframe")) if bodies is Dictionary else null
	if not articulation_ready or truth.get("variant") != VARIANT \
			or truth.get("config_sha256") != CONFIG_SHA256 \
			or not provenance is Dictionary or provenance.get("render_asset") != VISUAL_URI or airframe_world == null:
		visible = false
		_update_booster_exhausts({})
		_wheel_wash.clear()
		if _trails != null:
			_trails.clear()
		pose_ready = false
		return
	var target: Transform3D = Transform3D(WORLD_FROM_VTX, Vector3.ZERO) * airframe_world
	var simulated_time: float = truth.get("t_s", 0.0)
	var run_id := str(view.get("run_id", ""))
	if not pose_ready:
		_playback.reset()
	if not pose_ready or run_id != _run_id or simulated_time != _snapshot_time or not target.is_equal_approx(_target):
		_target = target
		_run_id = run_id
		_snapshot_time = simulated_time
		var airframe: Transform3D = airframe_world
		var world_to_airframe := airframe.affine_inverse()
		var cabin: Variant = _body_pose(bodies.get("cabin", {}))
		_cabin_from_airframe = world_to_airframe * cabin if cabin != null else null
		var mass: Array = truth.get("mass", {}).get("cg_world_m", [])
		var center := _vector(mass) if mass.size() == 3 else Vector3.INF
		_center_of_mass_from_airframe = world_to_airframe * center if center.is_finite() else null
		_apply_joints(truth, bodies)
	# An accepted propulsion correction can have the same timestamp and pose.
	var mount: Transform3D = _cabin_from_airframe if _cabin_from_airframe != null else Transform3D.IDENTITY
	global_transform = _playback.sample(_target, view, delta, false, mount)
	var flow := _relative_air(view, truth, airframe_world.basis)
	_update_booster_exhausts(truth, flow, _playback.display_time(simulated_time, view))
	_wheel_wash.update(truth, flow)
	pose_ready = true
	visible = true
	_trails.sample(truth, run_id, _wheel_wash.stations, _booster_exhausts)


func aim_cockpit(camera: Camera3D, yaw: float, pitch: float) -> bool:
	if _cabin_from_airframe == null:
		return false
	# Match the Road view's seat and lean while following the rendered airframe.
	var cabin: Transform3D = global_transform * _playback.displayed_mount
	var side := sin(yaw)
	var pitch_cos := cos(pitch)
	var eye := Vector3(0.30, 0.15 + 0.24 * side, 0.62 + 0.26 * side * side)
	var sight := Vector3(cos(yaw) * pitch_cos, side * pitch_cos, sin(pitch))
	camera.position = cabin * eye
	camera.global_basis = Basis.looking_at(cabin.basis * sight, cabin.basis.z)
	return true


func camera_tracking_point() -> Vector3:
	if _center_of_mass_from_airframe != null:
		return global_transform * _center_of_mass_from_airframe + Vector3.UP * 0.94
	return global_position + Vector3.UP * 1.5


func set_cockpit_cutaway(enabled: bool) -> void:
	if _in_cockpit == enabled:
		return
	_in_cockpit = enabled
	for part in _cockpit_surfaces:
		var surface_overrides: Dictionary = _cockpit_surfaces[part]
		for index in surface_overrides:
			part.set_surface_override_material(index, _cockpit_mask if enabled else surface_overrides[index])


func _bind_cockpit_surfaces(model: Node3D) -> void:
	var shader := Shader.new()
	shader.code = "shader_type spatial; render_mode unshaded, shadows_disabled; void fragment() { discard; }"
	_cockpit_mask.shader = shader
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if part.mesh == null:
			continue
		var hull := part.name.begins_with("PHANTOM_A8_")
		var cabin := part.name in CABIN_OBSTRUCTIONS
		var side_glass := part.name.begins_with("PHANTOM_") and "SIDEGLASS" in part.name
		if not (hull or cabin or side_glass):
			continue
		var surfaces := {}
		for index in part.mesh.get_surface_count():
			var material := part.get_active_material(index)
			var surface: String = material.resource_name if material else ""
			if cabin or (hull and surface in HULL_OBSTRUCTION_MATERIALS) or (side_glass and surface == "A6 sharp black polygon windscreen"):
				surfaces[index] = part.get_surface_override_material(index)
		if not surfaces.is_empty():
			_cockpit_surfaces[part] = surfaces


static func _body_pose(body: Variant) -> Variant:
	if not body is Dictionary:
		return null
	var coordinates: Variant = body.get("position")
	var orientation: Variant = body.get("quaternion_wxyz")
	if not coordinates is Array or coordinates.size() != 3 or not orientation is Array or orientation.size() != 4:
		return null
	for component: Variant in coordinates + orientation:
		if not (component is float or component is int):
			return null
	var position_vtx := _vector(coordinates)
	var rotation_vtx := _quaternion(orientation)
	if not position_vtx.is_finite() or not rotation_vtx.is_finite() or rotation_vtx.length_squared() <= 0.000001:
		return null
	return Transform3D(Basis(rotation_vtx.normalized()), position_vtx)


func _bind_booster_exhaust(model: Node3D, side: String, cad_tag: String) -> void:
	# The authored CAD tags are reversed relative to the aircraft's physical sides.
	var liner := model.find_child("POWER_%s_CERAMIC_EXHAUST_LINER" % cad_tag, true, false) as MeshInstance3D
	if liner == null:
		return
	var exhaust := BoosterExhaust.new()
	exhaust.name = "BoosterExhaust_%s" % side
	liner.get_parent().add_child(exhaust)
	exhaust.configure(liner, model, side)
	_booster_exhausts[side] = exhaust


static func _measurement(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func _reading(v: Variant) -> Vector3:
	if v is Array and v.size() == 3 and _measurement(v[0]) and _measurement(v[1]) and _measurement(v[2]):
		return _vector(v)
	return Vector3.INF


static func _relative_air(view: Dictionary, truth: Dictionary, attitude: Basis) -> Vector3:
	# MuJoCo and the pinned rig both use forward, left, up. This already
	# includes pitch and roll. Applying a second pitch would double the bend.
	var direct := _reading(truth.get("airflow_body_m_s"))
	if direct.is_finite():
		return direct
	var obs: Dictionary = view.observation if view.get("observation") is Dictionary else {}
	var velocity := _reading(obs.get("velocity_body_m_s"))
	if not velocity.is_finite():
		var world_speed := _reading(obs.get("velocity_world_m_s"))
		if not world_speed.is_finite():
			return Vector3.ZERO
		velocity = attitude.transposed() * world_speed
	for source in [view.get("mission"), view.get("request")]:
		if source is Dictionary:
			var wind := _reading(source.get("wind_world_mps"))
			if wind.is_finite():
				return attitude.transposed() * wind - velocity
	# Older observations only have a scalar airspeed and ground velocity.
	# Keep their measured direction. A scalar alone cannot imply crosswind.
	var speed: Variant = obs.get("airspeed_m_s")
	if _measurement(speed) and speed >= 0.0:
		return -velocity.normalized() * float(speed) if velocity.length() > 0.15 else Vector3.ZERO
	return -velocity


func _update_booster_exhausts(truth: Dictionary, flow := Vector3.ZERO, seconds := 0.0) -> void:
	var phantom: Dictionary = truth.phantom if truth.get("phantom") is Dictionary else {}
	var maximum: Variant = phantom.get("booster_thrust_max_n")
	var pitch: Variant = phantom.get("booster_vector_deg", 0.0)
	var yaw: Variant = phantom.get("booster_vector_yaw_deg", 0.0)
	var stations: Variant = truth.get("boosters")
	var measured := {}
	if _measurement(maximum) and maximum > 0 and _measurement(pitch) and _measurement(yaw) and stations is Array:
		for station in stations:
			if not station is Dictionary:
				continue
			var side: Variant = station.get("side")
			if not side is String or not _booster_exhausts.has(side):
				continue
			var thrust: Variant = station.get("thrust_n")
			# An ambiguous duplicate stays unavailable, even if the later value is valid.
			measured[side] = null if measured.has(side) or not _measurement(thrust) else clampf(float(thrust) / maximum, 0.0, 1.0)
	for side in _booster_exhausts:
		var fraction: Variant = measured.get(side)
		if fraction == null:
			_booster_exhausts[side].clear_measurement()
		else:
			_booster_exhausts[side].update_exhaust(fraction, deg_to_rad(pitch), deg_to_rad(yaw), flow, seconds)


func _bind_joint(node: Node3D, extras: Dictionary) -> Joint:
	var axis: Array = extras.get("axis_parent", [])
	var kind: String = extras.get("joint_type", "")
	if axis.size() != 3 or not extras.has("q_rest") or kind not in ["slide", "hinge"]:
		return null
	var joint := Joint.new()
	joint.node = node
	joint.axis = _vector(axis).normalized()
	joint.rest_value = float(extras["q_rest"])
	joint.rest_position = node.position
	joint.rest_rotation = node.quaternion
	joint.slides = kind == "slide"
	return joint


func _bind_wheel(pod: Node3D, key: String) -> Wheel:
	var cad := str(pod.name).trim_prefix("JOINT_WHEEL_POD_")
	var tyre := pod.find_child("WHEEL_%s_CLOSED_TYRE" % cad, true, false) as Node3D
	if tyre == null:
		return null
	var wheel := Wheel.new()
	wheel.suspension = Node3D.new()
	wheel.suspension.name = "MeasuredSuspension"
	pod.add_child(wheel.suspension)
	wheel.steering = Node3D.new()
	wheel.steering.name = "MeasuredSteering"
	wheel.suspension.add_child(wheel.steering)
	wheel.spin = Node3D.new()
	wheel.spin.name = "MeasuredWheelSpin"
	wheel.steering.add_child(wheel.spin)
	wheel.axle = Vector3.UP if key.ends_with("L") else Vector3.DOWN

	for suffix in WHEEL_PARTS:
		var part := pod.find_child("WHEEL_%s_%s" % [cad, suffix], true, false) as Node3D
		if part != null:
			part.reparent(wheel.spin, true)
	var spokes := pod.find_child("VTX_VISUAL_WHEEL_%s_VTX_ALLOY_SPOKES" % cad, true, false) as Node3D
	if spokes != null:
		spokes.reparent(wheel.spin, true)
	return wheel


func _apply_joints(truth: Dictionary, bodies: Dictionary) -> void:
	var phantom: Dictionary = truth.phantom if truth.get("phantom") is Dictionary else {}
	var values: Dictionary = phantom.get("joints", {})
	for key in _joints:
		if not values.has(key):
			continue
		var value: float = values[key]
		if key.begins_with("leg_"):
			value += float(values.get(key + "_oleo", 0.0))
		_joints[key].apply(value)
	for key in _wheels:
		_apply_wheel(_wheels[key], key, values, bodies)
	var drs: Variant = phantom.get("drs_deg")
	if _drs != null and drs != null:
		# The authored stabilator already contains the browser rig's six-degree rest tilt.
		_drs.apply(deg_to_rad(float(drs) - 6.0))


func _apply_wheel(wheel: Wheel, key: String, values: Dictionary, bodies: Dictionary) -> void:
	var spin_key := key + "_wheel"
	wheel.suspension.visible = values.has(key + "_susp") and values.has(spin_key)
	if not wheel.suspension.visible:
		return
	wheel.suspension.position.z = float(values[key + "_susp"])
	wheel.steering.quaternion = Quaternion(Vector3.BACK, float(values.get(key + "_steer", 0.0)))
	wheel.spin.quaternion = Quaternion(wheel.axle, fposmod(float(values[spin_key]), TAU))

	var pod_pose: Dictionary = bodies.get(key, {})
	var wheel_pose: Dictionary = bodies.get(spin_key, {})
	var pod_orientation: Array = pod_pose.get("quaternion_wxyz", [])
	var wheel_orientation: Array = wheel_pose.get("quaternion_wxyz", [])
	if pod_orientation.size() != 4 or wheel_orientation.size() != 4:
		return
	# Read steer and spin from the same measured pair of body orientations.
	# This avoids combining joint angles from a different integration step.
	var relative := _quaternion(pod_orientation).normalized().inverse() \
		* _quaternion(wheel_orientation).normalized()
	var spin := Quaternion(0.0, relative.y, 0.0, relative.w)
	if spin.length_squared() <= 0.000001:
		return
	spin = spin.normalized()
	var steer := (relative * spin.inverse()).normalized()
	if Vector2(steer.x, steer.y).length() <= 0.00001:
		wheel.spin.quaternion = spin
		wheel.steering.quaternion = steer


static func _vector(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))


static func _quaternion(value: Array) -> Quaternion:
	return Quaternion(float(value[1]), float(value[2]), float(value[3]), float(value[0]))
