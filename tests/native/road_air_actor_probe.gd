extends SceneTree
## Checks the original Road GLBs and the world/camera transforms used by its browser.
## Optional --samples=FILE consumes actual r6 and harpie simulator views.

const Actor = preload("res://flight/road_air_vehicle.gd")
var failures := 0
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, description: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(description)


func close_to(left: Vector3, right: Vector3) -> bool:
	return left.distance_to(right) < 0.001


func r6_input() -> Dictionary:
	var bodies := {}
	for i in Actor.R6_BODIES.size():
		bodies[Actor.R6_BODIES[i]] = {"position": [10.0 + i, -11.0, 12.0], "quaternion_wxyz": [1, 0, 0, 0]}
	bodies.cabin.quaternion_wxyz = [sqrt(0.5), 0, 0, sqrt(0.5)]
	return {"active": true, "paused": false, "run_id": "r6", "time_scale": 1.0,
		"rendering_truth": {"t_s": 1.0, "body_poses": bodies, "rotor_spin_rad_s": [1, -2, 3, -4], "pitch_deg": [8, 11, 15, 19],
			"provenance": {"airframe_variant": "r6", "render_asset": "/assets/airframe-r6.glb"}}}


func harpie_input(actor: Node) -> Dictionary:
	var angles := {}
	for name_in_sim: String in actor._hinges:
		angles[name_in_sim] = 0.0
	var truth := {"variant": "harpie-zipline-concept", "position_enu_m": [2.0, -3.0, 4.0], "quaternion_wxyz": [1, 0, 0, 0],
		"joint_rad": angles, "provenance": {"variant": "harpie-zipline-concept", "render_asset": "/assets/harpie-zipline-physics.glb",
			"render_asset_sha256": Actor.HARPIE_DISPLAY_SHA, "model_xml_sha256": Actor.HARPIE_XML_SHA, "revision": Actor.HARPIE_REVISION}}
	return {"rendering_truth": truth}


func run() -> void:
	var asset_root := ProjectSettings.globalize_path("res://../public/assets").simplify_path()
	var samples: Dictionary = {}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--samples="):
			var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(arg.trim_prefix("--samples=")))
			check(data is Dictionary and data.has("r6") and data.has("harpie"), "Requested solver samples load")
			if data is Dictionary:
				samples = data
	var camera := Camera3D.new()
	root.add_child(camera)
	for family: String in ["r6", "harpie"]:
		var actor := Actor.new()
		var ok := actor.setup(family, asset_root)
		root.add_child(actor)
		check(ok and actor.articulation_ready and not actor.pose_ready, "Pinned " + family + " original rig binds before any pose")
		if ok:
			if family == "r6":
				check_r6(actor, camera)
			else:
				check_harpie(actor, camera)
			if samples.has(family):
				actor.update_from_view(samples[family], 0.0)
				check(actor.pose_ready and actor.visible and actor.aim_cockpit(camera, 0.0, 0.0),
					family + " accepts the real Road solver view and produces a cockpit pose")
		actor.free()
	camera.free()
	print("Road air actor checks: %d/%d passed" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)


func check_r6(actor: Actor, camera: Camera3D) -> void:
	var state := r6_input()
	var truth: Dictionary = state.rendering_truth
	actor.update_from_view(state, 0.0)
	check(actor.asset_sha256 == Actor.R6_DISPLAY_SHA and actor._bodies.size() == 20 and actor._shafts.size() == 4
		and actor._blades.size() == 16, "R6 binds all connected display frames, shaft centers and pitch blades")
	check(actor.pose_ready and close_to(actor.global_position, Vector3(10, 12, 11)), "R6 follows measured ENU free body")
	var cabin: Node3D = actor._bodies.cabin
	check(close_to(cabin.global_position, Vector3(11, 12, 11)), "R6 cabin has its independent measured world position")
	check(actor.aim_cockpit(camera, 0.0, 0.0) and close_to(camera.global_position, Vector3(10.98, 12.25, 11.30))
		and close_to(-camera.global_basis.z, Vector3.RIGHT), "R6 seat and optical axis use measured cabin attitude")
	var blade: Dictionary = actor._blades[0]
	check(is_equal_approx(blade.node.quaternion.angle_to(Quaternion(blade.axis, deg_to_rad(truth.pitch_deg[blade.fan]))), 0.0),
		"R6 blade pitch follows the measured fan channel")
	actor.set_cockpit_cutaway(true)
	check(not actor._seat_meshes.is_empty() and not actor._seat_meshes[0].visible
		and actor._housings[0].get_surface_override_material(0) != null, "R6 cockpit removes the near seat obstruction and fades the housing")
	actor.set_cockpit_cutaway(false)
	check(actor._seat_meshes[0].visible and actor._housings[0].get_surface_override_material(0) == null,
		"External R6 view restores the original mesh and material")
	truth.body_poses.erase("cabin")
	actor.update_from_view(state, 0.0)
	check(not actor.pose_ready and not actor.visible and not actor.aim_cockpit(camera, 0, 0), "Missing R6 cabin invalidates pose")


func check_harpie(actor: Actor, camera: Camera3D) -> void:
	var state := harpie_input(actor)
	var truth: Dictionary = state.rendering_truth
	actor.update_from_view(state, 0)
	check(actor.pose_ready and actor.asset_sha256 == Actor.HARPIE_DISPLAY_SHA and actor._hinges.size() == 19,
		"Harpie binds the pinned model and all 19 physical hinges")
	check(close_to(actor.global_position, Vector3(2, 4, 3)), "Harpie follows the measured release position")
	check(actor.aim_cockpit(camera, 0, 0) and close_to(camera.global_position, actor._eye.global_position)
		and close_to(-camera.global_basis.z, actor._eye.global_basis.x), "Harpie camera originates at the visor and faces along its anterior axis")
	var previous_eye := camera.global_position
	truth.joint_rad.neck_pitch = 0.4
	actor.update_from_view(state, 0.02)
	actor.aim_cockpit(camera, 0, 0)
	check(camera.global_position.distance_to(previous_eye) > 0.005, "Measured neck movement carries the visor camera")
	actor.set_cockpit_cutaway(true)
	check(not actor._model.visible and actor.aim_cockpit(camera, 0.25, -0.1), "Harpie visor mode hides the exterior and keeps its eye transform")
	actor.set_cockpit_cutaway(false)
	check(actor._model.visible, "External Harpie view restores its authored model")
	truth.joint_rad.erase("neck_pitch")
	actor.update_from_view(state, 0.0)
	check(not actor.pose_ready and not actor.visible, "Incomplete Harpie joints suppress stale visuals")
