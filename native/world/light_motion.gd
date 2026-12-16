extends MeshInstance3D
## One depth-aware pass for light trails and optional lens controls. No image history, camera shake,
## field-of-view change or influence on the control and physics clocks.
const FINISH := preload("res://world/light_motion.gdshader")
var _finish := ShaderMaterial.new()
var _last_camera := Transform3D.IDENTITY
var _last_camera_id := 0
var _last_mode := -1
var _last_run: Variant
var _last_frame := -2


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


func update(view: Dictionary, actor: Node3D, camera: Camera3D, delta := get_process_delta_time()) -> void:
	if not _close_view(view, actor, camera):
		_last_frame = -2
		hide()
		return

	var current := camera.get_camera_transform()
	var frame := Engine.get_process_frames()
	var mode := int(camera.get_meta(&"vtx_camera_mode", -1))
	var camera_id := camera.get_instance_id()
	var run: Variant = view.get("run_id")
	var continuous: bool = frame <= _last_frame + 1 and camera_id == _last_camera_id \
		and mode == _last_mode and run == _last_run and delta > 0. and delta <= .125
	var previous := _last_camera
	_last_camera = current
	_last_mode = mode
	_last_camera_id = camera_id
	_last_run = run
	_last_frame = frame

	# Transform current eye-space points into the preceding camera's frame.
	# This includes chase lag and turns. Camera displacement already includes
	# slow motion, so applying the simulator time scale again would be wrong.
	var relative := Transform3D.IDENTITY
	var rate := 0.
	if continuous:
		relative = previous.inverse() * current
		var speed := relative.origin.length() / delta
		# Ignore relocations and single-frame changes of viewpoint.
		if speed <= 400. and relative.basis.get_rotation_quaternion().get_angle() < .45:
			rate = smoothstep(2., 14., speed) / delta

	var light := _amount(camera, &"vtx_light_motion", .25)
	var blur := _amount(camera, &"vtx_motion_blur")
	var defocus := _amount(camera, &"vtx_depth_of_field")
	visible = (rate > 0. and (light > 0. or blur > 0.)) or defocus > 0.
	if visible:
		_finish.set_shader_parameter("previous_view", relative)
		# Fractions of the measured step for each independent shutter.
		_finish.set_shader_parameter("shutters", Vector2(.014 * light, .022 * blur) * rate)
		_finish.set_shader_parameter("blur_level", blur)
		_finish.set_shader_parameter("defocus", defocus)


static func _amount(camera: Camera3D, key: StringName, fallback := 0.) -> float:
	var strength := float(camera.get_meta(key, fallback))
	return clampf(strength, 0., 1.) if is_finite(strength) else 0.


static func _close_view(view: Dictionary, actor: Node3D, camera: Camera3D) -> bool:
	return view.get("active", false) and not view.get("paused", false) \
		and float(view.get("time_scale", 1.)) > 0. \
		and is_instance_valid(camera) and is_instance_valid(actor) \
		and camera.get_meta(&"vtx_travelling_view", true) \
		and camera.global_position.distance_squared_to(actor.global_position) <= 3600.
