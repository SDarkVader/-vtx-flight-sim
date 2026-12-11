extends RefCounted
## Captures nose-up attitude and trims the existing Phantom attitude-demand channel.

const FEEDBACK_FRESH_MSEC := 500
const PHANTOM_PITCH_ANGLE_DEG := 10.0
const ANGLE_DEADBAND_DEG := 0.10
const TRIM_GAIN_PER_DEG_S := 0.075
const PITCH_RATE_LOOKAHEAD_S := 0.25
const FEEDFORWARD_MAX_RATE_PER_S := 0.12
const TRIM_MAX_RATE_PER_S := 0.18
const TRIM_MAX_OFFSET := 0.25

var target_angle_deg: Variant = null
var incompatible_mode := false
var _run_id := ""
var _sample_s := -1.0
var _sample_msec := -1
var _pitch_deg := 0.0
var _pitch_rate_deg_s := 0.0
var _airborne := false
var _last_trim_s := -1.0
var _initial_demand := 0.0
var _feedforward_demand := 0.0
var _demand := 0.0


func measured_angle_deg() -> Variant:
	return _pitch_deg if _feedback_fresh() else null


func reset() -> void:
	_run_id = ""
	_sample_s = -1.0
	_sample_msec = -1
	_airborne = false
	incompatible_mode = false
	clear()


func clear() -> void:
	target_angle_deg = null
	_last_trim_s = -1.0


func set_feedback(view: Dictionary) -> void:
	var run: Variant = view.get("run_id")
	if not run is String or run.is_empty() or not view.get("active", false) \
			or view.get("mode") != "live" or view.get("authority") != "manual":
		reset()
		return
	if run != _run_id:
		reset()
		_run_id = run
	incompatible_mode = false
	if view.get("paused", false):
		_sample_msec = -1
		return
	var observation: Dictionary = view.get("observation", {})
	var attitude: Dictionary = observation.get("attitude_deg", {})
	var rates: Dictionary = observation.get("body_rates_deg_s", {})
	var observed_s: Variant = observation.get("t_s")
	var pitch: Variant = attitude.get("pitch")
	var pitch_rate: Variant = rates.get("q")
	var supported: Variant = observation.get("weight_on_wheels")
	if not _is_number(observed_s) or not _is_number(pitch) or not _is_number(pitch_rate) or not supported is bool:
		_sample_msec = -1
		return
	if observed_s < _sample_s:
		clear()
	elif observed_s == _sample_s and _sample_msec >= 0:
		return
	var truth: Dictionary = view.get("rendering_truth", {})
	var mode: Variant = truth.get("command", {}).get("stability_mode", observation.get("stability_mode"))
	var airbrake: Variant = truth.get("phantom", {}).get("transition_ecu", {}).get("airbrake")
	incompatible_mode = mode in ["off", "rate_damping"] or airbrake == "on"
	# Positive observed pitch and q are already nose-up in the pinned solver.
	_pitch_deg = pitch
	_pitch_rate_deg_s = pitch_rate
	_sample_s = observed_s
	_sample_msec = Time.get_ticks_msec()
	_airborne = not supported and mode in ["attitude", "attitude_vs"] and airbrake == "off"


func capture(current_demand: float) -> void:
	if not _airborne or not _feedback_fresh() or absf(_pitch_deg) > PHANTOM_PITCH_ANGLE_DEG:
		return
	target_angle_deg = _pitch_deg
	_initial_demand = current_demand
	_feedforward_demand = current_demand
	_demand = current_demand
	_last_trim_s = _sample_s


func trim_demand() -> Variant:
	if target_angle_deg == null:
		return null
	if _airborne and _feedback_fresh() and _sample_s > _last_trim_s:
		var dt := clampf(_sample_s - _last_trim_s, 0.0, 0.1)
		_last_trim_s = _sample_s
		var error := float(target_angle_deg) - _pitch_deg
		if absf(error) <= ANGLE_DEADBAND_DEG:
			error = 0.0
		var predicted_error := error - _pitch_rate_deg_s * PITCH_RATE_LOOKAHEAD_S
		# Blend the captured angle into the FCC request instead of stepping off the rotation demand.
		var feedforward := move_toward(_feedforward_demand, float(target_angle_deg) / PHANTOM_PITCH_ANGLE_DEG,
			FEEDFORWARD_MAX_RATE_PER_S * dt)
		var max_change := TRIM_MAX_RATE_PER_S * dt
		var change := clampf(feedforward - _feedforward_demand + TRIM_GAIN_PER_DEG_S * predicted_error * dt,
			-max_change, max_change)
		_feedforward_demand = feedforward
		_demand = clampf(_demand + change,
			maxf(-1.0, _initial_demand - TRIM_MAX_OFFSET), minf(1.0, _initial_demand + TRIM_MAX_OFFSET))
	return _demand


func _feedback_fresh() -> bool:
	return _sample_msec >= 0 and Time.get_ticks_msec() - _sample_msec <= FEEDBACK_FRESH_MSEC


func _is_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))
