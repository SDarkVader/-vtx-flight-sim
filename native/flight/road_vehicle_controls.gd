extends RefCounted
## Convert manual inputs to the wire targets used by Road's additional vehicles.
## The caller supplies the last held command, including edits still in transit.

const Steering = preload("res://flight/steering_response.gd")
const HARPIE_POSTURES := ["standing", "swan_dive", "horizontal_prone"]
const HARPIE_AXES := ["pitch", "roll", "yaw"]
const HELM_AXES := {"pitch": "elevator_deg", "roll": "aileron_deg", "yaw": "rudder_deg"}
const RICOCHET_CHANNELS := [
	"throttle", "rudder_deg", "reverse_bucket", "differential_thrust", "elevator_deg", "aileron_deg",
	"ski_incidence_deg", "ski_differential_deg", "aft_ski_incidence_deg", "ecu_assist",
]
const HYDRO_MODES := {
	"wing_sweep_mode": ["AUTO", "DEPLOY", "SWEEP"],
	"cmg_mode": ["LOCK", "SPORT", "FREE-ROLL", "OFF"],
	"cradle_mode": ["HORIZON-LOCK", "SPORT-BANK", "HULL-LOCK"],
}
const HYDRO_OVERRIDES := [
	"wing_collective_deg", "wing_diff_deg", "xtail_pitch_deg", "xtail_yaw_deg", "xtail_roll_deg", "depth_hold_m",
]
const HYDRO_LIMITS := {
	"wing_collective_deg": 18.0, "wing_diff_deg": 18.0, "xtail_pitch_deg": 25.0,
	"xtail_yaw_deg": 25.0, "xtail_roll_deg": 25.0, "roll_rate_deg_s": 360.0,
}
const POWER_RATE := 0.42
const BALLAST_L_PER_S := 5.0
const MAX_STEP_S := 0.10

var _family := ""
var _drive_key_down := false
var _return_power := -1.0
var _owned_axes: Dictionary = {}
var _direct_targets: Dictionary = {}


func reset_axes() -> void:
	_owned_axes.clear()
	_direct_targets.clear()
	_drive_key_down = false
	_return_power = -1.0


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
			return _meridian_step(family, axes, held, seconds)
		"r6":
			return _r6_step(axes, held, seconds, cockpit_heading)
		"harpie":
			return _direct_step(family, axes, held, seconds, limits, HARPIE_AXES)
		"ricochet":
			return _direct_step(family, axes, held, seconds, limits, HELM_AXES.keys())
	return {}


func _meridian_step(family: String, axes: Dictionary, held: Dictionary, seconds: float) -> Dictionary:
	var patch := {}
	var bike := family == "nevaldi-nv001"
	var road: bool = bike and not held.get("mode", false)
	var pitch := _axis(axes, "pitch")
	var roll := _axis(axes, "roll")
	var yaw := clampf(-_raw_axis(axes, "yaw") - (roll if road else 0.0), -1.0, 1.0)
	var demands := {
		"yaw": Steering.shape(yaw, _steering_gain(axes)),
		"pitch": 0.0 if road else pitch,
		"roll": 0.0 if road else roll,
	}
	if bike:
		demands.brake = maxf(_axis(axes, "brake"), maxf(0.0, -pitch) if road else 0.0)
		if road and axes.get("nv_brake_key", false):
			demands.brake = 1.0
	# Release only the axis we moved, once. A newer exact edit takes
	# precedence over a stationary stick, including when it returns to centre.
	for field: String in demands:
		var demand: float = demands[field]
		var previous: Variant = _owned_axes.get(field)
		if not _direct_moved(field, demand) or demand == held.get(field):
			continue
		if demand != 0.0 or (_number(held.get(field)) and is_equal_approx(previous, held[field])):
			patch[field] = demand
	var rates := {"power": _axis(axes, "lift")}
	if bike:
		rates.lift = _axis(axes, "nv_lift")
		var down: bool = axes.get("nv_drive_key", false)
		var power := float(held.get("power", 0.0))
		# Momentary accelerator. A cut or later lever edit wins, and a
		# pitch key held across a mode change cannot start the motor.
		if power != 1.0:
			_return_power = -1.0
		if road and down and not _drive_key_down and rates.power == 0.0 and power < 1.0:
			_return_power = power
			patch.power = 1.0
		elif _return_power >= 0.0 and (not road or not down or rates.power != 0.0):
			patch.power = _return_power
			_return_power = -1.0
		_drive_key_down = down
	elif held.get("zero_power", false):
		rates.clear()
	if not bike and _number(held.get("trim_ballast_l")):
		var ballast := _axis(axes, "ballast")
		if ballast != 0.0:
			var liters := clampf(float(held.trim_ballast_l) + ballast * seconds * BALLAST_L_PER_S, 0.0, 90.0)
			if liters != held.trim_ballast_l:
				patch.trim_ballast_l = liters
	for field: String in rates:
		var rate: float = rates[field]
		if rate != 0.0:
			var current := float(patch.get(field, held.get(field, 0.0)))
			var value := clampf(current + seconds * rate * POWER_RATE, 0.0 if bike else -1.0, 1.0)
			if value != current:
				patch[field] = value
	return patch


static func _edit_meridian(family: String, field: String, value: Variant, held: Dictionary,
		limits: Dictionary) -> Dictionary:
	var hydro := family == "habilis"
	if field == "mode" or (family == "nevaldi-nv001" and field == "stand_deployed"):
		return {field: value} if value is bool else {}
	if hydro:
		if field in HYDRO_MODES:
			return {field: value} if value in HYDRO_MODES[field] else {}
		if field in ["overboost", "desaturate_cmg"]:
			return {field: value} if value is bool else {}
		if field == "zero_power" and value is bool:
			return {"zero_power": value, "power": 0.0}
		if field in HYDRO_OVERRIDES and value == null:
			return {field: null}
	if not _number(value):
		return {}
	if field == "power":
		if hydro and held.get("zero_power", false):
			return {}
		return {field: clampf(value, -1.0 if hydro else 0.0, 1.0)}
	if field in ["pitch", "roll", "yaw"]:
		var bound := TAU if hydro and field != "yaw" else 1.0
		return {field: clampf(value, -bound, bound)}
	if not hydro:
		return {field: clampf(value, 0.0, 1.0)} if field in ["lift", "brake"] else {}
	if field == "depth_hold_m":
		return {field: clampf(value, 0.0, limits.get("max_depth_m", 7.0))}
	if field == "trim_ballast_l":
		return {field: clampf(value, 0.0, 90.0)}
	if field in HYDRO_LIMITS:
		var bound: float = HYDRO_LIMITS[field]
		return {field: clampf(value, -bound, bound)}
	return {}


static func edit_patch(family: String, field: String, value: Variant, held: Dictionary,
		limits: Dictionary = {}, index: Array = [], keep_other_axis := false) -> Dictionary:
	match family:
		"habilis", "nevaldi-nv001":
			return _edit_meridian(family, field, value, held, limits)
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
			if family == "nevaldi-nv001" and action == "airbrake":
				return {"power": 0.0, "lift": 0.0}
			if action in ["airbrake", "brakes"]:
				return {"power": 0.0}
			if family == "habilis":
				match action:
					"deploy_wings":
						if held.get("overboost") is bool:
							return {"overboost": not held.overboost}
					"pods_vertical", "pods_forward", "stow_wings":
						if held.get("wing_sweep_mode") in HYDRO_MODES.wing_sweep_mode:
							var sweep := {"pods_vertical": "DEPLOY", "pods_forward": "SWEEP", "stow_wings": "AUTO"}
							return {"wing_sweep_mode": sweep[action]}
					"manual_collective":
						var modes: Array = HYDRO_MODES.cmg_mode
						var index := modes.find(held.get("cmg_mode"))
						if index >= 0:
							return {"cmg_mode": modes[(index + 1) % modes.size()]}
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
		var requested := _raw_axis(axes, axis)
		if axis == "yaw":
			requested = Steering.shape(requested, _steering_gain(axes))
		if family == "ricochet":
			var limit := _helm_limit(field, limits)
			if limit.is_empty():
				continue
			requested *= float(limit.max) if requested >= 0.0 else -float(limit.min)
		# Compare in command units, including asymmetric helm limits. A newer
		# exact edit survives stationary input and release until the stick moves.
		var current: Variant = held.get(field)
		if not _direct_change(field, requested, float(current) if _number(current) else NAN):
			continue
		var edit := edit_patch(family, field, requested, held, limits)
		if requested != 0.0 and edit.has(field):
			_direct_targets[field] = edit[field]
		patch.merge(edit)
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
	var yaw := Steering.shape(_raw_axis(axes, "yaw"), _steering_gain(axes))
	if _number_list(held.get("cabin_deg"), 3) and _direct_change("cabin_yaw", yaw, held.cabin_deg[2]):
		patch.merge(_edit_r6("cabin_deg", yaw * 180.0, held, [2]))
		if yaw != 0.0:
			_direct_targets["cabin_yaw"] = yaw * 180.0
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
		var key_x := "x%d" % i
		var key_y := "y%d" % i
		var move_x := _direct_change(key_x, x, tilts[i][0])
		var move_y := _direct_change(key_y, y, tilts[i][1])
		if not move_x and not move_y:
			continue
		# Only reproject a held axis if a newer independent trim has not replaced it.
		var pair := (move_x or _direct_matches(key_x, tilts[i][0])) and (move_y or _direct_matches(key_y, tilts[i][1]))
		if pair:
			tilts[i] = _limit_tilt(20.0 * x, 20.0 * y)
		elif move_x:
			tilts[i][0] = _single_tilt(20.0 * x, tilts[i][1])
		else:
			tilts[i][1] = _single_tilt(20.0 * y, tilts[i][0])
		# Store the actual target after the cone limit, not the raw stick value.
		if x != 0.0 and (move_x or pair):
			_direct_targets[key_x] = tilts[i][0]
		if y != 0.0 and (move_y or pair):
			_direct_targets[key_y] = tilts[i][1]
	if tilts != held.tilt_deg:
		patch.tilt_deg = tilts
	return patch


func _direct_matches(field: String, current: float) -> bool:
	return _direct_targets.has(field) and is_equal_approx(float(_direct_targets[field]), current)


func _direct_change(field: String, demand: float, current: float) -> bool:
	var moved := _direct_moved(field, demand)
	if demand != 0.0:
		return moved
	var ours := _direct_matches(field, current)
	_direct_targets.erase(field)
	return moved and ours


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


static func _steering_gain(axes: Dictionary) -> float:
	return Steering.gain(axes.get("steering_percent", Steering.DEFAULT))


# The two R6 yaw-rate mixers consume the calibrated turn input. Keep
# feedback and individual fan edits independent of the pilot's sensitivity.
# Other vehicles shape their raw axes after combining steering channels.
static func _axis(axes: Dictionary, channel: String) -> float:
	var raw := _raw_axis(axes, channel)
	return raw * _steering_gain(axes) if channel == "yaw" else raw


static func _raw_axis(axes: Dictionary, channel: String) -> float:
	var value: Variant = axes.get(channel)
	return clampf(value, -1.0, 1.0) if _number(value) else 0.0


static func _number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))
