extends Node3D
## Visual-only rooftop signals and landing markings from the Vaderland survey.

const LIGHT_SHADER: Shader = preload("res://world/vaderland_roof_lighting.gdshader")
const ROOF_CELL_M := 60.0
# Skyline art direction in metres above the local terrain. Ordinary roofs
# are lit by their architectural fittings. A lower skyline marker stays steady.
const BEACON_MIN_HEIGHT_M := 135.0
const PULSE_MIN_HEIGHT_M := 205.0
const SKYLINE_SPACING_M := 275.0
const PAD_RING_SEGMENTS := 48
const CROWN_LIGHT := Color("#eac775")
const PAD_MARK := Color("#dce2d8")

var _light_material: ShaderMaterial
var _light_positions := PackedVector3Array()
var _light_data := PackedColorArray()
var _light_colors := PackedColorArray()
var _paint_vertices := PackedVector3Array()
var _paint_colors := PackedColorArray()
var _last_pulse_time := -1.0


func build(world: Dictionary, terrain_height: Callable) -> Dictionary:
	var obstacles: Array = world.get("obstacles", [])
	var rooftops := _beacon_tops(obstacles, terrain_height)
	var pulsing := 0
	for roof in rooftops:
		if roof.pulsing:
			pulsing += 1
		_add_beacons(roof)
	var beacon_count := _light_positions.size()
	var surveyed_count := 0
	var scenic_count := 0
	var pads: Array = world.get("vaderland", {}).get("neighbourhoods", {}).get("pads", [])
	for pad: Dictionary in pads:
		var radius := float(pad["radius_m"])
		if radius <= 0.0:
			continue
		var center := _scene_position(pad["center"])
		var rim := Color.from_string(str(pad.get("colour", "#76daf0")), Color("#76daf0"))
		_add_pad_lights(center, radius, rim)
		_add_pad_mark(center + Vector3.UP * 0.095, radius * 2.0)
		surveyed_count += 1
	for obstacle: Dictionary in obstacles:
		var id := str(obstacle.get("id", ""))
		if obstacle.get("kind") != "box" or not id.ends_with("-crown") or not obstacle.get("landable", false):
			continue
		var center: Array = obstacle["center"]
		var half: Array = obstacle["half"]
		if minf(half[0], half[1]) < 11.0 or floori(absf(center[0] + center[1])) % 5 != 0:
			continue
		var top := _scene_position(center) + Vector3.UP * float(half[2])
		var diameter := minf(half[0], half[1]) * 1.31
		if _overlaps_survey_pad(top, diameter * 0.5, pads):
			continue
		_add_pad_ring(top + Vector3.UP * 0.055, diameter, CROWN_LIGHT)
		_add_pad_mark(top + Vector3.UP * 0.058, diameter)
		_add_pad_lights(top, diameter * 0.49, CROWN_LIGHT)
		scenic_count += 1
	var pad_light_count := _light_positions.size() - beacon_count
	_attach_lights()
	_attach_paint()
	return {
		"roof_beacon_tops": rooftops.size(),
		"pulsing_tops": pulsing,
		"roof_beacons": beacon_count,
		"surveyed_lit_roof_pads": surveyed_count,
		"scenic_lit_roof_pads": scenic_count,
		"roof_pad_lights": pad_light_count,
		"roof_lighting_batches": get_child_count(),
	}


func set_simulation_time(sim_seconds: float) -> void:
	if _light_material == null or not is_finite(sim_seconds):
		return
	# Replaying or pausing the flight clock also holds the rooftop phases.
	var pulse_time := fposmod(sim_seconds, 2.0)
	if pulse_time != _last_pulse_time:
		_light_material.set_shader_parameter("pulse_time", pulse_time)
		_last_pulse_time = pulse_time


static func _scene_position(xyz: Array) -> Vector3:
	return Vector3(float(xyz[0]), float(xyz[2]), -float(xyz[1]))


static func _beacon_tops(obstacles: Array, terrain_height: Callable) -> Array[Dictionary]:
	var cells: Dictionary = {}
	var roofs: Array[Dictionary] = []
	for obstacle: Dictionary in obstacles:
		var kind := str(obstacle["kind"])
		if kind not in ["box", "mesh", "cylinder"]:
			continue
		if kind == "mesh" and not obstacle.get("city", false) and obstacle.get("role") != "architecture":
			continue
		var center: Array = obstacle["center"]
		var half: Array = obstacle["half"]
		var east := float(center[0])
		var north := float(center[1])
		if east <= -3300.0 or east >= 3100.0 or north <= 500.0 or north >= 5800.0:
			continue
		if minf(half[0], half[1]) <= 3.0 or maxf(half[0], half[1]) >= 80.0:
			continue
		var key := Vector2i(floori(east / ROOF_CELL_M), floori(north / ROOF_CELL_M))
		if not cells.has(key):
			cells[key] = []
		cells[key].append(obstacle)
		roofs.append(obstacle)

	var candidates: Array[Dictionary] = []
	for roof in roofs:
		var center: Array = roof["center"]
		var half: Array = roof["half"]
		var east := float(center[0])
		var north := float(center[1])
		var top := float(center[2]) + float(half[2])
		var height := top - float(terrain_height.call(Vector2(east, north)))
		if height < BEACON_MIN_HEIGHT_M:
			continue
		var key := Vector2i(floori(east / ROOF_CELL_M), floori(north / ROOF_CELL_M))
		if not _roof_covered(roof, top, key, cells):
			candidates.append({"id": str(roof.id), "point": _peak(roof), "pulsing": height >= PULSE_MIN_HEIGHT_M})
	# Keep one actual high point per cluster. Test distance across cell
	# boundaries so neighbouring crowns cannot form a flashing grid.
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.point.y == b.point.y:
			return a.id < b.id
		return a.point.y > b.point.y)
	var tops: Array[Dictionary] = []
	for candidate in candidates:
		var clear := true
		for other in tops:
			var delta: Vector3 = candidate.point - other.point
			if delta.x*delta.x + delta.z*delta.z < SKYLINE_SPACING_M * SKYLINE_SPACING_M:
				clear = false
				break
		if clear:
			tops.append(candidate)
	return tops


static func _peak(roof: Dictionary) -> Vector3:
	var origin := _scene_position(roof.center)
	var tip := Vector3.UP * float(roof.half[2])
	if roof.kind == "mesh" and not roof.get("vertices", []).is_empty():
		# The corner of an axis-aligned bounding box can be in mid-air.
		tip = _scene_position(roof.vertices[0])
		for vertex: Array in roof.vertices:
			if vertex[2] > tip.y:
				tip = _scene_position(vertex)
	else:
		# Stay off the landing centre and within a circular roof's rim.
		tip.x = maxf(0., float(roof.half[0]) - 0.85)
	return origin + tip


static func _roof_covered(roof: Dictionary, roof_z: float, key: Vector2i, cells: Dictionary) -> bool:
	var center: Array = roof["center"]
	var half: Array = roof["half"]
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			for neighbour: Dictionary in cells.get(key + Vector2i(dx, dy), []):
				if neighbour["id"] == roof["id"]:
					continue
				var other: Array = neighbour["center"]
				var lower_z := float(other[2]) - float(neighbour["half"][2])
				if lower_z >= roof_z - 0.6 and lower_z < roof_z + 3.0 						and absf(other[0] - center[0]) < half[0] and absf(other[1] - center[1]) < half[1]:
					return true
	return false


func _add_beacons(roof: Dictionary) -> void:
	# Mix the survey identity so nearby numbered towers have distinct phases.
	var phase := float(hash(str(roof.id) + "/skyline") % 65536) / 65536.0
	var params := Color(phase, 0.0, 0.39, 1.0 if roof.pulsing else 0.0)
	_add_light(roof.point + Vector3.UP * 0.46, params, Color.WHITE)


static func _overlaps_survey_pad(center: Vector3, radius: float, pads: Array) -> bool:
	for pad: Dictionary in pads:
		var surveyed := _scene_position(pad["center"])
		if absf(surveyed.y - center.y) < 1.0 				and Vector2(surveyed.x - center.x, surveyed.z - center.z).length() < radius + float(pad["radius_m"]):
			return true
	return false


func _add_pad_lights(center: Vector3, radius: float, color: Color) -> void:
	var amount := 12 if radius < 13.0 else 16
	for index in range(amount):
		var angle := TAU * float(index) / float(amount)
		var offset := Vector3(cos(angle) * radius, 0.19, sin(angle) * radius)
		_add_light(center + offset, Color(0.0, 1.0, 0.27, 1.0), color.srgb_to_linear())


func _add_light(position: Vector3, params: Color, color: Color) -> void:
	_light_positions.append(position)
	_light_data.append(params)
	_light_colors.append(color)


func _add_pad_ring(center: Vector3, diameter: float, color: Color) -> void:
	for index in range(PAD_RING_SEGMENTS):
		var a := TAU * float(index) / float(PAD_RING_SEGMENTS)
		var b := TAU * float(index + 1) / float(PAD_RING_SEGMENTS)
		var first := Vector3(cos(a), 0.0, sin(a)) * diameter
		var second := Vector3(cos(b), 0.0, sin(b)) * diameter
		_quad(center + first * 0.5, center + second * 0.5, center + second * 0.456, center + first * 0.456, color)


func _add_pad_mark(center: Vector3, diameter: float) -> void:
	for side in [-1.0, 1.0]:
		_paint_rectangle(center + Vector3.RIGHT * side * diameter * 0.135, diameter * 0.042, diameter * 0.42)
	_paint_rectangle(center, diameter * 0.27, diameter * 0.042)


func _paint_rectangle(center: Vector3, width: float, depth: float) -> void:
	var east := Vector3.RIGHT * width * 0.5
	var north := Vector3.FORWARD * depth * 0.5
	_quad(center - east - north, center + east - north, center + east + north, center - east + north, PAD_MARK)


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	_paint_vertices.append_array(PackedVector3Array([a, b, c, a, c, d]))
	for vertex in range(6):
		_paint_colors.append(color)


func _attach_lights() -> void:
	if _light_positions.is_empty():
		return
	_light_material = ShaderMaterial.new()
	_light_material.shader = LIGHT_SHADER
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	quad.material = _light_material
	var instances := MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_colors = true
	instances.use_custom_data = true
	instances.mesh = quad
	instances.instance_count = _light_positions.size()
	var bounds := AABB(_light_positions[0], Vector3.ZERO)
	for index in range(_light_positions.size()):
		var point: Vector3 = _light_positions[index]
		instances.set_instance_transform(index, Transform3D(Basis.IDENTITY, point))
		instances.set_instance_custom_data(index, _light_data[index])
		instances.set_instance_color(index, _light_colors[index])
		bounds = bounds.expand(point)
	# Camera-facing sprites can grow outside the original unit mesh.
	instances.custom_aabb = bounds.grow(75.0)
	var group := MultiMeshInstance3D.new()
	group.name = "Rooftop beacons and pad lamps"
	group.multimesh = instances
	group.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(group)


func _attach_paint() -> void:
	if _paint_vertices.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _paint_vertices
	arrays[Mesh.ARRAY_COLOR] = _paint_colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	var group := MeshInstance3D.new()
	group.name = "Rooftop landing marks"
	group.mesh = mesh
	group.material_override = paint
	group.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(group)
