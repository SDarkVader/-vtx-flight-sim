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
const LAMP_CELL_M := 16.0
const LAMP_HEIGHT_M := 5.4  # MeridianWorld's surveyed lens, above fixture.base.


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


# Share one sparse nearest-lens lookup between the street and its race overlay.
# Only the projected ray hit uses the grid. The glint itself uses the measured
# position, stored relative to each cell for centimetre precision in RGBA16F.
static func _lens(fixture: Dictionary) -> Vector3:
	return fixture.get("belt_head",fixture.get("upper",fixture.base+Vector3.UP*LAMP_HEIGHT_M))


static func bind_lamp_reflections(street: ShaderMaterial, race: ShaderMaterial, fixtures: Dictionary) -> void:
	if fixtures.is_empty():
		return
	var limits := Rect2()
	var first := true
	for fixture: Dictionary in fixtures.values():
		var base := _lens(fixture)
		var cell := (Vector2(base.x, base.z) / LAMP_CELL_M).floor()
		limits = Rect2(cell, Vector2.ZERO) if first else limits.expand(cell)
		first = false
	var origin := (limits.position - Vector2.ONE) * LAMP_CELL_M
	var size := Vector2i(limits.size) + Vector2i(3, 3)
	var field := Image.create(size.x, size.y, false, Image.FORMAT_RGBAH)
	field.fill(Color.TRANSPARENT)
	for fixture: Dictionary in fixtures.values():
		var base := _lens(fixture)
		var point := Vector2(base.x, base.z) - origin
		var cell := Vector2i((Vector2(base.x, base.z) / LAMP_CELL_M).floor() - limits.position) + Vector2i.ONE
		# Store neighbouring cells too so crossing a grid line under a lamp
		# leaves its image continuous. Closer lamps win at junctions.
		for y in range(cell.y - 1, cell.y + 2):
			for x in range(cell.x - 1, cell.x + 2):
				var delta := point - (Vector2(x, y) + Vector2(0.5, 0.5)) * LAMP_CELL_M
				var old := field.get_pixel(x, y)
				if old.a > 0.0 and old.r * old.r + old.g * old.g <= delta.length_squared():
					continue
				field.set_pixel(x, y, Color(delta.x, delta.y, base.y,
					1.0 if fixture.cool else 0.5))
	var lenses := ImageTexture.create_from_image(field)
	for surface: ShaderMaterial in [street, race]:
		surface.set_shader_parameter("street_lens_map", lenses)
		surface.set_shader_parameter("street_lens_grid", Vector4(origin.x, origin.y, LAMP_CELL_M, LAMP_HEIGHT_M))
