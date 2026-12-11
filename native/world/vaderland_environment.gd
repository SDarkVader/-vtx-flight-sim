extends Node3D
## Surveyed Road V33 sky, blue-hour lighting and Meridian sky glow.

const SKY_SHADER := preload("res://world/vaderland_sky.gdshader")
const SKY_GLOW_SHADER := preload("res://world/vaderland_sky_glow.gdshader")
const SKY_DAY := preload("res://world/facade_textures/sky-day.webp")
const SKY_NIGHT := preload("res://world/environment_textures/sky-night.webp")
const CITY_LIGHT_DENSITY := preload("res://world/environment_textures/meridian-city-density.png")
const SUN_DIRECTION := Vector3(-0.89, 0.19, -0.46)
const DAWN_SUN_DIRECTION := Vector3(0.89, 0.16, 0.46)
# The Road compositor's exposure, bloom threshold, intensity and saturation.
const DAY_LOOK := Vector4(1.05, 0.90, 0.22, 1.06)
const DUSK_LOOK := Vector4(1.08, 0.96, 0.48, 1.15)
const NIGHT_LOOK := Vector4(1.15, 0.93, 0.56, 1.13)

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
	_scene_environment.tonemap_mode = Environment.TONE_MAPPER_ACES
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


func is_blue_hour() -> bool:
	return _lighting_mode == &"dusk"


func _apply_lighting() -> void:
	var night := get_night_amount()
	_sky_material.set_shader_parameter("night_amount", night)
	_sky_material.set_shader_parameter("blue_hour", is_blue_hour())
	_sky_glow.visible = night > 0.0
	_sky_glow_material.set_shader_parameter("night_amount", night)
	_sun.basis = Basis.looking_at(-get_sun_direction())

	# Road's time-of-day settings describe the sun and hemisphere separately.
	var look := DAY_LOOK
	var sunlight := Color(1.0, 0.94, 0.82)
	var sun_energy := 1.6
	var ambient := Color(0.70, 0.80, 0.98)
	var ambient_energy := 0.85
	var fog := Color(0.067, 0.122, 0.201).linear_to_srgb()
	match _lighting_mode:
		&"dawn":
			look = DAY_LOOK.lerp(DUSK_LOOK, night)
			sunlight = sunlight.lerp(Color("#ffb378"), night)
		&"dusk":
			look = DUSK_LOOK
			sunlight = Color("#ffb378")
			sun_energy = 1.8
			ambient = Color("#8f9ccf")
			ambient_energy = 0.64
			fog = Color("#655b72")
		&"night":
			look = NIGHT_LOOK
			sunlight = Color("#9fb4ff")
			sun_energy = 0.45
			ambient = Color("#3a4f80")
			ambient_energy = 0.22
			fog = Color(0.010, 0.014, 0.030).linear_to_srgb()
	_sun.light_color = sunlight
	_sun.light_energy = sun_energy
	_scene_environment.ambient_light_color = ambient
	_scene_environment.ambient_light_energy = ambient_energy
	_scene_environment.fog_light_color = fog
	_scene_environment.tonemap_exposure = look.x
	_scene_environment.glow_hdr_threshold = look.y
	_scene_environment.glow_intensity = look.z
	_scene_environment.adjustment_saturation = look.w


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
		"ssr": _scene_environment.ssr_enabled, "lighting_mode": str(_lighting_mode),
		"exposure": _scene_environment.tonemap_exposure, "bloom": _scene_environment.glow_intensity,
		"bloom_threshold": _scene_environment.glow_hdr_threshold, "saturation": _scene_environment.adjustment_saturation}


func _apply_graphics_quality() -> void:
	var ultra := _graphics_quality == "ultra"
	var high := _graphics_quality == "high" or ultra
	var forward_plus := RenderingServer.get_current_rendering_method() == "forward_plus"
	_sun.shadow_enabled = high and forward_plus
	_scene_environment.glow_enabled = _graphics_quality != "low"
	_scene_environment.adjustment_enabled = _scene_environment.glow_enabled
	_scene_environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	_scene_environment.glow_hdr_scale = 1.45
	_scene_environment.set_glow_level(1, 0.65)
	_scene_environment.set_glow_level(2, 0.46)
	_scene_environment.set_glow_level(3, 0.27 if high else 0.0)
	_scene_environment.set_glow_level(4, 0.12 if high else 0.0)
	_scene_environment.ssr_enabled = ultra and forward_plus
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
