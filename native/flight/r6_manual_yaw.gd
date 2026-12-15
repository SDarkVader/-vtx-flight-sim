extends RefCounted
## Manual Argon heading channel. Only the tangential differential is owned.
## The caller keeps the normal raw mixer for direct individual fan edits.
const Controls = preload("res://flight/road_vehicle_controls.gd")
const TURN_RATE := 8.0
const MAX_CORRECTION := 4.0
var target := NAN
var last_t := NAN


func reset() -> void:
	target = NAN
	last_t = NAN


func mix(obs: Dictionary, axes: Dictionary, held: Dictionary, delta: float, cabin: Variant) -> Dictionary:
	var attitude: Variant = obs.get("attitude_xyz_deg")
	var gyro: Variant = obs.get("gyro_world_deg_s")
	var time: Variant = obs.get("t_s")
	var manual := axes.duplicate()
	var turn := Controls._axis(axes, "yaw")
	manual.yaw = 0.0
	var patch := Controls._r6_step(manual, held, clampf(delta, 0.0, 0.1), cabin)
	var tilt: Variant = patch.get("tilt_deg", held.get("tilt_deg"))
	if not Controls._tilt_targets(tilt) or not Controls._number_list(attitude, 3) or not Controls._number_list(gyro, 3) or not Controls._number(time):
		reset()
		return patch
	var yaw := float(attitude[2])
	if not is_finite(last_t) or time < last_t or time - last_t > 0.5:
		target = yaw
		last_t = time
	# E/right is clockwise. World yaw is positive counterclockwise.
	target = wrapf(target - turn * TURN_RATE * minf(time - last_t, 0.1), -180.0, 180.0)
	last_t = time
	var error := wrapf(yaw - target, -180.0, 180.0)
	# Lower bandwidth than the 50 Hz recorded pilot for the native 10 Hz link.
	var demand := clampf(-0.14 * error - 0.18 * float(gyro[2]), -MAX_CORRECTION, MAX_CORRECTION)
	var previous := 0.25 * float(-tilt[0][0] - tilt[1][1] + tilt[2][0] + tilt[3][1])
	var change := demand - previous
	if absf(change) > 0.004:
		patch.tilt_deg = [
			Controls._limit_tilt(tilt[0][0] - change, tilt[0][1]),
			Controls._limit_tilt(tilt[1][0], tilt[1][1] - change),
			Controls._limit_tilt(tilt[2][0] + change, tilt[2][1]),
			Controls._limit_tilt(tilt[3][0], tilt[3][1] + change),
		]
	return patch
