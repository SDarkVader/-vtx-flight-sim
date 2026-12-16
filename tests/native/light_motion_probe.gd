extends SceneTree

const Motion := preload("res://world/light_motion.gd")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var cam := Camera3D.new()
	var vehicle := Node3D.new()
	var motion := Motion.new()
	root.add_child(cam)
	root.add_child(vehicle)
	root.add_child(motion)
	var frame := {"active":true,"observation":{"velocity_world_m_s":[90.,0.,0.]}}
	var failures := []
	for row in [[0.,90.,0.],[.25,90.,.2025],[1.,90.,.81],[1.,30.,0.],[.25,0.,0.]]:
		cam.set_meta("vtx_light_motion",row[0])
		frame.observation.velocity_world_m_s = [row[1],0,0]
		var exposure := Motion.exposure_vector(frame,vehicle,cam)
		motion.update(frame,vehicle,cam)
		if not exposure.is_equal_approx(Vector3(row[2],0,0)) or motion.visible != (row[2]>0.):
			failures.append(row)
	frame.observation.velocity_world_m_s = [0,90.,0]
	if not Motion.exposure_vector(frame,vehicle,cam).is_equal_approx(Vector3(0,0,-.2025)):
		failures.append("north")
	for change in [{"active":false},{"paused":true},{"time_scale":.1},{"observation":{}},{"observation":{"velocity_world_m_s":[NAN,0,0]}}]:
		var sample := frame.duplicate(true)
		sample.merge(change,true)
		motion.update(sample,vehicle,cam)
		if motion.visible:
			failures.append(change)
	cam.set_meta("vtx_light_motion", 0.)
	cam.set_meta("vtx_motion_blur", .45)
	cam.set_meta("vtx_depth_of_field", .3)
	motion.update(frame,vehicle,cam)
	if motion.visible:
		failures.append("stationary camera")
	cam.set_meta("vtx_travelling_view", true)
	motion.update(frame,vehicle,cam)
	if not motion.visible or not is_equal_approx(motion._finish.get_shader_parameter("defocus"), .3):
		failures.append("travelling camera")
	cam.set_meta("vtx_depth_of_field", 0.)
	frame.observation.velocity_world_m_s = [23., 0., 0.]
	motion.update(frame,vehicle,cam)
	if not motion.visible:
		failures.append("bike speed")
	frame.paused = true
	motion.update(frame,vehicle,cam)
	if motion.visible:
		failures.append("paused")
	frame.paused = false
	cam.position = Vector3(0,100.,0)
	motion.update(frame,vehicle,cam)
	if motion.visible:
		failures.append("remote")
	print("Exposure checks 16, failures ",failures)
	quit(0 if failures.is_empty() else 1)
