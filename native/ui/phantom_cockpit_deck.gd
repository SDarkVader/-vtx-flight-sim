extends PanelContainer
## In-viewport Phantom deck from Road's phantom-cockpit-panel and cockpit-telemetry.js.

signal command_changed(patch: Dictionary)
signal engagement_changed
signal opacity_changed(amount: float)

const AXES := [
	["Pitch", "pitch", -1, 1, 0.02, -1, "Pitch"], ["Roll", "roll", -1, 1, 0.02, -1, "Bank"],
	["Yaw / steer", "yaw", -1, 1, 0.02, -1, "Rudder"], ["Collective", "collective", 0, 1, 0.01, -1, "FCC output"],
	["Left aileron trim", "aileron_trim_deg", -20, 20, 1, 0, "Aileron"], ["Right aileron trim", "aileron_trim_deg", -20, 20, 1, 1, "Aileron"],
	["Boost both", "booster_throttle", 0, 1, 0.01, -1, "Spool L/R"], ["Wheel drive all", "wheel_drive", -1, 1, 0.01, -1, "Wheel RPM"],
]
const SWITCHES := {"Brakes":"brake", "Pods":"pod_tilt_deg", "Legs":"leg_extension_m", "Wings":"wing", "Canards":"canard_fold", "Air brake":"airbrake"}
const OPEN_WINGS := ["hatch_opening", "sliding_out", "pinning", "locked"]
const FEEDBACK := ["Front RPM L/R", "Rear RPM L/R", "Boost spool L/R", "Rudder", "Ailerons L/R", "Stick P/R/Y"]
const PREFS := "user://phantom_cockpit_hud.cfg"

const MUTED := Color("#c9d7e1")
const BRIGHT := Color("#f8fbff")
const GREEN := Color("#8df0af")
const AMBER := Color("#ffcc75")
const RED := Color("#ff9290")
const BORDER := Color("#344857")

class DeckECUHost extends VBoxContainer:
	var collective_card: VBoxContainer
	var style_slider: Callable

	func mount_collective(slider: HSlider, vertical_speed: HSlider) -> void:
		slider.reparent(collective_card, false)
		collective_card.move_child(slider, 1)
		style_slider.call(slider)
		style_slider.call(vertical_speed)

class SliderScale extends Control:
	var marks: PackedStringArray
	var typeface: Font

	func _draw() -> void:
		var ink := Color("#acbfbd")
		var label_size := 9
		var total_width := typeface.get_string_size("".join(marks), HORIZONTAL_ALIGNMENT_LEFT, -1, label_size).x
		if total_width > 0:
			label_size = clampi(floori(label_size * (size.x - 20.0) / total_width), 7, 9)
		var next_left := 6.0
		var last_left := size.x - 6 - typeface.get_string_size(marks[-1], HORIZONTAL_ALIGNMENT_LEFT, -1, label_size).x
		for i in range(marks.size()):
			var x := roundf(6.0 + (size.x - 12.0) * i / (marks.size() - 1))
			draw_line(Vector2(x, 0), Vector2(x, 3), ink)
			var width := typeface.get_string_size(marks[i], HORIZONTAL_ALIGNMENT_LEFT, -1, label_size).x
			var left := clampf(x - width / 2, next_left, last_left - width - 2)
			if i == 0:
				left = x
			elif i == marks.size() - 1:
				left = last_left
			next_left = left + width + 2
			draw_string(typeface, Vector2(roundf(left), 12), marks[i], HORIZONTAL_ALIGNMENT_LEFT, -1, label_size, ink)

class SwitchIndicator extends Control:
	var selected := false
	var track: StyleBoxFlat
	var knob: StyleBoxFlat

	func _draw() -> void:
		track.border_color = Color("#a3c6de") if selected else Color("#587186")
		draw_style_box(track, Rect2(0, 0, 27, 13))
		var x := 13 if selected else 2
		knob.bg_color = Color("#90afc4") if selected else Color("#6c8295")
		draw_style_box(knob, Rect2(x, 2, 10, 9))
		var highlight := Color("#e3f1fb") if selected else Color("#ccd8e1")
		draw_rect(Rect2(x + 1, 2, 8, 4), highlight)

var ecu_host := DeckECUHost.new()
var _switch_faces := {}
var _collective_title: Label
var _collective_value: Label
var _collective_output: Label
var _mono := SystemFont.new()
var _mono_bold := SystemFont.new()
var _heading := SystemFont.new()
var _thumb := GradientTexture2D.new()
var _readout_style: StyleBoxFlat
var engaged := false
var _available := false
var _take: Button
var _status: Label
var _alerts: Label
var _opacity: HSlider
var _opacity_value: Label
var _switch_grid := GridContainer.new()
var _system_grid := GridContainer.new()
var _axis_grid := GridContainer.new()
var _switches := {}
var _measurements := {}
var _axes: Array[Dictionary] = []
var _choices := {}
var _held := {}
var _busy: Dictionary = {}
var _discard_wing_double_click := false
var _run: Variant
var _detail := VBoxContainer.new()
var _section: Button
var _scroll := ScrollContainer.new()
var _live_bounds: Control
var _surface := StyleBoxFlat.new()
var _view: Dictionary = {}
var _fresh := false
var _replay := false


func _ready() -> void:
	name = "PhantomCockpitDeck"
	_mono.font_names = PackedStringArray(["Consolas", "DejaVu Sans Mono", "monospace"])
	_mono_bold.font_names = _mono.font_names
	_mono_bold.font_weight = 700
	_heading.font_names = PackedStringArray(["Segoe UI", "DejaVu Sans", "sans-serif"])
	_heading.font_weight = 650
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0, 0.80, 1])
	gradient.colors = PackedColorArray([Color("#daefff"), Color("#daefff"), Color("#daefff00")])
	_thumb.width = 12
	_thumb.height = 12
	_thumb.fill = GradientTexture2D.FILL_RADIAL
	_thumb.fill_from = Vector2(0.5, 0.5)
	_thumb.fill_to = Vector2(1, 0.5)
	_thumb.gradient = gradient
	ecu_host.style_slider = style_axis_slider.bind(_thumb)
	_surface = _box(Color("#09121b"), BORDER, 5, 4, 4)
	_readout_style = _box(Color("#162938"), Color("#405464"), 4, 4, 3)
	add_theme_stylebox_override("panel", _surface)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 4)
	_scroll.add_child(body)
	var top := HBoxContainer.new()
	top.custom_minimum_size.y = 26
	top.add_theme_constant_override("separation", 8)
	body.add_child(top)
	_status = _label(top, "Waiting for telemetry", 13)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.clip_text = true
	var opacity_row := HBoxContainer.new()
	opacity_row.add_theme_constant_override("separation", 4)
	top.add_child(opacity_row)
	_label(opacity_row, "HUD opacity", 11)
	_opacity = _slider(opacity_row, 30, 100, 1, "HUD opacity")
	_opacity.custom_minimum_size.x = 54
	_opacity.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_opacity_value = _label(opacity_row, "", 11)
	_opacity_value.custom_minimum_size.x = 28
	_take = _button(top, "Take control")
	_take.add_theme_font_override("font", _heading)
	_take.add_theme_stylebox_override("normal", _box(Color("#243847"), Color("#526879"), 4, 7, 2))
	_take.pressed.connect(_toggle_control)
	_alerts = _label(body, "")
	_alerts.add_theme_color_override("font_color", AMBER)
	_alerts.hide()
	var prefs := ConfigFile.new()
	var amount := 76.0
	if prefs.load(PREFS) == OK:
		var stored: Variant = prefs.get_value("hud", "opacity", amount)
		if _number(stored):
			amount = clampf(stored, 30, 100)
	_opacity.set_value_no_signal(amount)
	_apply_opacity(amount)
	_opacity.value_changed.connect(func(value: float) -> void:
		_apply_opacity(value)
		prefs.set_value("hud", "opacity", value)
		prefs.save(PREFS))
	_switch_grid.columns = 6
	_switch_grid.add_theme_constant_override("h_separation", 4)
	_switch_grid.add_theme_constant_override("v_separation", 4)
	body.add_child(_switch_grid)
	for caption: String in SWITCHES:
		_build_switch(caption)
	_section = _button(body, "▾ Flight inputs and systems")
	_section.flat = true
	_section.add_theme_font_override("font", _heading)
	_section.add_theme_stylebox_override("normal", _top_rule())
	_section.add_theme_stylebox_override("pressed", _top_rule())
	_section.add_theme_color_override("font_color", Color("#d4ebfc"))
	_section.add_theme_font_size_override("font_size", 12)
	_section.toggle_mode = true
	_section.button_pressed = true
	_section.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_section.toggled.connect(func(open: bool) -> void:
		_section.text = ("▾ " if open else "▸ ") + "Flight inputs and systems"
		_detail.visible = open
		_fit.call_deferred())
	body.add_child(_detail)
	_detail.add_theme_constant_override("separation", 5)
	_system_grid.columns = 6
	_system_grid.add_theme_constant_override("h_separation", 5)
	_system_grid.add_theme_constant_override("v_separation", 2)
	_detail.add_child(_system_grid)
	for caption: String in FEEDBACK:
		var cell := _framed_cell(_system_grid, _top_rule())
		_label(cell, caption, 10)
		_measurements[caption] = _numeric(cell, "—", 12)
	_axis_grid.columns = 4
	_axis_grid.add_theme_constant_override("h_separation", 10)
	_axis_grid.add_theme_constant_override("v_separation", 5)
	_detail.add_child(_axis_grid)
	for spec: Array in AXES:
		_build_axis(spec)
	body.add_child(ecu_host)
	_live_bounds = find_parent("LiveViewSpace") as Control
	if _live_bounds != null:
		_live_bounds.resized.connect(_fit)
	else:
		get_viewport().size_changed.connect(_fit)
	body.minimum_size_changed.connect(_fit.call_deferred)
	_fit.call_deferred()


static func _box(bg: Color, edge: Color, radius: int, horizontal: float, vertical: float) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = edge
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	for side: Side in [SIDE_LEFT, SIDE_RIGHT]: style.set_content_margin(side, horizontal)
	for side: Side in [SIDE_TOP, SIDE_BOTTOM]: style.set_content_margin(side, vertical)
	return style


func _top_rule() -> StyleBoxFlat:
	var edge := _box(Color.TRANSPARENT, BORDER, 0, 3, 1)
	edge.set_border_width_all(0)
	edge.border_width_top = 1
	return edge


func _framed_cell(parent: Control, style: StyleBoxFlat) -> VBoxContainer:
	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", style)
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(frame)
	return _cell(frame)


func _build_switch(caption: String) -> void:
	var button := _button(_switch_grid, "")
	button.accessibility_name = caption
	button.custom_minimum_size.y = 51
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.toggle_mode = true
	for state: String in ["normal", "pressed", "disabled"]:
		button.add_theme_stylebox_override(state, _readout_style)
	var hover := _box(Color("#284354"), Color("#84acc4"), 4, 4, 3)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("hover_pressed", hover)
	var face := _cell(button)
	face.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	face.offset_left = 4
	face.offset_right = -4
	face.offset_top = 3
	face.offset_bottom = -3
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 3)
	face.add_child(header)
	var title := _label(header, caption, 11)
	title.add_theme_font_override("font", _heading)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	var indicator := SwitchIndicator.new()
	indicator.custom_minimum_size = Vector2(27, 13)
	indicator.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	indicator.track = _box(Color("#0a1823"), Color("#587186"), 3, 0, 0)
	indicator.knob = _box(Color("#6c8295"), Color.TRANSPARENT, 2, 0, 0)
	indicator.knob.set_border_width_all(0)
	header.add_child(indicator)
	var state := _numeric(face, "—", 12, true)
	state.clip_text = true
	var action := _label(face, "", 10)
	for child: Control in face.find_children("*", "Control", true, false):
		child.mouse_filter = Control.MOUSE_FILTER_IGNORE
	face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_switch_faces[caption] = {"indicator":indicator, "state":state, "action":action}
	if caption == "Wings":
		button.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
				_discard_wing_double_click = event.double_click)
	button.pressed.connect(_switch.bind(caption))
	_switches[caption] = button


func _build_axis(spec: Array) -> void:
	var cell := _framed_cell(_axis_grid, _box(Color.TRANSPARENT, BORDER, 4, 6, 4))
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	cell.add_child(header)
	var title := _label(header, spec[0], 12)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var value := _numeric(header, "—", 12, true)
	var slider: HSlider
	if spec[1] != "collective":
		slider = _slider(cell, spec[2], spec[3], spec[4], spec[0])
		slider.value_changed.connect(_edit.bind(spec[1], spec[5]))
	var scale := SliderScale.new()
	scale.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scale.custom_minimum_size.y = 14
	scale.typeface = _mono
	for i in range(5):
		var v := lerpf(float(spec[2]), float(spec[3]), i * 0.25)
		scale.marks.append(_format(v, "°" if spec[5] >= 0 else "%"))
	cell.add_child(scale)
	var actual := _label(cell, "—", 10)
	actual.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if spec[1] == "collective":
		ecu_host.collective_card = cell
		_collective_title = title
		_collective_value = value
		_collective_output = actual
	else:
		_axes.append({"spec":spec,"slider":slider,"value":value,"actual":actual})


func _numeric(parent: Control, caption: String, font_size: int, bold := false) -> Label:
	var label := _label(parent, caption, font_size)
	label.add_theme_font_override("font", _mono_bold if bold else _mono)
	label.add_theme_color_override("font_color", BRIGHT)
	return label


func _cell(parent: Control) -> VBoxContainer:
	var cell := VBoxContainer.new()
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.add_theme_constant_override("separation", 0)
	parent.add_child(cell)
	return cell


func _label(parent: Control, caption: String, font_size := 12) -> Label:
	var label := Label.new()
	label.text = caption
	label.add_theme_color_override("font_color", MUTED)
	label.add_theme_font_size_override("font_size", font_size)
	parent.add_child(label)
	return label


func _button(parent: Control, caption: String) -> Button:
	var button := Button.new()
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 11)
	parent.add_child(button)
	return button


func _slider(parent: Control, lo: float, hi: float, step_size: float, caption: String) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step_size
	slider.focus_mode = Control.FOCUS_NONE
	slider.scrollable = false
	style_axis_slider(slider, _thumb)
	slider.tooltip_text = caption
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(slider)
	return slider


static func style_axis_slider(slider: HSlider, thumb: Texture2D) -> void:
	var rail := _box(Color("#6191aa"), Color.TRANSPARENT, 1, 0, 1.5)
	rail.set_border_width_all(0)
	slider.add_theme_stylebox_override("slider", rail)
	for state: String in ["grabber_area", "grabber_area_highlight"]:
		slider.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	for state: String in ["grabber", "grabber_highlight", "grabber_disabled"]:
		slider.add_theme_icon_override(state, thumb)


func _fit() -> void:
	if not is_inside_tree() or _scroll.get_child_count() == 0:
		return
	var available := _live_bounds.size if is_instance_valid(_live_bounds) else get_viewport_rect().size
	var width := minf(610.0, maxf(maxf(218, available.x * 0.60), available.x - 271.0))
	_switch_grid.columns = 6 if width >= 475 else 3
	_axis_grid.columns = 4 if width >= 460 else 2
	_system_grid.columns = 6 if width >= 475 else (3 if width >= 310 else 2)
	var height := (_scroll.get_child(0) as Control).get_combined_minimum_size().y + 10
	custom_minimum_size = Vector2(width, minf(height, maxf(130, available.y * 0.54)))


func _apply_opacity(amount: float) -> void:
	_opacity_value.text = "%d%%" % roundi(amount)
	_surface.bg_color.a = amount / 100.0
	_readout_style.bg_color.a = amount / 100.0
	opacity_changed.emit(amount / 100.0)


func _toggle_control() -> void:
	if _available:
		engaged = not engaged
		_refresh()
		engagement_changed.emit()


func engage_from_operator() -> void:
	if _available and not engaged:
		_toggle_control()


func present(view: Dictionary, held: Dictionary, fresh: bool, available: bool, replay: bool, busy: Dictionary) -> void:
	if is_same(_view, view) and _held == held and _fresh == fresh and _available == available and _replay == replay and _busy == busy:
		return
	if _run != view.get("run_id") or not view.get("active", false) or view.get("authority") != "manual" or replay:
		engaged = false
	_run = view.get("run_id")
	_view = view
	_held = held.duplicate()
	_fresh = fresh
	_available = available
	_replay = replay
	_busy = busy
	_refresh()


func _edit(value: float, field: String, index: int) -> void:
	if not (_available and engaged and is_visible_in_tree()):
		return
	var target: Variant = value
	if index >= 0:
		var sides: Variant = _held.get(field)
		if not _numbers(sides, 2):
			return
		target = sides.duplicate()
		target[index] = value
	elif field == "booster_throttle":
		target = [value, value]
	elif field == "wheel_drive":
		target = [value, value, value, value]
	_held[field] = target
	command_changed.emit({field:target})
	_refresh()


func _switch(caption: String) -> void:
	var field: String = SWITCHES[caption]
	if caption == "Wings" and _discard_wing_double_click:
		_discard_wing_double_click = false
		_refresh()
		return
	if is_visible_in_tree() and _available and engaged and _choices.has(caption) and not _busy.has(field):
		var target: Variant = _choices[caption][1]
		_busy = _busy.duplicate()
		_busy[field] = true
		command_changed.emit({field:target})
	_refresh()


func _refresh() -> void:
	var truth: Dictionary = _view.get("rendering_truth", {}) if _fresh else {}
	var obs: Dictionary = _view.get("observation", {}) if _fresh else {}
	var applied: Dictionary = truth.get("command", {})
	var ph: Dictionary = truth.get("phantom", {})
	var ecu: Dictionary = ph.get("transition_ecu", {})
	var wheels: Variant = ph.get("wheel_rad_s")
	var spool: Array = [null, null]
	for b: Variant in truth.get("boosters", []):
		if b is Dictionary and b.get("side") in ["left", "right"]:
			spool[0 if b.side == "left" else 1] = b.get("spool")
	var attitude: Dictionary = obs.get("attitude_deg", {})
	var ailerons: Variant = obs.get("aileron_deg")
	var front := _pair(wheels, "rpm", 0)
	var rear := _pair(wheels, "rpm", 2)
	var boost := _pair(spool, "%")
	var rudder := _format(ph.get("rudder_deg"), "°")
	var stick: Array = []
	for field: String in ["pitch", "roll", "yaw"]:
		stick.append(_format(applied.get(field), "%"))
	var readings := [front, rear, boost, rudder, _pair(ailerons, "°"), " / ".join(stick) if applied.has("pitch") else "—"]
	for i in range(FEEDBACK.size()):
		_measurements[FEEDBACK[i]].text = readings[i]
	_collective_title.text = "Collective enable" if _held.get("stability_mode") == "attitude_vs" else "Collective"
	_collective_value.text = _format(_held.get("collective") if _fresh else null, "%")
	var fcc: Dictionary = truth.fcc if truth.get("fcc") is Dictionary else {}
	_collective_output.text = "FCC output  " + _format(fcc.get("collective_applied", ecu.get("collective_applied")), "%")
	var feedback := {"pitch":_format(attitude.get("pitch"), "°"), "roll":_format(attitude.get("roll"), "°"), "yaw":rudder,
		"booster_throttle":boost, "wheel_drive":front + " · " + rear if front != "—" or rear != "—" else "—"}
	for row: Dictionary in _axes:
		var s: Array = row.spec
		var field: String = s[1]
		var raw: Variant = _held.get(field) if _fresh else null
		var value: Variant = raw
		var mixed := false
		if s[5] >= 0:
			value = _at(raw, s[5]) if _numbers(raw, 2) else null
		elif field in ["booster_throttle", "wheel_drive"]:
			var count := 2 if field == "booster_throttle" else 4
			value = raw[0] if _numbers(raw, count) else null
			mixed = value != null and raw.min() != raw.max()
		row.slider.editable = _available and engaged and _number(value)
		if _number(value):
			row.slider.set_value_no_signal(value)
		row.value.text = "Mixed" if mixed else _format(value, "°" if s[5] >= 0 else "%")
		var actual: String = _format(_at(ailerons, s[5]), "°") if s[5] >= 0 else feedback[field]
		row.actual.text = s[6] + "  " + actual
	_update_switches(obs, ph, ecu, applied)
	_take.disabled = not _available
	_take.text = "Release control" if engaged else "Take control"
	var status := "Manual control active" if engaged else "Manual available · take control"
	if _replay: status = "Flight replay"
	elif not _fresh: status = "Telemetry stale · controls locked"
	elif not _view.get("active", false): status = "No active flight"
	elif _view.get("paused", false): status = "Flight paused · controls locked"
	elif _view.get("authority") != "manual": status = "Colin has control" if _view.get("authority") == "colin" else "External pilot has control"
	elif not _available: status = "Aircraft controls unavailable"
	elif engaged and "COMMAND_LEASE_EXPIRED" in obs.get("warning_lamps", []): status = "Manual engaged · command lease expired"
	elif engaged and not _busy.is_empty(): status = "Manual engaged · command pending"
	_status.text = status
	var tone := MUTED
	if status == "Manual control active":
		tone = GREEN
	elif _available or _view.get("paused", false):
		tone = AMBER
	_status.add_theme_color_override("font_color", RED if not _fresh and not _replay else tone)
	_status.tooltip_text = status
	var warnings := PackedStringArray()
	for lamp: Variant in obs.get("warning_lamps", []):
		if lamp is String:
			warnings.append(lamp.replace("_", " "))
	_alerts.text = " · ".join(warnings)
	_alerts.visible = not warnings.is_empty()


func _update_switches(obs: Dictionary, ph: Dictionary, ecu: Dictionary, command: Dictionary) -> void:
	_choices.clear()
	var state := {}
	var brakes: Variant = command.get("brake")
	if _numbers(brakes, 4):
		var on: bool = brakes.max() > 0
		_choices.Brakes = ["Release" if on else "Apply", _four(0 if on else 1), on]
		state.Brakes = "Released" if not on else ("Full" if brakes.min() >= 1 else _range_text(brakes, "%"))
	for caption: String in ["Pods", "Legs"]:
		var pods := caption == "Pods"
		var field: String = SWITCHES[caption]
		var target: Variant = command.get(field)
		var actual: Variant = obs.get(field)
		var full := 90.0 if pods else 0.52
		if _numbers(target, 4):
			var extended: bool = target.min() > (45.0 if pods else 0.26)
			var action := ("Set road" if extended else "Set VTOL") if pods else ("Retract" if extended else "Extend")
			_choices[caption] = [action, _four(0 if extended else full), extended]
		if _numbers(actual, 4):
			var unit := "°" if pods else " m"
			var tol := 2.0 if pods else 0.02
			var reading := _range_text(actual, unit)
			if _numbers(target, 4) and target.min() == target.max() and maxf(absf(target[0] - actual.min()), absf(target[0] - actual.max())) > tol:
				reading += " → " + _format(target[0], unit)
			elif actual.max() <= tol:
				reading = "Road · 0°" if pods else "Retracted"
			elif actual.min() >= full - tol:
				reading = "VTOL · 90°" if pods else "Extended"
			state[caption] = reading
	var wings: Dictionary = obs.get("wing_state", ph.get("wing_state", {}))
	var left: String = str(wings.get("left", "—")).replace("_", " ")
	var right: String = str(wings.get("right", "—")).replace("_", " ")
	state.Wings = left if left == right else "L " + left + " / R " + right
	if command.get("wing") in ["deploy", "stow", "hold"]:
		var open: bool = command.wing == "deploy" or (command.wing == "hold" and wings.get("left") in OPEN_WINGS and wings.get("right") in OPEN_WINGS)
		_choices.Wings = ["Stow" if open else "Deploy", "stow" if open else "deploy", open]
	if command.get("canard_fold") in ["deployed", "folded"]:
		var open: bool = command.canard_fold == "deployed"
		_choices.Canards = ["Fold" if open else "Deploy", "folded" if open else "deployed", open]
	var fold: Variant = obs.get("canard_fold_deg")
	if _numbers(fold, 2):
		var angles := [absf(fold[0]), absf(fold[1])]
		state.Canards = "Deployed" if angles.max() <= 3 else ("Folded" if angles.min() >= 87 else _range_text(angles, "°"))
	if ecu.get("airbrake") in ["off", "on"]:
		var on: bool = _held.get("airbrake", ecu.airbrake) == "on"
		_choices["Air brake"] = ["Release" if on else "Engage", "off" if on else "on", on]
		state["Air brake"] = str(ecu.airbrake).capitalize()
	for caption: String in SWITCHES:
		var choice: Array = _choices.get(caption, [])
		var button: Button = _switches[caption]
		button.disabled = not (_available and engaged) or choice.is_empty() or _busy.has(SWITCHES[caption])
		button.set_pressed_no_signal(not choice.is_empty() and choice[2])
		var action: String = choice[0] if not choice.is_empty() else ""
		var reading: String = state.get(caption, "—")
		var face: Dictionary = _switch_faces[caption]
		face.state.text = reading
		face.state.add_theme_color_override("font_color", _indication(caption, reading))
		face.action.text = action
		face.action.add_theme_color_override("font_color", MUTED if button.disabled else Color("#d3eaff"))
		if face.indicator.selected != button.button_pressed:
			face.indicator.selected = button.button_pressed
			face.indicator.queue_redraw()
		button.tooltip_text = "%s  %s  %s" % [caption, reading, action]


static func _indication(caption: String, reading: String) -> Color:
	if "—" in reading:
		return MUTED
	if caption == "Brakes": return MUTED if reading == "Released" else GREEN
	if reading in ["Road · 0°", "VTOL · 90°", "Extended", "locked", "Deployed", "On"]: return GREEN
	if reading in ["Retracted", "stowed", "Folded", "Off"]: return MUTED
	return AMBER


static func _number(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))


static func _numbers(v: Variant, count: int) -> bool:
	return v is Array and v.size() == count and v.all(_number)


static func _at(v: Variant, index: int) -> Variant:
	return v[index] if v is Array and index >= 0 and v.size() > index else null


static func _format(v: Variant, unit: String) -> String:
	if not _number(v):
		return "—"
	match unit:
		"%": return "<1%" if v > 0 and v < 0.005 else "%d%%" % roundi(100.0 * v)
		"rpm": return str(roundi(absf(v) * 60.0 / TAU))
		" m": return "%.2f m" % v
	return "%d%s" % [roundi(v), unit]


static func _pair(values: Variant, unit: String, offset := 0) -> String:
	var a := _format(_at(values, offset), unit)
	var b := _format(_at(values, offset + 1), unit)
	return "—" if a == "—" and b == "—" else a + " / " + b


static func _range_text(v: Array, unit: String) -> String:
	var a := _format(v.min(), unit)
	var b := _format(v.max(), unit)
	return a if a == b else a + "–" + b


static func _four(value: float) -> Array:
	return [value, value, value, value]
