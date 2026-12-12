extends SceneTree
## Offline checks against the pinned GLB and a mutable extended channel buffer.
const Motion = preload("res://flight/pose_playback.gd")
const Actor = preload("res://flight/road_air_vehicle.gd")
var failures := 0
var checks := 0


class Samples extends Node3D:
	var raw := PackedFloat32Array()
	var drawn := PackedFloat32Array()

	func motion_channels(_view: Dictionary) -> PackedFloat32Array:
		return raw

	func apply_motion_channels(values: PackedFloat32Array) -> void:
		drawn = values.duplicate()


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)


func run() -> void:
	var assets := ProjectSettings.globalize_path("res://../public/assets").simplify_path()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--asset-root="):
			assets = arg.trim_prefix("--asset-root=")
	test_channels()
	for hz: int in [60, 120]:
		for rate: float in [1.0, 0.15]:
			test_clock(hz, rate)
	var actor := Actor.new()
	var reference := Actor.new()
	root.add_child(actor)
	root.add_child(reference)
	var bound := actor.setup("harpie", assets) and reference.setup("harpie", assets)
	check(bound, "Both copies of the pinned Harpie must bind")
	if bound:
		test_pose(actor, reference)
		test_exhaust(actor)
	actor.free()
	reference.free()
	print("Harpie motion checks: %d/%d passed" % [checks - failures, checks])
	quit(int(failures != 0))


func packet(stamp: float, x: float, fraction: float) -> Dictionary:
	var angles := {"neck_pitch": 0.4 * fraction}
	for side in ["l", "r"]:
		angles["shoulder_pitch_" + side] = -1.3 * fraction
		angles["shoulder_abduct_" + side] = 0.65 * fraction
		angles["elbow_flex_" + side] = -0.85 * fraction
		angles["hip_pitch_" + side] = -0.65 * fraction
		angles["knee_pitch_" + side] = 1.2 * fraction
		angles["ankle_pitch_" + side] = -0.34 * fraction
	for side in ["left", "right"]:
		angles["elevon_" + side + "_hinge"] = (0.41 if side == "left" else -0.25) * fraction
		angles["tvc_pitch_dorsal_" + side] = 0.42 * fraction
		angles["tvc_yaw_dorsal_" + side] = (0.22 if side == "left" else -0.16) * fraction
	var truth := {"variant": "harpie-zipline-concept", "position_enu_m": [x, 0, 0],
		"quaternion_wxyz": [1, 0, 0, 0], "t_s": stamp, "joint_rad": angles,
		"provenance": {"variant": "harpie-zipline-concept", "revision": Actor.HARPIE_REVISION,
			"render_asset": "/assets/" + Actor.HARPIE_DISPLAY, "render_asset_sha256": Actor.HARPIE_DISPLAY_SHA,
			"model_xml_sha256": Actor.HARPIE_XML_SHA}}
	return {"run_id": "harpie-motion", "active": true, "rendering_truth": truth}


func compare(actor: Actor, reference: Actor, x: float, fraction: float, label: String) -> void:
	reference.update_from_view(packet(0.0, x, fraction), 0.0)
	check(actor.pose_ready and absf(actor.global_position.x - x) < 0.00001, label + " torso")
	for key: String in reference._hinges:
		var joint: Node3D = actor._hinges[key].node
		var other: Node3D = reference._hinges[key].node
		check(joint.transform.is_equal_approx(other.transform), label + " " + key)
	check(actor._eye.global_transform.is_equal_approx(reference._eye.global_transform), label + " visor")


func test_pose(actor: Actor, reference: Actor) -> void:
	var motion := Motion.new()
	for tour in [false, true]:
		motion.reset()
		var a := packet(0.0, 0.0, 0.0)
		var b := packet(0.1, 8.0, 1.0)
		a.active = not tour
		b.active = not tour
		actor.update_from_view(a, 0.0)
		motion.present(actor, a, 0.0, tour)
		actor.update_from_view(b, 0.0)
		motion.present(actor, b, 0.0, tour)
		compare(actor, reference, 0.0, 0.0, "packet arrival")
		actor.update_from_view(b, 0.18)
		motion.present(actor, b, 0.18, tour)
		var x := actor.global_position.x
		check(x > 0.0 and x < 8.0, "A genuinely intermediate pose must be drawn")
		compare(actor, reference, x, x / 8.0, "measured fraction")
		# A revised joint at the same root and timestamp must supersede the buffer.
		var corrected := packet(0.1, 8.0, 0.7)
		actor.update_from_view(corrected, 0.0)
		motion.present(actor, corrected, 0.0, tour)
		compare(actor, reference, 8.0, 0.7, "joint-only correction")
		var c := packet(0.2, 9.0, 0.8)
		actor.update_from_view(c, 0.0)
		motion.present(actor, c, 0.0, tour)
		c.paused = true
		actor.update_from_view(c, 0.0)
		motion.present(actor, c, 0.0, tour)
		compare(actor, reference, 9.0, 0.8, "pause")
		c.paused = false
		actor.update_from_view(c, 0.0)
		motion.present(actor, c, 0.0, tour)
		var d := packet(0.3, 100.0, 0.1)
		actor.update_from_view(d, 0.0)
		motion.present(actor, d, 0.0, tour)
		compare(actor, reference, 100.0, 0.1, "cut")


func test_exhaust(actor: Actor) -> void:
	var motion := Motion.new()
	var a := packet(0.0, 0.0, 0.0)
	var b := packet(0.1, 1.0, 1.0)
	a.harpie = {"propulsion": {"per_engine": {"dorsal_left": {"thrust_n": 160.0}}}}
	b.harpie = {"propulsion": {"per_engine": {
		"dorsal_left": {"thrust_n": 640.0}, "dorsal_right": {"thrust_n": 400.0}}}}
	a.harpie_airflow_enu_m_s = [0, 0, 0]
	b.harpie_airflow_enu_m_s = [0, -20, 5]
	actor.update_from_view(a, 0.0)
	motion.present(actor, a, 0.0)
	actor.update_from_view(b, 0.18)
	motion.present(actor, b, 0.18)
	var fraction := actor.global_position.x
	var left := actor._exhaust[0]
	var right := actor._exhaust[1]
	check(fraction > 0.0 and fraction < 1.0 and left.visible and not right.visible,
		"Only a continuously measured nozzle emits between packets")
	var material := left._layers[0].material_override as ShaderMaterial
	var power := float(material.get_shader_parameter("thrust_fraction"))
	var stamp := float(material.get_shader_parameter("clock_s"))
	check(is_equal_approx(power, lerpf(0.2, 0.8, fraction)) and is_equal_approx(stamp, 0.1 * fraction),
		"Left plume power and phase time share the torso clock")
	var flow := left.global_basis.inverse() * (Vector3(0, 5, 20) * fraction)
	check(is_equal_approx(float(material.get_shader_parameter("crossflow")), Vector2(flow.x, flow.z).length() / 50.0),
		"The interpolated nozzle sees the matching ENU airflow")
	b.paused = true
	actor.update_from_view(b, 0.0)
	motion.present(actor, b, 0.0)
	check(right.visible and is_equal_approx(float(material.get_shader_parameter("clock_s")), 0.1),
		"At the measured endpoint both nozzle samples are available")


func feed(motion: Motion, actor: Samples, stamp: float, x: float, delta: float, rate := 1.0) -> void:
	actor.position.x = x
	motion.present(actor, {"run_id": "extended", "active": true, "time_scale": rate,
		"rendering_truth": {"t_s": stamp}}, delta)


func test_clock(hz: int, rate: float) -> void:
	var actor := Samples.new()
	root.add_child(actor)
	var motion := Motion.new()
	actor.raw.resize(25)
	var tick := 0
	var stamp := 0.0
	var dt := 1.0 / hz
	var worst := 0.0
	var previous := -1.0
	for frame in range(hz * 6):
		if frame * dt >= tick * 0.04 + (0.012 if tick % 2 else 0.0):
			stamp = rate * tick * 0.04
			actor.raw.fill(stamp / 6.0)
			actor.raw[24] = stamp
			tick += 1
		feed(motion, actor, stamp, stamp, dt, rate)
		var x := actor.position.x
		worst = maxf(worst, absf(actor.drawn[24] - x))
		worst = maxf(worst, absf(actor.drawn[19] * 6.0 - x))
		worst = maxf(worst, absf(actor.drawn[8] * 6.0 - x))
		worst = maxf(worst, maxf(previous - x, x - stamp))
		previous = x
	check(worst < 0.00001, "Joint, engine, time and pose alignment at %d Hz × %.2f" % [hz, rate])
	actor.free()


func test_channels() -> void:
	var motion := Motion.new()
	var actor := Samples.new()
	root.add_child(actor)
	actor.raw.resize(25)
	actor.raw.fill(0.0)
	actor.raw[20] = -1.0
	feed(motion, actor, 0.0, 0.0, 0.0)
	actor.raw.fill(1.0)
	actor.raw[21] = -7.0
	actor.raw[24] = 0.1
	feed(motion, actor, 0.1, 1.0, 0.0)
	check(actor.drawn[19] == 0.0 and actor.drawn[20] == -1.0, "Queued values survive actor buffer reuse")
	feed(motion, actor, 0.1, 1.0, 0.18)
	var x := actor.position.x
	check(x > 0.0 and x < 1.0, "Extended packet interpolates")
	check(is_equal_approx(actor.drawn[19], x) and actor.drawn[20] == -1.0, "Unknown engine never inferred")
	check(is_equal_approx(actor.drawn[21], -7.0 * x) and is_equal_approx(actor.drawn[24], 0.1 * x),
		"Signed airflow and sample time follow the same clock")
	feed(motion, actor, 0.1, 1.0, 0.5)
	check(actor.position.x == 1.0 and actor.drawn == actor.raw, "Stale input stops at the last measurement")
	actor.raw[19] = -1.0
	actor.raw[24] = 0.2
	feed(motion, actor, 0.2, 2.0, 0.0)
	check(actor.position.x == 2.0 and actor.drawn == actor.raw, "Resume after stale input is immediate")
	actor.raw[20] = -1.0
	actor.raw[24] = 0.3
	feed(motion, actor, 0.3, 3.0, 0.18)
	check(actor.drawn[20] == -1.0, "Loss of one engine blanks it between packets")
	actor.raw.resize(19)
	feed(motion, actor, 0.4, 4.0, 0.0)
	check(actor.position.x == 4.0 and actor.drawn == actor.raw, "A schema change clears old engine samples")
	actor.free()
