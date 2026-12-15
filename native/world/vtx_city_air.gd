extends RefCounted
## One depth-tested batch. The shader moves the particles and wraps the field.

const AIR_SHADER := preload("res://world/vtx_city_air.gdshader")
const DENSITY := preload("res://world/environment_textures/meridian-city-density.png")
const CITY := Rect2(-2800.0, 1400.0, 5600.0, 3100.0)
const MOTE_COUNT := 384
const TILE_METRES := 76.0


static func build(heights: Array = [], half := 8000.0) -> MultiMeshInstance3D:
	var material := ShaderMaterial.new()
	material.shader = AIR_SHADER
	material.set_shader_parameter("city_light_density", DENSITY)
	material.set_shader_parameter("district", Vector4(CITY.position.x, CITY.position.y, CITY.end.x, CITY.end.y))
	material.set_shader_parameter("tile_metres", TILE_METRES)
	if heights.size() > 1 and half > 0.0:
		_bind_ground(material, heights, half)

	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = QuadMesh.new()
	batch.instance_count = MOTE_COUNT
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x564D4149
	for i in MOTE_COUNT:
		var anchor := Vector3(rng.randf() * TILE_METRES, rng.randf(), rng.randf() * TILE_METRES)
		batch.set_instance_transform(i, Transform3D(Basis.IDENTITY, anchor))
		batch.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
	# The shader covers the district, well outside the initial tile.
	batch.custom_aabb = AABB(Vector3(CITY.position.x, 0.0, -CITY.end.y), Vector3(CITY.size.x, 110.0, CITY.size.y))
	var air := MultiMeshInstance3D.new()
	air.name = "Meridian airborne dust"
	air.multimesh = batch
	air.material_override = material
	air.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	air.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return air


# Keep just the city part of the south-first elevation field. The 20 m survey
# needs less than 180 KiB, uploaded once when the high-quality layer is built.
static func _bind_ground(material: ShaderMaterial, heights: Array, half: float, region := CITY) -> void:
	var last := heights.size() - 1
	var step := 2.0 * half / float(last)
	var start := Vector2i(((region.position + Vector2.ONE * half) / step).floor()).clampi(0, last)
	var finish := Vector2i(((region.end + Vector2.ONE * half) / step).ceil()).clampi(0, last)
	var size := finish - start + Vector2i.ONE
	var values := PackedFloat32Array()
	values.resize(size.x * size.y)
	for row in size.y:
		var source: Array = heights[start.y + row]
		for col in size.x:
			values[row * size.x + col] = float(source[start.x + col])
	var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RF, values.to_byte_array())
	material.set_shader_parameter("ground", ImageTexture.create_from_image(image))
	material.set_shader_parameter("ground_grid", Vector3(start.x * step - half, start.y * step - half, 1.0 / step))


static func add_haze(layer: Node3D, heights: Array, half: float) -> void:
	var material := ShaderMaterial.new()
	material.shader = preload("res://world/meridian_haze.gdshader")
	material.set_shader_parameter("city_light_density", DENSITY)
	material.render_priority = -90
	_bind_ground(material, heights, half, Rect2(-2800., 915., 5600., 3585.))
	var haze := MeshInstance3D.new()
	haze.name = "Meridian street haze"
	var quad := QuadMesh.new()
	quad.size = Vector2(2.,2.)
	haze.mesh = quad
	haze.custom_aabb = AABB(Vector3(-2800.,-3.,-4500.), Vector3(5600.,293.,3585.))
	haze.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	haze.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	haze.material_override = material
	layer.add_child(haze)
