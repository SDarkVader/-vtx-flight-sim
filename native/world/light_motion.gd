extends MeshInstance3D
## A short exposure on distant light only. No image history, camera shake,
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
	var exposure := exposure_vector(view, actor, camera)
	var enabled := not exposure.is_zero_approx()
	if visible != enabled:
		visible = enabled
	if enabled:
		_finish.set_shader_parameter("travel_m", exposure)


static func exposure_vector(view: Dictionary, actor: Node3D, camera: Camera3D) -> Vector3:
	if not view.get("active", false) or view.get("paused", false) or not is_instance_valid(camera) or not is_instance_valid(actor):
		return Vector3.ZERO
	var strength := clampf(float(camera.get_meta("vtx_light_motion", .25)), 0., 1.)
	if strength <= 0. or not is_finite(strength) or camera.global_position.distance_squared_to(actor.global_position) > 3600.:
		return Vector3.ZERO
	var observation: Variant = view.get("observation")
	if not observation is Dictionary:
		return Vector3.ZERO
	var v: Variant = observation.get("velocity_world_m_s")
	if not v is Array or v.size() != 3:
		return Vector3.ZERO
	for value: Variant in v:
		if not (value is float or value is int) or not is_finite(value):
			return Vector3.ZERO
	var speed := Vector3(v[0], v[2], -v[1])
	var rate := clampf(float(view.get("time_scale", 1.)), 0., 1.)
	if not is_finite(rate) or speed.length_squared() > 1.e6:
		return Vector3.ZERO
	speed *= rate
	return speed * (.009 * strength * smoothstep(32., 90., speed.length()))
