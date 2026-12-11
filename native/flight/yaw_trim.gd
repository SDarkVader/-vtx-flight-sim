extends RefCounted
## Optional heading hold on top of the Phantom's existing nose-right yaw-rate command.

const FEEDBACK_FRESH_MSEC := 500
const AIRBORNE_DEBOUNCE_S := 0.25
const DIRECT_KEYBOARD_YAW := 0.40
const KEY_STEP_DEG := 2.0
const KEY_SLEW_DEG_S := 7.5
const EDIT_LIMIT_DEG := 30.0
const PHANTOM_YAW_RATE_DEG_S := 20.0
const MAX_TRIM_COMMAND := 0.30
const HEADING_GAIN := 0.55
const RATE_DAMPING := 0.45
const HEADING_DEADBAND_DEG := 0.35
const RATE_DEADBAND_DEG_S := 0.15

var target_heading_deg: Variant = null
var _run_id := ""
var _heading_deg := 0.0
var _rate_deg_s := 0.0
var _received_msec := -1
var _observation_s := -1.0
var _airborne_since_s := -1.0
var _can_trim := false
var _previous_key_direction := 0.0
var _slewing := false


func measured_heading_deg() -> Variant:
	return _heading_deg if _feedback_is_fresh(Time.get_ticks_msec()) else null


func reset() -> void:
	_run_id = ""
	_received_msec = -1
	_observation_s = -1.0
	_airborne_since_s = -1.0
	_can_trim = false
	_previous_key_direction = 0.0
	clear_heading()


func clear_heading() -> void:
	target_heading_deg = null
	_slewing = false


func capture_heading() -> bool:
	if not _can_trim or not _feedback_is_fresh(Time.get_ticks_msec()):
		return false
	target_heading_deg = _heading_deg
	_slewing = false
	return true


func set_feedback(view: Dictionary) -> void:
	var run: Variant = view.get("run_id")
	if not run is String or run.is_empty() or not view.get("active", false) \
			or view.get("mode") != "live" or view.get("authority") != "manual":
		reset()
		return
	if run != _run_id:
		reset()
		_run_id = run
	if view.get("paused", false):
		_received_msec = -1
		_slewing = false
		return
	var observation: Dictionary = view.get("observation", {})
	var sim_s: Variant = observation.get("t_s")
	var sensor_yaw: Variant = observation.get("attitude_deg", {}).get("yaw")
	var sensor_rate: Variant = observation.get("body_rates_deg_s", {}).get("r")
	var supported: Variant = observation.get("weight_on_wheels")
	if not _is_number(sim_s) or not _is_number(sensor_yaw) or not _is_number(sensor_rate) or not supported is bool:
		_received_msec = -1
		_slewing = false
		return
	if sim_s < _observation_s:
		_airborne_since_s = -1.0
		clear_heading()
	elif sim_s == _observation_s and _received_msec >= 0:
		return
	_observation_s = sim_s
	# The sensor is east-referenced, with positive yaw and gyro rate to the left.
	_heading_deg = fposmod(90.0 - float(sensor_yaw), 360.0)
	_rate_deg_s = -float(sensor_rate)
	_received_msec = Time.get_ticks_msec()
	if supported:
		_airborne_since_s = -1.0
	elif _airborne_since_s < 0.0:
		_airborne_since_s = sim_s
	var mode: Variant = view.get("rendering_truth", {}).get("command", {}).get("stability_mode",
		observation.get("stability_mode"))
	var rate_mode: bool = mode == "attitude" or mode == "attitude_vs"
	var clearance: Variant = observation.get("radar_altimeter_m")
	var clear_of_ground: bool = _is_number(clearance) and clearance >= 1.5
	_can_trim = rate_mode and not supported \
		and (clear_of_ground or sim_s - _airborne_since_s >= AIRBORNE_DEBOUNCE_S)
	if supported or not rate_mode:
		clear_heading()


func command(key_direction: float, stick: float, pilot_rolling: bool, delta: float) -> float:
	var new_key := not is_zero_approx(key_direction) and key_direction != _previous_key_direction
	_previous_key_direction = key_direction
	if not is_zero_approx(stick):
		clear_heading()
		return stick
	if not _feedback_is_fresh(Time.get_ticks_msec()):
		_slewing = false
		return 0.0
	if pilot_rolling or not _can_trim:
		clear_heading()
		return key_direction * DIRECT_KEYBOARD_YAW
	if new_key:
		if target_heading_deg == null:
			target_heading_deg = _heading_deg
		_shift_heading(key_direction * KEY_STEP_DEG)
		_slewing = true
	elif _slewing and not is_zero_approx(key_direction):
		_shift_heading(key_direction * KEY_SLEW_DEG_S * clampf(delta, 0.0, 0.1))
	else:
		_slewing = false
	if target_heading_deg == null:
		return 0.0
	var error := wrapf(float(target_heading_deg) - _heading_deg, -180.0, 180.0)
	var rate := _rate_deg_s if absf(_rate_deg_s) > RATE_DEADBAND_DEG_S else 0.0
	if absf(error) <= HEADING_DEADBAND_DEG:
		error = 0.0
	return clampf((HEADING_GAIN * error - RATE_DAMPING * rate) / PHANTOM_YAW_RATE_DEG_S,
		-MAX_TRIM_COMMAND, MAX_TRIM_COMMAND)


func _shift_heading(delta_deg: float) -> void:
	var offset := wrapf(float(target_heading_deg) - _heading_deg, -180.0, 180.0)
	target_heading_deg = fposmod(_heading_deg + clampf(offset + delta_deg, -EDIT_LIMIT_DEG, EDIT_LIMIT_DEG), 360.0)


func _feedback_is_fresh(now_msec: int) -> bool:
	return _received_msec >= 0 and now_msec - _received_msec <= FEEDBACK_FRESH_MSEC


func _is_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))
