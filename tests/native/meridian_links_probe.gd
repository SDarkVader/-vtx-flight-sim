extends SceneTree
## Offline street survey and ownership checks. Supplying a pinned approaches.json
## also checks the actual native street batches, lamp positions and obstacle boxes.

const Links = preload("res://world/meridian_links.gd")
const Streets = preload("res://world/meridian_streets.gd")
const Ownership = preload("res://world/meridian_road_ownership.gd")
const World = preload("res://world/meridian_world.gd")
const Layers = preload("res://ui/road_map_layers.gd")
const PLAY := "vaderland-33-playgrounds"
const LOOP := "vaderland-33-loop-approaches"
const GRADE := "vaderland-33-meridian"
const PINS := {
	GRADE: "87e5efad9a474439b34a5cbf09b2e939161e1e7b9663549b606f989e8d455193",
	PLAY: "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c",
	LOOP: "3246de7571f50e2af2fb7edaf41094db32ff590ca3ff6275e69efde70e85d607",
}
# Exact carriageway names and widths are independent of the generated links.
const EXPECTED := {
	"Station Cross": ["Archive Passage", "Foundry Court", 18],
	"Market Cross": ["Market Street", "Meridian Avenue", 24],
	"Exchange South": ["Archive Approach", "Merchant Mews", 17],
	"Glass Cross": ["Upper Market Fold", "Glass Court Rise", 19],
	"North Mews Link": ["North Mews Cut", "Upper Yard Crescent", 17],
	"West Arcade": ["Archive Passage", "Market Street", 14],
	"Storehouse Way": ["South Court Lane", "Exchange market street", 14],
	"Bell Approach": ["Circuit Quarter Link", "Bell Yard Street", 18],
	"Garden Link": ["Shelf Street", "Park Terrace Link", 17],
	"Orchard Cross": ["Lower Market Street", "Garden Cross Lane", 16],
}
# These two endpoint segments come from the runtime survey, outside Streets.ROUTES.
const END_SEGMENTS := {
	"Meridian Avenue": [[10.46, 1760], [9.23, 1840]],
	"Exchange market street": [[-384.2614625630415, 2246], [-305, 2246]],
}
const CROSSINGS := [["Station Cross", "West Arcade"], ["Station Cross", "Storehouse Way"],
	["Market Cross", "Storehouse Way"], ["Exchange South", "Storehouse Way"]]

var failures: Array[String] = []
var checks := 0
var city := World.new()
var owner := Ownership.new()
var alignments := {}
var route_indices := {}
var totals := {"joins": 0, "max_error_m": 0.0, "length_m": 0.0, "crossings": 0, "obstacles": 0}


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		push_error(message)


func check_chart(data: Dictionary, enabled: bool) -> void:
	var chart := Layers.new()
	chart.configure(data)
	for road: Dictionary in Links.ROUTES + Links.EXTENSIONS:
		var line := city._street_points(road)
		for i in line.size():
			line[i].y *= -1.0
		var count := 0
		for path: Dictionary in chart._paths:
			if path.points == line and path.width == road.width_m:
				count += 1
		var expected := int(enabled and (data.id == GRADE or EXPECTED.has(road.name)))
		check(count == expected, "%s chart expected %d copies of %s, found %d" % [data.id, expected, road.name, count])


func check_pins() -> void:
	check(Links.PINS == PINS, "Only the three supported pins may receive Meridian links")
	for id: String in PINS:
		var sample := {"id": id, "displayed_world_sha256": PINS[id], "version": "33.1-playgrounds-r1",
			"half_m": 8000, "vaderland": {"base_environment":
				{"id": "vaderland-33", "version": "33.1", "sha256": Layers.BASE_WORLD_HASH}}}
		check(Links.supports(id, PINS[id]), "Approved street overlay for " + id)
		check_chart(sample, true)
		sample.displayed_world_sha256 = PINS[LOOP if id == PLAY else PLAY]
		check(not Links.supports(id, sample.displayed_world_sha256), "Reject exchanged hash for " + id)
		check_chart(sample, false)
		check(not Links.supports("unknown", PINS[id]) and not Links.supports(id, ""), "Reject unknown ID and blank pin")
	check(not Links.supports("vaderland-33", Layers.BASE_WORLD_HASH), "Original Road remains untouched")
	check(not Links.supports("vaderland-33-proving-east-access",
		"cd77696c6b53276a1a63712acd3308ecc4e9f62c55c0b48d191f325465fa0fdf"), "Original east access remains untouched")


func check_clearance(road: Dictionary, vertices: PackedVector2Array, joins: PackedVector2Array, obstacles: Array) -> void:
	# The native miter vectors give the complete paved edge, including corners.
	var outline := PackedVector2Array()
	var bounds := Rect2(vertices[0], Vector2.ZERO)
	for side: float in [1.0, -1.0]:
		for i in vertices.size():
			var k := i if side > 0.0 else vertices.size() - 1 - i
			var corner: Vector2 = vertices[k] + joins[k] * (side * road.width_m * 0.5)
			outline.append(corner)
			bounds = bounds.expand(corner)
	check(not Geometry2D.triangulate_polygon(outline).is_empty(), road.name + " has a simple, nonfolded pavement")
	var blocked: Array[String] = []
	for obstacle: Dictionary in obstacles:
		var center := Vector2(obstacle.center[0], obstacle.center[1])
		var extent := Vector2(obstacle.half[0], obstacle.half[1]) + Vector2.ONE
		if not bounds.intersects(Rect2(center - extent, extent * 2), true):
			continue
		var diagonal := Vector2(extent.x, -extent.y)
		var box := PackedVector2Array([center - extent, center + diagonal, center + extent, center - diagonal])
		if not Geometry2D.intersect_polygons(outline, box).is_empty():
			blocked.append(obstacle.id)
	check(blocked.is_empty(), "%s must clear obstacle boxes by 1 m, found %s" % [road.name, str(blocked)])


func check_links(data: Dictionary) -> void:
	var streets := {}
	for road: Dictionary in Streets.ROUTES:
		streets[road.name] = road.points
	if data.is_empty():
		streets.merge(END_SEGMENTS)
	else:
		for route: Dictionary in data.vaderland.routes:
			if not route.has("deck_z_m"):
				streets[route.name] = route.points
	var obstacles: Array = data.get("obstacles", [])
	totals.obstacles = obstacles.size()
	check(Links.ROUTES.size() == EXPECTED.size(), "Exactly ten new at-grade connections")
	for index in Links.ROUTES.size():
		var road: Dictionary = Links.ROUTES[index]
		var title: String = road.name
		check(EXPECTED.has(title) and not alignments.has(title) and not streets.has(title), title + " is unique and expected")
		if not EXPECTED.has(title):
			continue
		var expected: Array = EXPECTED[title]
		check(road.connects == expected.slice(0, 2) and road.width_m == expected[2], title + " expected carriageways and width")
		var points := city._street_points(road)
		if points.size() < 2:
			check(false, title + " has no alignment")
			continue
		var joins := city._miter_vectors(points)
		alignments[title] = points
		route_indices[title] = index
		owner.add(index, road, points, joins, World.ROAD_STEP)
		check(owner.has(index) and not road.has("deck_z_m") and road.kind in ["arterial", "street"], title + " is owned at grade")
		var length_m := 0.0
		var valid := true
		for i in range(1, points.size()):
			var distance := points[i].distance_to(points[i - 1])
			length_m += distance
			valid = valid and is_finite(distance) and distance >= 0.1 and distance < 100.0
			valid = valid and owner.contains_pole(points[i].lerp(points[i - 1], 0.5), 0.0)
		check(valid, title + " has finite continuous owned segments")
		totals.length_m += length_m
		for side in 2:
			var target: String = expected[side]
			var end := points[0 if side == 0 else -1]
			var join := city._street_points({"points": streets.get(target, [])})
			var gap := INF
			for i in range(1, join.size()):
				gap = minf(gap, end.distance_to(Geometry2D.get_closest_point_to_segment(end, join[i - 1], join[i])))
			check(gap < 0.01, "%s to %s misses by %.5f m" % [title, target, gap])
			totals.max_error_m = maxf(totals.max_error_m, gap)
			totals.joins += 1
		check_clearance(road, points, joins, obstacles)
	check(totals.joins == 20, "Both ends of all ten links measured")
	check(absf(totals.length_m - 14333.455) < 0.1, "Surveyed connection lengths are unchanged")


func check_extensions(data: Dictionary) -> void:
	var streets := {}
	for road: Dictionary in Streets.ROUTES + Links.ROUTES + data.vaderland.routes:
		if not road.has("deck_z_m"):
			streets[road.name] = city._street_points(road)
	var wards := {}
	var length_m := 0.0
	var worst_gap_m := 0.0
	var joins_checked := 0
	check(Links.EXTENSIONS.size() == 25, "Eleven city connections and fourteen ward accesses")
	for i in Links.EXTENSIONS.size():
		var road: Dictionary = Links.EXTENSIONS[i]
		var points := city._street_points(road)
		var joins := city._miter_vectors(points)
		var index := Links.ROUTES.size() + i
		owner.add(index, road, points, joins, World.ROAD_STEP)
		check(owner.has(index) and not streets.has(road.name), road.name + " is a unique owned road")
		check_clearance(road, points, joins, data.obstacles)
		for k in range(1, points.size()):
			var distance := points[k - 1].distance_to(points[k])
			length_m += distance
			check(distance >= 0.1 and distance < 100.0, road.name + " has continuous segments")
		for side in 2:
			var title: String = road.connects[side]
			var alignment: PackedVector2Array = streets.get(title, PackedVector2Array())
			var at := points[0 if side == 0 else -1]
			var gap := INF
			for k in range(1, alignment.size()):
				var closest := Geometry2D.get_closest_point_to_segment(at, alignment[k - 1], alignment[k])
				gap = minf(gap, at.distance_to(closest))
			check(gap < 0.01, "%s misses %s by %.5f m" % [road.name, title, gap])
			worst_gap_m = maxf(worst_gap_m, gap)
			joins_checked += 1
			if title.begins_with("Ward Loop "):
				wards[title] = true
	for i in range(1, 15):
		check(wards.has("Ward Loop %d" % i), "Access to ward %d" % i)
	totals.extensions = {"joins": joins_checked, "max_error_m": worst_gap_m, "length_m": length_m, "wards": wards.size()}


func check_crossings() -> void:
	if alignments.has("Market Cross") and alignments.has("West Arcade"):
		var bend := Vector2(-755.0, 1770.0)
		check(alignments["Market Cross"][0].distance_to(bend) < 0.01 and alignments["West Arcade"][-1].distance_to(bend) < 0.01,
			"Both links join the original Market Street bend")
	for pair: Array in CROSSINGS:
		var a: PackedVector2Array = alignments.get(pair[0], PackedVector2Array())
		var b: PackedVector2Array = alignments.get(pair[1], PackedVector2Array())
		var found := 0
		for i in range(1, a.size()):
			for j in range(1, b.size()):
				var hit: Variant = Geometry2D.segment_intersects_segment(a[i-1], a[i], b[j-1], b[j])
				if hit == null:
					continue
				found += 1
				var square := PackedVector2Array([hit + Vector2(-1,-1), hit + Vector2(1,-1),
					hit + Vector2(1,1), hit + Vector2(-1,1)])
				check(owner.clip_footway(square).is_empty(), "No raised footway over " + str(pair))
				check(owner.contains_pole(hit, World.STREET_POLE_CLEARANCE), "No pole at " + str(pair))
				# Each pair lists the wider, higher priority road first.
				var main: int = route_indices[pair[0]]
				var side: int = route_indices[pair[1]]
				check(owner.clip(main, square, true) == [square] and owner.clip(side, square, true).is_empty(),
					"One road owns the entire paved crossing at " + str(pair))
				check(owner.clip(main, square, false).is_empty() and owner.clip(side, square, false).is_empty(),
					"Neither road paints through the crossing at " + str(pair))
		check(found == 1, "A single crossing of " + str(pair))
		totals.crossings += found


func run() -> void:
	root.add_child(city)
	check_pins()
	var args := OS.get_cmdline_user_args()
	var qa := OS.get_environment("VTX_STUDIO_QA_ROOT")
	var path := args[0] if not args.is_empty() else qa.path_join("qa/approaches.json")
	var data := {}
	if not args.is_empty() or (not qa.is_empty() and FileAccess.file_exists(path)):
		var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not raw is Dictionary or raw.get("id") not in [LOOP,GRADE] or raw.get("displayed_world_sha256") != PINS[raw.id]:
			push_error("Expected the pinned Loop Approaches or Meridian export")
			quit(2)
			return
		data = raw
		var stations := 0
		var entrance := 0
		var crossing := 0
		var mountain := {"meridian-alpine": 0, "freight-copy": 0, "meridian-rib": 0, "meridian-summit": 0}
		for obstacle: Dictionary in data.obstacles:
			if mountain.has(obstacle.get("role")):
				mountain[obstacle.role] += 1
			if obstacle.get("role") == "meridian-crossing":
				crossing += 1
			if obstacle.get("role") == "station":
				stations += 1
			if obstacle.get("role") == "avenue-arch":
				entrance += 1
		check(entrance == (43 if data.id == GRADE else 0), "Exact R03 entry arch sections")
		check(stations == (490 if data.id == GRADE else 0), "Exact R02 freight support and station count")
		check(crossing == (304 if data.id == GRADE else 0), "Exact Exchange deck, rail and support count")
		var alpine_count := 0
		for key in mountain:
			var expected: int = {"meridian-alpine":6131, "freight-copy":180, "meridian-rib":1281, "meridian-summit":392}[key]
			check(mountain[key] == (expected if data.id == GRADE else 0), "Exact " + key + " survey")
			alpine_count += int(mountain[key])
		check(data.obstacles.size() - stations - entrance - crossing - alpine_count == (21390 if data.id == GRADE else 21387), "Complete pinned survey obstacle geometry")
		check_chart(data, true)
	else:
		print("No survey supplied. Obstacle and native street batch checks skipped.")
	check_links(data)
	check_crossings()
	if data.get("id") == GRADE:
		check_extensions(data)
	if not data.is_empty():
		city.detailed_city = true
		if city.build(data):
			check(city.stats.get("city_links") == (35 if data.id == GRADE else 10), "The detailed world includes all links")
			check(city.stats.get("meridian_road_triangles", 0) > 0, "Draped street geometry exists")
			check(city.stats.get("meridian_poles_clearance_omissions", 0) > 0, "Junctions exclude lamps")
			totals.poles = city._street_lamps.size()
			check(totals.poles > 0, "Survey contains street lamp poles")
			var blocked: Array[Vector2] = []
			for fixture: Dictionary in city._street_lamps.values():
				var p := Vector2(fixture.base.x, -fixture.base.z)
				if owner.contains_pole(p, World.STREET_POLE_CLEARANCE):
					blocked.append(p)
			check(blocked.is_empty(), "No lamp intrusion into link footprints, found " + str(blocked))
		else:
			check(false, "Native survey build failed")
	print(JSON.stringify({"checks": checks, "failures": failures, "links": totals}))
	city.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
