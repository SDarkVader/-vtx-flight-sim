extends SceneTree
## Offline R6 hub, pitch, shaft and render checks. Optional --samples=FILE and
## --out=DIR consume measured R6 frames and capture the original model in motion.

const Actor = preload("res://flight/road_air_vehicle.gd")
var failures := 0
var out := ""
var samples: Array = []
var camera: Camera3D
var peak_error := 0.0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, description: String) -> void:
	if not ok:
		failures += 1
		push_error(description)


func fixture(actor: Actor) -> Dictionary:
	var poses := {}
	for body: String in actor._bodies:
		var part := actor._bodies[body]
		var q := part.quaternion
		var p := part.position
		poses[body] = {"position": [p.x, p.y, p.z], "quaternion_wxyz": [q.w, q.x, q.y, q.z]}
	var omega := 1200.0 * TAU / 60.0
	return {"run_id": "spin", "active": true, "paused": false, "time_scale": 1.0,
		"rendering_truth": {"t_s": 0.0, "body_poses": poses, "pitch_deg": [8, 17, 25, 30],
			"rotor_spin_rad_s": [omega, -omega, omega, -omega],
			"provenance": {"airframe_variant": "r6", "render_asset": "/assets/airframe-r6.glb"}}}


func run() -> void:
	var assets := ProjectSettings.globalize_path("res://../public/assets").simplify_path()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--samples="):
			samples = JSON.parse_string(FileAccess.get_file_as_string(arg.trim_prefix("--samples=")))
		elif arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--assets="):
			assets = arg.trim_prefix("--assets=")
	if not out.is_empty():
		prepare_lighting()
	for recorded in [false, true]:
		var actor := Actor.new()
		root.add_child(actor)
		var ok := actor.setup_recorded_r6(assets) if recorded else actor.setup("r6", assets)
		check(ok, "Pinned R6 rig binds")
		if ok:
			var frame := fixture(actor)
			var rest := {}
			for blade in actor._blades:
				rest[blade.node] = blade.node.transform
			for setting in [0., 8., 17., 30., 0.]:
				frame.rendering_truth.pitch_deg.fill(setting)
				actor.update_from_view(frame, 0.)
				check_centres(actor, rest)
			if not recorded and not out.is_empty():
				frame.paused = true
				actor.update_from_view(frame, 0.)
				await capture(actor, frame, "rest")
				frame.rendering_truth.pitch_deg.fill(17.)
				actor.update_from_view(frame, 0.)
				await capture(actor, frame, "pitched")
				frame.paused = false
			check_motion(actor, frame)
			check_independent_rotors(actor)
			if not recorded and not samples.is_empty():
				for i in range(60):
					var sample: Dictionary = samples[mini(floori(i / 2.4), samples.size()-1)]
					actor.update_from_view(sample, 1.0 / 60.0)
					check_centres(actor, rest)
					if not out.is_empty():
						await capture(actor, sample, "motion_%03d" % i)
		actor.free()
	print("R6 rotor probe, worst blade radius error %.7f m, %d failures" % [peak_error, failures])
	quit(1 if failures else 0)


func check_centres(actor: Actor, rest: Dictionary) -> void:
	check(actor.pose_ready, "R6 accepts all measured body poses")
	var error := 0.0
	for blade in actor._blades:
		var node: MeshInstance3D = blade.node
		var initial: Transform3D = rest[node]
		var vertices: PackedVector3Array = node.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for point in vertices:
			error = maxf(error, absf((initial * point).length() - (node.transform * point).length()))
	peak_error = maxf(peak_error, error)
	check(error < 0.0001, "Pitch preserves the hub radius of every blade vertex")


func check_motion(actor: Actor, frame: Dictionary) -> void:
	var truth: Dictionary = frame.rendering_truth
	frame.run_id = "live-motion"
	actor.update_from_view(frame, 0.)
	var original: Basis = actor._bodies.rotor1.basis
	var other: Basis = actor._bodies.rotor2.basis
	actor.update_from_view(frame, 1. / 240.)
	var advance: float = truth.rotor_spin_rad_s[0] / 240.
	check(actor._bodies.rotor1.basis.is_equal_approx(original * Basis(Vector3.BACK, advance)), "Signed first rotor advance")
	check(actor._bodies.rotor2.basis.is_equal_approx(other * Basis(Vector3.BACK, -advance)), "Opposite second rotor advance")
	frame.paused = true
	actor.update_from_view(frame, 0.02)
	check(actor._bodies.rotor1.basis.is_equal_approx(original), "Pause uses measured pose without motion")
	check(actor._blades[0].node.visible and not actor._blades[0].exposure.visible, "Paused blades are sharp")
	for key: String in actor._shafts:
		var shaft: Dictionary = actor._shafts[key]
		var node := actor._bodies[key]
		var center: Vector3 = node.transform * shaft.center
		var axis := Vector3.RIGHT if key in ["shaft1", "shaft3"] else Vector3.UP
		var q := Quaternion(axis, 1.31)
		truth.body_poses[key].quaternion_wxyz = [q.w, q.x, q.y, q.z]
		actor.update_from_view(frame, 0.)
		check((node.transform * shaft.center).distance_to(center) < 0.00001, "Shaft spin retains the drawn centerline")
	frame.paused = false
	frame.run_id = "jitter"
	var omega: float = truth.rotor_spin_rad_s[0]
	var last := original
	for i in range(61):
		# 25 Hz poses sampled by 60 Hz presentation, including repeated packets.
		truth.t_s = floorf(i * 25. / 60.) / 25.
		var q := Quaternion(Vector3.BACK, truth.t_s * omega)
		truth.body_poses.rotor1.quaternion_wxyz = [q.w, q.x, q.y, q.z]
		actor.update_from_view(frame, 1./60.)
		var current := actor._bodies.rotor1.basis
		if i > 0:
			var relative := last.inverse() * current
			check(absf(atan2(relative.x.y, relative.x.x) - omega / 60.) < .35, "Measured rotor advance across packet boundaries")
		last = current
	check(actor._blades[0].exposure.visible, "Live high-speed rotor uses the authored mesh for exposure")
	actor.update_from_view(frame, .2)
	original = actor._bodies.rotor1.basis
	actor.update_from_view(frame, .2)
	check(actor._bodies.rotor1.basis.is_equal_approx(original), "Stale telemetry stops extrapolation")


func check_independent_rotors(actor: Actor) -> void:
	var frame := fixture(actor)
	var truth: Dictionary = frame.rendering_truth
	truth.rotor_spin_rad_s = [93., -101., 127., -119.]
	truth.pitch_deg = [4., 11., 18., 26.]
	var base := Basis(Vector3.UP, .31)
	var root_q := base.get_rotation_quaternion()
	truth.body_poses.airframe.quaternion_wxyz = [root_q.w, root_q.x, root_q.y, root_q.z]
	for i in 4:
		var q := Quaternion(Vector3.RIGHT, .13 * (i+1))
		truth.body_poses["rotor%d" % (i+1)].quaternion_wxyz = [q.w, q.x, q.y, q.z]
	for rate: float in [.5, 1., 2.]:
		frame.time_scale = rate
		frame.run_id = "spin-%s" % rate
		var steps := [[.01,0.], [.01,.01], [.02,0.], [.01,0.], [.2,.12], [.2,.12], [.01,0.], [.01,.01], [.01,0.]]
		for idx in steps.size():
			var step: Array = steps[idx]
			frame.paused = idx == 2
			if idx == 6:
				truth.t_s += .04
			if idx == 8:
				frame.run_id += "-new"
			actor.update_from_view(frame, step[0])
			check(actor.pose_ready, "Independent spin frame accepted")
			for i in 4:
				var measured := base.inverse() * Basis(Vector3.RIGHT, .13 * (i+1))
				var expected := measured * Basis(Vector3.BACK, truth.rotor_spin_rad_s[i] * step[1] * rate)
				var actual := actor._bodies["rotor%d" % (i+1)].basis
				check(actual.x.distance_to(expected.x) < .00001 and actual.y.distance_to(expected.y) < .00001,
					"Rotor %d signed phase at %sx step %d" % [i+1, rate, idx])
			for blade in actor._blades:
				var rotation: Basis = blade.node.basis * blade.rest.basis.inverse()
				var expected := Basis(blade.axis, deg_to_rad(truth.pitch_deg[blade.fan]))
				check(rotation.is_equal_approx(expected), "Independent blade pitch")
				if blade.exposure != null and (frame.paused or step[1] == .12):
					check(blade.node.visible and not blade.exposure.visible, "Sharp blades at pause or stale cap")


func prepare_lighting() -> void:
	var sky := WorldEnvironment.new()
	sky.environment = Environment.new()
	sky.environment.background_mode = Environment.BG_COLOR
	sky.environment.background_color = Color("3b5368")
	sky.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky.environment.ambient_light_color = Color("d4e7ff")
	sky.environment.ambient_light_energy = 1.5
	root.add_child(sky)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, -30, 0)
	light.light_energy = 3.0
	root.add_child(light)
	camera = Camera3D.new()
	camera.fov = 43.
	camera.near = 0.03
	root.add_child(camera)
	camera.current = true


func capture(actor: Actor, frame: Dictionary, filename: String) -> void:
	var hub := actor._bodies.rotor1.global_position
	camera.global_position = hub + actor.global_basis * Vector3(1.7, -1.75, 3.0)
	camera.look_at(hub, actor.global_basis.z)
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(out.path_join(filename + ".png")) == OK, "Save image " + filename)
