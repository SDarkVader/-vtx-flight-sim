extends Node3D
## A short surface disturbance at the measured, loaded skis. The boat's
## pose player runs first. New contacts use the displayed transform and
## old ones stay in world space through turns. No state goes to the solver.

const WAKE := preload("res://flight/ricochet_wake.gdshader")
const SIDES := ["port", "stbd", "aft"]
const HISTORY := 32
const STEP := 1.0 / 30.0
const STALE := 0.35

class Station extends MultiMeshInstance3D:
	var origin_local := Vector3.ZERO
	var strength := 0.0
	var across := 0.0
	var speed := 0.0
	var cursor := 0

	func clear() -> void:
		strength = 0.0
		cursor = 0
		if multimesh.visible_instance_count != 0:
			multimesh.visible_instance_count = 0

	func deposit(point: Vector3, forward: Vector3, clock: float) -> void:
		var axis := Basis(forward, Vector3.UP, forward.cross(Vector3.UP))
		var frame := Transform3D(axis, point)
		var data := Color(clock, strength, across, speed)
		# One patch of entrained foam and two spray flecks per stamp.
		for i in 3:
			multimesh.set_instance_transform(cursor * 3 + i, frame)
			multimesh.set_instance_custom_data(cursor * 3 + i, data)
		cursor = (cursor + 1) % HISTORY
		multimesh.visible_instance_count = mini(HISTORY * 3, multimesh.visible_instance_count + 3)


var _stations: Array[Station] = []
var _material := ShaderMaterial.new()
var _run := ""
var _stamp := -INF
var _time := 0.0
var _silence := 0.0
var _rate := 1.0
var _level := 0.0
var _last := -INF
var _previous := Vector3.INF


func _ready() -> void:
	_material.shader = WAKE
	_material.render_priority = 2
	var patch := QuadMesh.new()
	for key in SIDES:
		var batch := Station.new()
		batch.name = "Ski_" + key
		batch.top_level = true
		batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		batch.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		batch.material_override = _material
		batch.extra_cull_margin = 7.0
		var particles := MultiMesh.new()
		particles.transform_format = MultiMesh.TRANSFORM_3D
		particles.use_custom_data = true
		particles.mesh = patch
		particles.instance_count = HISTORY * 3
		particles.visible_instance_count = 0
		batch.multimesh = particles
		add_child(batch)
		batch.global_transform = Transform3D.IDENTITY
		_stations.append(batch)
	clear()


func clear() -> void:
	for batch in _stations:
		batch.clear()
	_previous = Vector3.INF
	_last = -INF
	set_process(false)


static func _finite(x: Variant) -> bool:
	return (x is float or x is int) and is_finite(x)


static func _triple(p: Variant) -> bool:
	return p is Array and p.size() == 3 and _finite(p[0]) and _finite(p[1]) and _finite(p[2])


func _load_ski(batch: Station, ski: Variant, pose: Variant, side: int, speed: float, inverse: Transform3D) -> bool:
	if not ski is Dictionary or not pose is Dictionary or not _triple(pose.get("position")) \
			or not _triple(ski.get("force_w_n")) or ski.get("regime") not in ["planing", "nose_dug", "submerged"]:
		return false
	for key in ["u_mps", "wetted_length_m", "d_te_m", "d_le_m"]:
		if not _finite(ski.get(key)):
			return false
	var wet := float(ski.wetted_length_m)
	var pressure := float(ski.force_w_n[2])
	var flow := absf(float(ski.u_mps))
	if wet < 0.01 or maxf(ski.d_te_m, ski.d_le_m) <= 0.0 or pressure <= 45.0 or flow <= 0.8:
		return false
	# Only a surface-piercing strut makes a visible track above a wet foil.
	var piercing := 1.0
	if ski.regime == "submerged":
		if not _finite(ski.get("strut_immersed_m")) or ski.strut_immersed_m <= 0.0:
			return false
		piercing = 0.54
	var p: Array = pose.position
	batch.origin_local = inverse * Vector3(p[0], p[1], p[2])
	if batch.origin_local.length() > 7.0 or absf(p[2] - _level) > 1.4:
		return false
	var loading := smoothstep(45.0, 2200.0, pressure) * smoothstep(0.01, 0.35, wet)
	batch.strength = sqrt(loading) * smoothstep(0.8, 9.0, minf(speed, flow)) * piercing
	batch.across = [-1.0, 1.0, 0.0][side]
	batch.speed = minf(flow, 45.0) * signf(ski.u_mps)
	return batch.strength > 0.003


func sample(view: Dictionary, boat: Dictionary, base: Transform3D) -> void:
	var harbour: Variant = view.get("harbour")
	var rate: Variant = view.get("time_scale", 1.0)
	var run: Variant = view.get("run_id")
	if view.get("vehicle_family") != "ricochet" or view.get("active") != true or view.get("paused") != false or not run is String or run.is_empty() \
			or boat.get("active", true) != true or boat.get("dockedAt") != null or boat.get("crashed") != false \
			or boat.get("capsized") != false or boat.get("run_id", run) != run or not boat.get("skis") is Dictionary \
			or not _finite(boat.get("speed_mps")) or boat.speed_mps <= 0.8 or not _finite(rate) or rate <= 0.0 \
			or not harbour is Dictionary or harbour.get("available") != true or harbour.get("selectedId") != boat.id or harbour.get("error") \
			or not _finite(harbour.get("water_level_m")) or not _finite(harbour.get("t_s")) \
			or not view.get("rendering_truth") is Dictionary or view.rendering_truth.get("t_s") != harbour.t_s:
		clear()
		return
	var stamp := float(harbour.t_s)
	if run != _run or stamp < _stamp or stamp - _stamp > 0.50 or _level != harbour.water_level_m:
		clear()
		_run = run
		_stamp = -INF
	if stamp != _stamp:
		_stamp = stamp
		_silence = 0.0
	elif _silence > STALE:
		return
	_rate = rate
	_level = harbour.water_level_m
	var active := false
	var inverse := base.affine_inverse()
	for i in _stations.size():
		var key: String = SIDES[i]
		if _load_ski(_stations[i], boat.skis.get(key), boat.body_poses.get("ski_" + key), i, boat.speed_mps, inverse):
			active = true
		else:
			_stations[i].clear()
	set_process(active)


func _process(delta: float) -> void:
	_silence += delta
	if _silence > STALE or not is_visible_in_tree():
		clear()
		return
	var frame := get_parent_node_3d().global_transform
	var forward := Vector3(frame.basis.x.x, 0.0, frame.basis.x.z).normalized()
	if not frame.is_finite() or forward.length_squared() < 0.9:
		clear()
		return
	if _previous.is_finite() and frame.origin.distance_squared_to(_previous) > 100.0:
		clear()
		return
	_previous = frame.origin
	_time += minf(delta * _rate, 0.1)
	_material.set_shader_parameter("clock_s", _time)
	if _time - _last < STEP:
		return
	_last = _time
	for batch in _stations:
		if batch.strength <= 0.0:
			continue
		var p := frame * batch.origin_local
		p.y = _level + 0.014
		batch.deposit(p, forward, _time)
