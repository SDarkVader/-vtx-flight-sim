extends RefCounted
## The harbour keeps the survey's shoreline, island rings and optical depth.

const WATER_SHADER := preload("res://world/vaderland_water.gdshader")
const RELIEF := preload("res://world/surface_textures/relief-market.png")
const RACE_FLOW := preload("res://world/surface_textures/lantern-flow.png")
const DAY_SKY := preload("res://world/facade_textures/sky-day.webp")
const NIGHT_SKY := preload("res://world/environment_textures/sky-night.webp")


static func material(harbour: Dictionary, map_span: float, night_amount: float) -> ShaderMaterial:
	var chart: Dictionary = harbour["layout"]
	var origin: Array = harbour["origin"]
	var metres := Vector2(chart["width"], chart["height"])
	var water := ShaderMaterial.new()
	water.shader = WATER_SHADER
	water.set_shader_parameter("relief", RELIEF)
	water.set_shader_parameter("race_flow", RACE_FLOW)
	water.set_shader_parameter("sky_day", DAY_SKY)
	water.set_shader_parameter("sky_night", NIGHT_SKY)
	water.set_shader_parameter("harbour_chart", Vector4(origin[0], -origin[1], metres.x, metres.y))
	water.set_shader_parameter("islands", _island_mask(chart.get("islands", []), metres))
	water.set_shader_parameter("map_span", map_span)
	water.set_shader_parameter("night_amount", night_amount)
	return water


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
