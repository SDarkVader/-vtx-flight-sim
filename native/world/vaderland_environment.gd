extends Node3D
## Surveyed Road V33 sky, blue-hour lighting and Meridian sky glow.

const SKY_SHADER := preload("res://world/vaderland_sky.gdshader")
const SKY_GLOW_SHADER := preload("res://world/vaderland_sky_glow.gdshader")
const SKY_DAY := preload("res://world/facade_textures/sky-day.webp")
const SKY_NIGHT := preload("res://world/environment_textures/sky-night.webp")
const CITY_LIGHT_DENSITY := preload("res://world/environment_textures/meridian-city-density.png")
const SUN_DIRECTION := Vector3(-0.89, 0.19, -0.46)
const DAWN_SUN_DIRECTION := Vector3(0.89, 0.16, 0.46)

var _scene_environment: Environment
var _sun: DirectionalLight3D
var _sky_material: ShaderMaterial
var _sky_glow: MeshInstance3D
var _sky_glow_material: ShaderMaterial
var _lighting_mode: StringName = &"dusk"
var _graphics_quality := "high"


func _ready() -> void:
	name = "Vaderland sky and lighting"
	add_to_group("vtx_world_graphics_quality")
	_sky_material = ShaderMaterial.new()
	_sky_material.shader = SKY_SHADER
	_sky_material.set_shader_parameter("survey_sky_day", SKY_DAY)
	_sky_material.set_shader_parameter("survey_sky_night", SKY_NIGHT)
	var sky := Sky.new()
	sky.sky_material = _sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	sky.process_mode = Sky.PROCESS_MODE_QUALITY

	_scene_environment = Environment.new()
	_scene_environment.background_mode = Environment.BG_SKY
	_scene_environment.sky = sky
	_scene_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_scene_environment.ambient_light_sky_contribution = 0.0
	_scene_environment.fog_enabled = true
	_scene_environment.fog_density = 0.000047
	_scene_environment.fog_height = 0.0
	_scene_environment.fog_height_density = 0.00049
	_scene_environment.fog_sky_affect = 0.0
	_scene_environment.fog_sun_scatter = 0.09
	var environment_node := WorldEnvironment.new()
	environment_node.environment = _scene_environment
	add_child(environment_node)

	_sun = DirectionalLight3D.new()
	_sun.name = "Surveyed west light"
	_sun.basis = Basis.looking_at(-get_sun_direction())
	_sun.directional_shadow_max_distance = 240.0
	_sun.shadow_bias = 0.06
	_sun.shadow_normal_bias = 0.55
	add_child(_sun)
	_add_sky_glow()
	_apply_lighting()
	_apply_graphics_quality()


func set_lighting_mode(mode: StringName) -> void:
	if mode == _lighting_mode or mode not in [&"dawn", &"day", &"dusk", &"night"]:
		return
	_lighting_mode = mode
	if is_node_ready():
		_apply_lighting()


func get_night_amount() -> float:
	match _lighting_mode:
		&"day":
			return 0.0
		&"dawn":
			return 0.28
		&"night":
			return 1.0
		_:
			return 0.65


func get_sun_direction() -> Vector3:
	if _lighting_mode == &"dawn":
		return DAWN_SUN_DIRECTION.normalized()
	return SUN_DIRECTION.normalized()


func _apply_lighting() -> void:
	var night := get_night_amount()
	_sky_material.set_shader_parameter("night_amount", night)
	_sky_material.set_shader_parameter("blue_hour", _lighting_mode == &"dusk")
	_sky_glow.visible = night > 0.0
	_sky_glow_material.set_shader_parameter("night_amount", night)
	_sun.basis = Basis.looking_at(-get_sun_direction())

	# The browser routes every survey material through its own lighting response.
	# These values supply corresponding illumination to Godot's standard materials.
	_sun.light_color = Color(1.0, 0.94, 0.82).lerp(Color(1.0, 0.72, 0.49), night)
	_sun.light_energy = lerpf(1.6, 0.22, night)
	_scene_environment.ambient_light_color = Color(0.70, 0.80, 0.98).lerp(Color(0.40, 0.51, 0.75), night)
	_scene_environment.ambient_light_energy = lerpf(0.85, 0.55, night)
	_scene_environment.fog_light_color = Color(0.067, 0.122, 0.201).lerp(
		Color(0.026, 0.044, 0.078), night).linear_to_srgb()


func _add_sky_glow() -> void:
	_sky_glow_material = ShaderMaterial.new()
	_sky_glow_material.shader = SKY_GLOW_SHADER
	_sky_glow_material.set_shader_parameter("city_light_density", CITY_LIGHT_DENSITY)
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	_sky_glow = MeshInstance3D.new()
	_sky_glow.name = "Meridian sky glow"
	_sky_glow.mesh = quad
	_sky_glow.material_override = _sky_glow_material
	_sky_glow.extra_cull_margin = 32_000.0
	_sky_glow.custom_aabb = AABB(Vector3(-20_000, -4_000, -20_000), Vector3(40_000, 16_000, 40_000))
	_sky_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_sky_glow)


func set_graphics_quality(quality: String) -> void:
	if quality == _graphics_quality or quality not in ["low", "medium", "high", "ultra"]:
		return
	_graphics_quality = quality
	if is_node_ready():
		_apply_graphics_quality()


func get_graphics_quality_state() -> Dictionary:
	if not is_node_ready():
		return {"quality": _graphics_quality}
	return {"quality": _graphics_quality, "glow": _scene_environment.glow_enabled,
		"ssao": _scene_environment.ssao_enabled, "ssil": _scene_environment.ssil_enabled,
		"ssr": _scene_environment.ssr_enabled}


func _apply_graphics_quality() -> void:
	var ultra := _graphics_quality == "ultra"
	var high := _graphics_quality == "high" or ultra
	var forward_plus := RenderingServer.get_current_rendering_method() == "forward_plus"
	_sun.shadow_enabled = high and forward_plus
	_scene_environment.glow_enabled = _graphics_quality != "low"
	_scene_environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	_scene_environment.glow_intensity = 0.27 if high else 0.14
	_scene_environment.glow_hdr_threshold = 0.96
	_scene_environment.glow_hdr_scale = 1.45
	_scene_environment.set_glow_level(1, 0.65)
	_scene_environment.set_glow_level(2, 0.22 if high else 0.0)
	_scene_environment.set_glow_level(3, 0.08 if high else 0.0)
	_scene_environment.ssao_enabled = high and forward_plus
	_scene_environment.ssao_radius = 1.9 if ultra else 1.6
	_scene_environment.ssao_intensity = 0.48 if ultra else 0.38
	_scene_environment.ssao_power = 1.05
	_scene_environment.ssao_detail = 0.36
	_scene_environment.ssao_horizon = 0.08
	_scene_environment.ssao_light_affect = 0.10
	_scene_environment.ssil_enabled = ultra and forward_plus
	_scene_environment.ssil_radius = 1.8
	_scene_environment.ssil_intensity = 0.30
