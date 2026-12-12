extends SceneTree
## Build the actual exported Grand Loop survey offline. Supply approaches.json.

const World = preload("res://world/meridian_world.gd")
const Layers = preload("res://ui/road_map_layers.gd")
const MissionPanel = preload("res://ui/road_mission_panel.gd")
const Bridge = preload("res://runtime/bridge.gd")
const APPROACHES := "3246de7571f50e2af2fb7edaf41094db32ff590ca3ff6275e69efde70e85d607"
const PLAYGROUNDS := "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c"
const SECTIONS := ["east-link", "east-run-up", "approach", "arc", "runout", "west-run-up", "west-link", "return"]

var failed: Array[String] = []
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func check(result: bool, description: String) -> void:
	checks += 1
	if not result:
		failed.append(description)
		push_error(description)


func height_on_mesh(mesh: MeshInstance3D, xy: Array) -> float:
	if mesh == null:
		return -INF
	var faces := mesh.mesh.get_faces()
	var from := Vector3(xy[0], 169.0, -xy[1])
	for i in range(0, faces.size(), 3):
		var hit: Variant = Geometry3D.ray_intersects_triangle(from, Vector3.DOWN, faces[i], faces[i + 1], faces[i + 2])
		if hit != null:
			return hit.y
	return -INF


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var path := args[0] if not args.is_empty() else "res://../qa/approaches.json"
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or data.get("displayed_world_sha256") != APPROACHES:
		push_error("Supply the pinned native Grand Loop approaches.json survey")
		quit(2)
		return
	var bridge := Bridge.new()
	bridge.select_scenario("playgrounds")
	check(bridge.scenario.world_hash == PLAYGROUNDS and not bridge.accepts_world(data),
		"The original scenario cannot adopt the extended survey")
	bridge.select_scenario("loop-approaches")
	check(bridge.accepts_world(data) and bridge.scenario.archive_scenario == "loop-approaches",
		"The new scenario owns this survey and a distinct recovery history")
	var city := World.new()
	root.add_child(city)
	city.detailed_city = true
	if not city.build(data):
		push_error("The full city build rejected the new world")
		bridge.free()
		quit(1)
		return
	var layers := Layers.new()
	layers.configure(data)
	var profile: Dictionary = data.vaderland.proving_loop
	var stats: Dictionary = city.stats.get("proving_loop", {})
	check(layers.terrain != null and Layers._has_vaderland_33_layout(data, data.vaderland),
		"The navigation map retains the surveyed street overlay")
	check(stats.get("sections") == SECTIONS, "All sections build in the measured driving order")
	var solids: Array = data.obstacles.filter(func(s: Dictionary) -> bool: return s.id.begins_with("proving-loop-"))
	check(stats.get("collision_hulls") == solids.size() and solids.all(func(s: Dictionary) -> bool:
		return city._authored_owned.has(s.id)), "The course owns every collision hull")
	var end: Array = []
	for key: String in SECTIONS:
		var points: Array = profile.sections[key].centerline_enu
		check(end.is_empty() or World.to_scene(points[0]).distance_to(World.to_scene(end)) < 0.002, "Continuous join to " + key)
		end = points[-1]
		var route: String = World.PROVING_LOOP_ROUTES[key]
		check(city._authored_routes.has(route), "No duplicate default road for " + key)
		if key in ["east-link", "east-run-up", "west-link", "west-run-up"]:
			var first := Vector2(points[0][0], -points[0][1])
			var last := Vector2(end[0], -end[1])
			check(layers._paths.any(func(line: Dictionary) -> bool:
				return line.points.size() == points.size() and line.points[0] == first and line.points[-1] == last),
				"Chart covers " + key)
	var panel := MissionPanel.new()
	root.add_child(panel)
	panel.configure(data, bridge.scenario)
	panel.set_editable(true)
	var heights := {}
	var deck := city.find_child("Collision deck running surface", true, false) as MeshInstance3D
	var differences := {}
	for key in ["return", "arc"]:
		var draped := city.find_child("Terrain-draped pavement at " + key, true, false) as MeshInstance3D
		var section: Dictionary = profile.sections[key]
		var index := int(section.get("first_collision_station_index", 0))
		differences[key] = []
		for fraction in [0.0001, 0.5, 0.9999]:
			var xy := World.to_scene(section.left_enu[index]).lerp(World.to_scene(section.right_enu[index]), fraction)
			# Cast 2 mm to each side so an exact shared triangle edge cannot miss.
			var road_y := height_on_mesh(draped, [xy.x + 0.002, -xy.z])
			var deck_y := height_on_mesh(deck, [xy.x - 0.002, -xy.z])
			differences[key].append(road_y - deck_y)
			check(absf(road_y - deck_y) < 0.001, "Sub-millimetre seam at " + key + " " + str(fraction))
		var largest := 0.0
		for vertex: Vector3 in draped.mesh.get_faces():
			largest = maxf(largest, absf(vertex.y - city.terrain_height_at(vertex)))
		check(largest <= 0.003, "Terrain lift below 3 mm at " + key)
	for side: String in ["west", "east"]:
		var xy: Array = profile[side + "_start"]
		var direction := 90.0 if side == "west" else 270.0
		var mesh := "Collision deck running surface" if side == "west" else "Terrain-draped pavement at east-run-up"
		heights[side] = height_on_mesh(city.find_child(mesh, true, false) as MeshInstance3D, xy)
		for offset in [-6.999, 0.0, 6.999]:
			var height := height_on_mesh(city.find_child(mesh, true, false) as MeshInstance3D, [xy[0], xy[1] + offset])
			check(absf(height - profile.start_surface_m) < 0.001, "Rendered surface at " + side + " " + str(offset))
		for i in range(1, panel._presets.item_count):
			if panel._presets.get_item_metadata(i).start == xy:
				panel._presets.select(i)
				panel._presets.item_selected.emit(i)
				break
		var route := panel.route()
		check(route.get("start") == xy and route.get("heading_deg") == direction, "Exact preset on " + side)
		# Queue the real request builder in a detached bridge with no process,
		# HTTPClient or event loop. No lifecycle request can leave this fixture.
		bridge._ready = true
		bridge._last_snapshot_msec = Time.get_ticks_msec()
		bridge._stock_variant = "phantom-a10d"
		bridge.last_view = {"active": false, "paused": false, "vehicle_family": "phantom"}
		check(bridge.start_flight(route, "road"), "Built " + side + " request")
		var body: Dictionary = bridge._session_command.get("body", {})
		check(body.get("departure") == xy and body.get("departure_heading_deg") == direction
			and body.get("environment") == data.id and body.get("phantom") == {"start_configuration":"road"}
			and body.get("airframe_variant") == "phantom-a10d", "Exact " + side + " mission payload")
		bridge._session_command.clear()
	bridge.free()
	print(JSON.stringify({"loop_checks": checks, "failures": failed, "surface_m": heights, "seam_m": differences, "loop": stats}))
	quit(0 if failed.is_empty() else 1)
