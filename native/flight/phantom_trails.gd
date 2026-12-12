extends MeshInstance3D
## Road's phantom-look.js records the world position of each measured pod and
## booster. The two white tip wakes use measured wing loading. All eight share
## one fixed line buffer on the aircraft layer.

const PODS := ["FL", "FR", "RL", "RR"]
const JOINTS := ["pod_FL", "pod_FR", "pod_RL", "pod_RR"]
const BOOSTERS := ["left", "right"]
const WINGS := ["wing_left", "wing_right"]
const EXHAUSTS := 6
const STATIONS := 8
const SAMPLES := 32
const VERTICES := STATIONS * (SAMPLES - 1) * 2
const INTERVAL := 0.08
const LIFETIME := 2.0
const VAPOUR_LIFETIME := 0.32
const MIN_THRUST := 0.02

var _airframe: Node3D
var _lines := ArrayMesh.new()
var _xyz := PackedByteArray()
var _rgba := PackedByteArray()
var _times := PackedFloat64Array()
var _positions := PackedVector3Array()
var _strength := PackedFloat32Array()
var _run := ""
var _last := -INF
var _last_position := Vector3.ZERO
var _head := -1
var _count := 0
var _drawn := 0
var _active := 0
var _panels: Array[MeshInstance3D] = [null, null]
var _tips: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _current_tips: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _slides: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]
var _exhaust_colour := Color("#72ccff").srgb_to_linear()
var _vapour_colour := Color("#eaf4ff").srgb_to_linear()


func _ready() -> void:
	_airframe = get_parent() as Node3D
	top_level = true
	global_transform = Transform3D.IDENTITY
	name = "Measured Phantom exhaust trails"
	layers = 2
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = false
	material.albedo_color = Color(1, 1, 1, 0.65)
	material.render_priority = -1
	material_override = material
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	points.resize(VERTICES)
	colors.resize(VERTICES)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_COLOR] = colors
	_lines.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays, [], {}, Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE)
	mesh = _lines
	_xyz.resize(VERTICES * 12)
	_rgba.resize(VERTICES * 4)
	_times.resize(SAMPLES)
	_positions.resize(SAMPLES * STATIONS)
	_strength.resize(SAMPLES * STATIONS)
	hide()
	_airframe.visibility_changed.connect(_on_visibility_changed)


func setup(model: Node3D) -> void:
	clear()
	_panels.fill(null)
	# The CAD labels are mirrored. Bind by the actual slide's physics key.
	for cad: String in ["L", "R"]:
		var panel := model.find_child("A10_WING_%s_PANEL_CFRP_TORSION_BOX" % cad, true, false) as MeshInstance3D
		if panel == null or panel.mesh == null or panel.mesh.get_surface_count() != 1:
			continue
		var joint: Dictionary = panel.get_parent().get_meta("extras", {})
		var side := WINGS.find(joint.get("phantom_joint"))
		var travel: Variant = joint.get("range_m")
		if side < 0 or not travel is Array or travel.size() != 2 or travel[1] <= travel[0]:
			continue
		# The trailing corner is a real vertex at (-1.46, ±2.429, 0.984787)
		# in the pinned panel. Retain its camber and the slide's incidence.
		var box := panel.mesh.get_aabb()
		var edge := box.end.y if side == 0 else box.position.y
		var vertices: PackedVector3Array = panel.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for vertex in vertices:
			if absf(vertex.y - edge) < 0.0001 and absf(vertex.x - box.position.x) < 0.0001:
				_tips[side] = vertex
				_panels[side] = panel
				_slides[side] = Vector2(travel[0], travel[1])
				break


func _wing_fraction(truth: Dictionary, side: int) -> Variant:
	var aero: Variant = truth.get("aero")
	var surfaces: Variant = aero.get("surfaces") if aero is Dictionary else null
	var phantom: Variant = truth.get("phantom")
	var joints: Variant = phantom.get("joints") if phantom is Dictionary else null
	var key: String = WINGS[side]
	var position_m: Variant = joints.get(key) if joints is Dictionary else null
	if not surfaces is Array or not _finite(position_m):
		return null
	var row: Variant = null
	for surface in surfaces:
		if surface is Dictionary and surface.get("name") == key:
			if row != null:
				return null
			row = surface
	if row == null:
		return null
	var q: Variant = row.get("q_pa")
	var cl: Variant = row.get("cl")
	if not _finite(q) or not _finite(cl) or q < 0.0 or row.get("active", true) != true:
		return null
	var slide := _slides[side]
	var extension := inverse_lerp(slide.x, slide.y, float(position_m))
	# Dynamic pressure gives equivalent airspeed even in a crosswind. These
	# gradual visual thresholds do not alter lift or model ambient humidity.
	var airspeed := sqrt(2.0 * float(q) / 1.225)
	var load_pa := float(q) * absf(float(cl))
	if not is_finite(load_pa) or load_pa <= 300.0 or airspeed <= 28.0 or extension <= 0.5:
		return null
	return 0.32 * smoothstep(28.0, 60.0, airspeed) * smoothstep(0.5, 0.97, extension) \
			* smoothstep(300.0, 4000.0, load_pa)


func _on_visibility_changed() -> void:
	if not _airframe.is_visible_in_tree():
		clear()


func clear() -> void:
	hide()
	if _drawn:
		_xyz.fill(0)
		_rgba.fill(0)
		_drawn = 0
	_last = -INF
	_head = -1
	_count = 0
	_active = 0


static func _finite(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)


func _anchor(truth: Dictionary) -> Vector3:
	# A repeated packet may still be interpolating on screen. Use the original
	# pose to distinguish a paused clock from a same-time relocation.
	var poses: Variant = truth.get("body_poses")
	var body: Variant = poses.get("airframe") if poses is Dictionary else null
	var point: Variant = body.get("position") if body is Dictionary else null
	if point is Array and point.size() == 3 and _finite(point[0]) and _finite(point[1]) and _finite(point[2]):
		return Vector3(point[0], point[1], point[2])
	return _airframe.global_position


func sample(truth: Dictionary, run_id: String, pods: Dictionary, boosters: Dictionary) -> void:
	var stamp: Variant = truth.get("t_s")
	if not _finite(stamp):
		clear()
		return
	var now := float(stamp)
	var anchor := _anchor(truth)
	if not anchor.is_finite():
		clear()
		return
	# Use the same discontinuity limits as the native pose playback.
	if run_id != _run or now < _last or now - _last > 0.35 \
			or anchor.distance_squared_to(_last_position) > 80.0 * 80.0 \
			or (now == _last and anchor != _last_position):
		clear()
	_run = run_id
	_last = now
	_last_position = anchor
	var append := _head < 0 or now - _times[_head] >= INTERVAL - 1e-9
	if append:
		_head = (_head + 1) % SAMPLES
		_count = mini(_count + 1, SAMPLES)
		_times[_head] = now
	var dirty := append
	for station in STATIONS:
		var source: Variant
		if station >= EXHAUSTS:
			source = _panels[station - EXHAUSTS]
		elif station < 4:
			source = pods.get(PODS[station], pods.get(JOINTS[station]))
		else:
			source = boosters.get(BOOSTERS[station - 4])
		var valid: bool = typeof(source) == TYPE_OBJECT and is_instance_valid(source) and source is Node3D and source.is_inside_tree()
		var power: Variant = null
		if valid:
			power = _wing_fraction(truth, station - EXHAUSTS) if station >= EXHAUSTS else source.get(&"measured_fraction")
		var slot := _head * STATIONS + station
		var bit := 1 << station
		if not _finite(power) or not source.global_position.is_finite():
			# Missing telemetry removes only that station. A measured shutdown
			# instead leaves its existing points to fade on the simulation clock.
			if _active & bit:
				for i in SAMPLES:
					_strength[i * STATIONS + station] = 0.0
				_active &= ~bit
				dirty = true
			_strength[slot] = 0.0
			continue
		if station >= EXHAUSTS:
			var side := station - EXHAUSTS
			var tip: Vector3 = source.to_global(_tips[side])
			if _strength[slot] > 0.0 and _current_tips[side] != tip:
				dirty = true
			_current_tips[side] = tip
		if now != _times[_head]:
			continue
		if append or not (_active & bit):
			_positions[slot] = _current_tips[station - EXHAUSTS] if station >= EXHAUSTS else source.global_position
		var value := clampf(float(power), 0.0, 1.0)
		if station < EXHAUSTS and value <= MIN_THRUST:
			value = 0.0
		if append or not is_equal_approx(_strength[slot], value):
			_strength[slot] = value
			_active |= bit
			dirty = true
	if dirty:
		_upload(now)


func _vertex(index: int, point: Vector3, brightness: float, vapour := false) -> void:
	_xyz.encode_float(index * 12, point.x)
	_xyz.encode_float(index * 12 + 4, point.y)
	_xyz.encode_float(index * 12 + 8, point.z)
	var tint := (_vapour_colour if vapour else _exhaust_colour) * clampf(brightness, 0.0, 1.0)
	tint.a = 1.0
	_rgba.encode_u32(index * 4, tint.to_abgr32())


func _upload(now: float) -> void:
	var size := 0
	var bounds := AABB()
	for age in range(1, _count):
		var first := (_head - age + SAMPLES) % SAMPLES
		var second := (first + 1) % SAMPLES
		var seconds := now - _times[first]
		if seconds > LIFETIME:
			break
		for station in STATIONS:
			var vapour := station >= EXHAUSTS
			var duration := VAPOUR_LIFETIME if vapour else LIFETIME
			if seconds > duration:
				break
			var a := first * STATIONS + station
			var b := second * STATIONS + station
			if _strength[a] <= 0.0 or _strength[b] <= 0.0 or _positions[a] == _positions[b]:
				continue
			_vertex(size, _positions[a], _strength[a] * (1.0 - seconds / duration), vapour)
			_vertex(size + 1, _positions[b], _strength[b] * (1.0 - (now - _times[second]) / duration), vapour)
			bounds = bounds.expand(_positions[a]) if size else AABB(_positions[a], Vector3.ZERO)
			bounds = bounds.expand(_positions[b])
			size += 2
	# Connect each strip to its moving, displayed tip between stored samples.
	# This endpoint is never pushed into history or extrapolated past the model.
	for side in 2:
		var index := _head * STATIONS + EXHAUSTS + side
		var point := _current_tips[side]
		if _strength[index] <= 0.0 or point == _positions[index]:
			continue
		var fade := 1.0 - (now - _times[_head]) / VAPOUR_LIFETIME
		_vertex(size, _positions[index], _strength[index] * fade, true)
		_vertex(size + 1, point, _strength[index], true)
		bounds = bounds.expand(_positions[index]) if size else AABB(_positions[index], Vector3.ZERO)
		bounds = bounds.expand(point)
		size += 2
	if size == 0:
		hide()
		return
	for i in range(size, _drawn):
		_vertex(i, Vector3.ZERO, 0.0)
	_drawn = size
	custom_aabb = bounds.grow(0.1)
	_lines.surface_update_vertex_region(0, 0, _xyz)
	_lines.surface_update_attribute_region(0, 0, _rgba)
	show()
