extends PanelContainer
## In-viewport Phantom deck from Road's phantom-cockpit-panel and cockpit-telemetry.js.

signal command_changed(patch: Dictionary)
signal engagement_changed
signal input_section_changed
signal opacity_changed(amount: float)

const InstrumentStyle = preload("road_instrument_style.gd")
const PrecisionAxis = preload("road_precision_axis.gd")
const AXES := [
	["Pitch", "pitch", -1, 1, 0.001, -1, "Pitch"], ["Roll", "roll", -1, 1, 0.001, -1, "Bank"],
	["Yaw / steer", "yaw", -1, 1, 0.001, -1, "Rudder"], ["Collective", "collective", 0, 1, 0.001, -1, "FCC output"],
	["Left aileron trim", "aileron_trim_deg", -20, 20, 0.1, 0, "Aileron"], ["Right aileron trim", "aileron_trim_deg", -20, 20, 0.1, 1, "Aileron"],
	["Boost both", "booster_throttle", 0, 1, 0.001, -1, "Spool L/R"], ["Wheel drive all", "wheel_drive", -1, 1, 0.001, -1, "Wheel RPM"],
]
const SWITCHES := {"Brakes":"brake", "Pods":"pod_tilt_deg", "Legs":"leg_extension_m", "Wings":"wing", "Canards":"canard_fold", "Air brake":"airbrake"}
const NARROW_AXES := {"Left aileron trim":"Trim L", "Right aileron trim":"Trim R",
	"Wheel drive all":"Drive", "Boost both":"Boost", "Yaw / steer":"Yaw"}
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
	var collective_readout: HBoxContainer

	func mount_collective(input: PrecisionAxis) -> void:
		input.reparent(collective_card, false)
		collective_card.move_child(input, 1)
		input.set_readout_host(collective_readout)
		InstrumentStyle.style_axis(input.rail, true)

class SwitchIndicator extends Control:
	var selected := false
	var slot := StyleBoxFlat.new()

	func _init() -> void:
		custom_minimum_size = Vector2(27, 13)
		slot.bg_color = Color("#0a1823")
		slot.set_border_width_all(1)
		slot.set_corner_radius_all(3)

	func _draw() -> void:
		slot.border_color = Color("#a3c6de") if selected else Color("#587186")
		draw_style_box(slot, Rect2(Vector2.ZERO, size))
		var x := 14 if selected else 3
		var top := Color("#e3f1fb") if selected else Color("#ccd8e1")
		var bottom := Color("#90afc4") if selected else Color("#6c8295")
		draw_rect(Rect2(x + 1, 3, 10, 9), Color("#00000088"))
		for y: int in 9:
			var inset := 1 if y == 0 or y == 8 else 0
			draw_rect(Rect2(x + inset, 2 + y, 10 - inset * 2, 1), top.lerp(bottom, y / 8.0))

var ecu_host := DeckECUHost.new()
var _switch_faces := {}
var _collective_title: Label
var _collective_output: Label
var _mono := SystemFont.new()
var _mono_bold := SystemFont.new()
var _heading := FontVariation.new()
var engaged := false
var _available := false
var _take: Button
var _status: Label
var _alerts: Label
var _opacity: HSlider
var _opacity_value: Label
var _switch_grid := GridContainer.new()
var _switch_deck := VBoxContainer.new()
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
var _switch_surface := StyleBoxFlat.new()
var _view: Dictionary = {}
var _fresh := false
var _replay := false


func _ready() -> void:
	name = "PhantomCockpitDeck"
	theme = InstrumentStyle.cockpit_theme()
	_mono.font_names = PackedStringArray(["Consolas", "DejaVu Sans Mono", "monospace"])
	_mono_bold.font_names = _mono.font_names
	_mono_bold.font_weight = 700
	_heading.base_font = theme.default_font
	_heading.variation_opentype = {"weight": 700}
	_surface = InstrumentStyle.rule(Color("#09121b"), BORDER)
	_surface.set_content_margin_all(5)
	_surface.set_border_width_all(1)
	_surface.set_corner_radius_all(5)
	_switch_surface = InstrumentStyle.rule(Color("#162938"), Color("#405464"))
	_switch_surface.set_border_width_all(1)
	_switch_surface.set_corner_radius_all(3)
	add_theme_stylebox_override("panel", _surface)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 2)
	_scroll.add_child(body)
	var top := HBoxContainer.new()
	top.custom_minimum_size.y = 26
	top.add_theme_constant_override("separation", 12)
	body.add_child(top)
	_status = _label(top, "Waiting for telemetry", 13)
	_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status.add_theme_font_override("font", _heading)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var opacity_row := HBoxContainer.new()
	opacity_row.add_theme_constant_override("separation", 4)
	top.add_child(opacity_row)
	_label(opacity_row, "HUD opacity", 11).vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_opacity = _slider(opacity_row, 30, 100, 1, "HUD opacity")
	_opacity.custom_minimum_size.x = 54
	_opacity.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_opacity_value = _numeric(opacity_row, "", 11)
	_opacity_value.add_theme_color_override("font_color", MUTED)
	_opacity_value.custom_minimum_size.x = 28
	_opacity_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_take = _button(top, "Enable inputs")
	_take.tooltip_text = "Enable or lock this panel's flight inputs"
	_take.add_theme_font_override("font", _heading)
	_take.add_theme_font_size_override("font_size", 11)
	_take.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var key := InstrumentStyle.rule(Color("#243847"), Color("#526879"))
	key.set_content_margin_all(3)
	key.content_margin_left = 7
	key.content_margin_right = 7
	key.set_border_width_all(1)
	key.set_corner_radius_all(3)
	_take.add_theme_stylebox_override("normal", key)
	_take.add_theme_stylebox_override("disabled", key)
	_take.pressed.connect(_toggle_control)
	_alerts = _label(body, "")
	_alerts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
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
	body.add_child(_switch_deck)
	_switch_deck.add_child(_switch_grid)
	for caption: String in SWITCHES:
		_build_switch(caption)
	_section = _button(body, "▼ Flight inputs and systems")
	_section.flat = true
	_section.add_theme_font_override("font", _heading)
	_section.add_theme_stylebox_override("normal", _top_rule())
	_section.add_theme_stylebox_override("pressed", _top_rule())
	_section.add_theme_color_override("font_color", Color("#d4ebfc"))
	_section.add_theme_color_override("font_pressed_color", Color("#d4ebfc"))
	_section.add_theme_font_size_override("font_size", 13)
	_section.toggle_mode = true
	_section.button_pressed = true
	_section.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_section.toggled.connect(func(open: bool) -> void:
		_section.text = ("▼ " if open else "▶ ") + "Flight inputs and systems"
		_detail.visible = open
		input_section_changed.emit()
		_fit.call_deferred())
	body.add_child(_detail)
	_detail.add_theme_constant_override("separation", 2)
	_system_grid.columns = 6
	_system_grid.add_theme_constant_override("h_separation", 5)
	_system_grid.add_theme_constant_override("v_separation", 2)
	_detail.add_child(_system_grid)
	for caption: String in FEEDBACK:
		var cell := _framed_cell(_system_grid, _top_rule())
		_label(cell, caption, 10).clip_text = true
		var reading := _numeric(cell, "—", 12)
		reading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_measurements[caption] = reading
	_axis_grid.columns = 4
	_axis_grid.add_theme_constant_override("h_separation", 10)
	_axis_grid.add_theme_constant_override("v_separation", 5)
	_detail.add_child(_axis_grid)
	for spec: Array in AXES:
		_build_axis(spec)
	_detail.add_child(ecu_host)
	_live_bounds = find_parent("LiveViewSpace") as Control
	if _live_bounds != null:
		_live_bounds.resized.connect(_fit)
	else:
		get_viewport().size_changed.connect(_fit)
	body.minimum_size_changed.connect(_fit.call_deferred)
	_fit.call_deferred()


func use_layout_font(selected: Theme) -> void:
	theme = selected
	_heading.base_font = selected.default_font


func _top_rule() -> StyleBoxFlat:
	var edge := InstrumentStyle.rule(Color.TRANSPARENT, BORDER)
	edge.set_content_margin_all(2.0)
	return edge


func _framed_cell(parent: Control, style: StyleBoxFlat) -> VBoxContainer:
	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", style)
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(frame)
	return _cell(frame)


func _build_switch(caption: String) -> void:
	var button := _button(_switch_grid, "")
	var hover := _switch_surface.duplicate() as StyleBoxFlat
	hover.bg_color = Color("#284354")
	hover.border_color = Color("#84acc4")
	for mode: String in ["normal", "disabled", "pressed"]:
		button.add_theme_stylebox_override(mode, _switch_surface)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("hover_pressed", hover)
	button.accessibility_name = caption
	button.custom_minimum_size.y = 48
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.toggle_mode = true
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
	indicator.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(indicator)
	var state := _numeric(face, "—", 12, true)
	state.clip_text = true
	var action := _label(face, "", 10)
	action.clip_text = true
	# Labels sit over a full-card button. A custom Studio font may be taller.
	face.minimum_size_changed.connect(func() -> void:
		button.custom_minimum_size.y = maxf(46.0, face.get_combined_minimum_size().y + 6.0))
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
	var outline := InstrumentStyle.rule(Color.TRANSPARENT, BORDER)
	outline.set_border_width_all(1)
	outline.set_corner_radius_all(4)
	outline.content_margin_top = 3
	outline.content_margin_bottom = 3
	var cell := _framed_cell(_axis_grid, outline)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	cell.add_child(header)
	var title := _label(header, spec[0], 12)
	title.tooltip_text = spec[0]
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	title.add_theme_color_override("font_color", BRIGHT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var slider: HSlider
	var output: Label
	if spec[1] != "collective":
		var value_box := Control.new()
		value_box.custom_minimum_size = Vector2(28 if spec[5] >= 0 else 35, 16)
		header.add_child(value_box)
		output = _numeric(value_box, "—", 12, true)
		output.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		output.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		output.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		output.mouse_filter = Control.MOUSE_FILTER_PASS
		output.tooltip_text = "Enter degrees" if spec[5] >= 0 else "Enter a fraction (1 = 100%)"
		var input := PrecisionAxis.new()
		cell.add_child(input)
		slider = new_slider(spec[2], spec[3], spec[4], spec[0])
		input.configure(slider, spec[0], 1.0 if spec[5] >= 0 else 0.1, "°" if spec[5] >= 0 else "", true)
		input.compact_bank(output, true)
		if NARROW_AXES.has(spec[0]):
			title.resized.connect(func() -> void:
				var needed := title.get_theme_font("font").get_string_size(spec[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
				title.text = spec[0] if title.size.x >= needed else NARROW_AXES[spec[0]])
		slider.value_changed.connect(_edit.bind(spec[1], spec[5]))
	var actual := _label(cell, "—", 10)
	actual.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	actual.add_theme_font_override("font", InstrumentStyle.READOUT)
	actual.mouse_filter = Control.MOUSE_FILTER_PASS
	if spec[1] == "collective":
		ecu_host.collective_card = cell
		ecu_host.collective_readout = header
		_collective_title = title
		_collective_output = actual
	else:
		_axes.append({"spec":spec,"slider":slider,"actual":actual,"output":output})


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
	button.add_theme_font_size_override("font_size", 12)
	InstrumentStyle.style_key(button)
	parent.add_child(button)
	return button


func _slider(parent: Control, lo: float, hi: float, step_size: float, caption: String) -> HSlider:
	var slider := new_slider(lo, hi, step_size, caption)
	InstrumentStyle.style_axis(slider, true)
	parent.add_child(slider)
	return slider


func new_slider(lo: float, hi: float, step_size: float, caption: String) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step_size
	slider.focus_mode = Control.FOCUS_NONE
	slider.scrollable = false
	slider.tooltip_text = caption
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return slider


func _fit() -> void:
	if not is_inside_tree() or _scroll.get_child_count() == 0:
		return
	var available := _live_bounds.size if is_instance_valid(_live_bounds) else get_viewport_rect().size
	var width := minf(578.0, maxf(maxf(218, available.x * 0.60), available.x - 271.0))
	if _switch_grid.get_parent() == _switch_deck:
		_switch_grid.columns = 6 if width >= 475 else 3
	_axis_grid.columns = 4 if width >= 460 else 2
	_system_grid.columns = 6 if width >= 475 else (3 if width >= 310 else 2)
	var height := (_scroll.get_child(0) as Control).get_combined_minimum_size().y + 10
	custom_minimum_size = Vector2(width, minf(height, maxf(130, available.y * 0.54)))


func _apply_opacity(amount: float) -> void:
	_opacity_value.text = "%d%%" % roundi(amount)
	_surface.bg_color.a = amount / 100.0
	_switch_surface.bg_color.a = amount / 100.0
	opacity_changed.emit(amount / 100.0)


func _toggle_control() -> void:
	if _available:
		engaged = not engaged
		_refresh()
		engagement_changed.emit()


func inputs_open() -> bool:
	return _detail.visible


func mount_switches(host: Container) -> void:
	var destination: Container = _switch_deck if host == null else host
	if _switch_grid.get_parent() == destination:
		return
	_switch_grid.reparent(destination, false)
	_switch_deck.visible = host == null
	_switch_grid.columns = 2 if host != null else 6
	_refresh()
	_fit.call_deferred()


func set_expanded_readouts(expanded: bool) -> void:
	_system_grid.visible = expanded


func _switches_editable() -> bool:
	return _available and (_switch_grid.get_parent() != _switch_deck or engaged)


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


func can_hold_wing() -> bool:
	return _switch_grid.is_visible_in_tree() and _switches_editable() and _choices.has("Wings") \
		and not _busy.has("wing") and _held.get("wing") in ["deploy", "stow"]


func hold_wing() -> void:
	if can_hold_wing():
		_busy = _busy.duplicate()
		_busy["wing"] = true
		command_changed.emit({"wing": "hold"})
		_refresh()


func _switch(caption: String) -> void:
	var field: String = SWITCHES[caption]
	if caption == "Wings" and _discard_wing_double_click:
		_discard_wing_double_click = false
		_refresh()
		return
	if _switch_grid.is_visible_in_tree() and _switches_editable() and _choices.has(caption) and not _busy.has(field):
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
	var boost := _pair(spool, "")
	var rudder := _format(ph.get("rudder_deg"), "°")
	var fcc: Dictionary = truth.get("fcc", {}) if truth.get("fcc") is Dictionary else {}
	var yaw_target := _format(fcc.get("yaw_rate_cmd_deg_s"), "°/s")
	var stick := PackedStringArray()
	for axis: String in ["pitch", "roll", "yaw"]:
		stick.append(_format(applied.get(axis), ""))
	var readings := [front, rear, boost, rudder, _pair(ailerons, "°"), " / ".join(stick) if applied.has("pitch") else "—"]
	for i in range(FEEDBACK.size()):
		_measurements[FEEDBACK[i]].text = readings[i]
	var vs_hold: bool = _held.get("stability_mode") == "attitude_vs"
	_collective_title.tooltip_text = "Assisted collective: 50% holds, lower descends, higher climbs" if vs_hold else "Collective"
	_collective_output.text = ("50% hold | FCC " if vs_hold else "FCC output  ") + _format(fcc.get("collective_applied", ecu.get("collective_applied")), "")
	var feedback := {"pitch":_format(attitude.get("pitch"), "°"), "roll":_format(attitude.get("roll"), "°"), "yaw":rudder,
		"booster_throttle":_pair(spool, "%"), "wheel_drive":front + " · " + rear if front != "—" or rear != "—" else "—"}
	var attitude_target: Variant = fcc.get("attitude_cmd_deg")
	var targets := {"pitch": _format(_at(attitude_target, 1), "°"), "roll": _format(_at(attitude_target, 0), "°"), "yaw": yaw_target}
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
		var precision := row.slider.get_parent() as PrecisionAxis
		precision.sync()
		precision.set_target_available(_number(value))
		if _number(value):
			row.output.text = "%d°" % roundi(value) if s[5] >= 0 else _format(value, "%")
			row.output.tooltip_text = ("Target %.1f° · Click to enter degrees" if s[5] >= 0 else "Target %.3f · Click to enter a fraction") % value
		else:
			row.output.text = "—"
		var actual: String = _format(_at(ailerons, s[5]), "°") if s[5] >= 0 else feedback[field]
		row.actual.text = ("Mixed · " if mixed else "") + s[6] + "  " + actual
		var target: String = targets.get(field, "—")
		row.actual.tooltip_text = row.actual.text if target == "—" else "%s  ·  FCC target %s" % [row.actual.text, target]
	_update_switches(obs, ph, ecu, applied)
	_take.disabled = not _available
	_take.text = "Lock inputs" if engaged else "Enable inputs"
	var status := "Manual inputs enabled" if engaged else "Manual inputs locked"
	if _replay: status = "Flight replay"
	elif not _fresh: status = "Telemetry stale · controls locked"
	elif not _view.get("active", false): status = "No active flight"
	elif _view.get("paused", false): status = "Flight paused · controls locked"
	elif _view.get("authority") == "colin": status = "Colin · Pilot assigned" if _view.get("pilot_owner") else "Colin · Awaiting pilot"
	elif _view.get("authority") != "manual": status = "External pilot has control"
	elif not _available: status = "Aircraft controls unavailable"
	elif engaged and "COMMAND_LEASE_EXPIRED" in obs.get("warning_lamps", []): status = "Manual engaged · command lease expired"
	elif engaged and not _busy.is_empty(): status = "Manual engaged · command pending"
	_status.text = status
	var tone := MUTED
	if status == "Manual inputs enabled":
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
		state.Brakes = "Released" if not on else ("Full" if brakes.min() >= 1 else _range_text(brakes, ""))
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
		button.disabled = not _switches_editable() or choice.is_empty() or _busy.has(SWITCHES[caption])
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
		"": return "%.2f" % v
		"%": return "%d%%" % roundi(v * 100.0)
		"rpm": return str(roundi(absf(v) * 60.0 / TAU))
		" m": return "%.2f m" % v
	return "%.1f%s" % [v, unit]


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
