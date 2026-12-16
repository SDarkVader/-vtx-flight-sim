extends SceneTree
const DISTRICT := (preload("res://world/meridian_district_routes.gd").ROUTES
	+ preload("res://world/meridian_outer_routes.gd").ROUTES
	+ preload("res://world/meridian_district_belt.gd").ROUTES)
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
	GRADE: "cf2d1224884f4222fb01713d0e73e8cb81709f92f4e4e11555be089bccb2b8bd",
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
	for road: Dictionary in Links.ROUTES + Links.EXTENSIONS + DISTRICT:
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
	var extended := Links.EXTENSIONS + DISTRICT
	for i in extended.size():
		var road: Dictionary = extended[i]
		var points := city._street_points(road)
		var joins := city._miter_vectors(points)
		var index := Links.ROUTES.size() + i
		owner.add(index, road, points, joins, World.ROAD_STEP)
		check(owner.has(index) and not streets.has(road.name), road.name + " is a unique owned road")
		check_clearance(road, points, joins, data.obstacles)
		streets[road.name] = points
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


func check_wards() -> void:
	var kit: Dictionary = city.stats.ward_kits
	check(kit.parcels==218, "Exterior count for the peripheral R08 survey")
	check(kit.parts.size()==12 and kit.parts.min()>0, "Every service mesh in use")
	check(kit.parts[7]==37*32 and kit.parts[10]+kit.parts[11]==220, "Drum bearing and pipe spacing")
	check(kit.banks<=675, "Tile batching budget")
	check(city.stats.ward_aprons>0, "Apron paving")
	print("GROUNDS ", city.stats.ward_aprons)
	var families := [
		[preload("res://world/meridian_service_kit.gd"),6,6.,4.],
		[preload("res://world/meridian_turbine.gd"),2,5.,5.],
		[preload("res://world/meridian_drum_kit.gd"),2,1.55,4.]]
	for group: Array in families:
		for variant in group[1]:
			var mesh: ArrayMesh = group[0].new().mesh(variant)
			var box := mesh.get_aabb()
			var lo := box.position
			var hi := box.end
			var label := "%s %d" % [group[0].resource_path,variant]
			check(lo.is_finite() and hi.is_finite() and box.has_volume(), label)
			check(maxf(absf(hi.x),absf(lo.x))<=group[2]+.001 and maxf(absf(hi.y),absf(lo.y))<=group[3]+.001,label+" lateral "+str(box))
			check(hi.z<.16 and lo.z>=-1.6,label+" bearing "+str(box))
			var arrays := mesh.surface_get_arrays(0)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
			var radius := 0.
			for j in points.size():
				if uv[j].x>.5:
					radius=maxf(radius,Vector2(points[j].x,points[j].y).length())
			if group[1]==2 and group[2]==5.:
				check(radius>3. and radius<3.76,label+" blade clearance "+str(radius))
			else:
				check(radius==0.,label+" stationary housing")
	var timed := false
	for material: ShaderMaterial in city._city_clocks:
		if material.shader==preload("res://world/meridian_works.gdshader"):
			timed = is_equal_approx(material.get_shader_parameter("city_seconds"),1.25)
	check(timed,"Service shaft clock follows simulation rewind")


func check_district() -> void:
	var walk_mask := Ownership.new()
	walk_mask.add_walks(preload("res://world/meridian_walks.gd").FACES + preload("res://world/meridian_hill_walks.gd").FACES)
	var intrusions := 0
	for fixture: Dictionary in city._street_lamps.values():
		if walk_mask.contains_pole(Vector2(fixture.base.x,-fixture.base.z),World.STREET_POLE_CLEARANCE):
			intrusions += 1
	check(intrusions == 0,"Street poles in footways " + str(intrusions))
	var heads: Array = city._signals.heads
	check(heads.size() == 48, "All four arms at each of twelve intersections")
	var groups := {}
	for h: Dictionary in heads:
		var p := Vector2(h.origin.x,-h.origin.z)
		check(absf(h.origin.y-city.terrain_height_at(h.origin)) < .002, "Signal datum at " + str(p))
		check(not owner.contains_pole(p,1.09), "Signal outside access road " + str(p))
		if not groups.has(h.junction):
			groups[h.junction] = {}
		var phases: Dictionary = groups[h.junction]
		phases[h.phase] = phases.get(h.phase,0)+1
	check(groups.size() == 12, "Surveyed junction count")
	for key in groups:
		var phases: Dictionary = groups[key]
		var pair := phases.keys()
		check(pair.size() == 2 and phases[pair[0]] == 2 and phases[pair[1]] == 2 and absf(pair[0]-pair[1]) == 30., "Opposing phases " + str(key))
	city.set_simulation_time(111.5)
	city.set_simulation_time(111.5)
	check(city._signals._material.get_shader_parameter("clock_seconds") == 51.5, "Signal pause")
	city.set_simulation_time(1.25)
	check(city._signals._material.get_shader_parameter("clock_seconds") == 1.25, "Signal rewind")
	check(city.stats.spill.shops == 686 and city.stats.spill.residences == 638, "Surveyed shop and residential returns")
	check(preload("res://world/meridian_walks.gd").LIGHTS.size() == 1249, "Market studs")
	check(preload("res://world/meridian_hill_walks.gd").LIGHTS.size() == 323, "Hillside studs")
	check(city.stats.path_lights == 1572, "Recessed studs on surveyed walks")
	check_wards()
	check(city.stats.hill_entrances == 5,"All hillside walls aligned")
	check(city.stats.high_lanterns == 480, "Surveyed high optics and arch clearance")
	check(city.stats.frontage_displays.posters == 32 and city.stats.frontage_displays.landscape == 37, "Frontage plates")
	check(city.stats.sidewalk_faces>0 and city.find_child("Meridian district sidewalks",true,false)!=null,"District paving")
	var lamps := city._street_irradiance
	check(lamps._lamps.size()==city._street_lamps.size(),"One real spotlight per fixture")
	var corridors := {}
	var belt := 0
	for post: Dictionary in city._street_lamps.values():
		if post.has("belt_head"):
			belt += 1
			corridors[post.corridor] = true
			check(post.belt_head.y-city.terrain_height_at(post.belt_head)>8., "Belt lens road clearance")
	check(corridors.size()==11 and belt==city.stats.belt_lanterns and belt==753, "Entire belt has lit arms")
	lamps.set_night(0.)
	check(not lamps.visible,"Daylight switches off real spotlights")
	lamps.set_night(1.)
	lamps.set_graphics_quality("high")
	check(lamps.visible and lamps._lamps[0].light_energy>0.,"Active night streetlights")
	var heads_high := 0
	for post: Dictionary in city._street_lamps.values():
		if post.has("upper"):
			heads_high += 1
			var upper: Vector3 = post.upper
			check(absf(upper.y - post.base.y - 10.65) < .001, "Upper lens base height")
			check(upper.distance_to(post.base+post.inward*6.5+Vector3.UP*10.65)<.001,"High lantern on arm")
			check(upper.y-city.terrain_height_at(upper)>9., "Road clearance at " + str(upper))
	check(heads_high == city.stats.high_lanterns,"Every high optic has a bracket")
	var signs = city.find_child("Meridian illuminated frontage",true,false)
	var face: ShaderMaterial = signs.mesh.surface_get_material(0)
	check(face.get_shader_parameter("city_seconds") == 1.25,"Billboard rewind")
	check(city.stats.avenue_glass > 0 and city._city_clocks.size() > 0, "Clocked storefronts and wet reflections")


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
			check(city.stats.get("city_links") == (69 if data.id == GRADE else 10), "The detailed world includes all links")
			check(city.stats.get("meridian_road_triangles", 0) > 0, "Draped street geometry exists")
			check(city.stats.get("meridian_poles_clearance_omissions", 0) > 0, "Junctions exclude lamps")
			if data.id == GRADE:
				check_district()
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
