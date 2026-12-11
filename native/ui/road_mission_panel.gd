extends VBoxContainer
## Accepted Road departure presets, custom A/B coordinates and heading.

signal configuration_suggested(configuration: String)
signal locations_changed(start: Array, destination: Array)

var launch_row := HFlowContainer.new()
var _presets := OptionButton.new()
var _fields: Array[SpinBox] = []
var _heading := SpinBox.new()
var _heading_caption: Label
var _ignore := CheckButton.new()
var _landing_precision := LineEdit.new()
var _authority := OptionButton.new()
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
	add_theme_constant_override("separation", 6)
	_label("Departure preset")
	_presets.focus_mode = Control.FOCUS_NONE
	_presets.fit_to_longest_item = false
	_presets.item_selected.connect(_choose_preset)
	add_child(_presets)
	_make_coordinates("Departure A")
	_make_coordinates("Destination B")
	_heading_caption = _label("Departure heading")
	_heading.max_value = 359.9
	_heading.step = 0.1
	_heading.suffix = "°"
	_heading.value_changed.connect(_mark_custom)
	add_child(_heading)
	_add_launch_options()
	launch_row.add_theme_constant_override("h_separation", 4)
	add_child(launch_row)
	set_editable(false)


func configure(world: Dictionary, scenario: Dictionary) -> void:
	var span := maxf(4000.0, float(world.get("half_m", 0.0)))
	for control in _fields:
		control.min_value = -span
		control.max_value = span
	var start: Array = scenario.get("departure", world.get("default_departure", []))
	var destination: Array = scenario.get("destination", world.get("default_destination", []))
	var direction := float(scenario.get("start_heading_deg", 90.0))
	_presets.clear()
	_presets.add_item("Custom point")
	_add_preset("Runway west start", world.get("default_departure"), world.get("default_destination"), 90.0, "")
	var survey: Dictionary = world.get("vaderland", {})
	var proving: Dictionary = survey.get("proving_loop", {})
	_add_preset("Proving Apron · Grand Loop", proving.get("start"), proving.get("finish"), proving.get("start_heading_deg"), "road")
	for route: Dictionary in survey.get("cathedral_speedway", {}).get("routes", []):
		if route.get("startable", false):
			_add_preset("Cathedral Speedway · " + str(route.get("name", "")), route.get("start"), route.get("destination"), route.get("heading_deg"), "road")
	var cirque: Dictionary = survey.get("cirque_stage", {})
	var ledge: Array = cirque.get("ledge", {}).get("center", [])
	_add_preset("Northwest Cirque · ledge to dry finish", ledge.slice(0, 2), cirque.get("dry_finish"), 141.0, "vtol")
	if start.size() == 2 and destination.size() == 2:
		_set_coordinates(start, destination, direction)
		for index in range(1, _presets.item_count):
			var data: Dictionary = _presets.get_item_metadata(index)
			if data.start == start and data.destination == destination and is_equal_approx(data.heading_deg, direction):
				_presets.select(index)
				break
	_dirty = false
	_emit_locations()


func route() -> Dictionary:
	if not _dirty:
		return {}
	var selected := maxi(0, _presets.selected)
	return {"start": [_fields[0].value, _fields[1].value], "destination": [_fields[2].value, _fields[3].value],
		"heading_deg": _heading.value, "name": _presets.get_item_text(selected)}


func set_editable(enabled: bool) -> void:
	_presets.disabled = not enabled
	_heading.editable = enabled
	_ignore.disabled = not enabled
	_landing_precision.editable = enabled
	_authority.disabled = not enabled
	_time_scale.disabled = not enabled
	for field in [_r6_rpm, _r6_gear, _r6_atmosphere]:
		field.disabled = not enabled
	for field in [_r6_fuel, _r6_power, _r6_assist] + _r6_wind:
		field.editable = enabled
	for control in _fields:
		control.editable = enabled


func set_family(family: String) -> void:
	var plans_route := family in ["unselected", "phantom", "r6"]
	for child in get_children():
		if child is Control and child != launch_row:
			child.visible = plans_route
	_heading.visible = family == "phantom"
	_heading_caption.visible = _heading.visible
	_r6_fields.visible = family == "r6"


func departure_draft() -> Dictionary:
	return {"start": [_fields[0].value, _fields[1].value], "heading_deg": _heading.value}


func mission_options() -> Dictionary:
	var precise := _landing_precision.text.strip_edges()
	var result := {"ignore_scenery_collisions": _ignore.button_pressed,
		"landing_precision_m": precise.to_float() if precise.is_valid_float() and precise.to_float() >= 0.01 else null,
		"authority": _authority.get_selected_metadata(), "time_scale": _time_scale.get_selected_metadata()}
	if _r6_fields.visible:
		result.merge({"fuel_kg": _r6_fuel.value, "reference_rpm": _r6_rpm.get_selected_metadata(),
			"stability_assist": _r6_assist.value / 100.0,
			"engine_power_limit_kw": _r6_power.value, "gear_variant": _r6_gear.get_selected_metadata(),
			"atmosphere_model": _r6_atmosphere.get_selected_metadata(),
			"wind_world_mps": [_r6_wind[0].value, _r6_wind[1].value, _r6_wind[2].value]})
	return result


func set_map_point(departure: bool, point: Vector2) -> void:
	if _presets.disabled:
		return
	var index := 0 if departure else 2
	_fields[index].value = point.x
	_fields[index + 1].value = point.y
	_mark_custom(0.0)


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
		coordinate.get_line_edit().add_theme_font_size_override("font_size", 12)
		coordinate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		coordinate.step = 0.01
		coordinate.tooltip_text = "%s %s in metres" % [title, axis.to_lower()]
		coordinate.value_changed.connect(_mark_custom)
		coordinates.add_child(coordinate)
		_fields.append(coordinate)


func _label(title: String) -> Label:
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", Color("#a2aea9"))
	add_child(label)
	return label


func _add_launch_options() -> void:
	_ignore.text = "Ignore scenery collisions"
	_ignore.focus_mode = Control.FOCUS_NONE
	_ignore.add_theme_font_size_override("font_size", 11)
	add_child(_ignore)
	_label("Landing precision (m)")
	_landing_precision.placeholder_text = "Not specified"
	add_child(_landing_precision)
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
	_authority = _option(self, "Pilot", [["Manual operator", "manual"], ["Colin · live external controls", "colin"]], 0, _authority)
	var scales: Array = []
	for value: float in [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 0.05, 0.02, 0.01]:
		scales.append(["1× real time" if value == 1.0 else str(value) + "×", value])
	_time_scale = _option(self, "Simulation speed", scales, 9, _time_scale)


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
	if index > 0:
		var data: Dictionary = _presets.get_item_metadata(index)
		_set_coordinates(data.start, data.destination, data.heading_deg)
		if not data.configuration.is_empty():
			configuration_suggested.emit(data.configuration)
	_dirty = true
	_emit_locations()


func _set_coordinates(start: Array, destination: Array, direction: float) -> void:
	_assigned = true
	for index in 2:
		_fields[index].value = float(start[index])
		_fields[index + 2].value = float(destination[index])
	_heading.value = direction
	_assigned = false


func _mark_custom(_value: float) -> void:
	if not _assigned:
		_presets.select(0)
		_dirty = true
		_emit_locations()


func _emit_locations() -> void:
	locations_changed.emit([_fields[0].value, _fields[1].value], [_fields[2].value, _fields[3].value])
