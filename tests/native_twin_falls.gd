extends SceneTree
## Geometry-only fixture against a read-only Meridian survey. No game or backend.
## godot --headless --path native --script ../tests/native_twin_falls.gd -- <absolute-path-to-initial-world.json>

const City = preload("res://world/meridian_world.gd")
const Falls = preload("res://world/vaderland_twin_falls.gd")
var city := City.new()
var failures: Array[String] = []


func check(ok: bool, note: String) -> void:
	if not ok:
		failures.append(note)


func point(pair: Array) -> Vector2:
	return Vector2(pair[0], pair[1])


func check_feeders(stream: Dictionary) -> void:
	var paths := Falls.headwater_paths(stream)
	check(paths.size() == 3, "three feeders")
	for i in paths.size():
		var path: Array = paths[i].points
		var z := city._height_at(point(path[0]))
		check(z > 1500.0, "source above snowline")
		check(paths[i].widths_m.size() == path.size(), "one width for each station")
		if i == 0:
			check(point(path[-1]) == point(stream.points[0]), "main outlet aligns with stream")
			check(paths[i].widths_m[-1] == stream.width_m, "same width at outlet")
		else:
			check(path[-1] in paths[0].points, "tributary meets trunk")
		var worst_rise := 0.0
		for j in range(1, path.size()):
			var a := point(path[j - 1])
			var b := point(path[j])
			var samples := ceili(a.distance_to(b) * 4.0)
			for k in range(1, samples + 1):
				var next := city._height_at(a.lerp(b, float(k) / samples))
				worst_rise = maxf(worst_rise, next - z)
				z = next
		check(worst_rise < 0.001, "uphill section in tributary %d" % i)
		print("Feeder ", i, " max rise per 25 cm ", worst_rise, " m")


func check_trail(stream: Dictionary, obstacles: Array) -> void:
	var trail := Falls.bank_route(stream)
	var points: Array = trail.points
	var length := 0.0
	var gap := INF
	var grade := 0.0
	var crossfall := 0.0
	var max_angle := 0.0
	var prev := Vector2.ZERO
	var half_width := float(trail.width_m) * 0.5
	for i in range(1, points.size()):
		var a := point(points[i - 1])
		var b := point(points[i])
		var down := a.direction_to(b)
		var lateral := Vector2(-down.y, down.x)
		length += a.distance_to(b)
		if i == 1:
			check(is_equal_approx(length, float(trail.start_gate_m)), "gate after staging")
			check(absf(rad_to_deg(atan2(down.x, down.y)) - 145.677) < 0.01, "staging bearing")
		else:
			max_angle = maxf(max_angle, absf(rad_to_deg(down.angle_to(prev))))
		prev = down
		for k in ceili(a.distance_to(b) * 4.0):
			var mid := a + down * (0.25 * k)
			for side: float in [-1.0, 0.0, 1.0]:
				var here := mid + lateral * half_width * side
				var z := city._height_at(here)
				grade = maxf(grade, absf(city._height_at(here + 0.25 * down) - z) * 4.0)
				crossfall = maxf(crossfall, absf(city._height_at(here + 0.25 * lateral) - z) * 4.0)
			for j in range(maxi(0, i - 4), i + 2):
				var near := Geometry2D.get_closest_point_to_segment(mid, point(stream.points[j]), point(stream.points[j + 1]))
				gap = minf(gap, mid.distance_to(near) - half_width - stream.width_m * 0.5)
	print("Trail ", length, " m. Wet margin ", gap, " m. Grade ", grade, " crossfall ", crossfall, " max turn ", max_angle)
	check(absf(length - 2176.39) < 0.05 and max_angle < 4.6, "trail length or bend")
	check(gap > 2.9 and grade < 0.083 and crossfall < 0.125, "dry and graded trail")
	check(point(points[-1]).distance_to(point(stream.points[141])) > 100.0, "runout before first cliff")
	var bounds := Rect2(point(points[0]), Vector2.ZERO)
	for row: Array in points:
		bounds = bounds.expand(point(row))
	var clearance := INF
	for item: Dictionary in obstacles:
		var centre := point(item.center)
		var radius := point(item.half).length()
		if not bounds.grow(half_width + radius + 32.0).has_point(centre):
			continue
		for i in range(1, points.size()):
			var close := Geometry2D.get_closest_point_to_segment(centre, point(points[i - 1]), point(points[i]))
			clearance = minf(clearance, close.distance_to(centre) - radius - half_width)
	print("Conservative obstacle margin ", clearance, " m")
	check(clearance > 10.0, "obstacle near trail")


func check_geometry(data: Dictionary) -> void:
	var falls := Falls.new()
	var draper := func(lift: float) -> City.CourseRibbon:
		return City.CourseRibbon.new(city._half, city._step, city._grid - 1, city._height_at, lift)
	var stats := falls.build(data, city._height_at, draper)
	check(stats.twin_falls_curtains == 2 and stats.twin_falls_route_points == 474, "survey retained")
	check(stats.twin_falls_feeder_triangles > 0 and stats.twin_falls_feeder_rocks > 0, "new bed and stone")
	var wet: MeshInstance3D = falls.get_node("Twin Falls wet bed")
	var verts: PackedVector3Array = wet.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var error := 0.0
	for v in verts:
		error = maxf(error, absf(v.y - city.terrain_height_at(v) - Falls.WET_BED_OFFSET_M))
	check(error < 0.001, "water draped on exact terrain facets")
	print("Wet bed max lift error ", error, " m")
	var ledge: MeshInstance3D = falls.get_node("Twin Falls channel stone")
	var rock: PackedVector3Array = ledge.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var low := INF
	var high := -INF
	for v in rock:
		var relief := v.y - city.terrain_height_at(v)
		low = minf(low, relief)
		high = maxf(high, relief)
	check(low < 0.0 and high > 0.0 and high < 0.581, "stone intersects bed and remains low relief")
	print("Embedded channel relief ", low, " to ", high, " m")
	falls.free()


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not FileAccess.file_exists(args[0]):
		printerr("Pass a Meridian initial-world.json after --")
		city.free()
		quit(2)
		return
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	city._heights = data.heights_m
	city._grid = city._heights.size()
	city._half = data.half_m
	city._step = 2.0 * city._half / (city._grid - 1)
	var stream: Dictionary = data.vaderland.streams[0]
	check(Falls.bank_route({}).is_empty() and Falls.headwater_paths({}).is_empty(), "unrelated survey")
	check_feeders(stream)
	check_trail(stream, data.obstacles)
	check_geometry(data)
	city.free()
	print("Twin Falls geometry failures ", failures)
	quit(0 if failures.is_empty() else 1)
