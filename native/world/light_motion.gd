extends MeshInstance3D
## One depth-aware pass for light trails and optional lens controls. No image history, camera shake,
## field-of-view change or influence on the control and physics clocks.
const FINISH := preload("res://world/light_motion.gdshader")
var _finish := ShaderMaterial.new()


func _init() -> void:
	name = "Peripheral light motion"
	visible = false
	cast_shadow = SHADOW_CASTING_SETTING_OFF
	gi_mode = GI_MODE_DISABLED
	var plane := QuadMesh.new()
	plane.size = Vector2(2., 2.)
	mesh = plane
	custom_aabb = AABB(-Vector3.ONE*24000., Vector3.ONE*48000.)
	_finish.shader = FINISH
	_finish.render_priority = -110
	material_override = _finish


func update(view: Dictionary, actor: Node3D, camera: Camera3D) -> void:
	var speed := _view_velocity(view, actor, camera)
	var exposure := Vector3.ZERO
	var motion := Vector3.ZERO
	var defocus := 0.0
	if speed.is_finite():
		exposure = _light_exposure(speed, camera)
		if camera.get_meta(&"vtx_travelling_view", false):
			defocus = _amount(camera, &"vtx_depth_of_field")
			# Fixed shutter in simulation seconds, independent of render FPS.
			motion = speed * (.006 * _amount(camera, &"vtx_motion_blur") * smoothstep(8., 30., speed.length()))
	var enabled := not exposure.is_zero_approx() or not motion.is_zero_approx() or defocus > 0.
	if visible != enabled:
		visible = enabled
	if enabled:
		_finish.set_shader_parameter("travel_m", exposure)
		_finish.set_shader_parameter("motion_m", motion)
		_finish.set_shader_parameter("defocus", defocus)


static func exposure_vector(view: Dictionary, actor: Node3D, camera: Camera3D) -> Vector3:
	var speed := _view_velocity(view, actor, camera)
	return _light_exposure(speed, camera) if speed.is_finite() else Vector3.ZERO


static func _amount(camera: Camera3D, key: StringName, fallback := 0.) -> float:
	var strength := float(camera.get_meta(key, fallback))
	return clampf(strength, 0., 1.) if is_finite(strength) else 0.


static func _light_exposure(speed: Vector3, camera: Camera3D) -> Vector3:
	return speed * (.009 * _amount(camera, &"vtx_light_motion", .25) * smoothstep(32., 90., speed.length()))


static func _view_velocity(view: Dictionary, actor: Node3D, camera: Camera3D) -> Vector3:
	if not view.get("active", false) or view.get("paused", false) or not is_instance_valid(camera) or not is_instance_valid(actor):
		return Vector3.INF
	if camera.global_position.distance_squared_to(actor.global_position) > 3600.:
		return Vector3.INF
	var observation: Variant = view.get("observation")
	if not observation is Dictionary:
		return Vector3.INF
	var v: Variant = observation.get("velocity_world_m_s", observation.get("gnss_velocity_mps"))
	if view.get("vehicle_family") == "ricochet" and view.get("boat") is Dictionary:
		v = view.boat.get("velocity_world_m_s")
	if not v is Array or v.size() != 3:
		return Vector3.INF
	for value: Variant in v:
		if not (value is float or value is int) or not is_finite(value):
			return Vector3.INF
	var speed := Vector3(v[0], v[2], -v[1])
	var rate := clampf(float(view.get("time_scale", 1.)), 0., 1.)
	if not is_finite(rate) or speed.length_squared() > 1.e6:
		return Vector3.INF
	return speed * rate
