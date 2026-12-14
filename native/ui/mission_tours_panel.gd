extends VBoxContainer
## One request per click. Only the confirmed session determines who's aboard.

signal requested(family: String, mode: String)
signal cancel_preparation
var cancel := Button.new()

const Style = preload("res://ui/road_instrument_style.gd")
const VEHICLES := {
	"phantom": "Phantom A10-D",
	"r6": "Argon R6",
	"harpie": "Harpie",
	"ricochet": "Ricochet RC-01",
}

var _rows := {}
var _heading := Label.new()
var _notice := Label.new()


func _init() -> void:
	name = "MissionToursPanel"
	add_theme_constant_override("separation", 2)
	_heading.text = "Missions"
	_heading.add_theme_font_override("font", Style.DISPLAY)
	_heading.add_theme_font_size_override("font_size", 13)
	_heading.add_theme_color_override("font_color", Style.COMMAND)
	add_child(_heading)
	for family: String in VEHICLES:
		var row := HBoxContainer.new()
		row.name = family.capitalize()
		row.add_theme_constant_override("separation", 3)
		add_child(row)
		var label := Label.new()
		label.text = VEHICLES[family]
		label.tooltip_text = "Ricochet RC-01 · Lantern Marina" if family == "ricochet" else label.text
		label.mouse_filter = Control.MOUSE_FILTER_PASS
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.add_theme_font_override("font", Style.MEDIUM)
		label.add_theme_font_size_override("font_size", 11)
		var full_name: String = VEHICLES[family]
		var full_width := Style.MEDIUM.get_string_size(full_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		var compact := full_name.get_slice(" ", 0)
		label.resized.connect(func() -> void:
			label.text = full_name if label.size.x >= full_width else compact)
		row.add_child(label)
		var ride := _button(row, family, "ride", "Ride", 38.0)
		var control := _button(row, family, "control", "Take control", 76.0)
		var leave := _button(row, family, "leave", "Leave", 43.0)
		_rows[family] = {"label": label, "ride": ride, "control": control, "leave": leave}
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice.add_theme_font_override("font", Style.BODY)
	_notice.add_theme_font_size_override("font_size", 11)
	_notice.add_theme_color_override("font_color", Style.MUTED)
	add_child(_notice)
	cancel.text = "Cancel tour loading"
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.hide()
	cancel.pressed.connect(func() -> void: cancel_preparation.emit())
	add_child(cancel)
	present({}, "", "", false)


func _button(row: HBoxContainer, family: String, mode: String, caption: String, width: float) -> Button:
	var button := Button.new()
	button.name = mode.capitalize()
	button.text = caption
	button.custom_minimum_size = Vector2(width, 23.0)
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_override("font", Style.MEDIUM)
	button.add_theme_font_size_override("font_size", 11)
	Style.style_key(button)
	button.add_theme_color_override("font_disabled_color", Style.MUTED)
	match mode:
		"ride":
			button.tooltip_text = "Ride in the %s cockpit as a passenger" % VEHICLES[family]
		"control":
			button.tooltip_text = "Take control of the %s" % VEHICLES[family]
			button.add_theme_color_override("font_color", Style.FEEDBACK)
		"leave":
			button.tooltip_text = "Leave the %s mission" % VEHICLES[family]
			button.add_theme_color_override("font_color", Style.COMMAND)
	button.pressed.connect(func() -> void:
		if not button.disabled and button.visible:
			requested.emit(family, mode))
	row.add_child(button)
	return button


func select_vehicle(family: String) -> void:
	visible = family == "all" or _rows.has(family)
	for key: String in _rows:
		_rows[key].label.get_parent().visible = family == "all" or key == family


func present(views: Dictionary, active_family: String, mode: String, can_join: bool,
		can_leave: bool = true, reason: String = "") -> void:
	var aboard := not active_family.is_empty()
	var heading := "Live tour"
	if aboard:
		heading = "Missions · In control" if mode == "control" else "Missions · Passenger"
	if mode == "control" and views.get(active_family, {}).get("awaiting_input", false):
		heading = "Guided until first input"
	_heading.text = heading
	for family: String in _rows:
		var row: Dictionary = _rows[family]
		var selected := active_family == family
		var view: Variant = views.get(family)
		var ready: bool = can_join and view is Dictionary and view.get("vehicle_family") == family \
			and view.get("active", false) and not view.get("paused", false)
		var takeover := selected and mode == "ride"
		row.ride.visible = not selected
		row.control.visible = not selected or takeover
		row.leave.visible = selected
		row.ride.disabled = aboard or not can_join or (view is Dictionary and not view.get("can_ride", true))
		row.control.disabled = (aboard and not takeover) or not can_join or (takeover and not ready) or (view is Dictionary and not view.get("can_control", true))
		row.leave.disabled = not selected or not can_leave
		var color := Style.SELECTED if selected else (Style.INK if can_join and not aboard else Style.MUTED)
		if row.label.get_theme_color("font_color") != color:
			row.label.add_theme_color_override("font_color", color)
	_notice.text = reason
	_notice.visible = not reason.is_empty()
