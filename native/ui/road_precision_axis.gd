extends HBoxContainer
## Two ways to set the same command. The rail keeps its existing resolution.

const InstrumentStyle = preload("road_instrument_style.gd")

var rail: HSlider
var exact := SpinBox.new()
var zero := Button.new()


func configure(slider: HSlider, title: String, increment: float, unit := "") -> void:
	rail = slider
	add_theme_constant_override("separation", 3)
	add_child(rail)
	rail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rail.custom_minimum_size.x = 28.0
	rail.custom_minimum_size.y = 22.0
	InstrumentStyle.style_axis(rail)
	rail.draw.connect(_draw_graduations)
	exact.custom_minimum_size.x = 58.0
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
	entry.add_theme_font_size_override("font_size", 12)
	entry.add_theme_stylebox_override("normal", InstrumentStyle.rule(Color("#162938")))
	entry.add_theme_stylebox_override("read_only", InstrumentStyle.rule())
	entry.text_submitted.connect(func(_text: String) -> void: entry.release_focus.call_deferred())
	exact.value_changed.connect(_set_exact)
	zero.text = "0"
	zero.tooltip_text = "Set %s to zero" % title
	zero.accessibility_name = zero.tooltip_text
	zero.focus_mode = Control.FOCUS_NONE
	zero.add_theme_font_size_override("font_size", 12)
	InstrumentStyle.style_key(zero)
	zero.pressed.connect(_set_exact.bind(0.0))
	add_child(zero)
	rail.value_changed.connect(func(_value: float) -> void: sync())
	sync()


func sync() -> void:
	exact.editable = rail.editable
	zero.visible = rail.min_value <= 0 and rail.max_value >= 0
	zero.disabled = not rail.editable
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
	var y := floorf(rail.size.y * 0.5) + 6.0
	for tick: int in 5:
		var x := floorf(6.0 + (rail.size.x - 12.0) * tick / 4.0)
		rail.draw_line(Vector2(x, y), Vector2(x, y + (4.0 if tick % 2 == 0 else 2.0)), InstrumentStyle.RULE)
