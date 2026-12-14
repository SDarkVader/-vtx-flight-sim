extends RefCounted
## Materials shared by the surveyed terrain, streets, runway and Night Velocity.

const TERRAIN_SHADER := preload("res://world/vaderland_terrain.gdshader")
const PAVING_SHADER := preload("res://world/vaderland_paving.gdshader")
const TERRAIN_MAPS := {
	"soil_scan": preload("res://world/surface_textures/quarry-mud.webp"),
	"upland": preload("res://world/surface_textures/upland.jpg"),
	"gneiss": preload("res://world/surface_textures/gneiss.jpg"),
	"court_stone": preload("res://world/surface_textures/meridian-paving.webp"),
	"civic": preload("res://world/surface_textures/civic-meridian.png"),
	"relief": preload("res://world/surface_textures/relief-market.png"),
	"alpine": preload("res://world/alpine_assets/east-ridge-ground.tga"),
}
const PAVING_MAPS := {
	"asphalt": preload("res://world/surface_textures/asphalt-base.webp"),
	"asphalt_normal": preload("res://world/surface_textures/asphalt-normal.webp"),
	"asphalt_roughness": preload("res://world/surface_textures/asphalt-rough.webp"),
	"paving": preload("res://world/surface_textures/meridian-paving.webp"),
	"sky_day": preload("res://world/facade_textures/sky-day.webp"),
	"sky_night": preload("res://world/environment_textures/sky-night.webp"),
	"avenue_day": preload("res://world/facade_textures/avenue-reflection-day.webp"),
	"avenue_night": preload("res://world/facade_textures/avenue-reflection-night.webp"),
}

enum Paving { STREET, FOOTWAY, RUNWAY, SPEEDWAY }
const IRIS_BOLLARD_CAPACITY := 32


static func terrain(kind_bounds: Rect2, map_span: float, sun: Vector3, night: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = TERRAIN_SHADER
	for sampler: String in TERRAIN_MAPS:
		material.set_shader_parameter(sampler, TERRAIN_MAPS[sampler])
	material.set_shader_parameter("runway_bounds",
		Vector4(kind_bounds.position.x, kind_bounds.position.y, kind_bounds.end.x, kind_bounds.end.y))
	material.set_shader_parameter("map_span", map_span)
	material.set_shader_parameter("sun_direction", sun)
	material.set_shader_parameter("night_amount", night)
	return material


static func paving(kind: Paving, lamps: Array, night: float,
		iris_bollards := PackedVector3Array()) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = PAVING_SHADER
	for sampler: String in PAVING_MAPS:
		material.set_shader_parameter(sampler, PAVING_MAPS[sampler])
	material.set_shader_parameter("surface_kind", kind)
	material.set_shader_parameter("night_amount", night)
	var lights := PackedVector3Array()
	lights.resize(8)
	var count := mini(lamps.size(), lights.size())
	for i in range(count):
		var location: Array = lamps[i]
		lights[i] = Vector3(location[0], location[2], -location[1])
	material.set_shader_parameter("storefronts", lights)
	material.set_shader_parameter("storefront_count", count)
	if kind == Paving.STREET and not iris_bollards.is_empty():
		var positions := PackedVector3Array()
		positions.resize(IRIS_BOLLARD_CAPACITY)
		var active_count := mini(iris_bollards.size(), positions.size())
		var bounds := Rect2(Vector2(iris_bollards[0].x, iris_bollards[0].z), Vector2.ZERO)
		for i in range(active_count):
			var position: Vector3 = iris_bollards[i]
			positions[i] = position
			bounds = bounds.expand(Vector2(position.x, position.z))
		bounds = bounds.grow(9.0)
		material.set_shader_parameter("iris_bollards", positions)
		material.set_shader_parameter("iris_bollard_count", active_count)
		material.set_shader_parameter("iris_bollard_bounds", Vector4(bounds.position.x, bounds.position.y,
			bounds.end.x, bounds.end.y))
	return material
