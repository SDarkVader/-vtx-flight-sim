extends SceneTree
## Offline Road placement. Only the HTTP exchange is replaced. Never start a runtime.

class Transport extends "res://runtime/vehicle_transport.gd":
	signal response(reply: Dictionary)
	var sent: Array[Dictionary] = []

	func _exchange(path: String, body: Variant = null, _timeout := 20.0) -> Dictionary:
		sent.append({"path": path, "body": body})
		return await response


class Fixture extends "res://main.gd":
	var transport := Transport.new()
	var fixture_scenario := "loop-approaches"

	func _ready() -> void:
		set_process(false)
		bridge.select_scenario(fixture_scenario)
		bridge._ready = true
		bridge.runtime_identity = {"runtime_source_sha256": "fixture"}
		add_child(bridge)
		bridge.set_process(false)
		bridge.add_child(transport)
		bridge._vehicles = transport
		transport.stock_selected.connect(bridge._on_stock_selected)
		transport.operation_finished.connect(bridge._on_vehicle_finished)
		bridge.view_received.connect(on_measured_view)
		bridge.session_command_finished.connect(on_session_command_finished)
		add_child(aircraft)
		add_child(camera)
		add_child(world)
		create_hud()
		world._half = 8000.0
		world._step = 16000.0
		world._grid = 2
		world._heights = [[0.0, 0.0], [0.0, 0.0]]
		world_data = {"id": bridge.scenario.environment, "key": bridge.scenario.environment, "seed": 41031,
			"version": bridge.scenario.version, "displayed_world_sha256": bridge.scenario.world_hash,
			"half_m": world._half, "heights_m": world._heights,
			"vaderland": {"proving_loop": {"west_start": [-6100.0, -4922.0],
				"east_start": [6380.4, -4890.0], "finish": [3739.79, -4354.51]}},
			"default_departure": [0.0, 0.0], "default_destination": [25.0, 50.0]}
		cockpit_workspace.configure(world_data, bridge.scenario)
		world_ready = true

	func view(point: Array, heading: float, altitude := 1.0) -> Dictionary:
		var yaw := deg_to_rad(90.0 - heading)
		var pose := {"position": [point[0], point[1], altitude], "quaternion_wxyz": [cos(yaw/2), 0.0, 0.0, sin(yaw/2)]}
		return {"mode": "inspection", "active": false, "paused": false, "run_id": null,
			"environment": world_data, "inspection_selection_known": true, "start_configuration": "road",
			"runtime_source_sha256": "fixture", "runtime_hash_scheme": "vtx-python-tree-at-import-v1",
			"departure_heading_deg": heading,
			"rendering_truth": {"body_poses": {"airframe": pose}, "variant": bridge.scenario.aircraft,
				"config_sha256": AIRCRAFT_CONFIG, "provenance": {"render_asset": AircraftView.VISUAL_URI},
				"mass": {"cg_world_m": [point[0] + cos(yaw), point[1] + sin(yaw), altitude + 0.5]}}}

	func dispatch() -> void:
		_placement_due_ms = 0
		_flush_placement()
		var operation: Callable = bridge._vehicle_operation
		bridge._vehicle_operation = Callable()
		if operation.is_valid():
			operation.call()

	func confirm(point: Array, heading: float, altitude := 1.0) -> void:
		var data := view(point, heading, altitude)
		var body: Dictionary = transport.sent.back().body
		if body.has("placement_id"):
			data.placement_receipt = body.duplicate()
		transport.response.emit({"data": data, "error": ""})
		update_camera(0.02)
		update_road_hud()


var failures: Array[String] = []
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)


func mouse(map: Control, position: Vector2, pressed: bool, double := false, button := MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.position = position
	event.pressed = pressed
	event.double_click = double
	event.button_index = button
	map._gui_input(event)


func click(map: Control, at: Vector2) -> void:
	mouse(map, at, true)
	mouse(map, at, false)


func secondary(app: Fixture, at: Vector2, hovered: Control = null, drag := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_RIGHT
	event.position = at
	event.pressed = true
	app._scene_departure_pointer(event,hovered)
	if drag:
		var motion := InputEventMouseMotion.new()
		motion.position = at+Vector2(10,0)
		motion.button_mask = MOUSE_BUTTON_MASK_RIGHT
		app._scene_departure_pointer(motion,hovered)
	event.pressed = false
	app._scene_departure_pointer(event,hovered)


func playground() -> void:
	var app := Fixture.new()
	app.fixture_scenario = "meridian"
	var surface := SubViewport.new()
	surface.size = Vector2i(1600,960)
	root.add_child(surface)
	surface.add_child(app)
	var panel := app.cockpit_workspace.mission_panel
	app.bridge._on_stock_selected("phantom",app.view([7.,11.],35.))
	app.update_road_hud()
	await process_frame
	await process_frame
	app.camera.position = Vector3(28,100,-44)
	app.camera.rotation = Vector3(-PI/2.,0.,0.)
	app.camera.current = true
	var pos := app.live_view_pointer_bounds().get_center() if app.camera.get_viewport() == app.cockpit_workspace.scene_viewport else Vector2(surface.size)*.5
	var roof := {"center":[28.,44.,10.],"half":[5.,5.,10.],"kind":"box","landable":true}
	app.world_data.obstacles = [roof]
	var pointer := app.scene_placement
	var button := pointer.option()
	var initial := button.button_pressed
	button.button_pressed = false
	secondary(app,pos)
	check(not pointer.get_script().new().enabled and app._placement_family.is_empty(),"Developer option persists and blocks placement")
	button.button_pressed = true
	check(pointer.get_script().new().enabled,"Developer option can restore placement")
	secondary(app,pos,panel)
	secondary(app,pos,null,true)
	secondary(app,Vector2(-10,-10))
	app.latest.active = true
	app.latest.run_id = "draft-test"
	secondary(app,pos)
	check(app.freedom.pending.get("run") == "draft-test" and app.transport.sent.is_empty(), "Next run is a draft only")
	app.latest.run_id = "different-run"
	app._flush_placement()
	check(app.freedom.pending.is_empty(), "A different run invalidates a queued draft")
	app.latest.active = false
	app.latest.run_id = null
	check(app._placement_family.is_empty(),"No placement through UI, after drag, off-screen or during a run")
	var eye := Vector3(18,30,-44)
	var ray := Vector3(1,-1,0)
	for shape in ["box","mesh","cylinder"]:
		roof.kind = shape
		roof.planes = [[1,0,0,-5],[-1,0,0,-5],[0,1,0,-5],[0,-1,0,-5],[0,0,1,-10],[0,0,-1,-10]]
		check(pointer.hit(app.world,app.world_data,eye,ray,200.).distance_to(Vector2(28,44))<.001,shape+" top intercepts an oblique ray before terrain")
		var face := pointer.hit_3d(app.world,app.world_data,Vector3(10,15,-44),Vector3(1,-.1,0),200.)
		check(face.is_finite() and face.x > 10 and face.x < 28 and face.z > 0,shape+" visible wall intercepts before terrain")
	roof.landable = false
	secondary(app,pos)
	check(app._placement_family == "phantom" and absf(app.freedom.picked_z - 20.) < 0.01, "R10 retains actual roof height even without a landing tag")
	roof.landable = true
	var b: Array = panel.route().destination.duplicate()
	panel._ignore.set_pressed_no_signal(true)
	panel.set_map_point(true, Vector2(31,45))
	secondary(app,pos)
	check(app._placement_family == "phantom" and panel.route().start == [28.,44.] and panel.route().destination == b,"Visible roof sets A only")
	app.dispatch()
	check(app.transport.sent.size()==1 and app.transport.sent[0].path == "/api/model-preview" and not app.transport.sent[0].body.ignore_scenery_collisions,"Parked aircraft uses physical preview")
	if app.transport.sent.size():
		app.confirm([28.,44.],35.,21.)
	check(panel.departure_draft()=={"start":[28.,44.],"heading_deg":35.},"Confirmed point keeps bearing")
	panel.set_family("harpie")
	panel.set_release_sites([{"departure":[10.,28.],"departure_heading_deg":45.,"name":"Test"}])
	panel.set_editable(true)
	panel.set_map_point(true,Vector2(28.61,44.31))
	panel._heading.value = 137.3
	check(panel._sites.selected == -1 and panel._heading_slider.visible \
		and is_equal_approx(panel.departure_draft().start[0],28.61) and is_equal_approx(panel.departure_draft().start[1],44.31) \
		and is_equal_approx(panel.departure_draft().heading_deg,137.3),"Harpie point and bearing are not snapped to a ledge")
	panel._choose_site(0)
	check(panel.departure_draft()=={"start":[10.,28.],"heading_deg":45.},"Named ledge remains available")
	button.button_pressed = initial
	button.free()
	surface.queue_free()
	await process_frame


func run() -> void:
	await playground()
	var app := Fixture.new()
	var surface := SubViewport.new()
	surface.size = Vector2i(1600, 960)
	root.add_child(surface)
	surface.add_child(app)
	var workspace := app.cockpit_workspace
	var panel := workspace.mission_panel
	var map := workspace._nav
	app.bridge._on_stock_selected("phantom", app.view([7.0, 11.0], 35.0))
	app.update_road_hud()
	await process_frame
	await process_frame
	check(app.flight_ready and panel.departure_draft() == {"start": [7.0, 11.0], "heading_deg": 35.0}
		and app._placement_family.is_empty(), "The initial parked pose populates the draft without a POST")
	check(map.pick_enabled and workspace._set_a.button_pressed and panel.heading_controls.is_visible_in_tree(),
		"A is ready without arming a map mode")
	check(panel.heading_controls.get_combined_minimum_size().x <= 190.0, "All four headings fit the narrow dock")
	var center := map.size * 0.5
	check(workspace.accepts_departure_pointer(map) and not workspace.accepts_departure_pointer(panel),
		"Secondary clicks are scoped to an editable map")
	mouse(map, center, true, false, MOUSE_BUTTON_RIGHT)
	var secondary_drag := InputEventMouseMotion.new()
	secondary_drag.button_mask = MOUSE_BUTTON_MASK_RIGHT
	secondary_drag.position = center + Vector2(12.0, 0.0)
	map._gui_input(secondary_drag)
	mouse(map, center, false, false, MOUSE_BUTTON_RIGHT)
	check(not map.pick_pending() and app._placement_family.is_empty(), "Right drag returning to its origin cannot place A")
	mouse(map, center, true, false, MOUSE_BUTTON_RIGHT)
	mouse(map, center, false, false, MOUSE_BUTTON_RIGHT)
	check(map.pick_pending() and not app.can_start_flight(), "Secondary A pick uses the ordinary launch gate")
	map.cancel_pick()
	map._center = Vector2(12000.0, 8000.0)
	click(map, center)
	check(not map.pick_pending() and app._placement_family.is_empty() and panel._placement_error.visible
		and panel._placement_error.text.contains("surveyed"), "An out-of-chart click explains the limit without moving A")
	map._center = Vector2.ZERO
	mouse(map, center, true)
	var drag := InputEventMouseMotion.new()
	drag.button_mask = MOUSE_BUTTON_MASK_LEFT
	drag.position = center + Vector2(12.0, 0.0)
	map._gui_input(drag)
	mouse(map, drag.position, false)
	check(not map.pick_pending() and not map._center.is_zero_approx(), "Pan cannot move A")
	mouse(map, center, true)
	mouse(map, center, true, false, MOUSE_BUTTON_WHEEL_UP)
	mouse(map, center, false)
	check(not map.pick_pending(), "Wheel zoom during a press cancels the pick")
	click(map, center)
	mouse(map, center, true, true)
	check(map._regional, "A second press alone cannot toggle the region")
	map._gui_input(drag)
	mouse(map, drag.position, false)
	check(not map.pick_pending() and map._regional and not map._center.is_zero_approx(),
		"Dragging the second press pans without zooming or placing")
	click(map, center)
	mouse(map, center, true, true)
	mouse(map, center, false)
	check(not map.pick_pending() and not map._regional and app._placement_family.is_empty(), "Double click only changes region")
	map.toggle_region()
	workspace._set_b.pressed.emit()
	click(map, center)
	check(map.pick_pending() and not app.can_start_flight(), "A pending map click cannot race Start")
	map._click.stop()
	map._click.timeout.emit()
	check(panel.route().destination == [0.0, 0.0] and workspace._set_a.button_pressed and app._placement_family.is_empty(),
		"B edits only the destination and returns to A")
	click(map, center + Vector2(-10.0, 8.0))
	workspace._set_b.pressed.emit()
	check(not map.pick_pending() and panel.route().start[0] < 0.0 and workspace._set_b.button_pressed,
		"An immediate switch to B commits the preceding A click")
	var first: Array = panel.route().start
	var saved_b: Array = panel.route().destination.duplicate()
	mouse(map, center, true, false, MOUSE_BUTTON_RIGHT)
	mouse(map, center, false, false, MOUSE_BUTTON_RIGHT)
	check(map.pick_pending() and not app.can_start_flight(), "Right-click placement must validate before Start")
	map.commit_pending_pick()
	check(not map.pick_pending() and workspace._set_b.button_pressed and panel.route().destination == saved_b,
		"Right-click leaves the pending destination and its coordinates alone")
	check(panel.route().start == [0.0, 0.0] and panel.route().start != first, "Right-click always edits A even during B selection")
	first = panel.route().start
	click(map, center + Vector2(10.0, -4.0))
	map.commit_pending_pick()
	check(panel.route().start == first and panel.route().destination[0] > 0.0 and workspace._set_a.button_pressed,
		"Rapid A then B retains both coordinates and rearms A")
	mouse(map, center, true, true)
	mouse(map, center, false)
	check(map._regional and not map.pick_pending(), "A late double click cannot toggle after the first point committed")
	app.set_camera_mode(app.CITY_CAMERA)
	mouse(map, center + Vector2(24.0, -12.0), true, false, MOUSE_BUTTON_RIGHT)
	mouse(map, center + Vector2(24.0, -12.0), false, false, MOUSE_BUTTON_RIGHT)
	await create_timer(0.55).timeout
	var point: Array = panel.departure_draft().start
	check(point[0] > 0.0 and point[1] > 0.0 and not app.can_start_flight(), "A uses east and north and queues a placement")
	app.dispatch()
	check(app.transport.sent.size() == 1 and app.transport.sent[0].path == "/api/model-preview"
		and app.transport.sent[0].body.departure == point and app.transport.sent[0].body.departure_heading_deg == 35.0
		and app.transport.sent[0].body.get("ignore_scenery_collisions") == false
		and app.transport.sent[0].body.airframe_variant == "phantom-a10d", "One atomic click uses the selected model")
	check(app.aircraft.global_position == Vector3(7, 1, -11), "A draft alone cannot teleport the vehicle")
	app.confirm(point, 35.0)
	var focus: Vector3 = app.aircraft.global_position + Vector3.UP * 0.6
	check(app.camera_mode == app.ORBIT_CAMERA and app.aircraft.global_position.is_equal_approx(Vector3(point[0], 1.0, -point[1]))
		and absf(app.camera.global_position.distance_to(focus) - app.ORBIT_START_DISTANCE) < 0.001
		and (-app.camera.global_basis.z).dot((focus-app.camera.global_position).normalized()) > 0.9999, "The orbit follows the verified pose")
	var fixed := app.camera.global_transform
	panel._heading_slider.value = 84.4
	check(is_equal_approx(map._departure_heading, 84.4), "The map bearing follows the slider before any round trip")
	panel._cardinals[1].pressed.emit()
	app.dispatch()
	check(app.transport.sent.size() == 2 and app.transport.sent.back().body.departure_heading_deg == 90.0,
		"Several edits coalesce to one exact 90 degree request")
	# Simulate a long model rebuild while streaming is suspended. A new
	# command is still fenced until the original transaction is confirmed.
	app.bridge._last_snapshot_msec -= 7500
	app.update_road_hud()
	check(not app.bridge.has_fresh_snapshot() and not app.can_start_flight() and panel._heading.editable,
		"A long preview permits draft edits but cannot enable launch")
	panel._cardinals[2].pressed.emit()
	panel._cardinals[3].pressed.emit()
	app.dispatch()
	check(app.transport.sent.size() == 2 and not app.can_start_flight(), "An in-flight preview cannot overlap another POST")
	app.confirm(point, 90.0, 1.07)
	check(panel.departure_draft().heading_deg == 270.0 and app.camera.global_transform.is_equal_approx(fixed)
		and app.aircraft.global_basis.x.is_equal_approx(Vector3.RIGHT), "The returned pose rotates only the model and preserves newer drafts")
	app.dispatch()
	check(app.transport.sent.back().body.departure_heading_deg == 270.0, "Only the newest queued angle is sent")
	app.confirm(point, 270.0)
	check(app.camera.global_transform.is_equal_approx(fixed) and app.aircraft.global_basis.x.is_equal_approx(Vector3.LEFT),
		"Heading leaves the parked world view unchanged")
	app.set_camera_mode(app.ORBIT_CAMERA)
	app.update_camera(0.02)
	fixed = app.camera.global_transform
	panel._cardinals[0].pressed.emit()
	app.dispatch()
	app.confirm(point, 0.0, 1.12)
	check(app.camera_mode == app.ORBIT_CAMERA and app.camera.global_transform.is_equal_approx(fixed),
		"The chosen orbit stays fixed as ground supports refit")
	panel._fields[0].value = 40.5
	panel._fields[1].value = 29.1
	app.dispatch()
	app.confirm([40.5, 29.1], 0.0)
	check(app._parked_origin.is_equal_approx(Vector3(40.5, 1.0, -29.1)) and app.camera_mode == app.ORBIT_CAMERA,
		"Coordinate edits move the orbit point without changing view")
	for direction in [["west_start", 90.0], ["east_start", 270.0]]:
		var surveyed: Array = app.world_data.vaderland.proving_loop[direction[0]]
		app.departure_picker.select(0)
		for index in range(1, panel._presets.item_count):
			if panel._presets.get_item_metadata(index).start == surveyed:
				panel._presets.select(index)
				panel._presets.item_selected.emit(index)
				break
		app.dispatch()
		var request: Dictionary = app.transport.sent.back().body
		check(request.environment == "vaderland-33-loop-approaches" and request.start_configuration == "road"
			and request.departure == surveyed and request.departure_heading_deg == direction[1],
			"Selecting " + direction[0] + " previews the surveyed straight at its exact bearing")
		app.confirm(surveyed, direction[1])
		check(app._parked_origin.is_equal_approx(Vector3(surveyed[0], 1.0, -surveyed[1])),
			"Orbit follows " + direction[0])
	panel.set_map_point(true, Vector2(40.5, 29.1))
	panel._heading.value = 0.0
	app.dispatch()
	app.confirm([40.5, 29.1], 0.0)
	panel._heading.value = 72.5
	app.dispatch()
	app.confirm([40.5, 29.1], 68.0)
	check(not app.flight_command_error.is_empty() and app.latest.departure_heading_deg == 0.0
		and panel.departure_draft().heading_deg == 0.0, "Mismatched replies cannot be adopted as the requested pose")
	panel._heading.value = 12.3
	app.dispatch()
	app.bridge._accept_stock_snapshot(app.view([40.5, 29.1], 0.0), Time.get_ticks_msec(), false)
	app.confirm([40.5, 29.1], 12.3)
	check(app.latest.departure_heading_deg == 0.0 and not app.flight_command_error.is_empty(),
		"An intervening snapshot invalidates even a matching late response")
	panel.set_map_point(true, Vector2(2.0, -3.0))
	app.dispatch()
	app.transport.response.emit({"data": {}, "error": "Ground placement overlaps collision geometry"})
	check(is_equal_approx(panel._fields[0].value, 40.5) and is_equal_approx(panel._fields[1].value, 29.1)
		and app.flight_command_error.contains("overlaps"),
		"A rejected surface restores the last confirmed departure and reports the error")
	check(not Transport._matches_placement({"mode": "inspection", "inspection_selection_known": true,
		"active": false, "paused": false, "run_id": null, "rendering_truth": null}, app.transport.sent.back().body),
		"An incomplete reply cannot move the model")
	var altered := app.view([2.0, -3.0], 0.0)
	altered.rendering_truth.variant = "phantom-a10c"
	check(not Transport._matches_placement(altered, app.transport.sent.back().body), "A mismatched aircraft cannot be adopted")
	panel._heading.value = 17.0
	app.dispatch()
	app.latest.paused = true
	app.confirm([40.5, 29.1], 17.0)
	check(app.latest.paused and app.latest.departure_heading_deg == 0.0, "A pause while waiting fences a late reply")
	app.latest.paused = false
	for field in ["active", "paused", "recovery", "unselected", "stale"]:
		var now := Time.get_ticks_msec()
		app.latest.active = field == "active"
		app.latest.paused = field == "paused"
		app.bridge.requires_recovery = field == "recovery"
		app.bridge._stock_unselected = field == "unselected"
		app.bridge._last_snapshot_msec = now - (3000 if field == "stale" else 0)
		check(not app.bridge.select_vehicle("phantom", "", "", "calm", panel.departure_draft(), true),
			"A placement is rejected for " + field)
	app.bridge._last_snapshot_msec = Time.get_ticks_msec()
	app.bridge._stock_variant = "r6"
	app.bridge.last_view.vehicle_family = "r6"
	check(not app.bridge.select_vehicle("phantom", "", "", "calm", panel.departure_draft(), true)
		and app.bridge.select_vehicle("r6", "", "", "calm", panel.departure_draft(), true), "Only the current family may move")
	app.dispatch()
	check(app.transport.sent.back().body.airframe_variant == "r6" \
		and app.transport.sent.back().body.get("departure_heading_deg") == panel.departure_draft().heading_deg,
		"R6 keeps its actual model and sends the selected departure heading")
	app.transport.response.emit({"error": "Fixture", "data": {}})
	check(app.transport.sent.all(func(entry: Dictionary) -> bool:
		return entry.path == "/api/model-preview" and not entry.body.has("save_run_id")) and app.bridge._session_command.is_empty(),
		"Placement never starts, resumes, saves or arms a mission")
	workspace.set_mission_family("harpie")
	workspace.set_mission_editable(true)
	panel.set_release_sites([
		{"name":"Peak", "departure":[-530.0, 2400.0], "departure_heading_deg":180.0, "altitude_m":1220.0},
		{"name":"East crown", "departure":[236.62, 2769.27], "departure_heading_deg":90.0, "altitude_m":300.0}])
	panel.set_map_point(true, Vector2(231.0, 2763.0))
	check(panel.departure_draft() == {"start":[236.62, 2769.27], "heading_deg":90.0} and not panel._heading.editable
		and not panel._fields[0].editable and not panel._presets.visible and panel._sites.visible,
		"Clicking Harpie A chooses a surveyed ledge and its true heading")
	panel._authority.select(1)
	check(panel._authority.is_visible_in_tree() and panel.mission_options().authority == "colin", "Harpie external pilot option")
	workspace.set_mission_family("ricochet")
	check(panel.mission_options().authority == "manual", "Ricochet defaults to manual independently of Harpie")
	panel._authority.select(1)
	map._layers._build_harbour({"origin":[100,-20],"layout":{"outer":[[0,0],[150,0],[150,150],[0,150]],
		"islands":[{"ring":[[65,65],[85,65],[85,85],[65,85]]}]}})
	check(workspace.on_harbour_water(Vector2(132,-36)) and not workspace.on_harbour_water(Vector2(175,-95))
		and not workspace.on_harbour_water(Vector2(105,41)), "Boat map uses the survey shoreline and island holes")
	panel.set_map_point(true,Vector2(132,-36))
	panel._snap_heading(270)
	check(panel.departure_draft() == {"start":[132.0,-36.0], "heading_deg":270.0} and panel.mission_options().authority == "colin",
		"Ricochet A and heading retain the pilot selection")
	panel.show_pilot({"active":true,"authority":"manual"}, false)
	check(panel._authority.disabled and panel.mission_options().authority == "manual", "Live selector follows actual handover")
	panel.set_editable(false)
	panel.show_pilot({"active":false}, true)
	check(not panel._authority.disabled and panel.mission_options().authority == "colin",
		"Preflight pilot returns after a run even when departure is locked")
	workspace.set_mission_family("harpie")
	check(panel.mission_options().authority == "colin", "Per-vehicle pilot survives changing vehicles")
	app.latest = {"run_id": "launch", "departure_heading_deg": 90.0, "active": true,
		"harpie": {"proof": {"launch_surface": {"center": [200.0, 2700.0, 297.0], "half": [20.0, 22.0, 3.0]}}},
		"observation": {"roll_pitch_heading_deg": [0.0, 0.0, 90.0], "gnss_velocity_mps": [0.0, 0.0, 0.0]}}
	app.live_vehicle_family = "harpie"
	app.camera_mode = 0
	app.chase_initialised = false
	app.aircraft.global_position = Vector3(219.63, 300.0, -2700.0)
	app.update_camera(0.016)
	var eye := app.camera.global_position
	check(eye.x < 212.0 and eye.y > 302.0 and absf(eye.z + 2700.0) < 0.01,
		"Harpie chase starts behind the rider on the ground, aligned with the selected roof")
	app.latest.observation.roll_pitch_heading_deg = [0.0, -90.0, 270.0]
	app.latest.observation.gnss_velocity_mps = [0.0, 0.0, -32.0]
	app.aircraft.global_position = Vector3(223.0, 297.0, -2700.0)
	app.update_camera(0.016)
	var aim: Vector3 = app.aircraft.global_position + Vector3.UP * 0.42
	eye = app.camera.global_position
	var crossing := aim.lerp(eye, (aim.x - 220.0) / (aim.x - eye.x))
	check(crossing.y >= 300.29 and absf(eye.z + 2700.0) < 0.01 and app.camera.global_basis.is_finite()
		and (-app.camera.global_basis.z).dot((aim-eye).normalized()) > 0.999,
		"Vertical dive retains heading and the camera ray clears the actual roof edge")
	app.latest.observation.roll_pitch_heading_deg = [0.0, -10.0, 180.0]
	app.latest.observation.gnss_velocity_mps = [0.0, -40.0, -4.0]
	app.aircraft.global_position = Vector3(237.0, 280.0, -2692.0)
	app.update_camera(0.016)
	check(app.chase_heading > PI / 2.0 and app.chase_heading < deg_to_rad(105.0),
		"Heading follows a turn smoothly without a camera flip")
	for frame in 90:
		app.update_camera(1.0 / 60.0)
	check(app.camera.global_position.z < -2700.0 and absf(app.camera.global_position.x - 237.0) < 0.1,
		"Southbound Harpie chase settles on the new heading")
	app.live_vehicle_family = "phantom"
	app.bridge._stock_variant = app.bridge.scenario.aircraft
	app.bridge._last_snapshot_msec = Time.get_ticks_msec()
	app.flight_command = ""
	app.flight_command_error = ""
	app.latest = app.view([35.0, 50.0], 90.0)
	app.latest.merge({"vehicle_family":"phantom","active":true,"mode":"live","run_id":"pilot-fixture",
		"authority":"colin","pilot_owner":null,"paused":true}, true)
	app.bridge.last_view = app.latest
	app.refresh_flight_controls()
	app.update_hud()
	check(app.pilot_button.visible and not app.pilot_button.disabled and app.pilot_button.text == "Take control"
			and app.pause_button.text == "Resume" and app.status.text.contains("Awaiting pilot"),
		"A paused external flight can resume or change pilots independently")
	app.pilot_button.pressed.emit()
	check(app.bridge._session_command.get("body") == {"run_id":"pilot-fixture","paused":true,"authority":"manual"}
		and app.pilot_button.disabled, "Take control fences the current run and blocks duplicate clicks")
	app.bridge._session_command.clear()
	app.flight_command = ""
	app.latest.authority = "manual"
	app.latest.paused = false
	app.refresh_flight_controls()
	check(app.pilot_button.text == "Hand to Colin" and app.pause_button.text == "Pause", "Pilot handoff stays visible during manual flight")
	app.pilot_button.pressed.emit()
	check(app.bridge._session_command.get("body") == {"run_id":"pilot-fixture","paused":true,"authority":"colin"},
		"Returning control uses the same live flight without a fresh launch")
	app.bridge._session_command.clear()
	app.bridge._last_snapshot_msec = Time.get_ticks_msec()
	var safe := {"start":[25., 20.], "heading_deg":10., "position_sha256":"a".repeat(64)}
	check(app.bridge.select_vehicle("r6", "", "", "calm", safe), "Request Argon safe position on switch")
	app.dispatch()
	check(app.transport.sent.back().path == "/api/model-preview" and app.transport.sent.back().body.get("position_sha256") == safe.position_sha256,
		"Selection forwards the same position digest as placement")
	app.transport.response.emit({"data":{}, "error":"Position changed"})
	surface.queue_free()
	await process_frame
	print(JSON.stringify({"placement_checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
