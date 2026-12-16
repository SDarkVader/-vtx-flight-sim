extends Label
## In-memory split timing for the F01 circuit. Only advances when a live
## vehicle passes through a surveyed entrance plane in the forward direction.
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


func _reset() -> void:
	_session = ""
	_time = -1.
	_start = -1.
	_next = 0
	_last = -1.
	hide()


static func _stamp(t: float) -> String:
	var cs := roundi(t*100.)
	return "%02d:%02d.%02d" % [cs/6000,(cs/100)%60,cs%100]


func update_lap(state: Dictionary, course: Dictionary) -> void:
	var position: Array = state.get("rendering_truth",{}).get("body_poses",{}).get("airframe",{}).get("position",[])
	if course.is_empty() or not state.get("active",false) or state.get("vehicle_family") != "nevaldi-nv001" or position.size()!=3:
		_reset()
		return
	var current := Vector3(position[0],position[1],position[2])
	var t := float(state.t)
	if _session != state.run_id or t < _time or current.distance_to(_point)>100. or current.y<5200.:
		_reset()
		_session = state.run_id
	if t == _time:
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
