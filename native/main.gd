extends Node3D

const BackendBridge = preload("res://runtime/bridge.gd")
const WorldView = preload("res://world/meridian_world.gd")
const AircraftView = preload("res://flight/phantom_view.gd")
const FlightInput = preload("res://flight/flight_input.gd")
const VehicleBindings = preload("res://ui/vehicle_bindings.gd")
const VehicleSteering = preload("res://ui/vehicle_steering.gd")
const PadSetup = preload("res://ui/pad_setup.gd")
const FlightActions = preload("res://flight/flight_actions.gd")
const HarpyView = preload("res://flight/harpy_view.gd")
const SpeedwayRouteMap = preload("res://world/speedway_route_map.gd")
const NvidiaPresentation = preload("res://graphics/nvidia_presentation.gd")
var nvidia: NvidiaPresentation
const AdvancedGraphics = preload("res://graphics/advanced_graphics.gd")
const GraphicsSettings = preload("res://graphics/graphics_settings.gd")
const CockpitRadio = preload("res://radio/cockpit_radio.gd")
const VehicleSounds = preload("res://radio/vehicle_sounds.gd")
const InterfaceDesign = preload("res://tools/interface_design.gd")
const DeveloperStudio = preload("res://tools/studio_window.gd")
const StudioProfile = preload("res://tools/studio_profile.gd")
const FlightRecords = preload("res://ui/flight_records.gd")
const ReplayIdentity = preload("res://runtime/replay_identity.gd")
const MeridianBenchmark = preload("res://benchmark/meridian_benchmark.gd")
const RoadCockpitWorkspace = preload("res://ui/road_cockpit_workspace.gd")
const InstrumentStyle = preload("res://ui/road_instrument_style.gd")
const RoadFreeCamera = preload("res://ui/road_free_camera.gd")
const RoadAirVehicle = preload("res://flight/road_air_vehicle.gd")
const RoadRicochetView = preload("res://flight/road_ricochet_view.gd")
const MissionTourLink = preload("res://runtime/mission_tour_link.gd")
const MissionTours = preload("res://flight/mission_tours.gd")
const MissionToursPanel = preload("res://ui/mission_tours_panel.gd")
const RoadVehicleControls = preload("res://flight/road_vehicle_controls.gd")
const MeridianVehicleView = preload("res://flight/meridian_vehicle_view.gd")
const RoadVehicleSelector = preload("res://ui/road_vehicle_selector.gd")
const RoadVehicleControlsPanel = preload("res://ui/road_vehicle_controls_panel.gd")
const PhantomCockpitDeck = preload("res://ui/phantom_cockpit_deck.gd")
const RoadPhantomControlsPanel = preload("res://ui/road_phantom_controls_panel.gd")
const RoadPhantomDownView = preload("res://ui/road_phantom_down_view.gd")
const RoadCheckpointRecovery = preload("res://ui/road_checkpoint_recovery.gd")
const RoadExperiments = preload("res://ui/road_experiments.gd")
const RoadFlightDashboard = preload("res://ui/road_flight_dashboard.gd")
const RoadStartupScreen = preload("res://ui/road_startup_screen.gd")
const CAMERA_NAMES := ["Chase", "Cockpit", "Meridian", "360° orbit", "Free roam"]
const COCKPIT_CAMERA := 1
const CITY_CAMERA := 2
const ORBIT_CAMERA := 3
const FREE_CAMERA := 4
const WORLD_CAMERA_FAR := 32000.0
const CITY_CAMERA_EYE := Vector3(1489.0, 410.0, -3166.0)
const CITY_CAMERA_AIM := Vector3(-120.0, 155.0, -2850.0)
# Road's selected-aircraft and Show aircraft offset in east, up, -north.
const PHANTOM_PARKED_CAMERA_OFFSET := Vector3(8.5, 4.2, 9.5)
const ORBIT_START_DISTANCE := 20.0
const ORBIT_MIN_DISTANCE := 12.0
const ORBIT_MAX_DISTANCE := 60.0
const ORBIT_PITCH_LIMIT := PI * 89.8 / 180.0
const GUIDE_KEYBOARD := 0
const GUIDE_XBOX := 1
const JOYSTICK_AXES := {
	"pitch_up": JOY_AXIS_LEFT_Y, "pitch_down": JOY_AXIS_LEFT_Y,
	"roll_left": JOY_AXIS_LEFT_X, "roll_right": JOY_AXIS_LEFT_X,
	"yaw_left": JOY_AXIS_RIGHT_X, "yaw_right": JOY_AXIS_RIGHT_X,
	"collective_up": JOY_AXIS_TRIGGER_RIGHT, "collective_down": JOY_AXIS_TRIGGER_LEFT,
}
const JOYSTICK_BUTTONS := {
	"start": JOY_BUTTON_START, "pause": JOY_BUTTON_START,
	"boost_up": JOY_BUTTON_RIGHT_SHOULDER, "boost_down": JOY_BUTTON_LEFT_SHOULDER,
}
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
		["Lift up / down", ["collective_up", "collective_down"], "RT / LT", "Adjust collective directly or hold for climb and descent in V/S mode."],
		["Boost up / down", ["boost_up", "boost_down"], "RB / LB", "Adjust both forward boosters"],
		["Wheel drive", ["wheel_drive"], "", "Hold to drive the wheels on the runway"],
		["Pitch up / down", ["pitch_up", "pitch_down"], "Left stick back / forward", "Take over pitch up or down"],
		["Runway rotate", ["runway_rotate"], "", "Hold for +0.70. Release airborne to hold pitch angle"],
		["Roll left / right", ["roll_left", "roll_right"], "Left stick left / right", "Bank left or right"],
		["Yaw / heading trim", ["yaw_left", "yaw_right"], "Right stick left / right", "Trim heading in flight or steer on the ground"],
	]],
	["Aircraft", [
		["Landing legs", ["legs"], "A", "Retract or extend all four legs"],
		["Pods vertical / forward", ["pods_vertical", "pods_forward"], "D-pad up / down", "Point the pods up for VTOL or forward"],
		["Deploy wings", ["deploy_wings"], "X", "Deploy the wings and canards"],
		["Stow wings", ["stow_wings"], "D-pad left", "Stow the wings and canards"],
		["Wheel brakes", ["brakes"], "D-pad right", "Apply or release all four wheel brakes"],
		["Airbrake", ["airbrake"], "Hold B (½ s)", "Request ECU deceleration assistance"],
		["Direct collective", ["manual_collective"], "Press right stick", "Restore direct lift after airbraking"],
	]],
	["View and session", [
		["Cockpit / orbit", ["camera"], "View", "Toggle cockpit and orbit. The camera menu includes the other views."],
		["Close orbit", ["orbit_camera"], "Return with View", "Drag to orbit, wheel to zoom"],
		["Start flight", ["start"], "Menu", "Start the selected mission"],
		["Pause / resume", ["pause"], "Menu", "Pause or resume the current flight"],
		["Arm controller", ["arm_pad"], "Press left stick", "Centre the controller first, then arm it"],
		["Controls", ["help"], "Y", "Open Controls in Options"],
		["Options", [], "Options button", "Open Options or return to the game", "Escape"],
		["Exit VTX", [], "Exit VTX in Options", "Exit VTX and its local simulator", "Exit VTX in Options"],
	]],
]

const INK := Color("#e8f0ee")
const SUBDUED := Color("#a5bab8")
const ACCENT := Color("#94ebd1")
const WARNING := Color("#ffbf80")
const AIRCRAFT_CONFIG := "58d12857e3d38b50deeefa982974f4e54bd37f72823218a3e5c31b9000144ba3"
const RICOCHET_BANNER_MODELS := {
	"rc01-planing-3pt-v1": ["RC01-P1-R1", "Ricochet RC-01P-1"],
	"rc01-hydrofoil-ski-v1": ["RC01-H1-R1", "Ricochet RC-01H-1"],
}

var bridge = BackendBridge.new()
var link: MissionTourLink
var mission_tours: MissionTours
var tour_panel: MissionToursPanel
var _tour_return := {}
var _tour_role := ""
var world = WorldView.new()
var aircraft = AircraftView.new()
var live_vehicle_family := "phantom"
var road_vehicle_controls := RoadVehicleControls.new()
var road_harpie_weather := "calm"
var road_vehicle_selector: RoadVehicleSelector
var road_vehicle_panel: RoadVehicleControlsPanel
var _argon_yaw := preload("res://flight/r6_manual_yaw.gd").new()
var road_phantom_panel: RoadPhantomControlsPanel
var road_down_view: RoadPhantomDownView
var road_down_button: Button
var road_harpie_conditions: VBoxContainer
var road_weather_picker: OptionButton
var road_recovery: RoadCheckpointRecovery
var road_recovery_request: HTTPRequest
var road_recovery_offer: Dictionary = {}
var road_recovery_notice_until := 0
var road_recovery_was_blocked := false
var pilot := FlightInput.new()
var camera := Camera3D.new()
var latest: Dictionary = {}
var freedom := preload("res://ui/gameplay_permissions.gd").new()
var scene_placement := preload("res://ui/playground_pointer.gd").new()
var world_data: Dictionary = {}
var world_ready := false
var flight_ready := false
var flight_command := ""
var flight_command_error := ""
var _placement_family := ""
var _air_departures: Dictionary = {}
var _placement_due_ms := 0
var _parked_origin := Vector3.INF
var _parked_aim := Vector3.INF
var closing := false
var camera_mode := 0
var camera_override := -1
var camera_picker: OptionButton
var cockpit_look := Vector2.ZERO
var shown_look := Vector2.ZERO
var shown_orbit := Vector3.ZERO
var world_seconds := 0.0
var cockpit_workspace: RoadCockpitWorkspace
var road_toolbar: HFlowContainer
var road_header: PanelContainer
var road_vehicle_identity: Label
var road_view := RoadFreeCamera.new()
var road_camera_button: Button
var road_free_button: Button
var road_page_buttons: Dictionary[String, Button] = {}
var road_cockpit_deck: PhantomCockpitDeck
var cockpit_hud_opacity := 0.76
var player_motion := preload("res://flight/pose_playback.gd").new()
var road_lighting := &"dusk"
var road_light_button: Button
var _follow_arthur := false
const OuterSurvey = preload("res://world/outer_survey.gd")
const Freight01 = preload("res://benchmark/freight_review.gd")
var _freight: Freight01
var _circuit: Label
var _bases := {}
var _district_views: OptionButton
var _prepare_departure: Button
var sky_button: Button
var sky_index := 0
const SKY_CYCLE := [&"Scattered", &"Overcast", &"Mist", &"Clear"]
var road_place_picker: OptionButton
var road_iris_picker: OptionButton
var road_iris_status: Label
var road_portal_box: VBoxContainer
var road_quick_button: Button
var road_quick_enabled := true
var chase_initialised := false
var chase_run_id: Variant = null
var chase_anchor := Vector3.ZERO
var chase_heading := 0.0
var _harpie_dive := 0.0
var orbit_initialised := false
var orbit_dragging := false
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
var startup_screen: RoadStartupScreen
var startup_receipt: Dictionary = {}

var status: Label
var instruments: Label
var start_button: Button
var pause_button: Button
var pilot_button: Button
var end_button: Button
var position_button: Button
var _exit_after_save := false
var _save_failure_dialog: ConfirmationDialog
var departure_picker: OptionButton
var pad_status: Label
var pad_setup: PadSetup
var _pad_arm: Button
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
var vehicle_sounds: VehicleSounds
var developer_studio: DeveloperStudio
var developer_options_button: Button
var options_pause_run_id := ""
var options_pause_page := ""
var options_owned_pause_run_id := ""
var text_pointer_down := false
var flight_records: FlightRecords
var replay_aircraft: Node3D
var _replay_aircraft_family := ""
var _replay_track: MeshInstance3D
var replay_displayed_index := -1
var _pre_replay_world_visible := true
var _pre_replay_aircraft_visible := true
var help_header: HBoxContainer
var help_scroll: ScrollContainer
var help_body: VBoxContainer
var help_device_buttons: Array[Button] = []
var help_key_cells: Array[HBoxContainer] = []
var help_pad_cells: Array[Label] = []
var _profile_picker: VehicleSteering
var _binding_titles := {}
var _reserved_slots: CheckButton
var help_key_buttons: Dictionary[String, Button] = {}
var shortcut_row: HBoxContainer
var shortcut_identity: Label
var shortcut_keys: Array[Label] = []
var preset_row: HBoxContainer
var preset_picker: OptionButton
var binding_status: Label
var guide_search: LineEdit
var guide_sections: Array[Dictionary] = []
var _vehicle_legend: Label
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
		scenario = "standard" if verify_only else "meridian"
	bridge.select_scenario("standard" if benchmark_requested else scenario)
	bridge.diagnostic_preview = verify_only
	if bridge.inspection_only():
		aircraft.free()
		aircraft = HarpyView.new()
		live_vehicle_family = "harpy"
		camera_mode = ORBIT_CAMERA
	elif bridge.supports_vehicle_selection() and not verify_only:
		camera_mode = CITY_CAMERA
	if not benchmark_requested and not verify_only:
		if AdvancedGraphics.apply_saved_adapter():
			get_tree().quit()
			return
		pilot.load_key_bindings()
		pilot.calibration.load_profile()
		pilot.steering.load_profile()
	var appearance := GraphicsSettings.load_settings()
	if not benchmark_requested and not verify_only:
		GraphicsSettings.DisplayOutput.startup(get_window(), appearance.output)
	world.detailed_city = appearance.detailed_city
	expanded_cockpit = appearance.expanded_cockpit
	scene_quality = appearance.quality
	if not benchmark_requested and (not verify_only or not screenshot_path.is_empty()) \
			and DisplayServer.get_name() != "headless":
		startup_screen = RoadStartupScreen.new()
		add_child(startup_screen)
		startup_screen.close_requested.connect(request_close)
		startup_screen.ready_to_reveal.connect(_reveal_loaded_game)
	# Wait for a fresh cockpit snapshot before submitting the first 3D frame.
	if not benchmark_requested:
		get_viewport().disable_3d = true
	add_child(world)
	add_child(aircraft)
	camera.fov = 48.0
	camera.far = WORLD_CAMERA_FAR
	camera.near = 0.15
	add_child(camera)
	camera.current = true
	camera.position = Vector3(-3830.0, 24.0, 66.0)
	camera.look_at(Vector3(-3885.0, 3.0, 0.0), Vector3.UP)
	if camera_mode == CITY_CAMERA:
		frame_live_city()
	create_hud()
	if startup_load_active():
		startup_screen.watch_scene(flight_render_viewport(), _startup_scene_ready)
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
	if startup_load_active():
		# Let the loading surface paint before any native startup work begins.
		await get_tree().process_frame
		await get_tree().process_frame
	if closing:
		return
	bridge.start()
	if verify_only:
		var startup_allowance := BackendBridge.START_TIMEOUT_MSEC / 1000.0
		get_tree().create_timer(startup_allowance + 60.0).timeout.connect(on_readiness_timeout)


func startup_load_active() -> bool:
	return is_instance_valid(startup_screen)


func _startup_scene_ready() -> bool:
	return not closing and world_ready and (flight_ready or live_vehicle_family == "unselected") \
		and not flight_render_viewport().disable_3d and bridge.has_fresh_snapshot()


func _reveal_loaded_game(receipt: Dictionary) -> void:
	startup_receipt = receipt
	startup_receipt["loading_elapsed_msec"] = (Time.get_ticks_usec() - launched_usec) / 1000
	startup_screen.hide()
	startup_screen.queue_free()
	startup_screen = null
	print("VTX startup ready ", JSON.stringify(startup_receipt))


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


func _fit_hud_text(node: Node) -> void:
	if node is Control and is_ancestor_of(node):
		InstrumentStyle.fit_text(node)


func create_hud() -> void:
	if not get_tree().node_added.is_connected(_fit_hud_text):
		get_tree().node_added.connect(_fit_hud_text)
	var hud := CanvasLayer.new()
	var road_layout := not benchmark_requested and (not verify_only or not screenshot_path.is_empty())
	if road_layout and NvidiaPresentation.available():
		nvidia = NvidiaPresentation.new()
		add_child(nvidia)
		nvidia.hud_view.add_child(hud)
	else:
		add_child(hud)
	if road_layout:
		cockpit_workspace = RoadCockpitWorkspace.new()
		hud.add_child(cockpit_workspace)
		cockpit_workspace.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		cockpit_workspace.offset_top = 48.0
		cockpit_workspace.offset_bottom = -29.0
		if nvidia:
			cockpit_workspace.use_root_camera(get_viewport().find_world_3d())
		else:
			get_viewport().disable_3d = true
			cockpit_workspace.mount_camera(camera)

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
	var brand := Label.new()
	InstrumentStyle.style_wordmark(brand, 18 if road_layout else 25)
	brand.tooltip_text = str(scenario.get("title", "Vaderland 33.1"))
	header_row.add_child(brand)
	var initial_aircraft := "No aircraft selected" if bridge.supports_vehicle_selection() \
		else str(scenario.get("aircraft_name", "Phantom A10-D"))
	road_vehicle_identity = make_label(initial_aircraft, 12 if road_layout else 17, INK)
	header_row.add_child(road_vehicle_identity)
	status = make_label("Starting the local physics runtime", 12 if road_layout else 17, SUBDUED)
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header_row.add_child(status)
	if road_layout:
		header.theme = InstrumentStyle.workspace_theme()
		road_vehicle_identity.add_theme_font_override("font", InstrumentStyle.DISPLAY)
		road_header = header
		header.offset_left = 0.0
		header.offset_right = 0.0
		header.offset_top = 0.0
		header.add_theme_stylebox_override("panel", road_bar_style())
		header.draw.connect(InstrumentStyle.edge_light.bind(header))
		header_row.add_theme_constant_override("separation", 8)
		road_toolbar = HFlowContainer.new()
		road_toolbar.name = "CockpitToolbar"
		road_toolbar.alignment = FlowContainer.ALIGNMENT_END
		road_toolbar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		road_toolbar.size_flags_stretch_ratio = 9.0
		road_toolbar.add_theme_constant_override("h_separation", 4)
		header_row.add_child(road_toolbar)
	var launch_tools: Control = cockpit_workspace.mission_panel.launch_row if road_layout else header_row
	departure_picker = OptionButton.new()
	departure_picker.focus_mode = Control.FOCUS_NONE
	departure_picker.tooltip_text = "Phantom configuration for the next flight"
	departure_picker.add_item("VTOL start")
	departure_picker.set_item_metadata(0, "vtol")
	departure_picker.add_item("Road start")
	departure_picker.set_item_metadata(1, "road")
	var road_default: bool = scenario.get("start_configuration") == "road" or (scenario.get("multi_vehicle", false) and not verify_only)
	departure_picker.select(1 if road_default else 0)
	departure_picker.disabled = true
	departure_picker.visible = not scenario.get("inspection_only", false) and not benchmark_requested and not verify_only
	launch_tools.add_child(departure_picker)
	start_button = Button.new()
	start_button.focus_mode = Control.FOCUS_NONE
	start_button.text = str(scenario.get("action", "Start flight"))
	start_button.disabled = true
	start_button.pressed.connect(start_flight)
	if road_layout:
		var primary := road_bar_style()
		primary.bg_color = InstrumentStyle.SELECTED
		primary.border_color = InstrumentStyle.SELECTED
		var primary_hover := primary.duplicate() as StyleBoxFlat
		primary_hover.bg_color = InstrumentStyle.HOVER
		start_button.add_theme_stylebox_override("normal", primary)
		start_button.add_theme_stylebox_override("hover", primary_hover)
		start_button.add_theme_stylebox_override("pressed", primary_hover)
		for color: String in ["font_color", "font_hover_color", "font_pressed_color"]:
			start_button.add_theme_color_override(color, InstrumentStyle.PAGE)
	launch_tools.add_child(start_button)
	pause_button = Button.new()
	pause_button.name = "FlightPauseResume"
	pause_button.focus_mode = Control.FOCUS_NONE
	pause_button.text = "Pause"
	pause_button.disabled = true
	pause_button.pressed.connect(toggle_pause)
	(road_toolbar if road_layout else launch_tools).add_child(pause_button)
	pilot_button = Button.new()
	pilot_button.name = "FlightPilot"
	pilot_button.focus_mode = Control.FOCUS_NONE
	pilot_button.hide()
	pilot_button.pressed.connect(change_pilot)
	(road_toolbar if road_layout else launch_tools).add_child(pilot_button)
	end_button = Button.new()
	end_button.focus_mode = Control.FOCUS_NONE
	end_button.text = "End run"
	end_button.tooltip_text = "End the current flight and retain its record"
	end_button.disabled = true
	end_button.hide()
	end_button.pressed.connect(end_flight)
	launch_tools.add_child(end_button)
	position_button = Button.new()
	position_button.name = "RestartPosition"
	position_button.focus_mode = Control.FOCUS_NONE
	position_button.hide()
	position_button.pressed.connect(_restart_or_retry_position)
	launch_tools.add_child(position_button)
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
	if road_layout:
		footer_panel.offset_left = 0.0
		footer_panel.offset_right = 0.0
		footer_panel.offset_bottom = 0.0
		footer_panel.add_theme_stylebox_override("panel", road_bar_style())
		footer_panel.hide()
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
	if road_layout:
		instruments.hide()
		configuration.hide()
		pad_status.hide()
		shortcut_row.hide()
		road_header.resized.connect(fit_controls_panel.call_deferred)
	if not benchmark_requested and (not verify_only or road_layout):
		camera_picker = OptionButton.new()
		camera_picker.name = "CameraView"
		camera_picker.focus_mode = Control.FOCUS_NONE
		camera_picker.tooltip_text = "Choose a camera. In the cockpit, drag to look and double-click to center."
		for title: String in CAMERA_NAMES:
			camera_picker.add_item(title)
		camera_picker.select(camera_mode)
		camera_picker.item_selected.connect(set_camera_mode)
		(cockpit_workspace.airport_content if road_layout else shortcut_row).add_child(camera_picker)
		graphics_panel = AdvancedGraphics.new()
		graphics_panel.nvidia = nvidia
		hud.add_child(graphics_panel)
		graphics_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
		graphics_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		graphics_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
		if not verify_only or not screenshot_path.is_empty():
			graphics_panel.configure(flight_render_viewport(), camera)
		graphics_panel.appearance_applied.connect(on_graphics_appearance_applied)
		graphics_panel.quality_applied.connect(apply_scene_quality)
		graphics_panel.hide()
		graphics_panel.visibility_changed.connect(on_graphics_visibility_changed)
		radio = CockpitRadio.new()
		if road_layout:
			radio.use_compact_console = true
			cockpit_workspace.mount_cockpit_panel(&"radio", radio)
			radio.size_flags_vertical = Control.SIZE_SHRINK_END
		else:
			hud.add_child(radio)
			radio.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
			radio.grow_horizontal = Control.GROW_DIRECTION_BEGIN
			radio.grow_vertical = Control.GROW_DIRECTION_BEGIN
		radio.hide()
		if road_layout:
			build_road_toolbar()
		create_developer_studio(hud)
		if road_layout:
			build_road_pages()
			setup_road_vehicles()
			_circuit = preload("res://ui/meridian_circuit.gd").new()
			cockpit_workspace.mount_circuit(_circuit)
		if not bridge.inspection_only():
			create_flight_records(hud, road_toolbar if road_layout else header_row)
		var design := InterfaceDesign.new()
		hud.add_child(design)
		design.setup(self, hud, developer_studio._profile)
		developer_studio.catalog = design.catalog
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


func setup_road_vehicles() -> void:
	if not bridge.inspection_only():
		_pad_arm = make_road_button(cockpit_workspace.systems_content, "Arm controller", handle_action.bind("arm_pad"))
		_pad_arm.hide()
		pitch_row.hide()
	if not bridge.scenario.get("multi_vehicle", false):
		return
	if not verify_only:
		setup_road_recovery()
	road_vehicle_selector = RoadVehicleSelector.new()
	road_vehicle_selector.meridian = bridge.scenario_key == "meridian"
	cockpit_workspace.vehicle_card.add_child(road_vehicle_selector)
	road_vehicle_selector.vehicle_requested.connect(select_road_vehicle)
	road_vehicle_selector.page_requested.connect(_open_vehicle_page)
	cockpit_workspace.mission_panel.departure_edited.connect(_queue_placement)
	_prepare_departure = Button.new()
	_prepare_departure.text = "Set up next departure"
	_prepare_departure.hide()
	_prepare_departure.pressed.connect(_prepare_next_departure)
	cockpit_workspace.vehicle_card.add_child(_prepare_departure)
	var panel := cockpit_workspace.mission_panel
	panel.mount_launch(cockpit_workspace.vehicle_card)
	start_button.custom_minimum_size.x = 78
	start_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	departure_picker.item_selected.connect(_queue_placement)
	road_harpie_conditions = VBoxContainer.new()
	road_harpie_conditions.add_child(make_label("Conditions", 12, SUBDUED))
	road_weather_picker = OptionButton.new()
	road_weather_picker.fit_to_longest_item = false
	road_weather_picker.focus_mode = Control.FOCUS_NONE
	for label: String in ["Calm", "10 m/s headwind", "8 m/s crosswind and gust"]:
		road_weather_picker.add_item(label)
	road_weather_picker.item_selected.connect(select_harpie_weather)
	road_harpie_conditions.add_child(road_weather_picker)
	road_harpie_conditions.hide()
	cockpit_workspace.systems_content.add_child(road_harpie_conditions)


func _ensure_systems_panel() -> void:
	if bridge.inspection_only() or live_vehicle_family == "unselected":
		return
	if live_vehicle_family == "phantom" and not is_instance_valid(road_phantom_panel):
		road_phantom_panel = RoadPhantomControlsPanel.new()
		road_phantom_panel.command_changed.connect(edit_phantom_target)
		cockpit_workspace.systems_content.add_child(road_phantom_panel)
		cockpit_workspace.systems_content.move_child(road_phantom_panel, 0)
	elif live_vehicle_family != "phantom" and bridge.scenario.get("multi_vehicle", false) and not is_instance_valid(road_vehicle_panel):
		road_vehicle_panel = RoadVehicleControlsPanel.new()
		road_vehicle_panel.set_key_names(pilot)
		road_vehicle_panel.yaw_available = bridge.scenario_key == "meridian"
		road_vehicle_panel.yaw_changed.connect(_argon_yaw.reset)
		road_vehicle_panel.fan_input_changed.connect(_change_fan_input)
		road_vehicle_panel.individual_fan_changed.connect(edit_road_vehicle_target.bind(true))
		road_vehicle_panel.hide()
		road_vehicle_panel.target_changed.connect(edit_road_vehicle_target)
		road_vehicle_panel.pilot_action.connect(handle_action)
		cockpit_workspace.systems_content.add_child(road_vehicle_panel)


func _prepare_next_departure() -> void:
	# A retained sortie has a run ID. Never edit it or re-arm a live pilot.
	if not can_start_flight() or latest.get("active", false) or bridge.can_place_vehicle(live_vehicle_family):
		return
	if live_vehicle_family == "harpie" and latest.get("stage") == "ended":
		start_flight() # Transport prepares only after end.
	elif live_vehicle_family in ["phantom", "r6"]:
		select_road_vehicle(live_vehicle_family, "", "")


func _departure_preview() -> Dictionary:
	var preview: Dictionary = cockpit_workspace.mission_panel.departure_draft()
	if bridge.scenario_key == "meridian":
		freedom.decorate(preview)
		preview.height_offset_m = cockpit_workspace.mission_panel.height_offset.value
	preview.start_configuration = "vtol" if cockpit_workspace.mission_panel.on_cargo_deck() else departure_picker.get_selected_metadata()
	if live_vehicle_family in ["phantom", "r6"]:
		preview.ignore_scenery_collisions = cockpit_workspace.mission_panel.preview_ignores_scenery(preview.get("start", []))
	return preview


func _can_edit_placement() -> bool:
	return not verify_only and _mission_setup_open() and flight_command in ["", "vehicle/place"] \
		and (bridge.can_place_vehicle(live_vehicle_family) or bridge.placement_in_progress(live_vehicle_family))


func _can_plan_next() -> bool:
	return bridge.scenario_key == "meridian" and latest.get("active",false) and latest.get("run_id") is String and not verify_only and not _tour_locked() \
		and not replay_active() and not developer_studio_open() and not closing and freedom.placement() == "free"


func _queue_placement(_index := -1) -> void:
	if _can_plan_next():
		freedom.pending = {"family":live_vehicle_family, "run":latest.run_id, "draft":_departure_preview()}
		return
	if _can_edit_placement() and not _changing_vehicle():
		cockpit_workspace.mission_panel.show_placement_error("")
		_placement_family = live_vehicle_family
		_placement_due_ms = Time.get_ticks_msec() + 110


func _flush_placement() -> void:
	if not freedom.pending.is_empty() and latest.get("active",false) and latest.get("run_id") != freedom.pending.run:
		freedom.pending.clear()
	if not freedom.pending.is_empty() and not latest.get("active",false) and flight_command.is_empty():
		if freedom.pending.family != live_vehicle_family or freedom.placement() != "free":
			freedom.pending.clear()
		elif _can_edit_placement():
			var draft: Dictionary = freedom.pending.draft
			freedom.pending.clear()
			cockpit_workspace.mission_panel.restore_departure(draft.start,draft.heading_deg)
			cockpit_workspace.mission_panel.height_offset.set_value_no_signal(draft.get("height_offset_m",0.0))
			_queue_placement()
		elif live_vehicle_family == "harpie" and latest.get("stage") == "ended":
			_prepare_next_departure()
	if _placement_family.is_empty():
		return
	if _placement_family == live_vehicle_family and not bridge.has_fresh_snapshot() and not latest.get("active",false):
		return
	if _placement_family != live_vehicle_family or not _can_edit_placement():
		_placement_family = ""
		return
	if not flight_command.is_empty() or cockpit_workspace.map_pick_pending() or Time.get_ticks_msec() < _placement_due_ms:
		return
	# Read the final pair of coordinates and heading together. A later edit
	# during the asynchronous rebuild schedules just one further preview.
	_placement_family = ""
	var preview := _departure_preview()
	if bridge.select_vehicle(live_vehicle_family, "", "", road_harpie_weather, preview, true):
		begin_flight_command("vehicle/place")
	else:
		flight_command_error = "The simulator could not accept the new departure."
		cockpit_workspace.mission_panel.show_placement_error(flight_command_error)


func _restore_parked_departure(view: Dictionary) -> void:
	if not is_instance_valid(cockpit_workspace) or not bridge.can_place_vehicle(live_vehicle_family):
		return
	if not freedom.pending.is_empty():
		return
	var panel := cockpit_workspace.mission_panel
	panel.set_family(live_vehicle_family)
	if live_vehicle_family == "harpie":
		panel.set_release_sites(view.get("release_sites", []))
	var source: Dictionary = view.get("boat", view)
	var position: Array = view.get("rendering_truth", {}).get("body_poses", {}).get("airframe", {}).get("position", [])
	if source.get("departure") is Array and source.departure.size() == 2:
		position = source.departure
	var heading: Variant = source.get("departure_heading_deg")
	if heading == null and source.has("heading_rad"):
		heading = fposmod(90.0 - rad_to_deg(source.heading_rad), 360.0)
	if position.size() >= 2:
		panel.restore_departure(position, heading)
		if view.get("start_configuration") in ["road", "vtol"]:
			departure_picker.select(1 if view.start_configuration == "road" else 0)


func _changing_vehicle() -> bool:
	return is_instance_valid(road_vehicle_selector) and road_vehicle_selector.page_open()


func _open_vehicle_page() -> void:
	if _tour_locked() or not flight_command.is_empty() or not _placement_family.is_empty() or cockpit_workspace.map_pick_pending():
		return
	var departures := _air_departures.duplicate(true)
	var panel := cockpit_workspace.mission_panel
	var current := _departure_preview()
	if live_vehicle_family in ["phantom", "r6", "nevaldi-nv001", "unselected"]:
		departures["phantom" if live_vehicle_family == "unselected" else live_vehicle_family] = current
		departures["nevaldi-nv001"] = current
		if live_vehicle_family == "unselected" and not panel.route().is_empty():
			departures.r6 = current
	var context := {"departures": departures, "weather": road_harpie_weather,
		"last_position": latest.get("last_position"), "berth": latest.get("boat", {}).get("id", ""),
		"destination": panel.route().get("destination", [])}
	road_vehicle_selector.page.present(world_data, bridge.scenario, context, cockpit_workspace.navigation_chart())


func select_road_vehicle(family: String, berth: String, profile: String) -> void:
	if _tour_locked():
		if _changing_vehicle():
			road_vehicle_selector.finish("A tour is in progress.")
		return
	# Keep the Phantom's road draft separate from the Argon's airport stand.
	var panel := cockpit_workspace.mission_panel
	if live_vehicle_family in ["phantom", "r6", "nevaldi-nv001"]:
		_air_departures[live_vehicle_family] = _departure_preview()
	elif live_vehicle_family == "unselected":
		_air_departures.phantom = _departure_preview()
		if family in ["r6", "nevaldi-nv001"] and not panel.route().is_empty():
			_air_departures[family] = _departure_preview()
	var departure: Dictionary = _air_departures.get(family, {})
	# Carry the current land marker across a change to the bike, including
	# custom ENU coordinates, the selected preset and compass bearing.
	if family == "nevaldi-nv001" and live_vehicle_family in ["phantom", "r6", "unselected"]:
		departure = _departure_preview()
	if family == "r6" and departure.is_empty():
		departure = panel.airport_bay(world_data.get("vaderland", {}))
	var weather := road_harpie_weather
	var request := road_vehicle_selector.pending
	if request.get("family") == family:
		departure = request.departure
		weather = request.weather
	if family in ["phantom", "r6"]:
		departure = departure.duplicate(true)
		departure.ignore_scenery_collisions = panel.preview_ignores_scenery(departure.get("start", []))
	if live_vehicle_family != family or request.has("departure"):
		freedom.picked_z = null
		freedom.adjusting = false
		panel.height_offset.set_value_no_signal(0.0)
	if not bridge.select_vehicle(family, berth, profile, weather, departure):
		flight_command_error = "The current simulator state does not allow this vehicle change."
		road_vehicle_selector.finish(flight_command_error)
		return
	begin_flight_command("vehicle/select")


func select_harpie_weather(index: int) -> void:
	var weather: String = ["calm", "headwind", "crosswind-gust"][index]
	if live_vehicle_family != "harpie" or not can_start_flight():
		return
	if bridge.can_place_vehicle("harpie"):
		if bridge.select_vehicle("harpie", "", "", weather, _departure_preview(), true):
			begin_flight_command("vehicle/place")
	elif bridge.select_vehicle("harpie", "", "", weather):
		begin_flight_command("vehicle/select")


func setup_road_recovery() -> void:
	road_recovery = RoadCheckpointRecovery.new()
	cockpit_workspace.look_controls.get_parent().add_child(road_recovery)
	road_recovery.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	road_recovery.refresh_requested.connect(lookup_road_recovery)
	road_recovery.action_requested.connect(resolve_road_recovery)
	road_recovery_request = HTTPRequest.new()
	road_recovery_request.use_threads = true
	road_recovery_request.max_redirects = 0
	road_recovery_request.body_size_limit = 256 * 1024
	road_recovery_request.timeout = 15.0
	road_recovery_request.request_completed.connect(on_road_recovery_lookup)
	add_child(road_recovery_request)


func lookup_road_recovery() -> void:
	if road_recovery_request.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	road_recovery.begin_lookup()
	if bridge.request_checkpoint_recovery(road_recovery_request) != OK:
		road_recovery.finish_lookup("The local simulator is unavailable.")


func on_road_recovery_lookup(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var offer: Variant = JSON.parse_string(body.get_string_from_utf8())
	if result != HTTPRequest.RESULT_SUCCESS or code != 200 or not offer is Dictionary:
		road_recovery.finish_lookup(str(offer.get("detail", "The simulator did not return recovery choices.")) if offer is Dictionary \
			else "The simulator did not return recovery choices.")
		return
	road_recovery_offer = offer
	road_recovery.present(offer)


func resolve_road_recovery(action: String) -> void:
	if _tour_locked() or replay_active() or not bridge.resolve_checkpoint_recovery(action, road_recovery_offer):
		road_recovery.finish_action("Refresh the recovery choices before trying again.")
		return
	var path: String = {"fresh": "checkpoint-start-fresh", "fork": "fork-checkpoint", "resume": "resume-checkpoint"}[action]
	begin_flight_command("/api/native/" + path)


func road_bar_style() -> StyleBoxFlat:
	var bar := StyleBoxFlat.new()
	bar.bg_color = InstrumentStyle.HEADER
	bar.border_color = InstrumentStyle.BORDER
	bar.set_border_width_all(1)
	bar.content_margin_left = 8
	bar.content_margin_right = 8
	bar.content_margin_top = 4
	bar.content_margin_bottom = 4
	return bar


func flight_render_viewport() -> Viewport:
	return cockpit_workspace.scene_viewport if not nvidia and is_instance_valid(cockpit_workspace) else get_viewport()


func interface_viewport() -> Viewport:
	return nvidia.hud_view if nvidia else get_viewport()


func make_road_button(host: Control, caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.text = caption
	button.add_theme_font_size_override("font_size", 12)
	var base := road_bar_style()
	base.bg_color = InstrumentStyle.RAISED
	base.border_color = Color("#425462")
	var selected := base.duplicate() as StyleBoxFlat
	selected.bg_color = Color("#273626")
	selected.border_color = RoadCockpitWorkspace.HEADING
	var hover := base.duplicate() as StyleBoxFlat
	hover.bg_color = InstrumentStyle.PANEL
	button.add_theme_stylebox_override("normal", base)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", selected)
	button.add_theme_stylebox_override("hover_pressed", selected)
	button.add_theme_color_override("font_pressed_color", RoadCockpitWorkspace.HEADING)
	button.add_theme_font_override("font", InstrumentStyle.MEDIUM)
	button.draw.connect(InstrumentStyle.edge_light.bind(button))
	button.pressed.connect(action)
	host.add_child(button)
	return button


func build_road_toolbar() -> void:
	road_free_button = make_road_button(road_toolbar, "Free roam camera", toggle_free_view)
	road_camera_button = make_road_button(road_toolbar, "Cockpit", toggle_cockpit_view)
	var view_tools := cockpit_workspace.viewport_tools
	make_road_button(view_tools, "Top view", show_top_view)
	make_road_button(view_tools, "−", zoom_road_view.bind(1.18)).tooltip_text = "Zoom out"
	make_road_button(view_tools, "+", zoom_road_view.bind(0.85)).tooltip_text = "Zoom in"
	road_light_button = make_road_button(view_tools, "Night", toggle_road_lighting)
	sky_button = make_road_button(view_tools, "Scattered", cycle_sky)
	sky_button.tooltip_text = "Sky conditions"
	sky_button.custom_minimum_size.x = 88
	radio_button.reparent(view_tools)
	radio_button.tooltip_text = "Full radio panel and tuning dial"
	# The transport belongs to the shared viewport, even when the cockpit
	# layout has hidden its radio panel. All vehicles use the same player.
	view_tools.add_child(radio.make_transport())
	make_road_button(cockpit_workspace.look_controls, "‹ Look", nudge_cockpit.bind(PI / 12.0))
	make_road_button(cockpit_workspace.look_controls, "Center", reset_cockpit_look)
	make_road_button(cockpit_workspace.look_controls, "Look ›", nudge_cockpit.bind(-PI / 12.0))
	road_quick_button = make_road_button(view_tools, "Flight controls", toggle_road_quick_controls)
	build_road_quick_controls()
	build_road_down_view()
	update_road_camera_ui()


func build_road_pages() -> void:
	for page: String in ["Mission", "Controls", "Airport views"]:
		add_road_page_button(page)
	var orbit_button := make_road_button(road_toolbar, "360° orbit", recenter_road_workspace)
	orbit_button.tooltip_text = "Orbit the selected vehicle. Drag to rotate, scroll to zoom."
	for page: String in ["Flight test dashboard", "Physics experiments"]:
		add_road_page_button(page)
	if not bridge.inspection_only():
		var experiments := RoadExperiments.new()
		cockpit_workspace.experiments_content.add_child(experiments)
		experiments.setup(bridge.request_experiments)
		var dashboard := RoadFlightDashboard.new()
		cockpit_workspace.dashboard_content.add_child(dashboard)
		dashboard.setup(bridge.request_dashboard)
	var mission := cockpit_workspace.mission_content
	road_portal_box = VBoxContainer.new()
	mission.add_child(road_portal_box)
	road_portal_box.add_child(make_label("Operations cylinder", 12, RoadCockpitWorkspace.HEADING))
	var portals := HFlowContainer.new()
	road_portal_box.add_child(portals)
	road_iris_picker = OptionButton.new()
	road_iris_picker.focus_mode = Control.FOCUS_NONE
	road_iris_picker.add_item("West iris")
	road_iris_picker.add_item("East iris")
	portals.add_child(road_iris_picker)
	make_road_button(portals, "Open", set_road_iris.bind(true))
	make_road_button(portals, "Close", set_road_iris.bind(false))
	road_iris_status = make_label("", 11, SUBDUED)
	road_iris_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	road_portal_box.add_child(road_iris_status)
	var views := OptionButton.new()
	views.focus_mode = Control.FOCUS_NONE
	views.fit_to_longest_item = false
	views.add_item("Choose a viewpoint")
	for label: String in ["Raymond’s control tower", "Arthur’s compliance office", "Engineering and model design", "West iris approach", "Civic plaza", "Arthur in the spinning Iris"]:
		views.add_item(label)
	_district_views = views
	if bridge.scenario.get("world_hash", "") == "cf2d1224884f4222fb01713d0e73e8cb81709f92f4e4e11555be089bccb2b8bd":
		views.add_item("Outer West · OVB base")
		views.add_item("Outer East · OVB base")
		views.add_item("F01 · Freight depot")
		views.add_item("F01 · Mountain circuit overview")
		views.add_item("F01 · Steel spans")
		views.add_item("F01 · Rock bore")
		views.add_item("F01 · Cliff gallery")
	views.item_selected.connect(func(index: int) -> void:
		show_road_district(index)
		views.select(0))
	mission.add_child(views)
	mission.move_child(cockpit_workspace.mission_panel, -1)
	road_place_picker = OptionButton.new()
	road_place_picker.name = "RoadSceneryView"
	road_place_picker.focus_mode = Control.FOCUS_NONE
	road_place_picker.fit_to_longest_item = false
	road_place_picker.add_item("Choose an airport or alpine viewpoint")
	road_place_picker.item_selected.connect(show_road_place)
	cockpit_workspace.airport_content.add_child(road_place_picker)
	make_road_button(cockpit_workspace.viewport_tools, "Alpine routes", open_road_page.bind("Airport views"))
	cockpit_workspace.mission_panel.configuration_suggested.connect(func(configuration_id: String) -> void:
		departure_picker.select(1 if configuration_id == "road" else 0))
	sync_road_pages()


func add_road_page_button(page: String) -> void:
	var button := make_road_button(road_toolbar, page, open_road_page.bind(page))
	button.toggle_mode = true
	road_page_buttons[page] = button


func open_road_page(page: String) -> void:
	if page in ["Flight test dashboard","Physics experiments"] and latest.get("active",false) and not freedom.diagnosing:
		return
	cockpit_workspace.show_page(page, not cockpit_workspace.page_is_open(page))
	sync_road_pages()


func recenter_road_workspace() -> void:
	set_camera_mode(ORBIT_CAMERA if replay_active() or (aircraft.pose_ready and live_vehicle_family != "unselected") else CITY_CAMERA)


func show_road_aircraft() -> void:
	recenter_road_workspace()
	if parked_phantom() and not replay_active():
		camera.fov = 48.0


func sync_road_pages() -> void:
	for page in road_page_buttons:
		road_page_buttons[page].set_pressed_no_signal(cockpit_workspace.page_is_open(page))


func build_road_quick_controls() -> void:
	road_quick_button.toggle_mode = true
	road_quick_button.set_pressed_no_signal(road_quick_enabled)
	road_cockpit_deck = PhantomCockpitDeck.new()
	road_cockpit_deck.command_changed.connect(edit_phantom_target)
	road_cockpit_deck.engagement_changed.connect(sync_phantom_deck)
	road_cockpit_deck.input_section_changed.connect(sync_phantom_deck)
	road_cockpit_deck.visibility_changed.connect(sync_phantom_deck.call_deferred)
	road_cockpit_deck.opacity_changed.connect(func(amount: float) -> void:
		cockpit_hud_opacity = amount
		cockpit_workspace.set_instrument_opacity(amount))
	cockpit_workspace.quick_controls.add_child(road_cockpit_deck)
	road_cockpit_deck.set_expanded_readouts(expanded_cockpit)
	cockpit_workspace.quick_controls.hide()


func toggle_road_quick_controls() -> void:
	road_quick_enabled = not road_quick_enabled
	road_quick_button.set_pressed_no_signal(road_quick_enabled)
	update_road_camera_ui()


func build_road_down_view() -> void:
	if bridge.inspection_only():
		return
	road_down_view = RoadPhantomDownView.new()
	cockpit_workspace.mount_cockpit_panel(&"down", road_down_view)
	road_down_view.mount_world(cockpit_workspace.scene_viewport.world_3d)
	road_down_button = make_road_button(cockpit_workspace.viewport_tools, "Down view", func() -> void:
		road_down_view.set_enabled(road_down_button.button_pressed))
	road_down_button.toggle_mode = true
	road_down_button.set_pressed_no_signal(true)
	road_down_view.set_enabled(true)
	road_down_button.hide()


func request_developer_options(page: String = "") -> void:
	finish_orbit_drag()
	if developer_studio_open():
		if page.is_empty():
			return_from_options()
		else:
			developer_studio.open_tool("", page)
		return
	if can_pause_for_options():
		var run_id: Variant = latest.get("run_id")
		if run_id is String and not run_id.is_empty() and bridge.pause(true):
			options_pause_run_id = run_id
			options_pause_page = page
			begin_flight_command("/api/operator")
			return
	show_developer_studio("", page)


func can_pause_for_options() -> bool:
	return options_needs_pause() and can_manage_flight()


func options_needs_pause() -> bool:
	if not latest.get("active", false) or latest.get("paused", false):
		return false
	return true


func open_options_after_pause() -> void:
	if options_pause_run_id.is_empty():
		return
	if latest.get("run_id") != options_pause_run_id or not latest.get("active", false):
		options_pause_run_id = ""
		options_pause_page = ""
		return
	if flight_command.is_empty() and latest.get("paused", false) and bridge.has_fresh_snapshot():
		options_owned_pause_run_id = options_pause_run_id
		options_pause_run_id = ""
		var page := options_pause_page
		options_pause_page = ""
		show_developer_studio("", page)


func return_from_options() -> void:
	var run_id := options_owned_pause_run_id
	options_owned_pause_run_id = ""
	developer_studio.close_tool()
	if not run_id.is_empty() and latest.get("run_id") == run_id and latest.get("paused", false) \
			and can_manage_flight() and bridge.pause(false):
		begin_flight_command("/api/operator")


func show_developer_studio(tool: String = "", page: String = "") -> void:
	if not is_instance_valid(developer_studio):
		return
	var blocker := developer_options_blocker()
	if not blocker.is_empty():
		status.text = blocker
		status.modulate = WARNING
		return
	help_panel.hide()
	graphics_panel.hide()
	end_key_capture()
	developer_studio.open_tool(tool, page)


func developer_options_blocker() -> String:
	if _tour_locked():
		return "Leave the mission before opening Options."
	if startup_load_active():
		return "Options is available after VTX finishes loading."
	if not flight_command.is_empty():
		return "Wait for the current simulator action before opening Options."
	if options_needs_pause():
		return "Moor the boat before opening Options." if live_vehicle_family == "ricochet" \
			else "Pause the flight before opening Options."
	return ""


func current_engineering_snapshot() -> Dictionary:
	if not freedom.diagnosing or not latest.get("paused",false):
		return {}
	if _tour_locked() or replay_active() or not latest.get("active", false) or not bridge.has_fresh_snapshot():
		return {}
	return latest.duplicate(true)


func toggle_cockpit_view() -> void:
	if camera_mode == COCKPIT_CAMERA:
		recenter_road_workspace()
	elif aircraft.pose_ready or replay_active():
		set_camera_mode(COCKPIT_CAMERA)


func toggle_free_view() -> void:
	if camera_mode == FREE_CAMERA:
		recenter_road_workspace()
	else:
		set_camera_mode(FREE_CAMERA)


func nudge_cockpit(radians: float) -> void:
	cockpit_look.x = clampf(cockpit_look.x + radians, -PI / 2.0, PI / 2.0)


func reset_cockpit_look() -> void:
	cockpit_look = Vector2.ZERO


func zoom_road_view(factor: float) -> void:
	if camera_mode == ORBIT_CAMERA:
		orbit_distance = clampf(orbit_distance * factor, ORBIT_MIN_DISTANCE, ORBIT_MAX_DISTANCE)
	elif camera_mode != COCKPIT_CAMERA:
		camera.fov = clampf(camera.fov * factor, 14.0, 85.0)


func show_top_view() -> void:
	if not aircraft.pose_ready:
		return
	set_camera_mode(ORBIT_CAMERA)
	orbit_initialised = true
	orbit_azimuth = PI * 0.5
	orbit_elevation = deg_to_rad(89.8)
	orbit_distance = 60.0
	reset_camera_motion()


func cycle_sky() -> void:
	if not world_ready:
		return
	sky_index = (sky_index + 1) % SKY_CYCLE.size()
	world.set_conditions(SKY_CYCLE[sky_index])
	sky_button.text = SKY_CYCLE[sky_index]


func toggle_road_lighting() -> void:
	if not world_ready:
		return
	road_lighting = {&"day": &"dusk", &"dawn": &"dusk", &"dusk": &"night", &"night": &"day"}[road_lighting]
	world.set_lighting_mode(road_lighting)
	if is_instance_valid(_freight):
		_freight.light(road_lighting != &"day")
	road_light_button.text = {&"day": "Dusk", &"dusk": "Night", &"night": "Day"}[road_lighting]


func set_road_iris(open: bool) -> void:
	if world_ready and bridge.has_fresh_snapshot() and not verify_only and not replay_active() and not _tour_locked():
		var door := "west" if road_iris_picker.selected == 0 else "east"
		if not bridge.request_iris(door, open):
			road_iris_status.text = "Iris control is busy or unavailable."


func _survey_allowed() -> bool:
	return world_ready and not latest.get("active", false) and not latest.get("paused", false) \
		and flight_command.is_empty() and not replay_active() and not _tour_locked() \
		and OuterSurvey.supported(world_data.get("displayed_world_sha256", ""))


func show_road_district(index: int) -> void:
	if not world_ready or index == 0:
		return
	if index >= 10:
		if not _survey_allowed() or not world_data.vaderland.has("meridian_alpine"):
			return
		var course: Dictionary = world_data.vaderland.meridian_alpine
		if index == 10:
			teleport_road_camera(Vector3(155,3220,-5295),Vector3(155,290,-6120))
			return
		var reach: Dictionary = [course.gaps[0],course.tunnels[0],course.galleries[0]][index-11]
		var a := WorldView.to_scene(course.points[int(reach.first)])
		var b := WorldView.to_scene(course.points[int(reach.last)])
		var along := (b-a).normalized()
		if index == 11:
			teleport_road_camera(a.lerp(b,.31)+Vector3.UP*105.+Vector3.UP.cross(along)*372.,a.lerp(b,.45))
		else:
			teleport_road_camera(a-along*34.+Vector3.UP*3.2,a+along*60.+Vector3.UP*4.)
		return
	if index == 9:
		if _survey_allowed() and is_instance_valid(_freight):
			teleport_road_camera(Freight01.FRAME * Vector3(23, 20, 44), Freight01.FRAME * Vector3(0, 8.3, 3.6))
		return
	if index in [7, 8]:
		var side := "west" if index == 7 else "east"
		if _survey_allowed() and _bases.has(side):
			var centre: Vector3 = _bases[side]
			teleport_road_camera(centre + Vector3(99, 79, 131), centre + Vector3.UP * 6.0)
		return
	if index in [2, 6]:
		world.set_arthur_tumbling(index == 6)
		var office: Dictionary = world.arthur_view()
		if not office.is_empty():
			teleport_road_camera(office.eye, office.aim)
			_follow_arthur = true
			return
		if index == 6:
			return
	# Exact district camera positions in the Road cockpit's app.js.
	var views := [
		[[116.78, -231.08, 91.67], [116.0, -232.63, 91.37]],
		[[1002.12, -340.43, 11.96], [1003.23, -342.09, 11.56]],
		[[-7.0, -360.0, 2.1], [28.0, -302.0, 6.5]],
		[[923.0, -325.0, 18.0], [1050.0, -325.0, 18.0]],
		[[-151.0, 2257.0, 40.0], [-183.0, 2325.0, 66.0]],
	]
	var view: Array = views[index - 1]
	teleport_road_camera(WorldView.to_scene(view[0]), WorldView.to_scene(view[1]))


func show_road_place(index: int) -> void:
	if not world_ready or index == 0:
		return
	var point: Array = road_place_picker.get_item_metadata(index)
	var aim := WorldView.to_scene([point[0], point[1], 0.0])
	aim.y = world.terrain_height_at(aim)
	var eye := aim + Vector3(-190.0, 135.0, 190.0)
	eye.y = maxf(eye.y, world.terrain_height_at(eye) + 20.0)
	teleport_road_camera(eye, aim)


func teleport_road_camera(eye: Vector3, aim: Vector3) -> void:
	_follow_arthur = false
	set_camera_mode(FREE_CAMERA)
	camera.global_position = eye
	camera.look_at(aim, Vector3.UP)
	road_view.enter(camera)


func _update_camera_hint() -> void:
	if is_instance_valid(road_camera_button):
		var title := "Exit cockpit" if camera_mode == COCKPIT_CAMERA else "Cockpit"
		road_camera_button.text = "%s · %s" % [title, pilot.key_name("camera")]


func update_road_camera_ui() -> void:
	_update_camera_hint()
	if not is_instance_valid(cockpit_workspace) or not is_instance_valid(road_camera_button):
		return
	var in_cockpit := camera_mode == COCKPIT_CAMERA
	var flight_view := camera_mode in [0, COCKPIT_CAMERA, ORBIT_CAMERA] # Chase, cockpit and 360°
	road_free_button.text = "Exit free roam" if camera_mode == FREE_CAMERA else "Free roam camera"
	var readings: bool = latest.get("active", false) or replay_active() or developer_studio_open()
	cockpit_workspace.show_flight_instrument(flight_view and readings, in_cockpit)
	var phantom := live_vehicle_family == "phantom"
	sync_phantom_deck()
	if is_instance_valid(road_down_view):
		var has_down_view := (phantom or live_vehicle_family == "r6") and flight_view
		var eligible: bool = world_ready and flight_ready and has_down_view and latest.get("active", false) and not replay_active()
		road_down_button.visible = eligible
		road_down_view.present(aircraft, latest, eligible, _cockpit_fresh())


func sync_phantom_deck() -> void:
	if not is_instance_valid(road_cockpit_deck) or not is_instance_valid(road_phantom_panel):
		return
	var replay := replay_active()
	var view := latest
	var phantom := live_vehicle_family == "phantom"
	var fresh: bool = _cockpit_fresh()
	var allowed := not replay and not verify_only and can_send_controls()
	var held: Dictionary = {}
	var pending := {}
	if replay:
		var frame := flight_records.frame()
		phantom = ReplayIdentity.phantom_matches(frame, flight_records.context)
		view = {"rendering_truth":frame, "observation":frame.get("observation", {}), "run_id":flight_records.recording.run_id}
		fresh = true
		held = frame.get("command", {})
	elif phantom and fresh:
		held = _cockpit_held()
		for field: String in PhantomCockpitDeck.SWITCHES.values():
			if _cockpit_in_transit(field):
				pending[field] = true
	var cockpit_controls := camera_mode in [COCKPIT_CAMERA, ORBIT_CAMERA] and phantom
	var mission: bool = latest.get("active", false) or replay
	var shown: bool = cockpit_controls and road_quick_enabled and (mission or developer_studio_open())
	road_quick_button.visible = cockpit_controls
	cockpit_workspace.quick_controls.visible = shown
	road_cockpit_deck.visible = shown and phantom
	cockpit_workspace.set_instrument_opacity(cockpit_hud_opacity if phantom else 1.0)
	road_phantom_panel.visible = phantom and not replay and mission
	road_cockpit_deck.present(view if mission else {}, held if mission else {}, fresh and mission, allowed and phantom, replay, pending)
	var cockpit_inputs := road_cockpit_deck.is_visible_in_tree() and road_cockpit_deck.inputs_open()
	road_phantom_panel.mount_ecu(road_cockpit_deck.ecu_host if cockpit_inputs else null,
		not cockpit_inputs or road_cockpit_deck.engaged)
	# Use the original six switches in the flight deck. Only hand them to the dock
	# when the flight deck itself has been put away.
	road_cockpit_deck.mount_switches(road_phantom_panel.switch_host if not road_cockpit_deck.is_visible_in_tree() and road_phantom_panel.is_visible_in_tree() else null)
	if phantom:
		road_phantom_panel.update_view(view if fresh and mission else {}, held if mission else {}, allowed)
		road_phantom_panel.sync_actions(road_cockpit_deck)


func update_road_hud() -> void:
	if is_instance_valid(_circuit):
		_circuit.update_lap(latest if not replay_active() else {}, world_data.get("vaderland",{}).get("meridian_alpine",{}))
	if is_instance_valid(_district_views) and _district_views.item_count >= 9:
		var blocked := not _survey_allowed()
		for i in range(7, _district_views.item_count):
			if _district_views.is_item_disabled(i) != blocked:
				_district_views.set_item_disabled(i, blocked)
	var fresh: bool = _cockpit_fresh()
	cockpit_workspace.update_view(latest, fresh)
	cockpit_workspace.set_mission_family(live_vehicle_family)
	var editable := fresh and _mission_setup_open() and flight_command.is_empty()
	if bridge.supports_vehicle_selection():
		editable = _can_edit_placement() or (live_vehicle_family == "unselected" and fresh and flight_command.is_empty() \
			and not bridge.requires_recovery and not latest.get("active", false) and not latest.get("paused", false))
	cockpit_workspace.set_mission_editable(editable and not verify_only and not _tour_locked(),_can_plan_next())
	if bridge.scenario_key == "meridian" and is_instance_valid(freedom.mode) and freedom.mode.is_inside_tree():
		freedom.update(self, latest)
	cockpit_workspace.mission_panel.show_pilot(latest, can_start_flight() and not verify_only)
	cockpit_workspace.show_placement_hint(live_vehicle_family == "unselected" or not bridge.supports_vehicle_selection(),
		not _placement_family.is_empty() or flight_command == "vehicle/place")
	if is_instance_valid(road_portal_box):
		road_portal_box.visible = live_vehicle_family not in BackendBridge.MERIDIAN_VEHICLES and world_data.get("vaderland", {}).has("operations") and not _tour_locked()
	if is_instance_valid(road_iris_status):
		var iris: Dictionary = latest.get("iris", {})
		var side := "west" if road_iris_picker.selected == 0 else "east"
		var angle: Variant = iris.get(side)
		if angle is float or angle is int:
			road_iris_status.text = "%s iris  ·  %.0f%%" % [side.capitalize(), float(angle) * 100.0]
	update_road_camera_ui()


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
	var compact := is_instance_valid(cockpit_workspace)
	var pitch_details: Control = controls
	if compact:
		pitch_details = cockpit_workspace.systems_content
	pitch_row = HBoxContainer.new()
	pitch_row.add_theme_constant_override("separation", 9)
	pitch_details.add_child(pitch_row)
	pitch_row.add_child(make_label("Pitch" if compact else "Pitch demand", 12 if compact else 15, SUBDUED))
	pitch_slider = HSlider.new()
	pitch_slider.custom_minimum_size = Vector2(80 if compact else 182, 20)
	if compact:
		pitch_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pitch_slider.min_value = -1.0
	pitch_slider.max_value = 1.0
	pitch_slider.step = 0.01
	pitch_slider.scrollable = false
	pitch_slider.focus_mode = Control.FOCUS_NONE
	pitch_slider.editable = false
	pitch_slider.tooltip_text = "Manual pitch demand from −1.00 nose-down to +1.00 nose-up"
	pitch_slider.value_changed.connect(on_pitch_slider_changed)
	pitch_row.add_child(pitch_slider)
	pitch_readout = make_label("+0.00", 12 if compact else 15, INK)
	pitch_readout.custom_minimum_size.x = 38 if compact else 49
	pitch_row.add_child(pitch_readout)
	var trim_host := pitch_details if compact else pitch_row
	pitch_hold_readout = make_label("Pitch hold off", 12 if compact else 15, SUBDUED)
	pitch_hold_readout.custom_minimum_size.x = 115
	pitch_hold_readout.tooltip_text = "Space release holds the measured nose angle. Move the slider, pitch keys or armed pitch stick to take over."
	trim_host.add_child(pitch_hold_readout)
	pitch_hold_readout.visible = expanded_cockpit
	yaw_trim_readout = make_label("Heading —   ·   Trim off", 12 if compact else 15, SUBDUED)
	trim_host.add_child(yaw_trim_readout)
	yaw_trim_readout.visible = expanded_cockpit
	yaw_trim_button = Button.new()
	yaw_trim_button.flat = true
	yaw_trim_button.focus_mode = Control.FOCUS_NONE
	yaw_trim_button.text = "Set yaw trim"
	yaw_trim_button.disabled = true
	yaw_trim_button.add_theme_font_size_override("font_size", 14)
	yaw_trim_button.add_theme_color_override("font_color", ACCENT)
	yaw_trim_button.pressed.connect(toggle_yaw_trim)
	trim_host.add_child(yaw_trim_button)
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
	var title := make_label("Controls", 30, InstrumentStyle.INK)
	title.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	help_header.add_child(title)
	guide_search = LineEdit.new()
	guide_search.name = "FilterControls"
	guide_search.placeholder_text = "Find a control or key"
	guide_search.clear_button_enabled = true
	guide_search.custom_minimum_size.x = 214
	guide_search.text_changed.connect(_filter_controls)
	help_header.add_child(guide_search)
	var devices := ButtonGroup.new()
	for device in ["Keyboard", "Xbox / joystick"]:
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
	_reserved_slots = CheckButton.new()
	_reserved_slots.text = "Reserved keys"
	_reserved_slots.tooltip_text = "Show inactive key slots so you can move a reserved binding."
	_reserved_slots.focus_mode = Control.FOCUS_NONE
	_reserved_slots.toggled.connect(func(_on: bool) -> void: _filter_controls(guide_search.text))
	preset_row.add_child(_reserved_slots)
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
	_profile_picker = VehicleSteering.new()
	help_body.add_child(_profile_picker)
	_profile_picker.setup(pilot)
	_profile_picker.profile_selected.connect(_edit_vehicle_profile)
	pad_setup = PadSetup.new()
	help_body.add_child(pad_setup)
	pad_setup.setup(pilot)
	pad_setup.bindings_changed.connect(update_control_hints)
	_vehicle_legend = Label.new()
	_vehicle_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_vehicle_legend.add_theme_font_size_override("font_size", 15)
	_vehicle_legend.add_theme_color_override("font_color", DeveloperStudio.INSPECTION_TEXT)
	help_body.add_child(_vehicle_legend)
	help_panel.visibility_changed.connect(func() -> void:
		if not help_panel.is_visible_in_tree():
			_edit_vehicle_profile(""))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 4)
	help_body.add_child(grid)
	for title_text in ["Control", "Binding"]:
		var column := make_label(title_text, 14, DeveloperStudio.INSPECTION_MUTED)
		column.add_theme_font_override("font", InstrumentStyle.MEDIUM)
		column.custom_minimum_size.y = 34
		column.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		column.add_theme_stylebox_override("normal", preload("res://ui/road_instrument_style.gd").rule(Color.TRANSPARENT, DeveloperStudio.INSPECTION_BORDER))
		grid.add_child(column)
	var key_style := {}
	for state in ["normal", "hover", "pressed", "focus"]:
		var fill := InstrumentStyle.FIELD if state == "normal" else InstrumentStyle.ACTIVE
		var edge := DeveloperStudio.INSPECTION_BORDER if state == "normal" else DeveloperStudio.INSPECTION_ACCENT
		var style := DeveloperStudio._inspection_surface(fill, edge, 7, 1)
		style.set_border_width_all(0)
		style.border_width_bottom = 1
		key_style[state] = style
	for section in GUIDE_SECTIONS:
		var heading := make_label(section[0].to_upper(), 13, DeveloperStudio.INSPECTION_ACCENT)
		heading.custom_minimum_size.y = 34
		heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		heading.add_theme_font_override("font", InstrumentStyle.DISPLAY)
		var group := {"header":[heading, HSeparator.new()], "rows":[], "title":section[0]}
		guide_sections.append(group)
		for node: Control in group.header:
			grid.add_child(node)
		for row in section[1]:
			var action := make_label(row[0], 16, DeveloperStudio.INSPECTION_TEXT)
			action.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			action.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			action.custom_minimum_size.x = 260
			grid.add_child(action)
			var binding_cell := Control.new()
			binding_cell.custom_minimum_size = Vector2(280, 24)
			grid.add_child(binding_cell)
			var key_box := HBoxContainer.new()
			binding_cell.add_child(key_box)
			key_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			if row.size() > 4:
				key_box.add_child(make_label(row[4], 14, INK))
			for key_action: String in row[1]:
				var key_button := Button.new()
				key_button.custom_minimum_size.x = 96
				key_button.clip_text = true
				key_button.focus_mode = Control.FOCUS_NONE
				key_button.add_theme_font_override("font", InstrumentStyle.READOUT)
				key_button.add_theme_font_size_override("font_size", 15)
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
			action.tooltip_text = row[3]
			action.mouse_filter = Control.MOUSE_FILTER_PASS
			group.rows.append({"nodes":[action, binding_cell], "actions":row[1], "pad":pad_key, "source":row})
	# Horizontal overflow on very narrow windows is handled by the scroll container.
	help_scroll.custom_minimum_size.x = minf(640.0, help_body.get_combined_minimum_size().x)
	get_viewport().size_changed.connect(fit_controls_panel)
	select_help_device(GUIDE_KEYBOARD)
	help_panel.hide()


func _edit_vehicle_profile(family: String) -> void:
	end_key_capture()
	pilot.set_edit_family(family)
	pad_setup.edit_profile(pilot.binding_profile(), pilot.binding_family())
	_reserved_slots.set_pressed_no_signal(false)
	binding_status.text = ""
	refresh_key_labels()


func _select_input_vehicle(family: String) -> void:
	pilot.set_vehicle_family(family)
	if is_instance_valid(_profile_picker):
		if help_panel.is_visible_in_tree():
			_profile_picker._show_current()
		else:
			_edit_vehicle_profile("")


func _describe_bindings(editor: FlightInput) -> void:
	var family := pilot.binding_family()
	var titles: Array = VehicleBindings.GROUPS.get(family, [])
	_reserved_slots.visible = not titles.is_empty()
	for i in guide_sections.size():
		var group: Dictionary = guide_sections[i]
		group.header[0].text = (titles[i] if i < titles.size() else group.title).to_upper()
		for row: Dictionary in group.rows:
			var original: Array = row.source
			var first: String = row.actions[0] if not row.actions.is_empty() else ""
			var spec := VehicleBindings.row(family, first)
			row.unused = i < titles.size() and spec.is_empty()
			var display: String = original[0] if spec.is_empty() else spec[0]
			if first == "start" and not titles.is_empty():
				display = "Start run"
			var label: Label = row.nodes[0]
			label.text = ("Reserved · " if row.unused else "") + display
			label.tooltip_text = original[3] if spec.is_empty() else spec[2]
			if row.unused:
				label.tooltip_text = "This binding has no function on the selected vehicle. Rebind it to free its key."
			row.pad.text = original[2] if spec.is_empty() else spec[1]
			if row.pad.text.is_empty() and not first.is_empty():
				row.pad.text = editor.key_name(first) + "  ·  Keyboard"
			for action: String in row.actions:
				_binding_titles[action] = label.text


func _filter_controls(query: String) -> void:
	var match_text := query.strip_edges().to_lower()
	_vehicle_legend.text = RoadVehicleControlsPanel.input_legend(pilot.binding_family(), pilot.binding_profile(), help_device == GUIDE_XBOX)
	_vehicle_legend.visible = not _vehicle_legend.text.is_empty() and (match_text.is_empty() or _vehicle_legend.text.to_lower().contains(match_text))
	for group: Dictionary in guide_sections:
		var any_match := false
		for row: Dictionary in group.rows:
			var parts := PackedStringArray([group.header[0].text, row.nodes[0].text, row.nodes[0].tooltip_text])
			if help_device == GUIDE_XBOX or row.actions.is_empty():
				parts.append(row.pad.text)
			else:
				for action: String in row.actions:
					parts.append(pilot.binding_profile().key_name(action))
			var visible_slot: bool = not row.unused or (help_device == GUIDE_KEYBOARD and _reserved_slots.button_pressed)
			var show_row := visible_slot and (match_text.is_empty() or " ".join(parts).to_lower().contains(match_text))
			for node: Control in row.nodes:
				node.visible = show_row
			any_match = any_match or show_row
		for node: Control in group.header:
			node.visible = any_match


func select_help_device(device: int) -> void:
	end_key_capture()
	help_device = device
	for i in range(help_device_buttons.size()):
		help_device_buttons[i].set_pressed_no_signal(i == device)
	var show_pad := device == GUIDE_XBOX
	pad_setup.visible = show_pad
	pad_status.visible = show_pad
	preset_row.visible = not show_pad
	for i in range(help_key_cells.size()):
		help_key_cells[i].visible = not show_pad
		help_pad_cells[i].visible = show_pad
	refresh_key_labels()
	binding_status.text = ""
	fit_controls_panel.call_deferred()


func refresh_key_labels() -> void:
	if is_instance_valid(road_vehicle_panel):
		road_vehicle_panel.set_key_names(pilot)
	var editor: FlightInput = pilot.binding_profile()
	_describe_bindings(editor)
	for key_action in help_key_buttons:
		var button := help_key_buttons[key_action]
		var name := editor.key_name(key_action)
		button.text = "Press a key" if key_action == capture_action else name
		button.tooltip_text = "Rebind %s (%s)" % [_binding_titles[key_action], name]
	for i in range(PRESETS.size()):
		if PRESETS[i][1] == editor.key_binding_preset():
			preset_picker.select(i)
			break
	update_control_hints()
	_filter_controls(guide_search.text)
	fit_controls_panel.call_deferred()


func _shortcut_hint(action: String, xbox: String) -> String:
	if help_device == GUIDE_XBOX:
		var stick := pilot.joystick
		if stick == null:
			return xbox
		var axis: Variant = JOYSTICK_AXES.get(action)
		if pilot.vehicle_family() == "nevaldi-nv001" and action == "wheel_drive":
			axis = JOY_AXIS_RIGHT_Y
		if pilot.vehicle_family() == "r6" and action in ["yaw_left", "yaw_right"] and not (is_instance_valid(road_vehicle_panel) and road_vehicle_panel.direct_fans_enabled()):
			var turn := JOY_BUTTON_LEFT_SHOULDER if action == "yaw_left" else JOY_BUTTON_RIGHT_SHOULDER
			return "Button %d" % stick.buttons[turn] if stick.buttons.has(turn) else pilot.key_name(action)
		if axis != null and stick.axes.has(axis):
			return "Axis %d" % stick.axes[axis]
		var button: Variant = JOYSTICK_BUTTONS.get(action, FlightInput.BUTTON_ACTIONS.find_key(action))
		if action == "airbrake":
			button = JOY_BUTTON_B
		if button != null and stick.buttons.has(button):
			return "Button %d" % stick.buttons[button]
	return pilot.key_name(action)


func update_control_hints() -> void:
	_update_camera_hint()
	var show_pad := help_device == GUIDE_XBOX
	var device := "Joystick" if pilot.joystick != null else "Xbox / XInput"
	var preset := {"default":"Default", "custom":"Custom", "arrows":"Arrow keys"}
	shortcut_identity.text = device if show_pad else "Keyboard · " + str(preset[pilot.key_binding_preset()])
	help_button.text = "Controls   " + _shortcut_hint("help", "Y")
	for i in range(SHORTCUTS.size()):
		var shortcut: Array = SHORTCUTS[i]
		var family := pilot.vehicle_family()
		var first: String = shortcut[1][0]
		var spec := VehicleBindings.row(family, first)
		var binding: String = spec[1] if not spec.is_empty() else shortcut[2]
		var keys := PackedStringArray()
		for action: String in shortcut[1]:
			var hint := _shortcut_hint(action, binding)
			if not keys.has(hint):
				keys.append(hint)
		shortcut_keys[i].text = " / ".join(keys)
		var entry := shortcut_keys[i].get_parent() as Control
		entry.get_child(0).text = spec[3] if not spec.is_empty() else shortcut[0]
		var shared := first in ["camera", "orbit_camera", "pause"]
		entry.visible = (shared or not VehicleBindings.unused(family, first)) and (not show_pad or not binding.is_empty())


func select_binding_preset(index: int) -> void:
	end_key_capture()
	var result: Error = pilot.binding_profile().apply_key_preset(PRESETS[index][1])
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
	var editor: FlightInput = pilot.binding_profile()
	var occupied := editor.action_bound_to(key)
	if not occupied.is_empty() and occupied != capture_action:
		binding_status.text = "%s already controls %s. Choose another key." % [editor.key_name(occupied), _binding_titles.get(occupied, occupied)]
		return
	var result := editor.bind_key(capture_action, key)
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
	if is_instance_valid(cockpit_workspace):
		cockpit_workspace.offset_top = road_header.get_combined_minimum_size().y
		cockpit_workspace.offset_bottom = 0.0
	if is_instance_valid(developer_studio):
		return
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
	if is_instance_valid(radio) and not is_instance_valid(cockpit_workspace):
		radio.offset_right = -22.0
		radio.offset_bottom = guide_bottom
		radio.reset_size()


func toggle_help() -> void:
	if is_instance_valid(developer_studio):
		request_developer_options("controls")
		return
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
	if is_instance_valid(developer_studio):
		request_developer_options("graphics")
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


func create_flight_records(hud: CanvasLayer, toolbar: Control) -> void:
	flight_records = FlightRecords.new()
	hud.add_child(flight_records)
	flight_records.setup(bridge.request_flight_record, can_open_replay, restore_saved_flight, can_restore_saved_flight, tray_style())
	flight_records.position = Vector2(22, 114)
	flight_records.replay_started.connect(_enter_replay)
	flight_records.replay_ended.connect(_leave_replay)
	var button := make_road_button(toolbar, "Flight records", toggle_flight_records)
	button.name = "OpenFlightRecords"
	var engineering := toolbar.get_node_or_null("OpenDeveloperTools")
	if engineering != null:
		toolbar.move_child(button, engineering.get_index() + 1)


func toggle_flight_records() -> void:
	if not is_instance_valid(flight_records) or _tour_locked():
		return
	if flight_records.visible:
		flight_records.close()
	else:
		flight_records.show()
		flight_records.load_index()


func replay_active() -> bool:
	return is_instance_valid(flight_records) and flight_records.active()


func can_open_replay() -> bool:
	return not _tour_locked() and world_ready and (flight_ready or live_vehicle_family == "unselected") and not closing and flight_command.is_empty() \
		and not latest.get("active", false) and bridge.has_fresh_snapshot()


func can_restore_saved_flight(record: Dictionary) -> bool:
	return not replay_active() and can_open_replay() and bridge.can_restore_saved_flight(record)


func restore_saved_flight(record: Dictionary) -> bool:
	if not can_restore_saved_flight(record) or not bridge.restore_saved_flight(record):
		return false
	begin_flight_command(bridge.saved_restore_path(record))
	return true


func _enter_replay() -> void:
	if is_instance_valid(mission_tours):
		mission_tours.hide()
		tour_panel.present({}, "", "", false, false, "Close replay to join a mission.")
	if is_instance_valid(road_down_view):
		road_down_view.present(aircraft, latest, false, false)
		road_down_button.hide()
	if is_instance_valid(road_recovery):
		road_recovery.set_replay_suppressed(true)
	pilot.disarm_pad()
	pilot.resample_owned_axes()
	_pre_replay_world_visible = world.visible
	_pre_replay_aircraft_visible = aircraft.visible
	aircraft.hide()
	chase_initialised = false
	orbit_initialised = false
	replay_displayed_index = -1
	_build_replay_track()
	refresh_flight_controls()


func _leave_replay() -> void:
	if is_instance_valid(mission_tours):
		mission_tours.show()
	if is_instance_valid(road_recovery):
		road_recovery.set_replay_suppressed(false)
	if is_instance_valid(replay_aircraft):
		replay_aircraft.hide()
	if is_instance_valid(_replay_track):
		_replay_track.queue_free()
		_replay_track = null
	world.visible = _pre_replay_world_visible
	aircraft.visible = _pre_replay_aircraft_visible
	chase_initialised = false
	orbit_initialised = false
	refresh_flight_controls()


func _build_replay_track() -> void:
	if not ReplayIdentity.world_matches(world_data, flight_records.context):
		return
	var points := PackedVector3Array()
	for frame: Dictionary in flight_records.frames:
		var point := ReplayIdentity.airframe_track_point(frame)
		if point.is_finite():
			points.append(point)
	if points.size() < 2:
		return
	var path := ImmediateMesh.new()
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = ACCENT
	path.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, ink)
	for point: Vector3 in points:
		path.surface_add_vertex(point)
	path.surface_end()
	_replay_track = MeshInstance3D.new()
	_replay_track.mesh = path
	_replay_track.hide()
	add_child(_replay_track)


func _replay_actor_for(family: String) -> Node3D:
	if _replay_aircraft_family == family and is_instance_valid(replay_aircraft):
		return replay_aircraft
	if is_instance_valid(replay_aircraft):
		replay_aircraft.hide()
	var next: Node3D
	if family == "phantom":
		next = AircraftView.new()
	elif family == "r6":
		var r6 := RoadAirVehicle.new()
		if not r6.setup_recorded_r6(road_asset_root()):
			r6.free()
			return null
		next = r6
	if next == null:
		return null
	if is_instance_valid(replay_aircraft):
		replay_aircraft.queue_free()
	replay_aircraft = next
	_replay_aircraft_family = family
	add_child(next)
	return next


func _update_replay(delta: float) -> void:
	flight_records.advance(delta)
	var frame := flight_records.frame()
	var index := flight_records.frame_index
	if replay_displayed_index != index:
		replay_displayed_index = index
		var compatible_world := ReplayIdentity.world_matches(world_data, flight_records.context)
		world.visible = compatible_world and _pre_replay_world_visible
		if compatible_world:
			world.set_simulation_time(float(frame.t_s))
		var family := "phantom" if ReplayIdentity.phantom_matches(frame, flight_records.context) else ""
		if family.is_empty() and ReplayIdentity.r6_matches(frame, flight_records.context):
			family = "r6"
		var actor := _replay_actor_for(family) if compatible_world and not family.is_empty() else null
		if actor != null:
			actor.set_cockpit_cutaway(camera_mode == COCKPIT_CAMERA)
			actor.update_from_view({"run_id": flight_records.recording.run_id,
				"rendering_truth": frame, "paused": true, "active": false}, 0.0)
		var show_actor: bool = actor != null and actor.pose_ready
		if not show_actor and is_instance_valid(replay_aircraft):
			replay_aircraft.hide()
		if is_instance_valid(_replay_track):
			_replay_track.visible = compatible_world and not show_actor
		var notice := ""
		if not compatible_world:
			notice = "Recorded terrain does not match the loaded world."
		elif not show_actor:
			notice = "Recorded path only. The aircraft visual or measured pose is unavailable."
		flight_records.compatibility_notice(notice)
		if is_instance_valid(cockpit_workspace):
			cockpit_workspace.update_recorded_view(ReplayIdentity.telemetry_frame(frame), compatible_world)
	sync_phantom_deck()
	status.text = "RECORDED STATE  ·  %.2f s" % float(frame.t_s)
	status.modulate = ACCENT
	instruments.text = "ALT —    AIRSPEED —    V/S —    RECORDED FUEL " + ReplayIdentity.fuel_text(frame)
	configuration.text = "Replay inspection  ·  Flight controls disabled"
	pad_status.text = "Return to live to start a flight"
	if is_instance_valid(replay_aircraft) and replay_aircraft.visible:
		replay_aircraft.set_cockpit_cutaway(camera_mode == COCKPIT_CAMERA)
		update_camera(delta, replay_aircraft)
	else:
		var point := ReplayIdentity.airframe_track_point(frame)
		if point.is_finite():
			configuration.text += "  ·  Recorded ENU %.1f / %.1f / %.1f m" % [point.x, -point.z, point.y]


func create_developer_studio(hud: CanvasLayer) -> void:
	var profile := StudioProfile.new()
	var profile_error := profile.load_profiles()
	help_scroll.custom_minimum_size = Vector2.ZERO
	help_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	help_panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	for button: Button in help_device_buttons:
		DeveloperStudio._tab_style(button)
		button.add_theme_color_override("font_pressed_color", InstrumentStyle.SELECTED)
		button.add_theme_color_override("font_hover_pressed_color", InstrumentStyle.SELECTED)
	help_scroll.add_theme_stylebox_override("panel", DeveloperStudio._inspection_surface(InstrumentStyle.PANEL, InstrumentStyle.BORDER, 18, 8))
	help_header.get_parent().add_theme_constant_override("separation", 12)
	help_panel.visibility_changed.connect(func() -> void:
		if not help_panel.is_visible_in_tree():
			end_key_capture())
	graphics_panel.mount_in_options(DeveloperStudio.INSPECTION_TEXT)
	var actions := {"controls_page": help_panel, "graphics_page": graphics_panel, "exit": request_close}
	vehicle_sounds = VehicleSounds.new()
	hud.add_child(vehicle_sounds)
	actions.vehicle_sounds = vehicle_sounds
	if bridge.scenario_key == "meridian":
		actions.pointer_option = scene_placement.option()
		actions.permissions = freedom.setup(self)
	if is_instance_valid(cockpit_workspace):
		cockpit_workspace.bind_cockpit_profile(profile)
		actions.merge({
			"arrange": cockpit_workspace.begin_cockpit_layout,
			"arrangement_clearance": cockpit_workspace.set_cockpit_arrangement_clearance,
			"set": cockpit_workspace.set_cockpit_layout,
			"cancel": cockpit_workspace.cancel_cockpit_layout,
		})
	developer_studio = DeveloperStudio.new()
	developer_studio.setup(current_engineering_snapshot, radio.add_producer_audio,
		tray_style(), profile, actions)
	hud.add_child(developer_studio)
	developer_studio.mount_in_overlay()
	developer_studio.return_requested.connect(return_from_options)
	developer_studio.visibility_changed.connect(on_graphics_visibility_changed)
	if profile_error != OK and profile_error != ERR_FILE_NOT_FOUND:
		push_warning("Could not load the VTX Studio layout: " + error_string(profile_error))
	var host: Control = road_toolbar if is_instance_valid(road_toolbar) else shortcut_row
	developer_options_button = make_road_button(host, "Options · Esc", request_developer_options)
	developer_options_button.name = "OpenDeveloperTools"


func developer_studio_open() -> bool:
	return is_instance_valid(developer_studio) and developer_studio.visible


func on_graphics_visibility_changed() -> void:
	pilot.set_keyboard_capture(graphics_panel.is_visible_in_tree() or developer_studio_open() or not capture_action.is_empty())
	refresh_flight_controls()


func apply_scene_quality(quality: String) -> void:
	scene_quality = quality
	get_tree().call_group("vtx_world_graphics_quality", "set_graphics_quality", quality)


func on_graphics_appearance_applied(detail: bool, expanded: bool) -> void:
	expanded_cockpit = expanded
	if is_instance_valid(road_cockpit_deck):
		road_cockpit_deck.set_expanded_readouts(expanded)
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
	if startup_load_active():
		startup_screen.set_phase("Building the world")
		# Draw the new phase before the world adds its meshes and textures.
		await get_tree().process_frame
		await get_tree().process_frame
	if _startup_build_cancelled():
		return
	await build_world()
	if _startup_build_cancelled():
		return
	if startup_load_active() and world_ready:
		startup_screen.set_phase("Waiting for verified flight data")


func _startup_build_cancelled() -> bool:
	return closing or (startup_load_active() and startup_screen.failed)


func _build_stations() -> bool:
	if world_data.get("displayed_world_sha256") != "cf2d1224884f4222fb01713d0e73e8cb81709f92f4e4e11555be089bccb2b8bd":
		return true
	if world.stats.get("ovb_dispatch", {}).get("count", 0) != 45:
		push_error("Missing surveyed cargo placements")
		return false
	var depot := Freight01.new()
	depot.name = "F01"
	if not depot.read_model("res://world/freight01", true, false):
		depot.free()
		return false
	world.add_child(depot)
	var course: Dictionary = world_data.vaderland.meridian_alpine
	if not depot.seat(world._terrain, true) or not depot.mount_copies(course.checkpoints):
		depot.restore()
		depot.free()
		return false
	depot.light(road_lighting != &"day")
	_freight = depot
	for side in ["west", "east"]:
		var site := OuterSurvey.preview(world, side)
		if site.is_empty():
			return false
		_bases[side] = site.centre
	world.stats["stations"] = {"f01": depot.triangles, "bases": _bases.keys(), "checkpoints": course.checkpoints.size()}
	return true


func build_world() -> void:
	var light := &"dawn" if bridge.scenario.get("speedway_routes", false) and speedway_dawn else &"dusk"
	road_lighting = light
	world.view_camera = camera
	if startup_load_active():
		world_ready = await world.build_during_startup(world_data, not verify_only, light, _startup_build_cancelled)
		if _startup_build_cancelled():
			return
	else:
		world_ready = world.build(world_data, not verify_only, light)
	if not world_ready:
		on_fault("The native terrain and city could not be built")
		return
	if not _build_stations():
		world_ready = false
		on_fault("Meridian station survey mismatch")
		return
	if is_instance_valid(graphics_panel):
		graphics_panel.set_active_appearance(world.detailed_city, expanded_cockpit)
	if is_instance_valid(cockpit_workspace):
		cockpit_workspace.configure(world_data, bridge.scenario)
		if is_instance_valid(_circuit):
			_circuit.configure_stages(world_data.get("vaderland", {}), world.terrain_height_at)
		for item: Dictionary in world_data.get("vaderland", {}).get("places", []):
			var point: Array = item.get("point", [])
			if point.size() >= 2:
				road_place_picker.add_item(str(item.get("name", "Viewpoint")))
				road_place_picker.set_item_metadata(road_place_picker.item_count - 1, point)
	apply_scene_quality(scene_quality)
	load_speedway_routes()
	if bridge.supports_vehicle_selection() and not verify_only and not benchmark_requested:
		_setup_mission_tours()
	status.text = "Waiting for the first aircraft pose"


func _setup_mission_tours() -> void:
	if is_instance_valid(link) or not is_instance_valid(cockpit_workspace):
		return
	mission_tours = MissionTours.new()
	add_child(mission_tours)
	mission_tours.setup(road_asset_root())
	tour_panel = MissionToursPanel.new()
	var host := cockpit_workspace.mission_content
	host.add_child(tour_panel)
	host.move_child(tour_panel, 1)
	tour_panel.requested.connect(_request_tour)
	link = MissionTourLink.new()
	add_child(link)
	link.setup(bridge)
	tour_panel.cancel_preparation.connect(link.cancel_prepare)


func _tour_locked() -> bool:
	return not _tour_return.is_empty() or (is_instance_valid(link) and (link.pending or not link.family.is_empty()))


func _cockpit_fresh() -> bool:
	return bridge.has_fresh_snapshot() and (_tour_return.is_empty() or (link.has_fresh_snapshot() \
		and link.family == live_vehicle_family and mission_tours.actor_for(link.family) == aircraft))


func _cockpit_held() -> Dictionary:
	return bridge.held_controls() if _tour_return.is_empty() else link.held_controls()


func _cockpit_in_transit(field: String) -> bool:
	return bridge.field_in_transit(field) if _tour_return.is_empty() else link.field_in_transit(field)


func _tour_player_idle(require_fresh := true) -> bool:
	var player: Dictionary = _tour_return.get("view", latest)
	return world_ready and not startup_load_active() and not closing and not verify_only and not benchmark_requested \
		and not replay_active() and not developer_studio_open() and not flight_records.visible \
		and not bridge.requires_recovery and bridge.startup_status != "busy" and (not require_fresh or bridge.has_fresh_snapshot()) \
		and not player.is_empty() and player.get("active") == false and (not player.get("paused", false) or player.get("mode") == "inspection") \
		and flight_command.is_empty() and _placement_family.is_empty() and not cockpit_workspace.map_pick_pending()


func _request_tour(family: String, mode: String) -> void:
	if not is_instance_valid(link) or link.pending or closing:
		return
	if mode == "leave":
		if family != link.family or family.is_empty():
			return
	else:
		if link.family.is_empty() and _tour_player_idle() and link.has_fresh_snapshot():
			link.prepare(family, mode)
			refresh_flight_controls()
			return
		if mode not in ["ride", "control"] or not _tour_player_idle() or not link.has_fresh_snapshot() \
				or mission_tours.actor_for(family) == null or not link.views.get(family, {}).get("can_" + mode, true):
			return
		if _tour_locked() and not (link.family == family and _tour_role == "ride" and mode == "control"):
			return
	link.join(family, mode)
	refresh_flight_controls()


func _reset_tour_input() -> void:
	# A held key or controller deflection must not cross a handover.
	pilot.set_keyboard_capture(true)
	pilot.disarm_pad()
	pilot.reset_demands()
	_select_input_vehicle(live_vehicle_family)
	road_vehicle_controls.reset_axes()
	rebase_after_airbrake = false


func _board_tour(actor: Node3D) -> void:
	_tour_return = {
		"actor": aircraft, "family": live_vehicle_family, "view": latest,
		"camera": camera.global_transform, "mode": camera_mode, "fov": camera.fov,
		"look": cockpit_look, "orbit": Vector3(orbit_azimuth, orbit_elevation, orbit_distance),
		"orbited": orbit_initialised, "quick": road_quick_enabled, "error": flight_command_error,
	}
	aircraft.set_cockpit_cutaway(false)
	aircraft = actor
	live_vehicle_family = link.family
	flight_command_error = ""
	flight_ready = true
	cockpit_look = Vector2.ZERO
	reset_camera_motion()
	set_camera_mode(COCKPIT_CAMERA)
	# Switching seats while already in cockpit mode leaves the mode unchanged.
	aircraft.set_cockpit_cutaway(true)


func _return_to_player() -> void:
	var saved := _tour_return
	if is_instance_valid(aircraft):
		aircraft.set_cockpit_cutaway(false)
	aircraft = saved.actor
	live_vehicle_family = saved.family
	_tour_return = {}
	_tour_role = ""
	_reset_tour_input()
	flight_command_error = saved.error
	road_quick_enabled = saved.quick
	road_quick_button.set_pressed_no_signal(road_quick_enabled)
	cockpit_look = saved.look
	set_camera_mode(saved.mode)
	aircraft.set_cockpit_cutaway(camera_mode == COCKPIT_CAMERA)
	camera.global_transform = saved.camera
	camera.fov = saved.fov
	if camera_mode == FREE_CAMERA:
		road_view.enter(camera)
	orbit_initialised = saved.orbited
	orbit_azimuth = saved.orbit.x
	orbit_elevation = saved.orbit.y
	orbit_distance = saved.orbit.z
	chase_initialised = false
	reset_camera_motion()
	on_measured_view(saved.view)


func _update_tours(delta: float) -> void:
	var fresh := link.has_fresh_snapshot()
	mission_tours.update_fleet(link.views if fresh else {}, delta)
	var available := mission_tours.available_views()
	var actor := mission_tours.actor_for(link.family)
	var idle := _tour_player_idle()
	# A late parked snapshot must not eject a confirmed passenger or pilot.
	# Input still requires both feeds fresh. The tour lease remains authoritative.
	var hold_seat := fresh and not link.family.is_empty() and _tour_player_idle(false)
	link.finish_prepare(mission_tours.actor_for(link.preparing) != null, idle)
	if not _tour_return.is_empty() and (link.family != live_vehicle_family or actor != aircraft or not hold_seat):
		_return_to_player()
	if not link.family.is_empty() and (not hold_seat or actor == null):
		if not link.pending:
			link.join(link.family, "leave")
	elif actor != null and link.mode in ["ride", "control"]:
		if _tour_return.is_empty():
			_board_tour(actor)
		var view: Dictionary = available[link.family]
		var changed := _tour_role != link.mode
		if changed:
			_tour_role = link.mode
			_reset_tour_input()
		if changed or not is_same(view, latest):
			update_confirmed_vehicle_banner(link.family, view)
			on_view(view)
	# The marina tour and the selectable marina helm represent the same hull.
	# Keep the parked hull while selected, the moving one when aboard.
	var marina := mission_tours.actor_for("ricochet")
	var parked: Dictionary = _tour_return.get("view", latest)
	if marina != null and parked.get("boat", {}).get("id") == "ricochet-marina":
		marina.visible = aircraft == marina
		if marina.visible:
			_tour_return.actor.hide()
	tour_panel.select_vehicle(live_vehicle_family if is_instance_valid(road_vehicle_selector) else "all")
	tour_panel.cancel.visible = not link.preparing.is_empty()
	var reason := link.reason
	if not link.preparing.is_empty():
		reason = "Loading %s tour · %d s" % [link.preparing.capitalize(), link.elapsed_seconds()]
	elif link.pending:
		reason = "Waiting for confirmation…"
	elif not idle and parked.get("active", false):
		reason = "End your current run before joining."
	elif not idle:
		reason = "Finish mission setup and return to the cockpit to join."
	elif not fresh:
		reason = "Waiting for live tour vehicles…"
	tour_panel.present(available, link.family, link.mode, idle and fresh and not link.pending,
		not link.pending, reason)


func on_measured_view(view: Dictionary) -> void:
	if startup_load_active() and not world_ready:
		return
	if not _tour_return.is_empty():
		# The bridge continues to own and refresh the parked player's state.
		# Never pass a tour rig to ensure_live_vehicle(), which can free actors.
		_tour_return.view = view
		return
	if is_instance_valid(road_recovery) and bridge.requires_recovery != road_recovery_was_blocked:
		road_recovery_was_blocked = bridge.requires_recovery
		var reason := "Review the retained records before selecting a vehicle." if road_recovery_was_blocked else ""
		road_recovery.set_recovery_blocked(reason)
		if road_recovery_was_blocked:
			lookup_road_recovery()
	var family: String = view.get("vehicle_family", bridge.vehicle_family())
	flight_ready = false
	if family == "unselected":
		if live_vehicle_family != family:
			aircraft.hide()
			live_vehicle_family = family
			_select_input_vehicle(family)
			if camera_override < 0 and camera_mode not in [CITY_CAMERA, FREE_CAMERA]:
				set_camera_mode(CITY_CAMERA)
	elif ensure_live_vehicle(family, view):
		if not replay_active():
			_present_live_vehicle(view, 0.0)
		flight_ready = world_ready and aircraft.pose_ready and aircraft.articulation_ready
	if flight_ready and family in ["phantom", "harpy"]:
		var truth: Dictionary = view.get("rendering_truth", {})
		var config: Variant = bridge.runtime_identity.get("config_sha256") if bridge.inspection_only() else AIRCRAFT_CONFIG
		if truth.get("variant") != bridge.scenario.aircraft or truth.get("config_sha256") != config:
			flight_ready = false
			on_fault("The current native pose differs from the reviewed aircraft")
	if flight_ready and not replay_active() and bridge.can_place_vehicle(family):
		if latest.is_empty() or (not _parked_origin.is_finite() and flight_command.is_empty() and _placement_family.is_empty()):
			_restore_parked_departure(view)
		# A new heading can turn an offset centre of mass around the origin
		# and refit wheel heights. Hold both world anchors until A moves.
		var origin: Vector3 = aircraft.global_position
		var moved := origin.x != _parked_origin.x or origin.z != _parked_origin.z
		if moved or latest.get("vehicle_family") != family or latest.get("start_configuration") != view.get("start_configuration"):
			if moved and _parked_origin.is_finite() and camera_mode in [CITY_CAMERA, FREE_CAMERA]:
				show_road_aircraft()
			_parked_origin = origin
			_parked_aim = aircraft.camera_tracking_point()
	else:
		_parked_origin = Vector3.INF
	update_confirmed_vehicle_banner(family, view)
	on_view(view)


func update_confirmed_vehicle_banner(family: String, view: Dictionary) -> void:
	if not is_instance_valid(road_vehicle_identity) or bridge.inspection_only():
		return
	var caption := "Vehicle unavailable"
	var details := ""
	if family == "unselected":
		caption = "No aircraft selected"
	elif flight_ready and family == live_vehicle_family:
		caption = RoadVehicleSelector.VEHICLES.get(family, caption)
		if family == "ricochet":
			var boat: Dictionary = view.get("boat", {})
			var identity: Array = RICOCHET_BANNER_MODELS.get(boat.get("profile_id"), [])
			var model_name: Variant = boat.get("model_name")
			if not identity.is_empty() and boat.get("model_revision") == identity[0] \
					and model_name is String and model_name.get_slice(" (", 0) == identity[1]:
				caption = identity[1]
				details = model_name
			else:
				caption = "Ricochet profile unavailable"
	road_vehicle_identity.text = caption
	road_vehicle_identity.tooltip_text = details


func ensure_live_vehicle(family: String, view: Dictionary) -> bool:
	if family == live_vehicle_family:
		if family != "ricochet" or aircraft.matches_boat(view.get("boat", {})):
			return true
	var actor: Node3D
	match family:
		"phantom":
			actor = AircraftView.new()
		"r6", "harpie":
			actor = RoadAirVehicle.new()
			if not actor.setup(family, road_asset_root()):
				actor.free()
				aircraft.hide()
				on_fault("The verified %s model could not be loaded" % family)
				return false
		"habilis", "nevaldi-nv001":
			actor = MeridianVehicleView.new()
			if not actor.setup(view):
				actor.free()
				aircraft.hide()
				on_fault("The verified %s model could not be loaded" % family)
				return false
		"ricochet":
			actor = RoadRicochetView.new()
			if not actor.setup(view.get("boat", {}), view.get("boat_model", {})):
				actor.free()
				aircraft.hide()
				on_fault("The current Ricochet model could not be loaded")
				return false
		_:
			return false
	aircraft.hide()
	aircraft.queue_free()
	aircraft = actor
	add_child(aircraft)
	aircraft.set_cockpit_cutaway(camera_mode == COCKPIT_CAMERA)
	if camera_mode == COCKPIT_CAMERA and aircraft is MeridianVehicleView and not replay_active():
		reset_cockpit_look()
		reset_camera_motion()
	live_vehicle_family = family
	_select_input_vehicle(family)
	chase_initialised = false
	orbit_initialised = false
	return true


func road_asset_root() -> String:
	var bundle := OS.get_environment("VTX_NATIVE_BUNDLE_ROOT")
	if bundle.is_empty():
		bundle = OS.get_executable_path().get_base_dir()
	return bundle.path_join("game/public/assets")


func on_view(view: Dictionary) -> void:
	if replay_active() and view.get("active", false):
		flight_records.close()
	var changed_run: bool = latest.get("run_id") != view.get("run_id")
	var changed_authority: bool = latest.get("authority") != view.get("authority")
	var changed_activity: bool = latest.get("active") != view.get("active")
	var changed_family: bool = latest.get("vehicle_family") != view.get("vehicle_family")
	var changed_pilot: bool = latest.get("pilot_epoch") != view.get("pilot_epoch") or latest.get("mode") != view.get("mode")
	if snapshot_usec and Time.get_ticks_usec() - snapshot_usec > BackendBridge.CONTROL_FRESHNESS_MSEC * 1000:
		start_pad_id = -1
		pilot.disarm_pad()
		pilot.resample_owned_axes()
	latest = view
	if changed_run or not latest.get("active", false) or not latest.get("paused", false):
		options_owned_pause_run_id = ""
	if developer_studio_open() and options_needs_pause():
		developer_studio.close_tool()
	if live_vehicle_family == "harpie" and _tour_return.is_empty():
		road_harpie_weather = view.get("harpie", {}).get("weather", road_harpie_weather)
	snapshot_usec = Time.get_ticks_usec()
	var is_active: bool = latest.get("active", false)
	var command: Dictionary = latest.get("rendering_truth", {}).get("command", {})
	if changed_run or changed_family or changed_activity:
		player_motion.reset()
	if changed_run or changed_authority or changed_family or changed_activity or view.get("paused", false):
		_argon_yaw.reset()
	if changed_run or changed_authority or changed_family or changed_activity:
		pilot.reset_demands()
		road_vehicle_controls.reset_axes()
		rebase_after_airbrake = false
		if not (flight_command == "/api/mission" and start_pad_id >= 0 and start_pad_id == pilot.pad_id):
			pilot.disarm_pad()
	if changed_pilot:
		pilot.release_vertical_speed_lever()
		if not changed_run and not changed_activity and flight_command != "/api/mission":
			pilot.disarm_pad()
			pilot.resample_owned_axes()
			road_vehicle_controls.reset_axes()
			_argon_yaw.reset()
	if live_vehicle_family == "phantom" and is_active and view.get("authority") == "manual" and view.get("mode") == "live":
		pilot.observe_vertical_speed(command, view.get("paused", false) or _cockpit_in_transit("vertical_speed_m_s"))
	pilot.set_pitch_feedback(view)
	pilot.set_yaw_feedback(view)
	if live_vehicle_family == "phantom" and FlightActions.manual_flight(view):
		sync_power(command, changed_run or changed_authority)
	elif pilot.pad_armed and (not is_active and flight_command != "/api/mission" \
			or live_vehicle_family == "phantom" and is_active):
		pilot.disarm_pad()
	if view.get("paused", false):
		pilot.disarm_pad()
		pilot.resample_owned_axes()
	refresh_flight_controls()
	open_options_after_pause()


func sync_power(command: Dictionary, changed_run: bool) -> void:
	var pair: Array = command.get("booster_throttle", [])
	if pair.size() != 2 or not command.has("collective"):
		return
	if changed_run or (rebase_after_airbrake and not _cockpit_in_transit("airbrake") and not _cockpit_in_transit("stability_mode")):
		pilot.set_power_targets(float(command.collective), (float(pair[0]) + float(pair[1])) * 0.5)
		rebase_after_airbrake = false
	elif not rebase_after_airbrake:
		var settled := {}
		for field in ["collective", "booster_throttle"]:
			if not _cockpit_in_transit(field):
				settled[field] = command[field]
		pilot.sync_demands(settled)


# The bridge can emit after _process has aimed the camera. Deliver packets
# through the same playback clock with zero elapsed time in that case.
func _present_live_vehicle(view: Dictionary, delta: float) -> void:
	aircraft.update_from_view(view, delta)
	if live_vehicle_family != "phantom":
		if aircraft.pose_ready:
			player_motion.present(aircraft, view, delta)
		else:
			player_motion.reset()


func _process(delta: float) -> void:
	if benchmark_requested:
		return
	if is_instance_valid(vehicle_sounds):
		if not verify_only and not closing and flight_ready and not startup_load_active() \
				and not developer_studio_open() and not replay_active() and not _tour_locked() \
				and flight_command.is_empty() and bridge.has_fresh_snapshot() and bridge.vehicle_family() == live_vehicle_family:
			vehicle_sounds.present(latest, live_vehicle_family)
		else:
			vehicle_sounds.stop()
	if not verify_only and not startup_load_active():
		var focused := interface_viewport().gui_get_focus_owner()
		var editing := focused is LineEdit or focused is TextEdit
		pilot.set_keyboard_capture(editing or not capture_action.is_empty() or developer_studio_open() \
			or (is_instance_valid(graphics_panel) and graphics_panel.is_visible_in_tree()))
		if editing or developer_studio_open():
			road_view.clear_keys()
		# The calibration monitor needs raw samples while Options has paused
		# the session. Gameplay and arming still require can_send_controls().
		pilot.poll(get_window().has_focus() and (not developer_studio_open() \
			or (is_instance_valid(pad_setup) and pad_setup.is_visible_in_tree())))
	if closing:
		return
	_flush_placement()
	if replay_active():
		if is_instance_valid(road_portal_box):
			road_portal_box.hide()
		world.clear_ground_forces()
		world.update_water_surface({})
		_update_replay(delta)
		return
	# Ambient presentation continues through selection, preflight, stale snapshots
	# and Options. Recorded replay still owns its exact clock. No change to physics.
	if world_ready:
		if is_instance_valid(link):
			_update_tours(delta)
		advance_world_clock(delta)
		var world_view: Dictionary = _tour_return.get("view", latest)
		world.set_simulation_time(world_seconds, world_view.get("iris", {}))
		world.update_water_surface(latest.get("harbour", {}))
	if latest.is_empty():
		return
	if _tour_return.is_empty() and live_vehicle_family != "unselected" and latest.get("vehicle_family", live_vehicle_family) == live_vehicle_family:
		_present_live_vehicle(latest, delta)
	if is_instance_valid(speedway_map) and aircraft.pose_ready:
		speedway_map.track_player(aircraft.global_position, aircraft.global_basis.x)
	update_camera(delta)
	if world_ready:
		# Sample the displayed eye after chase and orbit interpolation.
		camera.set_meta(&"vtx_travelling_view", camera_mode in [0, COCKPIT_CAMERA, ORBIT_CAMERA])
		camera.set_meta(&"vtx_camera_mode", camera_mode)
		world.apply_ground_forces(latest, aircraft, delta)
	var flight_viewport := flight_render_viewport()
	if world_ready and (flight_ready or live_vehicle_family == "unselected") \
			and flight_viewport.disable_3d and bridge.has_fresh_snapshot():
		flight_viewport.disable_3d = false
	update_hud()
	if is_instance_valid(cockpit_workspace):
		update_road_hud()
	refresh_flight_controls()
	if startup_load_active():
		return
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


func advance_world_clock(delta: float) -> void:
	world_seconds += maxf(delta, 0.0)


func reset_camera_motion() -> void:
	if nvidia:
		nvidia.api.reset_dlss_history()
	shown_orbit = Vector3(orbit_azimuth, orbit_elevation, orbit_distance)
	shown_look = cockpit_look


func smooth_camera_motion(delta: float) -> void:
	var alpha := 1.0 - exp(-maxf(delta, 0.0) / 0.06)
	shown_orbit.x = lerp_angle(shown_orbit.x, orbit_azimuth, alpha)
	shown_orbit.y = lerpf(shown_orbit.y, orbit_elevation, alpha)
	shown_orbit.z = lerpf(shown_orbit.z, orbit_distance, alpha)
	shown_look = shown_look.lerp(cockpit_look, alpha)


func update_camera(delta: float, replay_actor: Node3D = null) -> void:
	if camera_mode == CITY_CAMERA:
		return
	if camera_mode == FREE_CAMERA:
		if world_ready and _follow_arthur:
			var office: Dictionary = world.arthur_view()
			if not office.is_empty():
				camera.global_position = office.eye
				camera.look_at(office.aim, Vector3.UP)
				road_view.enter(camera)
				return
			_follow_arthur = false
		if world_ready:
			road_view.move(camera, world.terrain_height_at, delta)
		return
	var camera_actor = aircraft if replay_actor == null else replay_actor
	if not camera_actor.pose_ready:
		chase_initialised = false
		return
	smooth_camera_motion(delta)
	var target: Vector3 = camera_actor.global_position
	var parked: bool = replay_actor == null and _tour_return.is_empty() and _parked_origin.is_finite() and not latest.get("active", false)
	if parked:
		target = _parked_origin
	if camera_mode == ORBIT_CAMERA and orbit_initialised:
		update_orbit_camera(target)
		return
	var forward: Vector3 = camera_actor.global_basis.x.slide(Vector3.UP).normalized()
	if forward.length_squared() < 0.1:
		forward = Vector3.RIGHT
	if camera_mode == ORBIT_CAMERA:
		orbit_azimuth = atan2(forward.z, forward.x) + deg_to_rad(-48.0 if bridge.inspection_only() else 155.0)
		orbit_elevation = deg_to_rad(16.0)
		orbit_distance = 4.8 if bridge.inspection_only() else ORBIT_START_DISTANCE
		orbit_initialised = true
		reset_camera_motion()
		update_orbit_camera(target)
		return
	if camera_mode == COCKPIT_CAMERA:
		chase_initialised = false
		# The actor can change while remaining in cockpit mode.
		var seat_fov: float = camera_actor.cockpit_fov() if camera_actor is MeridianVehicleView else 48.0
		if not is_equal_approx(camera.fov, seat_fov):
			camera.fov = seat_fov
		if bridge.inspection_only() or not camera_actor.aim_cockpit(camera, shown_look.x, shown_look.y):
			camera.position = target + forward * (0.28 if bridge.inspection_only() else 2.4) + Vector3.UP * (0.62 if bridge.inspection_only() else 2.1)
			camera.look_at(camera.position + forward * 60.0, Vector3.UP)
		if is_instance_valid(cockpit_workspace):
			cockpit_workspace.show_view_bearing(-camera.global_basis.z)
		return
	if replay_actor == null and live_vehicle_family == "ricochet":
		camera.global_position = camera_actor.to_global(Vector3(-12.0, -8.0, 6.0))
		camera.look_at(camera_actor.camera_tracking_point(), Vector3.UP)
		return
	if replay_actor == null and live_vehicle_family == "harpie":
		_track_harpie_chase(target, delta)
		return

	if not bridge.inspection_only():
		target = camera_actor.camera_tracking_point()
	if parked or (replay_actor == null and parked_phantom()):
		chase_initialised = false
		if parked:
			target = _parked_aim
		camera.global_position = target + PHANTOM_PARKED_CAMERA_OFFSET
		camera.look_at(target, Vector3.UP)
		return
	var run_id: Variant = latest.get("run_id") if replay_actor == null else flight_records.recording.run_id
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


func _track_harpie_chase(target: Vector3, delta: float) -> void:
	# Harpie's torso X axis can point backwards as the rider tips into a
	# dive. The study reports its own flight heading clockwise from north.
	var obs: Dictionary = latest.get("observation", {})
	var angles: Array = obs.get("roll_pitch_heading_deg", [])
	var velocity: Array = obs.get("gnss_velocity_mps", [])
	var speed := Vector3.ZERO
	if velocity.size() == 3:
		speed = Vector3(velocity[0], velocity[2], -velocity[1])
	var horizontal := speed.slide(Vector3.UP)
	var launch := deg_to_rad(float(latest.get("departure_heading_deg", 0.0)))
	var outbound := Vector3(sin(launch), 0.0, -cos(launch))
	var following: bool = chase_initialised and chase_run_id == latest.get("run_id") \
		and chase_anchor.distance_to(target) < 80.0
	var heading := chase_heading if following else launch
	if angles.size() == 3 and absf(angles[1]) < 78.0 and is_finite(angles[2]):
		heading = deg_to_rad(angles[2])
	elif horizontal.length() > 2.0:
		heading = atan2(horizontal.x, -horizontal.z)
	var dive := clampf(atan2(-speed.y, maxf(horizontal.length(), 5.0)), 0.0, 1.3)
	if following:
		var blend := 1.0 - exp(-maxf(delta, 0.0) * 8.0)
		chase_heading = lerp_angle(chase_heading, heading, blend)
		_harpie_dive = lerpf(_harpie_dive, dive, blend)
		chase_anchor = chase_anchor.lerp(target, 1.0 - exp(-maxf(delta, 0.0) * 16.0))
	else:
		chase_heading = heading
		chase_anchor = target
		_harpie_dive = dive
		chase_run_id = latest.get("run_id")
		chase_initialised = true

	var direction := Vector3(sin(chase_heading), 0.0, -cos(chase_heading))
	var elevation := deg_to_rad(19.0) + 0.74 * _harpie_dive
	var eye := chase_anchor + (Vector3.UP * sin(elevation) - direction * cos(elevation)) * 9.5
	var aim := target + Vector3.UP * 0.42
	# A roof or ledge can be much higher than the terrain. Keep the ray
	# from the rider to the chase eye above the surveyed lip during launch.
	var ledge: Dictionary = latest.get("harpie", {}).get("proof", {}).get("launch_surface", {})
	if ledge.has("center") and ledge.has("half"):
		var c: Array = ledge.center
		var h: Array = ledge.half
		var lip := Vector3(c[0], c[2] + h[2], -c[1])
		var edge: float = lip.dot(outbound) + absf(outbound.x) * h[0] + absf(outbound.z) * h[1]
		var beyond := aim.dot(outbound) - edge
		var retreat := edge - eye.dot(outbound)
		var lateral := outbound.cross(Vector3.UP)
		var width: float = absf(lateral.x) * h[0] + absf(lateral.z) * h[1]
		if retreat > 0.0 and beyond > -2.0 and absf((aim - lip).dot(lateral)) <= width:
			var drop := maxf(0.0, lip.y + 0.3 - aim.y)
			var slope := drop / maxf(beyond, 0.1)
			if slope * retreat > 8.0:
				eye += outbound * (retreat - 8.0 / slope)
			eye.y = maxf(eye.y, lip.y + 0.3 + minf(8.0, slope * retreat))
	if world_ready:
		eye.y = maxf(eye.y, world.terrain_height_at(eye) + 0.55)
	camera.global_position = eye
	camera.look_at(aim, Vector3.UP)


func active_road_run() -> bool:
	return latest.get("active", false) and latest.get("start_configuration", bridge.scenario.get("start_configuration")) == "road"


func parked_phantom() -> bool:
	return live_vehicle_family == "phantom" and not latest.get("active", false)


func frame_live_city() -> void:
	camera.global_position = CITY_CAMERA_EYE
	camera.look_at(CITY_CAMERA_AIM, Vector3.UP)
	camera.fov = 62.0


# Follow the already interpolated pose without a second lagging camera filter.
func update_orbit_camera(target: Vector3) -> void:
	var focus := target + Vector3.UP * 0.6
	var horizontal_distance := cos(shown_orbit.y) * shown_orbit.z
	var eye := focus + Vector3(
		cos(shown_orbit.x) * horizontal_distance,
		sin(shown_orbit.y) * shown_orbit.z,
		sin(shown_orbit.x) * horizontal_distance,
	)
	if world_ready:
		eye.y = maxf(eye.y, world.terrain_height_at(eye) + 0.55)
	camera.position = eye
	camera.look_at(focus, Vector3.UP)


func set_camera_mode(mode: int) -> void:
	if mode < 0 or mode >= CAMERA_NAMES.size() or camera_mode == mode:
		return
	finish_orbit_drag()
	camera_mode = mode
	_follow_arthur = false
	if mode == COCKPIT_CAMERA and aircraft is MeridianVehicleView and not replay_active():
		reset_cockpit_look()
	reset_camera_motion()
	camera.fov = 48.0
	if mode == CITY_CAMERA:
		frame_live_city()
	if mode == FREE_CAMERA:
		for key: int in RoadFreeCamera.MOVE_KEYS:
			pilot.suppress_key(key)
		road_view.enter(camera)
	else:
		road_view.clear_keys()
	if is_instance_valid(camera_picker):
		camera_picker.select(mode)
	if is_instance_valid(radio):
		radio.set_camera_mode(mode)
	if not bridge.inspection_only():
		aircraft.set_cockpit_cutaway(mode == COCKPIT_CAMERA)
		camera.near = 0.1 if mode == COCKPIT_CAMERA else 0.15
		camera.far = WORLD_CAMERA_FAR
	chase_initialised = false
	orbit_initialised = false
	update_road_camera_ui()


func update_hud() -> void:
	if not world_ready:
		return
	if is_instance_valid(road_recovery) and (bridge.requires_recovery or bridge.startup_status == "busy"):
		status.text = "Saved flight recovery" if bridge.requires_recovery else "Another native VTX session is open"
		status.modulate = WARNING
		return
	if road_recovery_notice_until > Time.get_ticks_msec():
		status.text = "Previous records retained."
		status.modulate = ACCENT
		return
	if live_vehicle_family == "unselected":
		if not flight_command_error.is_empty():
			status.text = flight_command_error
			status.modulate = WARNING
		else:
			status.text = "Choose a vehicle" if flight_command.is_empty() else "Loading vehicle…"
			status.modulate = ACCENT if bridge.has_fresh_snapshot() else SUBDUED
		return
	if bridge.inspection_only():
		var truth: Dictionary = latest.get("rendering_truth", {})
		if flight_ready:
			status.text = "Harpy inspection only"
			status.modulate = ACCENT
		instruments.text = "Northwest Cirque  ·  %.1f m" % float(latest.get("observation", {}).get("baro_m", 0.0))
		configuration.text = "Supported on the ledge" if truth.get("supported", false) else "Waiting for supported pose"
		return
	instruments.visible = latest.get("active", false) and not is_instance_valid(cockpit_workspace)
	configuration.visible = instruments.visible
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
	var brakes: Array = command.brake if command.get("brake") is Array else []
	var brake_state := "—" if brakes.is_empty() else ("ON" if float(brakes.max()) > 0.01 else "OFF")
	configuration.text = "%s   ·   Pods %s   ·   Wings %s / %s   ·   Brakes %s   ·   Airbrake %s   ·   Mode %s   ·   Camera %s" % [
		gear_text, pod_state, wings.get("left", "—"), wings.get("right", "—"), brake_state, ecu.get("airbrake", "—"),
		command.get("stability_mode", "—"), CAMERA_NAMES[camera_mode]]
	if pilot.pad_id < 0:
		pad_status.text = "Keyboard ready   ·   Controller disconnected"
	elif pilot.pad_armed:
		pad_status.text = "%s   ·   Armed" % pilot.pad_name
	elif pilot.joystick != null:
		pad_status.text = "%s   ·   Set neutral in Controls, centre and use %s to arm" % [pilot.pad_name, pilot.key_name("arm_pad")]
	elif latest.get("active", false):
		pad_status.text = "%s   ·   Centre sticks, release controls, then click left stick to arm" % pilot.pad_name
	else:
		pad_status.text = "%s   ·   Centre sticks and press Menu to start" % pilot.pad_name
	if not flight_ready:
		return
	if not _tour_return.is_empty():
		status.text = "In control" if _tour_role == "control" else "Passenger"
		if _tour_role == "control" and latest.get("awaiting_input", false):
			status.text = "Guided until first input"
		if latest.get("harpie", {}).get("launch_assist", false):
			status.text += " · Launch assist"
		status.modulate = ACCENT
		status.tooltip_text = "Open Mission to leave or change control."
		return
	status.tooltip_text = flight_command_error
	if not flight_command_error.is_empty():
		status.text = flight_command_error
		status.modulate = WARNING
		return
	if not flight_command.is_empty():
		status.text = {"vehicle/place": "Placing vehicle…", "/api/mission": "Starting flight…", "/api/operator": "Updating flight…",
			"/api/retry": "Starting at saved position…", "/api/restart-flight": "Saving and restarting…",
			"/api/stop": "Ending flight…", "/api/restore-flight": "Restoring flight paused…"}.get(flight_command,
			"Restoring flight paused…" if flight_command.ends_with("/restore") else "Waiting for the simulator…")
		status.modulate = SUBDUED
		return
	var space: Dictionary = latest.get("recording_space", {})
	if latest.get("recording_mode") == "position" and latest.get("error"):
		status.text = "Position save failed"
		status.tooltip_text = str(latest.error)
		status.modulate = WARNING
		return
	if latest.get("position_warning") and not latest.get("active", false):
		status.text = "Position unavailable"
		status.tooltip_text = str(latest.position_warning)
		status.modulate = WARNING
		return
	if latest.get("recording_mode") != "position" and not str(space.get("warning", "")).is_empty():
		status.text = ("Save paused" if space.get("blocked", false) else "Storage low")
		status.tooltip_text = space.warning
		status.modulate = WARNING
		return
	if latest.has("run_fault"):
		status.text = "Stopped · %s · End run" % latest.run_fault
		status.tooltip_text = "Last valid frame held. End the run to return to placement."
		status.modulate = WARNING
		return
	var age_ms := (Time.get_ticks_usec() - snapshot_usec) / 1000.0
	if age_ms > 2000.0:
		status.text = "Snapshot delayed  ·  %.0f ms" % age_ms
		status.modulate = WARNING
	elif latest.get("active", false):
		var paused: bool = latest.get("paused", false)
		status.text = "PAUSED" if paused else "LIVE  ·  %.2f s" % float(obs.get("t_s", 0.0))
		if not paused and latest.get("harpie", {}).get("launch_assist", false):
			status.text = "Launch assist"
		if latest.get("authority") == "colin":
			var assignment: String = bridge.pilot_assignment()
			var state := "Paused" if paused else ("Launch assist" if latest.get("harpie", {}).get("launch_assist", false) else "Colin")
			if paused and latest.get("harpie", {}).get("pause_reason") == "control_link_expired":
				state = "Paused · Link expired"
			status.text = state + " · " + assignment
			status.tooltip_text = status.text + ". Take control to fly manually."
		elif not paused and obs.get("weight_on_wheels", false) and lift < 0.01 and pods.size() == 4 and float(pods.min()) >= 80.0:
			status.text += "  ·  Hold %s for VTOL lift" % _shortcut_hint("collective_up", "RT")
		if latest.get("recording_mode") == "engineering":
			status.text += " · REC"
		elif latest.get("recording_mode") == "position":
			status.tooltip_text += " Recording off. Last safe position saved on End, Restart, vehicle change or clean exit."
			if latest.get("position_warning"):
				status.text += " · Check save"
				status.tooltip_text += " " + str(latest.position_warning)
		elif latest.get("recording_mode") == "compact":
			status.tooltip_text = "Lightweight save and replay points · automatic checkpoint every 5 s"
		status.modulate = WARNING if paused else Color("#8df0af")
	elif live_vehicle_family == "nevaldi-nv001":
		var drive_key := _shortcut_hint("collective_up", "RT")
		if help_device != GUIDE_XBOX:
			drive_key = _shortcut_hint("pitch_up", "") + " or " + drive_key
		status.text = "No stand · %s to start, then %s to drive" % [_shortcut_hint("start", "Menu"), drive_key]
		status.tooltip_text = "Apply drive as soon as LIVE appears. If you held %s through startup, release and press again." % drive_key
		status.modulate = WARNING
	else:
		var look := "Detailed" if world.detailed_city else "Original"
		var start_key := _shortcut_hint("start", "Menu")
		status.text = "Ready  ·  %s graphics  ·  %s to start" % [look, start_key]
		status.modulate = ACCENT


func _mission_setup_open() -> bool:
	return not freedom.diagnosing and not freedom.syncing and not _tour_locked() and not startup_load_active() and not replay_active() and not developer_studio_open() and flight_ready and not closing \
		and not bridge.inspection_only() \
		and not bridge.requires_recovery \
		and not latest.get("active", false)


func can_start_flight() -> bool:
	return _mission_setup_open() and bridge.has_fresh_snapshot() and flight_command.is_empty() and _placement_family.is_empty() \
		and not (is_instance_valid(cockpit_workspace) and cockpit_workspace.map_pick_pending())


func can_manage_flight() -> bool:
	return not _tour_locked() and not startup_load_active() and not replay_active() and not developer_studio_open() and flight_ready and not closing \
		and not freedom.diagnosing and not freedom.syncing and flight_command.is_empty() and bridge.can_manage_run()


func can_send_controls() -> bool:
	if developer_studio_open() or replay_active() or closing:
		return false
	if _tour_locked():
		return not _tour_return.is_empty() and _tour_role == "control" and link.mode == "control" and not link.pending \
			and _tour_player_idle() and _cockpit_fresh() and flight_ready and latest.get("active", false) \
			and not latest.get("paused", false) and latest.get("vehicle_family") == link.family and (latest.get("authority") == "manual" \
			or (link.family == "r6" and latest.get("awaiting_input", false)))
	return not startup_load_active() and flight_ready \
		and flight_command.is_empty() and bridge.accepts_controls()


func refresh_flight_controls() -> void:
	if is_instance_valid(_pad_arm):
		_pad_arm.visible = pilot.pad_id >= 0 and not verify_only and not replay_active()
		_pad_arm.text = "Controller armed" if pilot.pad_armed else "Arm controller"
		_pad_arm.disabled = pilot.pad_armed or not pilot.pad_ready or not can_send_controls()
		_pad_arm.tooltip_text = pilot.pad_name + " · Centre sticks and release triggers before arming."
	var active: bool = latest.get("active", false)
	if is_instance_valid(cockpit_workspace):
		if active or (replay_active() and live_vehicle_family == "phantom"):
			_ensure_systems_panel()
		cockpit_workspace.systems_active(active and not replay_active() and live_vehicle_family != "unselected")
		if road_page_buttons.has("Controls"):
			road_page_buttons["Controls"].disabled = not active or replay_active()
	var can_start := can_start_flight()
	var can_manage := can_manage_flight()
	var locked := _tour_locked()
	if is_instance_valid(developer_options_button):
		var blocker := developer_options_blocker()
		var pause_available := can_pause_for_options()
		developer_options_button.disabled = not blocker.is_empty() and not pause_available
		developer_options_button.tooltip_text = "Pause and open Options" if pause_available else blocker
	start_button.disabled = not can_start or verify_only
	if is_instance_valid(cockpit_workspace):
		start_button.visible = not locked and not active and live_vehicle_family not in ["unselected", "harpy"] and not verify_only
	match live_vehicle_family:
		"unselected": start_button.text = "Choose a vehicle to start"
		"r6": start_button.text = "New Argon R6 mission"
		"harpie": start_button.text = "Prepare another launch" if latest.get("stage") == "ended" else "Ground launch"
		"ricochet": start_button.text = "Release mooring" if latest.get("boat", {}).get("dockedAt") != null else "Take helm"
		_: start_button.text = str(bridge.scenario.get("action", "Start flight"))
	if is_instance_valid(road_vehicle_selector):
		start_button.text = "Go"
		start_button.tooltip_text = "Start at the selected location"
		if live_vehicle_family == "nevaldi-nv001":
			start_button.tooltip_text = "No stand. Apply drive (%s) as soon as LIVE appears." % _shortcut_hint("collective_up", "RT")
		if live_vehicle_family == "harpie" and latest.get("stage") == "ended":
			start_button.hide()
	var deck_start: bool = live_vehicle_family == "phantom" and is_instance_valid(cockpit_workspace) and cockpit_workspace.mission_panel.on_cargo_deck()
	if deck_start:
		departure_picker.select(0)
	departure_picker.disabled = not can_start or verify_only or deck_start
	departure_picker.visible = not locked and not active and live_vehicle_family == "phantom" and not benchmark_requested and not verify_only
	pause_button.disabled = not can_manage or verify_only or latest.has("run_fault")
	pause_button.visible = not locked and not verify_only and not bridge.inspection_only() \
		and (active or not is_instance_valid(cockpit_workspace))
	pause_button.text = "Resume" if latest.get("paused", false) else "Pause"
	var external: bool = latest.get("authority") == "colin"
	pilot_button.visible = active and (freedom.allowed("ai") or external) and not locked and not verify_only and not bridge.inspection_only() and not replay_active()
	if bridge.scenario_key == "meridian" and external and latest.get("paused", false) and latest.has("pilot_owner") and not latest.get("pilot_owner"):
		pause_button.text = "Awaiting pilot"
		pause_button.disabled = true
	pilot_button.disabled = not can_manage or not bridge.can_change_pilot()
	pilot_button.text = "Take control" if external else "Hand to Colin"
	pilot_button.tooltip_text = "Transfer the helm immediately. The boat stays underway." if live_vehicle_family == "ricochet" \
		else "Change pilot and pause this flight. Press Resume when ready."
	status.custom_minimum_size.x = 166.0 if external and pilot_button.visible else 0.0
	end_button.visible = active and not verify_only and not locked
	end_button.disabled = not can_manage or verify_only
	end_button.text = "End & place" if not freedom.pending.is_empty() else "End run"
	if latest.get("recording_mode") == "off":
		end_button.tooltip_text = "End and save the fleet without a telemetry log" if live_vehicle_family == "ricochet" else "End without a telemetry log"
	else:
		end_button.tooltip_text = "End and save your last safe position" if latest.get("recording_mode") == "position" else "End the current flight and retain its record"
	position_button.visible = not locked and not verify_only and not replay_active() and is_instance_valid(cockpit_workspace) \
		and live_vehicle_family in ["phantom", "r6"] and latest.get("position_enabled") == true \
		and (latest.get("recording_mode") == "position" if active else latest.get("last_position") is Dictionary)
	position_button.disabled = not (can_manage if active else can_start)
	position_button.text = "Restart" if active else "Retry"
	position_button.tooltip_text = "Save and start a fresh run at the last safe position with the current pilot mode." if active \
		else "Use this aircraft’s last safe position and bearing with the selected pilot and recording options."
	if is_instance_valid(speedway_picker):
		speedway_picker.disabled = not can_start
	if is_instance_valid(flight_records):
		flight_records.refresh_actions()
	var phantom := live_vehicle_family == "phantom"
	sync_phantom_deck()
	if is_instance_valid(road_vehicle_selector):
		var enabled: bool = not locked and not verify_only and not startup_load_active() and not replay_active() \
			and not developer_studio_open() and not closing and flight_command.is_empty() \
			and not bridge.requires_recovery and bridge.startup_status != "busy" and bridge.has_fresh_snapshot()
		road_vehicle_selector.visible = _tour_return.is_empty()
		_prepare_departure.visible = enabled and not active and can_start and not bridge.can_place_vehicle(live_vehicle_family) and (
			live_vehicle_family in ["phantom", "r6"] or (live_vehicle_family == "harpie" and latest.get("stage") == "ended"))
		if _tour_return.is_empty():
			road_vehicle_selector.update_view(live_vehicle_family, latest.get("boat", {}).get("id", ""), active,
				enabled and _placement_family.is_empty() and not cockpit_workspace.map_pick_pending()
				and not (active and live_vehicle_family in BackendBridge.MERIDIAN_VEHICLES))
		if not phantom:
			pitch_hold_readout.hide()
			yaw_trim_readout.hide()
			yaw_trim_button.hide()
		road_harpie_conditions.visible = live_vehicle_family == "harpie" and not locked
		road_weather_picker.disabled = not can_start or verify_only
		road_weather_picker.select(["calm", "headwind", "crosswind-gust"].find(road_harpie_weather))
		if is_instance_valid(road_vehicle_panel):
			road_vehicle_panel.yaw_available = bridge.scenario_key == "meridian" and _tour_return.is_empty()
			road_vehicle_panel.update_view(live_vehicle_family if active else "unselected", latest, _cockpit_held(), can_send_controls() and not verify_only)


func begin_flight_command(path: String) -> void:
	if path != "vehicle/place":
		_placement_family = ""
	flight_command = path
	flight_command_error = ""
	refresh_flight_controls()


func on_session_command_finished(path: String, error: String) -> void:
	if path != flight_command:
		return
	flight_command = ""
	var placing_pick: bool = is_instance_valid(road_vehicle_selector) and road_vehicle_selector.pending.get("place_after_select", false) == true
	if placing_pick and path == "vehicle/select" and error.is_empty():
		error = road_vehicle_selector.page.place_selected(road_vehicle_selector.pending, bridge)
		if error.is_empty():
			begin_flight_command("vehicle/place")
			return
	if placing_pick and path == "vehicle/place" and not error.is_empty():
		error = "Vehicle selected. Placement unconfirmed. " + error
	flight_command_error = error
	if is_instance_valid(cockpit_workspace) and _placement_family.is_empty():
		cockpit_workspace.mission_panel.show_placement_error(error if path == "vehicle/place" else "")
	if path in ["vehicle/place", "vehicle/select", "/api/mission"] and error.is_empty() and _placement_family.is_empty():
		_restore_parked_departure(latest)
	if path == "vehicle/place" and not error.is_empty() and _placement_family.is_empty():
		if bridge.has_fresh_snapshot():
			_restore_parked_departure(latest)
		else:
			# Resynchronise the draft on the next verified pose.
			_parked_origin = Vector3.INF
	if path in ["/api/mission", "/api/retry", "/api/restart-flight"]:
		if error.is_empty() and is_instance_valid(cockpit_workspace):
			cockpit_workspace.mission_panel.record_engineering.button_pressed = false
		if not (error.is_empty() and start_pad_id >= 0 and start_pad_id == pilot.pad_id \
				and get_window().has_focus() and bridge.accepts_controls() and pilot.arm_pad()):
			pilot.disarm_pad()
		start_pad_id = -1
	if not error.is_empty():
		on_fault(error)
	refresh_flight_controls()
	if path == "/api/operator":
		if not error.is_empty():
			options_pause_run_id = ""
		open_options_after_pause()
	if is_instance_valid(road_recovery) and path in ["/api/native/checkpoint-start-fresh", "/api/native/fork-checkpoint", "/api/native/resume-checkpoint"]:
		road_recovery.finish_action(error)
		if error.is_empty():
			road_recovery_offer.clear()
			if path == "/api/native/checkpoint-start-fresh":
				road_recovery_notice_until = Time.get_ticks_msec() + 6500
	if (path == "vehicle/select" or (placing_pick and path == "vehicle/place")) and is_instance_valid(road_vehicle_selector):
		if not placing_pick and error.is_empty() and not road_vehicle_selector.pending.is_empty() and bridge.can_place_vehicle(live_vehicle_family):
			road_vehicle_selector.page.confirm_preset(road_vehicle_selector.pending, cockpit_workspace.mission_panel, live_vehicle_family)
			if live_vehicle_family == "phantom" and latest.get("start_configuration") in ["road", "vtol"]:
				departure_picker.select(1 if latest.start_configuration == "road" else 0)
		road_vehicle_selector.finish(error)
		if error.is_empty() and (parked_phantom() or camera_mode == CITY_CAMERA):
			show_road_aircraft()
	if _exit_after_save:
		_exit_after_save = false
		if error.is_empty():
			request_close.call_deferred()
		else:
			_warn_before_exit(error)


func _restart_or_retry_position() -> void:
	if verify_only or not is_instance_valid(cockpit_workspace) or not position_button.visible:
		return
	if latest.get("active", false):
		if can_manage_flight() and bridge.restart_position():
			begin_flight_command("/api/restart-flight")
	elif can_start_flight():
		var route: Dictionary = cockpit_workspace.mission_route()
		route.merge(cockpit_workspace.mission_options(), true)
		if bridge.retry_position(route):
			begin_flight_command("/api/retry")


func start_flight(from_pad := false) -> void:
	if is_instance_valid(road_recovery) and bridge.requires_recovery and road_recovery.has_offer():
		road_recovery.open_offer()
		return
	if not can_start_flight():
		return
	var departure_configuration: String = departure_picker.get_selected_metadata()
	var route := speedway_route.duplicate()
	if is_instance_valid(cockpit_workspace):
		if live_vehicle_family == "phantom" and cockpit_workspace.mission_panel.on_cargo_deck():
			departure_configuration = "vtol"
		route.merge(cockpit_workspace.mission_route(), true)
		route.merge(cockpit_workspace.mission_options(), true)
	if live_vehicle_family == "harpie":
		route.weather = road_harpie_weather
	if bridge.scenario_key == "meridian":
		freedom.decorate(route)
		freedom.adjusting = false
	if not bridge.start_flight(route, departure_configuration):
		return
	start_pad_id = pilot.pad_id if from_pad and pilot.arm_pad() else -1
	begin_flight_command("/api/mission")


func change_pilot() -> void:
	if not can_manage_flight() or verify_only or latest.get("run_id") != bridge.last_view.get("run_id") \
			or latest.get("authority") != bridge.last_view.get("authority"):
		return
	var requested := "manual" if latest.authority == "colin" else "colin"
	if bridge.change_pilot(requested):
		pilot.disarm_pad()
		road_vehicle_controls.reset_axes()
		begin_flight_command("/api/operator")


func toggle_pause() -> void:
	if not latest.has("run_fault") and can_manage_flight() and bridge.pause(not latest.get("paused", false)):
		begin_flight_command("/api/operator")


func end_flight() -> void:
	if can_manage_flight() and bridge.end_flight():
		begin_flight_command("/api/stop")


func update_controls(delta: float) -> void:
	if not can_send_controls():
		return
	_update_axes(delta)
	var held_action := pilot.drain_hold_action(delta)
	if not held_action.is_empty():
		handle_action(held_action)


func _update_axes(delta: float) -> void:
	if live_vehicle_family != "phantom":
		var heading: Variant = latest.get("observation", {}).get("cabin_heading_body_deg") if camera_mode == COCKPIT_CAMERA else null
		if live_vehicle_family == "r6" and is_instance_valid(road_vehicle_panel) and road_vehicle_panel.direct_fans_enabled():
			submit_flight_controls(road_vehicle_controls.direct_fan_step(pilot.road_axes(true), _cockpit_held(),
				delta, road_vehicle_panel.selected_fan()))
			return
		if live_vehicle_family == "r6" and _tour_return.is_empty() and is_instance_valid(road_vehicle_panel) and road_vehicle_panel.yaw_enabled():
			submit_flight_controls(_argon_yaw.mix(latest.get("observation", {}), pilot.road_axes(), _cockpit_held(), delta, heading))
			return
		submit_flight_controls(road_vehicle_controls.step(live_vehicle_family, pilot.road_axes(),
			_cockpit_held(), delta, heading, road_vehicle_limits()))
		return
	var command: Dictionary = latest.get("rendering_truth", {}).get("command", {})
	var speed_mode: bool = command.get("stability_mode") == "attitude_vs"
	var lift_locked: bool = rebase_after_airbrake or _cockpit_in_transit("stability_mode") or _cockpit_in_transit("airbrake")
	var patch := pilot.get_axis_patch(delta, FlightActions.wheel_drive_allowed(latest), FlightActions.runway_pitch_allowed(latest),
		speed_mode, lift_locked)
	if rebase_after_airbrake:
		patch.erase("collective")
		patch.erase("booster_throttle")
	submit_flight_controls(patch)


func submit_flight_controls(patch: Dictionary) -> void:
	if not patch.is_empty() and can_send_controls():
		if not _tour_return.is_empty():
			link.submit(patch)
		else:
			bridge.send_controls(patch)


func road_vehicle_limits() -> Dictionary:
	if live_vehicle_family == "habilis":
		return latest.get("meridian_vehicle", {})
	return latest.get("boat", {}).get("surface_limits", {})


func _change_fan_input() -> void:
	if live_vehicle_family != "r6":
		return
	# Release only the controls previously owned by the direct layout.
	if can_send_controls():
		submit_flight_controls(road_vehicle_controls.direct_fan_step({}, _cockpit_held(), 0.0, -1))
	road_vehicle_controls.reset_axes()
	pilot.resample_owned_axes()
	pilot.disarm_pad()
	_argon_yaw.reset()


func edit_road_vehicle_target(field: String, value: Variant, index: Array, individual := false) -> void:
	if live_vehicle_family == "r6" and field == "tilt_deg" and not index.is_empty() and index[0] >= 0:
		if is_instance_valid(road_vehicle_panel):
			road_vehicle_panel.release_yaw()
	var keep_other_axis: bool = individual or (is_instance_valid(road_vehicle_panel) and road_vehicle_panel.direct_fans_enabled())
	submit_flight_controls(RoadVehicleControls.edit_patch(live_vehicle_family, field, value,
		_cockpit_held(), road_vehicle_limits(), index, keep_other_axis))


func edit_phantom_target(patch: Dictionary) -> void:
	if live_vehicle_family != "phantom" or not can_send_controls():
		return
	if patch.has("vertical_speed_m_s") or patch.has("stability_mode") or patch.has("collective"):
		pilot.release_vertical_speed_lever(true)
	if patch.get("airbrake") == "on":
		pilot.clear_manual_pitch()
	if patch.has("airbrake") or patch.has("stability_mode"):
		rebase_after_airbrake = true
	if patch.has("pitch"):
		pilot.set_manual_pitch(float(patch.pitch))
	if patch.has("yaw"):
		pilot.clear_yaw_trim()
	if patch.has("collective") or patch.has("booster_throttle"):
		pilot.sync_demands(patch)
	submit_flight_controls(patch)
	# Both panels must see pending edits before a second input in this frame,
	# especially when opposite sides share an array command.
	sync_phantom_deck()


func _input(event: InputEvent) -> void:
	if closing or benchmark_requested or verify_only or startup_load_active() or not get_window().has_focus():
		return
	if _changing_vehicle():
		if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_ESCAPE:
			road_vehicle_selector.page.close()
			get_viewport().set_input_as_handled()
			return
		# Right-click belongs to the page map. Live hardware and pilot
		# authority remain unchanged while browsing during a run.
		if event is InputEventMouse or not latest.get("active", false):
			return
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] \
			and freedom.adjusting and not latest.get("active",false) and is_instance_valid(cockpit_workspace) and interface_viewport().gui_get_hovered_control() == null:
		var heading := cockpit_workspace.mission_panel.departure_heading()
		var step := 0.1 if event.shift_pressed else 5.0
		heading.value = fposmod(heading.value + (step if event.button_index == MOUSE_BUTTON_WHEEL_UP else -step),360.0)
		get_viewport().set_input_as_handled()
		return
	if unwanted_pointer_input(event):
		get_viewport().set_input_as_handled()
		return
	if orbit_dragging:
		if event is InputEventMouseMotion:
			orbit_azimuth = wrapf(orbit_azimuth - event.screen_relative.x * 0.006, -PI, PI)
			orbit_elevation = clampf(orbit_elevation + event.screen_relative.y * 0.006, -ORBIT_PITCH_LIMIT, ORBIT_PITCH_LIMIT)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			finish_orbit_drag()
			get_viewport().set_input_as_handled()
			return
	if event is InputEventKey and not capture_action.is_empty():
		get_viewport().set_input_as_handled()
		capture_key_event(event)
		return
	if developer_studio_open():
		if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_ESCAPE:
			return_from_options()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and is_instance_valid(graphics_panel) and graphics_panel.is_visible_in_tree():
		if event.pressed and event.physical_keycode == KEY_ESCAPE:
			graphics_panel.hide()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_ESCAPE:
		if help_panel.visible:
			toggle_help()
		else:
			request_developer_options()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		var focused := interface_viewport().gui_get_focus_owner()
		if focused is LineEdit or focused is TextEdit:
			return
		if camera_mode == FREE_CAMERA and road_view.record_key(event):
			_follow_arthur = false
			pilot.suppress_key(event.physical_keycode)
			get_viewport().set_input_as_handled()
			return
	if event is InputEventKey and is_instance_valid(radio) and radio.visible:
		if pilot.action_bound_to(event.physical_keycode).is_empty() and radio.handle_shortcut(event):
			get_viewport().set_input_as_handled()
			return
	if event is InputEventKey and live_vehicle_family == "phantom" \
			and pilot.action_bound_to(event.physical_keycode) in ["wheel_drive", "runway_rotate"]:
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


func _scene_departure_pointer(event: InputEventMouse, hovered: Control) -> void:
	var bounds := live_view_pointer_bounds()
	var allowed: bool = hovered == null and bounds.has_point(event.position) and world_ready \
		and is_instance_valid(cockpit_workspace) and world_data.get("id") == "vaderland-33-meridian" \
		and camera_mode != COCKPIT_CAMERA and not orbit_dragging and not _changing_vehicle() \
		and not cockpit_workspace.map_pick_pending() and (_can_edit_placement() or _can_plan_next()) \
		and freedom.placement() == "free" and freedom.allowed("pointer")
	if not scene_placement.click(event, allowed, live_vehicle_family):
		return
	var pixel := event.position
	if camera.get_viewport() == cockpit_workspace.scene_viewport:
		pixel = (pixel-bounds.position)/bounds.size * Vector2(cockpit_workspace.scene_viewport.size)
	var xy := scene_placement.hit_3d(world,world_data,camera.project_ray_origin(pixel),
		camera.project_ray_normal(pixel),camera.far)
	var panel := cockpit_workspace.mission_panel
	if not xy.is_finite():
		panel.show_placement_error("Choose a visible point inside the Playground.")
		return
	panel.show_placement_error("")
	freedom.picked_z = xy.z
	freedom.adjusting = true
	freedom.picked_at = Vector2(xy.x,xy.y)
	panel.place_on_scene(freedom.picked_at)


func unwanted_pointer_input(event: InputEvent) -> bool:
	# Map gestures stay in the map. Only uncovered world pixels can place a parked vehicle.
	if (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT) \
			or (event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT):
		var target := interface_viewport().gui_get_hovered_control()
		if is_instance_valid(cockpit_workspace) and not developer_studio_open() \
				and not replay_active() and cockpit_workspace.accepts_departure_pointer(target):
			scene_placement.cancel()
			return false
		_scene_departure_pointer(event, target)
		return true
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			var hovered := interface_viewport().gui_get_hovered_control()
			text_pointer_down = event.pressed and (hovered is LineEdit or hovered is TextEdit)
			return text_pointer_down and event.double_click
	if event is InputEventMouseMotion:
		return text_pointer_down and bool(event.button_mask & MOUSE_BUTTON_MASK_LEFT)
	return false


func live_view_pointer_bounds() -> Rect2:
	if not is_instance_valid(cockpit_workspace):
		return get_viewport().get_visible_rect()
	return (cockpit_workspace.viewport_tools.get_parent() as Control).get_global_rect()


func _unhandled_input(event: InputEvent) -> void:
	if _changing_vehicle():
		return
	if closing or benchmark_requested or verify_only or startup_load_active() or developer_studio_open():
		return
	var pointer_bounds := live_view_pointer_bounds()
	if event is InputEventMouse and not pointer_bounds.has_point(event.position):
		return
	if camera_mode == FREE_CAMERA and world_ready:
		if road_view.pointer(camera, world.terrain_height_at, event, pointer_bounds):
			_follow_arthur = false
			get_viewport().set_input_as_handled()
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
	if event is InputEventMouseButton and event.pressed:
		var wheel_scale := pow(0.82, event.factor if event.factor > 0.0 else 1.0)
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				orbit_dragging = true
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_WHEEL_UP:
				orbit_distance = maxf(2.4 if bridge.inspection_only() else ORBIT_MIN_DISTANCE, orbit_distance * wheel_scale)
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_WHEEL_DOWN:
				orbit_distance = minf(12.0 if bridge.inspection_only() else ORBIT_MAX_DISTANCE, orbit_distance / wheel_scale)
				get_viewport().set_input_as_handled()


func finish_orbit_drag() -> void:
	if orbit_dragging:
		orbit_dragging = false
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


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
			toggle_cockpit_view()
		"orbit_camera":
			recenter_road_workspace()
		"help":
			toggle_help()
		"close":
			request_close()
		_:
			if not can_send_controls():
				return
			if live_vehicle_family != "phantom":
				submit_flight_controls(RoadVehicleControls.action_patch(live_vehicle_family, action,
					_cockpit_held(), latest.get("observation", {})))
				return
			var patch := FlightActions.configuration_patch(action, latest)
			if patch.is_empty():
				return
			# Read the authoritative toggle state again after the previous press is applied.
			for field in ["leg_extension_m", "brake", "airbrake"]:
				if patch.has(field) and _cockpit_in_transit(field):
					return
			edit_phantom_target(patch)


func on_pad_connection(device: int, connected: bool) -> void:
	pilot.notify_disconnect(device, connected)
	if not connected and device == start_pad_id:
		start_pad_id = -1


func on_focus_lost() -> void:
	scene_placement.cancel()
	finish_orbit_drag()
	if is_instance_valid(cockpit_workspace):
		cockpit_workspace.cancel_departure_pointer()
	road_view.clear_keys()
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
	var rendered := flight_render_viewport()
	var output := {
		"passed": passed,
		"detail": detail,
		"startup_s": (Time.get_ticks_usec() - launched_usec) / 1000000.0,
		"startup_graphics": startup_receipt,
		"mode": "headless_control_smoke" if control_smoke else "native_readiness",
		"driver": driver,
		"display": DisplayServer.get_name(),
		"viewport": [int(viewport_size.x), int(viewport_size.y)],
		"camera": {"view": CAMERA_NAMES[camera_mode], "coordinates": "godot-y-up", "eye_m": [eye.x, eye.y, eye.z],
			"rotation_wxyz": [orientation.w, orientation.x, orientation.y, orientation.z], "vertical_fov_deg": camera.fov},
		"graphics": {"preset": scene_quality, "scale": rendered.scaling_3d_scale, "msaa": rendered.msaa_3d,
			"anisotropy": rendered.anisotropic_filtering_level, "frame_cap": Engine.max_fps},
		"lighting": world.get_lighting_state(),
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
	if _exit_after_save:
		_exit_after_save = false
		_warn_before_exit(message)
	if startup_load_active():
		startup_screen.show_failure(message)
	if verify_only:
		write_receipt(false, message)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		request_close()


func request_close(exit_code: int = 0) -> void:
	if closing or _exit_after_save:
		return
	if exit_code == 0 and not verify_only and not benchmark_requested and latest.get("recording_mode") == "position" and not _tour_locked():
		if not flight_command.is_empty():
			_exit_after_save = true
		elif bridge.end_flight():
			_exit_after_save = true
			begin_flight_command("/api/stop")
		else:
			_warn_before_exit("Could not confirm the current flight.")
		return
	_finish_close(exit_code)


func _warn_before_exit(message: String) -> void:
	if not is_instance_valid(_save_failure_dialog):
		_save_failure_dialog = ConfirmationDialog.new()
		_save_failure_dialog.title = "Position save unconfirmed"
		_save_failure_dialog.ok_button_text = "Exit anyway"
		_save_failure_dialog.cancel_button_text = "Stay"
		_save_failure_dialog.confirmed.connect(_finish_close.bind(0))
		add_child(_save_failure_dialog)
	_save_failure_dialog.dialog_text = message + "\nStay to retry End, or exit and risk losing your latest position."
	_save_failure_dialog.popup_centered()


func _finish_close(exit_code: int) -> void:
	closing = true
	if is_instance_valid(vehicle_sounds):
		vehicle_sounds.stop()
	if not benchmark_requested:
		bridge.quit()
	await get_tree().process_frame
	get_tree().quit(exit_code)
