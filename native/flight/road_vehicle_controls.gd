extends RefCounted
## Convert manual inputs to the wire targets used by Road's three additional vehicles.
## The caller supplies the last held command, including edits still in transit.

const HARPIE_POSTURES := ["standing", "swan_dive", "horizontal_prone"]
const HARPIE_AXES := ["pitch", "roll", "yaw"]
const HELM_AXES := {"pitch": "elevator_deg", "roll": "aileron_deg", "yaw": "rudder_deg"}
const RICOCHET_CHANNELS := [
	"throttle", "rudder_deg", "reverse_bucket", "differential_thrust", "elevator_deg", "aileron_deg",
	"ski_incidence_deg", "ski_differential_deg", "aft_ski_incidence_deg", "ecu_assist",
]
const POWER_RATE := 0.42
const MAX_STEP_S := 0.10

var _family := ""
var _owned_axes: Dictionary = {}


func reset_axes() -> void:
	_owned_axes.clear()


func step(family: String, axes: Dictionary, held: Dictionary, delta: float,
		cockpit_heading: Variant = null, limits: Dictionary = {}) -> Dictionary:
	if not is_finite(delta):
		return {}
	if family != _family:
		_family = family
		reset_axes()
	var seconds := clampf(delta, 0.0, MAX_STEP_S)
	match family:
		"habilis", "nevaldi-nv001":
			var bike := family == "nevaldi-nv001"
			var power := clampf(float(held.get("power", 0.0)) + seconds * _axis(axes, "lift") * POWER_RATE,
				0.0 if bike else -1.0, 1.0)
			var pitch := _axis(axes, "pitch")
			var roll := _axis(axes, "roll")
			var yaw := clampf(-_axis(axes, "yaw") - (roll if bike else 0.0), -1.0, 1.0)
			var patch := {"power": power, "yaw":yaw, "pitch":0.0 if bike else pitch,
				"roll":0.0 if bike else roll, "brake":maxf(0.0, -pitch) if bike else 0.0}
			if patch.brake > 0.0:
				patch.power = 0.0
			for field in patch.keys():
				if is_equal_approx(float(patch[field]), float(held.get(field, 0.0))):
					patch.erase(field)
			return patch
		"r6":
			return _r6_step(axes, held, seconds, cockpit_heading)
		"harpie":
			return _direct_step(family, axes, held, seconds, limits, HARPIE_AXES)
		"ricochet":
			return _direct_step(family, axes, held, seconds, limits, HELM_AXES.keys())
	return {}


static func edit_patch(family: String, field: String, value: Variant, held: Dictionary,
		limits: Dictionary = {}, index: Array = [], keep_other_axis := false) -> Dictionary:
	match family:
		"r6":
			return _edit_r6(field, value, held, index, keep_other_axis)
		"harpie":
			if field == "posture" and value in HARPIE_POSTURES:
				return {field: value}
			if _number(value) and (field in HARPIE_AXES or field == "throttle"):
				return {field: clampf(value, 0.0 if field == "throttle" else -1.0, 1.0)}
		"ricochet":
			var limit := _helm_limit(field, limits)
			if _number(value) and not limit.is_empty():
				return {field: clampf(value, limit.min, limit.max)}
	return {}


static func action_patch(family: String, action: String, held: Dictionary,
		observation: Dictionary = {}) -> Dictionary:
	match family:
		"habilis", "nevaldi-nv001":
			if action == "legs":
				return {"mode": not held.get("mode", false)}
			if action in ["airbrake", "brakes"]:
				return {"power": 0.0}
		"r6":
			match action:
				"toggle_engine":
					if _number(held.get("engine")):
						return {"engine": 0.0 if held.engine > 0.5 else 1.0}
				"feather":
					return {"engine": 0.0, "collective_deg": [0.0, 0.0, 0.0, 0.0]}
				"toggle_cabin_level":
					if held.get("cabin_level") is bool:
						return {"cabin_level": not held.cabin_level}
				"face_travel":
					return _cabin_face_travel(held, observation)
		"harpie":
			if action in ["pods_vertical", "pods_forward"] and held.get("posture") in HARPIE_POSTURES:
				return {"posture": "standing" if action == "pods_vertical" else "horizontal_prone"}
			if action == "center_axes":
				return {"pitch": 0.0, "roll": 0.0, "yaw": 0.0}
			if action == "cycle_posture":
				var posture := HARPIE_POSTURES.find(held.get("posture"))
				if posture >= 0:
					return {"posture": HARPIE_POSTURES[(posture + 1) % HARPIE_POSTURES.size()]}
		"ricochet":
			if action == "cut_throttle":
				return {"throttle": 0.0}
			if action == "toggle_reverse" and _number(held.get("reverse_bucket")):
				return {"reverse_bucket": 0.0 if held.reverse_bucket >= 0.5 else 1.0}
	return {}


static func _r6_step(axes: Dictionary, held: Dictionary, seconds: float, cockpit_heading: Variant) -> Dictionary:
	if cockpit_heading != null and not _number(cockpit_heading):
		return {}
	# Use the same target increments as Road's 50 ms keyboard mixer.
	var pitch := 1.2 * seconds * _axis(axes, "pitch")
	var roll := 1.2 * seconds * _axis(axes, "roll")
	var lift := 2.4 * seconds * _axis(axes, "lift")
	var x := 3.0 * seconds * _axis(axes, "translate_x")
	var y := 3.0 * seconds * _axis(axes, "translate_y")
	var yaw := 3.0 * seconds * _axis(axes, "yaw")
	if cockpit_heading != null:
		var basis := deg_to_rad(cockpit_heading)
		var c := cos(basis)
		var s := sin(basis)
		var rotated_pitch := c * pitch + s * roll
		roll = s * pitch - c * roll
		pitch = rotated_pitch
		var rotated_x := c * x + s * y
		y = s * x - c * y
		x = rotated_x
	var patch := {}
	var collective: Variant = held.get("collective_deg")
	if (pitch != 0.0 or roll != 0.0 or lift != 0.0) and _number_list(collective, 4):
		# Physical fans are ordered East, North, West, South.
		var differential := [-roll, pitch, roll, -pitch]
		var next: Array = []
		for fan in 4:
			next.append(clampf(collective[fan] + lift + differential[fan], 0.0, 30.0))
		if next != collective:
			patch["collective_deg"] = next
	var tilt: Variant = held.get("tilt_deg")
	if (x != 0.0 or y != 0.0 or yaw != 0.0) and _tilt_targets(tilt):
		var yaw_x := [-yaw, 0.0, yaw, 0.0]
		var yaw_y := [0.0, -yaw, 0.0, yaw]
		var next: Array = []
		for fan in 4:
			next.append(_limit_tilt(tilt[fan][0] + x + yaw_x[fan], tilt[fan][1] + y + yaw_y[fan]))
		if next != tilt:
			patch["tilt_deg"] = next
	return patch


func _direct_step(family: String, axes: Dictionary, held: Dictionary, seconds: float,
		limits: Dictionary, directions: Array) -> Dictionary:
	var patch := {}
	for axis: String in directions:
		var field: String = axis if family == "harpie" else HELM_AXES[axis]
		var requested := _axis(axes, axis)
		var owned := _owned_axes.has(field)
		if requested != 0.0:
			_owned_axes[field] = true
		else:
			_owned_axes.erase(field)
		if requested == 0.0 and not owned:
			continue
		if family == "ricochet":
			var limit := _helm_limit(field, limits)
			if limit.is_empty():
				continue
			requested *= float(limit.max) if requested >= 0.0 else -float(limit.min)
		patch.merge(edit_patch(family, field, requested, held, limits))
	var throttle := _axis(axes, "lift") * POWER_RATE * seconds
	if throttle != 0.0 and _number(held.get("throttle")):
		patch.merge(edit_patch(family, "throttle", float(held.throttle) + throttle, held, limits))
	if family == "ricochet":
		var differential := _axis(axes, "differential") * POWER_RATE * seconds
		if differential != 0.0 and _number(held.get("differential_thrust")):
			patch.merge(edit_patch(family, "differential_thrust", float(held.differential_thrust) + differential, held, limits))
	for field: String in patch.keys():
		if _number(held.get(field)) and is_equal_approx(float(patch[field]), float(held[field])):
			patch.erase(field)
	return patch


func direct_fan_step(axes: Dictionary, held: Dictionary, delta: float, fan: int) -> Dictionary:
	# The earlier native layout commands absolute tilt, not a tilt rate.
	# Only centre axes previously moved by this input, preserving other trims.
	if fan < -1 or fan >= 4 or not is_finite(delta):
		return {}
	var seconds := clampf(delta, 0.0, MAX_STEP_S)
	var patch := {}
	var governor := _axis(axes, "governor")
	if governor != 0.0 and _number(held.get("engine")):
		patch.engine = clampf(held.engine + governor * 0.40 * seconds, 0.0, 1.0)
	var yaw := _axis(axes, "yaw")
	if _number_list(held.get("cabin_deg"), 3) and _direct_moved("cabin_yaw", yaw):
		patch.merge(_edit_r6("cabin_deg", yaw * 180.0, held, [2]))
	var lift := _axis(axes, "lift") * POWER_RATE * seconds * 30.0
	if lift != 0.0 and _number_list(held.get("collective_deg"), 4):
		var collective: Array = held.collective_deg.duplicate()
		for i in 4:
			if fan == -1 or fan == i:
				collective[i] = clampf(collective[i] + lift, 0.0, 30.0)
		if collective != held.collective_deg:
			patch.collective_deg = collective
	if not _tilt_targets(held.get("tilt_deg")):
		return patch
	var tilts: Array = held.tilt_deg.duplicate(true)
	for i in 4:
		var selected := fan == -1 or fan == i
		var x := _axis(axes, "roll") if selected else 0.0
		var y := _axis(axes, "pitch") if selected else 0.0
		var move_x := _direct_moved("x%d" % i, x)
		var move_y := _direct_moved("y%d" % i, y)
		if not move_x and not move_y:
			continue
		if (move_x or x != 0.0) and (move_y or y != 0.0):
			tilts[i] = _limit_tilt(20.0 * x, 20.0 * y)
		elif move_x:
			tilts[i][0] = _single_tilt(20.0 * x, tilts[i][1])
		else:
			tilts[i][1] = _single_tilt(20.0 * y, tilts[i][0])
	if tilts != held.tilt_deg:
		patch.tilt_deg = tilts
	return patch


func _direct_moved(field: String, value: float) -> bool:
	var previous: float = _owned_axes.get(field, 0.0)
	if value == 0.0:
		_owned_axes.erase(field)
	else:
		_owned_axes[field] = value
	return previous != value


static func _single_tilt(value: float, other: float) -> float:
	var room := sqrt(maxf(0.0, 400.0 - other * other))
	return clampf(value, -room, room)


static func _edit_r6(field: String, value: Variant, held: Dictionary, index: Array, keep_other_axis := false) -> Dictionary:
	if field == "cabin_level":
		return {field: value} if value is bool else {}
	if field == "engine":
		return {field: clampf(value, 0.0, 1.0)} if _number(value) else {}
	if field == "tilt_deg":
		return _edit_tilt(value, held.get(field), index, keep_other_axis)
	var wide := field == "collective_deg" and index.is_empty()
	if not _number(value) or (not wide and (index.size() != 1 or not index[0] is int)):
		return {}
	var target: Variant = held.get(field)
	if field == "collective_deg" and _number_list(target, 4):
		target = target.duplicate()
		var demand := clampf(value, 0.0, 30.0)
		if wide:
			target.fill(demand)
		elif index[0] >= 0 and index[0] < 4:
			target[index[0]] = demand
		else:
			return {}
		return {field: target}
	if field == "cabin_deg" and _number_list(target, 3) and index[0] >= 0 and index[0] < 3:
		if index[0] < 2 and held.get("cabin_level") == true:
			return {}
		var limit := 180.0 if index[0] == 2 else 15.0
		target = target.duplicate()
		target[index[0]] = clampf(value, -limit, limit)
		return {field: target}
	return {}


static func _edit_tilt(value: Variant, held: Variant, index: Array, keep_other_axis := false) -> Dictionary:
	if not _tilt_targets(held) or index.size() > 2 or (not index.is_empty() and not index[0] is int):
		return {}
	var fan: int = index[0] if not index.is_empty() else -1
	if fan < -1 or fan >= 4:
		return {}
	var target: Array = held.duplicate(true)
	var fans: Array = [0, 1, 2, 3] if fan < 0 else [fan]
	if index.size() == 2 and index[1] in [0, 1] and index[1] is int and _number(value):
		for i: int in fans:
			if keep_other_axis:
				target[i][index[1]] = _single_tilt(value, target[i][1 - index[1]])
			else:
				target[i][index[1]] = value
				target[i] = _limit_tilt(target[i][0], target[i][1])
	elif index.size() <= 1 and value is Vector2 and value.is_finite():
		for i: int in fans:
			target[i] = _limit_tilt(value.x, value.y)
	else:
		return {}
	return {"tilt_deg": target}


static func _cabin_face_travel(held: Dictionary, observation: Dictionary) -> Dictionary:
	var velocity: Variant = observation.get("gnss_velocity_mps")
	var attitude: Variant = observation.get("attitude_xyz_deg")
	if not _number_list(velocity, 3) or not _number_list(attitude, 3):
		return {}
	if sqrt(velocity[0] * velocity[0] + velocity[1] * velocity[1]) < 0.5:
		return {}
	var yaw := wrapf(rad_to_deg(atan2(velocity[0], -velocity[1])) - float(attitude[2]), -180.0, 180.0)
	return _edit_r6("cabin_deg", yaw, held, [2])


static func _limit_tilt(x: float, y: float) -> Array:
	x = clampf(x, -20.0, 20.0)
	y = clampf(y, -20.0, 20.0)
	var radius := sqrt(x * x + y * y)
	if radius > 20.0:
		var scale := 20.0 / radius
		x *= scale
		y *= scale
	return [x, y]


static func _helm_limit(field: String, limits: Dictionary) -> Dictionary:
	var limit: Variant = limits.get(field)
	if field not in RICOCHET_CHANNELS or not limit is Dictionary or not _number(limit.get("min")) \
			or not _number(limit.get("max")) or limit.min > limit.max:
		return {}
	return limit


static func _tilt_targets(value: Variant) -> bool:
	if not value is Array or value.size() != 4:
		return false
	for fan: Variant in value:
		if not _number_list(fan, 2):
			return false
	return true


static func _number_list(value: Variant, size: int) -> bool:
	if not value is Array or value.size() != size:
		return false
	for entry: Variant in value:
		if not _number(entry):
			return false
	return true


static func _axis(axes: Dictionary, channel: String) -> float:
	var value: Variant = axes.get(channel)
	return clampf(value, -1.0, 1.0) if _number(value) else 0.0


static func _number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))
