extends RefCounted
## The harbour keeps the survey's shoreline, island rings and optical depth.

const WATER_SHADER := preload("res://world/vaderland_water.gdshader")
const Waterfront := preload("res://world/vaderland_waterfront.gd")
const PIER_SHADER := preload("res://world/vaderland_pier.gdshader")
const PIER_STRIP_HEIGHT := 7.94
const PIER_STRIP_COLOR := Vector3(0.67, 0.32, 0.069)
const REFLECTION_REACH := 76.0
const MAX_REFLECTORS := 12
const SHORE_REACH := 140.0
const MAX_LANTERNS := 16
const RACE_FLOW := preload("res://world/surface_textures/lantern-flow.png")
const DAY_CITY := preload("res://world/facade_textures/avenue-reflection-day.webp")
const NIGHT_CITY := preload("res://world/facade_textures/avenue-reflection-night.webp")
const DAY_SKY := preload("res://world/facade_textures/sky-day.webp")
const NIGHT_SKY := preload("res://world/environment_textures/sky-night.webp")


static func contours(harbour: Dictionary, boundary: PackedVector2Array) -> Array[PackedVector2Array]:
	var chart: Dictionary = harbour["layout"]
	var origin: Array = harbour["origin"]
	var rings: Array[PackedVector2Array] = [boundary]
	for island: Dictionary in chart.get("islands", []):
		var ring := PackedVector2Array()
		for point: Array in island.get("ring", []):
			ring.append(Vector2(float(origin[0]) + float(point[0]), float(origin[1]) - float(point[1])))
		rings.append(ring)
	return rings


static func breakers(water: ShaderMaterial) -> ShaderMaterial:
	var foam := ShaderMaterial.new()
	foam.shader = preload("res://world/vaderland_wash.gdshader")
	foam.render_priority = 1
	for key in ["bed_elevation", "bed_grid", "sun_direction", "night_amount"]:
		foam.set_shader_parameter(key, water.get_shader_parameter(key))
	return foam


static func material(harbour: Dictionary, rings: Array[PackedVector2Array], heights: Array,
		half: float, night_amount: float, piers: Dictionary, obstacles: Array = [],
		sun_direction := Vector3(-0.89, 0.19, -0.46)) -> ShaderMaterial:
	var water := ShaderMaterial.new()
	water.shader = WATER_SHADER
	water.set_shader_parameter("race_flow", RACE_FLOW)
	water.set_shader_parameter("sky_day", DAY_SKY)
	water.set_shader_parameter("sky_night", NIGHT_SKY)
	water.set_shader_parameter("avenue_day", DAY_CITY)
	water.set_shader_parameter("avenue_night", NIGHT_CITY)
	water.set_shader_parameter("meridian_reflection", not piers.is_empty())
	_bind_water_bed(water, rings, heights, half)
	_bind_pier_reflections(water, piers, float(harbour["waterLevelM"]))
	if harbour.has("timeTrial"):
		_bind_gate_lights(water, obstacles)
	water.set_shader_parameter("sun_direction", sun_direction.normalized())
	water.set_shader_parameter("night_amount", night_amount)
	return water


static func _deck_ids(vaderland: Dictionary) -> Dictionary:
	var selected := {}
	for id: String in vaderland.get("landing", {}).get("chart_structures", []):
		selected[id] = "deck-" + id
	for pair: Array in vaderland.get("lantern_marina", {}).get("dock_finishes", []):
		selected[pair[0]] = pair[1]
	return selected


static func finished_piers(harbour: Dictionary, vaderland: Dictionary) -> Dictionary:
	var selected := _deck_ids(vaderland)
	var piers := {}
	if not harbour.has("origin"):
		return piers
	var origin: Array = harbour["origin"]
	for entry: Dictionary in harbour.get("docks", {}).get("piers", []):
		var id: String = entry["id"]
		if not selected.has(id):
			continue
		var local: Array = entry["center"]
		piers[selected[id]] = {
			"centre": Vector2(float(origin[0]) + float(local[0]), float(local[1]) - float(origin[1])),
			"half": Vector2(float(entry["length"]), float(entry["width"])) * 0.5,
			"axis": Vector2.from_angle(float(entry["heading"])),
		}
	return piers


static func attach_dock_details(parent: Node3D, harbour: Dictionary, vaderland: Dictionary,
		night_amount: float, obstacles: Array = []) -> Dictionary:
	# Match harbour.js's structure transforms, including the angled Lantern gangway.
	# Only replace the render meshes owned by the published deck finish list.
	var docks: Dictionary = harbour.get("docks", {})
	var origin: Array = harbour["origin"]
	var level := float(harbour["waterLevelM"])
	var base := Vector3(float(origin[0]), level, -float(origin[1]))
	var selected := _deck_ids(vaderland)
	var owned := {}
	var transforms := {}
	for path: Dictionary in docks.get("access", []):
		var points: Array = path["points"]
		for i in range(1, points.size()):
			var id := "%s-%d" % [path["id"], i - 1]
			if not selected.has(id):
				continue
			var a := Vector2(points[i - 1][0], points[i - 1][1])
			var b := Vector2(points[i][0], points[i][1])
			var axis := b - a
			if axis.is_zero_approx():
				continue
			var mid := (a + b) * 0.5
			var dims := Vector3(axis.length(), 1.2, float(path["width"]))
			var orientation := Basis(Vector3.UP, -axis.angle()) * Basis.from_scale(dims)
			transforms[selected[id]] = Transform3D(orientation, base + Vector3(mid.x, 0.6, mid.y))
	var registered := finished_piers(harbour, vaderland)
	for item: Dictionary in obstacles:
		var id: String = item.get("id", "")
		if item.get("role") != "dock" or item.get("kind") != "box" or not registered.has(id):
			continue
		var spec: Dictionary = registered[id]
		var dims := Vector3(2.0*spec.half.x, 1.2, 2.0*spec.half.y)
		var orientation := Basis(Vector3.UP, -spec.axis.angle()) * Basis.from_scale(dims)
		transforms[id] = Transform3D(orientation, Vector3(spec.centre.x, level+0.6, spec.centre.y))
	if not transforms.is_empty():
		var finish := ShaderMaterial.new()
		finish.shader = PIER_SHADER
		finish.set_shader_parameter("night_amount", night_amount)
		var shore := Waterfront.new()
		owned = shore.build(parent, transforms, obstacles, vaderland.get("lantern_marina", {}), finish, night_amount, level)
		parent.add_child(shore)
	_attach_berths(parent, docks.get("berths", []), base)
	return owned


static func _attach_berths(parent: Node3D, berths: Array, base: Vector3) -> void:
	if berths.is_empty():
		return
	# harbour.js RingGeometry(2, 2.6, 24), in a single batch at chart height.
	var marks := SurfaceTool.new()
	marks.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = Color("8ce3c8")
	ink.cull_mode = BaseMaterial3D.CULL_DISABLED
	marks.set_material(ink)
	for berth: Dictionary in berths:
		var center := base + Vector3(float(berth["x"]), 0.14, float(berth["y"]))
		for i in 24:
			var a := Vector3.RIGHT.rotated(Vector3.UP, TAU * i / 24.0)
			var b := Vector3.RIGHT.rotated(Vector3.UP, TAU * (i + 1) / 24.0)
			for offset: Vector3 in [a * 2.0, b * 2.0, a * 2.6, a * 2.6, b * 2.0, b * 2.6]:
				marks.add_vertex(center + offset)
	var rings := MeshInstance3D.new()
	rings.name = "Harbour berth markings"
	rings.mesh = marks.commit()
	rings.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(rings)


static func pier_material(_night_amount: float) -> StandardMaterial3D:
	# The exposed fingers are the engineering boxes from landscape.js. Match
	# their published finish without drawing coincident deck faces over them.
	var finish := StandardMaterial3D.new()
	finish.albedo_color = Color("635f61")
	finish.roughness = 0.72
	finish.metallic = 0.18
	return finish


static func _bind_pier_reflections(water: ShaderMaterial, piers: Dictionary, level: float) -> void:
	var gap := PIER_STRIP_HEIGHT - level
	if piers.is_empty() or gap <= 0.0 or gap >= 1.2:
		return
	var rects := PackedVector4Array()
	var axes := PackedVector2Array()
	rects.resize(MAX_REFLECTORS)
	axes.resize(MAX_REFLECTORS)
	var bounds := Rect2(piers.values()[0]["centre"], Vector2.ZERO)
	var index := 0
	for pier: Dictionary in piers.values():
		if index == MAX_REFLECTORS:
			break
		var centre: Vector2 = pier.centre
		var half: Vector2 = pier.half
		var axis: Vector2 = pier.axis
		var extent := axis.abs() * half.x + Vector2(-axis.y, axis.x).abs() * half.y
		bounds = bounds.expand(centre - extent).expand(centre + extent)
		rects[index] = Vector4(centre.x, centre.y, half.x, half.y)
		axes[index] = axis
		index += 1
	bounds = bounds.grow(REFLECTION_REACH)
	water.set_shader_parameter("pier_count", index)
	water.set_shader_parameter("pier_bounds", Vector4(bounds.position.x, bounds.position.y, bounds.end.x, bounds.end.y))
	water.set_shader_parameter("pier_faces", rects)
	water.set_shader_parameter("pier_axes", axes)
	water.set_shader_parameter("strip_height", PIER_STRIP_HEIGHT)
	water.set_shader_parameter("strip_color", PIER_STRIP_COLOR)


static func _bind_gate_lights(water: ShaderMaterial, obstacles: Array) -> void:
	var positions := PackedVector3Array()
	var colors := PackedVector3Array()
	positions.resize(MAX_LANTERNS)
	colors.resize(MAX_LANTERNS)
	var count := 0
	for obstacle: Dictionary in obstacles:
		if obstacle.get("role") != "race-mark" or not str(obstacle.get("id", "")).begins_with("sound-gate-"):
			continue
		var p: Array = obstacle.center
		var lamp := Color.from_string(obstacle.color, Color.WHITE).srgb_to_linear()
		positions[count] = Vector3(p[0], float(p[2]) + float(obstacle.half[2]) - 0.35, -float(p[1]))
		colors[count] = Vector3(lamp.r, lamp.g, lamp.b)
		count += 1
		if count == MAX_LANTERNS:
			break
	if count > 0:
		water.set_shader_parameter("gate_positions", positions)
		water.set_shader_parameter("gate_colors", colors)
		water.set_shader_parameter("gate_count", count)


# Road water-optics.js measures the shortest distance to each charted bank
# at the existing survey samples. Chart limits at the map edges are open sea.
static func _measure_ring(ring: PackedVector2Array, origin: Vector2, spacing: float,
		half: float, size: Vector2i, distances: PackedFloat32Array) -> void:
	var reach := SHORE_REACH / spacing
	var tolerance := spacing * 0.05
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		if (absf(absf(a.x) - half) < tolerance and absf(a.x - b.x) < tolerance) or (
				absf(absf(a.y) - half) < tolerance and absf(a.y - b.y) < tolerance):
			continue
		a = (a - origin) / spacing
		b = (b - origin) / spacing
		var tangent := b - a
		var length_sq := tangent.length_squared()
		if length_sq <= 0.0:
			continue
		var low := Vector2i((a.min(b) - Vector2.ONE * reach).floor()).max(Vector2i.ZERO)
		var high := Vector2i((a.max(b) + Vector2.ONE * reach).ceil()).min(size - Vector2i.ONE)
		for row in range(low.y, high.y + 1):
			var index := row * size.x + low.x
			for col in range(low.x, high.x + 1):
				var delta := Vector2(col, row) - a
				var along := clampf(delta.dot(tangent) / length_sq, 0.0, 1.0)
				distances[index] = minf(distances[index], (delta - tangent * along).length_squared())
				index += 1


static func _bind_water_bed(water: ShaderMaterial, rings: Array[PackedVector2Array],
		heights: Array, half: float) -> void:
	var last := heights.size() - 1
	var spacing := 2.0 * half / float(last)
	var boundary := rings[0]
	var bounds := Rect2(boundary[0], Vector2.ZERO)
	for point in boundary:
		bounds = bounds.expand(point)
	bounds = bounds.grow(SHORE_REACH)
	var start := Vector2i(
		clampi(floori((bounds.position.x + half) / spacing), 0, last - 1),
		clampi(floori((bounds.position.y + half) / spacing), 0, last - 1))
	var finish := Vector2i(
		clampi(ceili((bounds.end.x + half) / spacing), start.x + 1, last),
		clampi(ceili((bounds.end.y + half) / spacing), start.y + 1, last))
	var size := finish - start + Vector2i.ONE
	var origin := Vector2(start) * spacing - Vector2.ONE * half
	var distances := PackedFloat32Array()
	distances.resize(size.x * size.y)
	distances.fill((SHORE_REACH / spacing) * (SHORE_REACH / spacing))
	for ring in rings:
		_measure_ring(ring, origin, spacing, half, size, distances)
	var values := PackedFloat32Array()
	values.resize(size.x * size.y * 2)
	for row in range(size.y):
		var source: Array = heights[start.y + row]
		for col in range(size.x):
			var index := row * size.x + col
			values[index * 2] = float(source[start.x + col])
			values[index * 2 + 1] = sqrt(distances[index]) * spacing
	var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGF, values.to_byte_array())
	water.set_shader_parameter("bed_elevation", ImageTexture.create_from_image(image))
	water.set_shader_parameter("bed_grid", Vector3(origin.x, origin.y, 1.0 / spacing))
