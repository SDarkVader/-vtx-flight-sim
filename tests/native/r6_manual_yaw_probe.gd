extends SceneTree
const Yaw = preload("res://flight/r6_manual_yaw.gd")
var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		push_error(label)
		failures += 1

func _initialize() -> void:
	var yaw := Yaw.new()
	var obs := {"attitude_xyz_deg":[0,0,179.9], "gyro_world_deg_s":[0,0,0], "t_s":0.0}
	var hold := {"tilt_deg":[[0.,0.],[0.,0.],[0.,0.],[0.,0.]]}
	check(yaw.mix(obs, {}, hold, 0.02, null).is_empty(), "No first-sample impulse")
	obs.attitude_xyz_deg[2] = -179.9
	obs.t_s = 0.1
	var p := yaw.mix(obs, {}, hold, 0.1, null)
	check(is_equal_approx(p.tilt_deg[0][0], .028), "Cross north with wrapped error")
	obs.gyro_world_deg_s[2] = 10
	obs.t_s = .2
	p = yaw.mix(obs, {"yaw":1.}, hold, .1, null)
	check(is_equal_approx(yaw.target, 179.1), "Clockwise input")
	check(is_equal_approx(p.tilt_deg[0][0], 1.94), "Gyro damping")
	hold.merge(p, true)
	obs.gyro_world_deg_s[2] = 0
	obs.attitude_xyz_deg[2] = yaw.target
	obs.t_s = .3
	p = yaw.mix(obs, {}, hold, .1, null)
	check(absf(p.tilt_deg[0][0]) < .00001 and absf(p.tilt_deg[1][1]) < .00001, "Release cancels residual differential")
	obs.attitude_xyz_deg[2] = 45
	obs.t_s = 1.
	check(yaw.mix(obs, {}, p, .1, null).is_empty(), "Rebase after stall")
	obs.gyro_world_deg_s[2] = NAN
	check(yaw.mix(obs, {}, p, .1, null).is_empty() and not is_finite(yaw.target), "Reject invalid gyro")
	print("R6 MANUAL YAW ", checks, " checks, ", failures, " failures")
	quit(failures)
