extends Node3D

const BackendBridge = preload("res://runtime/bridge.gd")
const WorldView = preload("res://world/meridian_world.gd")
const AircraftView = preload("res://flight/phantom_view.gd")
const FlightInput = preload("res://flight/flight_input.gd")
const FlightActions = preload("res://flight/flight_actions.gd")
const HarpyView = preload("res://flight/harpy_view.gd")
const SpeedwayRouteMap = preload("res://world/speedway_route_map.gd")
const AdvancedGraphics = preload("res://graphics/advanced_graphics.gd")
const GraphicsSettings = preload("res://graphics/graphics_settings.gd")
const CockpitRadio = preload("res://radio/cockpit_radio.gd")
const DeveloperStudio = preload("res://tools/studio_window.gd")
const MeridianBenchmark = preload("res://benchmark/meridian_benchmark.gd")
const CAMERA_NAMES := ["Chase", "Cockpit", "Meridian", "Close orbit"]
const COCKPIT_CAMERA := 1
const ORBIT_CAMERA := 3
const ORBIT_START_DISTANCE := 20.0
const ORBIT_MIN_DISTANCE := 12.0
const ORBIT_MAX_DISTANCE := 60.0
const ORBIT_PITCH_LIMIT := PI * 75.0 / 180.0
const GUIDE_KEYBOARD := 0
const GUIDE_XBOX := 1
const SHORTCUTS := [
	["Pitch", ["pitch_up", "pitch_down"], "L stick"],
	["Roll", ["roll_left", "roll_right"], "L stick"],
	["Yaw", ["yaw_left", "yaw_right"], "R stick"],
	["Lift", ["collective_up", "collective_down"], "RT / LT"],
	["Boost", ["boost_up", "boost_down"], "RB / LB"],
	["Drive", ["wheel_drive"], ""],
	["Rotate", ["runway_rotate"], ""],
	["Legs", ["legs"], "A"],
	["Pods", ["pods_vertical", "pods_forward"], "D-pad"],
	["Camera", ["camera"], "View"],
	["Orbit", ["orbit_camera"], "View"],
	["Pause", ["pause"], "Menu"],
]
const PRESETS := [["Default", "default"], ["Arrow keys", "arrows"], ["Custom", "custom"]]
const GUIDE_SECTIONS := [
	["Flight", [
		["Lift up / down", ["collective_up", "collective_down"], "RT / LT", "Adjust and hold lift collective"],
		["Boost up / down", ["boost_up", "boost_down"], "RB / LB", "Adjust both forward boosters"],
		["Wheel drive", ["wheel_drive"], "", "Hold to drive the wheels on the runway"],
		["Pitch up / down", ["pitch_up", "pitch_down"], "Left stick back / forward", "Take over pitch up or down"],
		["Runway rotate", ["runway_rotate"], "", "Hold for +0.70. Release airborne to hold pitch angle"],
		["Roll left / right", ["roll_left", "roll_right"], "Left stick left / right", "Bank left or right"],
		["Yaw / heading trim", ["yaw_left", "yaw_right"], "Right stick left / right", "Q/E trim heading in flight, steer on the ground"],
	]],
	["Aircraft", [
		["Landing legs", ["legs"], "A", "Retract or extend all four legs"],
		["Pods vertical / forward", ["pods_vertical", "pods_forward"], "D-pad up / down", "Point the pods up for VTOL or forward"],
		["Wings deploy / stow", ["deploy_wings", "stow_wings"], "X / D-pad left", "Move the wings and canards"],
		["Wheel brakes", ["brakes"], "D-pad right", "Apply or release all four wheel brakes"],
		["Airbrake", ["airbrake"], "Hold B (½ s)", "Request ECU deceleration assistance"],
		["Direct collective", ["manual_collective"], "Press right stick", "Restore direct lift after airbraking"],
	]],
	["View and session", [
		["Cycle camera", ["camera"], "View", "Chase, cockpit, Meridian and orbit"],
		["Close orbit", ["orbit_camera"], "Cycle with View", "Right-drag to orbit, wheel to zoom"],
		["Start flight", ["start"], "Menu", "Start the Phantom in VTOL configuration"],
		["Pause / resume", ["pause"], "Menu", "Pause or resume the current flight"],
		["Arm Xbox pad", ["arm_pad"], "Press left stick", "Centre the pad first, then arm it"],
		["Controls", ["help"], "Y", "Open or close the full legend"],
		["Close application", ["close"], "Window close button", "Exit VTX and its local simulator"],
	]],
]

const INK := Color("#e8f0ee")
const SUBDUED := Color("#a5bab8")
const ACCENT := Color("#94ebd1")
const WARNING := Color("#ffbf80")
const AIRCRAFT_CONFIG := "58d12857e3d38b50deeefa982974f4e54bd37f72823218a3e5c31b9000144ba3"

var bridge = BackendBridge.new()
var world = WorldView.new()
var aircraft = AircraftView.new()
var pilot := FlightInput.new()
var camera := Camera3D.new()
var latest: Dictionary = {}
var world_data: Dictionary = {}
var world_ready := false
var flight_ready := false
var flight_command := ""
var flight_command_error := ""
var closing := false
var camera_mode := 0
var camera_override := -1
var camera_picker: OptionButton
var cockpit_look := Vector2.ZERO
var chase_initialised := false
var chase_run_id: Variant = null
var chase_anchor := Vector3.ZERO
var chase_heading := 0.0
var orbit_initialised := false
var orbit_azimuth := 0.0
var orbit_elevation := 0.0
var orbit_distance := ORBIT_START_DISTANCE
var snapshot_usec := 0
var start_pad_id := -1
var rebase_after_airbrake := false
var launched_usec := 0
var verify_only := false
var control_smoke := false
var benchmark_requested := false
var benchmark_input_path := ""
var benchmark_receipt_path := ""
var benchmark_frame_cap := -1
var benchmark_use_profile := false
var benchmark_vsync := true
var receipt_path := ""
var screenshot_path := ""
var receipt_armed := false
var smoke_command_sent := false
var smoke_start_s := -1.0
var ready_frame_count := 0

var status: Label
var instruments: Label
var start_button: Button
var pause_button: Button
var end_button: Button
var departure_picker: OptionButton
var pad_status: Label
var configuration: Label
var footer_panel: PanelContainer
var pitch_row: HBoxContainer
var pitch_slider: HSlider
var pitch_readout: Label
var pitch_hold_readout: Label
var yaw_trim_readout: Label
var yaw_trim_button: Button
var help_button: Button
var help_panel: PanelContainer
var graphics_button: Button
var graphics_panel: AdvancedGraphics
var radio_button: Button
var radio: CockpitRadio
var developer_studio: DeveloperStudio
var help_header: HBoxContainer
var help_scroll: ScrollContainer
var help_body: VBoxContainer
var help_device_buttons: Array[Button] = []
var help_key_cells: Array[HBoxContainer] = []
var help_pad_cells: Array[Label] = []
var help_pad_keyboard: Dictionary[Label, String] = {}
var help_key_buttons: Dictionary[String, Button] = {}
var shortcut_row: HBoxContainer
var shortcut_identity: Label
var shortcut_keys: Array[Label] = []
var preset_row: HBoxContainer
var preset_picker: OptionButton
var binding_status: Label
var capture_action := ""
var help_device := GUIDE_KEYBOARD
var expanded_cockpit := false
var scene_quality := "high"
var speedway_button: Button
var speedway_panel: PanelContainer
var speedway_picker: OptionButton
var speedway_map: SpeedwayRouteMap
var speedway_route: Dictionary = {}
var speedway_dawn := false


func _ready() -> void:
	launched_usec = Time.get_ticks_usec()
	get_tree().auto_accept_quit = false
	var scenario := ""
	for arg in OS.get_cmdline_user_args():
		if arg == "--readiness-only":
			verify_only = true
		elif arg == "--control-smoke":
			verify_only = true
			control_smoke = true
		elif arg.begins_with("--receipt="):
			receipt_path = arg.trim_prefix("--receipt=")
		elif arg.begins_with("--screenshot="):
			screenshot_path = arg.trim_prefix("--screenshot=")
		elif arg.begins_with("--camera-view="):
			var choice := arg.trim_prefix("--camera-view=").replace("-", " ")
			for index in CAMERA_NAMES.size():
				if CAMERA_NAMES[index].nocasecmp_to(choice) == 0:
					camera_override = index
		elif arg.begins_with("--scenario="):
			scenario = arg.trim_prefix("--scenario=")
		elif arg == "--speedway-dawn":
			speedway_dawn = true
		elif arg == "--meridian-benchmark":
			benchmark_requested = true
		elif arg.begins_with("--meridian-benchmark="):
			benchmark_requested = true
			benchmark_input_path = arg.trim_prefix("--meridian-benchmark=")
		elif arg.begins_with("--benchmark-fps="):
			var cap := arg.trim_prefix("--benchmark-fps=")
			if cap.is_valid_int() and cap.to_int() >= 0:
				benchmark_frame_cap = cap.to_int()
		elif arg == "--benchmark-use-profile":
			benchmark_use_profile = true
		elif arg == "--benchmark-disable-vsync":
			benchmark_vsync = false
		elif arg.begins_with("--graphics-receipt="):
			benchmark_receipt_path = arg.trim_prefix("--graphics-receipt=")
	if scenario.is_empty():
		scenario = "standard" if verify_only else "playgrounds"
	bridge.select_scenario("standard" if benchmark_requested else scenario)
	if bridge.inspection_only():
		aircraft.free()
		aircraft = HarpyView.new()
		camera_mode = ORBIT_CAMERA
	if not benchmark_requested and not verify_only:
		if AdvancedGraphics.apply_saved_adapter():
			get_tree().quit()
			return
		pilot.load_key_bindings()
	var appearance := GraphicsSettings.load_settings()
	world.detailed_city = appearance.detailed_city
	expanded_cockpit = appearance.expanded_cockpit
	scene_quality = appearance.quality
	# Keep the loading HUD responsive while the bridge and first pose are verified.
	# Submitting the cold 3D scene can otherwise stall the first socket poll.
	if not benchmark_requested:
		get_viewport().disable_3d = true
	add_child(world)
	add_child(aircraft)
	camera.fov = 48.0
	camera.far = 32000.0
	camera.near = 0.15
	add_child(camera)
	camera.current = true
	camera.position = Vector3(-3830.0, 24.0, 66.0)
	camera.look_at(Vector3(-3885.0, 3.0, 0.0), Vector3.UP)
	create_hud()
	if camera_override >= 0 and not benchmark_requested:
		set_camera_mode(camera_override)
	if bridge.inspection_only():
		pause_button.hide()
		pitch_row.hide()
		pad_status.hide()
	if benchmark_requested:
		if benchmark_use_profile:
			GraphicsSettings.apply(get_viewport(), appearance)
		if benchmark_frame_cap >= 0 or not benchmark_use_profile:
			Engine.max_fps = maxi(0, benchmark_frame_cap)
		if not benchmark_vsync and DisplayServer.get_name() != "headless":
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED, get_window().get_window_id())
		start_meridian_benchmark()
		return
	Input.joy_connection_changed.connect(on_pad_connection)
	get_window().focus_exited.connect(on_focus_lost)
	add_child(bridge)
	bridge.ready_to_fly.connect(on_world)
	bridge.view_received.connect(on_measured_view)
	bridge.session_command_finished.connect(on_session_command_finished)
	bridge.fault.connect(on_fault)
	bridge.start()
	if verify_only:
		var startup_allowance := BackendBridge.START_TIMEOUT_MSEC / 1000.0
		get_tree().create_timer(startup_allowance + 60.0).timeout.connect(on_readiness_timeout)


func start_meridian_benchmark() -> void:
	bridge.free()
	if benchmark_input_path.is_empty():
		benchmark_input_path = OS.get_executable_path().get_base_dir().path_join("benchmark-data")
	if benchmark_receipt_path.is_empty():
		var output_folder := OS.get_environment("LOCALAPPDATA").path_join("VTX Meridian Graphics")
		if not output_folder.is_absolute_path():
			output_folder = ProjectSettings.globalize_path("user://graphics")
		DirAccess.make_dir_recursive_absolute(output_folder)
		var stamp := Time.get_datetime_string_from_system().replace(":", "-")
		benchmark_receipt_path = output_folder.path_join("meridian-%s-%d.json" % [stamp, OS.get_process_id()])
	var benchmark := MeridianBenchmark.new()
	add_child(benchmark)
	benchmark.start.call_deferred(self, benchmark_input_path, benchmark_receipt_path)


func create_hud() -> void:
	var hud := CanvasLayer.new()
	add_child(hud)

	var header := PanelContainer.new()
	hud.add_child(header)
	header.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	header.offset_left = 22
	header.offset_right = -22
	header.offset_top = 20
	header.add_theme_stylebox_override("panel", tray_style())
	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", 20)
	header.add_child(header_row)
	var scenario: Dictionary = bridge.scenario
	header_row.add_child(make_label("VTX  /  " + str(scenario.get("title", "Vaderland 33.1")).to_upper(), 25, ACCENT))
	header_row.add_child(make_label(str(scenario.get("aircraft_name", "Phantom A10-D")).to_upper(), 17, INK))
	status = make_label("Starting the local physics runtime", 17, SUBDUED)
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header_row.add_child(status)
	departure_picker = OptionButton.new()
	departure_picker.focus_mode = Control.FOCUS_NONE
	departure_picker.tooltip_text = "Phantom configuration for the next flight"
	departure_picker.add_item("VTOL start")
	departure_picker.set_item_metadata(0, "vtol")
	departure_picker.add_item("Road start")
	departure_picker.set_item_metadata(1, "road")
	departure_picker.select(1 if scenario.get("start_configuration") == "road" else 0)
	departure_picker.disabled = true
	departure_picker.visible = not scenario.get("inspection_only", false) and not benchmark_requested and not verify_only
	header_row.add_child(departure_picker)
	start_button = Button.new()
	start_button.focus_mode = Control.FOCUS_NONE
	start_button.text = str(scenario.get("action", "Start flight"))
	start_button.disabled = true
	start_button.pressed.connect(start_flight)
	header_row.add_child(start_button)
	pause_button = Button.new()
	pause_button.focus_mode = Control.FOCUS_NONE
	pause_button.text = "Pause"
	pause_button.disabled = true
	pause_button.pressed.connect(toggle_pause)
	header_row.add_child(pause_button)
	end_button = Button.new()
	end_button.focus_mode = Control.FOCUS_NONE
	end_button.text = "End run"
	end_button.tooltip_text = "End the current flight and retain its record"
	end_button.disabled = true
	end_button.hide()
	end_button.pressed.connect(end_flight)
	header_row.add_child(end_button)
	if bridge.scenario.get("speedway_routes", false) and not verify_only:
		create_speedway_picker(hud, header_row)

	footer_panel = PanelContainer.new()
	hud.add_child(footer_panel)
	footer_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	footer_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	footer_panel.offset_left = 22
	footer_panel.offset_right = -22
	footer_panel.offset_bottom = -21
	var footer_style := tray_style()
	footer_style.content_margin_top = 7
	footer_style.content_margin_bottom = 7
	footer_panel.add_theme_stylebox_override("panel", footer_style)
	var controls := VBoxContainer.new()
	controls.add_theme_constant_override("separation", 2)
	footer_panel.add_child(controls)
	instruments = make_label("ALT  —     AIRSPEED  —     V/S  —", 20, INK)
	controls.add_child(instruments)
	configuration = make_label("Landing legs   —", 17, INK)
	configuration.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	configuration.minimum_size_changed.connect(fit_controls_panel.call_deferred)
	controls.add_child(configuration)
	pad_status = make_label("Checking for an Xbox controller", 15, ACCENT)
	controls.add_child(pad_status)
	make_pitch_slider(controls)
	make_shortcut_row(controls)
	make_controls_panel(hud)
	if not benchmark_requested and not verify_only:
		camera_picker = OptionButton.new()
		camera_picker.name = "CameraView"
		camera_picker.focus_mode = Control.FOCUS_NONE
		camera_picker.tooltip_text = "Choose a camera. In the cockpit, drag to look and double-click to center."
		for title: String in CAMERA_NAMES:
			camera_picker.add_item(title)
		camera_picker.select(camera_mode)
		camera_picker.item_selected.connect(set_camera_mode)
		shortcut_row.add_child(camera_picker)
		graphics_panel = AdvancedGraphics.new()
		hud.add_child(graphics_panel)
		graphics_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
		graphics_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		graphics_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
		graphics_panel.configure(get_viewport(), camera)
		graphics_panel.appearance_applied.connect(on_graphics_appearance_applied)
		graphics_panel.quality_applied.connect(apply_scene_quality)
		graphics_panel.hide()
		graphics_panel.visibility_changed.connect(on_graphics_visibility_changed)
		radio = CockpitRadio.new()
		hud.add_child(radio)
		radio.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
		radio.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		radio.grow_vertical = Control.GROW_DIRECTION_BEGIN
		radio.hide()
		create_developer_studio(hud)
	if benchmark_requested or verify_only:
		start_button.hide()
		pause_button.hide()
		pitch_row.hide()
		shortcut_row.hide()
		if benchmark_requested:
			status.text = "Loading the Meridian graphics replay"
			instruments.text = "Fixed chase camera"
			configuration.text = "Warm-up and measured repeat"
			pad_status.hide()
	fit_controls_panel.call_deferred()


func create_speedway_picker(hud: CanvasLayer, header: HBoxContainer) -> void:
	speedway_button = Button.new()
	speedway_button.focus_mode = Control.FOCUS_NONE
	speedway_button.text = "Speedway map"
	speedway_button.disabled = true
	speedway_button.pressed.connect(func() -> void: speedway_panel.visible = not speedway_panel.visible)
	header.add_child(speedway_button)
	speedway_panel = PanelContainer.new()
	hud.add_child(speedway_panel)
	speedway_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	speedway_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	speedway_panel.offset_right = -22.0
	speedway_panel.offset_top = 83.0
	speedway_panel.add_theme_stylebox_override("panel", tray_style())
	var contents := VBoxContainer.new()
	contents.add_theme_constant_override("separation", 8)
	speedway_panel.add_child(contents)
	speedway_picker = OptionButton.new()
	speedway_picker.focus_mode = Control.FOCUS_NONE
	speedway_picker.item_selected.connect(select_speedway_route)
	contents.add_child(speedway_picker)
	speedway_map = SpeedwayRouteMap.new()
	contents.add_child(speedway_map)
	speedway_panel.hide()


func load_speedway_routes() -> void:
	if not is_instance_valid(speedway_picker):
		return
	var survey: Dictionary = world_data.get("vaderland", {})
	var course: Dictionary = survey.get("cathedral_speedway", {})
	var routes: Array[Dictionary] = []
	var default_index := 0
	for route: Dictionary in course.get("routes", []):
		if route.get("points", []).size() >= 2:
			routes.append(route)
		if not route.get("startable", false) or route.get("start", []).size() != 2 \
				or route.get("destination", []).size() != 2 or not route.has("heading_deg"):
			continue
		var label := str(route.get("name", "Route"))
		if route.get("id") == "jump-stage":
			label += " (experimental)"
		var index := speedway_picker.item_count
		speedway_picker.add_item(label)
		speedway_picker.set_item_metadata(index, route)
		if route.get("id") == bridge.scenario.get("route_id"):
			default_index = index
	speedway_map.configure(routes, survey.get("routes", []))
	if speedway_picker.item_count > 0:
		speedway_picker.select(default_index)
		select_speedway_route(default_index)
		speedway_button.disabled = false
		speedway_panel.show()


func select_speedway_route(index: int) -> void:
	var route: Variant = speedway_picker.get_item_metadata(index)
	speedway_route = route if route is Dictionary else {}
	speedway_map.select(str(speedway_route.get("id", "")))


func make_pitch_slider(controls: VBoxContainer) -> void:
	pitch_row = HBoxContainer.new()
	pitch_row.add_theme_constant_override("separation", 9)
	controls.add_child(pitch_row)
	pitch_row.add_child(make_label("Pitch demand", 15, SUBDUED))
	pitch_slider = HSlider.new()
	pitch_slider.custom_minimum_size = Vector2(182, 20)
	pitch_slider.min_value = -1.0
	pitch_slider.max_value = 1.0
	pitch_slider.step = 0.01
	pitch_slider.scrollable = false
	pitch_slider.focus_mode = Control.FOCUS_NONE
	pitch_slider.editable = false
	pitch_slider.tooltip_text = "Manual pitch demand from −1.00 nose-down to +1.00 nose-up"
	pitch_slider.value_changed.connect(on_pitch_slider_changed)
	pitch_row.add_child(pitch_slider)
	pitch_readout = make_label("+0.00", 15, INK)
	pitch_readout.custom_minimum_size.x = 49
	pitch_row.add_child(pitch_readout)
	pitch_hold_readout = make_label("Pitch hold off", 15, SUBDUED)
	pitch_hold_readout.custom_minimum_size.x = 115
	pitch_hold_readout.tooltip_text = "Space release holds the measured nose angle. Move the slider, pitch keys or armed pitch stick to take over."
	pitch_row.add_child(pitch_hold_readout)
	pitch_hold_readout.visible = expanded_cockpit
	yaw_trim_readout = make_label("Heading —   ·   Trim off", 15, SUBDUED)
	pitch_row.add_child(yaw_trim_readout)
	yaw_trim_readout.visible = expanded_cockpit
	yaw_trim_button = Button.new()
	yaw_trim_button.flat = true
	yaw_trim_button.focus_mode = Control.FOCUS_NONE
	yaw_trim_button.text = "Set yaw trim"
	yaw_trim_button.disabled = true
	yaw_trim_button.add_theme_font_size_override("font_size", 14)
	yaw_trim_button.add_theme_color_override("font_color", ACCENT)
	yaw_trim_button.pressed.connect(toggle_yaw_trim)
	pitch_row.add_child(yaw_trim_button)
	yaw_trim_button.visible = expanded_cockpit


func can_edit_pitch() -> bool:
	return not verify_only and not benchmark_requested and can_send_controls()


func update_pitch_slider() -> void:
	pitch_slider.editable = can_edit_pitch()
	pitch_slider.set_value_no_signal(pilot.pitch_target)
	pitch_readout.text = "%+.2f" % pilot.pitch_target
	var held_angle: Variant = pilot.pitch_hold_angle_deg
	pitch_hold_readout.text = "Pitch hold off" if held_angle == null else "Pitch hold %+.1f°" % float(held_angle)
	pitch_hold_readout.visible = expanded_cockpit or held_angle != null


func on_pitch_slider_changed(value: float) -> void:
	if can_edit_pitch():
		pilot.set_manual_pitch(value)
	update_pitch_slider()


func update_yaw_trim() -> void:
	var heading: Variant = pilot.measured_yaw_heading_deg
	var selected: Variant = pilot.yaw_trim_heading_deg
	var current_text := "—" if heading == null else "%03d°" % (roundi(float(heading)) % 360)
	var trim_text := "off" if selected == null else "%03d°" % (roundi(float(selected)) % 360)
	yaw_trim_readout.text = "Heading %s   ·   Trim %s" % [current_text, trim_text] if expanded_cockpit else "Trim %s" % trim_text
	yaw_trim_readout.visible = expanded_cockpit or selected != null
	yaw_trim_button.visible = expanded_cockpit or selected != null
	yaw_trim_button.text = "Set yaw trim" if selected == null else "Release trim"
	var observation: Dictionary = latest.get("observation", {})
	var rate_mode: bool = observation.get("stability_mode") in ["attitude", "attitude_vs"]
	yaw_trim_button.disabled = not can_edit_pitch() or (selected == null and (
		heading == null or not rate_mode or observation.get("weight_on_wheels", true)))


func toggle_yaw_trim() -> void:
	if can_edit_pitch():
		if pilot.yaw_trim_heading_deg == null:
			pilot.capture_yaw_trim()
		else:
			pilot.clear_yaw_trim()
	update_yaw_trim()


func make_shortcut_row(controls: VBoxContainer) -> void:
	shortcut_row = HBoxContainer.new()
	shortcut_row.add_theme_constant_override("separation", 10)
	controls.add_child(shortcut_row)
	var shortcuts := HFlowContainer.new()
	shortcuts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shortcuts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	shortcuts.add_theme_constant_override("h_separation", 6)
	shortcuts.add_theme_constant_override("v_separation", 2)
	shortcut_row.add_child(shortcuts)
	shortcut_identity = make_label("", 14, ACCENT)
	shortcuts.add_child(shortcut_identity)
	for shortcut in SHORTCUTS:
		var entry := HBoxContainer.new()
		entry.add_theme_constant_override("separation", 5)
		shortcuts.add_child(entry)
		entry.add_child(make_label(shortcut[0], 14, SUBDUED))
		var key := make_label("", 14, INK)
		entry.add_child(key)
		shortcut_keys.append(key)
	help_button = Button.new()
	help_button.flat = true
	help_button.focus_mode = Control.FOCUS_NONE
	help_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	help_button.add_theme_font_size_override("font_size", 14)
	help_button.add_theme_color_override("font_color", ACCENT)
	help_button.pressed.connect(toggle_help)
	shortcut_row.add_child(help_button)
	graphics_button = Button.new()
	graphics_button.flat = true
	graphics_button.focus_mode = Control.FOCUS_NONE
	graphics_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	graphics_button.text = "Graphics"
	graphics_button.add_theme_font_size_override("font_size", 14)
	graphics_button.add_theme_color_override("font_color", ACCENT)
	graphics_button.pressed.connect(toggle_graphics)
	shortcut_row.add_child(graphics_button)
	radio_button = Button.new()
	radio_button.flat = true
	radio_button.focus_mode = Control.FOCUS_NONE
	radio_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	radio_button.text = "Radio"
	radio_button.add_theme_font_size_override("font_size", 14)
	radio_button.add_theme_color_override("font_color", ACCENT)
	radio_button.pressed.connect(toggle_radio)
	shortcut_row.add_child(radio_button)


func make_controls_panel(hud: CanvasLayer) -> void:
	help_panel = PanelContainer.new()
	hud.add_child(help_panel)
	help_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	help_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	help_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var guide_style := tray_style()
	guide_style.content_margin_top = 9
	guide_style.content_margin_bottom = 9
	help_panel.add_theme_stylebox_override("panel", guide_style)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	help_panel.add_child(rows)
	help_header = HBoxContainer.new()
	help_header.add_theme_constant_override("separation", 5)
	rows.add_child(help_header)
	var title := make_label("Controls", 21, INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	help_header.add_child(title)
	var devices := ButtonGroup.new()
	for device in ["Keyboard", "Xbox"]:
		var tab := Button.new()
		tab.text = device
		tab.focus_mode = Control.FOCUS_NONE
		tab.toggle_mode = true
		tab.button_group = devices
		tab.custom_minimum_size = Vector2(76, 26)
		tab.add_theme_font_size_override("font_size", 14)
		tab.add_theme_color_override("font_color", SUBDUED)
		tab.add_theme_color_override("font_pressed_color", ACCENT)
		tab.add_theme_color_override("font_hover_pressed_color", ACCENT)
		tab.pressed.connect(select_help_device.bind(help_device_buttons.size()))
		help_header.add_child(tab)
		help_device_buttons.append(tab)
	preset_row = HBoxContainer.new()
	preset_row.add_theme_constant_override("separation", 8)
	rows.add_child(preset_row)
	preset_row.add_child(make_label("Preset", 14, SUBDUED))
	preset_picker = OptionButton.new()
	preset_picker.focus_mode = Control.FOCUS_NONE
	preset_picker.add_theme_font_size_override("font_size", 14)
	preset_picker.get_popup().add_theme_font_size_override("font_size", 14)
	for preset in PRESETS:
		preset_picker.add_item(preset[0])
	preset_picker.item_selected.connect(select_binding_preset)
	preset_row.add_child(preset_picker)
	binding_status = make_label("", 14, SUBDUED)
	binding_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	binding_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	preset_row.add_child(binding_status)

	help_scroll = ScrollContainer.new()
	help_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	rows.add_child(help_scroll)
	help_body = VBoxContainer.new()
	help_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	help_body.add_theme_constant_override("separation", 3)
	help_scroll.add_child(help_body)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", -1)
	help_body.add_child(grid)
	for title_text in ["Control", "Binding", "What it does"]:
		grid.add_child(make_label(title_text, 14, SUBDUED))
	var key_style := {}
	for state in ["normal", "hover", "pressed", "focus"]:
		var style := help_button.get_theme_stylebox(state).duplicate() as StyleBox
		style.set_content_margin(SIDE_TOP, 0.0)
		style.set_content_margin(SIDE_BOTTOM, 0.0)
		key_style[state] = style
	for section in GUIDE_SECTIONS:
		var heading := make_label(section[0].to_upper(), 13, ACCENT)
		heading.custom_minimum_size.y = 20
		grid.add_child(heading)
		grid.add_child(Control.new())
		grid.add_child(Control.new())
		for row in section[1]:
			var action := make_label(row[0], 14, SUBDUED)
			action.custom_minimum_size.x = 165
			grid.add_child(action)
			var binding_cell := Control.new()
			binding_cell.custom_minimum_size = Vector2(170, 20)
			grid.add_child(binding_cell)
			var key_box := HBoxContainer.new()
			binding_cell.add_child(key_box)
			key_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			for key_action: String in row[1]:
				var key_button := Button.new()
				key_button.custom_minimum_size.x = 76
				key_button.clip_text = true
				key_button.focus_mode = Control.FOCUS_NONE
				key_button.add_theme_font_size_override("font_size", 14)
				for state in key_style:
					key_button.add_theme_stylebox_override(state, key_style[state])
				key_button.pressed.connect(begin_key_capture.bind(key_action))
				key_box.add_child(key_button)
				help_key_buttons[key_action] = key_button
			help_key_cells.append(key_box)
			var pad_key := make_label(row[2], 14, INK)
			binding_cell.add_child(pad_key)
			pad_key.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			help_pad_cells.append(pad_key)
			if row[2].is_empty():
				help_pad_keyboard[pad_key] = row[1][0]
			grid.add_child(make_label(row[3], 14, SUBDUED))
	# Horizontal overflow on very narrow windows is handled by the scroll container.
	help_scroll.custom_minimum_size.x = minf(640.0, help_body.get_combined_minimum_size().x)
	get_viewport().size_changed.connect(fit_controls_panel)
	select_help_device(GUIDE_KEYBOARD)
	help_panel.hide()


func select_help_device(device: int) -> void:
	end_key_capture()
	help_device = device
	for i in range(help_device_buttons.size()):
		help_device_buttons[i].set_pressed_no_signal(i == device)
	var show_pad := device == GUIDE_XBOX
	pad_status.visible = show_pad
	preset_row.visible = not show_pad
	for i in range(help_key_cells.size()):
		help_key_cells[i].visible = not show_pad
		help_pad_cells[i].visible = show_pad
	refresh_key_labels()
	binding_status.text = "Click a key to change it."
	fit_controls_panel.call_deferred()


func refresh_key_labels() -> void:
	for key_action in help_key_buttons:
		var button := help_key_buttons[key_action]
		var name := pilot.key_name(key_action)
		button.text = "Press a key" if key_action == capture_action else name
		button.tooltip_text = "Rebind %s (%s)" % [key_action.replace("_", " "), name]
	for label in help_pad_keyboard:
		label.text = pilot.key_name(help_pad_keyboard[label]) + "  ·  Keyboard"
	for i in range(PRESETS.size()):
		if PRESETS[i][1] == pilot.key_binding_preset():
			preset_picker.select(i)
			break
	update_control_hints()
	fit_controls_panel.call_deferred()


func update_control_hints() -> void:
	var show_pad := help_device == GUIDE_XBOX
	shortcut_identity.text = "Xbox One" if show_pad else "Keyboard · " + str(PRESETS[preset_picker.selected][0])
	help_button.text = "Controls   " + ("Y" if show_pad else pilot.key_name("help"))
	for i in range(SHORTCUTS.size()):
		var shortcut: Array = SHORTCUTS[i]
		var keys := PackedStringArray()
		for action: String in shortcut[1]:
			keys.append(pilot.key_name(action))
		shortcut_keys[i].text = shortcut[2] if show_pad else " / ".join(keys)
		var entry := shortcut_keys[i].get_parent() as Control
		entry.visible = not show_pad or not shortcut[2].is_empty()


func select_binding_preset(index: int) -> void:
	end_key_capture()
	var result := pilot.apply_key_preset(PRESETS[index][1])
	refresh_key_labels()
	binding_status.text = "%s selected." % PRESETS[index][0] if result == OK else "Could not save the preset."


func begin_key_capture(key_action: String) -> void:
	capture_action = key_action
	pilot.set_keyboard_capture(true)
	binding_status.text = "Press one key. Escape cancels."
	refresh_key_labels()


func end_key_capture() -> void:
	if capture_action.is_empty():
		return
	capture_action = ""
	pilot.set_keyboard_capture(false)
	refresh_key_labels()


func capture_key_event(event: InputEventKey) -> void:
	if capture_action.is_empty() or not event.pressed or event.echo:
		return
	var key := event.physical_keycode
	pilot.suppress_key(key)
	if key == KEY_ESCAPE:
		end_key_capture()
		binding_status.text = "Binding cancelled."
		return
	if event.get_physical_keycode_with_modifiers() != key or key in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
		binding_status.text = "Choose one key without modifiers."
		return
	var occupied := pilot.action_bound_to(key)
	if not occupied.is_empty() and occupied != capture_action:
		binding_status.text = "%s already controls %s. Choose another key." % [pilot.key_name(occupied), occupied.replace("_", " ")]
		return
	var result := pilot.bind_key(capture_action, key)
	if result == ERR_INVALID_PARAMETER:
		binding_status.text = "Choose a single keyboard key."
	elif result == OK:
		end_key_capture()
		binding_status.text = "Binding saved."
	else:
		binding_status.text = "Could not save the binding."


func fit_controls_panel() -> void:
	var viewport_size := get_viewport().get_visible_rect().size
	footer_panel.offset_top = footer_panel.offset_bottom - footer_panel.get_combined_minimum_size().y
	var guide_style := help_panel.get_theme_stylebox("panel")
	var guide_layout := help_header.get_parent() as VBoxContainer
	var header_height := help_header.get_combined_minimum_size().y
	var gap := guide_layout.get_theme_constant("separation")
	if preset_row.visible:
		header_height += preset_row.get_combined_minimum_size().y + gap
	var guide_bottom := footer_panel.offset_top - 8.0
	var available := viewport_size.y + guide_bottom - 83.0 - header_height - guide_style.get_minimum_size().y - gap
	help_scroll.custom_minimum_size.y = clampf(available, 0.0, help_body.get_combined_minimum_size().y)
	var content_width := help_body.get_combined_minimum_size().x
	var room := maxf(0.0, viewport_size.x - 44.0 - guide_style.get_minimum_size().x)
	help_scroll.custom_minimum_size.x = minf(content_width + 12.0, room)
	help_panel.offset_right = -22.0
	help_panel.offset_bottom = guide_bottom
	help_panel.reset_size()
	if is_instance_valid(graphics_panel):
		graphics_panel.dock_at(viewport_size + Vector2(-22.0, guide_bottom), 83.0)
	if is_instance_valid(radio):
		radio.offset_right = -22.0
		radio.offset_bottom = guide_bottom
		radio.reset_size()


func toggle_help() -> void:
	help_panel.visible = not help_panel.visible
	if help_panel.visible:
		if is_instance_valid(graphics_panel):
			graphics_panel.hide()
		if is_instance_valid(radio):
			radio.hide()
		fit_controls_panel()
	else:
		end_key_capture()


func toggle_graphics() -> void:
	if not is_instance_valid(graphics_panel):
		return
	help_panel.hide()
	end_key_capture()
	if is_instance_valid(radio):
		radio.hide()
	graphics_panel.toggle_panel()
	fit_controls_panel()


func toggle_radio() -> void:
	if not is_instance_valid(radio):
		return
	help_panel.hide()
	end_key_capture()
	if is_instance_valid(graphics_panel):
		graphics_panel.hide()
	radio.visible = not radio.visible
	fit_controls_panel()


func create_developer_studio(hud: CanvasLayer) -> void:
	developer_studio = DeveloperStudio.new()
	developer_studio.setup(func() -> Dictionary: return latest.duplicate(true), radio.add_producer_audio, tray_style())
	developer_studio.visibility_changed.connect(on_graphics_visibility_changed)
	hud.add_child(developer_studio)
	var button := Button.new()
	button.name = "OpenDeveloperTools"
	button.text = "Developer Tools"
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_color_override("font_color", ACCENT)
	button.pressed.connect(func() -> void:
		help_panel.hide()
		radio.hide()
		graphics_panel.hide()
		end_key_capture()
		developer_studio.popup_centered_clamped(Vector2i(690, 530), 0.88))
	shortcut_row.add_child(button)


func developer_studio_open() -> bool:
	return is_instance_valid(developer_studio) and developer_studio.visible


func on_graphics_visibility_changed() -> void:
	pilot.set_keyboard_capture(graphics_panel.visible or developer_studio_open() or not capture_action.is_empty())


func apply_scene_quality(quality: String) -> void:
	scene_quality = quality
	get_tree().call_group("vtx_world_graphics_quality", "set_graphics_quality", quality)


func on_graphics_appearance_applied(detail: bool, expanded: bool) -> void:
	expanded_cockpit = expanded
	if world_ready:
		var applied := world.set_city_appearance(detail)
		graphics_panel.set_active_appearance(world.detailed_city, expanded_cockpit)
		if not applied:
			graphics_panel.set_appearance_error("The requested city look is unavailable in this scene.")
	else:
		world.detailed_city = detail
	update_pitch_slider()
	update_yaw_trim()
	fit_controls_panel.call_deferred()


func tray_style() -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.025, 0.058, 0.075, 0.90)
	box.border_color = Color(0.30, 0.47, 0.50, 0.55)
	box.set_border_width_all(1)
	box.set_corner_radius_all(8)
	box.content_margin_left = 18
	box.content_margin_right = 18
	box.content_margin_top = 11
	box.content_margin_bottom = 11
	return box


func make_label(text: String, font_size: int, tint: Color) -> Label:
	var item := Label.new()
	item.text = text
	item.add_theme_font_size_override("font_size", font_size)
	item.add_theme_color_override("font_color", tint)
	return item


func on_world(payload: Dictionary) -> void:
	world_data = payload
	if not bridge.accepts_world(payload):
		on_fault("The world differs from the reviewed scenario")
		return
	status.text = "Building Meridian from surveyed terrain and scenery"
	build_world()


func build_world() -> void:
	var light := &"dawn" if bridge.scenario.get("speedway_routes", false) and speedway_dawn else &"dusk"
	world_ready = world.build(world_data, not verify_only, light)
	if not world_ready:
		on_fault("The native terrain and city could not be built")
		return
	if is_instance_valid(graphics_panel):
		graphics_panel.set_active_appearance(world.detailed_city, expanded_cockpit)
	apply_scene_quality(scene_quality)
	load_speedway_routes()
	status.text = "Waiting for the first aircraft pose"


func on_measured_view(view: Dictionary) -> void:
	aircraft.update_from_view(view, 0.0)
	flight_ready = world_ready and aircraft.pose_ready and aircraft.articulation_ready
	if flight_ready:
		var truth: Dictionary = view.get("rendering_truth", {})
		var config: Variant = bridge.runtime_identity.get("config_sha256") if bridge.inspection_only() else AIRCRAFT_CONFIG
		if truth.get("variant") != bridge.scenario.aircraft or truth.get("config_sha256") != config:
			flight_ready = false
			on_fault("The current native pose differs from the reviewed aircraft")
	on_view(view)


func on_view(view: Dictionary) -> void:
	var changed_run: bool = latest.get("run_id") != view.get("run_id")
	var changed_authority: bool = latest.get("authority") != view.get("authority")
	if snapshot_usec and Time.get_ticks_usec() - snapshot_usec > BackendBridge.CONTROL_FRESHNESS_MSEC * 1000:
		start_pad_id = -1
		pilot.disarm_pad()
		pilot.resample_owned_axes()
	latest = view
	snapshot_usec = Time.get_ticks_usec()
	var is_active: bool = latest.get("active", false)
	var command: Dictionary = latest.get("rendering_truth", {}).get("command", {})
	if changed_run or changed_authority:
		pilot.reset_demands()
		rebase_after_airbrake = false
		if not (flight_command == "/api/mission" and start_pad_id >= 0 and start_pad_id == pilot.pad_id):
			pilot.disarm_pad()
	pilot.set_pitch_feedback(view)
	pilot.set_yaw_feedback(view)
	if FlightActions.manual_flight(view):
		sync_power(command, changed_run or changed_authority)
	elif pilot.pad_armed and (is_active or flight_command != "/api/mission"):
		pilot.disarm_pad()
	if view.get("paused", false):
		pilot.resample_owned_axes()
	refresh_flight_controls()


func sync_power(command: Dictionary, changed_run: bool) -> void:
	var pair: Array = command.get("booster_throttle", [])
	if pair.size() != 2 or not command.has("collective"):
		return
	if changed_run or (rebase_after_airbrake and not bridge.field_in_transit("airbrake")):
		pilot.set_power_targets(float(command.collective), (float(pair[0]) + float(pair[1])) * 0.5)
		rebase_after_airbrake = false
	elif not rebase_after_airbrake:
		var settled := {}
		for field in ["collective", "booster_throttle"]:
			if not bridge.field_in_transit(field):
				settled[field] = command[field]
		pilot.sync_demands(settled)


func _process(delta: float) -> void:
	if benchmark_requested:
		return
	if not verify_only:
		pilot.poll(get_window().has_focus() and not developer_studio_open())
	if latest.is_empty() or closing:
		return
	aircraft.update_from_view(latest, delta)
	if is_instance_valid(speedway_map) and aircraft.pose_ready:
		speedway_map.track_player(aircraft.global_position, aircraft.global_basis.x)
	if world_ready:
		world.set_simulation_time(float(latest.get("scenery_time_s", 0.0)), latest.get("iris", {}))
	update_camera(delta)
	if flight_ready and get_viewport().disable_3d and bridge.has_fresh_snapshot():
		get_viewport().disable_3d = false
	update_hud()
	refresh_flight_controls()
	if flight_ready and verify_only and not receipt_armed and bridge.has_fresh_snapshot():
		ready_frame_count += 1
		if ready_frame_count == 8 and camera_override < 0 and not control_smoke and bridge.scenario_key == "standard":
			set_camera_mode(2)
		if ready_frame_count >= 22:
			readiness_test()
	if flight_ready and not verify_only:
		if can_send_controls():
			update_controls(delta)
		elif flight_command.is_empty() and latest.get("active", false) and latest.get("authority") == "manual":
			if pilot.pad_armed:
				pilot.disarm_pad()
			pilot.resample_owned_axes()


func update_camera(delta: float) -> void:
	if not aircraft.pose_ready:
		chase_initialised = false
		return
	var target: Vector3 = aircraft.global_position
	if camera_mode == ORBIT_CAMERA and orbit_initialised:
		update_orbit_camera(target)
		return
	var forward: Vector3 = aircraft.global_basis.x.slide(Vector3.UP).normalized()
	if forward.length_squared() < 0.1:
		forward = Vector3.RIGHT
	if camera_mode == ORBIT_CAMERA:
		orbit_azimuth = atan2(forward.z, forward.x) + deg_to_rad(-48.0 if bridge.inspection_only() else 155.0)
		orbit_elevation = deg_to_rad(16.0)
		orbit_distance = 4.8 if bridge.inspection_only() else ORBIT_START_DISTANCE
		orbit_initialised = true
		update_orbit_camera(target)
		return
	if camera_mode == COCKPIT_CAMERA:
		chase_initialised = false
		if not bridge.inspection_only() and aircraft.aim_cockpit(camera, cockpit_look.x, cockpit_look.y):
			return
		camera.position = target + forward * (0.28 if bridge.inspection_only() else 2.4) + Vector3.UP * (0.62 if bridge.inspection_only() else 2.1)
		camera.look_at(camera.position + forward * 60.0, Vector3.UP)
		return
	if camera_mode == 2:
		chase_initialised = false
		camera.position = Vector3(1489.0, 410.0, -3166.0)
		camera.look_at(Vector3(-120.0, 155.0, -2850.0), Vector3.UP)
		return

	if not bridge.inspection_only():
		target = aircraft.camera_tracking_point()
	var run_id: Variant = latest.get("run_id")
	var heading := atan2(forward.z, forward.x)
	if chase_initialised and run_id == chase_run_id:
		var blend := 1.0 - exp(-7.0 * delta)
		chase_anchor = chase_anchor.lerp(target, blend)
		chase_heading = lerp_angle(chase_heading, heading, blend)
	else:
		chase_anchor = target
		chase_heading = heading
		chase_run_id = run_id
		chase_initialised = true

	# Anchor the eye and aim together so vertical motion cannot pitch the horizon.
	var chase_forward := Vector3(cos(chase_heading), 0.0, sin(chase_heading))
	var chase_right := chase_forward.cross(Vector3.UP)
	if active_road_run():
		camera.position = chase_anchor - chase_forward * 13.0 + chase_right * 1.5 + Vector3.UP * 2.75
		camera.position.y = maxf(camera.position.y, world.terrain_height_at(camera.position) + 0.55)
		camera.look_at(chase_anchor + chase_forward * 11.0 + Vector3.UP * 0.8, Vector3.UP)
	else:
		camera.position = chase_anchor - chase_forward * 45.0 + chase_right * 10.0 + Vector3.UP * 17.0
		camera.look_at(chase_anchor + chase_forward * 13.0 + Vector3.UP * 1.1, Vector3.UP)


func active_road_run() -> bool:
	return latest.get("active", false) and latest.get("start_configuration", bridge.scenario.get("start_configuration")) == "road"


func update_orbit_camera(target: Vector3) -> void:
	var focus := target + Vector3.UP * 0.6
	var horizontal_distance := cos(orbit_elevation) * orbit_distance
	var eye := focus + Vector3(
		cos(orbit_azimuth) * horizontal_distance,
		sin(orbit_elevation) * orbit_distance,
		sin(orbit_azimuth) * horizontal_distance,
	)
	if world_ready:
		eye.y = maxf(eye.y, world.terrain_height_at(eye) + 0.55)
	camera.position = eye
	camera.look_at(focus, Vector3.UP)


func set_camera_mode(mode: int) -> void:
	if mode < 0 or mode >= CAMERA_NAMES.size() or camera_mode == mode:
		return
	camera_mode = mode
	if is_instance_valid(camera_picker):
		camera_picker.select(mode)
	if is_instance_valid(radio):
		radio.set_camera_mode(mode)
	if not bridge.inspection_only():
		aircraft.set_cockpit_cutaway(mode == COCKPIT_CAMERA)
		camera.near = 0.1 if mode == COCKPIT_CAMERA else 0.15
		camera.far = 6000.0 if mode == COCKPIT_CAMERA else 32000.0
	chase_initialised = false
	orbit_initialised = false


func update_hud() -> void:
	if not world_ready:
		return
	if bridge.inspection_only():
		var truth: Dictionary = latest.get("rendering_truth", {})
		if flight_ready:
			status.text = "Harpy inspection only"
			status.modulate = ACCENT
		instruments.text = "Northwest Cirque  ·  %.1f m" % float(latest.get("observation", {}).get("baro_m", 0.0))
		configuration.text = "Supported on the ledge" if truth.get("supported", false) else "Waiting for supported pose"
		return
	update_pitch_slider()
	update_yaw_trim()
	var obs: Dictionary = latest.get("observation", {})
	var velocity: Array = obs.get("velocity_world_m_s", [0.0, 0.0, 0.0])
	var alt: float = obs.get("baro_m", 0.0)
	var speed: float = obs.get("airspeed_m_s", 0.0)
	var vertical: float = float(velocity[2]) if velocity.size() > 2 else 0.0
	var truth: Dictionary = latest.get("rendering_truth", {})
	var command: Dictionary = truth.get("command", {})
	var lift: float = command.get("collective", 0.0)
	var pair: Array = command.get("booster_throttle", [0.0, 0.0])
	var drive: Array = command.get("wheel_drive", [])
	var driving := not drive.is_empty() and float(drive.max()) > 0.01
	instruments.text = "ALT  %.1f m     AIRSPEED  %.1f m/s     V/S  %+.1f m/s     LIFT COLLECTIVE  %.0f%%     FORWARD BOOST  %.0f%%     WHEEL DRIVE  %s" % [
		alt, speed, vertical, lift * 100.0, (float(pair[0]) + float(pair[1])) * 50.0, "ON" if driving else "OFF"
	]
	if active_road_run() and velocity.size() >= 2:
		var ground_speed := Vector2(float(velocity[0]), float(velocity[1])).length() * 3.6
		var route_name := str(speedway_route.get("name", bridge.scenario.title))
		instruments.text = "%s     GROUND SPEED  %.0f km/h     WHEEL DRIVE  %s     BOOST  %.0f%%" % [
			route_name, ground_speed, "ON" if driving else "OFF", (float(pair[0]) + float(pair[1])) * 50.0]
		var timing: Dictionary = latest.get("course_timing", {}).get(route_name, {})
		if timing.get("start") != null:
			instruments.text += "     LAP %.2f s" % (float(obs.get("t_s", 0.0)) - float(timing["start"]))
		if timing.get("best") != null:
			instruments.text += "     BEST %.2f s" % float(timing["best"])
	var leg_demand: Array = command.get("leg_extension_m", [])
	var leg_actual: Array = obs.get("leg_extension_m", [])
	var gear_text := "Landing legs   —"
	if leg_demand.size() == 4 and leg_actual.size() == 4:
		var target := "DOWN" if float(leg_demand.min()) >= 0.519 else ("UP" if float(leg_demand.max()) <= 0.001 else "PARTIAL")
		gear_text = "Legs target %s   FL %.2f  FR %.2f  RL %.2f  RR %.2f m" % [
			target, leg_actual[0], leg_actual[1], leg_actual[2], leg_actual[3]]
	var wings: Dictionary = obs.get("wing_state", {})
	var pods: Array = obs.get("pod_tilt_deg", [])
	var pod_state := "—"
	if pods.size() == 4:
		var furthest := maxf(absf(float(pods.min())), absf(float(pods.max())))
		if float(pods.min()) >= 85.0:
			pod_state = "VERTICAL"
		elif furthest <= FlightActions.ROAD_POD_MAX_DEG:
			pod_state = "FORWARD  %.0f°" % furthest
		else:
			pod_state = "TRANSIT"
	var ecu: Dictionary = truth.get("phantom", {}).get("transition_ecu", {})
	var brakes: Array = command.get("brake", [])
	var brake_state := "—" if brakes.is_empty() else ("ON" if float(brakes.max()) > 0.01 else "OFF")
	configuration.text = "%s   ·   Pods %s   ·   Wings %s / %s   ·   Brakes %s   ·   Airbrake %s   ·   Mode %s   ·   Camera %s" % [
		gear_text, pod_state, wings.get("left", "—"), wings.get("right", "—"), brake_state, ecu.get("airbrake", "—"),
		command.get("stability_mode", "—"), CAMERA_NAMES[camera_mode]]
	if pilot.pad_id < 0:
		pad_status.text = "Keyboard ready   ·   Xbox pad disconnected"
	elif pilot.pad_armed:
		pad_status.text = "%s   ·   Armed" % pilot.pad_name
	elif latest.get("active", false):
		pad_status.text = "%s   ·   Centre sticks, release controls, then click left stick to arm" % pilot.pad_name
	else:
		pad_status.text = "%s   ·   Centre sticks and press Menu to start" % pilot.pad_name
	if not flight_ready:
		return
	status.tooltip_text = flight_command_error
	if not flight_command_error.is_empty():
		status.text = flight_command_error
		status.modulate = WARNING
		return
	if not flight_command.is_empty():
		status.text = {"/api/mission": "Starting flight…", "/api/operator": "Changing pause state…",
			"/api/stop": "Ending flight…"}.get(flight_command, "Waiting for the simulator…")
		status.modulate = SUBDUED
		return
	var age_ms := (Time.get_ticks_usec() - snapshot_usec) / 1000.0
	if age_ms > 2000.0:
		status.text = "Snapshot delayed  ·  %.0f ms" % age_ms
		status.modulate = WARNING
	elif latest.get("active", false):
		var paused: bool = latest.get("paused", false)
		status.text = "PAUSED" if paused else "LIVE  ·  %.2f s" % float(obs.get("t_s", 0.0))
		if not paused and obs.get("weight_on_wheels", false) and lift < 0.01 and pods.size() == 4 and float(pods.min()) >= 80.0:
			status.text += "  ·  Hold %s for VTOL lift" % ("RT" if help_device == GUIDE_XBOX else pilot.key_name("collective_up"))
		status.modulate = INK
	else:
		var look := "Detailed" if world.detailed_city else "Original"
		var start_key := "Menu" if help_device == GUIDE_XBOX else pilot.key_name("start")
		status.text = "Ready  ·  %s graphics  ·  %s to start" % [look, start_key]
		status.modulate = ACCENT


func can_start_flight() -> bool:
	return flight_ready and not closing and flight_command.is_empty() and not bridge.inspection_only() \
		and not latest.get("active", false) and bridge.has_fresh_snapshot()


func can_manage_flight() -> bool:
	return flight_ready and not closing and flight_command.is_empty() and bridge.can_manage_run()


func can_send_controls() -> bool:
	return flight_ready and not closing and flight_command.is_empty() and bridge.accepts_controls()


func refresh_flight_controls() -> void:
	var active: bool = latest.get("active", false)
	var can_start := can_start_flight()
	var can_manage := can_manage_flight()
	start_button.disabled = not can_start or verify_only
	departure_picker.disabled = not can_start or verify_only
	departure_picker.visible = not active and not bridge.inspection_only() and not benchmark_requested and not verify_only
	pause_button.disabled = not can_manage or verify_only
	pause_button.text = "Resume" if latest.get("paused", false) else "Pause"
	end_button.visible = active and not verify_only
	end_button.disabled = not can_manage or verify_only
	if is_instance_valid(speedway_picker):
		speedway_picker.disabled = not can_start


func begin_flight_command(path: String) -> void:
	flight_command = path
	flight_command_error = ""
	refresh_flight_controls()


func on_session_command_finished(path: String, error: String) -> void:
	if path != flight_command:
		return
	flight_command = ""
	flight_command_error = error
	if path == "/api/mission":
		if not (error.is_empty() and start_pad_id >= 0 and start_pad_id == pilot.pad_id \
				and get_window().has_focus() and FlightActions.manual_flight(latest) and pilot.arm_pad()):
			pilot.disarm_pad()
		start_pad_id = -1
	if not error.is_empty():
		on_fault(error)
	refresh_flight_controls()


func start_flight(from_pad := false) -> void:
	if not can_start_flight():
		return
	var departure_configuration: String = departure_picker.get_selected_metadata()
	if not bridge.start_flight(speedway_route, departure_configuration):
		return
	start_pad_id = pilot.pad_id if from_pad and pilot.arm_pad() else -1
	begin_flight_command("/api/mission")


func toggle_pause() -> void:
	if can_manage_flight() and bridge.pause(not latest.get("paused", false)):
		begin_flight_command("/api/operator")


func end_flight() -> void:
	if can_manage_flight() and bridge.end_flight():
		begin_flight_command("/api/stop")


func update_controls(delta: float) -> void:
	if not can_send_controls():
		return
	var patch := pilot.get_axis_patch(delta, FlightActions.wheel_drive_allowed(latest), FlightActions.runway_pitch_allowed(latest))
	if rebase_after_airbrake:
		patch.erase("collective")
		patch.erase("booster_throttle")
	submit_flight_controls(patch)
	if pilot.drain_hold_action(delta) == "airbrake":
		handle_action("airbrake")


func submit_flight_controls(patch: Dictionary) -> void:
	if not patch.is_empty() and can_send_controls():
		bridge.send_controls(patch)


func _input(event: InputEvent) -> void:
	if closing or benchmark_requested or verify_only or developer_studio_open() or not get_window().has_focus():
		return
	if event is InputEventKey and is_instance_valid(graphics_panel) and graphics_panel.visible:
		if event.pressed and event.physical_keycode == KEY_ESCAPE:
			graphics_panel.hide()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and not capture_action.is_empty():
		get_viewport().set_input_as_handled()
		capture_key_event(event)
		return
	if event is InputEventKey and is_instance_valid(radio) and radio.visible:
		if event.pressed and event.physical_keycode == KEY_ESCAPE:
			radio.hide()
			get_viewport().set_input_as_handled()
			return
		if pilot.action_bound_to(event.physical_keycode).is_empty() and radio.handle_shortcut(event):
			get_viewport().set_input_as_handled()
			return
	if event is InputEventKey and pilot.action_bound_to(event.physical_keycode) in ["wheel_drive", "runway_rotate"]:
		# Space is also Godot's default button activation key.
		if not event.pressed:
			pilot.action_for_event(event)
		get_viewport().set_input_as_handled()
		return
	if (event is InputEventJoypadButton and event.pressed) \
			or (event is InputEventKey and event.physical_keycode == pilot.bound_key("arm_pad") and event.pressed):
		pilot.poll(true)
	var action := pilot.action_for_event(event)
	if not action.is_empty():
		get_viewport().set_input_as_handled()
		handle_action(action)


func _unhandled_input(event: InputEvent) -> void:
	if closing or benchmark_requested or verify_only or developer_studio_open():
		return
	if camera_mode == COCKPIT_CAMERA and not bridge.inspection_only():
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.double_click:
			cockpit_look = Vector2.ZERO
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			cockpit_look -= event.screen_relative * 0.006
			cockpit_look = cockpit_look.clamp(Vector2(-PI / 2.0, -PI / 3.0), Vector2(PI / 2.0, PI / 3.0))
			get_viewport().set_input_as_handled()
		return
	if camera_mode != ORBIT_CAMERA or not orbit_initialised:
		return
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		orbit_azimuth = wrapf(orbit_azimuth - event.screen_relative.x * 0.006, -PI, PI)
		orbit_elevation = clampf(orbit_elevation + event.screen_relative.y * 0.006, -ORBIT_PITCH_LIMIT, ORBIT_PITCH_LIMIT)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		var wheel_scale := pow(0.82, event.factor if event.factor > 0.0 else 1.0)
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				orbit_distance = maxf(2.4 if bridge.inspection_only() else ORBIT_MIN_DISTANCE, orbit_distance * wheel_scale)
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_WHEEL_DOWN:
				orbit_distance = minf(12.0 if bridge.inspection_only() else ORBIT_MAX_DISTANCE, orbit_distance / wheel_scale)
				get_viewport().set_input_as_handled()


func handle_action(action: String) -> void:
	match action:
		"start_or_pause":
			if latest.get("active", false):
				toggle_pause()
			else:
				start_flight(true)
		"start":
			start_flight()
		"pause":
			toggle_pause()
		"arm_pad":
			if can_send_controls():
				pilot.arm_pad()
		"camera":
			set_camera_mode((camera_mode + 1) % CAMERA_NAMES.size())
		"orbit_camera":
			set_camera_mode(ORBIT_CAMERA)
		"help":
			toggle_help()
		"close":
			request_close()
		_:
			if not can_send_controls():
				return
			var patch := FlightActions.configuration_patch(action, latest)
			if patch.is_empty():
				return
			# Read the authoritative toggle state again after the previous press is applied.
			for field in ["leg_extension_m", "brake", "airbrake"]:
				if patch.has(field) and bridge.field_in_transit(field):
					return
			if patch.get("airbrake") == "on":
				pilot.clear_manual_pitch()
				rebase_after_airbrake = true
			submit_flight_controls(patch)


func on_pad_connection(device: int, connected: bool) -> void:
	pilot.notify_disconnect(device, connected)
	if not connected and device == start_pad_id:
		start_pad_id = -1


func on_focus_lost() -> void:
	start_pad_id = -1
	end_key_capture()
	pilot.poll(false)
	if not verify_only and can_send_controls():
		update_controls(0.0)


func readiness_test() -> void:
	if control_smoke and bridge.inspection_only():
		write_receipt(false, "Flight controls are unavailable in inspection mode")
		return
	if control_smoke:
		if not latest.get("active", false):
			start_flight()
			return
		var obs: Dictionary = latest.get("observation", {})
		var t_s: float = obs.get("t_s", 0.0)
		if not smoke_command_sent:
			if not can_send_controls():
				return
			smoke_start_s = t_s
			smoke_command_sent = true
			bridge.send_controls({"collective": 0.12})
			return
		var truth: Dictionary = latest.get("rendering_truth", {})
		var command: Dictionary = truth.get("command", {})
		if t_s < smoke_start_s + 0.15 or absf(float(command.get("collective", 0.0)) - 0.12) > 0.001:
			return
	write_receipt(true, "")


func write_receipt(passed: bool, detail: String) -> void:
	if receipt_armed:
		return
	receipt_armed = true
	var obs: Dictionary = latest.get("observation", {})
	var truth: Dictionary = latest.get("rendering_truth", {})
	var driver := RenderingServer.get_video_adapter_name()
	var viewport_size := get_viewport().get_visible_rect().size
	var eye := camera.global_position
	var orientation := camera.global_basis.get_rotation_quaternion()
	var output := {
		"passed": passed,
		"detail": detail,
		"startup_s": (Time.get_ticks_usec() - launched_usec) / 1000000.0,
		"mode": "headless_control_smoke" if control_smoke else "native_readiness",
		"driver": driver,
		"display": DisplayServer.get_name(),
		"viewport": [int(viewport_size.x), int(viewport_size.y)],
		"camera": {"view": CAMERA_NAMES[camera_mode], "coordinates": "godot-y-up", "eye_m": [eye.x, eye.y, eye.z],
			"rotation_wxyz": [orientation.w, orientation.x, orientation.y, orientation.z], "vertical_fov_deg": camera.fov},
		"graphics": {"preset": "Prototype High", "scale": 1.0, "frame_cap": Engine.max_fps},
		"scenario": bridge.scenario_key,
		"world_id": world_data.get("id"),
		"world_sha256": world_data.get("displayed_world_sha256"),
		"world_version": world_data.get("version"),
		"world_stats": world.stats,
		"active": bool(latest.get("active", false)),
		"position_m": truth.get("position_enu_m", truth.get("body_poses", {}).get("airframe", {}).get("position", [])),
		"start_configuration": latest.get("start_configuration"),
		"departure_heading_deg": latest.get("departure_heading_deg"),
		"view_mode": latest.get("mode"),
		"run_id": latest.get("run_id"),
		"inspection_only": bridge.inspection_only(),
		"supported": truth.get("supported"),
		"support_count": truth.get("support_count"),
		"capabilities": truth.get("capabilities", {}),
		"physics_world_sha256": latest.get("environment", {}).get("physics_world_sha256"),
		"speedway_default_route_id": bridge.scenario.get("route_id"),
		"aircraft_config": truth.get("config_sha256"),
		"aircraft_asset_sha256": aircraft.asset_sha256,
		"physics_identity": bridge.runtime_identity,
		"session_path": bridge.session_path,
		"control_smoke_passed": control_smoke and passed,
		"physics_time_s": obs.get("t_s"),
	}
	if not receipt_path.is_empty():
		var file := FileAccess.open(receipt_path, FileAccess.WRITE)
		if file:
			file.store_string(JSON.stringify(output, "\t") + "\n")
			file.close()
		else:
			push_error("Could not write readiness receipt")
			passed = false
	print(JSON.stringify(output))
	if passed and not screenshot_path.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var image := get_viewport().get_texture().get_image()
		if image.save_png(screenshot_path) != OK:
			push_warning("Could not save the native readiness screenshot.")
	request_close(0 if passed else 1)


func on_readiness_timeout() -> void:
	if not receipt_armed:
		write_receipt(false, "Readiness timed out before world, pose or controls were verified")


func on_fault(message: String) -> void:
	status.text = message
	status.modulate = WARNING
	if verify_only:
		write_receipt(false, message)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		request_close()


func request_close(exit_code: int = 0) -> void:
	if closing:
		return
	closing = true
	if not benchmark_requested:
		bridge.quit()
	await get_tree().process_frame
	get_tree().quit(exit_code)
