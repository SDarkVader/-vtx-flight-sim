extends RefCounted
## Visual-only Phantom fan feedback. Nothing here writes to the solver or to
## the shared GLB materials. Each outlet follows its pod, never tyre spin.

const WASH := preload("res://flight/wheel_wash.gdshader")
const PODS := ["FL", "FR", "RL", "RR"]
var stations := {}


class Station extends MeshInstance3D:
	var measured_fraction: Variant = null
	var hub: MeshInstance3D
	var original: Material
	var lit: BaseMaterial3D
	var base_energy: float
	var wash := ShaderMaterial.new()

	func configure(pod: Node3D, tag: String, shell: CylinderMesh) -> void:
		name = "WheelWash_" + tag
		# The solver's force axis is pod-local +Y on the physical left
		# and -Y on the right. Air leaves in the opposite direction.
		rotation.x = PI if tag.ends_with("L") else 0.0
		mesh = shell
		wash.shader = WASH
		wash.set_shader_parameter("station_phase", float(PODS.find(tag)) * 2.4)
		material_override = wash
		custom_aabb = AABB(Vector3(-3.0, -0.1, -3.0), Vector3(6.0, 2.1, 6.0))
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		hide()
		var core := pod.find_child("*_CORE_GLOW", true, false) as MeshInstance3D
		if core != null:
			var finish := core.get_active_material(0) as BaseMaterial3D
			if finish != null:
				hub = core
				original = hub.get_surface_override_material(0)
				# Keep the artist's radial red ember map, including its UVs.
				lit = finish.duplicate() as BaseMaterial3D
				base_energy = finish.emission_energy_multiplier
				lit.emission_enabled = true
		pod.add_child(self)

	func restore_hub() -> void:
		if is_instance_valid(hub) and hub.get_surface_override_material(0) == lit:
			hub.set_surface_override_material(0, original)

	func stop(value: Variant = null) -> void:
		measured_fraction = value
		if visible:
			wash.set_shader_parameter("load_fraction", 0.0)
			wash.set_shader_parameter("drift_m", Vector2.ZERO)
			hide()
		restore_hub()

	func drive(fraction: float, rpm: float, induced: float, air: Vector3, stamp: float) -> void:
		if fraction <= 0.01:
			stop(fraction)
			return
		measured_fraction = fraction
		if hub != null and rpm > 0.0:
			lit.emission_energy_multiplier = base_energy * (1.0 + 2.2 * rpm)
			if hub.get_surface_override_material(0) != lit:
				hub.set_surface_override_material(0, lit)
		else:
			restore_hub()
		# Project the measured relative air into this outlet's frame.
		# Induced speed is measured at the disc. The developed jet tends
		# toward twice that increment. Limit the visual deflection at idle.
		var drift := Vector2.ZERO
		if induced > 0.0 and air.is_finite():
			var flow := (get_parent_node_3d().basis * basis).inverse() * air
			var transit := (0.18 + 1.65 * sqrt(fraction)) / maxf(2.0 * induced + flow.y, 1.0)
			drift = (Vector2(flow.x, flow.z) * transit).limit_length(2.5)
		wash.set_shader_parameter("load_fraction", fraction)
		wash.set_shader_parameter("drift_m", drift)
		wash.set_shader_parameter("solver_time", stamp)
		show()


func setup(model: Node3D) -> bool:
	if not stations.is_empty():
		return stations.size() == PODS.size()
	var shell := CylinderMesh.new()
	shell.top_radius = 0.19
	shell.bottom_radius = 0.19
	shell.height = 1.0
	shell.cap_top = false
	shell.cap_bottom = false
	shell.radial_segments = 24
	shell.rings = 12
	for pod: Node3D in model.find_children("JOINT_WHEEL_POD_*", "Node3D", true, false):
		# CAD left/right names are mirrored. Only the joint carries the
		# physical station name used by the solver and its RPM array.
		var extras: Dictionary = pod.get_meta("extras", {})
		var tag := str(extras.get("phantom_joint", "")).trim_prefix("pod_")
		if tag in PODS and not stations.has(tag):
			var station := Station.new()
			station.configure(pod, tag, shell)
			stations[tag] = station
	return stations.size() == PODS.size()


static func _finite(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)


func clear() -> void:
	for station: Station in stations.values():
		station.stop()


func update(truth: Dictionary, airflow_local := Vector3.ZERO) -> void:
	var phantom: Variant = truth.get("phantom")
	var fans: Variant = truth.get("propulsors")
	if not phantom is Dictionary or not fans is Array or not _finite(phantom.get("fan_thrust_max_n")) \
			or phantom.fan_thrust_max_n <= 0.0 or not phantom.get("joints") is Dictionary:
		clear()
		return
	var by_tag := {}
	for fan in fans:
		if fan is Dictionary and fan.get("pod") is String and stations.has(fan.pod):
			# A duplicate reading makes just this station ambiguous.
			by_tag[fan.pod] = null if by_tag.has(fan.pod) else fan
	var speeds: Variant = phantom.get("fan_rpm")
	var max_rpm: Variant = phantom.get("fan_rpm_max")
	var stamp := float(truth.t_s) if _finite(truth.get("t_s")) else 0.0
	for tag: String in stations:
		var outlet: Station = stations[tag]
		var reading: Variant = by_tag.get(tag)
		if not reading is Dictionary or not _finite(reading.get("thrust_n")) \
				or not _finite(phantom.joints.get("pod_" + tag)):
			outlet.stop()
			continue
		var rpm := 0.0
		var index := PODS.find(tag)
		if speeds is Array and speeds.size() == 4 and _finite(speeds[index]) and _finite(max_rpm) and max_rpm > 0.0:
			rpm = clampf(float(speeds[index]) / max_rpm, 0.0, 1.0)
		var power := clampf(float(reading.thrust_n) / phantom.fan_thrust_max_n, 0.0, 1.0)
		var induced := float(reading.v_induced) if _finite(reading.get("v_induced")) else 0.0
		outlet.drive(power, rpm, induced, airflow_local, stamp)
