extends Control
## Maps native flight panels to VTX Studio v2 visual layers.

const StudioProfile = preload("res://tools/studio_profile.gd")
const InstrumentStyle = preload("road_instrument_style.gd")
const LAYERS := {
	&"radio": "shared/#stage/layout/viewport/viewbottom/radio-mini",
	&"pfd": "shared/#stage/layout/viewport/#hud",
	&"quick": "vehicle/phantom/pilot/#controls",
	# Native-only layer, retained by the Studio document even outside its canvas.
	&"down": "shared/#stage/layout/viewport/#road-phantom-down-view",
}
const CAPTIONS := {&"radio": "Cockpit radio", &"pfd": "Flight instruments", &"quick": "Aircraft controls", &"down": "Down view"}
const MARGIN := 11.0
const GAP := 6.0
const GRIP_HEIGHT := 16.0
const DEFAULT_SCALE := {&"pfd": 72.0, &"quick": 74.0}

class FloatingPanel extends Control:
	var content: Control
	var holder := Control.new()
	var outline := PanelContainer.new()
	var shield := Control.new()
	var grip := PanelContainer.new()
	var natural := Vector2.ZERO
	var visual := Vector2.ZERO
	var preferred_scale := 1.0
	var home := Vector2.ZERO

var _profile: StudioProfile
var _layers: Dictionary = {}
var _canvas := Vector2(1920.0, 1080.0)
var _typeface := ""
var _panels: Dictionary[StringName, FloatingPanel] = {}
var _editing := false
var _top := 0.0
var _arrangement_clearance := 0.0
var _queued := false
var _drag := &""
var _drag_offset := Vector2.ZERO
var _drag_start := Vector2.ZERO
var _dragged := false


func _ready() -> void:
	name = "CockpitFloatingPanels"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	resized.connect(_queue_layout)
	get_viewport().size_changed.connect(_queue_layout)


func bind_profile(profile: StudioProfile) -> void:
	if _profile == profile:
		return
	if is_instance_valid(_profile):
		_profile.changed.disconnect(_read_profile)
	_profile = profile
	if is_instance_valid(_profile):
		_profile.changed.connect(_read_profile)
	_read_profile()


func mount_panel(id: StringName, content: Control) -> void:
	if not LAYERS.has(id) or _panels.has(id):
		return
	var panel := FloatingPanel.new()
	panel.name = String(id).capitalize() + "Panel"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.content = content
	_panels[id] = panel
	add_child(panel)
	panel.holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(panel.holder)
	if content.get_parent() == null:
		panel.holder.add_child(content)
	else:
		content.reparent(panel.holder, false)
	content.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	if not _typeface.is_empty():
		_apply_layout_font(content, InstrumentStyle.cockpit_theme(_typeface))
	content.minimum_size_changed.connect(_queue_layout)
	content.visibility_changed.connect(_queue_layout)
	panel.outline.add_theme_stylebox_override("panel", _style(Color("#16272ce8"), Color("#72a6b2")))
	var caption := Label.new()
	caption.text = CAPTIONS[id]
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.outline.add_child(caption)
	panel.add_child(panel.outline)
	panel.shield.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_child(panel.shield)
	panel.grip.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.grip.mouse_default_cursor_shape = Control.CURSOR_DRAG
	panel.grip.tooltip_text = "Move " + CAPTIONS[id].to_lower()
	panel.grip.add_theme_stylebox_override("panel", _style(Color("#223d4a"), Color("#72a6b2")))
	var marks := Label.new()
	marks.text = "·········"
	marks.add_theme_font_size_override("font_size", 10)
	marks.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.grip.add_child(marks)
	panel.add_child(panel.grip)
	panel.grip.gui_input.connect(_drag_input.bind(id))
	panel.grip.hide()
	panel.shield.hide()
	panel.outline.hide()
	_queue_layout()


func set_top_clearance(value: float) -> void:
	if not is_equal_approx(_top, value):
		_top = value
		_queue_layout()


func set_arrangement_clearance(value: float) -> void:
	if not is_equal_approx(value, _arrangement_clearance):
		_arrangement_clearance = value
		_queue_layout()


func _read_profile() -> void:
	var document := _profile.get_layout(LAYERS.values()) if is_instance_valid(_profile) else {}
	var style := _profile.get_theme_settings() if is_instance_valid(_profile) else {}
	var family := str(style.get("font", "Segoe UI")).strip_edges().left(100)
	if family != _typeface:
		_typeface = family
		var selected := InstrumentStyle.cockpit_theme(family)
		for panel: FloatingPanel in _panels.values():
			_apply_layout_font(panel.content, selected)
	var canvas: Dictionary = document.get("canvas", {})
	_canvas = Vector2(maxf(1.0, float(canvas.get("w", 1920.0))), maxf(1.0, float(canvas.get("h", 1080.0))))
	_layers = document.get("layers", {})
	_editing = is_instance_valid(_profile) and _profile.is_arranging()
	if not _editing:
		_stop_drag()
	_queue_layout()


func _apply_layout_font(content: Control, selected: Theme) -> void:
	content.theme = selected
	for child: Node in content.find_children("*", "PanelContainer", true, false):
		if child.has_method("use_layout_font"):
			child.call("use_layout_font", selected)


func _queue_layout() -> void:
	if _queued or not is_inside_tree():
		return
	_queued = true
	_layout.call_deferred()


func _layout() -> void:
	_queued = false
	var area := _draw_area()
	var ordered: Array[StringName] = []
	var desired_width := 0.0
	var desired_height := 0.0
	var canvas_scale := _canvas_scale()
	var forward_display: FloatingPanel
	var instrument: FloatingPanel
	for id: StringName in LAYERS:
		if not _panels.has(id):
			continue
		var panel := _panels[id]
		var layer := _layer(id)
		var included: bool = panel.content.visible and layer.get("hidden") != true
		var opacity := float(layer.get("opacity", 100.0)) / 100.0
		var shown := included and opacity > 0.0
		# A fully transparent layer keeps its layout space without exposing its controls.
		panel.visible = (included or _editing) and area.has_area()
		panel.holder.visible = shown
		panel.outline.visible = _editing and not shown
		panel.grip.visible = _editing
		panel.shield.visible = _editing
		panel.holder.modulate.a = opacity
		if not panel.visible:
			continue
		var explicit_size := Vector2(float(layer.get("w", 0.0)), float(layer.get("h", 0.0))) * canvas_scale
		panel.natural = panel.content.get_combined_minimum_size().ceil().max(explicit_size.min(area.size))
		panel.preferred_scale = float(layer.get("native_scale_percent", DEFAULT_SCALE.get(id, 100.0))) / 100.0
		if id == &"pfd" and takes_bottom_anchor(layer):
			instrument = panel
			continue
		if id == &"pfd" and takes_forward_anchor(layer):
			forward_display = panel
			continue
		if id == &"down":
			_place_down(panel, area)
			continue
		desired_width += panel.natural.x * panel.preferred_scale
		desired_height = maxf(desired_height, (panel.natural.y + _grip_height()) * panel.preferred_scale)
		ordered.append(id)
	if not area.has_area():
		return
	# The user's flight display is anchored to the view itself. Optional controls
	# can use either side, but never displace or rescale the instrument.
	var reserved := Rect2()
	if instrument != null:
		_size_panel(instrument, _contained_scale(instrument, area))
		var home := Vector2(area.get_center().x - instrument.visual.x * 0.5, area.end.y - instrument.visual.y)
		_place_panel(&"pfd", instrument, home, area)
		reserved = Rect2(instrument.position, instrument.visual).grow(GAP)
	ordered.sort_custom(_comes_before)
	var available_width := maxf(1.0, area.size.x - GAP * maxi(0, ordered.size() - 1))
	var scale_factor := minf(1.0, minf(available_width / maxf(1.0, desired_width), area.size.y / maxf(1.0, desired_height)))
	var x := area.position.x
	for id: StringName in ordered:
		var panel := _panels[id]
		_size_panel(panel, scale_factor * panel.preferred_scale)
		var align_right: bool = id == ordered.back() and (&"quick" in ordered)
		var home_x := area.end.x - panel.visual.x if align_right else x
		var home := Vector2(home_x, area.end.y - panel.visual.y)
		if instrument != null and reserved.intersects(Rect2(home, panel.visual)):
			home.y = maxf(area.position.y, reserved.position.y - panel.visual.y)
		_place_panel(id, panel, home, area)
		x += panel.visual.x + GAP
	if forward_display != null:
		_place_forward_display(forward_display, area, ordered)


static func takes_forward_anchor(layer: Dictionary) -> bool:
	return layer.get("native_forward_anchor") == true


static func takes_bottom_anchor(layer: Dictionary) -> bool:
	# Existing hand-placed Studio profiles retain their previous reference point.
	return not takes_forward_anchor(layer) and (layer.get("native_bottom_anchor") == true \
		or (not layer.has("x") and not layer.has("y")))


func _place_forward_display(panel: FloatingPanel, area: Rect2, lower_panels: Array[StringName]) -> void:
	var scale_factor := _contained_scale(panel, area)
	_size_panel(panel, scale_factor)
	var left := area.get_center().x - panel.visual.x * 0.5
	var top := maxf(MARGIN, _top) + GAP
	for id: StringName in lower_panels:
		var lower := _panels[id]
		if lower.position.x < left + panel.visual.x and lower.position.x + lower.visual.x > left:
			top = minf(top, lower.position.y - panel.visual.y - GAP)
	_place_panel(&"pfd", panel, Vector2(left, top), area)


func _place_down(panel: FloatingPanel, area: Rect2) -> void:
	_size_panel(panel, _contained_scale(panel, area))
	_place_panel(&"down", panel, Vector2(area.end.x - panel.visual.x, maxf(88.0, _top)), area)


func _contained_scale(panel: FloatingPanel, area: Rect2) -> float:
	var extent := panel.natural + Vector2(0.0, _grip_height())
	return minf(panel.preferred_scale, minf(area.size.x / maxf(1.0, extent.x), area.size.y / maxf(1.0, extent.y)))


func _place_panel(id: StringName, panel: FloatingPanel, home: Vector2, area: Rect2) -> void:
	# The editor can push a top-anchored panel down to clear its toolbar.
	# The grip and the inverse drag transform must use that same temporary
	# origin. Otherwise even a horizontal drag saves the clearance into Y.
	if _editing and _arrangement_clearance > maxf(MARGIN, _top):
		home.y = maxf(home.y, area.position.y)
	panel.home = home
	var layer := _layer(id)
	var offset := Vector2(float(layer.get("x", 0.0)), float(layer.get("y", 0.0))) * _canvas_scale()
	panel.position = _clamp_position(home + offset, panel, area)


func _size_panel(panel: FloatingPanel, scale_factor: float) -> void:
	var grip_height := _grip_height()
	panel.scale = Vector2.ONE * scale_factor
	panel.size = panel.natural + Vector2(0.0, grip_height)
	panel.visual = panel.size * scale_factor
	panel.grip.size = Vector2(panel.natural.x, GRIP_HEIGHT)
	for widget: Control in [panel.holder, panel.outline, panel.shield]:
		widget.position = Vector2(0.0, grip_height)
		widget.size = panel.natural
	panel.content.size = panel.natural


func _grip_height() -> float:
	return GRIP_HEIGHT if _editing else 0.0


func _drag_input(event: InputEvent, id: StringName) -> void:
	if not _editing or not event is InputEventMouse:
		return
	var panel := _panels[id]
	var mouse := event as InputEventMouse
	var pointer := get_global_transform_with_canvas().affine_inverse() * (panel.grip.get_global_transform_with_canvas() * mouse.position)
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_stop_drag()
			_drag = id
			_drag_offset = pointer - panel.position
			_drag_start = pointer
			_dragged = false
			panel.z_index = 1
		elif _drag == id:
			_stop_drag()
		panel.grip.accept_event()
	elif event is InputEventMouseMotion and _drag == id:
		if (event.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_stop_drag()
			return
		_dragged = _dragged or pointer.distance_to(_drag_start) > 2.0
		if _dragged:
			var position_target := _clamp_position(pointer - _drag_offset, panel, _draw_area())
			_profile.set_layer_offset(LAYERS[id], (position_target - panel.home) / _canvas_scale(),
				id == &"pfd" and takes_forward_anchor(_layer(id)), id == &"pfd" and takes_bottom_anchor(_layer(id)))
		panel.grip.accept_event()


func _stop_drag() -> void:
	if _panels.has(_drag):
		_panels[_drag].z_index = 0
	_drag = &""


func _draw_area() -> Rect2:
	var upper := maxf(MARGIN, _top)
	if _editing:
		upper = maxf(upper, _arrangement_clearance)
	return Rect2(Vector2(MARGIN, upper), Vector2(maxf(0.0, size.x - 2.0 * MARGIN), maxf(0.0, size.y - upper - MARGIN)))


func _canvas_scale() -> Vector2:
	return get_viewport().get_visible_rect().size.max(Vector2.ONE) / _canvas


func _layer(id: StringName) -> Dictionary:
	return _layers.get(LAYERS[id], {})


func _comes_before(first: StringName, second: StringName) -> bool:
	var first_order := float(_layer(first).get("order", 0.0))
	var second_order := float(_layer(second).get("order", 0.0))
	return first_order < second_order if first_order != second_order else LAYERS.keys().find(first) < LAYERS.keys().find(second)


static func _clamp_position(point: Vector2, panel: FloatingPanel, area: Rect2) -> Vector2:
	return point.clamp(area.position, (area.end - panel.visual).max(area.position))


static func _style(background: Color, border: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = background
	box.border_color = border
	box.set_border_width_all(1)
	return box
