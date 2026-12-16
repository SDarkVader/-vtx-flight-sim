extends SceneTree
## UI-only survey of alpine road headings. Supply a Meridian world JSON after --.
const MissionPanel := preload("res://ui/road_mission_panel.gd")
const START := Vector2(-2554.42, 5750.47)
var panel := MissionPanel.new()
var edits := 0
var failures := 0
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)


func run() -> void:
	var world: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	root.add_child(panel)
	panel.departure_edited.connect(func() -> void: edits += 1)
	panel.configure(world, {"start_heading_deg": 90.0})
	panel.set_editable(true)
	for family: String in ["phantom", "r6", "nevaldi-nv001"]:
		panel.set_family(family)
		panel.set_map_point(false, Vector2(31, -42))
		panel.departure_heading().value = 90.0
		panel.set_map_point(true, START)
		var initial := panel.route()
		var count := edits
		check(initial.heading_deg == 90.0 and is_equal_approx(panel.road_heading(), 68.3), "Offer bearing without turning")
		check(panel._align_road.visible and not panel._align_road.disabled, "Visible road control")
		panel._align_road.pressed.emit()
		check(edits == count + 1 and is_equal_approx(panel.route().heading_deg, 68.3), "One heading edit")
		check(panel.route().start == initial.start and panel.route().destination == initial.destination, "Retain A and B")
		check(panel._align_road.disabled, "Aligned")
		panel._cardinals[3].pressed.emit()
		check(is_equal_approx(panel.road_heading(), 248.3) and panel.departure_heading().value == 270.0, "Nearest reverse direction")
		panel.align_to_road()
		check(is_equal_approx(panel.departure_heading().value, 248.3), "Reverse alignment")
		panel._heading_slider.value = 41.7
		check(is_equal_approx(panel.departure_draft().heading_deg, 41.7), "Manual override")
		panel.set_editable(false)
		count = edits
		panel.align_to_road()
		check(edits == count and panel.road_heading() == null and not panel._align_road.visible, "Placement lock")
		panel.set_editable(true)
		var right := Vector2.from_angle(deg_to_rad(-68.261769))
		panel.set_map_point(true, START + right * 7.9)
		check(panel.road_heading() != null, "Inside the 16 m deck")
		panel.set_map_point(true, START + right * 8.2)
		check(panel.road_heading() == null, "Outside the actual edge")
		print(family, " at ", initial.start, " headings 68.3 and 248.3")
	for family: String in ["harpie", "ricochet", "habilis"]:
		panel.set_family(family)
		panel.restore_departure([START.x, START.y], 90.0)
		check(panel.road_heading() == null and not panel._align_road.visible, "No alignment on water or a ledge")

	panel.set_family("phantom")
	panel.set_map_point(true, START)
	panel._ignore.button_pressed = true
	check(panel.road_heading() == null, "No alpine road without scenery")
	panel._ignore.button_pressed = false
	panel.show_pilot({"last_position": {"variant": "phantom-a10d", "position_sha256": "saved", "configuration": "road",
		"xy_m": [-2554.421234, 5750.473456], "heading_deg": 90.12345}}, true)
	var choices := panel.departure_choices()
	choices.select(panel._last_stop)
	choices.item_selected.emit(panel._last_stop)
	var saved := panel.departure_draft()
	panel.align_to_road()
	check(saved.has("position_sha256") and saved == panel.departure_draft(), "Retain exact saved position")
	choices.select(panel._first_special)
	choices.item_selected.emit(panel._first_special)
	check(panel.road_heading() == null and panel._deck_selected, "No aligning to the road below cargo")

	var survey: Dictionary = world.vaderland.meridian_alpine
	panel.set_family("nevaldi-nv001")
	var seen := 0
	for slab: Dictionary in panel._road_slabs:
		var original: bool = slab.role == "station"
		var axis: Array = survey.original if original else survey.points
		var i := int(str(slab.id).get_slice("-", 2)) if original else int(slab.section)
		var a := Vector2(axis[i][0], axis[i][1])
		var b := Vector2(axis[i + 1][0], axis[i + 1][1])
		panel.set_map_point(true, (a + b) * 0.5)
		var target := rad_to_deg(atan2(b.x - a.x, b.y - a.y))
		var result: Variant = panel.road_heading()
		check(result != null and absf(wrapf(result - target, -90.0, 90.0)) < 0.1, "Measured road axis " + str(slab.id))
		seen += 1
	check(seen == survey.points.size() + survey.original.size() - 2, "All mountain and underpass panels")
	panel.set_map_point(true, START)
	panel.configure({"default_departure": [START.x, START.y], "default_destination": [0, 0]}, {})
	check(panel.road_heading() == null, "No stale road after a survey change")
	print(seen, " alpine slabs, ", checks, " checks, ", failures, " failures")
	quit(int(failures > 0))
