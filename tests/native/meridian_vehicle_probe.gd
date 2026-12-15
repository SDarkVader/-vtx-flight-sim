extends SceneTree
## Authenticated loopback probe with no cockpit or interactive player profile.
const Transport = preload("res://runtime/vehicle_transport.gd")
const View = preload("res://flight/meridian_vehicle_view.gd")
const Controls = preload("res://flight/road_vehicle_controls.gd")
var problem := ""


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var link := Transport.new()
	root.add_child(link)
	var camera := Camera3D.new()
	root.add_child(camera)
	var mixer := Controls.new()
	link.configure(int(OS.get_environment("VTX_PROBE_PORT")), OS.get_environment("VTX_PROBE_TOKEN"),
		{"displayed_world_sha256":"671a9ee2c8fb5e7f294eb4da5fd66767f056582c322536e21a5edc7f78c55197"})
	link.operation_finished.connect(func(path: String, error: String) -> void:
		print("MERIDIAN ", path, " ", error)
		problem = error)
	for name: String in ["habilis", "nevaldi-nv001"]:
		var departure := {} if name == "habilis" else {"departure":[-546., -154.], "departure_heading_deg":75.}
		await link.select(name, departure, "", "", "calm")
		if not problem.is_empty() or not link.can_place(name):
			quit(1)
			return
		if name == "nevaldi-nv001":
			if link._state.departure != departure.departure:
				quit(2)
				return
			await link.place(name, {"departure":[-5163.8,3200.], "departure_heading_deg":90.}, func(): return true)
			if not problem.is_empty() or absf(link._state.observation.baro_m - 183.412) > .001:
				quit(3)
				return
		var actor := View.new()
		if not actor.setup(link._state):
			print("Setup failed: ", name)
			quit(4)
			return
		root.add_child(actor)
		actor.update_from_view(link._state, 0)
		if not actor.pose_ready or not actor.aim_cockpit(camera, 0, 0):
			quit(5)
			return
		print("MERIDIAN ", name, " bodies ", actor._bindings.size(), " pose ", actor.global_position,
			" camera ", camera.global_position, " sha256 ", actor.asset_sha256)
		await link.start("calm", "manual")
		if not problem.is_empty() or not link._state.active:
			quit(6)
			return
		var initial := actor.global_position
		for i in 20:
			link.send_controls(mixer.step(name, {"lift":1.}, link.held, .065))
			if i == 12:
				link.send_controls(Controls.action_patch(name, "legs", link.held))
			await create_timer(.055).timeout
			await link.poll(Time.get_ticks_msec(), true)
			actor.update_from_view(link._state, 0.)
		print("MERIDIAN ", name, " ticks ", link._state.meridian_vehicle.ticks, " m/s ",
			link._state.meridian_vehicle.speed, " mode ", link.held.mode, " pose ", actor.global_position)
		if not actor.pose_ready or initial.distance_to(actor.global_position) < .05 or not link.held.mode:
			quit(7)
			return
		await link.pause(true, link._state.run_id, "manual")
		if not problem.is_empty() or not link._state.paused:
			quit(8)
			return
		await link.pause(false, link._state.run_id, "manual")
		if not problem.is_empty() or link._state.paused:
			quit(9)
			return
		await link.end()
		if not problem.is_empty() or not link.can_place(name):
			quit(10)
			return
		actor.queue_free()
	link.close()
	print("MERIDIAN TRANSPORT PASS")
	quit(0)
