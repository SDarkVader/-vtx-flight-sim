extends Node3D
## Draw the same surveyed panels used for simulator contact.

const Surfaces = preload("res://world/vaderland_surfaces.gd")
const SURFACE := preload("res://world/cathedral_speedway.gdshader")
const ASPHALT := preload("res://world/surface_textures/asphalt-base.webp")
const SOIL := preload("res://world/surface_textures/upland.jpg")
const HARDWARE := Color("#344142")
const TILE_CELLS := 80
const PALETTE := {
	"asphalt": Color("#424549"),
	"hardpack": Color("#a47555"),
	"dirt": Color("#a87349"),
	"gravel": Color("#8f8b78"),
	"concrete": Color("#8f9295"),
	"earth": Color("#656b4a"),
}

var stats := {"panels": 0, "triangles": 0, "marking_triangles": 0, "signs": 0, "lights": 0}
var _lamps: Array[OmniLight3D] = []
var _grid_bounds := Rect2()
var _grid_step := 0.0
var _grid_size := Vector2i.ZERO
var _heights := PackedInt32Array()
var _obstacles: Dictionary = {}
var _decks: Array[Dictionary] = []


static func scene_point(xyz: Array) -> Vector3:
	return Vector3(float(xyz[0]), float(xyz[2]), -float(xyz[1]))


static func terrain_bounds(grid: Dictionary) -> Rect2:
	var origin: Array = grid.get("origin", [])
	if origin.size() != 2:
		return Rect2()
	var step := float(grid.get("step_m", 0.0))
	return Rect2(Vector2(float(origin[0]), float(origin[1])),
		Vector2(int(grid.get("columns", 0)) - 1, int(grid.get("rows", 0)) - 1) * step)


func build(course: Dictionary, night: float, terrain_material: ShaderMaterial) -> bool:
	name = "Cathedral Speedway and proving ground"
	var grid: Dictionary = course.get("terrain_grid", {})
	if not grid.is_empty() and not _build_grid(grid, terrain_material):
		return false
	var materials := {}
	for panel: Dictionary in course.get("meshes", []):
		var kind := str(panel.get("material", "earth"))
		if not materials.has(kind):
			materials[kind] = _surface_material(kind)
		if not _attach_panel(panel, materials[kind]):
			return false
		_obstacles[str(panel["id"])] = true
		if kind == "asphalt":
			_decks.append(panel)
	for route: Dictionary in course.get("routes", []):
		var route_id := str(route.get("id", ""))
		if route_id in ["oval", "handling"]:
			_build_road_paint(route)
		elif route_id == "paddock":
			_build_paddock_paint(route)
		elif route_id == "jump":
			_build_jump_paint(route)
	for sign: Dictionary in course.get("signs", []):
		_build_sign(sign)
	_build_lamps(course.get("lights", []), course.get("crossing", {}), terrain_material)
	set_night_amount(night)
	return int(stats["triangles"]) > 0


func set_night_amount(amount: float) -> void:
	for lamp in _lamps:
		lamp.light_energy = lerpf(0.0, 2.15, amount)
		lamp.visible = amount > 0.05


func owns_obstacle(id: String) -> bool:
	return _obstacles.has(id)


func terrain_at(position_2d: Vector2) -> float:
	if not _grid_bounds.has_point(position_2d):
		return NAN
	var local := (position_2d - _grid_bounds.position) / _grid_step
	var west := mini(int(local.x), _grid_size.x - 2)
	var south := mini(int(local.y), _grid_size.y - 2)
	var fraction := local - Vector2(west, south)
	var lower_left := south * _grid_size.x + west
	var upper_left := lower_left + _grid_size.x
	return 0.01 * (_heights[lower_left] * (1.0 - maxf(fraction.x, fraction.y))
		+ _heights[upper_left + 1] * minf(fraction.x, fraction.y)
		+ _heights[lower_left + 1] * maxf(fraction.x - fraction.y, 0.0)
		+ _heights[upper_left] * maxf(fraction.y - fraction.x, 0.0))


func _build_road_paint(route: Dictionary) -> void:
	var points := PackedVector2Array()
	for xyz: Array in route.get("points", []):
		points.append(Vector2(float(xyz[0]), float(xyz[1])))
	if points.size() < 3:
		return
	var oval: bool = route["id"] == "oval"
	var half_width := float(route["width_m"]) * 0.5
	var vertices := PackedVector3Array()
	var station := 0.0
	for i in points.size():
		var after := (i + 1) % points.size()
		var next := (i + 2) % points.size()
		var before := posmod(i - 1, points.size())
		var a := points[i]
		var b := points[after]
		var normal_a := (b - points[before]).normalized().orthogonal()
		var normal_b := (points[next] - a).normalized().orthogonal()
		var length := a.distance_to(b)
		var sections := maxi(1, ceili(length / 0.79))
		for section in sections:
			var f0 := float(section) / sections
			var f1 := float(section + 1) / sections
			var start := a.lerp(b, f0)
			var end := a.lerp(b, f1)
			var start_normal := normal_a.lerp(normal_b, f0).normalized()
			var end_normal := normal_a.lerp(normal_b, f1).normalized()
			var span := half_width - 0.9
			for side: float in [-1.0, 1.0]:
				_add_paint_section(vertices, start, end, start_normal, end_normal, side * span, 0.19, oval)
			if oval and fposmod(station + length * f0, 21.0) < 8.0:
				_add_paint_section(vertices, start, end, start_normal, end_normal, 0.0, 0.16, oval)
		station += length
	# The first instrumented timing gate lies eight survey samples after launch.
	if points.size() > 9:
		var gate := points[8]
		var along := (points[9] - gate).normalized()
		var across := along.orthogonal()
		for lane in range(-floori(half_width) + 1, floori(half_width), 2):
			_add_paint_section(vertices, gate - along * 0.46, gate + along * 0.46,
				across, across, float(lane), 0.90, oval)
		var ink := Color("#e5d7a7") if oval else Color("#c4dae1")
		_attach_paint(vertices, ink, str(route["name"]) + " edge and gate paint")


func _add_paint_section(vertices: PackedVector3Array, a: Vector2, b: Vector2,
		normal_a: Vector2, normal_b: Vector2, offset: float, width: float, elevated: bool) -> void:
	var inner := offset - width * 0.5
	var outer := offset + width * 0.5
	var aa := _paint_point(a + normal_a * inner, elevated)
	var ab := _paint_point(a + normal_a * outer, elevated)
	var ba := _paint_point(b + normal_b * inner, elevated)
	var bb := _paint_point(b + normal_b * outer, elevated)
	for vertex: Vector3 in [aa, ab, bb, aa, bb, ba]:
		vertices.append(vertex)


func _build_paddock_paint(route: Dictionary) -> void:
	var vertices := PackedVector3Array()
	var points: Array = route["points"]
	for offset in range(floori(points.size() * 0.16), floori(points.size() * 0.4), 3):
		var pt: Array = points[offset]
		var following: Array = points[offset + 1]
		var a := Vector2(float(pt[0]), float(pt[1]))
		var b := Vector2(float(following[0]), float(following[1]))
		var along := (b - a).normalized()
		var across := along.orthogonal()
		for segment in 4:
			var inside := a - across * (3.0 + segment)
			_add_paint_section(vertices, inside, inside - across, along, along, 0.0, 0.17, false)
	if not vertices.is_empty():
		_attach_paint(vertices, Color("#e5d7a7"), "Paddock pull-off bays")


func _build_jump_paint(route: Dictionary) -> void:
	var jump: Dictionary = route.get("jump_features", {})
	if not jump.has("release_s_m"):
		return
	var points: Array = route["points"]
	var vertices := PackedVector3Array()
	var distance := 0.0
	var before: Array = points[0]
	for pt: Array in points.slice(1):
		var a := Vector2(float(before[0]), float(before[1]))
		var b := Vector2(float(pt[0]), float(pt[1]))
		distance += a.distance_to(b)
		before = pt
		if distance < float(jump["release_s_m"]) - 2.4:
			continue
		var along := (b - a).normalized()
		var across := along.orthogonal()
		for lane in [-5.75, -3.75, 3.75, 5.75]:
			_add_paint_section(vertices, b, b + along * 0.8, across, across, lane, 0.9, false)
		break
	if not vertices.is_empty():
		_attach_paint(vertices, Color("#edaa66"), "South jump lip bars")


func _paint_point(point: Vector2, elevated: bool) -> Vector3:
	var height := terrain_at(point)
	if elevated:
		for panel in _decks:
			var source: Array = panel["vertices"]
			var inside_x := point.x >= float(source[0][0]) and point.x <= float(source[1][0])
			var inside_y := point.y >= float(source[0][1]) and point.y <= float(source[2][1])
			if not inside_x or not inside_y:
				continue
			for face: Array in panel["triangles"]:
				var va: Array = source[int(face[0])]
				var vb: Array = source[int(face[1])]
				var vc: Array = source[int(face[2])]
				var a := Vector2(float(va[0]), float(va[1]))
				var ab := Vector2(float(vb[0]), float(vb[1])) - a
				var ac := Vector2(float(vc[0]), float(vc[1])) - a
				var area := ab.cross(ac)
				if area <= 0.0:
					continue
				var u := (point - a).cross(ac) / area
				var v := ab.cross(point - a) / area
				if minf(u, v) >= -0.00001 and u + v <= 1.00001:
					height = maxf(height, float(va[2]) * (1.0 - u - v) + float(vb[2]) * u + float(vc[2]) * v)
	return Vector3(point.x, height + 0.028, -point.y)


func _attach_paint(vertices: PackedVector3Array, ink: Color, label: String) -> void:
	var material := _material(ink)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.emission_enabled = true
	material.emission = ink
	material.emission_energy_multiplier = 0.21
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var instance := MeshInstance3D.new()
	instance.name = label
	instance.mesh = mesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	stats["marking_triangles"] += int(vertices.size() / 3.0)


func _build_grid(grid: Dictionary, material: ShaderMaterial) -> bool:
	var columns := int(grid.get("columns", 0))
	var rows := int(grid.get("rows", 0))
	var step := float(grid.get("step_m", 0.0))
	var origin: Array = grid.get("origin", [])
	var heights := PackedInt32Array(grid.get("heights_cm", []))
	var color_ids := PackedInt32Array(grid.get("color_ids", []))
	var palette := PackedColorArray()
	var base_colors: Array = grid.get("base_color_ids", [color_ids[0]] if not color_ids.is_empty() else [])
	for rgb: Array in grid.get("colors", []):
		if rgb.size() != 3:
			return false
		var alpha := 0.0 if palette.size() in base_colors else 1.0
		palette.append(Color(float(rgb[0]), float(rgb[1]), float(rgb[2]), alpha))
	if origin.size() != 2 or columns < 2 or rows < 2 or step <= 0.0:
		return false
	if heights.size() != columns * rows or color_ids.size() != heights.size() or palette.is_empty():
		return false
	for id in color_ids:
		if id < 0 or id >= palette.size():
			return false
	var base := Vector2(float(origin[0]), float(origin[1]))
	_grid_bounds = terrain_bounds(grid)
	_grid_step = step
	_grid_size = Vector2i(columns, rows)
	_heights = heights
	var edge_blend_cells := maxf(float(grid.get("edge_blend_m", 8.0)) / step, 1.0)
	material.set_shader_parameter("painted_course", true)
	material.set_shader_parameter("course_aggregate", ASPHALT)
	material.set_shader_parameter("course_pigment", _pigment_map(color_ids, palette, edge_blend_cells))
	material.set_shader_parameter("course_bounds",
		Vector4(_grid_bounds.position.x, _grid_bounds.position.y, _grid_bounds.end.x, _grid_bounds.end.y))
	for row in range(0, rows - 1, TILE_CELLS):
		for column in range(0, columns - 1, TILE_CELLS):
			var x1 := mini(column + TILE_CELLS, columns - 1)
			var y1 := mini(row + TILE_CELLS, rows - 1)
			_add_grid_tile(Rect2i(column, row, x1 - column + 1, y1 - row + 1),
				Vector2i(columns, rows), base, step, material)
	stats["grid_vertices"] = heights.size()
	stats["grid_triangles"] = (columns - 1) * (rows - 1) * 2
	stats["triangles"] += stats["grid_triangles"]
	return true


func _pigment_map(color_ids: PackedInt32Array, palette: PackedColorArray, edge_blend: float) -> ImageTexture:
	var pixels := PackedByteArray()
	pixels.resize(color_ids.size() * 4)
	for row in _grid_size.y:
		for column in _grid_size.x:
			var src := row * _grid_size.x + column
			var pixel := src * 4
			var pigment := palette[color_ids[src]]
			var border := mini(mini(row, column), mini(_grid_size.y - 1 - row, _grid_size.x - 1 - column))
			pixels[pixel] = int(round(pigment.r * 255.0))
			pixels[pixel + 1] = int(round(pigment.g * 255.0))
			pixels[pixel + 2] = int(round(pigment.b * 255.0))
			pixels[pixel + 3] = int(round(pigment.a * smoothstep(0.0, edge_blend, float(border)) * 255.0))
	var raster := Image.create_from_data(_grid_size.x, _grid_size.y, false, Image.FORMAT_RGBA8, pixels)
	return ImageTexture.create_from_image(raster)


func _add_grid_tile(tile: Rect2i, grid_size: Vector2i, base: Vector2, step: float,
		material: ShaderMaterial) -> void:
	var columns := grid_size.x
	var width := tile.size.x
	var count := width * tile.size.y
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	vertices.resize(count)
	normals.resize(count)
	indices.resize((width - 1) * (tile.size.y - 1) * 6)
	for row in range(tile.position.y, tile.end.y):
		var south := maxi(row - 1, 0)
		var north := mini(row + 1, grid_size.y - 1)
		for column in range(tile.position.x, tile.end.x):
			var west := maxi(column - 1, 0)
			var east := mini(column + 1, columns - 1)
			var src := row * columns + column
			var dst := (row - tile.position.y) * width + column - tile.position.x
			var dz_e := (_heights[row * columns + east] - _heights[row * columns + west]) * 0.01 / ((east - west) * step)
			var dz_n := (_heights[north * columns + column] - _heights[south * columns + column]) * 0.01 / ((north - south) * step)
			vertices[dst] = Vector3(base.x + column * step, _heights[src] * 0.01, -(base.y + row * step))
			normals[dst] = Vector3(-dz_e, 1.0, dz_n).normalized()
	var face := 0
	for row in range(tile.size.y - 1):
		for column in range(width - 1):
			var lower_left := row * width + column
			var lower_right := lower_left + 1
			var upper_left := lower_left + width
			var upper_right := upper_left + 1
			indices[face] = lower_left
			indices[face + 1] = upper_right
			indices[face + 2] = lower_right
			indices[face + 3] = lower_left
			indices[face + 4] = upper_left
			indices[face + 5] = upper_right
			face += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var instance := MeshInstance3D.new()
	instance.name = "Contact grid %d %d" % [tile.position.x, tile.position.y]
	instance.mesh = mesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)


func _attach_panel(panel: Dictionary, material: Material) -> bool:
	var source: Array = panel.get("vertices", [])
	var faces: Array = panel.get("triangles", [])
	if source.size() < 3 or faces.is_empty():
		return false
	var normals := PackedVector3Array()
	var vertices := PackedVector3Array()
	var source_vertices := PackedVector3Array()
	for point: Array in source:
		if point.size() != 3:
			return false
		source_vertices.append(scene_point(point))
	for face: Array in faces:
		if face.size() != 3:
			return false
		var a := int(face[0])
		var b := int(face[1])
		var c := int(face[2])
		if mini(a, mini(b, c)) < 0 or maxi(a, maxi(b, c)) >= source_vertices.size():
			return false
		var va := source_vertices[a]
		var vb := source_vertices[b]
		var vc := source_vertices[c]
		var normal := (vb - va).cross(vc - va).normalized()
		for vertex: Vector3 in [va, vc, vb]:
			vertices.append(vertex)
			normals.append(normal)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var instance := MeshInstance3D.new()
	instance.name = str(panel.get("id", "Surface"))
	instance.mesh = mesh
	instance.material_override = material
	add_child(instance)
	stats["panels"] += 1
	stats["triangles"] += faces.size()
	return true


func _surface_material(kind: String) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = SURFACE
	material.set_shader_parameter("aggregate", ASPHALT if kind == "asphalt" else SOIL)
	if kind == "asphalt":
		material.set_shader_parameter("sealed_deck", true)
		material.set_shader_parameter("asphalt_normal", Surfaces.PAVING_MAPS["asphalt_normal"])
		material.set_shader_parameter("asphalt_roughness", Surfaces.PAVING_MAPS["asphalt_roughness"])
	material.set_shader_parameter("surface_tint", PALETTE.get(kind, PALETTE["earth"]))
	material.set_shader_parameter("detail_scale", 1.0 / 3.17 if kind == "asphalt" else 0.24)
	material.set_shader_parameter("roughness", 0.83 if kind == "asphalt" else 0.94)
	return material


func _build_sign(data: Dictionary) -> void:
	var xyz: Array = data.get("position", [])
	var toward: Array = data.get("toward", [])
	var text := str(data.get("text", ""))
	if xyz.size() != 3 or toward.size() != 2 or text.is_empty():
		return
	var position_3d := scene_point(xyz)
	var facing := Vector3(float(toward[0]), 0.0, -float(toward[1]))
	if facing.length_squared() < 0.01:
		return
	var ink := Color.from_string(str(data.get("color", "#91ddd3")), Color("#91ddd3"))
	var sign := Node3D.new()
	sign.name = text
	sign.position = position_3d
	sign.basis = Basis.looking_at(facing, Vector3.UP, true)
	add_child(sign)

	var panel_width := clampf(float(text.length()) * 0.41 + 1.3, 4.0, 19.5)
	var hardware := _material(HARDWARE)
	_box(sign, Vector3(panel_width, 1.42, 0.19), Vector3(0.0, 2.0, 0.0), hardware)
	_box(sign, Vector3(0.12, 1.42, 0.03), Vector3(-panel_width * 0.5 + 0.13, 2.0, 0.11), _material(ink))
	for side: float in [-1.0, 1.0]:
		_box(sign, Vector3(0.10, 1.65, 0.12), Vector3(side * panel_width * 0.38, 0.825, -0.057), hardware)
	var letters := Label3D.new()
	letters.name = "Wayfinding"
	letters.text = text.to_upper()
	letters.font_size = 88
	letters.outline_size = 0
	letters.pixel_size = 0.008
	letters.modulate = ink
	letters.position = Vector3(0.0, 2.02, 0.108)
	letters.double_sided = false
	sign.add_child(letters)
	stats["signs"] += 1


func _build_lamps(points: Array, crossing: Dictionary, terrain_material: ShaderMaterial) -> void:
	if points.is_empty():
		return
	var crossing_point: Array = crossing.get("point", [])
	var lamp_coordinates := PackedVector2Array()
	lamp_coordinates.resize(8)
	var nearby_count := 0
	var amber := _material(Color("#ffd49a"))
	amber.emission_enabled = true
	amber.emission = Color("#ffd49a")
	amber.emission_energy_multiplier = 0.85
	var hardware := _material(HARDWARE)
	for xyz: Array in points:
		if xyz.size() != 3:
			continue
		var position_3d := scene_point(xyz)
		_box(self, Vector3(0.14, 1.25, 0.14), position_3d + Vector3.UP * 0.625, hardware)
		_box(self, Vector3(0.29, 0.17, 0.29), position_3d + Vector3.UP * 1.25, amber)
		var at_tunnel := crossing_point.size() == 2 and absf(float(crossing_point[0]) - position_3d.x) < 14.0 \
			and absf(float(crossing_point[1]) + position_3d.z) <= 39.0
		if at_tunnel and nearby_count < lamp_coordinates.size():
			var lamp := OmniLight3D.new()
			lamp.light_color = Color("#ffd49a")
			lamp.omni_range = 16.0
			lamp.position = position_3d + Vector3.UP * 1.25
			add_child(lamp)
			_lamps.append(lamp)
			lamp_coordinates[nearby_count] = Vector2(position_3d.x, -position_3d.z)
			nearby_count += 1
		stats["lights"] += 1
	if crossing_point.size() == 2:
		terrain_material.set_shader_parameter("course_tunnel",
			Vector4(float(crossing_point[0]), float(crossing_point[1]),
				float(crossing.get("floor_width_m", 15.0)) * 0.60, 16.0))
		terrain_material.set_shader_parameter("course_lamps", lamp_coordinates)
		terrain_material.set_shader_parameter("course_lamp_count", nearby_count)


static func _box(parent: Node3D, size: Vector3, centre: Vector3, material: Material) -> void:
	var box := BoxMesh.new()
	box.size = size
	var instance := MeshInstance3D.new()
	instance.mesh = box
	instance.material_override = material
	instance.position = centre
	parent.add_child(instance)


static func _material(tint: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	material.roughness = 0.86
	return material
