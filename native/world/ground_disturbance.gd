extends Node3D
## World-space soil disturbed by measured tyre loads and fan/rotor flow.
## The terrain owner supplies the bare-soil mask and the rendered surface.
## No raycasts, changes to the aircraft, or dependence on the active camera.

const DUST_SHADER := preload("res://world/ground_disturbance.gdshader")
const PODS := ["FL", "FR", "RL", "RR"]
const LIMIT := 96
const STALE_S := 0.35

class Source:
	var point: Vector3
	var direction: Vector3
	var power: float
	var reach := 0.0 # zero denotes a measured contact

class Mote:
	var start: Vector3
	var travel: Vector3
	var rise: float
	var width: float
	var opacity: float
	var life: float
	var age := 0.0
	var grain: bool
	var seed: float

var _dust := MultiMesh.new()
var _motes: Array[Mote] = []
var _sources: Dictionary = {}
var _credit: Dictionary = {}
var _random := RandomNumberGenerator.new()
var _stamp := -INF
var _age := 0.0
var _run: Variant
var _actor_id := 0
var _previous := Vector3.ZERO


func _ready() -> void:
	var cloud := MultiMeshInstance3D.new()
	cloud.name = "LooseSoil"
	cloud.top_level = true # a deposited trail must stay on the ground
	cloud.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cloud.extra_cull_margin = 0.8
	var material := ShaderMaterial.new()
	material.shader = DUST_SHADER
	cloud.material_override = material
	_dust.transform_format = MultiMesh.TRANSFORM_3D
	_dust.use_custom_data = true
	_dust.mesh = QuadMesh.new()
	_dust.instance_count = LIMIT
	_dust.visible_instance_count = 0
	cloud.multimesh = _dust
	add_child(cloud)
	cloud.global_transform = Transform3D.IDENTITY


func clear() -> void:
	_stamp = -INF
	_age = 0.0
	_actor_id = 0
	_reset_cloud()


func _reset_cloud() -> void:
	_sources.clear()
	_credit.clear()
	_motes.clear()
	if _dust.visible_instance_count > 0:
		_dust.visible_instance_count = 0


static func _number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)


static func _vector(value: Variant) -> Vector3:
	if value is Array and value.size() == 3 and _number(value[0]) and _number(value[1]) and _number(value[2]):
		return Vector3(value[0], value[1], value[2])
	return Vector3.INF


static func _pose(value: Variant) -> Variant:
	if not value is Dictionary:
		return null
	var point := _vector(value.get("position"))
	var q: Variant = value.get("quaternion_wxyz")
	if not point.is_finite() or not q is Array or q.size() != 4:
		return null
	for component in q:
		if not _number(component):
			return null
	var rotation := Quaternion(q[1], q[2], q[3], q[0])
	if absf(rotation.length_squared() - 1.0) > 0.01:
		return null
	return Transform3D(Basis(rotation.normalized()), point)


func _contacts(truth: Dictionary, frame: Transform3D) -> void:
	var contact: Variant = truth.get("contact")
	var car: Variant = truth.get("phantom")
	if not contact is Dictionary or not contact.get("samples") is Array or not car is Dictionary:
		return
	var speed: Variant = car.get("wheel_rad_s")
	var tyres: Variant = car.get("wheel_collision_geometry")
	if not speed is Array or speed.size() != 4 or not tyres is Dictionary:
		return
	for sample in contact.samples:
		if not sample is Dictionary or sample.get("other_geom") != "terrain" or not _number(sample.get("normal_force_n")):
			continue
		var tyre := str(sample.get("vehicle_geom", ""))
		var tag := tyre.trim_prefix("tyre_")
		var i := PODS.find(tag)
		if i < 0 or tyre == tag or not _number(speed[i]) or not tyres.get(tag) is Dictionary:
			continue
		var radius: Variant = tyres[tag].get("radius_m")
		var point := _vector(sample.get("position_world_m"))
		if not _number(radius) or radius <= 0.0 or not point.is_finite():
			continue
		var rolling := float(speed[i]) * float(radius) * (1.0 if tag.ends_with("L") else -1.0)
		var power := smoothstep(80.0, 3100.0, sample.normal_force_n) * smoothstep(0.45, 11.0, absf(rolling))
		# A contact patch can have multiple solver points. Emit once per tyre.
		if power <= 0.0 or (_sources.has(tyre) and _sources[tyre].power >= power):
			continue
		var source := Source.new()
		source.point = frame.basis.transposed() * (point - frame.origin)
		source.direction = -Vector3.RIGHT * signf(rolling)
		source.power = power
		_sources[tyre] = source


func _wash(frame: Transform3D, poses: Dictionary, motors: Array, r6: bool) -> void:
	for i in mini(motors.size(), 4):
		var motor: Variant = motors[i]
		if not motor is Dictionary or not _number(motor.get("thrust_n")):
			continue
		var tag := str(motor.get("pod", ""))
		if not r6 and tag not in PODS:
			continue
		var key := "rotor%d" % (i + 1) if r6 else "pod_" + tag
		var induced: Variant = motor.get("induced_mps" if r6 else "v_induced")
		if not _number(induced) or induced <= 2.0 or motor.thrust_n <= 60.0:
			continue
		var pose: Variant = _pose(poses.get(key))
		if pose == null:
			continue
		# Solver thrust axes are rotor +Z on R6 and pod +/-Y on Phantom.
		var outflow := Vector3.FORWARD if r6 else (Vector3.DOWN if tag.ends_with("L") else Vector3.UP)
		var source := Source.new()
		source.point = frame.basis.transposed() * (pose.origin - frame.origin)
		source.direction = frame.basis.transposed() * (pose.basis * outflow)
		source.power = smoothstep(60.0, 3000.0, motor.thrust_n) * smoothstep(2.0, 11.0, induced)
		source.reach = 7.5 if r6 else 4.0
		_sources[key] = source


func _measure(truth: Dictionary) -> void:
	_sources.clear()
	var poses: Variant = truth.get("body_poses")
	var frame: Variant = _pose(poses.get("airframe")) if poses is Dictionary else null
	if frame != null:
		_contacts(truth, frame)
		if truth.get("propulsors") is Array:
			_wash(frame, poses, truth.propulsors, false)
		elif truth.get("rotors") is Array and truth.rotors.size() == 4:
			_wash(frame, poses, truth.rotors, true)
	for key in _credit.keys():
		if not _sources.has(key):
			_credit.erase(key)


func update(view: Dictionary, actor: Node3D, delta: float, is_natural: Callable, height_at: Callable) -> void:
	var truth: Variant = view.get("rendering_truth")
	var rate: Variant = view.get("time_scale", 1.0)
	if not is_instance_valid(actor) or not actor.is_inside_tree() or not actor.is_visible_in_tree() \
			or not is_natural.is_valid() or not height_at.is_valid() or not view.get("active", false) \
			or view.get("paused", false) or not truth is Dictionary or truth.get("crashed", false) \
			or not _number(truth.get("t_s")) or not _number(rate) or rate <= 0.0 \
			or not is_finite(delta) or delta < 0.0 or delta > STALE_S:
		clear()
		return
	var stamp := float(truth.t_s)
	var pose := actor.global_transform
	if not pose.is_finite():
		clear()
		return
	if _actor_id != actor.get_instance_id() or _run != view.get("run_id") or stamp < _stamp \
			or stamp - _stamp > 0.5 or _previous.distance_squared_to(pose.origin) > 900.0:
		clear()
		_actor_id = actor.get_instance_id()
		_run = view.get("run_id")
	_previous = pose.origin
	if stamp != _stamp:
		_stamp = stamp
		_age = 0.0
		_measure(truth)
	else:
		_age += delta
		if _age > STALE_S:
			# Keep the stale stamp latched until a genuinely new sample arrives.
			if not _sources.is_empty() or not _motes.is_empty():
				_reset_cloud()
			return
	var dt := minf(delta * float(rate), 0.1)
	if not _motes.is_empty():
		_advance(dt)
	for key in _sources:
		var source: Source = _sources[key]
		var count := float(_credit.get(key, 0.0)) + dt * (6.0 + 17.0 * source.power)
		_credit[key] = fmod(count, 1.0)
		if count >= 1.0 and _motes.size() < LIMIT:
			_emit(source, pose, is_natural, height_at)


func _emit(source: Source, pose: Transform3D, soil: Callable, height: Callable) -> void:
	# Re-apply the local measurement to the interpolated aircraft pose. Emitted
	# particles remain in world space, even when changing cameras or turning.
	var p := pose * source.point
	var flow := pose.basis * source.direction
	var wash := source.reach > 0.0
	var power := source.power
	if wash and flow.y >= -0.35:
		return
	var h: Variant = height.call(p)
	if not _number(h):
		return
	if wash:
		var distance := (p.y - float(h)) / -flow.y
		if distance <= 0.0 or distance >= source.reach:
			return
		p += flow * distance
		power *= -flow.y * (1.0 - smoothstep(0.2, source.reach, distance))
		h = height.call(p)
	if power < 0.025 or not _number(h) or absf(p.y - float(h)) > 0.25:
		return
	p.y = float(h)
	if soil.call(p) != true:
		return
	var angle := _random.randf_range(0.0, TAU)
	var radial := Vector3(cos(angle), 0.0, sin(angle))
	var along := Vector3(flow.x, 0.0, flow.z)
	var drift := (radial + along if wash else along + 0.65 * radial).normalized()
	var distance := _random.randf_range(0.35, 1.0) * power * (1.5 if wash else 0.9)
	var end := p + drift * distance
	var floor_height: Variant = height.call(end)
	if not _number(floor_height) or absf(float(floor_height) - p.y) > 0.35:
		return
	end.y = float(floor_height)
	if soil.call(end) != true or soil.call(p.lerp(end, 0.5)) != true:
		return
	var mote := Mote.new()
	mote.grain = _random.randf() < 0.28
	mote.start = p
	mote.travel = end - p
	mote.seed = _random.randf()
	mote.life = _random.randf_range(0.18, 0.34) if mote.grain else _random.randf_range(0.46, 0.82)
	mote.rise = 9.81 * mote.life * mote.life / 8.0 if mote.grain else 0.05 + 0.22 * power
	mote.width = _random.randf_range(0.012, 0.032) if mote.grain else _random.randf_range(0.29, 0.59)
	mote.opacity = power * (0.78 if mote.grain else 0.14)
	_motes.append(mote)


func _advance(dt: float) -> void:
	var n := 0
	for mote in _motes:
		mote.age += dt
		var t := mote.age / mote.life
		if t >= 1.0:
			continue
		var u := t if mote.grain else t * (2.0 - t)
		var p := mote.start + u * mote.travel
		p.y += 0.014 + mote.rise * (4.0 * t * (1.0 - t) if mote.grain else u)
		var width := mote.width if mote.grain else mote.width * (0.24 + u)
		var alpha := mote.opacity * smoothstep(0.0, 0.10, t) * (1.0 - smoothstep(0.2, 1.0, t))
		_dust.set_instance_transform(n, Transform3D(Basis.IDENTITY, p))
		_dust.set_instance_custom_data(n, Color(width, alpha, mote.seed, float(mote.grain)))
		_motes[n] = mote
		n += 1
	_motes.resize(n)
	_dust.visible_instance_count = n
