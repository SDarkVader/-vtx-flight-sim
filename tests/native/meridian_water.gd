extends SceneTree
## Run after meridian_water.py with VTX_NATIVE_BUNDLE_ROOT pointing at its output.
## This exercises the actual water renderer without launching the simulator.
const World = preload("res://world/meridian_world.gd")
const Actor = preload("res://flight/meridian_vehicle_view.gd")
var errors := 0
var output := OS.get_environment("VTX_NATIVE_BUNDLE_ROOT")
var gpu := DisplayServer.get_name() != "headless"


func _check(valid: bool, detail: String) -> void:
	if not valid:
		errors += 1
		push_error(detail)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(output.path_join("water.json")))
	var world := World.new()
	var camera := Camera3D.new()
	var other := Camera3D.new()
	var actor := Actor.new()
	root.add_child(world)
	world.add_child(camera)
	world.add_child(other)
	world.add_child(actor)
	world.view_camera = camera
	other.position = Vector3(100, 100, 100)
	other.current = true
	world.stats = {"world_id":data.world_id, "world_sha256":data.world_sha256}
	world._heights = data.heights_m
	world._grid = world._heights.size()
	world._half = float(data.half_m)
	world._step = 2.0 * world._half / (world._grid - 1)
	world._add_environment(&"day")
	if gpu:
		# Native terrain tile containing the measured deployment and skim.
		world._terrain_steps({}, Rect2())
		world.add_child(world._terrain_tile(400, 320, world._coast_ground[0]))
	world._add_water(data)
	var level := float(data.harbour.waterLevelM)
	var mismatches := 0
	var peak := 0.0
	for point: Array in data.witnesses:
		var xy := Vector2(point[0], point[1])
		peak = maxf(peak, absf(world._height_at(xy) - point[3]))
		if world._is_in_water(xy, 0.5 * (point[3] + level), level) != (point[2] > 0.5):
			mismatches += 1
	_check(mismatches == 0 and peak < 0.001, "Mismatch between R02 physics and camera water test")
	var offshore := world.get_node("Offshore water backdrop") as MeshInstance3D
	var bounds := offshore.get_aabb()
	_check(offshore.mesh.surface_get_array_len(0) == 18 and bounds.position.x == -14000 and bounds.end.z == 14000, "Open sea backdrop")
	_check(world.stats.coast.islands == 13 and world.stats.coast.open_sea_m == 17340, "Open sea or island count")
	for side: Vector2 in [Vector2(-1, 0), Vector2(0, -1)]:
		var shore := side * 8000 + Vector2(-3500, -3500) * (Vector2.ONE + side)
		_check(world._is_in_water(shore - 40 * side, 5, level), "Open chart mouth incorrectly dry")
		_check(not world._is_in_water(shore + 40 * side, 5, level), "Offshore backdrop cannot extend physics")
	_check(actor.setup(data.shots[0]), "Unverified Habilis package")
	camera.fov = actor.cockpit_fov()
	camera.near = .1
	var lens: Array = []
	for shot: Dictionary in data.shots:
		actor.update_from_view(shot, 0.0)
		actor.set_cockpit_cutaway(true)
		_check(actor.aim_cockpit(camera, 0.0, 0.0), "Missing measured cockpit pose")
		_check(actor._cabin.is_visible_in_tree() and not actor._model.is_visible_in_tree(),
			"Exterior geometry visible from the cabin")
		_check(actor._cabin.global_transform.is_equal_approx(actor._cradle.global_transform),
			"Interior detached from measured cradle")
		world._process(0.0)
		var cradle: Transform3D = Actor._pose(shot.meridian_vehicle.body.cockpit_cradle)
		var eye := cradle * Vector3(.04, 0., .14)
		var z := eye.y
		_check(camera.global_position.distance_to(eye) < 0.0001 and world._underwater.visible == (z < level),
			"Underwater effect did not track the cockpit camera")
		lens.append([z, world._underwater.visible])
	camera.current = true
	var base := world._water_surface.mesh
	var start := Time.get_ticks_usec()
	world.update_water_surface(data.packets[0])
	var rebuild := Time.get_ticks_usec() - start
	var moving := world._water_surface.mesh
	_check(moving != base and moving == world._water_wash.mesh, "Moving wash mismatch")
	var durations := PackedFloat64Array()
	var sample_error := 0.0
	for i in 20:
		var packet: Dictionary = data.packets[1 - i % 2]
		start = Time.get_ticks_usec()
		world.update_water_surface(packet)
		durations.append((Time.get_ticks_usec() - start) / 1000.0)
		_check(world._water_surface.mesh == moving, "Same-grid reallocation")
		for patch: Dictionary in packet.water_surface.patches:
			var origin := Vector2(patch.origin[0], patch.origin[1])
			var values := Marshalls.base64_to_raw(patch.offset_f32le).to_float32_array()
			var centre := origin + Vector2(48, 48)
			sample_error = maxf(sample_error, absf(world._water_tide.surface_at(centre) - level - values[1200]))
	_check(sample_error < 0.000001, "Wave field disagrees with the vehicle solver")
	durations.sort()
	var malformed: Dictionary = data.packets[1].duplicate(true)
	malformed.water_surface.patches[0].offset_f32le = "AA=="
	world.update_water_surface(malformed)
	_check(world._water_surface.mesh == base and world._water_wash.mesh == base, "Invalid samples retained")
	for key in ["samples", "spacing_m", "origin", "t_s"]:
		world.update_water_surface(data.packets[0])
		malformed = data.packets[1].duplicate(true)
		match key:
			"origin": malformed.water_surface.patches[0].origin[0] = {}
			"t_s": malformed.t_s = []
			"samples": malformed.water_surface.samples = 49.5
			"spacing_m": malformed.water_surface.spacing_m = null
		world.update_water_surface(malformed)
		_check(world._water_surface.mesh == base and world._water_wash.mesh == base,
			"Malformed packet field " + key)
	var summary := {"errors":errors, "witnesses":data.witnesses.size(), "mismatches":mismatches,
		"bed_max_error_m":peak, "wave_max_centre_error_m":sample_error, "regrid_ms":rebuild / 1000.0,
		"refresh_median_ms":durations[9], "refresh_p95_ms":durations[18], "lens":lens,
		"gpu":RenderingServer.get_video_adapter_name(), "wet_m2":data.wet_m2}
	if gpu:
		for idx in [0, 2]:
			actor.update_from_view(data.shots[idx], 0.0)
			actor.aim_cockpit(camera, 0.0, -0.32 if idx == 0 else 0.0)
			var intervals := PackedFloat64Array()
			for frame in 100:
				start = Time.get_ticks_usec()
				await RenderingServer.frame_post_draw
				if frame >= 20:
					intervals.append((Time.get_ticks_usec() - start) / 1000.0)
			intervals.sort()
			summary["draw_p95_ms_" + str(idx)] = intervals[75]
			var image := root.get_texture().get_image()
			_check(image.save_png(output.path_join("lens-%d.png" % idx)) == OK, "Screenshot")
	actor.set_cockpit_cutaway(false)
	_check(actor._model.is_visible_in_tree() and not actor._cabin.is_visible_in_tree(),
		"Exterior did not return after cockpit view")
	summary.errors = errors
	print("WATER ", JSON.stringify(summary))
	quit(1 if errors else 0)
