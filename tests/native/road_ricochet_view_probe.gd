extends SceneTree
## Supply --fixtures= followed by the directory of Windows Road harbour snapshots.

const Ricochet = preload("res://flight/road_ricochet_view.gd")
const BOATS := ["ricochet-airport", "ricochet-marina"]
const PROFILES := ["rc01-planing-3pt-v1", "rc01-hydrofoil-ski-v1"]
const WORLD := "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c"
var failures := 0


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var fixtures := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--fixtures="):
			fixtures = arg.trim_prefix("--fixtures=")
	var camera := Camera3D.new()
	root.add_child(camera)
	for index in BOATS.size():
		var id: String = BOATS[index]
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(fixtures.path_join(id + ".json")))
		if not data is Dictionary or data.get("world_fingerprint") != WORLD:
			check(false, id + " fixture belongs to the Road world")
			continue
		var boat: Dictionary = data.boat
		var model: Dictionary = data.boat_model
		var actor := Ricochet.new()
		root.add_child(actor)
		check(boat.profile_id == PROFILES[index] and model.meshes.size() == 31, id + " selected model")
		check(actor.setup(boat, model), id + " accepted matching hull and solver model")
		actor.update_from_view({"boat": boat}, 0.0)
		var position: Array = boat.body_poses.airframe.position
		var expected := Vector3(position[0], position[2], -position[1])
		check(actor.pose_ready and actor.visible and actor.global_position.is_equal_approx(expected), id + " measured hull pose")
		check(actor.aim_cockpit(camera, 0.0, 0.0), id + " cockpit camera")
		check(actor.to_local(camera.global_position).distance_to(Vector3(1.18, 0.0, 1.28)) < 0.001, id + " authored eye")
		actor.set_cockpit_cutaway(true)
		check(actor.articulation_ready and actor.asset_sha256 == model.geometry_sha256, id + " geometry identity")
		var partial := boat.duplicate(true)
		for body: String in boat.body_poses:
			if body != "airframe":
				partial.body_poses.erase(body)
		actor.update_from_view({"boat": partial}, 0.0)
		check(not actor.pose_ready and not actor.visible, id + " incomplete solver pose is hidden")
		var different := boat.duplicate(true)
		different.profile_id = PROFILES[1 - index]
		actor.update_from_view({"boat": different}, 0.0)
		check(not actor.pose_ready and not actor.visible, id + " unselected profile is hidden")
		actor.queue_free()
	print("Road Ricochet actors and cockpit: %d failures" % failures)
	quit(0 if failures == 0 else 1)


func check(passed: bool, label: String) -> void:
	if not passed:
		failures += 1
		push_error(label)
