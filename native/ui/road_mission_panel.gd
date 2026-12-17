extends VBoxContainer
## Accepted Road departure presets, custom A/B coordinates and heading.

const InstrumentStyle = preload("road_instrument_style.gd")
const Stages := preload("res://world/meridian_stages.gd")
const STATIONS := Stages.STATIONS

signal configuration_suggested(configuration: String)
signal locations_changed(start: Array, destination: Array)
signal departure_edited

var record_engineering := CheckBox.new()
var launch_row := HFlowContainer.new()
var heading_controls := VBoxContainer.new()
var _presets := OptionButton.new()
var _last_stop := -1
var _first_special := -1
var _decks: Array[Dictionary] = []
var _approaches: Array[Dictionary] = []
var _stages: Array[Dictionary] = []
var _deck_selected := false
var _ignore_before_deck := false
var _preset_label: Label
var _free_site := false
var height_offset := SpinBox.new()
var _placement_access := "free"
var _allow_height := true
var _allow_ai := true
var _allow_recording := true
var _live_draft := false
var _draft_only := false


func permissions(access: String, altitude: bool, ai: bool, recording: bool) -> void:
	_placement_access = access
	_allow_height = altitude
	_allow_ai = ai
	_allow_recording = recording
	if not altitude:
		height_offset.set_value_no_signal(0)
	if not ai:
		_pilot_drafts.clear()
		_authority.select(0)
	if not recording:
		record_engineering.button_pressed = false


func allow_live_draft(enabled: bool) -> void:
	_live_draft = enabled and _placement_access == "free"
	_draft_only = _live_draft or _placement_access != "free"

var _sites := OptionButton.new()
var _placement_error := Label.new()
var _family := ""
var _flight_options: Array[Control] = []
var _fields: Array[SpinBox] = []
var _heading := SpinBox.new()
var _heading_label := Label.new()
var _heading_slider := HSlider.new()
var _cardinals: Array[Button] = []
var _align_road := Button.new()
var _road_slabs: Array[Dictionary] = []
var _road_point := Vector2.INF
var _road_axis := NAN
var _ignore := CheckButton.new()
var _landing_precision := LineEdit.new()
var _authority := OptionButton.new()
var _pilot_drafts := {}
var _showing_live_pilot := false
var _time_scale := OptionButton.new()
var _r6_fields := VBoxContainer.new()
var _r6_fuel: SpinBox
var _r6_rpm: OptionButton
var _r6_power: SpinBox
var _r6_assist: SpinBox
var _r6_gear: OptionButton
var _r6_atmosphere: OptionButton
var _r6_wind: Array[SpinBox] = []
var _assigned := false
var _dirty := false


func _ready() -> void:
	add_theme_constant_override("separation", 3)
	_preset_label = _label("Departure preset")
	_presets.focus_mode = Control.FOCUS_NONE
	_presets.fit_to_longest_item = false
	_presets.item_selected.connect(_choose_preset)
	add_child(_presets)
	_sites.focus_mode = Control.FOCUS_NONE
	_sites.fit_to_longest_item = false
	_sites.allow_reselect = true
	_sites.item_selected.connect(_choose_site)
	_sites.hide()
	add_child(_sites)
	_make_coordinates("Departure A")
	_make_coordinates("Destination B")
	_add_heading_controls()
	_placement_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_placement_error.add_theme_color_override("font_color", Color("#ffbf79"))
	_placement_error.add_theme_font_size_override("font_size", 11)
	_placement_error.hide()
	heading_controls.add_child(_placement_error)
	_add_launch_options()
	launch_row.add_theme_constant_override("h_separation", 4)
	record_engineering.name = "RecordEngineering"
	record_engineering.text = "Record engineering telemetry"
	record_engineering.tooltip_text = "Next run only. Save full inputs, observations and solver telemetry. Leave off for lightweight saves and replay points."
	record_engineering.add_theme_font_size_override("font_size", 12)
	record_engineering.focus_mode = Control.FOCUS_NONE
	record_engineering.hide()
	add_child(record_engineering)
	add_child(launch_row)
	set_editable(false)


func _add_heading_controls() -> void:
	add_child(heading_controls)
	var row := HBoxContainer.new()
	heading_controls.add_child(row)
	_heading_label.text = "Heading"
	_heading_label.add_theme_font_override("font", InstrumentStyle.MEDIUM)
	_heading_label.add_theme_font_size_override("font_size", 12)
	row.add_child(_heading_label)
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_heading.max_value = 359.9
	_heading.step = 0.1
	_heading.suffix = "°"
	_heading.get_line_edit().add_theme_font_override("font", InstrumentStyle.READOUT)
	_heading.get_line_edit().add_theme_font_size_override("font_size", 14)
	_heading.value_changed.connect(_mark_custom)
	row.add_child(_heading)
	_heading.share(_heading_slider)
	_heading_slider.focus_mode = Control.FOCUS_NONE
	InstrumentStyle.style_axis(_heading_slider)
	_heading_slider.scrollable = false
	_heading_slider.tooltip_text = "Turn the vehicle clockwise from north"
	InstrumentStyle.style_axis(_heading_slider)
	heading_controls.add_child(_heading_slider)
	var snaps := HBoxContainer.new()
	heading_controls.add_child(snaps)
	for direction in ["N", "E", "S", "W"]:
		var angle := _cardinals.size() * 90
		var button := Button.new()
		button.text = "%s %d°" % [direction, angle]
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 11)
		InstrumentStyle.style_key(button)
		button.pressed.connect(_snap_heading.bind(angle))
		snaps.add_child(button)
		_cardinals.append(button)
	_align_road.focus_mode = Control.FOCUS_NONE
	_align_road.add_theme_font_size_override("font_size", 12)
	_align_road.tooltip_text = "Face the closer of the two directions along this mountain road. You can still set any heading."
	InstrumentStyle.style_key(_align_road)
	_align_road.pressed.connect(align_to_road)
	_ignore.toggled.connect(func(_on: bool) -> void:
		_show_alignment()
		if _family in ["phantom", "r6"] and not _presets.disabled:
			departure_edited.emit())
	heading_controls.add_child(_align_road)
	height_offset.min_value = -10000.0
	height_offset.max_value = 10000.0
	height_offset.step = 0.05
	height_offset.prefix = "Height"
	height_offset.suffix = "m"
	height_offset.tooltip_text = "Offset from surface. Negative values allow submerged starts."
	height_offset.value_changed.connect(_mark_custom)
	heading_controls.add_child(height_offset)
	height_offset.hide()


func _snap_heading(angle: int) -> void:
	if _heading.editable and heading_controls.visible:
		_heading.value = angle


func _measure_road(point: Vector2) -> float:
	# Use the actual upper face, including the tapered panels on the
	# mountain circuit and the eleven original F01 underpass slabs.
	for slab in _road_slabs:
		var local := Vector2(point.x - slab.center[0], point.y - slab.center[1])
		if absf(local.x) > slab.half[0] or absf(local.y) > slab.half[1]:
			continue
		var face := PackedVector2Array()
		var corners := [3, 1, 7, 5] if slab.role == "station" else [4, 5, 6, 7]
		for i: int in corners:
			face.append(Vector2(slab.vertices[i][0], slab.vertices[i][1]))
		if Geometry2D.is_point_in_polygon(local, face):
			var along := (face[2] - face[1]) + (face[3] - face[0])
			return rad_to_deg(atan2(along.x, along.y))
	return NAN


func road_heading() -> Variant:
	# Preserve exact positions from saved records and dedicated starts.
	if not _heading.editable or _presets.disabled or _family not in ["phantom", "r6", "nevaldi-nv001"] \
			or _special_selected() or _presets.selected == _last_stop \
			or (_family != "nevaldi-nv001" and _ignore.button_pressed):
		return null
	var point := Vector2(_fields[0].value, _fields[1].value)
	if _road_point != point:
		_road_point = point
		_road_axis = _measure_road(point)
	if not is_finite(_road_axis):
		return null
	var bearing := _road_axis
	if absf(wrapf(bearing - _heading.value, -180.0, 180.0)) > 90.0:
		bearing += 180.0
	return fposmod(snappedf(bearing, _heading.step), 360.0)


func align_to_road() -> void:
	var bearing: Variant = road_heading()
	if bearing != null:
		_heading.value = bearing


func _show_alignment() -> void:
	var bearing: Variant = road_heading()
	_align_road.visible = bearing != null
	if bearing != null:
		_align_road.text = "Align to road · %.1f°" % bearing
		_align_road.disabled = is_equal_approx(_heading.value, bearing)


func configure(world: Dictionary, scenario: Dictionary) -> void:
	_free_site = world.get("id") == "vaderland-33-meridian"
	if _family == "harpie":
		_refresh_launch_controls()
		set_editable(not _presets.disabled)
	_road_point = Vector2.INF
	_road_slabs.clear()
	for o: Dictionary in world.get("obstacles", []):
		if not o.get("landable", false) or o.get("vertices", []).size() != 8:
			continue
		if (o.get("role") == "meridian-alpine" and o.get("part") == "deck") \
				or (o.get("role") == "station" and str(o.id).begins_with("f01-lane-")):
			_road_slabs.append(o)
	var span := maxf(4000.0, float(world.get("half_m", 0.0)))
	for control in _fields:
		control.min_value = -span
		control.max_value = span
	var start: Array = scenario.get("departure", world.get("default_departure", []))
	var destination: Array = scenario.get("destination", world.get("default_destination", []))
	var direction := float(scenario.get("start_heading_deg", 90.0))
	_last_stop = -1
	_presets.clear()
	_presets.add_item("Custom point")
	_add_preset("Runway west start", world.get("default_departure"), world.get("default_destination"), 90.0, "")
	var survey: Dictionary = world.get("vaderland", {})
	var proving: Dictionary = survey.get("proving_loop", {})
	_stages = Stages.courses(survey)
	_decks.clear()
	_approaches.clear()
	var gates: Array = survey.get("meridian_alpine", {}).get("checkpoints", [])
	for gate: Dictionary in gates:
		var number := int(gate.index)
		var bearing := fposmod(90.0 - rad_to_deg(gate.yaw_rad), 360.0)
		var start_xy := Vector2(gate.center[0], gate.center[1]) - Vector2.from_angle(gate.yaw_rad)*35.
		var next: Array = gates[(number + 1) % gates.size()].center
		var label: String = STATIONS[number] if number < STATIONS.size() else "F01 · Mountain CP %02d" % number
		_add_preset(label + (" · brake for exit" if number == 0 else " · approach"), [start_xy.x, start_xy.y], next.slice(0,2), bearing, "road")
		var item := _presets.item_count - 1
		var road: Dictionary = _presets.get_item_metadata(item)
		var air := Stages.aircraft_approach(survey.meridian_alpine, gate, road)
		_approaches.append({"item": item, "road": road, "air": air})
		# The cargo floor is on the right of the lane in the local station frame.
		var deck := Stages.cargo_bay(gate)
		_decks.append({"name": label, "start": [deck.x, deck.y], "destination": next.slice(0, 2),
			"heading_deg": fposmod(180.0 - rad_to_deg(gate.yaw_rad), 360.0)})
	_add_preset("Grand Loop · West straight · 90°", proving.get("west_start"), proving.get("finish"), 90.0, "road")
	_add_preset("Grand Loop · East straight · 270°", proving.get("east_start"), proving.get("finish"), 270.0, "road")
	_add_preset("Proving Apron · Grand Loop", proving.get("start"), proving.get("finish"), proving.get("start_heading_deg"), "road")
	for route: Dictionary in survey.get("cathedral_speedway", {}).get("routes", []):
		if route.get("startable", false):
			_add_preset("Cathedral Speedway · " + str(route.get("name", "")), route.get("start"), route.get("destination"), route.get("heading_deg"), "road")
	var cirque: Dictionary = survey.get("cirque_stage", {})
	var ledge: Array = cirque.get("ledge", {}).get("center", [])
	_add_preset("Northwest Cirque · ledge to dry finish", ledge.slice(0, 2), cirque.get("dry_finish"), 141.0, "vtol")
	var bay := airport_bay(survey)
	if not bay.is_empty():
		_add_preset("Airport · West bay W1", bay.start, destination, bay.heading_deg, bay.start_configuration)
	_first_special = _presets.item_count
	_set_special_presets()
	if start.size() == 2 and destination.size() == 2:
		_set_coordinates(start, destination, direction)
		for index in range(1, _presets.item_count):
			var data: Dictionary = _presets.get_item_metadata(index)
			if data.start == start and data.destination == destination and is_equal_approx(data.heading_deg, direction):
				_presets.select(index)
				break
	_dirty = false
	_emit_locations()


func departure_choices() -> OptionButton:
	return _presets


func departure_heading() -> SpinBox:
	return _heading


func _set_special_presets() -> void:
	if _first_special < 0:
		return
	if _presets.selected >= _first_special:
		_presets.select(0)
	while _presets.item_count > _first_special:
		_presets.remove_item(_presets.item_count - 1)
	for entry in _approaches:
		_presets.set_item_metadata(entry.item, entry.air if _family in ["phantom", "r6"] else entry.road)
	if _family == "nevaldi-nv001":
		for stage in _stages:
			_add_preset("%s · %.3f km timed" % [stage.name, stage.length_m / 1000.0],
				stage.start, stage.destination, stage.heading_deg, "road")
	elif _family in ["phantom", "r6"]:
		for deck in _decks:
			_add_preset(deck.name + " · VTOL deck", deck.start, deck.destination, deck.heading_deg, "vtol")
	_sync_deck()


func _special_selected() -> bool:
	return _first_special > 0 and _presets.selected >= _first_special and _presets.selected != _last_stop


func preview_ignores_scenery(point: Array) -> bool:
	# The selector may be previewing another aircraft while the current
	# panel still shows the previous vehicle. Compare the requested XY.
	if point.size() == 2:
		for deck in _decks:
			if Vector2(point[0], point[1]).distance_to(Vector2(deck.start[0], deck.start[1])) < 0.01:
				return false
	return _ignore.button_pressed


func on_cargo_deck() -> bool:
	return _deck_selected


func _sync_deck() -> void:
	# Changing only the bearing makes the picker custom, but does not move
	# the aircraft off the deck. Compare within the centimetre readout.
	var on_deck := false
	if _family in ["phantom", "r6"]:
		var xy := Vector2(_fields[0].value, _fields[1].value)
		for deck in _decks:
			if xy.distance_to(Vector2(deck.start[0], deck.start[1])) < 0.01:
				on_deck = true
				break
	if _deck_selected != on_deck:
		if on_deck:
			_ignore_before_deck = _ignore.button_pressed
		_ignore.set_pressed_no_signal(false if on_deck else _ignore_before_deck)
		_ignore.text = "Deck requires scenery collisions" if on_deck else "Ignore scenery collisions"
		_deck_selected = on_deck
	_ignore.disabled = _presets.disabled or on_deck


func route() -> Dictionary:
	if not _dirty:
		return {}
	var selected := maxi(0, _presets.selected)
	if _special_selected():
		var draft := departure_draft()
		draft.destination = [_fields[2].value, _fields[3].value]
		draft.name = _presets.get_item_text(selected)
		return draft
	if selected == _last_stop and _last_stop > 0:
		var saved: Dictionary = _presets.get_selected_metadata()
		return {"start": saved.start, "destination": [_fields[2].value, _fields[3].value],
			"heading_deg": saved.heading_deg, "name": _presets.get_item_text(selected),
			"position_sha256": saved.position_sha256}
	return {"start": [_fields[0].value, _fields[1].value], "destination": [_fields[2].value, _fields[3].value],
		"heading_deg": _heading.value, "name": _presets.get_item_text(selected)}


func set_editable(enabled: bool) -> void:
	_presets.disabled = not enabled or _placement_access == "locked"
	height_offset.visible = _free_site and _allow_height and _placement_access == "free"
	height_offset.editable = (enabled or _live_draft) and _allow_height
	_sites.disabled = not enabled or _sites.item_count == 0
	_heading.editable = (enabled or _live_draft) and _placement_access == "free" and (_free_site or _family != "harpie")
	_heading_slider.editable = _heading.editable
	for button in _cardinals:
		button.disabled = not _heading.editable
	_ignore.disabled = not enabled or _deck_selected
	_landing_precision.editable = enabled
	_authority.disabled = not enabled or not _allow_ai
	_time_scale.disabled = not enabled
	for field in [_r6_rpm, _r6_gear, _r6_atmosphere]:
		field.disabled = not enabled
	for field in [_r6_fuel, _r6_power, _r6_assist] + _r6_wind:
		field.editable = enabled
	for i in _fields.size():
		_fields[i].editable = enabled and (i >= 2 or _placement_access == "free") and (i >= 2 or _free_site or _family != "harpie")
	_show_alignment()


func mount_launch(card: Control) -> void:
	for widget in [_preset_label, _presets, _sites, record_engineering, launch_row]:
		widget.reparent(card)


func set_family(family: String) -> void:
	if _family == family:
		return
	if not _showing_live_pilot and not _family.is_empty():
		_pilot_drafts[_family] = _authority.selected
	var initial: int = _authority.selected if _family == "unselected" else 0
	_authority.select(_pilot_drafts.get(family, initial))
	_showing_live_pilot = false
	_family = family
	_offer_last_stop(null)
	_set_special_presets()
	record_engineering.button_pressed = false
	record_engineering.visible = family in ["r6", "phantom"]
	var aircraft := family in ["unselected", "phantom", "r6"]
	_preset_label.text = "Start location" if aircraft else "Ricochet · start location"
	if family in ["habilis", "nevaldi-nv001"]:
		_preset_label.text = "Start location"
	_preset_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_presets.visible = aircraft or family == "nevaldi-nv001"
	_sites.visible = family == "harpie"
	_refresh_launch_controls()
	for control in _flight_options:
		control.visible = aircraft
	heading_controls.visible = family in ["phantom", "r6", "harpie", "ricochet", "habilis", "nevaldi-nv001"]
	_r6_fields.visible = family == "r6"
	set_editable(not _presets.disabled)


func _refresh_launch_controls() -> void:
	if _family == "harpie":
		_preset_label.text = "Harpie · start location" if _free_site else "Harpie · map A selects the nearest ledge"
	var adjustable := _free_site or _family != "harpie"
	_heading_label.text = "Heading" if adjustable else "Ledge heading"
	_heading_slider.visible = adjustable
	_cardinals.front().get_parent().visible = adjustable


func show_pilot(view: Dictionary, can_start: bool) -> void:
	# A retained flight can be restarted even when map placement is locked.
	# A live pilot change never rewrites the next mission's selection.
	var active: bool = view.get("active", false)
	if not active:
		_offer_last_stop(view.get("last_position"))
	var position_enabled: bool = view.get("position_enabled", false)
	if _free_site:
		record_engineering.visible = _allow_recording and not active and _family != "unselected"
		record_engineering.tooltip_text = "Next run only. Live instruments and pilot handover work with recording off."
		record_engineering.disabled = not can_start
		_authority.disabled = active or not can_start or not _allow_ai
		if active != _showing_live_pilot:
			if active:
				_pilot_drafts[_family] = _authority.selected
			else:
				_authority.select(_pilot_drafts.get(_family, 0) if _allow_ai else 0)
		if active:
			_authority.select(1 if view.get("authority") == "colin" else 0)
		_showing_live_pilot = active
		return
	var coastal: bool = _family in ["harpie", "ricochet"] and view.get("recording_optional") == true
	if coastal:
		record_engineering.tooltip_text = "Next run only. Save telemetry and pilot decisions. Off keeps live instruments and handovers." + (" End still saves the fleet." if _family == "ricochet" else "")
	elif position_enabled:
		record_engineering.tooltip_text = "Off saves only the last safe position at End, Restart, vehicle change or clean exit. Turn on for one flight with full telemetry and replay. Changing pilot keeps your recording choice."
	else:
		record_engineering.tooltip_text = "Next run only. Save full inputs, observations and solver telemetry. Leave off for lightweight saves and replay points."
	# An ended Harpie first prepares a new departure without launching.
	var preparing: bool = _family == "harpie" and view.get("stage") == "ended"
	record_engineering.visible = not active and not preparing and (coastal or _family in ["r6", "phantom"]) and OS.get_environment("VTX_RECORDING_PROFILE") == "compact"
	record_engineering.disabled = not can_start or (not coastal and not position_enabled and _authority.selected == 1)
	if not coastal and not position_enabled and _authority.selected == 1:
		record_engineering.text = "Colin · full recording"
	elif record_engineering.text != "Record engineering telemetry":
		record_engineering.text = "Record engineering telemetry"
	_authority.disabled = active or not can_start or _family in ["habilis", "nevaldi-nv001"]
	if active:
		if not _showing_live_pilot:
			_pilot_drafts[_family] = _authority.selected
		var actual := 1 if view.get("authority") == "colin" else 0
		if _authority.selected != actual:
			_authority.select(actual)
	elif _showing_live_pilot:
		_authority.select(_pilot_drafts.get(_family, 0))
	_showing_live_pilot = active


func _offer_last_stop(point: Variant) -> void:
	# Update the last item only. An existing custom departure always wins until selected.
	var variant := "phantom-a10d" if _family == "phantom" else "r6" if _family == "r6" else ""
	var valid: bool = not variant.is_empty() and point is Dictionary and point.get("variant") == variant \
		and point.get("xy_m") is Array and point.xy_m.size() == 2 and _finite(point.xy_m[0]) \
		and _finite(point.xy_m[1]) and _finite(point.get("heading_deg")) and point.get("configuration") is String
	if _last_stop > 0:
		var data: Dictionary = _presets.get_item_metadata(_last_stop)
		if valid and data.position_sha256 == point.get("position_sha256") and data.start == point.xy_m and data.heading_deg == point.heading_deg and data.configuration == point.configuration:
			return
		if _presets.selected == _last_stop:
			_presets.select(0)
		_presets.remove_item(_last_stop)
		_last_stop = -1
	if valid and _presets.item_count > 0:
		_last_stop = _presets.item_count
		_add_preset("Last safe position", point.xy_m, [_fields[2].value, _fields[3].value], point.heading_deg, point.configuration)
		var metadata: Dictionary = _presets.get_item_metadata(_last_stop)
		metadata.position_sha256 = point.get("position_sha256")
		_presets.set_item_metadata(_last_stop, metadata)


func set_release_sites(sites: Array) -> void:
	_sites.clear()
	for site: Variant in sites:
		if not site is Dictionary or not site.get("name") is String:
			continue
		var point: Variant = site.get("departure")
		var bearing: Variant = site.get("departure_heading_deg")
		if not point is Array or point.size() != 2 or not _finite(point[0]) or not _finite(point[1]) or not _finite(bearing):
			continue
		var title: String = site.name
		if _finite(site.get("altitude_m")):
			title += " · %.0f m" % site.altitude_m
		_sites.add_item(title)
		_sites.set_item_metadata(_sites.item_count - 1, site)
	_sites.disabled = _presets.disabled or _sites.item_count == 0
	if _free_site and _family == "harpie":
		_sync_site(Vector2(_fields[0].value, _fields[1].value))


func mount_placement_error(panel: Control, index: int) -> void:
	# Keep rejections visible beside both the docked and expanded map.
	_placement_error.reparent(panel)
	panel.move_child(_placement_error, index)


func show_placement_error(message: String) -> void:
	_placement_error.text = message
	_placement_error.visible = not message.is_empty()


static func _finite(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)


func _nearest_site(point: Vector2) -> int:
	var closest := -1
	var distance := INF
	for i in _sites.item_count:
		var xy: Array = _sites.get_item_metadata(i).departure
		var d := point.distance_squared_to(Vector2(xy[0], xy[1]))
		if d < distance:
			closest = i
			distance = d
	return closest


func _sync_site(point: Vector2) -> void:
	var index := _nearest_site(point)
	if _free_site and index >= 0:
		var xy: Array = _sites.get_item_metadata(index).departure
		if absf(xy[0] - point.x) > .0051 or absf(xy[1] - point.y) > .0051:
			index = -1
	_sites.select(index)
	if index < 0 and _free_site:
		_sites.text = "Custom launch point"


func _choose_site(index: int) -> void:
	if _family != "harpie" or _sites.disabled or index < 0 or index >= _sites.item_count:
		return
	var site: Dictionary = _sites.get_item_metadata(index)
	_sites.select(index)
	_set_coordinates(site.departure, [_fields[2].value, _fields[3].value], site.departure_heading_deg)
	_mark_custom(0.0)


func airport_bay(survey: Dictionary) -> Dictionary:
	for pad: Dictionary in survey.get("airfield", {}).get("pads", []):
		if pad.code == "W1":
			return {"start": [float(pad.x), float(pad.y)], "heading_deg": 0.0, "start_configuration": "vtol"}
	return {}


func departure_draft() -> Dictionary:
	if _special_selected():
		var data: Dictionary = _presets.get_selected_metadata()
		return {"start": data.start, "heading_deg": data.heading_deg}
	if _last_stop > 0 and _presets.selected == _last_stop:
		var saved: Dictionary = _presets.get_selected_metadata()
		return {"start": saved.start, "heading_deg": saved.heading_deg, "position_sha256": saved.position_sha256}
	if _family == "harpie" and _sites.selected >= 0:
		# The ledge survey has finer resolution than the two decimal readout.
		return {"start": _sites.get_selected_metadata().departure, "heading_deg": _heading.value}
	return {"start": [_fields[0].value, _fields[1].value], "heading_deg": _heading.value}


func visible_heading() -> Variant:
	return _heading.value if heading_controls.visible and not _presets.disabled else null


func restore_departure(position: Array, heading: Variant) -> void:
	if _presets.item_count == 0 or position.size() < 2:
		return
	if _family == "harpie":
		_sync_site(Vector2(position[0], position[1]))
	var direction := float(heading) if heading is int or heading is float else _heading.value
	if _special_selected() or (_last_stop > 0 and _presets.selected == _last_stop):
		var saved: Dictionary = _presets.get_selected_metadata()
		if absf(position[0] - saved.start[0]) < 0.002 and absf(position[1] - saved.start[1]) < 0.002 \
				and absf(direction - saved.heading_deg) < 0.0001:
			return
	if absf(_fields[0].value - position[0]) <= 0.005 and absf(_fields[1].value - position[1]) <= 0.005 \
			and absf(_heading.value - direction) <= 0.05:
		return
	_set_coordinates(position, [_fields[2].value, _fields[3].value], direction)
	_presets.select(0)
	for index in range(1, _presets.item_count):
		var data: Dictionary = _presets.get_item_metadata(index)
		# The picker describes A. Keep an independently chosen B intact.
		if Vector2(data.start[0], data.start[1]).distance_to(Vector2(position[0], position[1])) < 0.01 and is_equal_approx(data.heading_deg, direction):
			_presets.select(index)
			break
	_dirty = true
	_emit_locations()


func mission_options() -> Dictionary:
	var precise := _landing_precision.text.strip_edges()
	var result := {"ignore_scenery_collisions": _ignore.button_pressed,
		"landing_precision_m": precise.to_float() if precise.is_valid_float() and precise.to_float() >= 0.01 else null,
		"authority": _authority.get_selected_metadata(), "time_scale": _time_scale.get_selected_metadata()}
	if _free_site:
		result.engineering_recording = false
		result.height_offset_m = height_offset.value if _allow_height else 0.0
	if record_engineering.visible and record_engineering.button_pressed:
		result.engineering_recording = true
	if _r6_fields.visible:
		result.merge({"fuel_kg": _r6_fuel.value, "reference_rpm": _r6_rpm.get_selected_metadata(),
			"stability_assist": _r6_assist.value / 100.0,
			"engine_power_limit_kw": _r6_power.value, "gear_variant": _r6_gear.get_selected_metadata(),
			"atmosphere_model": _r6_atmosphere.get_selected_metadata(),
			"wind_world_mps": [_r6_wind[0].value, _r6_wind[1].value, _r6_wind[2].value]})
	return result


func place_on_scene(point: Vector2) -> void:
	# A scene pick explicitly requests visible geometry, including rooftops.
	set_map_point(true,point)
	if _family in ["phantom","r6"]:
		_ignore.set_pressed_no_signal(false)


func set_map_point(departure: bool, point: Vector2) -> void:
	if (departure and _placement_access != "free") or (_presets.disabled and not (_live_draft and departure)) or not point.is_finite():
		return
	if departure and _family == "harpie" and not _free_site:
		_choose_site(_nearest_site(point))
		return
	var index := 0 if departure else 2
	_assigned = true
	_fields[index].value = point.x
	_fields[index + 1].value = point.y
	_assigned = false
	_mark_custom(0.0, departure)


func _make_coordinates(title: String) -> void:
	_label(title + " (m)")
	var coordinates := GridContainer.new()
	coordinates.columns = 2
	coordinates.add_theme_constant_override("h_separation", 6)
	add_child(coordinates)
	for axis: String in ["East", "North"]:
		var caption := Label.new()
		caption.text = axis
		caption.add_theme_font_size_override("font_size", 11)
		coordinates.add_child(caption)
		var coordinate := SpinBox.new()
		coordinate.add_theme_font_size_override("font_size", 12)
		coordinate.get_line_edit().add_theme_font_override("font", InstrumentStyle.READOUT)
		coordinate.get_line_edit().add_theme_font_size_override("font_size", 12)
		coordinate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		coordinate.step = 0.01
		coordinate.tooltip_text = "%s %s in metres" % [title, axis.to_lower()]
		coordinate.value_changed.connect(_mark_custom.bind(_fields.size() < 2))
		coordinates.add_child(coordinate)
		_fields.append(coordinate)


func _label(title: String) -> Label:
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", InstrumentStyle.MUTED)
	add_child(label)
	return label


func _add_launch_options() -> void:
	_ignore.text = "Ignore scenery collisions"
	_ignore.focus_mode = Control.FOCUS_NONE
	_ignore.add_theme_font_size_override("font_size", 11)
	add_child(_ignore)
	_flight_options.append(_ignore)
	_flight_options.append(_label("Landing precision (m)"))
	_landing_precision.placeholder_text = "Not specified"
	add_child(_landing_precision)
	_flight_options.append(_landing_precision)
	add_child(_r6_fields)
	_r6_fields.hide()
	_r6_rpm = _option(_r6_fields, "Drive", [["P0-V4 · 800 rpm", 800], ["Proposal · 1200 rpm", 1200]], 1)
	_r6_fuel = _number(_r6_fields, "Initial fuel (kg)", 1.0, 110.0, 0.5, 10.0)
	_r6_power = _number(_r6_fields, "Engine shaft limit (kW)", 10.0, 469.8, 0.1, 300.0)
	_r6_assist = _number(_r6_fields, "Stability assistance (%)", 0.0, 100.0, 5.0, 0.0)
	_r6_gear = _option(_r6_fields, "Suspension", [["Baseline", "baseline"], ["Critical damping", "critical-damping-proposal"]], 1)
	_r6_atmosphere = _option(_r6_fields, "Atmosphere", [["Constant sea-level density", "constant"], ["Standard atmosphere by altitude", "isa"]], 0)
	for direction: String in ["East", "North", "Up"]:
		_r6_wind.append(_number(_r6_fields, "Wind %s (m/s)" % direction.to_lower(), -1000.0, 1000.0, 0.1, 0.0))
	_authority = _option(self, "Pilot", [["Manual operator", "manual"], ["Colin · AI pilot", "colin"]], 0, _authority)
	_authority.tooltip_text = "Colin uses the external pilot connection. You can take control from the toolbar."
	var scales: Array = []
	for value: float in [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 0.05, 0.02, 0.01]:
		scales.append(["1× real time" if value == 1.0 else str(value) + "×", value])
	_time_scale = _option(self, "Simulation speed", scales, 9, _time_scale)
	_flight_options.append(get_child(_time_scale.get_index() - 1) as Control)
	_flight_options.append(_time_scale)


static func _option(host: Container, title: String, options: Array, selected: int, control := OptionButton.new()) -> OptionButton:
	var caption := Label.new()
	caption.text = title
	caption.add_theme_font_size_override("font_size", 11)
	host.add_child(caption)
	control.fit_to_longest_item = false
	control.focus_mode = Control.FOCUS_NONE
	for entry: Array in options:
		control.add_item(entry[0])
		control.set_item_metadata(control.item_count - 1, entry[1])
	control.select(selected)
	host.add_child(control)
	return control


static func _number(host: Container, title: String, lower: float, upper: float, step: float, initial: float) -> SpinBox:
	var caption := Label.new()
	caption.text = title
	caption.add_theme_font_size_override("font_size", 11)
	host.add_child(caption)
	var control := SpinBox.new()
	control.min_value = lower
	control.max_value = upper
	control.step = step
	control.value = initial
	host.add_child(control)
	return control


func _add_preset(title: String, start: Variant, destination: Variant, heading: Variant, configuration: String) -> void:
	if not start is Array or start.size() != 2 or not destination is Array or destination.size() != 2 or not (heading is float or heading is int):
		return
	_presets.add_item(title)
	_presets.set_item_metadata(_presets.item_count - 1, {"start": start, "destination": destination,
		"heading_deg": float(heading), "configuration": configuration})


func _choose_preset(index: int) -> void:
	height_offset.set_value_no_signal(0.0)
	if _presets.disabled:
		return
	if index > 0:
		var data: Dictionary = _presets.get_item_metadata(index)
		# A deck is a departure only. Do not target the next enclosed road lane.
		var keep_b := index == _last_stop or (_special_selected() and _family in ["phantom", "r6"])
		var destination: Array = [_fields[2].value, _fields[3].value] if keep_b else data.destination
		_set_coordinates(data.start, destination, data.heading_deg)
		if not data.configuration.is_empty():
			configuration_suggested.emit(data.configuration)
	_dirty = true
	_emit_locations()
	if index > 0:
		departure_edited.emit()


func _set_coordinates(start: Array, destination: Array, direction: float) -> void:
	_assigned = true
	for index in 2:
		_fields[index].value = float(start[index])
		_fields[index + 2].value = float(destination[index])
	_heading.value = direction
	_assigned = false


func _mark_custom(_value: float, departure := true) -> void:
	if not _assigned and (not _presets.disabled or _live_draft):
		if departure and _family == "harpie" and _free_site:
			_sync_site(Vector2(_fields[0].value, _fields[1].value))
		if departure or not (_special_selected() or _presets.selected == _last_stop):
			_presets.select(0)
		_dirty = true
		_emit_locations()
		if departure:
			departure_edited.emit()


func _emit_locations() -> void:
	_sync_deck()
	_show_alignment()
	locations_changed.emit(departure_draft().start if _special_selected() or (_last_stop > 0 and _presets.selected == _last_stop) \
		else [_fields[0].value, _fields[1].value], [_fields[2].value, _fields[3].value])
