extends Label
## In-memory timing from live simulator positions and simulation time only.
const Stages := preload("res://world/meridian_stages.gd")
var _stages: Array[Dictionary] = []
var _terrain: Callable
var _stage: Dictionary = {}
var _stage_next := 0
var _stage_start := -1.0
var _stage_finish := -1.0
var _session := ""
var _point := Vector3.ZERO
var _time := -1.
var _start := -1.
var _next := 0
var _last := -1.


func _ready() -> void:
	hide()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	offset_left = 8.0
	offset_right = -8.0
	autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_theme_color_override("font_color",Color("#b6edfc"))
	add_theme_color_override("font_outline_color",Color("#031422"))
	add_theme_constant_override("outline_size",6)
	add_theme_font_size_override("font_size",16)


func configure_stages(survey: Dictionary, terrain_height_at: Callable) -> void:
	_reset()
	_stages = Stages.courses(survey)
	_terrain = terrain_height_at


func _reset() -> void:
	_session = ""
	_time = -1.
	_stage = {}
	_stage_next = 0
	_stage_start = -1.0
	_stage_finish = -1.0
	_reset_lap()


func _reset_lap() -> void:
	_start = -1.
	_next = 0
	_last = -1.
	hide()


static func _stamp(t: float) -> String:
	var cs := roundi(t*100.)
	return "%02d:%02d.%02d" % [cs/6000,(cs/100)%60,cs%100]


func update_lap(state: Dictionary, course: Dictionary) -> void:
	var position: Array = state.get("rendering_truth",{}).get("body_poses",{}).get("airframe",{}).get("position",[])
	if not state.get("active",false) or state.get("vehicle_family") != "nevaldi-nv001" or position.size()!=3:
		_reset()
		return
	var current := Vector3(position[0],position[1],position[2])
	var t := float(state.t)
	if not current.is_finite() or not is_finite(t) or t < 0.0:
		_reset()
		return
	if _session != state.run_id or t < _time or current.distance_to(_point)>100.:
		_reset()
		_session = state.run_id
	if t == _time:
		return
	if _update_stage(current, t):
		_point = current
		_time = t
		return
	if current.y < 5200.0 or course.is_empty():
		_reset_lap()
		_point = current
		_time = t
		return
	var gates: Array = course.checkpoints
	var warning := ""
	for gate: Dictionary in gates:
		var center := Vector3(gate.center[0],gate.center[1],gate.center[2])
		var r := current-center
		if r.length_squared()>250.*250.:
			continue
		var heading := Vector3(cos(gate.yaw_rad),sin(gate.yaw_rad),0.)
		var d := r.dot(heading)
		var previous := (_point-center).dot(heading)
		var index := int(gate.index)
		if index==0 and d > -240. and d < 24.:
			warning = "BRAKE   /   F01 right bend"
		elif d < 0.:
			warning = "CP %02d   /   %.0f m" % [index,-d]
		if _time<0. or previous>=0. or d<0. or index!=_next:
			continue
		var fraction := -previous/(d-previous)
		var hit := _point.lerp(current,fraction)-center
		if absf(hit.z)>2.6 or absf(hit.dot(Vector3(-heading.y,heading.x,0.)))>4.:
			continue
		var split := lerpf(_time,t,fraction)
		if index==0:
			if _start>=0.:
				_last = split-_start
			_start = split
		_next = (index+1)%gates.size()
	_point = current
	_time = t
	var parts := PackedStringArray()
	if _start>=0.:
		parts.append("F01   %s" % _stamp(t-_start))
		if _last>=0.:
			parts.append("LAST   %s" % _stamp(_last))
		if warning.is_empty():
			parts.append(("NEXT   CP %02d" % _next) if _next else "RETURN   F01")
	if not warning.is_empty():
		parts.append(warning)
	text = "     ·     ".join(parts)
	visible = not parts.is_empty()


func _crossing(current: Vector3, t: float, gate: Dictionary) -> float:
	if _time < 0.0:
		return -1.0
	var center: Vector2 = gate.center
	var forward: Vector2 = gate.forward
	var before := (Vector2(_point.x, _point.y) - center).dot(forward)
	var after := (Vector2(current.x, current.y) - center).dot(forward)
	if before >= 0.0 or after < 0.0:
		return -1.0
	var fraction := -before / (after - before)
	var hit := _point.lerp(current, fraction)
	if absf((Vector2(hit.x, hit.y) - center).cross(forward)) > gate.half_width:
		return -1.0
	# The bridge deck stands well above the ground in the gorge.
	var level: float = gate.deck if gate.deck != null else _terrain.call(Vector3(hit.x, 0, -hit.y))
	if not is_finite(level) or absf(hit.z - level) > 2.6:
		return -1.0
	return lerpf(_time, t, fraction)


func _update_stage(current: Vector3, t: float) -> bool:
	var xy := Vector2(current.x, current.y)
	if not _stage.is_empty() and not _stage.bounds.has_point(xy):
		_stage = {}
		_stage_finish = -1.0
	if _stage.is_empty():
		for stage in _stages:
			var line: Dictionary = stage.gates[0]
			var delta: Vector2 = line.center - xy
			if delta.length_squared() > 120.0 * 120.0:
				continue
			var start := _crossing(current, t, line)
			if start >= 0.0:
				_reset_lap()
				_stage = stage
				_stage_start = start
				_stage_next = 1
				break
			if delta.dot(line.forward) > 0.0:
				text = "%s   ·   START   %.0f m   ·   %.3f km" % [stage.name, delta.length(), stage.length_m / 1000.0]
				show()
				return true
		if _stage.is_empty():
			return false
	if _stage_finish < 0.0:
		var split := _crossing(current, t, _stage.gates[_stage_next])
		if split >= 0.0:
			_stage_next += 1
			if _stage_next == _stage.gates.size():
				_stage_finish = split
	if _stage_finish >= 0.0:
		text = "%s   ·   FINISH   %s" % [_stage.name, _stamp(_stage_finish - _stage_start)]
		if _stage.name == Stages.FALLS:
			text += "   ·   Drop ahead"
		if xy.distance_to(_stage.gates[-1].center) > 250.0:
			_stage = {}
			_stage_finish = -1.0
			return false
	else:
		var gate: Dictionary = _stage.gates[_stage_next]
		var distance := xy.distance_to(gate.center)
		text = "%s   %s   ·   %s   %.0f m" % [_stage.name, _stamp(t - _stage_start), gate.label, distance]
		if _stage.name == Stages.FALLS and _stage_next == _stage.gates.size() - 1 and distance < 250.0:
			text += "   ·   Drop past finish"
	show()
	return true
