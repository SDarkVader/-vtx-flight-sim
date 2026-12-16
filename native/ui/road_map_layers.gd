extends RefCounted
## Surveyed map geometry from Road's tactical-minimap and harbour-map renderers.

const Stages := preload("res://world/meridian_stages.gd")
const MeridianLinks = preload("res://world/meridian_links.gd")
const MeridianStreets = preload("res://world/meridian_streets.gd")
const BASE_WORLD_HASH := "3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed"
const BACKGROUND := Color("#0b1725")
const WATER := Color("#0c4b71")
const SHORE := Color("#68b5d8")
const GRID := Color(150.0 / 255.0, 195.0 / 255.0, 180.0 / 255.0, 0.08)
const BUILDING := Color("#8296a7")
const RUNWAY := Color("#f4e2b7")
const TEXT := Color("#f6eed7")
const TEXT_OUTLINE := Color("#06131f")
const STREET_COLORS := {
	"viaduct": Color("#edb770"), "express": Color("#b99acb"), "boulevard": Color("#b9a48b"),
	"lane": Color("#706e65"), "cycleway": Color("#a38471"),
}
const OVERVIEW_PLACES := ["F01 freight", "Outer West", "Outer East", "Vaderland VTX", "Meridian Exchange", "Twin Falls", "Sound Crossing",
	"Lantern Gallery", "Proving grounds", "Sunset Circuit", "Crown Viaduct", "Crown Terrace"]

var terrain: Texture2D
var bounds := Rect2()
var runway := Rect2()
var runway_names := PackedStringArray()
var _lake := Rect2()
var _shoreline := PackedVector2Array()
var _islands: Array[Dictionary] = []
var _paths: Array[Dictionary] = []
var _buildings: Array[Rect2] = []
var _piers: Array[Dictionary] = []
var _labels: Array[Dictionary] = []


func configure(world: Dictionary) -> void:
	terrain = null
	bounds = Rect2()
	runway = Rect2()
	runway_names.clear()
	_lake = Rect2()
	_shoreline.clear()
	_islands.clear()
	_paths.clear()
	_buildings.clear()
	_piers.clear()
	_labels.clear()
	var half: float = world.get("half_m", 0.0)
	if not is_finite(half) or half <= 0.0:
		return
	bounds = Rect2(Vector2(-half, -half), Vector2(half, half) * 2.0)
	terrain = _terrain_texture(world.get("heights_m", []))
	var lake: Dictionary = world.get("water", {})
	if lake.has_all(["x", "y", "half_x", "half_y"]):
		_lake = Rect2(Vector2(lake.x - lake.half_x, -lake.y - lake.half_y), Vector2(lake.half_x, lake.half_y) * 2.0)
	_build_harbour(world.get("harbour", {}))
	var land: Dictionary = world.get("vaderland", {})
	var surveyed := _has_vaderland_33_layout(world, land)
	for trial: Dictionary in land.get("air_trials", []):
		var gates: Array = trial.get("gates", [])
		_trace(gates.map(func(gate: Dictionary) -> Array: return gate.get("center", [])), 2.0,
			Color("#ffb771") if trial.get("name") == "Parallax Thread" else Color("#8debfa"), true)
	for stream: Dictionary in land.get("streams", []):
		_trace(stream.get("points", []), float(stream.get("width_m", 4.0)), Color("#68b7cf"))
	for road: Dictionary in land.get("routes", []):
		var name := str(road.get("name", ""))
		if surveyed and ((name.begins_with("North street ") and name.trim_prefix("North street ").is_valid_int()) \
				or (name.begins_with("Terrace ") and name.trim_prefix("Terrace ").is_valid_int())):
			continue
		_street(road)
	if surveyed:
		for road: Dictionary in MeridianStreets.ROUTES:
			_street(road)
		for link: Dictionary in MeridianLinks.for_survey(world.get("id", ""), world.get("displayed_world_sha256", "")):
			_street(link)
		_build_alpine()
	if world.get("id") in ["vaderland-33-playgrounds", "vaderland-33-proving-east-access", "vaderland-33-loop-approaches", "vaderland-33-meridian"]:
		for route: Dictionary in land.get("cathedral_speedway", {}).get("routes", []):
			if route.get("startable", false):
				_trace(route.get("points", []), float(route.get("width_m", 4)), Color.from_string(str(route.get("color", "")), Color("#d4af84")), false, bool(route.get("closed", false)))
		var cirque: Dictionary = land.get("cirque_stage", {})
		_trace(cirque.get("airborne_profile", []), 2.0, Color("#add5d8"), true)
		var dry_bench: Dictionary = cirque.get("local_access", {}).get("dry_bench", {})
		_trace(dry_bench.get("centreline", []), float(dry_bench.get("width_m", 4.0)), Color("#e2c68e"))
	for item: Dictionary in world.get("obstacles", []):
		var pier: bool = item.get("role") == "avenue-arch" and item.get("part") == "pier"
		if (item.get("role") == "architecture" or pier) and _coordinate(item.get("center")) and _coordinate(item.get("half")):
			var center := _point(item.center)
			var extents := Vector2(item.half[0], item.half[1])
			_buildings.append(Rect2(center - extents, extents * 2.0))
	var airfield: Dictionary = world.get("runway", {})
	if airfield.has_all(["x0", "x1", "yc", "width"]):
		var width := float(airfield.width)
		runway = Rect2(Vector2(airfield.x0, -airfield.yc - width * 0.5), Vector2(airfield.x1 - airfield.x0, width))
		runway_names = str(airfield.get("id", "")).split("/", false)
	for arch: Dictionary in land.get("meridian_entrance", {}).get("arches", []):
		_labels.append({"name": "Meridian Gate %d" % int(arch.index), "point": _point(arch.center), "overview": false})
	var alpine: Dictionary = land.get("meridian_alpine", {})
	if not alpine.is_empty():
		_trace_widths(alpine.points, alpine.widths_m, Color("#f6bf65"))
		_trace(alpine.original, 8., Color("#f6bf65"))
		for bore: Dictionary in alpine.tunnels:
			_trace(alpine.points.slice(int(bore.first), int(bore.last)+1), 4., Color("#2d5367"), true)
		for gap: Dictionary in alpine.gaps:
			_trace_widths(alpine.points.slice(int(gap.first), int(gap.last)+1),
				alpine.widths_m.slice(int(gap.first), int(gap.last)+1), STREET_COLORS.viaduct)
		for check: Dictionary in alpine.checkpoints:
			var index := int(check.index)
			if index >= 0 and index < Stages.STATIONS.size() and check.has("yaw_rad"):
				var bay := Stages.cargo_bay(check)
				_labels.push_front({"name": Stages.STATIONS[index], "point": Vector2(bay.x, -bay.y), "overview": true, "icon": "freight"})
	for course: Dictionary in Stages.courses(land):
		_labels.append({"name": course.name + " start", "point": _point(course.start), "overview": true, "icon": "start"})
	if runway.has_area():
		_labels.append({"name": "Runway " + "/".join(runway_names), "point": runway.get_center(), "overview": true, "icon": "runway"})
	var bridge: Dictionary = land.get("meridian_crossing",{})
	if bridge.has_all(["points","widths_m","crossing_xy"]):
		_trace_widths(bridge.points, bridge.widths_m, STREET_COLORS.viaduct)
		_labels.append({"name": "Exchange flyover", "point":_point(bridge.crossing_xy), "overview":false})
	for place: Dictionary in land.get("places", []):
		var name: String = place.get("name", "")
		if name == "F01 freight" and not alpine.is_empty():
			continue
		if _coordinate(place.get("point")) and not name.is_empty():
			_labels.append({"name": name, "point": _point(place.point), "overview": name in OVERVIEW_PLACES, "icon": _landmark_icon(name)})


func draw_geometry(map: Control, view: Rect2, origin: Vector2, metres_to_pixels: float, interval: float) -> void:
	map.draw_rect(Rect2(Vector2.ZERO, map.size), BACKGROUND)
	if not bounds.has_area():
		return
	map.draw_set_transform(origin, 0.0, Vector2.ONE * metres_to_pixels)
	if terrain != null:
		map.draw_texture_rect(terrain, bounds, false)
	if _lake.intersects(view):
		map.draw_rect(_lake, WATER)
		map.draw_rect(_lake, SHORE, false, 1.0 / metres_to_pixels)
	if not _shoreline.is_empty():
		map.draw_colored_polygon(_shoreline, WATER)
		for island: Dictionary in _islands:
			if not island.bounds.intersects(view):
				continue
			if terrain != null:
				map.draw_polygon(island.points, PackedColorArray([Color.WHITE]), island.uv, terrain)
			else:
				map.draw_colored_polygon(island.points, BACKGROUND)
			map.draw_polyline(island.outline, SHORE, 0.7 / metres_to_pixels, true)
		var coastline := _shoreline.duplicate()
		coastline.append(_shoreline[0])
		map.draw_polyline(coastline, SHORE, 0.9 / metres_to_pixels, true)
	var x := ceilf(view.position.x / interval) * interval
	while x < view.end.x:
		map.draw_line(Vector2(x, view.position.y), Vector2(x, view.end.y), GRID, 1.0 / metres_to_pixels)
		x += interval
	var y := ceilf(view.position.y / interval) * interval
	while y < view.end.y:
		map.draw_line(Vector2(view.position.x, y), Vector2(view.end.x, y), GRID, 1.0 / metres_to_pixels)
		y += interval
	for path: Dictionary in _paths:
		if not path.bounds.intersects(view):
			continue
		var width := maxf(path.width, 0.75 / metres_to_pixels)
		if path.dashed:
			for index in range(1, path.points.size()):
				map.draw_dashed_line(path.points[index - 1], path.points[index], path.color, width, 4.0 / metres_to_pixels, true, true)
		else:
			map.draw_polyline(path.points, path.color, width, true)
	for footprint: Rect2 in _buildings:
		if footprint.intersects(view) and footprint.size.length_squared() * metres_to_pixels * metres_to_pixels >= 1.0:
			map.draw_rect(footprint, BUILDING)
	for pier: Dictionary in _piers:
		if view.has_point(pier.center):
			map.draw_set_transform(origin + pier.center * metres_to_pixels, pier.angle, Vector2.ONE * metres_to_pixels)
			map.draw_rect(Rect2(-pier.size * 0.5, pier.size), Color("#c1ad88"))
	map.draw_set_transform(origin, 0.0, Vector2.ONE * metres_to_pixels)
	if runway.has_area():
		var width := maxf(runway.size.y + 8.0, 1.6 / metres_to_pixels)
		var center := runway.get_center()
		map.draw_line(Vector2(runway.position.x, center.y), Vector2(runway.end.x, center.y), RUNWAY, width, true)
		if runway.size.y * metres_to_pixels >= 5.0:
			map.draw_line(Vector2(runway.position.x, center.y), Vector2(runway.end.x, center.y), Color("#51514e"), runway.size.y)
			map.draw_dashed_line(Vector2(runway.position.x + 36.0, center.y), Vector2(runway.end.x - 36.0, center.y), RUNWAY, 0.8 / metres_to_pixels, 14.0, false)
	map.draw_set_transform(Vector2.ZERO)


static func _landmark_icon(name: String) -> String:
	var key := name.to_lower()
	if "start" in key or "circuit" in key or "race" in key:
		return "start"
	if "marina" in key or "harbour" in key or "falls" in key:
		return "dock"
	if "crossing" in key or "viaduct" in key:
		return "bridge"
	if "tower" in key or "exchange" in key or "plaza" in key:
		return "tower"
	return "survey"


static func _symbol(map: Control, point: Vector2, icon: String) -> void:
	var ink := Color("#84e6f1")
	map.draw_circle(point, 5.0, TEXT_OUTLINE, true, -1, true)
	match icon:
		"start":
			map.draw_colored_polygon(PackedVector2Array([point+Vector2(-2,-3), point+Vector2(4,0), point+Vector2(-2,3)]), Color("#a5edaf"))
		"freight":
			map.draw_rect(Rect2(point - Vector2(3,3), Vector2(6,6)), Color("#ffc06c"), false, 1.5, true)
			map.draw_line(point - Vector2(1.5,0), point + Vector2(1.5,0), Color("#ffc06c"), 1.0)
		"tower":
			map.draw_polyline(PackedVector2Array([point+Vector2(-3,3),point+Vector2(0,-4),point+Vector2(3,3)]), ink, 1.6, true)
		"runway", "bridge":
			for offset in [-2,2]:
				map.draw_line(point+Vector2(-3,offset), point+Vector2(3,offset), RUNWAY, 1.5, true)
		"dock":
			map.draw_arc(point+Vector2(0,-1), 3, 0, PI, 9, ink, 1.5, true)
			map.draw_line(point-Vector2(0,3),point+Vector2(0,2),ink,1.0)
		_:
			map.draw_circle(point, 2.4, ink, true, -1, true)


func draw_place_names(map: Control, origin: Vector2, metre_scale: float, exclusions: Array[Rect2]) -> void:
	var display := Rect2(Vector2(3,3), map.size - Vector2(6,6))
	var text_size := 12 if map.size.x >= 380 else 10
	var font := map.get_theme_default_font()
	var visible: Array[Dictionary] = []
	# Mark surveyed positions first. Names can move or disappear, never the marker.
	for overview: bool in [true, false]:
		if not overview and metre_scale < 0.032:
			continue
		for entry: Dictionary in _labels:
			if entry.overview != overview:
				continue
			var point: Vector2 = (origin + entry.point * metre_scale).round()
			var symbol := Rect2(point - Vector2(5,5), Vector2(10,10))
			if not display.encloses(symbol) or exclusions.any(func(other: Rect2) -> bool: return other.intersects(symbol)):
				continue
			_symbol(map, point, entry.get("icon", "survey"))
			exclusions.append(symbol)
			visible.append({"point": point, "name": entry.name, "major": overview})
	for item: Dictionary in visible:
		var size := text_size if item.major else text_size - 1
		var span := font.get_string_size(item.name, HORIZONTAL_ALIGNMENT_LEFT, -1, size).ceil()
		var point: Vector2 = item.point
		for direction: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
			var corner := (point + direction * (span * 0.5 + Vector2(8,8)) - span * 0.5).round()
			var label := Rect2(corner, span).grow(2)
			if not display.encloses(label) or exclusions.any(func(other: Rect2) -> bool: return other.intersects(label)):
				continue
			exclusions.append(label)
			var baseline := corner + Vector2(0, ceilf(font.get_ascent(size)))
			map.draw_string_outline(font, baseline, item.name, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 3, TEXT_OUTLINE)
			map.draw_string(font, baseline, item.name, HORIZONTAL_ALIGNMENT_LEFT, -1, size, TEXT if item.major else Color("#c1d9e8"))
			break


func on_harbour_water(east_north: Vector2) -> bool:
	# Use the same shoreline and holes the player sees. The harbour worker
	# still has to accept the whole hull, including dock and craft clearance.
	var point := Vector2(east_north.x, -east_north.y)
	if _shoreline.size() < 3 or not Geometry2D.is_point_in_polygon(point, _shoreline):
		return false
	for island: Dictionary in _islands:
		if island.bounds.has_point(point) and Geometry2D.is_point_in_polygon(point, island.points):
			return false
	return true


func _build_harbour(harbour: Dictionary) -> void:
	var layout: Dictionary = harbour.get("layout", {})
	if not _coordinate(harbour.get("origin")) or not layout.has("outer"):
		return
	var center := _point(harbour.origin)
	_shoreline = _ring(layout.get("outer", []), center)
	for island: Dictionary in layout.get("islands", []):
		var points := _ring(island.get("ring", []), center)
		if points.size() < 3:
			continue
		var uv := PackedVector2Array()
		for point: Vector2 in points:
			uv.append((point - bounds.position) / bounds.size)
		var outline := points.duplicate()
		outline.append(points[0])
		_islands.append({"points": points, "outline": outline, "uv": uv, "bounds": _extent(points)})
	for route: Dictionary in layout.get("routes", []):
		_trace_map(_ring(route.get("points", []), center), 2.0, Color("#a4ddd2"), true)
	for race: Dictionary in harbour.get("races", []):
		_trace(race.get("points", []), 2.0, Color.from_string(str(race.get("colour", "")), Color("#ffb05f")), true)
	var trial: Dictionary = harbour.get("timeTrial", {})
	_trace(trial.get("points", []), 2.0, Color("#81e6ee"), true)
	_trace(harbour.get("accessPath", []), 4.0, Color("#d8c0a2"))
	for path: Dictionary in harbour.get("docks", {}).get("access", []):
		_trace_map(_ring(path.get("points", []), center), float(path.get("width", 4.0)), Color("#c1ad88"))
	for pier: Dictionary in harbour.get("docks", {}).get("piers", []):
		if _coordinate(pier.get("center")) and pier.has_all(["length", "width", "heading"]):
			var coordinates: Array = pier.center
			_piers.append({"center": center + Vector2(coordinates[0], coordinates[1]),
				"size": Vector2(pier.length, pier.width), "angle": float(pier.heading)})
	for mark: Dictionary in layout.get("landmarks", []):
		if mark.get("kind") in ["marina", "harbour", "landing", "cargo", "dock"] and mark.has_all(["x", "y", "name"]):
			_labels.append({"name": mark.name, "point": center + Vector2(mark.x, mark.y), "overview": false, "icon": "dock"})


func _build_alpine() -> void:
	_trace(ALPINE_ACCESS, 12.0, Color("#e7bd7a"))
	for route: Dictionary in ALPINE_ROUTES:
		var color := Color.from_string(str(route.get("color", "")), Color("#c4d3e2"))
		_trace(route.points, 12.0, color, route.get("kind") != "descent")
	for zone: Dictionary in ALPINE_ZONES:
		var point := _point(zone.point)
		_labels.append({"name": zone.name, "point": point, "overview": true})


func _street(road: Dictionary) -> void:
	var fallback: Color = STREET_COLORS.get(road.get("kind"), Color("#868988"))
	_trace(road.get("points", []), float(road.get("width_m", 4.0)), Color.from_string(str(road.get("edge_color", "")), fallback))


func _trace_widths(points: Array, widths: Array, ink: Color) -> void:
	# Equal-width runs share one polyline. At a taper, never advertise
	# more usable width than the narrower of its surveyed ends.
	if points.size() != widths.size() or points.size() < 2:
		return
	var start := 0
	var width := minf(widths[0], widths[1])
	for i in range(1, points.size() - 1):
		var next := minf(widths[i], widths[i+1])
		if not is_equal_approx(width, next):
			_trace(points.slice(start, i+1), width, ink)
			start = i
			width = next
	_trace(points.slice(start), width, ink)


func _trace(points: Array, width: float, color: Color, dashed := false, closed := false) -> void:
	var mapped := PackedVector2Array()
	for value: Variant in points:
		if _coordinate(value):
			mapped.append(_point(value))
	if closed and not mapped.is_empty() and mapped[0] != mapped[-1]:
		mapped.append(mapped[0])
	_trace_map(mapped, width, color, dashed)


func _trace_map(points: PackedVector2Array, width: float, color: Color, dashed := false) -> void:
	if points.size() > 1:
		_paths.append({"points": points, "bounds": _extent(points).grow(maxf(width, 5.0)),
			"width": width, "color": color, "dashed": dashed})


static func _extent(points: PackedVector2Array) -> Rect2:
	var rect := Rect2(points[0], Vector2.ZERO)
	for point: Vector2 in points:
		rect = rect.expand(point)
	return rect


static func _ring(raw: Array, center: Vector2) -> PackedVector2Array:
	# Harbour chart +Y is south. The map also has screen south as positive Y.
	var result := PackedVector2Array()
	for value: Variant in raw:
		if _coordinate(value):
			var point := center + Vector2(value[0], value[1])
			if result.is_empty() or result[-1] != point:
				result.append(point)
	if result.size() > 1 and result[0] == result[-1]:
		result.resize(result.size() - 1)
	return result


static func _coordinate(value: Variant) -> bool:
	return value is Array and value.size() >= 2 and _finite(value[0]) and _finite(value[1])


static func _finite(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func _point(point: Array) -> Vector2:
	return Vector2(float(point[0]), -float(point[1]))


static func _has_vaderland_33_layout(world: Dictionary, land: Dictionary) -> bool:
	if world.get("id") == "vaderland-33":
		return true
	if world.get("id") == "vaderland-33-meridian":
		return world.get("displayed_world_sha256") == "cf2d1224884f4222fb01713d0e73e8cb81709f92f4e4e11555be089bccb2b8bd"
	if world.get("id") == "vaderland-33-loop-approaches":
		return world.get("displayed_world_sha256") == "3246de7571f50e2af2fb7edaf41094db32ff590ca3ff6275e69efde70e85d607"
	if world.get("id") == "vaderland-33-proving-east-access":
		return world.get("displayed_world_sha256") == "cd77696c6b53276a1a63712acd3308ecc4e9f62c55c0b48d191f325465fa0fdf"
	var base: Dictionary = land.get("base_environment", {})
	return world.get("id") == "vaderland-33-playgrounds" and world.get("version") == "33.1-playgrounds-r1" \
		and base.get("id") == "vaderland-33" and base.get("version") == "33.1" and base.get("sha256") == BASE_WORLD_HASH


static func _terrain_texture(heights: Array) -> Texture2D:
	var side := heights.size()
	if side < 2:
		return null
	var image_size := mini(side, 801)
	var pixels := PackedByteArray()
	pixels.resize(image_size * image_size * 3)
	var at := 0
	for row in image_size:
		var north := roundi(float(image_size - 1 - row) * (side - 1) / (image_size - 1))
		var samples: Array = heights[north]
		var northwest: Array = heights[mini(north + 2, side - 1)]
		var southeast: Array = heights[maxi(north - 2, 0)]
		for col in image_size:
			var east := roundi(float(col) * (side - 1) / (image_size - 1))
			# VTX chart relief from the actual elevation grid.
			var shade := clampi(roundi(13.0 + sqrt(maxf(float(samples[east]), 0.0)) * 1.68), 9, 72)
			var relief := clampi(roundi((float(southeast[mini(east + 2, side - 1)]) - float(northwest[maxi(east - 2, 0)])) * 0.35), -22, 22)
			shade = maxi(6, shade + relief)
			pixels[at] = shade
			pixels[at + 1] = shade + 22
			pixels[at + 2] = shade + 34
			at += 3
	var image := Image.create_from_data(image_size, image_size, false, Image.FORMAT_RGB8, pixels)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


# These geographic paths and named zones are the Road alpine-layout.js survey.
const ALPINE_ACCESS := [[3956.75,992.98],[3900,948],[3845,893],[3865,840],[3920,810]]
const ALPINE_ZONES := [
	{"name":"East Ridge Ski Resort","point":[3920,810]},
	{"name":"High summit","point":[7060,4680]},
	{"name":"Northwest Cirque","point":[-7000,6450]},
	{"name":"Northeast Range","point":[6900,4800]},
	{"name":"Lantern Race crossing","point":[-660,-1944]},
]
const ALPINE_ROUTES := [
	{ "points": [
		[3920,810],[4170,1100],
	]},
	{ "points": [
		[4170,1100],[4600,1930],
	]},
	{ "points": [
		[4600,1930],[6240,3680],
	]},
	{ "points": [
		[6240,3680],[7060,4680],
	]},
	{"color":"#9be0af","kind":"descent", "points": [
		[4170,1100],[4110,1140],[4040,1200],[3975,1230],[3860,1200],[3770,1110],[3770,1000],[3780,905],
		[3858,850],[3920,810],
	]},
	{"color":"#8ccfff","kind":"descent", "points": [
		[4600,1930],[4500,1795],[4380,1630],[4270,1480],[4250,1350],[4160,1230],[4170,1100],
	]},
	{"color":"#c1d7ff","kind":"descent", "points": [
		[7060,4680],[7100,4740],[7060,4760],[7060,4780],[6980,4640],[7000,4600],[7000,4560],[7020,4540],
		[7040,4540],[7020,4520],[7020,4500],[7060,4520],[7000,4460],[7020,4460],[7000,4440],[6940,4420],
		[6940,4440],[6920,4420],[6920,4480],[6880,4440],[6880,4460],[6840,4440],[6860,4380],[6860,4360],
		[6840,4380],[6820,4340],[6800,4320],[6760,4300],[6740,4280],[6760,4280],[6800,4260],[6780,4260],
		[6880,4180],[6860,4180],[6820,4160],[6860,4140],[6840,4120],[6840,4060],[6860,4020],[6740,3820],
		[6720,3760],[6700,3720],[6660,3700],[6580,3680],[6560,3660],[6500,3660],[6400,3560],[6320,3680],
		[6240,3680],
	]},
	{"color":"#dd987a","kind":"descent", "points": [
		[7060,4680],[7080,4700],[7060,4720],[7060,4760],[7080,4820],[7080,4840],[7060,4840],[7020,4780],
		[7000,4720],[6960,4640],[6960,4620],[6980,4580],[6980,4560],[7020,4500],[7060,4520],[7080,4540],
		[7120,4600],[7200,4680],[7220,4720],[7240,4740],[7300,4780],[7320,4780],[7260,4680],[7260,4660],
		[7240,4620],[7260,4580],[7300,4540],[7320,4500],[7340,4480],[7380,4480],[7400,4460],[7420,4460],
		[7480,4420],[7480,4400],[7500,4340],[7540,4320],[7560,4280],[7560,4080],[7620,4040],[7660,3980],
		[7660,3960],[7640,3940],[7600,3860],[7540,3800],[7540,3780],[7580,3780],[7620,3760],[7660,3720],
		[7680,3660],[7720,3620],[7700,3560],[7680,3400],[7700,3400],
	]},
	{"color":"#ffe4b4","kind":"zipline", "points": [
		[4600,1930],[4170,1100],
	]},
	{"color":"#9ee8e6","kind":"zipline", "points": [
		[-660,-1944],[-300,-1944],
	]},
	{"color":"#e29980","kind":"descent", "points": [
		[-7000,6450],[-6870,6320],[-6670,6020],[-6350,5660],[-6010,5260],[-5670,4840],[-5350,4350],[-4760,3920],
	]},
	{"color":"#f6cf83","kind":"glider", "points": [
		[-7000,6450],[-6650,6200],[-6110,5820],[-5570,5160],[-5030,4510],[-4760,3920],
	]},
	{"color":"#e8ad90","kind":"base", "points": [
		[-7000,6450],[-6945,6402],[-6870,6320],[-6670,6020],[-6010,5260],[-4760,3920],
	]},
	{"color":"#c7a7fd","kind":"rocket", "points": [
		[6900,4800],[7020,4990],[6900,5390],[6460,5140],[6540,4690],[6900,4800],
	]},
]
