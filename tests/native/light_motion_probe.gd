extends SceneTree
## Check exposure from successive camera poses without a live vehicle or GPU.
const Motion := preload("res://world/light_motion.gd")
var camera := Camera3D.new()
var actor := Node3D.new()
var motion := Motion.new()
var view := {"active":true, "run_id":"A", "observation":{"velocity_world_m_s":[90.,0.,0.]}}
var checks := 0
var failures: Array[String] = []


func _initialize() -> void:
	run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)


func _step(speed := 23., delta := 1./60.) -> void:
	camera.position += Vector3.FORWARD * speed * delta
	actor.position = camera.position
	motion.update(view, actor, camera, delta)


func _travel(channel: int) -> Vector3:
	if not motion.visible:
		return Vector3.ZERO
	var pose: Transform3D = motion.material_override.get_shader_parameter("previous_view")
	var shutters: Vector2 = motion.material_override.get_shader_parameter("shutters")
	return pose.origin * shutters[channel]


func run() -> void:
	root.add_child(camera)
	root.add_child(actor)
	root.add_child(motion)
	camera.set_meta("vtx_travelling_view", true)
	camera.set_meta("vtx_motion_blur", 1.)
	_step()
	_check(not motion.visible, "first sample")
	_step(0.)
	_check(not motion.visible, "parked camera ignores reported vehicle speed")
	_step(1.)
	_check(not motion.visible, "slow camera jitter")
	camera.set_meta("vtx_light_motion", 0.)
	for level in [0., .25, .5, 1.]:
		camera.set_meta("vtx_motion_blur", level)
		for fps in [30., 60., 120.]:
			_step(23., 1./fps)
			var expected := Vector3.FORWARD * 23. * .022 * float(level)
			_check(_travel(1).is_equal_approx(expected) and _travel(0).is_zero_approx(), "%d fps at %.2f" % [fps, level])
	camera.set_meta("vtx_motion_blur", 0.)
	camera.set_meta("vtx_light_motion", .25)
	_step()
	_check(_travel(0).is_equal_approx(Vector3.FORWARD * .0805) and _travel(1).is_zero_approx(), "bike light trails")
	camera.set_meta("vtx_motion_blur", 1.)
	view.time_scale = .5
	_step()
	_check(_travel(1).is_equal_approx(Vector3.FORWARD * .506), "camera motion already accounts for clock")
	view.time_scale = 0.
	_step()
	_check(not motion.visible, "frozen clock")
	view.time_scale = 1.
	_step()
	_check(not motion.visible, "resume")
	_step()
	_check(motion.visible, "continuous")
	view.paused = true
	_step()
	_check(not motion.visible, "paused")
	view.paused = false
	_step()
	_check(not motion.visible, "first frame after pause")
	_step(600.)
	_check(not motion.visible, "relocation")
	_step(23., .5)
	_check(not motion.visible, "render stall")
	camera.set_meta("vtx_camera_mode", 1)
	_step()
	_check(not motion.visible, "mode change")
	view.run_id = "B"
	_step()
	_check(not motion.visible, "new run")
	camera.rotate_y(.6)
	_step()
	_check(not motion.visible, "rotation cut")
	camera.rotate_y(.02)
	_step()
	_check(motion.visible and absf(_travel(1).x) > .1, "continuous turning camera")
	camera.set_meta("vtx_depth_of_field", .3)
	_step(0.)
	_check(motion.visible and is_equal_approx(motion.material_override.get_shader_parameter("defocus"), .3) and _travel(1).is_zero_approx(), "stationary focus")
	camera.set_meta("vtx_travelling_view", false)
	_step()
	_check(not motion.visible, "free view")
	camera.set_meta("vtx_travelling_view", true)
	camera.position += Vector3.UP * 80.
	motion.update(view, actor, camera)
	_check(not motion.visible, "remote orbit")
	view.active = false
	_step()
	_check(not motion.visible, "inactive")
	print(JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
