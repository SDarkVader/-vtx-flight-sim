extends Node3D
## Surveyed Road V33 sky, blue-hour lighting and Meridian sky glow.

const Finish = preload("res://world/vtx_environment_finish.gd")
const Clouds := preload("res://world/vaderland_clouds.gd")
const AirParticles := preload("res://world/vaderland_air_particles.gd")
const CityAir := preload("res://world/vtx_city_air.gd")
const SKY_SHADER := preload("res://world/vaderland_sky.gdshader")
const SKY_GLOW_SHADER := preload("res://world/vaderland_sky_glow.gdshader")
const SKY_DAY := preload("res://world/facade_textures/sky-day.webp")
const SKY_NIGHT := preload("res://world/environment_textures/sky-night.webp")
const CITY_LIGHT_DENSITY := preload("res://world/environment_textures/meridian-city-density.png")
# Rim azimuth is fixed in world space. The R01 approach camera lies at
# -18.5 degrees in XZ. A 104-degree bearing gives 122.5 degrees off-axis.
const SUN_DIRECTION := Vector3(-0.2243, 0.37461, 0.89964)
# Retain the surveyed grazing rim for blue hour. Direct daylight has a
# higher solar elevation so the leeward roads and roofs pick up the sun.
const DAY_SUN_DIRECTION := Vector3(-0.376, 0.615, 0.693)
const DAWN_SUN_DIRECTION := Vector3(0.89, 0.16, 0.46)
# The Road compositor's exposure, bloom threshold, intensity and saturation.
const DAY_LOOK := Vector4(1.26, 1.15, 0.19, 1.08)
const DUSK_LOOK := Vector4(1.11, 1.15, 0.24, 1.07)
const NIGHT_LOOK := Vector4(1.14, 1.15, 0.26, 1.06)

var _scene_environment: Environment
var _sun: DirectionalLight3D
var _clouds: Clouds
var _particles: AirParticles
var _conditions := &"Scattered"
# Cover, low-altitude extinction multiplier, direct and ambient light.
const CONDITIONS := {
	&"Clear": Vector4(0.0, 0.78, 1.04, 1.0),
	&"Scattered": Vector4(0.46, 1.30, 1.0, 1.0),
	&"Overcast": Vector4(0.91, 2.35, 0.44, 1.12),
	&"Mist": Vector4(0.69, 10.0, 0.66, 1.05),
}
var _sky_material: ShaderMaterial
var _city_air: MultiMeshInstance3D
var _sky_glow: MeshInstance3D
var _sky_glow_material: ShaderMaterial
var _lighting_mode: StringName = &"dusk"
var _graphics_quality := "high"
var _meridian_detail := false


# One monotonic transfer function for all channels. Keep 0, 0.5 and 1
# fixed. Don't let the LUT tint the interior glass or lift absolute black.
static func _contrast_curve() -> ImageTexture:
	var curve := Image.create(1024,1,false,Image.FORMAT_RGBAH)
	for i in 1024:
		var x := i / 1023.0
		var y := x + .38*x*(1.0-x)*(2.0*x-1.0)
		curve.set_pixel(i,0,Color(y,y,y))
	return ImageTexture.create_from_image(curve)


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
	_scene_environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	_scene_environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_scene_environment.ambient_light_sky_contribution = 0.20
	_scene_environment.adjustment_color_correction = _contrast_curve()
	_scene_environment.volumetric_fog_albedo = Color("#3a4d6b")
	_scene_environment.volumetric_fog_anisotropy = 0.65
	_scene_environment.volumetric_fog_length = 72.0
	_scene_environment.volumetric_fog_detail_spread = 1.75
	_scene_environment.volumetric_fog_ambient_inject = 0.27
	_scene_environment.volumetric_fog_sky_affect = 0.04
	_scene_environment.volumetric_fog_temporal_reprojection_enabled = true
	_scene_environment.volumetric_fog_temporal_reprojection_amount = 0.71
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
	_clouds = Clouds.new()
	add_child(_clouds)
	_particles = AirParticles.new()
	add_child(_particles)
	_apply_lighting()
	_apply_graphics_quality()


func add_city_air(heights: Array, half: float) -> void:
	_clouds.bind_relief(heights, half)
	_particles.bind_ground(heights, half)
	_city_air = CityAir.build(heights, half)
	_city_air.visible = _graphics_quality in ["high", "ultra"]
	(_city_air.material_override as ShaderMaterial).set_shader_parameter("night_amount", get_night_amount())
	add_child(_city_air)


func set_conditions(conditions: StringName) -> void:
	if _conditions == conditions or not CONDITIONS.has(conditions):
		return
	_conditions = conditions
	if is_node_ready():
		_apply_lighting()


func bind_clouds(material: ShaderMaterial) -> void:
	_clouds.bind_surface(material)


func air_density() -> float:
	return CONDITIONS[_conditions].y


func set_simulation_time(seconds: float) -> void:
	if is_instance_valid(_clouds):
		_clouds.set_simulation_time(seconds)
		_particles.set_simulation_time(seconds)


func set_meridian_detail(enabled: bool) -> void:
	if _meridian_detail != enabled:
		_meridian_detail = enabled
		if is_node_ready():
			_apply_lighting()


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
	if _lighting_mode == &"day":
		return DAY_SUN_DIRECTION.normalized()
	return SUN_DIRECTION.normalized()


func is_blue_hour() -> bool:
	return _lighting_mode == &"dusk"


func _apply_lighting() -> void:
	var night := get_night_amount()
	_sky_material.set_shader_parameter("night_amount", night)
	_sky_material.set_shader_parameter("meridian_detail", _meridian_detail)
	_sky_material.set_shader_parameter("blue_hour", is_blue_hour())
	_sky_material.set_shader_parameter("solar_direction", get_sun_direction())
	_sky_glow.visible = night > 0.0
	if _city_air:
		(_city_air.material_override as ShaderMaterial).set_shader_parameter("night_amount", night)
	_sky_glow_material.set_shader_parameter("night_amount", night)
	_sky_glow_material.set_shader_parameter("meridian_detail", _meridian_detail)
	_sun.basis = Basis.looking_at(-get_sun_direction())

	# Road's time-of-day settings describe the sun and hemisphere separately.
	var look := DAY_LOOK
	var sunlight := Color(1.0, 0.94, 0.82)
	var sun_energy := 2.32 if _lighting_mode == &"day" else 1.6
	var ambient := Color("#2a3b55")
	var ambient_energy := 0.30
	var fog := Color(0.067, 0.122, 0.201).linear_to_srgb()
	match _lighting_mode:
		&"dawn":
			look = DAY_LOOK.lerp(DUSK_LOOK, night)
			sunlight = sunlight.lerp(Color("#ffb378"), night)
		&"dusk":
			look = DUSK_LOOK
			sunlight = Color("#7e9ec9")
			sun_energy = 1.04
			ambient_energy = 0.25
			fog = Color(.067,.097,.159).linear_to_srgb()
		&"night":
			look = NIGHT_LOOK
			sunlight = Color("#7e9ec9")
			sun_energy = 0.82
			ambient_energy = 0.19
			fog = Color(0.019, 0.026, 0.054).linear_to_srgb()
	# Keep the runway visibility range and weather model. Cooler scattered
	# light separates successive skylines at dusk without altering density.
	if _meridian_detail and is_blue_hour():
		look = Vector4(1.17, 0.94, 0.40, 1.02)
		ambient = Color("#426377")
		ambient_energy = 0.29
		sunlight = Color("#88bdcf")
		fog = Color(0.070, 0.164, 0.201).linear_to_srgb()
	elif _meridian_detail and _lighting_mode == &"night":
		look = Vector4(1.16, 0.98, 0.38, 1.03)
		ambient = Color("#344962")
		fog = Color(0.024, 0.052, 0.082).linear_to_srgb()
	var air: Vector4 = CONDITIONS[_conditions]
	_clouds.set_light(get_sun_direction(), night, is_blue_hour(), _meridian_detail)
	_particles.set_light(get_sun_direction(), _lighting_mode == &"night", is_blue_hour())
	_sky_material.set_shader_parameter("weather_cover", air.x)
	_clouds.set_weather(air.x)
	_particles.set_weather(air.x)
	# Muted direct sunlight and diffuse blue-grey fill beneath a closed ceiling.
	# Leave the authored city and landing lights independent of sunlight.
	_sun.light_color = sunlight if night >= .65 else sunlight.lerp(Finish.SKY.linear_to_srgb(), 0.44 * (1.0 - minf(air.z, 1.0)))
	_sun.light_energy = maxf(.70, sun_energy * air.z) if night >= .65 else sun_energy * air.z
	_sun.light_volumetric_fog_energy = .31
	_scene_environment.volumetric_fog_density = lerpf(.0034,.0054,smoothstep(.46,.96,air.x))
	# Diffuse skylight shifts towards the underside of the cloud deck.
	var closed := smoothstep(0.53, 0.91, air.x)
	var diffuse := Finish.SKY.linear_to_srgb()
	_scene_environment.ambient_light_color = ambient
	_scene_environment.ambient_light_energy = clampf(ambient_energy * air.w,.15,.30)
	# Visual consumers only. Retain the radiance of hot gas while letting
	# the cool outer plume and entrained particles fall into shadow.
	var fill := _scene_environment.ambient_light_color.srgb_to_linear() * _scene_environment.ambient_light_energy
	var direct := _sun.light_color.srgb_to_linear() * _sun.light_energy * 0.16
	var incident := Vector3(fill.r + direct.r, fill.g + direct.g, fill.b + direct.b)
	RenderingServer.global_shader_parameter_set("vtx_air_light", incident.clampf(0.055, 1.0))
	_scene_environment.fog_light_color = fog.lerp(diffuse, (0.23-0.17*night) * closed)
	_scene_environment.fog_density = lerpf(0.000047, 0.000094, night) * air.y
	_sky_material.set_shader_parameter("air_density", air.y)
	_scene_environment.fog_sun_scatter = lerpf(0.17, 0.045, closed) * air.z
	_scene_environment.fog_height_density = 0.00049 * maxf(air.y, 1.0)
	_sky_glow_material.set_shader_parameter("haze", clampf(air.y, 0.8, 2.3))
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
		"conditions": str(_conditions), "clouds": _clouds.visible, "airborne_particles": _particles.is_emitting(),
		"tone_mode": _scene_environment.tonemap_mode, "fog_density": _scene_environment.fog_density,
		"fog_height_density": _scene_environment.fog_height_density, "volumetric_fog": _scene_environment.volumetric_fog_enabled,
		"ambient_srgb": str(_scene_environment.ambient_light_color), "ambient_energy": _scene_environment.ambient_light_energy,
		"ambient_sky_share": _scene_environment.ambient_light_sky_contribution,
		"sun_srgb": str(_sun.light_color), "sun_energy": _sun.light_energy,
		"glow_scale": _scene_environment.glow_hdr_scale, "glow_cap": _scene_environment.glow_hdr_luminance_cap,
		"exposure": _scene_environment.tonemap_exposure, "bloom": _scene_environment.glow_intensity,
		"bloom_threshold": _scene_environment.glow_hdr_threshold, "saturation": _scene_environment.adjustment_saturation}


func _apply_graphics_quality() -> void:
	_clouds.set_quality(_graphics_quality)
	_particles.set_quality(_graphics_quality)
	var ultra := _graphics_quality == "ultra"
	var high := _graphics_quality == "high" or ultra
	if _city_air:
		_city_air.visible = high
	var forward_plus := RenderingServer.get_current_rendering_method() == "forward_plus"
	_sun.shadow_enabled = high and forward_plus
	_sun.directional_shadow_max_distance = 360.0 if ultra else 240.0
	_sun.directional_shadow_blend_splits = ultra
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if ultra else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_scene_environment.ssr_max_steps = 64
	_scene_environment.volumetric_fog_enabled = high and forward_plus
	_scene_environment.glow_enabled = _graphics_quality != "low"
	_scene_environment.adjustment_enabled = _scene_environment.glow_enabled
	_scene_environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	_scene_environment.glow_hdr_scale = 0.84
	_scene_environment.glow_hdr_luminance_cap = 8.0
	# UI glow levels 2/3/5/6, indexed from zero in the renderer.
	var weights := [0.,.64,.39,0.,.135 if high else 0.,.065 if high else 0.,0.]
	for i in weights.size():
		_scene_environment.set_glow_level(i,weights[i])
	_scene_environment.ssr_enabled = ultra and forward_plus
	_scene_environment.ssao_enabled = high and forward_plus
	_scene_environment.ssao_radius = 1.5
	_scene_environment.ssao_intensity = 2.2
	_scene_environment.ssao_power = 1.05
	_scene_environment.ssao_detail = 0.36
	_scene_environment.ssao_horizon = 0.08
	_scene_environment.ssao_light_affect = 0.10
	_scene_environment.ssil_enabled = ultra and forward_plus
	_scene_environment.ssil_radius = 1.8
	_scene_environment.ssil_intensity = 1.2
