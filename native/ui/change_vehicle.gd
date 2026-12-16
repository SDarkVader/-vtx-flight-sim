extends Control
## A separate departure draft. Browsing, panning and Back never issue commands.
## Only the load button submits a request. Its owner reports the actual result.

signal requested(family: String, berth: String, profile: String, draft: Dictionary)

const Map = preload("road_navigation_map.gd")
const MissionPanel = preload("road_mission_panel.gd")
const Style = preload("road_instrument_style.gd")
const Catalog = preload("vehicle_portraits/catalog.gd")
const ICE := Color("#ecf6fa")
const INK := Color("#05101a")
const MINT := Color("#67eddf")
const FOG := Color("#a0b9c7")
const GOLD := Color("#ffbb57")
const RULE := Color("#304854")
const SELECTED := Color("#13313c")
const BASE := Vector2(1600, 900)
const WEATHER := {"calm": "Calm", "headwind": "10 m/s headwind", "crosswind-gust": "8 m/s crosswind and gust"}
const BERTH_IDS := {"ricochet-airport": "airport-landing-ricochet", "ricochet-marina": "lantern-marina-ricochet"}
const WATER_START := {"start": [640.0, -1290.0], "heading_deg": 90.0}
const LAND_START := {"start": [0.0, 800.0], "heading_deg": 0.0}

var chart := Map.new()
var _draft := MissionPanel.new()
var _rows: Dictionary = {}
var _back := Button.new()
var _align := Button.new()
var _load := Button.new()
var _progress := ProgressBar.new()
var _message := Label.new()
var _weather := OptionButton.new()
var _berth := OptionButton.new()
var _profile := OptionButton.new()
var _mode := OptionButton.new()
var _water := OptionButton.new()
var _choices: OptionButton
var _heading: SpinBox
var _art: Texture2D
var _world: Dictionary
var _scenario: Dictionary
var _context: Dictionary
var _family := ""
var _point := {}
var _place_after_select := false
var _preset_chosen := false
var _busy := false
var _enabled := false
var _blocked := ""
var _confirmed_family := ""
var _active := false
var _loading_start := 0
var _mono := Style._face("Consolas", 400)
var _brand := Style._face("Segoe UI", 900)


func setup(berths: Dictionary, profiles: Dictionary) -> void:
	name = "ChangeVehicle"
	hide()
	mouse_filter = MOUSE_FILTER_STOP
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_brand.font_italic = true
	_draft.hide()
	add_child(_draft)
	_choices = _draft.departure_choices()
	_heading = _draft.departure_heading()
	_choices.reparent(self, false)
	_heading.reparent(self, false)
	_choices.allow_reselect = true
	# The mission panel remains responsible for the exact preset data,
	# including cargo decks, one-flight options and special course headings.
	_draft.configuration_suggested.connect(func(mode: String) -> void:
		_mode.select(1 if mode == "road" else 0))
	_draft.departure_edited.connect(_edited)
	_choices.item_selected.connect(func(i: int) -> void:
		_preset_chosen = i > 0
		_show_point(true))
	_heading.get_line_edit().add_theme_font_size_override("font_size", 21)
	_heading.get_line_edit().add_theme_color_override("font_color", ICE)
	_button(_back, "Esc    /    Back", close, false)
	_back.focus_mode = FOCUS_NONE
	_button(_align, "Align to road", _align_heading, false)
	_align.add_theme_color_override("font_color", MINT)
	_align.add_theme_font_size_override("font_size", 16)
	_align.focus_mode = FOCUS_NONE
	_align.hide()
	_button(_load, "", _submit, true)
	_load.focus_mode = FOCUS_NONE
	_progress.indeterminate = true
	_progress.show_percentage = false
	_progress.mouse_filter = MOUSE_FILTER_IGNORE
	_progress.add_theme_stylebox_override("background", _fill(RULE))
	_progress.add_theme_stylebox_override("fill", _fill(GOLD))
	_progress.hide()
	add_child(_progress)
	_message.mouse_filter = MOUSE_FILTER_IGNORE
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_message.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_message.add_theme_font_override("font", Style.MEDIUM)
	_message.add_theme_font_size_override("font_size", 16)
	add_child(_message)
	for key: String in Catalog.MODELS:
		var row := Button.new()
		row.name = key
		_rows[key] = row
		_button(row, "", _choose.bind(key), false)
		row.focus_mode = FOCUS_NONE
		row.tooltip_text = "Select " + Catalog.MODELS[key][0]
		row.draw.connect(_draw_row.bind(key))
		row.mouse_entered.connect(row.queue_redraw)
		row.mouse_exited.connect(row.queue_redraw)
	_options(_choices, {})
	_options(_mode, {"vtol": "VTOL", "road": "Road"})
	_options(_weather, WEATHER)
	_options(_berth, berths)
	_options(_profile, profiles, "Choose a ski profile")
	_options(_water, {"berth": "Meridian · Deep water", "custom": "Custom point"})
	_berth.allow_reselect = true
	_berth.item_selected.connect(func(_i: int) -> void:
		chart.cancel_pick()
		_place_after_select = false
		_heading.hide()
		var home := _fixed_point()
		if not home.is_empty():
			_draft.restore_departure(home.start, home.heading_deg)
		_layout()
		_show_point(true))
	_water.item_selected.connect(func(index: int) -> void:
		if index == 0:
			_draft.restore_departure(WATER_START.start, WATER_START.heading_deg)
			_show_point(true))
	_profile.item_selected.connect(func(_i: int) -> void:
		_art = Catalog.portrait(_family, _profile.get_selected_metadata())
		_show_point(false))
	for control in [_weather, _mode]:
		control.item_selected.connect(func(_i: int) -> void: _show_point(false))
	add_child(chart)
	chart.departure_selected.connect(_place)
	chart.pick_outside_survey.connect(_outside)
	chart.tooltip_text = ""
	get_viewport().size_changed.connect(_layout)
	_layout()
	set_process(false)


func present(world: Dictionary, scenario: Dictionary, context: Dictionary, source: Control) -> void:
	if _busy or world.is_empty():
		return
	_context = context
	_scenario = scenario
	_world = world
	chart.share_chart(source)
	_select(_weather, context.weather)
	_select(_berth, context.berth)
	_profile.select(0)
	show()
	_layout()
	# Browsing the current family is a preview, never an automatic load.
	_choose(_confirmed_family if Catalog.MODELS.has(_confirmed_family) else "phantom")


func update_view(family: String, active: bool, enabled: bool) -> void:
	if _confirmed_family == family and _active == active and _enabled == enabled:
		return
	_enabled = enabled
	_active = active
	_confirmed_family = family
	if visible:
		_state()


func close() -> void:
	if _busy:
		return
	chart.cancel_pick()
	hide()
	_art = null
	_context = {}
	_world = {}


func _choose(family: String) -> void:
	if _busy or not Catalog.MODELS.has(family):
		return
	chart.cancel_pick()
	_family = family
	_place_after_select = false
	_preset_chosen = false
	_art = Catalog.portrait(family, _profile.get_selected_metadata() if _profile.selected > 0 else "")
	_berth.visible = family == "ricochet"
	_profile.visible = _berth.visible
	_weather.visible = family == "harpie"
	_water.visible = family == "habilis"
	_mode.visible = family == "phantom"
	_heading.visible = family not in ["harpie", "ricochet"]
	var start: Dictionary = _context.departures.get(family, {})
	if family in ["harpie", "ricochet"]:
		start = _fixed_point()
	elif family == "habilis":
		start = WATER_START
		_water.select(0)
	elif family == "nevaldi-nv001" and start.is_empty():
		start = LAND_START
	elif family == "r6" and start.is_empty():
		start = _draft.airport_bay(_world.get("vaderland", {}))
	var config := _scenario.duplicate()
	if not start.is_empty():
		config.departure = start.start
		config.start_heading_deg = start.heading_deg
	if _context.destination.size() == 2:
		config.destination = _context.destination
	_mode.select(1 if start.get("start_configuration", config.start_configuration) == "road" else 0)
	_draft.set_family(family)
	_draft.configure(_world, config)
	_draft.set_editable(true)
	_draft.show_pilot({"last_position": _context.last_position}, true)
	_choices.visible = family in ["phantom", "r6", "nevaldi-nv001"]
	# Keep a selected safe-position digest intact even when B was edited.
	if start.has("position_sha256"):
		for i in range(1, _choices.item_count):
			var data: Dictionary = _choices.get_item_metadata(i)
			if data.get("position_sha256") == start.position_sha256:
				_choices.select(i)
				break
	_layout()
	_show_point(true)


func _align_heading() -> void:
	if _busy or not _align.visible or _align.disabled:
		return
	chart.commit_pending_pick()
	_draft.call("align_to_road")
	_show_point(false)


func _outside() -> void:
	_notice("Choose a point inside the surveyed map.", GOLD)


func _place(point: Vector2) -> void:
	if _busy or not chart.pick_enabled:
		return
	if _family in ["harpie", "ricochet"]:
		_place_after_select = true
		_heading.show()
		_layout()
	_draft.set_map_point(true, point)


func _edited() -> void:
	if _water.visible:
		_water.select(1)
	_show_point(false)


func _fixed_point() -> Dictionary:
	if _family == "harpie":
		# The initial /select action grounds Harpie on the Cirque shelf.
		# harpie_launch.sites offsets both skids 0.37 m from the south edge.
		var ledge: Dictionary = _world.vaderland.get("cirque_stage", {}).get("ledge", {})
		if ledge.get("id") == "cirque-launch-ledge":
			return {"start": [ledge.center[0], ledge.center[1] - ledge.half[1] + 0.37], "heading_deg": 180.0}
	elif _family == "ricochet":
		var home: String = BERTH_IDS[_berth.get_selected_metadata()]
		var harbour: Dictionary = _world.get("harbour", {})
		var origin: Array = harbour.get("origin", [])
		for berth: Dictionary in harbour.get("docks", {}).get("berths", []):
			if berth.id == home and origin.size() == 2:
				# Harbour local +Y points south. Match HarbourWorld.to_world
				# and the world_heading_rad published by the native fleet.
				return {"start": [origin[0] + berth.x, origin[1] - berth.y],
					"heading_deg": fposmod(90.0 + rad_to_deg(berth.heading), 360.0)}
	return {}


func _show_point(center: bool) -> void:
	_point = _draft.departure_draft() if _heading.visible else _fixed_point()
	if center:
		chart.cancel_pick()
	if _point.is_empty():
		chart.show_mission_points([], [])
		chart.show_departure_heading(null)
	else:
		chart.show_mission_points(_point.start, [])
		chart.show_departure_heading(_point.heading_deg)
		if center:
			var en := Vector2(_point.start[0], _point.start[1])
			var span := 3500.0 if _family in ["ricochet", "habilis"] else 8200.0
			# Keep the surveyed edge in the frame at the northern stations.
			var extent := chart.size * (.5 * span / minf(chart.size.x, chart.size.y))
			var limit := (Vector2.ONE * float(_world.half_m) - extent).max(Vector2.ZERO)
			chart.focus_on(en.clamp(-limit, limit), span)
	_state()


func _state() -> void:
	_blocked = ""
	if _point.is_empty():
		_blocked = "The surveyed start is unavailable."
	elif not _enabled:
		_blocked = "Waiting for the simulator…"
	elif _family == _confirmed_family and _active and _family != "ricochet":
		_blocked = "This vehicle is in use. End the run before reloading it."
	elif _family == "ricochet" and _place_after_select and not chart.on_harbour_water(Vector2(_point.start[0], _point.start[1])):
		_blocked = "Choose open harbour water for Ricochet."
	elif _family == "harpie" and _confirmed_family == "harpie" and not _place_after_select and _context.weather == _weather.get_selected_metadata():
		_blocked = "Right-click to place Harpie or choose a launch site in Mission."
	elif _profile.visible and _profile.selected <= 0:
		_blocked = "Planing skis shown. Choose a ski profile before loading."
	_load.disabled = _busy or not _blocked.is_empty()
	_load.text = ("Loading…" if _busy else "Load %s     →" % Catalog.MODELS[_family][0])
	_progress.visible = _busy
	_back.disabled = _busy
	for row: Button in _rows.values():
		row.disabled = _busy
		row.queue_redraw()
	for field in [_choices, _weather, _mode, _profile, _berth, _water]:
		field.disabled = _busy
	# Aircraft deck starts must use the selected vertical departure.
	if _mode.visible and _draft.on_cargo_deck():
		_mode.select(0)
		_mode.disabled = true
	_heading.editable = not _busy and _heading.visible
	chart.pick_enabled = not _busy
	chart.departure_shortcut = chart.pick_enabled
	_align.visible = _choices.visible and _draft.has_method("road_heading") and _draft.has_method("align_to_road")
	if _align.visible:
		var bearing: Variant = _draft.call("road_heading")
		_align.visible = bearing != null
		_align.disabled = _busy or bearing == null
		_align.tooltip_text = "Use the nearest road bearing (%.1f°)" % bearing if bearing != null else "Choose a point on a road"
	if not _busy:
		if not _blocked.is_empty():
			_notice(_blocked, GOLD)
		elif _active:
			_notice("Loading ends the current run. Its recording setting still applies.", GOLD)
		elif _family == "ricochet":
			_notice("Load checks hull clearance. Reselect the berth to cancel the pick." if _place_after_select else
				"Right-click open water to place. Without a pick, the hull keeps its current position.", FOG)
		elif _family == "harpie":
			_notice("Right-click to set a start. Load checks clearance.", FOG)
		else:
			_notice("Right-click to place     ·     Drag to pan     ·     Scroll to zoom", FOG)
	queue_redraw()


func _notice(text: String, color: Color) -> void:
	_message.text = text
	_message.add_theme_color_override("font_color", color)


func _submit() -> void:
	if _busy or not _enabled:
		return
	chart.commit_pending_pick()
	if _heading.visible and _heading.get_line_edit().has_focus():
		_heading.apply()
	if _load.disabled:
		return
	var departure := _point.duplicate(true) if _heading.visible else {}
	if _choices.visible:
		departure.start_configuration = _mode.get_selected_metadata() if _mode.visible else ("road" if _family == "nevaldi-nv001" else "vtol")
	var request := {"family": _family, "departure": departure, "weather": _weather.get_selected_metadata(),
		"preset": _choices.get_item_text(_choices.selected) if _preset_chosen and _choices.visible and _choices.selected > 0 else ""}
	if _place_after_select:
		request.place_after_select = true
		if _family == "ricochet":
			request.boat_id = _berth.get_selected_metadata()
			request.profile = _profile.get_selected_metadata()
	_busy = true
	_loading_start = Time.get_ticks_msec()
	_state()
	set_process(true)
	_process(0.0)
	requested.emit(_family, _berth.get_selected_metadata() if _berth.visible else "",
		_profile.get_selected_metadata() if _profile.visible else "", request)


# Selection confirms the rig. Placement uses the bridge's normal parked-only
# checks and its own receipt. Neither operation starts a run.
func place_selected(request: Dictionary, link: Variant) -> String:
	var family: String = request.family
	if not link.can_place_vehicle(family):
		return "The selected vehicle is not ready for placement."
	var view: Dictionary = link.last_view
	if family == "ricochet":
		var boat: Dictionary = view.get("boat", {})
		if boat.get("id") != request.boat_id or boat.get("profile_id") != request.profile:
			return "The selected Ricochet or ski profile changed."
	elif family == "harpie":
		if view.get("harpie", {}).get("weather") != request.weather:
			return "The selected Harpie weather changed."
	else:
		return "Unexpected placement request."
	if not link.select_vehicle(family, "", "", request.weather, request.departure, true):
		return "The simulator could not accept the new departure."
	return ""


func _process(_delta: float) -> void:
	if _busy:
		_notice("Waiting for %s    ·    %.1f s" % [Catalog.MODELS[_family][0],
			(Time.get_ticks_msec() - _loading_start) / 1000.0], GOLD)


func finish(error: String) -> void:
	if not _busy:
		return
	set_process(false)
	_busy = false
	if error.is_empty():
		close()
	else:
		_state()
		_notice(error, GOLD)


static func _fill(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	return style


static func _select(menu: OptionButton, value: String) -> void:
	menu.select(0)
	for i in menu.item_count:
		if menu.get_item_metadata(i) == value:
			menu.select(i)
			return


func _button(control: Button, title: String, action: Callable, primary: bool) -> void:
	add_child(control)
	control.text = title
	control.pressed.connect(action)
	control.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	control.add_theme_font_override("font", Style.DISPLAY if primary else Style.MEDIUM)
	control.add_theme_font_size_override("font_size", 22 if primary else 18)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var tint := Color.TRANSPARENT
		if primary:
			tint = GOLD.lightened(.23) if state == "hover" else (RULE if state == "disabled" else GOLD)
		control.add_theme_stylebox_override(state, _fill(tint))
		var key: String = "font_color" if state == "normal" else "font_" + state + "_color"
		control.add_theme_color_override(key, FOG if state == "disabled" else (INK if primary else ICE))


func _options(menu: OptionButton, values: Dictionary, placeholder := "") -> void:
	if menu.get_parent() == null:
		add_child(menu)
	menu.focus_mode = FOCUS_NONE
	menu.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	menu.fit_to_longest_item = false
	menu.clip_text = true
	menu.add_theme_font_override("font", Style.MEDIUM)
	menu.add_theme_font_size_override("font_size", 20)
	menu.add_theme_color_override("font_color", ICE)
	menu.get_popup().add_theme_font_size_override("font_size", 18)
	menu.get_popup().add_theme_font_override("font", Style.MEDIUM)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var style := _fill(Color("#112834") if state == "normal" else SELECTED)
		style.content_margin_left = 13
		style.content_margin_right = 11
		menu.add_theme_stylebox_override(state, style)
	if not placeholder.is_empty():
		menu.add_item(placeholder)
		menu.set_item_disabled(0, true)
	for key: String in values:
		menu.add_item(values[key])
		menu.set_item_metadata(menu.item_count - 1, key)


static func _rect(control: Control, x: float, y: float, w: float, h: float) -> void:
	control.position = Vector2(x, y)
	control.size = Vector2(w, h)


func _layout() -> void:
	var available := get_viewport_rect().size
	if available.x <= 0.0 or available.y <= 0.0:
		return
	scale = Vector2.ONE * minf(available.x / BASE.x, available.y / BASE.y)
	size = available / scale
	var left := roundf(size.x * .46)
	var x := left + 32.0
	var w := size.x - x - 32.0
	var y := size.y - 201.0
	_rect(_back, size.x - 203, 15, 163, 55)
	for i in _rows.size():
		_rect(_rows.values()[i], 0, 146 + 46 * i, left, 46)
	_rect(chart, left, 86, size.x - left, y - 86)
	_rect(_message, x, y + 2, w - 245.0 if _place_after_select else w, 48)
	_rect(_load, size.x - 275, y + 105, 243, 64)
	_rect(_progress, size.x - 275, y + 170, 243, 4)
	if _place_after_select:
		_rect(_heading, x + w - 133, y + 3, 133, 46)
	else:
		_rect(_heading, x + w - 410, y + 99, 133, 46)
	_rect(_align, x + w - 410, y + 152, 133, 38)
	_rect(_mode, x + w - 556, y + 99, 132, 46)
	var width := w - 430.0 - (144.0 if _mode.visible else 0.0)
	_rect(_choices, x, y + 99, width, 46)
	_rect(_water, x, y + 99, width, 46)
	_rect(_weather, x + (w - 290) * .41, y + 99, (w - 290) * .59, 46)
	_rect(_berth, x, y + 99, (w - 290) * .41 - 10, 46)
	_rect(_profile, x + (w - 290) * .41, y + 99, (w - 290) * .59, 46)
	queue_redraw()


func _tx(at: Vector2, value: String, height: int, color := ICE, font: Font = Style.MEDIUM) -> void:
	draw_string(font, at, value, HORIZONTAL_ALIGNMENT_LEFT, -1, height, color)


func _draw_row(key: String) -> void:
	var row: Button = _rows[key]
	var active := _family == key
	var info: Array = Catalog.MODELS[key]
	var ink := MINT if active else ICE
	if active or row.is_hovered():
		row.draw_rect(Rect2(Vector2.ZERO, row.size), SELECTED if active else Color("#0e202c"))
		if active:
			row.draw_rect(Rect2(0, 0, 5, row.size.y), MINT)
	row.draw_line(Vector2(36, 0), Vector2(row.size.x - 36, 0), RULE)
	row.draw_string(_mono, Vector2(36, 29), "%02d" % (_rows.keys().find(key) + 1), 0, -1, 16, MINT if active else FOG)
	row.draw_string(Style.MEDIUM, Vector2(86, 30), info[0], 0, -1, 22, ink)
	row.draw_string(_mono, Vector2(row.size.x * .43, 29), info[1], 0, -1, 17, ink)
	row.draw_string(Style.BODY, Vector2(row.size.x * .68, 29), info[2], 0, -1, 17, FOG)


func _draw() -> void:
	if _family.is_empty():
		return
	var left := roundf(size.x * .46)
	var right := size.x - left
	draw_rect(Rect2(Vector2.ZERO, size), INK)
	draw_rect(Rect2(0, 0, size.x, 86), Color("#07121c"))
	draw_line(Vector2(0, 85), Vector2(size.x, 85), RULE)
	_tx(Vector2(38, 55), "VTX", 36, ICE, _brand)
	for i in 2:
		draw_line(Vector2(117 + i * 8, 54), Vector2(129 + i * 8, 29), GOLD, 5, true)
	draw_line(Vector2(165, 24), Vector2(165, 63), RULE)
	_tx(Vector2(193, 54), "Change vehicle", 24)
	_tx(Vector2(left + 32, 50), "VTX PLAYGROUND    /    MERIDIAN", 17, ICE, _mono)
	_tx(Vector2(36, 124), "SELECT VEHICLE", 17, MINT, _mono)
	_tx(Vector2(left * .43, 124), "MODEL", 15, FOG, _mono)
	_tx(Vector2(left * .68, 124), "TYPE", 15, FOG, _mono)
	_draw_specifications(left)
	var y := size.y - 201.0
	var x := left + 32.0
	draw_rect(Rect2(left, y, right, 201), Color("#071722"))
	draw_line(Vector2(x, y + 52), Vector2(size.x - 32, y + 52), RULE)
	draw_rect(Rect2(left, y + 52, 5, 149), GOLD)
	var tag := "SELECTED START"
	if _family == "harpie":
		tag = "LAUNCH SITE"
		_tx(Vector2(x, y + 128), "Custom point" if _place_after_select else "Northwest Cirque", 20)
	elif _family == "ricochet":
		tag = "WATER START" if _place_after_select else "HOME BERTH"
	elif _family == "habilis":
		tag = "START   /   DEEP WATER"
	elif _family == "nevaldi-nv001":
		tag = "START   /   LAND"
	_tx(Vector2(x, y + 87), tag, 15, GOLD, _mono)
	if _place_after_select:
		_tx(Vector2(_heading.position.x - 91, y + 32), "HEADING", 15, FOG, _mono)
	elif _heading.visible:
		_tx(Vector2(_heading.position.x, y + 87), "HEADING", 15, FOG, _mono)
	if _mode.visible:
		_tx(Vector2(_mode.position.x, y + 87), "START MODE", 15, FOG, _mono)
	if _family in ["harpie", "ricochet"]:
		_tx(Vector2(_weather.position.x, y + 87), "CONDITIONS" if _weather.visible else "SKI PROFILE", 15, FOG, _mono)
	if not _point.is_empty():
		var pos := "%+.2f E     %+.2f N   m" % [_point.start[0], _point.start[1]]
		if not _heading.visible:
			pos += "     /     %.1f°" % _point.heading_deg
		_tx(Vector2(x, y + 177), pos, 17, FOG, _mono)


func _draw_specifications(left: float) -> void:
	var top := size.y - 192.0
	var area := Rect2(36, 445, left - 72, top - 470)
	if _art:
		var fit := area.size / _art.get_size()
		var art_size := _art.get_size() * minf(fit.x, fit.y)
		var center := area.get_center()
		draw_set_transform(center + Vector2(0, art_size.y * .47), 0, Vector2(1, .085))
		for n in range(40, 0, -1):
			draw_circle(Vector2.ZERO, art_size.x * n * .012, Color("#159bba06"))
		draw_set_transform(Vector2.ZERO)
		draw_texture_rect(_art, Rect2(center - art_size * .5, art_size), false)
	else:
		# Until an assembled-actor capture is reviewed the selected model
		# is identified solely by its own name and model-specific data.
		var info: Array = Catalog.MODELS[_family]
		var y := area.get_center().y
		_tx(Vector2(36, y - 26), info[1].to_upper(), 19, MINT, _mono)
		_tx(Vector2(34, y + 45), info[0], 72, ICE, Style.DISPLAY)
	var cell := (left - 72) / 3.0
	draw_line(Vector2(36, top), Vector2(left - 36, top), RULE)
	for i in 6:
		var entry: Array = Catalog.SPECS[_family][i]
		var pos := Vector2(36 + (i % 3) * cell, top + 35 + floorf(i / 3.0) * 82)
		_tx(pos, entry[0].to_upper(), 15, FOG, _mono)
		_tx(pos + Vector2(0, 33), entry[1], 26, ICE, Style.MEDIUM)


## After a successful parked reply, restore the exact preset and its
## destination and deck restrictions. Never overwrite an independently
## edited B just because a custom start happens to be near a named point.
func confirm_preset(request: Dictionary, panel: MissionPanel, family: String) -> void:
	if family != request.family or request.preset.is_empty():
		return
	var point: Dictionary = panel.departure_draft()
	var expected: Dictionary = request.departure
	if Vector2(point.start[0], point.start[1]).distance_to(Vector2(expected.start[0], expected.start[1])) > .01 \
			or absf(angle_difference(deg_to_rad(point.heading_deg), deg_to_rad(expected.heading_deg))) > deg_to_rad(.051):
		return
	var menu := panel.departure_choices()
	for i in range(1, menu.item_count):
		if menu.get_item_text(i) == request.preset:
			var data: Dictionary = menu.get_item_metadata(i)
			if data.get("position_sha256") != expected.get("position_sha256"):
				return
			if Vector2(data.start[0], data.start[1]).distance_to(Vector2(expected.start[0], expected.start[1])) > .01 \
					or absf(angle_difference(deg_to_rad(data.heading_deg), deg_to_rad(expected.heading_deg))) > deg_to_rad(.051):
				return
			var editable := not menu.disabled
			panel.set_editable(true)
			menu.select(i)
			menu.item_selected.emit(i)
			panel.set_editable(editable)
			return
