extends VBoxContainer
## Phantom FBW targets and readbacks from Road's public/phantom-controls.js.

signal command_changed(patch: Dictionary)

const FlightActions = preload("res://flight/flight_actions.gd")
const InstrumentStyle = preload("road_instrument_style.gd")
const PrecisionAxis = preload("road_precision_axis.gd")
const BANKS := ["Flight", "Surfaces", "Wheels and brakes", "Pods and legs", "Boosters"]
const MODES := ["attitude", "rate_damping", "attitude_vs", "off"]
const MODE_NAMES := ["Direct collective", "Rate damping", "Vertical-speed hold", "Stability off"]
const VS_COLLECTIVE_GATE := 0.05
const CORNERS := ["Front left", "Front right", "Rear left", "Rear right"]
const FLIGHT_AXES := [
	["Collective", "collective", 0, 1, 0.01], ["VS target", "vertical_speed_m_s", -3, 3, 0.1],
	["Pitch", "pitch", -1, 1, 0.02], ["Roll", "roll", -1, 1, 0.02],
	["Yaw", "yaw", -1, 1, 0.01], ["Engine", "engine", 0, 1, 0.05],
]
const COCKPIT_AXES := ["pitch", "roll", "yaw", "aileron_trim_deg", "vertical_speed_m_s", "collective"]
const ARM_POSITIONS := {"aileron_trim_deg": "aileron_deg", "flap_deg": "flap_deg",
	"canard_pitch_deg": "canard_pitch_deg", "pod_tilt_deg": "pod_tilt_deg", "leg_extension_m": "leg_extension_m"}

var _ecu := VBoxContainer.new()
var switch_host := VBoxContainer.new()
var _ecu_axes := GridContainer.new()
var _ecu_header := BoxContainer.new()
var _ecu_manual := VBoxContainer.new()
var _ecu_speed := VBoxContainer.new()
var _ecu_title: Label
var _ecu_editable := true
var _direct_lift := Button.new()
var _collective_name: Label
var _collective: HSlider
var _collective_input: PrecisionAxis
var _vertical_speed: HSlider
var _collective_feedback: Label
var _ecu_state: Label
var _banks: Array[GridContainer] = []
var _rows: Array[Dictionary] = []
var _mode := OptionButton.new()
var _engage := Button.new()
var _actions := GridContainer.new()
var _buttons := {}
var _deck: Control
var _flap_warning := Label.new()
var _view: Dictionary = {}
var _held: Dictionary = {}
var _enabled := false


func update_view(view: Dictionary, held: Dictionary, enabled: bool) -> void:
	var active := enabled and FlightActions.manual_flight(view)
	if _collective_name == null:
		_build()
	elif is_same(view, _view) and _enabled == active and held == _held:
		return
	_view = view
	# The sliders show pending operator targets; feedback uses the raw snapshot.
	var applied: Dictionary = view.get("rendering_truth", {}).get("command", {})
	_held = applied.duplicate()
	_held.merge(held, true)
	_enabled = active
	_refresh_bank()


func _build() -> void:
	add_theme_constant_override("separation", 2)
	_build_ecu()
	var heading := _label("PHANTOM A10-D · LIVE CONTROLS")
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	heading.add_theme_color_override("font_color", InstrumentStyle.COMMAND)
	add_child(heading)
	move_child(heading, 0)
	heading.add_theme_font_size_override("font_size", 11)
	for title: String in BANKS:
		var bank := GridContainer.new()
		bank.columns = 2
		bank.add_theme_constant_override("h_separation", 8)
		bank.add_theme_constant_override("v_separation", 2)
		add_child(bank)
		_banks.append(bank)
		if title == "Flight":
			_build_mode_and_switches()
		if title == "Surfaces":
			_flap_warning.add_theme_font_override("font", InstrumentStyle.MEDIUM)
			_flap_warning.add_theme_font_size_override("font_size", 11)
			_flap_warning.add_theme_color_override("font_color", Color("#ffcf7b"))
			_flap_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			_flap_warning.hide()
			add_child(_flap_warning)
	for spec: Array in FLIGHT_AXES:
		_add_row(0, spec[0], spec[1], spec[2], spec[3], spec[4])
	# Same ordering and ranges as Road's public/phantom-controls.js.
	for side in 2:
		_add_row(0, "Front %s surface" % ["L" if side == 0 else "R"], "canard_pitch_deg", -20, 25, 1, side, 2)
	for spec: Array in [["aileron", "aileron_trim_deg", -20, 20], ["flap", "flap_deg", -5, 35], ["canard", "canard_pitch_deg", -20, 25]]:
		for side in 2:
			_add_row(1, ("Left " if side == 0 else "Right ") + spec[0], spec[1], spec[2], spec[3], 1, side, 2)
	for i in 4:
		var bank := 2 if i < 2 else 3
		_add_row(bank, CORNERS[i] + " wheel drive", "wheel_drive", -1, 1, 0.01, i, 4)
		_add_row(bank, CORNERS[i] + " brake", "brake", 0, 1, 0.01, i, 4)
		_add_row(bank, CORNERS[i] + " pod tilt", "pod_tilt_deg", 0, 90, 1, i, 4)
		_add_row(bank, CORNERS[i] + " leg extension", "leg_extension_m", 0, 0.52, 0.01, i, 4)
	for side in 2:
		_add_row(4, "Left booster" if side == 0 else "Right booster", "booster_throttle", 0, 1, 0.01, side, 2)
	_add_row(4, "Steer / yaw", "yaw", -1, 1, 0.01)
	_ecu.hide()


func _build_mode_and_switches() -> void:
	var mode_row := HBoxContainer.new()
	add_child(mode_row)
	mode_row.add_child(_label("Mode"))
	_mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for caption: String in MODE_NAMES:
		_mode.add_item(caption)
	_mode.item_selected.connect(func(index: int) -> void:
		if _enabled and _ecu_editable and not _mode.disabled and _mode.is_visible_in_tree() and index >= 0 and index < MODES.size():
			_send({"stability_mode": MODES[index]}))
	mode_row.add_child(_mode)
	_actions.columns = 4
	_actions.add_theme_constant_override("h_separation", 3)
	_actions.add_theme_constant_override("v_separation", 3)
	add_child(_actions)
	for caption: String in ["Take", "Direct", "Pods", "Legs", "Brakes", "Wings", "Canards", "Air brake"]:
		var button := _engage if caption == "Take" else Button.new()
		button.text = caption
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 10)
		button.add_theme_font_override("font", InstrumentStyle.MEDIUM)
		for state: String in ["normal", "disabled", "hover", "pressed"]:
			var face := InstrumentStyle.inset(InstrumentStyle.FIELD if state in ["normal","disabled"] else InstrumentStyle.ACTIVE)
			face.set_border_width_all(1)
			face.set_content_margin_all(2)
			button.add_theme_stylebox_override(state, face)
		_actions.add_child(button)
		_buttons[caption] = button
		button.pressed.connect(_side_button.bind(caption))
	switch_host.name = "AircraftConfigurationSwitches"
	add_child(switch_host)


func _side_button(caption: String) -> void:
	if not _enabled or not is_instance_valid(_deck) or not _actions.is_visible_in_tree() or _buttons[caption].disabled:
		return
	if caption == "Take":
		_deck._take.pressed.emit()
	elif caption == "Direct":
		_request_direct_lift()
	else:
		_deck._switch(caption)
	sync_actions(_deck)


func sync_actions(deck: Control) -> void:
	if _buttons.is_empty():
		return
	_deck = deck
	var shown := deck.is_visible_in_tree()
	_actions.visible = shown
	switch_host.visible = not shown
	_engage.text = "Lock" if deck.engaged else "Take"
	_engage.disabled = not _enabled or deck._take.disabled
	_engage.tooltip_text = deck._take.text
	_buttons.Direct.disabled = not _enabled or not _ecu_editable
	_buttons.Direct.tooltip_text = _direct_lift.tooltip_text
	for key: String in deck._switches:
		var source: Button = deck._switches[key]
		var target: Button = _buttons[key]
		target.disabled = not _enabled or source.disabled
		target.tooltip_text = source.tooltip_text
		target.add_theme_color_override("font_color", InstrumentStyle.COMMAND if source.button_pressed else InstrumentStyle.INK)
	# Preserve the deck's V/S control if the entire right bank has been hidden.
	_ecu.visible = _ecu.get_parent() != self and not is_visible_in_tree()


func _build_ecu() -> void:
	_ecu.name = "FlightECU"
	_ecu.add_theme_constant_override("separation", 2)
	add_child(_ecu)
	_ecu_header.vertical = true
	_ecu.add_child(_ecu_header)
	_ecu_title = _label("Lift and vertical speed")
	_ecu_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ecu_title.add_theme_color_override("font_color", InstrumentStyle.SELECTED)
	_ecu_header.add_child(_ecu_title)
	_direct_lift.text = "Direct lift"
	_direct_lift.tooltip_text = "Take direct control of lift and release air-braking"
	_direct_lift.focus_mode = Control.FOCUS_NONE
	_direct_lift.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	InstrumentStyle.style_key(_direct_lift)
	_direct_lift.pressed.connect(_request_direct_lift)
	_ecu_header.add_child(_direct_lift)
	_ecu.add_child(_ecu_axes)
	for column: VBoxContainer in [_ecu_manual, _ecu_speed]:
		column.add_theme_constant_override("separation", 0)
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_ecu_axes.add_child(column)
	_collective_name = _label("Manual collective")
	_ecu_manual.add_child(_collective_name)
	_collective = _slider(0, 1, 0.01)
	_collective.value_changed.connect(func(value: float) -> void:
		if _enabled and _ecu_editable:
			_send({"collective": value}))
	_collective_input = _precision(_ecu_manual, _collective, "Collective", 0.1)
	_collective_feedback = _readout(_ecu_manual)
	_ecu_speed.add_child(_label("VS target"))
	_vertical_speed = _slider(-3, 3, 0.1)
	_vertical_speed.tooltip_text = "Command climb (+) or descent (−) in metres per second"
	_vertical_speed.value_changed.connect(_set_vertical_speed)
	var speed_input := _precision(_ecu_speed, _vertical_speed, "Vertical speed", 0.5, "m/s")
	speed_input.zero.pressed.connect(_request_v_s_hold)
	speed_input.exact.get_line_edit().text_submitted.connect(func(value: String) -> void:
		if value.is_valid_float() and value.to_float() == 0.0:
			_request_v_s_hold())
	_ecu_state = _readout(_ecu)


func mount_ecu(host: Container, editable: bool) -> void:
	if _collective_name == null:
		_build()
	var destination: Container = self if host == null else host
	if _ecu.get_parent() == destination and editable == _ecu_editable:
		return
	if _ecu.get_parent() != destination:
		_ecu.reparent(destination, false)
		_ecu_axes.columns = 1 if host == null else 2
		_ecu_header.vertical = host == null
		if host != null and host.has_method("mount_collective"):
			host.call("mount_collective", _collective_input)
			_ecu_title.hide()
			_ecu_manual.hide()
			_ecu_speed.reparent(_ecu_header, false)
			_ecu_axes.hide()
		elif _collective_input.get_parent() != _ecu_manual:
			_collective_input.set_readout_host(null)
			InstrumentStyle.style_axis(_collective_input.rail)
			_collective_input.reparent(_ecu_manual, false)
			_ecu_manual.move_child(_collective_input, 1)
			_ecu_speed.reparent(_ecu_axes, false)
			_ecu_manual.show()
			_ecu_axes.show()
			_ecu_title.show()
		if host == null:
			move_child(_ecu, 0)
	_ecu_editable = editable
	_refresh_bank()


func _request_direct_lift() -> void:
	if _enabled and _ecu_editable:
		var patch := FlightActions.configuration_patch("manual_collective", _view)
		if not patch.is_empty():
			_send(patch)


func _request_v_s_hold() -> void:
	if _held.get("stability_mode") != "attitude_vs":
		_set_vertical_speed(0.0)


func _set_vertical_speed(value: float) -> void:
	if not _enabled or not _ecu_editable:
		return
	var patch := {"vertical_speed_m_s": value}
	if _held.get("stability_mode") != "attitude_vs":
		patch["stability_mode"] = "attitude_vs"
	_send(patch)


func _refresh_ecu(truth: Dictionary, observation: Dictionary) -> void:
	var selected := MODES.find(_held.get("stability_mode"))
	_mode.disabled = not _enabled or not _ecu_editable or selected < 0
	_mode.select(selected)
	var vs: bool = _held.get("stability_mode") == "attitude_vs"
	_direct_lift.visible = vs
	_direct_lift.disabled = not _enabled or not _ecu_editable
	_collective_name.text = "Collective enable" if vs else "Manual collective"
	_collective.tooltip_text = "Above 0.05 enables FCC lift" if vs else "Direct collective demand"
	var collective: Variant = _held.get("collective")
	var target: Variant = _held.get("vertical_speed_m_s")
	_collective.editable = _enabled and _ecu_editable and _number(collective)
	_vertical_speed.editable = _enabled and _ecu_editable and _number(target)
	if _number(collective):
		_collective.set_value_no_signal(float(collective))
	if _number(target):
		_vertical_speed.set_value_no_signal(float(target))
	_collective_input.exact.visible = _number(collective)
	_collective_input.sync()
	(_vertical_speed.get_parent() as PrecisionAxis).sync()
	var fcc: Dictionary = truth.fcc if truth.get("fcc") is Dictionary else {}
	var ecu: Dictionary = truth.get("phantom", {}).get("transition_ecu", {})
	var applied: Variant = fcc.get("collective_applied", ecu.get("collective_applied"))
	_collective_feedback.text = "Cmd %s   ·   FCC %s" % [_fmt(collective), _fmt(applied)]
	var actual_mode := MODES.find(fcc.get("mode", observation.get("stability_mode")))
	var state := PackedStringArray()
	if actual_mode >= 0:
		state.append(MODE_NAMES[actual_mode] + (" · changing" if selected >= 0 and actual_mode != selected else ""))
	if vs and _number(collective) and float(collective) <= VS_COLLECTIVE_GATE:
		state.append("V/S inhibited · collective ≤ 0.05")
	_ecu_state.text = "\n".join(state)
	_ecu_state.visible = not state.is_empty()
	_mode.tooltip_text = _ecu_state.text


func _label(caption: String) -> Label:
	var label := Label.new()
	label.text = caption
	label.add_theme_font_size_override("font_size", 12)
	return label


func _add_row(bank: int, caption: String, field: String, low: float, high: float, step_size: float,
		index: int = -1, count: int = 0) -> void:
	var row := VBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 0)
	_banks[bank].add_child(row)
	var short_caption := caption
	for i: int in CORNERS.size():
		short_caption = short_caption.replace(CORNERS[i], ["FL", "FR", "RL", "RR"][i])
	short_caption = short_caption.replace("Left ", "L ").replace("Right ", "R ")
	short_caption = short_caption.replace("leg extension", "leg ext")
	var title := _label(short_caption)
	title.add_theme_font_override("font", InstrumentStyle.MEDIUM)
	title.add_theme_font_size_override("font_size", 10)
	title.add_theme_color_override("font_color", InstrumentStyle.INK)
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	title.tooltip_text = caption
	row.add_child(title)
	# Keep the command and measured readback distinct. Both remain addressable
	# by their existing Studio keys, with the measurement on the caption line.
	var output := _readout(title)
	output.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	output.anchor_left = 0.57 if bank == 0 else 0.5
	output.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	output.autowrap_mode = TextServer.AUTOWRAP_OFF
	output.add_theme_font_override("font", InstrumentStyle.READOUT)
	output.add_theme_font_size_override("font_size", 10)
	output.mouse_filter = Control.MOUSE_FILTER_PASS
	var slider := _slider(low, high, step_size)
	slider.tooltip_text = caption + " command"
	slider.value_changed.connect(_edit.bind(field, index, count, row))
	var unit := "°" if field.ends_with("_deg") else ("m" if field.ends_with("_m") else "")
	var precision := _precision(row, slider, caption, 1.0 if unit == "°" else (0.05 if unit == "m" else 0.1), unit)
	precision.compact_bank(output)
	if field == "vertical_speed_m_s":
		precision.zero.pressed.connect(func() -> void:
			if row.is_visible_in_tree() and _enabled and _ecu_editable: _request_v_s_hold())
		precision.exact.get_line_edit().text_submitted.connect(func(value: String) -> void:
			if value.is_valid_float() and value.to_float() == 0 and row.is_visible_in_tree() and _enabled and _ecu_editable:
				_request_v_s_hold())
	var meter := ProgressBar.new()
	meter.show_percentage = false
	meter.min_value = low
	meter.max_value = high
	meter.step = 0.001
	meter.custom_minimum_size.y = 2
	meter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for part in ["background", "fill"]:
		var strip := StyleBoxFlat.new()
		strip.bg_color = InstrumentStyle.BORDER if part == "background" else InstrumentStyle.SELECTED
		meter.add_theme_stylebox_override(part, strip)
	row.add_child(meter)
	_rows.append({"bank": bank, "field": field, "index": index, "count": count, "slider": slider, "meter": meter, "output": output, "container": row})


func _precision(parent: Container, slider: HSlider, title: String, increment: float, unit := "") -> PrecisionAxis:
	var input := PrecisionAxis.new()
	parent.add_child(input)
	input.configure(slider, title, increment, unit)
	return input


func _slider(low: float, high: float, step_size: float) -> HSlider:
	var slider := HSlider.new()
	slider.focus_mode = Control.FOCUS_NONE
	slider.scrollable = false
	slider.min_value = low
	slider.max_value = high
	slider.step = step_size
	return slider


func _readout(parent: Control) -> Label:
	var output := _label("")
	output.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	output.add_theme_color_override("font_color", InstrumentStyle.HOVER)
	parent.add_child(output)
	return output


func _edit(value: float, field: String, index: int, count: int, row: Control) -> void:
	if not _enabled or not row.is_visible_in_tree() or not is_finite(value) or (field in COCKPIT_AXES and not _ecu_editable):
		return
	if field == "vertical_speed_m_s":
		_set_vertical_speed(value)
		return
	if index < 0:
		_send({field: value})
		return
	var base: Variant = _held.get(field)
	if not _valid_array(base, count):
		return
	var target: Array = base.duplicate()
	target[index] = value
	_send({field: target})


func _send(patch: Dictionary) -> void:
	_held.merge(patch, true)
	_refresh_bank()
	command_changed.emit(patch)


func _refresh_bank() -> void:
	var truth: Dictionary = _view.get("rendering_truth", {})
	var observation: Dictionary = _view.get("observation", {})
	var applied: Dictionary = truth.get("command", {})
	var boosters: Array = truth.get("boosters", [])
	for row: Dictionary in _rows:
		var field: String = row.field
		var index: int = row.index
		var raw: Variant = _held.get(field)
		var target: Variant = _at(raw, index) if index >= 0 else raw
		var slider: HSlider = row.slider
		slider.editable = _enabled and (_ecu_editable or field not in COCKPIT_AXES) and (_valid_array(raw, row.count) if index >= 0 else _number(target))
		if _number(target):
			slider.set_value_no_signal(float(target))
		var precision := slider.get_parent() as PrecisionAxis
		precision.set_target_available(_number(target))
		precision.sync()
		var unit := "°" if field.ends_with("_deg") else ""
		if field == "leg_extension_m":
			unit = " m"
		var readback: Variant = applied.get(field)
		var label := "In effect"
		if field in ARM_POSITIONS:
			readback = _at(observation.get(ARM_POSITIONS[field]), index)
			label = "Actual"
		elif field == "booster_throttle":
			readback = _booster(boosters, index, "spool")
			label = "Spool"
		elif index >= 0:
			readback = _at(readback, index)
		var meter: ProgressBar = row.meter
		meter.visible = _number(readback)
		if meter.visible:
			meter.value = float(readback)
		var output: Label = row.output
		output.text = _fmt(readback, unit, 1 if unit == "°" else 2)
		if row.bank == 0:
			output.text = _fmt(target, unit, 0 if unit == "°" else 2)
			label = "Command"
		if row.bank == 4 and field == "yaw":
			var steer: Variant = truth.get("phantom", {}).get("steer_deg")
			output.text = "%s/%s" % [_fmt(_at(steer, 0), "", 0), _fmt(_at(steer, 1), "°", 0)]
		output.tooltip_text = "%s · %s %s · Click to set command" % [slider.tooltip_text.trim_suffix(" command"), label, output.text]
	_refresh_ecu(truth, observation)
	var interlock: Variant = truth.get("phantom", {}).get("flap_interlock")
	_flap_warning.text = _flap_limit(interlock)
	_flap_warning.visible = not _flap_warning.text.is_empty()


static func _flap_limit(interlock: Variant) -> String:
	if not interlock is Dictionary or not interlock.get("reasons") is Array:
		return ""
	if "airspeed_limit" in interlock.reasons:
		var limit := _fmt(interlock.get("max_speed_m_s"), " m/s", 0)
		return "Flaps limited to zero by airspeed" + (" (" + limit + ")" if limit != "—" else "")
	if "wing_unlocked" in interlock.reasons:
		return "Flaps held at zero until the wing locks"
	return ""


static func _booster(boosters: Array, index: int, field: String) -> Variant:
	var side := "left" if index == 0 else "right"
	for item: Variant in boosters:
		if item is Dictionary and item.get("side") == side:
			return item.get(field)
	var booster: Variant = _at(boosters, index)
	return booster.get(field) if booster is Dictionary and not booster.has("side") else null


static func _at(values: Variant, index: int) -> Variant:
	return values[index] if values is Array and index >= 0 and index < values.size() else null


static func _number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


static func _valid_array(values: Variant, count: int) -> bool:
	return values is Array and values.size() == count and values.all(_number)


static func _fmt(value: Variant, unit: String = "", digits: int = 2) -> String:
	return ("%.*f" % [digits, float(value)]) + unit if _number(value) else "—"
