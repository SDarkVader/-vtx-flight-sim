extends SceneTree
## Offline UI probe. Takes a surveyed Meridian world JSON and a private output folder.
## No game entry point, command transport or player data is involved.

const Selector = preload("res://ui/road_vehicle_selector.gd")
const Map = preload("res://ui/road_navigation_map.gd")
const MissionPanel = preload("res://ui/road_mission_panel.gd")
var failures := 0
var checks := 0
var calls: Array = []
var holder := Selector.new()
var context := {"departures": {}, "weather": "calm", "last_position": null, "berth": "", "destination": []}


class PlacementFlow extends "res://main.gd":
	# No scene entry or backend startup. Only the command completion path runs.
	func refresh_flight_controls() -> void:
		pass

	func on_fault(_message: String) -> void:
		pass

	func release_fixture() -> void:
		for node in [aircraft, camera, world, _vehicle_legend]:
			node.free()


class ParkedBridge:
	var last_view := {}
	var calls := []
	var parked := true
	func has_fresh_snapshot() -> bool:
		return true
	func can_place_vehicle(_family: String) -> bool:
		return parked
	func select_vehicle(family: String, berth: String, profile: String, weather: String, departure: Dictionary, place: bool) -> bool:
		calls.append([family, berth, profile, weather, departure, place])
		return true


func _pick(chart: Map, xy: Vector2) -> void:
	chart.focus_on(xy, 800.0)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = chart.size * .5
		event.button_index = MOUSE_BUTTON_RIGHT
		event.pressed = down
		chart._gui_input(event)
	chart.commit_pending_pick()


func _initialize() -> void:
	root.unfocusable = true
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		push_error(label)
		failures += 1


func _select(menu: OptionButton, i: int) -> void:
	menu.select(i)
	menu.item_selected.emit(i)


func _shot(path: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for i in 3:
		await RenderingServer.frame_post_draw
	_check(root.get_texture().get_image().save_png(path) == OK, path)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var world: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var scenario := {"start_configuration": "vtol", "start_heading_deg": 90.0}
	var original := Map.new()
	root.add_child(original)
	original.configure(world)
	original.hide()
	holder.meridian = true
	root.add_child(holder)
	holder.update_view("unselected", "", false, true)
	holder.page_requested.connect(holder.page.present.bind(world, scenario, context, original))
	holder.vehicle_requested.connect(func(family: String, berth: String, profile: String) -> void:
		calls.append([family, berth, profile, holder.pending.duplicate(true)]))
	_check(not holder.page_open(), "Never shown automatically")
	holder._change.pressed.emit()
	var page := holder.page
	_check(holder.page_open() and page._rows.size() == 6, "All six choices")
	page._rows.r6.pressed.emit()
	_check(page._art != null and page._art.get_width() >= 660, "Confirmed R6 portrait")
	await _shot(args[1].path_join("change-r6.png"))
	_check(page._point.start == page._draft.airport_bay(world.vaderland).start, "R6 W1 start")
	page._rows["nevaldi-nv001"].pressed.emit()
	_check(calls.is_empty(), "No command from browsing")
	_check(page._choices.item_count > 5, "Surveyed presets")
	var i := 1
	for index in page._choices.item_count:
		if page._choices.get_item_text(index).begins_with("Scree Pass"):
			i = index
			break
	_select(page._choices, i)
	await _shot(args[1].path_join("change-vehicle.png"))
	_check(page._load.get_rect().end.x <= page.size.x, "Load within page")
	_check(not page._choices.get_rect().intersects(page._heading.get_rect()), "Preset and heading independent")
	_check(page._art != null and page._art.get_width() >= 660, "Assembled Nevaldi portrait")
	var expected: Dictionary = page._draft.departure_draft()
	page._load.pressed.emit()
	page._load.pressed.emit()
	page.close()
	_check(page.visible and page._progress.visible, "Loading until backend reply")
	_check(calls.size() == 1 and calls[0][0] == "nevaldi-nv001", "Single load")
	_check(calls[0][3].departure.start == expected.start and calls[0][3].departure.heading_deg == expected.heading_deg, "Coordinates and heading")
	holder.finish("Placement rejected")
	_check(page.visible and not page._load.disabled and page._message.text == "Placement rejected", "Retry after rejection")
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = page.chart.size * .5 + Vector2(14, 29)
		event.button_index = MOUSE_BUTTON_RIGHT
		event.pressed = down
		page.chart._gui_input(event)
	page.chart.commit_pending_pick()
	_check(page._point.start != expected.start and page._choices.selected == 0, "Right click sets A")
	if page._draft.has_method("road_heading"):
		_select(page._choices, 2)
		page._heading.value = 47.6
		var bearing: Variant = page._draft.call("road_heading")
		_check(bearing != null and not page._align.disabled, "Road alignment offered on station approach")
		_check(is_equal_approx(page._point.heading_deg, 47.6), "Manual heading is not replaced automatically")
		page._align.pressed.emit()
		_check(bearing != null and is_equal_approx(page._point.heading_deg, bearing), "Align only on request")
	page.close()
	_check(not holder.page_open() and calls.size() == 1, "Back cancels without command")
	holder._change.pressed.emit()
	page._rows.harpie.pressed.emit()
	_check(not page._align.visible, "No alignment on a ledge")
	_check(page.chart.pick_enabled and page._point.start == [-6954.0, 6410.37], "Cirque launch setback")
	_select(page._weather, 1)
	page._load.pressed.emit()
	_check(calls[-1][3].weather == "headwind" and calls[-1][3].departure.is_empty(), "Harpie fixed launch and weather")
	holder.finish("")
	_check(not page.visible, "Close after success")
	holder._change.pressed.emit()
	page._rows.ricochet.pressed.emit()
	_check(page._load.disabled and page.chart.pick_enabled, "Require profile")
	_check(page._point.start == [157.0, -655.0] and page._point.heading_deg == 0, "Airport berth in world coordinates")
	var planing := page._art
	_select(page._berth, 1)
	_select(page._profile, 2)
	_check(page._art != null and page._art != planing, "Hydrofoil capture")
	_check(page._point.start == [838.0, -1215.0] and page._point.heading_deg == 180, "Lantern Marina berth in world coordinates")
	page._load.pressed.emit()
	_check(calls[-1][1] == "ricochet-marina" and calls[-1][2] == "rc01-hydrofoil-ski-v1", "Hull and profile")
	holder.finish("")
	holder._change.pressed.emit()
	page._rows.habilis.pressed.emit()
	_check(page._point.start == [640.0, -1290.0] and page._point.heading_deg == 90, "Habilis deep water")
	page._rows.phantom.pressed.emit()
	var live := MissionPanel.new()
	root.add_child(live)
	live.set_family("phantom")
	live.configure(world, scenario)
	live.set_editable(true)
	for index in page._choices.item_count:
		if page._choices.get_item_text(index).ends_with("VTOL deck"):
			_select(page._choices, index)
			break
	_check(page._choices.selected > 0, "Station deck available")
	_check(page._mode.disabled and page._mode.get_selected_metadata() == "vtol", "Station deck uses vertical departure")
	var deck_index := page._choices.selected
	page._heading.value = fmod(page._heading.value + 1.0, 360.)
	_check(page._choices.selected == 0 and page._mode.disabled and page._mode.get_selected_metadata() == "vtol", "Heading edits keep deck departure vertical")
	_select(page._choices, deck_index)
	page._load.pressed.emit()
	var sent: Dictionary = calls[-1][3]
	_check(sent.preset.ends_with("VTOL deck"), "Exact deck heading on load")
	live.restore_departure(sent.departure.start, sent.departure.heading_deg)
	page.confirm_preset(sent, live, "phantom")
	_check(live.route().name == sent.preset and not live.mission_options().ignore_scenery_collisions, "Deck identity and collisions")
	live.set_map_point(true, Vector2(100., 200.))
	live._offer_last_stop({"variant":"phantom-a10d", "xy_m":[100., 200.], "heading_deg":live.departure_draft().heading_deg,
		"configuration":"road", "position_sha256":"a".repeat(64)})
	var saved := {"family":"phantom", "preset":"Last safe position", "departure":live.departure_draft()}
	saved.departure.position_sha256 = "b".repeat(64)
	page.confirm_preset(saved, live, "phantom")
	_check(live.departure_choices().selected == 0, "Do not adopt a newer safe position with the same coordinates")
	saved.departure.position_sha256 = "a".repeat(64)
	page.confirm_preset(saved, live, "phantom")
	_check(live.departure_draft().get("position_sha256") == saved.departure.position_sha256, "Confirm matching save checksum")
	holder.finish("")
	# Exercise the actual right-button event, local draft and explicit submit.
	for family: String in ["phantom", "r6", "nevaldi-nv001", "habilis"]:
		holder._change.pressed.emit()
		page._rows[family].pressed.emit()
		var xy := Vector2(640.25, -1290.5) if family == "habilis" else Vector2(1.25, 800.5)
		var previous := calls.size()
		_pick(page.chart, xy)
		_check(calls.size() == previous and page._point.start == [xy.x, xy.y], family + " right click changes draft only")
		page._load.pressed.emit()
		_check(calls.size() == previous + 1 and calls[-1][3].departure.start == [xy.x, xy.y], family + " exact placement")
		holder.finish("")

	holder._change.pressed.emit()
	page._rows.harpie.pressed.emit()
	var count := calls.size()
	_pick(page.chart, Vector2(250.25, 2769.5))
	page._heading.value = 147.3
	_check(page._heading.visible and page._heading.editable and page._point.start == [250.25,2769.5] and calls.size() == count, "Harpie keeps exact requested coordinates")
	_check(not page._heading.get_rect().intersects(page._weather.get_rect()), "Independent Harpie heading")
	_select(page._weather, 2)
	page._load.pressed.emit()
	var parked := ParkedBridge.new()
	var draft: Dictionary = calls[-1][3]
	_check(draft.get("place_after_select") == true and draft.weather == "crosswind-gust", "Harpie explicitly requested")
	_check(is_equal_approx(draft.departure.heading_deg, 147.3), "Harpie compass bearing")
	parked.last_view = {"harpie":{"weather":"calm"}}
	_check(not page.place_selected(draft, parked).is_empty() and parked.calls.is_empty(), "Changed weather rejected")
	parked.last_view.harpie.weather = draft.weather
	var flow := PlacementFlow.new()
	flow.bridge.free()
	flow.bridge = parked
	flow.live_vehicle_family = "harpie"
	flow.road_vehicle_selector = holder
	flow.flight_command = "vehicle/select"
	flow.on_session_command_finished("vehicle/select", "")
	_check(flow.flight_command == "vehicle/place" and page.visible and page._busy and parked.calls.size() == 1 and parked.calls[-1][5] and parked.calls[-1][4] == draft.departure, "Harpie awaits parked-only placement")
	flow.on_session_command_finished("vehicle/select", "")
	_check(parked.calls.size() == 1 and page._busy, "Duplicate selection receipt ignored")
	flow.on_session_command_finished("vehicle/place", "")
	_check(not page.visible and holder.pending.is_empty(), "Close only after placement confirmation")
	holder._change.pressed.emit()
	page._rows.ricochet.pressed.emit()
	_select(page._profile, 1)
	count = calls.size()
	_pick(page.chart, Vector2(0., 800.))
	_check(page._load.disabled and calls.size() == count, "Reject land before selecting hull")
	_pick(page.chart, Vector2(640.25, -1290.5))
	page._heading.value = 209.6
	_check(not page._load.disabled and calls.size() == count and page._point.start == [640.25,-1290.5], "Exact water pick")
	_check(page._heading.editable and not page._heading.get_rect().intersects(page._profile.get_rect()), "Independent Ricochet heading")
	page._load.pressed.emit()
	draft = calls[-1][3]
	_check(draft.get("place_after_select") == true and draft.departure.start == [640.25,-1290.5], "Ricochet water submitted")
	_check(is_equal_approx(draft.departure.heading_deg, 209.6), "Ricochet compass bearing")
	parked.calls.clear()
	parked.last_view = {"boat":{"id":"other","profile_id":draft.profile}}
	_check(not page.place_selected(draft, parked).is_empty() and parked.calls.is_empty(), "Different boat rejected")
	parked.last_view.boat.id = draft.boat_id
	parked.last_view.boat.profile_id = "other"
	_check(not page.place_selected(draft, parked).is_empty() and parked.calls.is_empty(), "Different ski profile rejected")
	parked.last_view.boat.profile_id = draft.profile
	parked.parked = false
	_check(not page.place_selected(draft, parked).is_empty() and parked.calls.is_empty(), "Underway hull rejected")
	parked.parked = true
	flow.live_vehicle_family = "ricochet"
	flow.flight_command = "vehicle/select"
	flow.on_session_command_finished("vehicle/select", "")
	_check(page._busy and parked.calls.size() == 1 and parked.calls[-1][5] and parked.calls[-1][4] == draft.departure, "Ricochet parked-only placement")
	flow.on_session_command_finished("vehicle/place", "Hull clearance failed")
	_check(page.visible and "Hull clearance failed" in page._message.text and not page._busy, "Keep draft on refusal")
	flow.release_fixture()
	flow.free()
	_select(page._berth, 0)
	_check(page._point.start == [157.0,-655.0] and not page._place_after_select, "Berth reselection cancels pick")
	page.close()
	holder.update_view("phantom", "", true, true)
	holder._change.pressed.emit()
	_check(page._load.disabled, "Cannot replace a running flight with itself")
	page._rows.habilis.pressed.emit()
	_check(not page._load.disabled and "ends" in page._message.text, "Live switch warning")
	holder.update_view("phantom", "", true, false)
	_check(page._load.disabled, "Handover respects availability")
	page.close()
	print("Change Vehicle UI: ", checks, " checks, ", failures, " failed")
	quit(1 if failures else 0)
