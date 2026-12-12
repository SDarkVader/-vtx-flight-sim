extends HBoxContainer
## Two ways to set the same command. The rail keeps its existing resolution.

const InstrumentStyle = preload("road_instrument_style.gd")

var rail: HSlider
var exact := SpinBox.new()
var zero := Button.new()
var _compact := false
var _deck_scale := false
var _output: Label
var _has_target := false


func configure(slider: HSlider, title: String, increment: float, unit := "", deck := false) -> void:
	rail = slider
	add_theme_constant_override("separation", 3)
	add_child(rail)
	rail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rail.custom_minimum_size.x = 28.0
	rail.custom_minimum_size.y = 26.0
	InstrumentStyle.style_axis(rail, deck)
	rail.draw.connect(_draw_graduations)
	rail.resized.connect(_place_zero)
	exact.custom_minimum_size.x = 58.0
	exact.suffix = unit
	exact.tooltip_text = "%s · Enter an exact value%s" % [title, " (" + unit + ")" if not unit.is_empty() else ""]
	exact.accessibility_name = title + " exact value"
	exact.custom_arrow_step = increment
	exact.custom_arrow_round = true
	exact.select_all_on_focus = false
	exact.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	add_child(exact)
	var entry := exact.get_line_edit()
	entry.accessibility_name = exact.accessibility_name
	entry.context_menu_enabled = false
	entry.add_theme_font_size_override("font_size", 11)
	entry.add_theme_stylebox_override("normal", InstrumentStyle.rule())
	entry.add_theme_stylebox_override("read_only", InstrumentStyle.rule())
	entry.text_submitted.connect(func(_text: String) -> void: entry.release_focus.call_deferred())
	exact.value_changed.connect(_set_exact)
	zero.text = "0"
	zero.tooltip_text = "Set %s to zero" % title
	zero.accessibility_name = zero.tooltip_text
	zero.focus_mode = Control.FOCUS_NONE
	zero.flat = true
	zero.add_theme_font_size_override("font_size", 10)
	zero.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	zero.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	zero.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	zero.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	zero.add_theme_color_override("font_color", InstrumentStyle.INK)
	zero.add_theme_color_override("font_hover_color", InstrumentStyle.SELECTED)
	zero.pressed.connect(_set_exact.bind(0.0))
	rail.add_child(zero)
	rail.value_changed.connect(func(_value: float) -> void: sync())
	sync()


# Only the two-column aircraft bank uses this size. The flight deck and
# standalone ECU retain their larger pointer targets.
func compact_bank(output: Label, deck := false) -> void:
	_deck_scale = deck
	_compact = true
	add_theme_constant_override("separation", 2)
	custom_minimum_size.y = 28 if deck else 23
	rail.custom_minimum_size = Vector2(32, 14)
	rail.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_output = output
	_output.mouse_default_cursor_shape = Control.CURSOR_IBEAM
	_output.gui_input.connect(_open_editor)
	# Float the numeric editor over its own value, never over the rail.
	exact.reparent(_output.get_parent(), false)
	exact.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	exact.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	exact.grow_vertical = Control.GROW_DIRECTION_BOTH
	exact.hide()
	exact.get_line_edit().focus_exited.connect(_finish_editor.call_deferred)
	exact.custom_minimum_size.x = 52
	var entry := exact.get_line_edit()
	entry.add_theme_font_override("font", InstrumentStyle.MEDIUM)
	entry.add_theme_color_override("font_color", InstrumentStyle.INK)
	entry.add_theme_color_override("font_uneditable_color", InstrumentStyle.MUTED)
	var face := StyleBoxFlat.new()
	face.bg_color = InstrumentStyle.FIELD
	face.set_content_margin_all(1.0)
	entry.add_theme_stylebox_override("normal", face)
	entry.add_theme_stylebox_override("read_only", face)
	zero.add_theme_font_size_override("font_size", 10 if deck else 9)
	zero.add_theme_font_override("font", InstrumentStyle.READOUT)
	if deck:
		zero.text = "0°" if exact.suffix == "°" else "0%"
	_place_zero()


func set_target_available(available: bool) -> void:
	_has_target = available
	if not available or not rail.editable:
		_close_editor()


func _open_editor(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed):
		return
	if not _has_target or not rail.editable or not is_visible_in_tree():
		return
	_output.accept_event()
	_output.hide()
	exact.show()
	var entry := exact.get_line_edit()
	entry.grab_focus()
	entry.select_all()


func _finish_editor() -> void:
	if not exact.get_line_edit().has_focus():
		_close_editor()


func _close_editor() -> void:
	if _compact and exact.visible:
		exact.hide()
		_output.show()


func set_readout_host(host: Control) -> void:
	var destination := host if host != null else self
	if exact.get_parent() != destination:
		exact.reparent(destination, false)


func sync() -> void:
	exact.editable = rail.editable
	_place_zero()
	if exact.get_line_edit().has_focus() and rail.editable:
		return
	exact.set_block_signals(true)
	exact.min_value = rail.min_value
	exact.max_value = rail.max_value
	exact.step = rail.step
	exact.set_value_no_signal(rail.value)
	exact.set_block_signals(false)


func _set_exact(value: float) -> void:
	if not rail.editable or not is_visible_in_tree():
		return
	rail.value = value
	exact.set_value_no_signal(rail.value)


func _draw_graduations() -> void:
	var y := floorf(rail.size.y * 0.5) + 4.0
	var face := InstrumentStyle.READOUT
	var points := 10 if _deck_scale else 9
	var steps := 4 if rail.size.x >= 104 else 2
	var last := -1.0
	for tick: int in (steps + 1):
		var t := float(tick) / steps
		var x := floorf(6.0 + (rail.size.x - 12.0) * t)
		rail.draw_line(Vector2(x, y), Vector2(x, y + 2), InstrumentStyle.RULE)
		var value := lerpf(rail.min_value, rail.max_value, t)
		if not _compact or is_zero_approx(value):
			continue
		var text := (str(roundi(value)) + "°" if exact.suffix == "°" else str(roundi(value * 100.0)) + "%") if _deck_scale else String.num(value, 0 if rail.step >= 1 else 2)
		var width := face.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x
		var at := clampf(x - width * 0.5, 0.0, maxf(0, rail.size.x - width))
		var mark := Rect2(at, y + 2, width, 10)
		var end_width := face.get_string_size(str(roundi(rail.max_value)) + ("°" if exact.suffix == "°" else "%") if _deck_scale else String.num(rail.max_value, 2), HORIZONTAL_ALIGNMENT_LEFT, -1, points).x
		if tick < steps and at + width + 2 > rail.size.x - end_width:
			continue
		if at < last or (zero.visible and mark.intersects(zero.get_rect().grow(1))):
			continue
		rail.draw_string(face, Vector2(at, custom_minimum_size.y - 2.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, points, Color("#b8c8cc"))
		last = at + width + 2.0


func _place_zero() -> void:
	zero.visible = rail.min_value <= 0.0 and rail.max_value >= 0.0 and rail.max_value > rail.min_value
	zero.disabled = not rail.editable
	if not zero.visible:
		return
	var x := lerpf(6.0, rail.size.x - 6.0, inverse_lerp(rail.min_value, rail.max_value, 0.0))
	var extent := Vector2(18, 12) if _deck_scale else (Vector2(12, 11) if _compact else Vector2(18, 12))
	zero.position = Vector2(clampf(x - extent.x * 0.5, 0.0, maxf(0.0, rail.size.x - extent.x)), (custom_minimum_size.y if _compact else rail.size.y) - extent.y)
	zero.size = extent
