extends SceneTree
## Headless regression for the Detailed city lens field. No world or live server.

const Surfaces = preload("res://world/vaderland_surfaces.gd")
const Lamp = preload("res://world/meridian_street_lamp.gdshader")

var checks := 0
var failures := 0


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	var road := Surfaces.paving(Surfaces.Paving.STREET, [], 0.65)
	var race := Surfaces.paving(Surfaces.Paving.SPEEDWAY, [], 0.65)
	_check(not Lamp.get_shader_uniform_list().is_empty(), "Lens shader failed to parse")
	var uniforms := {}
	for uniform: Dictionary in road.shader.get_shader_uniform_list():
		uniforms[uniform.name] = true
	_check(uniforms.has("street_lens_map") and uniforms.has("street_lens_grid"), "Missing road uniforms")
	Surfaces.bind_lamp_reflections(road, race, {})
	_check(road.get_shader_parameter("street_lens_map") == null, "Empty fixture bank allocated a field")
	var fixtures := {
		17: {"base": Vector3(-36.3, 52.2, -1480.0), "cool": true},
		28: {"base": Vector3(44.2, 59.23, -1440.0), "cool": false},
	}
	Surfaces.bind_lamp_reflections(road, race, fixtures)
	var field: Texture2D = road.get_shader_parameter("street_lens_map")
	var grid: Vector4 = road.get_shader_parameter("street_lens_grid")
	_check(field == race.get_shader_parameter("street_lens_map"), "Duplicated race field")
	_check(grid == race.get_shader_parameter("street_lens_grid"), "Race field misaligned")
	var image := field.get_image()
	_check(image.get_format() == Image.FORMAT_RGBAH, "Expected signed half floats")
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			var encoded := image.get_pixel(x, y)
			if encoded.a == 0.0:
				continue
			count += 1
			var point := Vector2(grid.x, grid.y) + (Vector2(x, y) + Vector2(0.5, 0.5)) * grid.z
			var sample := Vector3(point.x + encoded.r, encoded.b, point.y + encoded.g)
			var base: Vector3 = fixtures[17 if encoded.a > 0.75 else 28].base
			_check(sample.distance_to(base + Vector3.UP * 5.4) < 0.08, "Lens moved across a cell boundary")
	_check(count == 18, "One-cell guard band missing or empty cells illuminated")
	# Crossing fixtures compete for the same tile. The nearer head must
	# win even if the further one is visited last.
	for order in [[1, 6], [6, 1]]:
		var crossing := {}
		for x: int in order:
			crossing[x] = {"base": Vector3(x, 2.0, 8.0), "cool": x == 6}
		Surfaces.bind_lamp_reflections(road, race, crossing)
		field = road.get_shader_parameter("street_lens_map")
		var winner := field.get_image().get_pixel(1, 1)
		_check(winner.r == -2.0 and winner.a == 1.0, "Junction lens depends on insertion order")
	print("MERIDIAN_ROADLIGHT checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
