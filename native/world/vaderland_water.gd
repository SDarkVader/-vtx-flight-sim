extends RefCounted
## The harbour keeps the survey's shoreline, island rings and optical depth.

const WATER_SHADER := preload("res://world/vaderland_water.gdshader")
const PIER_SHADER := preload("res://world/vaderland_pier.gdshader")
const PIER_STRIP_HEIGHT := 7.94
const PIER_STRIP_COLOR := Vector3(0.67, 0.32, 0.069)
const REFLECTION_REACH := 76.0
const MAX_REFLECTORS := 12
const RACE_FLOW := preload("res://world/surface_textures/lantern-flow.png")
const DAY_SKY := preload("res://world/facade_textures/sky-day.webp")
const NIGHT_SKY := preload("res://world/environment_textures/sky-night.webp")


static func material(harbour: Dictionary, boundary: PackedVector2Array, heights: Array,
		half: float, night_amount: float, piers: Dictionary) -> ShaderMaterial:
	var chart: Dictionary = harbour["layout"]
	var origin: Array = harbour["origin"]
	var metres := Vector2(chart["width"], chart["height"])
	var water := ShaderMaterial.new()
	water.shader = WATER_SHADER
	water.set_shader_parameter("race_flow", RACE_FLOW)
	water.set_shader_parameter("sky_day", DAY_SKY)
	water.set_shader_parameter("sky_night", NIGHT_SKY)
	water.set_shader_parameter("harbour_chart", Vector4(origin[0], -origin[1], metres.x, metres.y))
	water.set_shader_parameter("islands", _island_mask(chart.get("islands", []), metres))
	_bind_water_bed(water, boundary, heights, half)
	_bind_pier_reflections(water, piers, float(harbour["waterLevelM"]))
	water.set_shader_parameter("night_amount", night_amount)
	return water


static func finished_piers(harbour: Dictionary, vaderland: Dictionary) -> Dictionary:
	var selected := {}
	for id: String in vaderland.get("landing", {}).get("chart_structures", []):
		selected[id] = "deck-" + id
	for pair: Array in vaderland.get("lantern_marina", {}).get("dock_finishes", []):
		selected[pair[0]] = pair[1]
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


static func pier_material(night_amount: float) -> ShaderMaterial:
	var finish := ShaderMaterial.new()
	finish.shader = PIER_SHADER
	finish.set_shader_parameter("strip_height", PIER_STRIP_HEIGHT)
	finish.set_shader_parameter("strip_color", PIER_STRIP_COLOR)
	finish.set_shader_parameter("night_amount", night_amount)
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


static func _bind_water_bed(water: ShaderMaterial, boundary: PackedVector2Array,
		heights: Array, half: float) -> void:
	var last := heights.size() - 1
	var spacing := 2.0 * half / float(last)
	var bounds := Rect2(boundary[0], Vector2.ZERO)
	for point in boundary:
		bounds = bounds.expand(point)
	var start := Vector2i(
		clampi(floori((bounds.position.x + half) / spacing), 0, last - 1),
		clampi(floori((bounds.position.y + half) / spacing), 0, last - 1))
	var finish := Vector2i(
		clampi(ceili((bounds.end.x + half) / spacing), start.x + 1, last),
		clampi(ceili((bounds.end.y + half) / spacing), start.y + 1, last))
	var size := finish - start + Vector2i.ONE
	var values := PackedFloat32Array()
	values.resize(size.x * size.y)
	for row in range(size.y):
		var source: Array = heights[start.y + row]
		for col in range(size.x):
			values[row * size.x + col] = float(source[start.x + col])
	var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RF, values.to_byte_array())
	water.set_shader_parameter("bed_elevation", ImageTexture.create_from_image(image))
	water.set_shader_parameter("bed_grid", Vector3(start.x * spacing - half, start.y * spacing - half, 1.0 / spacing))


static func _island_mask(islands: Array, metres: Vector2) -> ImageTexture:
	var size := Vector2i(1024, maxi(1, roundi(metres.y * 1024.0 / metres.x)))
	var mask := Image.create_empty(size.x, size.y, false, Image.FORMAT_R8)
	var scale := Vector2(size) / metres
	for island: Dictionary in islands:
		var ring := PackedVector2Array()
		var low := size.y
		var high := 0
		for point: Array in island.get("ring", []):
			var pixel := Vector2(point[0], point[1]) * scale
			ring.append(pixel)
			low = mini(low, floori(pixel.y))
			high = maxi(high, ceili(pixel.y))
		for row in range(maxi(0, low), mini(size.y, high)):
			var crossings := PackedFloat32Array()
			var mid := float(row) + 0.5
			for index in range(ring.size()):
				var a := ring[index]
				var b := ring[(index + 1) % ring.size()]
				if (a.y > mid) != (b.y > mid):
					crossings.append(lerpf(a.x, b.x, (mid - a.y) / (b.y - a.y)))
			crossings.sort()
			for i in range(0, crossings.size() - 1, 2):
				var start := clampi(ceili(crossings[i] - 0.5), 0, size.x)
				var end := clampi(ceili(crossings[i + 1] - 0.5), 0, size.x)
				if end > start:
					mask.fill_rect(Rect2i(start, row, end - start, 1), Color.WHITE)
	return ImageTexture.create_from_image(mask)
