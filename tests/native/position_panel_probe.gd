extends SceneTree
const PanelScript = preload("res://ui/road_mission_panel.gd")
var checks := 0
var failures := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAILED  ", message)
	else:
		print("PASS  ", message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	OS.set_environment("VTX_RECORDING_PROFILE", "compact")
	var panel := PanelScript.new()
	root.add_child(panel)
	panel.configure({"half_m": 6500.0, "default_departure": [-3885.0, 0.0], "default_destination": [300.0, 0.0]}, {})
	panel.set_family("phantom")
	panel.set_editable(true)
	var initial: int = panel._presets.item_count
	var position := {"xy_m": [-3867.932873, 0.098734], "heading_deg": 131.59241, "configuration": "road", "variant": "phantom-a10d"}
	position.position_sha256 = "a".repeat(64)
	var view := {"active":false, "position_enabled":true, "last_position":position}
	panel.show_pilot(view, true)
	check(panel._presets.item_count == initial + 1 and panel._presets.get_item_text(initial) == "Last safe position", "offer last safe position")
	check(panel.route().is_empty(), "no automatic relocation")
	check(not panel.mission_options().has("engineering_recording"), "engineering off by default")
	panel.show_pilot(view, true)
	check(panel._presets.item_count == initial + 1, "repeat view cannot duplicate the preset")
	panel.set_map_point(false, Vector2(32, 39))
	panel._presets.select(initial)
	panel._choose_preset(initial)
	check(panel.route().start == position.xy_m and panel.route().heading_deg == position.heading_deg, "launch keeps full precision")
	check(panel.departure_draft().start == position.xy_m and panel.departure_draft().heading_deg == position.heading_deg, "preview keeps full precision")
	check(panel.route().destination == [32.0,39.0], "preserve the player's destination")
	panel.set_map_point(false, Vector2(31, 17))
	check(panel.route().start == position.xy_m and panel.route().destination == [31., 17.], "editing B preserves saved A")
	check(panel.route().position_sha256 == position.position_sha256 and panel.departure_draft().position_sha256 == position.position_sha256, "same saved location for preview and launch")
	panel._authority.select(1)
	panel.show_pilot(view, true)
	check(not panel.record_engineering.disabled and not panel.mission_options().has("engineering_recording"), "Colin can fly with recording off")
	panel.record_engineering.button_pressed = true
	check(panel.mission_options().get("engineering_recording") == true, "engineering opt-in reaches mission")
	panel._authority.select(0)
	panel.show_pilot(view, true)
	check(panel.mission_options().get("engineering_recording") == true, "changing pilot preserves recording choice")
	panel.set_map_point(true, Vector2(4, 8))
	check(panel.route().start == [4.0,8.0] and not panel.route().has("position_sha256"), "manual placement wins")
	panel.set_family("r6")
	panel.show_pilot(view, true)
	check(panel._presets.item_count == initial and not panel.record_engineering.button_pressed, "vehicle switch clears other aircraft point and recording choice")
	panel.show_pilot({"active":false, "last_position":{"variant":"r6","xy_m":[1]}},true)
	check(panel._presets.item_count == initial, "malformed point ignored")
	panel.show_pilot({"active":true, "authority":"colin"}, false)
	check(not panel.record_engineering.visible, "no live toggle during Colin flight")
	for family in ["harpie", "ricochet"]:
		panel.set_family(family)
		if family == "harpie":
			panel.show_pilot({"active":false,"recording_optional":true,"stage":"ended"}, true)
			check(not panel.record_engineering.visible, "prepare-only cannot consume a new recording request")
		var prepared := {"active":false,"recording_optional":true}
		panel.show_pilot(prepared,true)
		check(panel.record_engineering.visible and not panel.mission_options().has("engineering_recording"), family+" starts off")
		panel._authority.select(1)
		panel.show_pilot(prepared,true)
		check(not panel.record_engineering.disabled and not panel.mission_options().has("engineering_recording"), family+" pilot independent")
		panel.record_engineering.button_pressed = true
		check(panel.mission_options().get("engineering_recording") == true, family+" engineering opt-in")
		panel.show_pilot({"active":true,"authority":"colin","recording_optional":true},false)
		check(not panel.record_engineering.visible, family+" no live toggle")
	print(checks, " checks, ", failures, " failures")
	quit(1 if failures else 0)
