extends MeshInstance3D
## Depth-tested cloud volume behind the flight scene. The photographic sky
## remains the background and can keep its static reflection cubemap.

const CLOUD_SHADER := preload("res://world/vaderland_clouds.gdshader")
const VOLUME_SIZE := 80
const STEPS := {"low": 4, "medium": 6, "high": 8, "ultra": 11}
var _cloud := ShaderMaterial.new()
var _density: ImageTexture3D
var _relief: ImageTexture
var _wind_uv_scale := 0.0


func _init() -> void:
	name = "Vaderland cloud layers"
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	mesh = quad
	# Clip-space quad, like the city glow. Draw first among transparent
	# surfaces so the water, glass and lights stay in front of the clouds.
	custom_aabb = AABB(Vector3(-32000, -16000, -32000), Vector3(64000, 48000, 64000))
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_cloud.shader = CLOUD_SHADER
	_cloud.render_priority = -110
	material_override = _cloud

	# One small, tileable density field. Generate once, before any flight
	# frames, so a replay does not depend on a background job finishing.
	var noise := FastNoiseLite.new()
	noise.seed = 41031
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.072
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.52
	var slices := noise.get_seamless_image_3d(VOLUME_SIZE, VOLUME_SIZE, VOLUME_SIZE)
	var field := ImageTexture3D.new()
	if slices.is_empty() or field.create(slices[0].get_format(), VOLUME_SIZE, VOLUME_SIZE,
			VOLUME_SIZE, false, slices) != OK:
		visible = false
		push_warning("Cloud field unavailable. Using the original photographic sky.")
		return
	_density = field
	_cloud.set_shader_parameter("density_field", _density)


# One survey lookup field, shared by water and land. Rows run south to north.
# R holds square-root elevation for extra precision around the shore, G the
# windward lift, B the sheltered pockets, A a seamless field for moving air.
static func wind_relief_field(heights: Array, half: float) -> Image:
	var side := mini(201, heights.size())
	if side < 8 or half <= 0.0 or not is_finite(half):
		return null
	var step := float(heights.size() - 1) / (side - 1)
	var spacing := 2.0 * half / (side - 1)
	var elevation := PackedFloat32Array()
	elevation.resize(side * side)
	for y in side:
		var row: Array = heights[roundi(y * step)]
		if row.size() != heights.size():
			return null
		for x in side:
			elevation[y * side + x] = maxf(0.0, float(row[roundi(x * step)]))
	var noise := FastNoiseLite.new()
	noise.seed = 41579
	noise.frequency = 0.13
	noise.fractal_octaves = 3
	var gusts := noise.get_seamless_image(side, side)
	gusts.convert(Image.FORMAT_L8)
	var gust := gusts.get_data()
	var data := PackedByteArray()
	data.resize(side * side * 4)
	# Approximate the cloud wind (11 east, 4.4 north) over a 250 m fetch.
	var fetch := clampi(roundi(240.0 / spacing), 1, side / 3)
	var offset := roundi(fetch * 0.4)
	var distance := Vector2(fetch, offset).length() * spacing
	for y in side:
		var south := maxi(0, y - fetch) * side
		var north := mini(side - 1, y + fetch) * side
		var upwind := maxi(0, y - offset) * side
		for x in side:
			var i := y * side + x
			var h := elevation[i]
			var west := maxi(0, x - fetch)
			var east := mini(side - 1, x + fetch)
			var rise := (h - elevation[upwind + west]) / distance
			var rim := (elevation[north + x] + elevation[south + x]
				+ elevation[y * side + west] + elevation[y * side + east]) * 0.25
			var shelter := maxf(-rise, (rim - h) * 2.0 / distance)
			data[4 * i] = mini(255, roundi(sqrt(h / 4096.0) * 255.0))
			data[4 * i + 1] = roundi(255.0 * smoothstep(0.065, 0.44, rise))
			data[4 * i + 2] = roundi(255.0 * smoothstep(0.045, 0.41, shelter))
			data[4 * i + 3] = gust[i]
	return Image.create_from_data(side, side, false, Image.FORMAT_RGBA8, data)


func bind_relief(heights: Array, half: float) -> void:
	var field := wind_relief_field(heights, half)
	if field == null:
		return
	_relief = ImageTexture.create_from_image(field)
	_wind_uv_scale = (field.get_width() - 1.0) / (2.0 * half * field.get_width())


func bind_surface(material: ShaderMaterial) -> void:
	if _relief != null:
		for info: Dictionary in material.shader.get_shader_uniform_list():
			if info.name == &"wind_uv_scale":
				material.set_shader_parameter("wind_relief_field", _relief)
				material.set_shader_parameter("wind_uv_scale", _wind_uv_scale)
				break
	material.set_shader_parameter("cloud_volume", _density)
	material.set_shader_parameter("cloud_fraction", _cloud.get_shader_parameter("cloud_cover") if visible else 0.0)


func set_light(direction: Vector3, night: float, blue_hour: bool, meridian_detail := false) -> void:
	_cloud.set_shader_parameter("sun_direction", direction.normalized())
	_cloud.set_shader_parameter("night_amount", night)
	_cloud.set_shader_parameter("blue_hour", blue_hour)
	_cloud.set_shader_parameter("meridian_detail", meridian_detail)


func set_quality(quality: String) -> void:
	_cloud.set_shader_parameter("sample_count", STEPS.get(quality, STEPS.high))


func set_weather(cover: float) -> void:
	# Clear skies need no full-screen depth fetch or transparent pass.
	visible = _density != null and cover > 0.0
	_cloud.set_shader_parameter("cloud_cover", clampf(cover, 0.0, 1.0))


func set_simulation_time(sim_seconds: float) -> void:
	_cloud.set_shader_parameter("scenery_time", sim_seconds)
