extends Control
## North-up map of the verified Road survey, with live navigation above its base chart.

signal mission_point_selected(point: Vector2)
signal departure_selected(point: Vector2)
signal pick_outside_survey
signal region_changed(regional: bool)

const Layers = preload("road_map_layers.gd")
const AIRCRAFT := Color("#2fe3ff")
const DEPARTURE := Color("#2fe3ff")
const DESTINATION := Color("#ffaa22")
const CHART_INK := Color("#f5f8f1")
const CHART_PANEL := Color("#07131de8")
const TRACK_LIMIT := 600

var _layers := Layers.new()
var _chart := Control.new()
var _chart_available := false
var _position: Variant = null
var _heading: Variant = null
var _velocity: Variant = null
var _track := PackedVector2Array()
var _center := Vector2.ZERO
var _airport_center := Vector2.ZERO
var _airport_span := 2000.0
var _world_span := 16000.0
var _span := _world_span
var _regional := true
var _dragging := false
var _press_start: Variant = null
var _press_action := ""
var _last_pointer := Vector2.ZERO
var _click := Timer.new()
var _pending_departure := false
var _candidate := Vector2.ZERO
var pick_enabled := false
var departure_shortcut := false
var _point_a: Variant = null
var _point_b: Variant = null
var _departure_heading: Variant = null


func _ready() -> void:
	name = "RoadMissionMap"
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	custom_minimum_size = Vector2(170.0, 136.0)
	tooltip_text = "Right-click for start A. Left-click sets the selected marker. Drag to pan, scroll to zoom, double-click to change region."
	# A double-click starts with a complete first click. Keep it local until
	# we can distinguish the region shortcut from a departure edit.
	_click.one_shot = true
	_click.wait_time = 0.45
	add_child(_click)
	_click.timeout.connect(_commit_pick)
	visibility_changed.connect(cancel_pick)
	_chart.name = "SurveyedMapLayers"
	_chart.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_chart.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chart.show_behind_parent = true
	add_child(_chart)
	_chart.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_chart.draw.connect(_draw_chart)
	resized.connect(_redraw_map)


func configure(world: Dictionary) -> void:
	_layers.configure(world)
	_world_span = maxf(100.0, _layers.bounds.size.x)
	_airport_span = minf(_world_span, 1000.0 / (0.12 if _layers.runway.has_area() else 0.5))
	_airport_center = _layers.runway.get_center() - Vector2(0.0, 100.0)
	_point_a = null
	_point_b = null
	show_observation({})
	set_chart_available(_layers.terrain != null)
	_set_region(not world.get("vaderland", {}).is_empty())


func set_chart_available(available: bool) -> void:
	var shown := available and _layers.terrain != null
	if shown != _chart_available:
		cancel_pick()
		_chart_available = shown
		_redraw_map()


func show_observation(observation: Dictionary, record_track := true) -> void:
	var position: Variant = _map_point(observation.get("gnss_xy_m"))
	var heading: Variant = heading_degrees(observation)
	var velocity: Variant = _map_point(observation.get("velocity_world_m_s", observation.get("gnss_velocity_mps")))
	if position == null or not record_track:
		_track.clear()
	elif _track.is_empty() or _track[-1].distance_to(position) >= 2.0:
		_track.append(position)
		if _track.size() > TRACK_LIMIT:
			_track.remove_at(0)
	if position != _position or heading != _heading or velocity != _velocity:
		_position = position
		_heading = heading
		_velocity = velocity
		queue_redraw()


func clear_track() -> void:
	_track.clear()
	queue_redraw()


func show_mission_points(a: Array, b: Array) -> void:
	_point_a = _map_point(a)
	_point_b = _map_point(b)
	queue_redraw()


func on_harbour_water(east_north: Vector2) -> bool:
	return _layers.on_harbour_water(east_north)


func show_departure_heading(bearing: Variant) -> void:
	if bearing != _departure_heading:
		_departure_heading = bearing
		queue_redraw()


func cancel_pick() -> void:
	_pending_departure = false
	if pick_pending():
		queue_redraw()
	_click.stop()
	_press_start = null
	_press_action = ""
	_dragging = false


func pick_pending() -> bool:
	return not _click.is_stopped()


func secondary_pressed() -> bool:
	return _press_action == "departure"


func commit_pending_pick() -> void:
	if pick_pending():
		_click.stop()
		_commit_pick()


func _commit_pick() -> void:
	var for_departure := _pending_departure
	_pending_departure = false
	queue_redraw()
	if pick_enabled and _chart_available and is_visible_in_tree():
		if for_departure:
			if departure_shortcut:
				departure_selected.emit(_candidate)
		else:
			mission_point_selected.emit(_candidate)


func share_chart(source: Control) -> void:
	if source == self:
		return
	_layers = source._layers
	_world_span = source._world_span
	_airport_span = source._airport_span
	_airport_center = source._airport_center
	set_chart_available(source._chart_available)
	_set_region(true)


func focus_on(point: Vector2, span_m: float) -> void:
	if not _chart_available or not point.is_finite() or not is_finite(span_m):
		return
	cancel_pick()
	_center = Vector2(point.x, -point.y)
	_span = clampf(span_m, 100.0, _world_span * 1.1)
	_redraw_map()


func toggle_region() -> void:
	_set_region(not _regional)


func _set_region(regional: bool) -> void:
	cancel_pick()
	_regional = regional
	_span = _world_span if regional else _airport_span
	_center = Vector2.ZERO if regional else _airport_center
	region_changed.emit(regional)
	_redraw_map()


func zoom_at(factor: float, display_point: Vector2) -> void:
	if not _chart_available or not is_finite(factor) or factor <= 0.0:
		return
	cancel_pick()
	var focus := _unproject(display_point)
	_span = clampf(_span * factor, 100.0, _world_span * 1.1)
	_center = focus - (display_point - size * 0.5) / _map_scale()
	_redraw_map()


func _gui_input(event: InputEvent) -> void:
	if not _chart_available:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		# Use the ordinary bounded, delayed A pick. No destination edits,
		# right-button pan or reinterpretation of an active left gesture.
		if event.pressed:
			if departure_shortcut and pick_enabled and not event.double_click and _press_start == null:
				commit_pending_pick()
				_press_start = event.position
				_press_action = "departure"
				_dragging = false
		elif secondary_pressed():
			if departure_shortcut and not _dragging and _press_start.distance_to(event.position) < 5.0:
				_queue_point(event.position)
			_press_start = null
			_press_action = ""
			_dragging = false
	elif event is InputEventMouseMotion and secondary_pressed():
		if not (event.button_mask & MOUSE_BUTTON_MASK_RIGHT):
			cancel_pick()
		elif _press_start.distance_to(event.position) >= 5.0:
			_dragging = true
	elif event is InputEventMouseMotion and _press_start != null:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_press_start = null
			_dragging = false
			return
		var pressed_at: Vector2 = _press_start
		if _dragging or pressed_at.distance_to(event.position) >= 5.0:
			_dragging = true
			_center -= (event.position - _last_pointer) / _map_scale()
			_last_pointer = event.position
			_redraw_map()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			var double_pending: bool = event.double_click and (pick_pending() or not pick_enabled)
			if not event.double_click:
				commit_pending_pick()
			cancel_pick()
			_last_pointer = event.position
			_press_start = event.position
			if double_pending:
				_press_action = "region"
			elif not event.double_click and pick_enabled:
				_press_action = "point"
		else:
			if _press_start != null and not _dragging and _press_start.distance_to(event.position) < 5.0 \
					and Rect2(Vector2.ZERO, size).has_point(event.position):
				if _press_action == "region":
					toggle_region()
				elif _press_action == "point":
					_queue_point(event.position)
			_press_start = null
			_press_action = ""
			_dragging = false
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		zoom_at(0.8 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.25, event.position)
	elif event is InputEventKey and event.pressed and event.keycode in [KEY_PLUS, KEY_EQUAL, KEY_MINUS, KEY_UNDERSCORE]:
		zoom_at(1.4 if event.keycode in [KEY_MINUS, KEY_UNDERSCORE] else 1.0 / 1.4, size * 0.5)
	else:
		return
	accept_event()


func _queue_point(at: Vector2) -> void:
	if not pick_enabled or not Rect2(Vector2.ZERO, size).has_point(at):
		return
	var point := _unproject(at)
	if not _layers.bounds.has_point(point):
		pick_outside_survey.emit()
		return
	_pending_departure = secondary_pressed()
	_candidate = Vector2(point.x, -point.y).snapped(Vector2(0.01, 0.01))
	_click.start()
	queue_redraw()


func _draw_chart() -> void:
	if not _chart_available:
		_chart.draw_rect(Rect2(Vector2.ZERO, size), Layers.BACKGROUND)
		return
	var metres := _map_scale()
	var view := Rect2(_unproject(Vector2.ZERO), size / metres)
	var interval := 1000.0 if size.x / metres > (1000.0 / 0.3) else 200.0
	_layers.draw_geometry(_chart, view, _origin(), metres, interval)


func _draw() -> void:
	if size.x < 35.0 or size.y < 35.0:
		return
	if not _chart_available:
		draw_string(get_theme_default_font(), Vector2(9.0, 23.0), "Surveyed map unavailable", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, CHART_INK)
		return
	var metres := _map_scale()
	var origin := _origin()
	var scale_bar := _scale_bar(metres)
	var exclusions: Array[Rect2] = [scale_bar.bounds, Rect2(Vector2(4.0, 4.0), Vector2(34.0, 31.0))]
	for marker: Variant in [_point_a, _point_b]:
		if marker != null:
			exclusions.append(Rect2(origin + marker * metres - Vector2(9.0, 9.0), Vector2(18.0, 18.0)))
	if _position != null:
		exclusions.append(Rect2(origin + _position * metres - Vector2(13.0, 13.0), Vector2(26.0, 26.0)))
	if _track.size() > 1:
		draw_set_transform(origin, 0.0, Vector2.ONE * metres)
		draw_polyline(_track, Color(AIRCRAFT, 0.74), 1.4 / metres, true)
		draw_set_transform(Vector2.ZERO)
	_layers.draw_place_names(self, origin, metres, exclusions)
	_draw_runway_names(origin, metres)
	if _point_a != null and _departure_heading != null:
		var at: Vector2 = origin + _point_a * metres
		var nose := Vector2.UP.rotated(deg_to_rad(_departure_heading))
		var side := nose.orthogonal() * 5.0
		draw_colored_polygon(PackedVector2Array([at + nose * 21.0,
			at + nose * 9.0 - side, at + nose * 9.0 + side]), DEPARTURE)
	_draw_waypoint(_point_a, "A", DEPARTURE, origin, metres)
	_draw_waypoint(_point_b, "B", DESTINATION, origin, metres)
	if pick_pending():
		var candidate := origin + Vector2(_candidate.x, -_candidate.y) * metres
		draw_circle(candidate, 10.0, CHART_INK, false, 1.5, true)
	if _position != null:
		_draw_aircraft(origin + _position * metres, metres)
	_draw_scale_bar(scale_bar)
	_draw_compass()


func _draw_runway_names(origin: Vector2, metre_scale: float) -> void:
	var runway := _layers.runway
	if _layers.runway_names.size() != 2 or runway.size.y * metre_scale < 5.0:
		return
	var font := get_theme_default_font()
	for index in 2:
		var east := runway.position.x + 60.0 if index == 0 else runway.end.x - 60.0
		var at := origin + Vector2(east, runway.get_center().y) * metre_scale
		var label := _layers.runway_names[index]
		draw_string_outline(font, at + Vector2(-6.0, 5.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 3, Layers.TEXT_OUTLINE)
		draw_string(font, at + Vector2(-6.0, 5.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, CHART_INK)


func _draw_waypoint(point: Variant, label: String, color: Color, origin: Vector2, metre_scale: float) -> void:
	if point == null:
		return
	var at: Vector2 = origin + point * metre_scale
	if not Rect2(Vector2.ZERO, size).grow(8.0).has_point(at):
		return
	draw_circle(at, 8.0, CHART_INK, true, -1.0, true)
	draw_circle(at, 6.6, color, true, -1.0, true)
	var font := get_theme_default_font()
	var text_width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
	draw_string(font, at + Vector2(-text_width * 0.5, 4.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Layers.TEXT_OUTLINE)


func _draw_aircraft(at: Vector2, metre_scale: float) -> void:
	var bearing: Variant = _heading
	if not Rect2(Vector2.ZERO, size).has_point(at):
		var offset := at - size * 0.5
		var fit := (size * 0.5 - Vector2(12.0, 12.0)) / offset.abs().max(Vector2.ONE)
		at = size * 0.5 + offset * minf(fit.x, fit.y)
		bearing = rad_to_deg(atan2(offset.x, -offset.y))
	elif _velocity != null and _velocity.length() > 0.5:
		draw_dashed_line(at, at + _velocity * metre_scale * 2.0, AIRCRAFT, 1.5, 4.0, true, true)
	if bearing == null:
		draw_circle(at, 5.0, AIRCRAFT, true, -1.0, true)
		return
	var angle := deg_to_rad(float(bearing))
	var shape := PackedVector2Array()
	for vertex: Vector2 in [Vector2(0.0, -10.0), Vector2(-6.0, 7.0), Vector2(0.0, 4.0), Vector2(6.0, 7.0)]:
		shape.append(at + vertex.rotated(angle))
	draw_colored_polygon(shape, AIRCRAFT)
	shape.append(shape[0])
	draw_polyline(shape, Layers.TEXT_OUTLINE, 1.5, true)


func _scale_bar(metre_scale: float) -> Dictionary:
	var distance := minf(140.0, size.x * 0.36) / metre_scale
	var magnitude := pow(10.0, floorf(log(distance) / log(10.0)))
	var metres := magnitude
	for multiplier: float in [5.0, 2.0, 1.0]:
		if multiplier * magnitude <= distance:
			metres = multiplier * magnitude
			break
	var pixels := metres * metre_scale
	var label := "%d km" % roundi(metres / 1000.0) if metres >= 1000.0 else "%d m" % roundi(metres)
	return {"pixels": pixels, "text": label, "bounds": Rect2(Vector2(6.0, size.y - 35.0), Vector2(pixels + 22.0, 29.0))}


func _draw_scale_bar(bar: Dictionary) -> void:
	var background: Rect2 = bar.bounds
	var start := background.position + Vector2(9.0, 20.0)
	var end := start + Vector2(bar.pixels, 0.0)
	draw_rect(background, CHART_PANEL)
	draw_polyline(PackedVector2Array([start - Vector2(0.0, 4.0), start, end, end - Vector2(0.0, 4.0)]), CHART_INK, 1.4, true)
	var font := get_theme_default_font()
	draw_string(font, start + Vector2(0.0, -7.0), bar.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, CHART_INK)


func _draw_compass() -> void:
	draw_rect(Rect2(Vector2(6.0, 6.0), Vector2(30.0, 27.0)), CHART_PANEL)
	draw_string(get_theme_default_font(), Vector2(11.0, 25.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, CHART_INK)
	draw_polyline(PackedVector2Array([Vector2(23.0, 20.0), Vector2(27.0, 14.0), Vector2(31.0, 20.0)]), CHART_INK, 1.4, true)
	draw_line(Vector2(27.0, 14.0), Vector2(27.0, 25.0), CHART_INK, 1.4, true)


func _redraw_map() -> void:
	_chart.queue_redraw()
	queue_redraw()


func _map_scale() -> float:
	return maxf(1.0, minf(size.x, size.y)) / _span


func _origin() -> Vector2:
	return size * 0.5 - _center * _map_scale()


func _unproject(display_point: Vector2) -> Vector2:
	return _center + (display_point - size * 0.5) / _map_scale()


static func _map_point(value: Variant) -> Variant:
	if value is Array and value.size() >= 2 and _is_number(value[0]) and _is_number(value[1]):
		return Vector2(float(value[0]), -float(value[1]))
	return null


static func heading_degrees(observation: Dictionary) -> Variant:
	# Road tactical-minimap distinguishes the Phantom's +X and the R6's -Y nose.
	var harpie: Variant = observation.get("roll_pitch_heading_deg")
	if harpie is Array and harpie.size() == 3 and _is_number(harpie[2]):
		return fposmod(float(harpie[2]), 360.0)
	# The Ricochet sensor declares yaw positive nose-left from East.
	if observation.get("action_schema") == "ricochet-1" and _is_number(observation.get("heading_deg")):
		return fposmod(90.0 - float(observation.heading_deg), 360.0)
	var attitude: Variant = observation.get("attitude_deg")
	if attitude is Dictionary and _is_number(attitude.get("yaw")):
		return fposmod(90.0 - float(attitude.yaw), 360.0)
	var xyz: Variant = observation.get("attitude_xyz_deg")
	if xyz is Array and xyz.size() == 3 and xyz.all(_is_number):
		var roll := deg_to_rad(float(xyz[0]))
		var pitch := deg_to_rad(float(xyz[1]))
		var lateral := sin(pitch) * sin(roll)
		var forward := cos(roll)
		if Vector2(lateral, forward).length_squared() > 0.000001:
			return fposmod(180.0 - float(xyz[2]) + rad_to_deg(atan2(lateral, forward)), 360.0)
	return null


static func _is_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))
