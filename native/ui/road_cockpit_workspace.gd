extends Control
## Side panels leave the center available to the same live flight camera.

const NavigationMap = preload("road_navigation_map.gd")
const FlightInstrument = preload("road_flight_instrument.gd")
const MissionPanel = preload("road_mission_panel.gd")
const CockpitLayout = preload("road_cockpit_layout.gd")
const StudioProfile = preload("res://tools/studio_profile.gd")
const InstrumentStyle = preload("road_instrument_style.gd")
const MIN_SIDE := 220.0
const GRIP_WIDTH := 7.0
const PANEL_DARK := Color("#151b1b")
const PANEL_BORDER := Color("#293131")
const HEADING := Color("#d4f66a")
const INK := Color("#eef2ed")
const DIM := Color("#a2aea9")

class ViewCompass extends Control:
	# Bearing, tick spacing, and cardinal labels from public/phantom-primary-flight.js.
	const CARDINALS := {0: "N", 90: "E", 180: "S", 270: "W"}
	var bearing := -1.0
	var _figures := SystemFont.new()

	func _init() -> void:
		_figures.font_names = PackedStringArray(["Consolas", "DejaVu Sans Mono", "monospace"])

	func present(look: Vector3) -> void:
		var direction := Vector2(look.x, -look.z)
		visible = direction.length_squared() > 0.00000001
		if not visible:
			return
		var angle := snappedf(fposmod(rad_to_deg(atan2(direction.x, direction.y)), 360.0), 0.5)
		if angle != bearing:
			bearing = angle
			queue_redraw()

	func _draw() -> void:
		if bearing < 0.0:
			return
		draw_rect(Rect2(Vector2.ZERO, size), Color("#0a182268"))
		var base := floori(bearing / 10.0) * 10
		for offset: int in range(-3, 5):
			var mark := base + offset * 10
			var position := 0.5 + (mark - bearing) * 0.0125
			if position < 0.05 or position > 0.95:
				continue
			var course := posmod(mark, 360)
			var label: String = CARDINALS.get(course, "%03d" % course)
			var x := size.x * position
			draw_string(_figures, Vector2(x - 15.0, 11.0), label, HORIZONTAL_ALIGNMENT_CENTER, 30, 11, INK)
			draw_line(Vector2(x, 13.0), Vector2(x, 15.0), DIM)
		draw_string(_figures, Vector2(0.0, 25.0), "VIEW %03d°" % (roundi(bearing) % 360), HORIZONTAL_ALIGNMENT_CENTER, int(size.x), 11, INK)

var mission_content := VBoxContainer.new()
var systems_content := VBoxContainer.new()
var airport_content := VBoxContainer.new()
var dashboard_content := VBoxContainer.new()
var experiments_content := VBoxContainer.new()
var vehicle_card := VBoxContainer.new()
var mission_panel := MissionPanel.new()
var look_controls := HBoxContainer.new()
var viewport_tools := HFlowContainer.new()
var quick_controls := VBoxContainer.new()
var footer_readings := Label.new()
var scene_viewport := SubViewport.new()
var _floating_panels := CockpitLayout.new()
var _cockpit_profile: StudioProfile
var is_arranging_cockpit: bool:
	get:
		return is_instance_valid(_cockpit_profile) and _cockpit_profile.is_arranging()
var _scene_surface := TextureRect.new()
var _instrument := FlightInstrument.new()
var _view_compass := ViewCompass.new()
var _left_width := 238.0
var _right_width := 238.0
var _left_open := true
var _right_open := true
var _left_mode := "Mission"
var _right_mode := "Controls"
var _preferred_left := true
var _left_dock: PanelContainer
var _right_dock: PanelContainer
var _left_grip: ColorRect
var _right_grip: ColorRect
var _center := Control.new()
var _nav := NavigationMap.new()
var _mission_label: Label
var _live_state: Label
var _left_title: Label
var _right_title: Label
var _pages: Dictionary[String, ScrollContainer] = {}
var _reading_values: Dictionary[String, Label] = {}
var _next_readout_ms := 0
var _map_pick := ""
var _map_run: Variant = null
var _set_a: Button
var _set_b: Button
var _runway_start_button: Button
var _runway_start := Vector2.ZERO
var _map_content := VBoxContainer.new()
var _map_popup := PopupPanel.new()
var _map_popup_content := VBoxContainer.new()
var _map_dock_index := 0


func _ready() -> void:
	theme = InstrumentStyle.workspace_theme()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.add_theme_constant_override("separation", 0)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	_left_dock = _make_dock("Mission", mission_content)
	_left_grip = _make_handle(true)
	_center.name = "LiveViewSpace"
	_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_right_grip = _make_handle(false)
	_right_dock = _make_dock("Aircraft systems", systems_content)
	for panel in [_left_dock, _left_grip, _center, _right_grip, _right_dock]:
		row.add_child(panel)
	_add_scene_surface()
	_left_title = _left_dock.get_node("DockBody/Title") as Label
	_right_title = _right_dock.get_node("DockBody/Title") as Label
	_add_page(_left_dock, "Flight test dashboard", dashboard_content)
	_add_page(_right_dock, "Airport views", airport_content)
	_add_page(_right_dock, "Physics experiments", experiments_content)
	mission_content.add_child(vehicle_card)
	mission_content.add_child(_text("Mission map", 15, HEADING))
	_runway_start_button = _map_button(mission_content, "Set A: runway west start", func() -> void: mission_panel.set_map_point(true, _runway_start))
	_runway_start_button.disabled = true
	mission_content.add_child(_map_content)
	_map_content.add_child(_nav)
	var map_tools := HBoxContainer.new()
	_map_content.add_child(map_tools)
	_set_a = _make_map_pick(map_tools, "A")
	_set_b = _make_map_pick(map_tools, "B")
	var region := _map_button(map_tools, "Airport", _nav.toggle_region)
	_nav.region_changed.connect(func(regional: bool) -> void: region.text = "Airport" if regional else "World")
	_map_button(map_tools, "Expand", _expand_map).tooltip_text = "Expand map"
	var map_zoom := HBoxContainer.new()
	_map_content.add_child(map_zoom)
	var zoom_in := _map_button(map_zoom, "+", func() -> void: _nav.zoom_at(1.0 / 1.4, _nav.size * 0.5))
	var zoom_out := _map_button(map_zoom, "−", func() -> void: _nav.zoom_at(1.4, _nav.size * 0.5))
	zoom_in.tooltip_text = "Zoom map in"
	zoom_out.tooltip_text = "Zoom map out"
	for control: Control in map_zoom.get_children():
		control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_nav.mission_point_selected.connect(func(point: Vector2) -> void:
		mission_panel.set_map_point(_map_pick == "A", point))
	mission_panel.locations_changed.connect(_nav.show_mission_points)
	add_child(_map_popup)
	_map_popup.add_child(_map_popup_content)
	_map_popup_content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_map_button(_map_popup_content, "Close map", _map_popup.hide)
	_map_popup.popup_hide.connect(func() -> void:
		_map_content.reparent(mission_content)
		mission_content.move_child(_map_content, _map_dock_index)
		_map_content.size_flags_vertical = Control.SIZE_FILL
		_nav.size_flags_vertical = Control.SIZE_FILL)
	_mission_label = _text("Waiting for the reviewed world", 14, DIM)
	_mission_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mission_content.add_child(_mission_label)
	mission_content.add_child(mission_panel)
	var readings := GridContainer.new()
	readings.columns = 2
	readings.add_theme_constant_override("h_separation", 8)
	readings.add_theme_constant_override("v_separation", 7)
	systems_content.add_child(readings)
	for name: String in ["Heading", "Ground speed", "Altitude", "Vertical speed", "Clearance", "Pitch", "Roll", "Fuel"]:
		readings.add_child(_text(name, 13, DIM))
		var value := _text("—", 14, INK)
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		readings.add_child(value)
		_reading_values[name] = value
	_create_center_hud()
	resized.connect(_reflow)
	_reflow.call_deferred()


func set_mission_open(open: bool) -> void:
	show_page("Mission", open)


func set_systems_open(open: bool) -> void:
	show_page("Controls", open)


func show_page(page: String, opened: bool) -> void:
	if page == "Mission" or page == "Flight test dashboard":
		_left_open = opened
		_left_mode = page
		_preferred_left = true
	else:
		_right_open = opened
		_right_mode = page
		_preferred_left = false
	_sync_pages()
	_reflow()


func page_is_open(page: String) -> bool:
	return (_left_open and _left_mode == page) or (_right_open and _right_mode == page)


func close_side_docks() -> void:
	_left_open = false
	_right_open = false
	_sync_pages()
	_reflow()


func set_instrument_opacity(amount: float) -> void:
	_instrument.modulate.a = amount


func show_flight_instrument(show_readings: bool, cockpit: bool) -> void:
	_instrument.visible = show_readings
	look_controls.visible = cockpit
	if not cockpit:
		_view_compass.hide()


func show_view_bearing(direction: Vector3) -> void:
	_view_compass.present(direction)


func bind_cockpit_profile(profile: StudioProfile) -> void:
	_cockpit_profile = profile
	_floating_panels.bind_profile(profile)


func set_cockpit_arrangement_clearance(bottom: float) -> void:
	_floating_panels.set_arrangement_clearance(maxf(0.0, bottom - _floating_panels.get_global_rect().position.y))


func mount_cockpit_panel(id: StringName, content: Control) -> void:
	_floating_panels.mount_panel(id, content)


func begin_cockpit_layout() -> bool:
	return is_instance_valid(_cockpit_profile) and _cockpit_profile.begin_arrange()


func set_cockpit_layout(profile_name: String = "") -> Error:
	if not is_instance_valid(_cockpit_profile):
		return ERR_UNAVAILABLE
	return _cockpit_profile.set_arrangement(profile_name)


func cancel_cockpit_layout() -> void:
	if is_instance_valid(_cockpit_profile):
		_cockpit_profile.cancel_arrangement()


func mount_camera(camera: Camera3D) -> void:
	scene_viewport.world_3d = get_viewport().find_world_3d()
	camera.reparent(scene_viewport)
	camera.make_current()


func configure(world: Dictionary, scenario: Dictionary = {}) -> void:
	_nav.configure(world)
	var runway: Dictionary = world.get("runway", {})
	_runway_start = Vector2(float(runway.get("x0", -3900.0)) + 15.0, float(runway.get("yc", 0.0)))
	_mission_label.text = str(world.get("label", "Vaderland"))
	mission_panel.configure(world, scenario)


func mission_route() -> Dictionary:
	return mission_panel.route()


func mission_options() -> Dictionary:
	return mission_panel.mission_options()


func set_mission_editable(enabled: bool) -> void:
	mission_panel.set_editable(enabled)
	_set_a.disabled = not enabled
	_set_b.disabled = not enabled
	_runway_start_button.disabled = not enabled
	if not enabled:
		_set_map_pick("")


func update_recorded_view(frame: Dictionary, verified_terrain: bool) -> void:
	if not visible:
		return
	var observation: Variant = frame.get("observation", {})
	var recorded: Dictionary = observation if observation is Dictionary else {}
	_map_run = null
	_nav.set_chart_available(verified_terrain)
	_nav.show_observation(recorded if verified_terrain else {}, false)
	_read_telemetry(recorded)
	_instrument.present(recorded)
	_live_state.text = "Flight replay"
	_mission_label.text = "Flight replay" if verified_terrain else "Flight replay · Recorded world unavailable"
	set_mission_editable(false)


func update_view(view: Dictionary, fresh: bool) -> void:
	if not visible:
		return
	var now := Time.get_ticks_msec()
	if now < _next_readout_ms:
		return
	_next_readout_ms = now + 150
	var environment: Dictionary = view.get("environment", {})
	var label_text := str(environment.get("label", "Vaderland"))
	var unselected: bool = view.get("vehicle_family") == "unselected"
	if fresh:
		if unselected:
			label_text += "\nChoose a vehicle to start"
		elif view.get("active", false):
			label_text += "\n" + ("Paused" if view.get("paused", false) else "Live sortie")
		elif view.get("mode") == "preview":
			label_text += "\nInspection"
		else:
			label_text += "\nReady for departure"
	else:
		label_text += "\nWaiting for current telemetry"
	_mission_label.text = label_text
	var obs: Dictionary = view.get("observation", {}) if fresh and not unselected else {}
	_nav.set_chart_available(true)
	if view.get("run_id") != _map_run:
		_map_run = view.get("run_id")
		_nav.clear_track()
	_nav.show_observation(obs if view.get("active", false) else {})
	_read_telemetry(obs)
	_instrument.present(obs, view if fresh else {})
	var life := "Live view" if view.get("active", false) else "Aircraft inspection"
	if unselected:
		life = str(environment.get("label", "Vaderland Playgrounds"))
	if view.get("paused", false):
		life = "Paused"
	var configuration: Variant = view.get("start_configuration")
	if fresh and not unselected and configuration is String and not configuration.is_empty():
		life += "  ·  " + configuration.to_upper()
	elif not fresh:
		life += "  ·  Waiting for telemetry"
	_live_state.text = life


func _read_telemetry(obs: Dictionary) -> void:
	var velocity: Array = obs.get("velocity_world_m_s", obs.get("gnss_velocity_mps", []))
	var ground_speed: Variant = null
	if velocity.size() >= 2 and NavigationMap._is_number(velocity[0]) and NavigationMap._is_number(velocity[1]):
		ground_speed = Vector2(float(velocity[0]), float(velocity[1])).length()
	var bearing: Variant = NavigationMap.heading_degrees(obs)
	var pitch: Variant = null
	var roll: Variant = null
	var native_attitude: Variant = obs.get("attitude_deg")
	var attitude_xyz: Variant = obs.get("roll_pitch_heading_deg", obs.get("attitude_xyz_deg"))
	if native_attitude is Dictionary:
		pitch = native_attitude.get("pitch")
		roll = native_attitude.get("roll")
	elif attitude_xyz is Array and attitude_xyz.size() >= 2:
		roll = attitude_xyz[0]
		pitch = attitude_xyz[1]
	var fuel: Variant = obs.get("fuel_kg")
	if fuel is Array and not fuel.is_empty() and fuel.all(NavigationMap._is_number):
		var total := 0.0
		for tank in fuel:
			total += float(tank)
		fuel = total
	var clearance: Variant = obs.get("radar_clearance_m")
	var radar: Variant = obs.get("radar_altimeter_m")
	var parked_radar: Variant = obs.get("radar_altimeter_ground_reference_m")
	if not NavigationMap._is_number(clearance) and NavigationMap._is_number(radar) and NavigationMap._is_number(parked_radar):
		clearance = maxf(0.0, float(radar) - float(parked_radar))
	_reading_values["Heading"].text = "%03d°" % (roundi(float(bearing)) % 360) if bearing != null else "—"
	_reading_values["Ground speed"].text = _units(ground_speed, " m/s", 2)
	_reading_values["Altitude"].text = _units(obs.get("baro_m"), " m")
	_reading_values["Vertical speed"].text = _units(velocity[2] if velocity.size() >= 3 else null, " m/s", 2)
	_reading_values["Clearance"].text = _units(clearance, " m", 2)
	_reading_values["Pitch"].text = _units(pitch, "°")
	_reading_values["Roll"].text = _units(roll, "°")
	_reading_values["Fuel"].text = _units(fuel, " kg", 2)
	footer_readings.text = "RADAR HEIGHT  %s     VERTICAL SPEED  %s     GROUND SPEED  %s     POWER  %s     FUEL  %s" % [
		_reading_values["Clearance"].text, _reading_values["Vertical speed"].text, _reading_values["Ground speed"].text,
		_units(obs.get("generator_kw", obs.get("engine_shaft_kw")), " kW", 0), _reading_values["Fuel"].text,
	]


func _make_dock(title: String, contents: VBoxContainer) -> PanelContainer:
	var panel := PanelContainer.new()
	var frame := StyleBoxFlat.new()
	frame.bg_color = PANEL_DARK
	frame.border_color = PANEL_BORDER
	frame.set_border_width_all(1)
	frame.set_corner_radius_all(0)
	frame.content_margin_left = 9.0
	frame.content_margin_right = 9.0
	frame.content_margin_top = 8.0
	frame.content_margin_bottom = 8.0
	panel.add_theme_stylebox_override("panel", frame)
	var body := VBoxContainer.new()
	body.name = "DockBody"
	panel.add_child(body)
	var caption := _text(title, 15, HEADING)
	caption.name = "Title"
	body.add_child(caption)
	_add_page(panel, "Controls" if title == "Aircraft systems" else title, contents)
	return panel


func _add_page(panel: PanelContainer, name: String, contents: VBoxContainer) -> void:
	var body := panel.get_node("DockBody") as VBoxContainer
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(scroll)
	contents.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	contents.add_theme_constant_override("separation", 8)
	scroll.add_child(contents)
	scroll.visible = name == _left_mode or name == _right_mode
	_pages[name] = scroll


func _sync_pages() -> void:
	for item in _pages:
		_pages[item].visible = page_is_open(item)
	_left_title.text = _left_mode
	_right_title.text = "Aircraft systems" if _right_mode == "Controls" else _right_mode


func _make_map_pick(host: Control, marker: String) -> Button:
	var button := _map_button(host, "Set " + marker, func() -> void: _set_map_pick("" if _map_pick == marker else marker))
	button.toggle_mode = true
	button.disabled = true
	return button


static func _map_button(host: Control, label: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 11)
	button.pressed.connect(action)
	host.add_child(button)
	return button


func _expand_map() -> void:
	if _map_popup.visible:
		return
	_map_dock_index = _map_content.get_index()
	_map_content.reparent(_map_popup_content)
	_map_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_nav.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_map_popup.popup_centered_clamped(Vector2i(900, 700), 0.9)


func _set_map_pick(marker: String) -> void:
	_map_pick = marker
	_nav.pick_enabled = not marker.is_empty()
	_set_a.set_pressed_no_signal(marker == "A")
	_set_b.set_pressed_no_signal(marker == "B")


func _create_center_hud() -> void:
	_live_state = _text("Waiting for verified telemetry", 12, HEADING)
	_center.add_child(_live_state)
	_live_state.position = Vector2(12.0, 11.0)
	_center.add_child(viewport_tools)
	viewport_tools.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	viewport_tools.offset_top = 8.0
	viewport_tools.offset_left = 12.0
	viewport_tools.offset_right = -12.0
	viewport_tools.alignment = FlowContainer.ALIGNMENT_END
	viewport_tools.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center.add_child(look_controls)
	look_controls.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	look_controls.offset_top = 44.0
	look_controls.grow_horizontal = Control.GROW_DIRECTION_BOTH
	look_controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center.add_child(_view_compass)
	_view_compass.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_view_compass.offset_left = -150.0
	_view_compass.offset_right = 150.0
	_view_compass.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view_compass.hide()
	quick_controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center.add_child(_floating_panels)
	_floating_panels.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mount_cockpit_panel(&"pfd", _instrument)
	mount_cockpit_panel(&"quick", quick_controls)
	viewport_tools.resized.connect(_reserve_cockpit_tools)
	_center.resized.connect(_place_viewport_tools)
	look_controls.resized.connect(_reserve_cockpit_tools)
	look_controls.visibility_changed.connect(_reserve_cockpit_tools)
	_place_viewport_tools.call_deferred()


func _place_viewport_tools() -> void:
	var shared_row := _center.size.x >= 960.0
	_live_state.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live_state.size.x = 238.0 if shared_row else maxf(0.0, _center.size.x - 24.0)
	viewport_tools.offset_left = 258.0 if shared_row else 12.0
	viewport_tools.offset_top = 8.0 if shared_row else 32.0
	_reserve_cockpit_tools()


func _reserve_cockpit_tools() -> void:
	var tool_end := viewport_tools.position.y + viewport_tools.size.y
	look_controls.offset_top = maxf(44.0, tool_end + 6.0)
	var control_end := look_controls.position.y + look_controls.size.y if look_controls.visible else 0.0
	var compass_top := maxf(tool_end, control_end) + 5.0
	_view_compass.offset_top = compass_top
	_view_compass.offset_bottom = compass_top + 29.0
	_floating_panels.set_top_clearance(compass_top + (29.0 if look_controls.visible else 0.0) + 5.0)


func _add_scene_surface() -> void:
	_scene_surface.name = "FlightViewportSurface"
	_scene_surface.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_scene_surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center.add_child(_scene_surface)
	_scene_surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene_viewport.name = "FlightViewport"
	scene_viewport.disable_3d = true
	scene_viewport.gui_disable_input = true
	scene_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_scene_surface.add_child(scene_viewport)
	_scene_surface.texture = scene_viewport.get_texture()
	_scene_surface.resized.connect(_update_scene_size)
	_update_scene_size.call_deferred()


func _update_scene_size() -> void:
	var logical := get_viewport().get_visible_rect().size
	var output := Vector2(get_window().size)
	var pixel_ratio := output / logical if logical.x > 0.0 and logical.y > 0.0 and output.x > 0.0 and output.y > 0.0 else Vector2.ONE
	var resolution := Vector2i((_scene_surface.size * pixel_ratio).round())
	scene_viewport.size = Vector2i(maxi(2, resolution.x), maxi(2, resolution.y))


func _make_handle(left: bool) -> ColorRect:
	var grip := ColorRect.new()
	grip.color = PANEL_BORDER
	grip.custom_minimum_size.x = GRIP_WIDTH
	grip.mouse_filter = Control.MOUSE_FILTER_STOP
	grip.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	grip.tooltip_text = "Drag to resize this dock."
	grip.gui_input.connect(_resizer.bind(left))
	return grip


func _resizer(event: InputEvent, left: bool) -> void:
	if not event is InputEventMouseMotion or not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		return
	var max_side := size.x * 0.36
	if left:
		_left_width = clampf(_left_dock.size.x + event.relative.x, MIN_SIDE, max_side)
	else:
		_right_width = clampf(_right_dock.size.x - event.relative.x, MIN_SIDE, max_side)
	_preferred_left = left
	_reflow()
	get_viewport().set_input_as_handled()


func _reflow() -> void:
	if not is_instance_valid(_left_dock):
		return
	var center_min := maxf(380.0, size.x * 0.42)
	_center.custom_minimum_size.x = minf(center_min, size.x)
	var available := size.x - center_min
	var show_left := _left_open and available >= MIN_SIDE + GRIP_WIDTH
	var show_right := _right_open and available >= MIN_SIDE + GRIP_WIDTH
	if show_left and show_right and available < 2.0 * (MIN_SIDE + GRIP_WIDTH):
		show_left = _preferred_left
		show_right = not _preferred_left
	var limit := available - (GRIP_WIDTH if show_left else 0.0) - (GRIP_WIDTH if show_right else 0.0)
	var left := minf(_left_width, limit - (MIN_SIDE if show_right else 0.0)) if show_left else 0.0
	var right := minf(_right_width, limit - left) if show_right else 0.0
	if show_left and show_right and not _preferred_left:
		right = minf(_right_width, limit - MIN_SIDE)
		left = minf(_left_width, limit - right)
	_left_dock.custom_minimum_size.x = left
	_right_dock.custom_minimum_size.x = right
	_left_dock.visible = show_left
	_left_grip.visible = show_left
	_right_dock.visible = show_right
	_right_grip.visible = show_right


static func _text(title: String, point_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", point_size)
	label.add_theme_color_override("font_color", color)
	return label


static func _units(value: Variant, unit: String, digits := 1) -> String:
	return ("%.*f" % [digits, float(value)]) + unit if NavigationMap._is_number(value) else "—"
