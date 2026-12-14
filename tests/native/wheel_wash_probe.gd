extends SceneTree
## Isolated presentation probe. Uses the original pilot GLB and no simulator.

const MODEL := preload("res://flight/phantom-a10b-visual.glb")
const Wash := preload("res://flight/wheel_wash.gd")
var failures := 0
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _run() -> void:
	var model := MODEL.instantiate() as Node3D
	root.add_child(model)
	var feedback := Wash.new()
	_check(feedback.setup(model), "Expected four fan stations")
	if feedback.stations.size() != 4:
		quit(1)
		return
	var initial := {}
	var truth := {
		"t_s": 31.0,
		"phantom": {"fan_rpm":[3000, 2000, 1000, 0], "fan_rpm_max":4000,
			"fan_thrust_max_n":6000.0, "joints":{}},
		"propulsors":[{"pod":"RR", "thrust_n":0.0, "cmd_n":6000.0},
			{"pod":"RL", "thrust_n":1500.0, "v_induced":30.0},
			{"pod":"FL", "thrust_n":4500.0, "v_induced":60.0},
			{"pod":"FR", "thrust_n":3000.0, "v_induced":40.0}],
	}
	for tag: String in Wash.PODS:
		var outlet: Wash.Station = feedback.stations[tag]
		var pod := outlet.get_parent_node_3d()
		_check(pod.get_meta("extras").phantom_joint == "pod_" + tag, "Physical station " + tag)
		_check(str(pod.name).right(1) != tag.right(1), "CAD mirroring " + tag)
		_check(not outlet.visible and outlet.measured_fraction == null, "Cold start " + tag)
		_check(outlet.hub != null, "Missing original hub " + tag)
		if outlet.hub == null:
			quit(1)
			return
		initial[tag] = outlet.hub.get_active_material(0)
		var sign_x := 1.0 if tag.ends_with("L") else -1.0
		_check(outlet.basis.y.is_equal_approx(Vector3.DOWN * sign_x), "Side force axis " + tag)
		pod.rotation.x = sign_x * PI * 0.5
		truth.phantom.joints["pod_" + tag] = pod.rotation.x
		_check((pod.basis * outlet.basis.y).is_equal_approx(Vector3.FORWARD), "Vertical wash " + tag)
		_check(outlet.position.is_zero_approx(), "Origin " + tag)
	feedback.update(truth, Vector3(-50, 0, 0))
	for i in 4:
		var tag: String = Wash.PODS[i]
		var outlet: Wash.Station = feedback.stations[tag]
		_check(outlet.measured_fraction == (3-i)*0.25, "Per-station thrust " + tag)
		_check(outlet.visible == (i != 3), "Zero thrust despite maximum command " + tag)
		var finish := outlet.hub.get_active_material(0) as BaseMaterial3D
		if i != 3:
			_check(finish != initial[tag] and finish.emission_texture == initial[tag].emission_texture \
				and finish.emission_texture != null, "Original ember map " + tag)
			_check(is_equal_approx(finish.emission_energy_multiplier,initial[tag].emission_energy_multiplier * \
				(1.0 + 2.2 * (3-i)*0.25)), "Measured RPM " + tag)
			_check(outlet.wash.get_shader_parameter("drift_m").x < 0, "Aft deflection " + tag)
			_check(outlet.wash.get_shader_parameter("solver_time") == 31.0, "Measured clock " + tag)
		else:
			_check(finish == initial[tag], "Idle hub remains original")
	var left: Wash.Station = feedback.stations.FL
	truth.propulsors[2].thrust_n = 9000
	feedback.update(truth)
	_check(left.measured_fraction == 1.0, "Same-time correction")
	_check(left.wash.get_shader_parameter("drift_m") == Vector2.ZERO, "No invented headwind")
	_check(left.wash.get_shader_parameter("solver_time") == 31.0, "Paused clock")
	truth.propulsors.append(truth.propulsors[2])
	feedback.update(truth)
	_check(left.measured_fraction == null and not left.visible and feedback.stations.FR.visible, "Duplicate isolation")
	truth.propulsors.pop_back()
	for invalid in [true, "13", null, NAN, INF, -INF]:
		truth.propulsors[2].thrust_n = invalid
		feedback.update(truth)
		_check(not left.visible and left.measured_fraction == null and left.hub.get_active_material(0) == initial.FL, "Invalid thrust")
		truth.propulsors[2].thrust_n = 2500.0
		truth.phantom.fan_rpm[0] = invalid
		feedback.update(truth)
		_check(left.visible and left.hub.get_active_material(0) == initial.FL, "Invalid RPM")
		truth.phantom.fan_rpm[0] = 3500.0
		truth.phantom.fan_thrust_max_n = invalid
		feedback.update(truth)
		_check(not left.visible and not feedback.stations.RL.visible, "Invalid maximum")
		truth.phantom.fan_thrust_max_n = 6000.0
	truth.phantom.joints.erase("pod_FL")
	feedback.update(truth)
	_check(not left.visible and feedback.stations.RL.visible, "Unavailable station orientation")
	feedback.update({"command":{"collective":1.0}})
	for tag: String in Wash.PODS:
		var outlet: Wash.Station = feedback.stations[tag]
		_check(not outlet.visible and outlet.measured_fraction == null, "Missing solver thrust " + tag)
		_check(outlet.hub.get_active_material(0) == initial[tag], "Restored material " + tag)
	feedback.update(truth)
	feedback.clear()
	_check(not feedback.stations.RL.visible, "Explicit clear")
	print("Wheel wash ", checks, " checks, ", failures, " failures")
	quit(1 if failures else 0)
