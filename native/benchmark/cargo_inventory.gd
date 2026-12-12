extends RefCounted
## Offline F01 material and scale comparison. The catalogue validates the pinned
## GLB bytes, original materials and metre bounds. No MJCF is instantiated here.
const Freight := preload("res://benchmark/freight_review.gd")
const Catalogue := preload("res://world/ovb_catalogue.gd")

# Fit between the existing 3 x 2 m deck joints. The two smaller loads flank
# the beam in front so the silhouettes and pickup plates remain visible.
const SLOTS := {
	"C01": Vector2(-1.05, .44), "C02": Vector2(.98, .44), "C03": Vector2(.95, -.35),
	"C04": Vector2(-.04, .44), "C05": Vector2(.04, -.35), "C06": Vector2(-.91, -.35),
}
const VIEWS := [
	["deck", Vector3(-.35, 1.68, 3.34), 30.],
	["oblique", Vector3(1.12, 2.95, 2.20), 35.],
]


static func run(world: Node3D, camera: Camera3D, surface: Viewport, directory: String) -> bool:
	var model := Freight.new()
	var source := directory.path_join("formed")
	if not model.read_model(source, true):
		model.free()
		return false
	# read_model already registered the surveyed single load. Reuse its deck
	# datum, then remove only that copy from this temporary review branch.
	var original := model.get_node_or_null("C06") as Node3D
	if original == null or not original.has_meta(&"ovb_label"):
		model.free()
		return false
	var centre := original.position + Vector3(1.5, 0., .94)
	original.free()
	var assets := _place(model, centre)
	if assets.size() != SLOTS.size():
		model.free()
		return false

	var previous := camera.global_transform
	var lens := camera.fov
	var clip := camera.near
	var state: Dictionary = world.get_lighting_state()
	world.add_child(model)
	var frames := []
	var success := model.seat(world._terrain)
	if success:
		camera.near = .075
		success = await _capture(world, model, camera, surface, centre, directory, frames)
	model.restore()
	model.free()
	camera.global_transform = previous
	camera.fov = lens
	camera.near = clip
	world.set_lighting_mode(StringName(state.lighting_mode))
	if not success:
		return false
	var out := FileAccess.open(directory.path_join("cargo-inventory.json"), FileAccess.WRITE)
	if not out:
		return false
	out.store_string(JSON.stringify({
		"visual_only": true, "scale": 1.0, "manifest_sha256": Catalogue.MANIFEST_SHA256,
		"deck_sha256": FileAccess.get_sha256(source.path_join("surfaces.bin")),
		"assets": assets, "frames": frames,
	}, "\t"))
	out.flush()
	return out.get_error() == OK


static func _place(model: Node3D, centre: Vector3) -> Array:
	var root := OS.get_environment("VTX_NATIVE_BUNDLE_ROOT")
	if root.is_empty():
		root = OS.get_executable_path().get_base_dir()
	root = root.path_join("game/assets/vtx_ovb")
	var catalogue := Catalogue.new(root)
	var assets := []
	for item: Dictionary in catalogue.entries():
		if not SLOTS.has(item.id):
			continue
		var load_model := catalogue.preview(item.id)
		if not load_model:
			push_error(catalogue.last_error)
			return []
		var finish := preload("res://world/ovb_finish.gd").apply(load_model, item.id)
		model.add_child(load_model)
		var slot: Vector2 = SLOTS[item.id]
		load_model.position = centre + Vector3(slot.x, 0., slot.y)
		var file := FileAccess.open(root.path_join(item.glb), FileAccess.READ)
		if not file:
			return []
		var p := load_model.position
		assets.append({"id": item.id, "label": item.label, "source": root.path_join(item.glb),
			"sha256": item.glb_sha256, "bytes": file.get_length(), "meshes": load_model.get_child_count(),
			"bounds_enu_m": item.bounds_enu_m, "deck_xyz_m": [p.x, p.y, p.z], "finish": finish})
	return assets


static func _capture(world: Node3D, model: Freight, camera: Camera3D, surface: Viewport,
		centre: Vector3, directory: String, frames: Array) -> bool:
	for mode: String in ["day", "dusk"]:
		world.set_lighting_mode(mode)
		model.light(mode == "dusk")
		for shot: Array in VIEWS:
			var eye: Vector3 = centre + shot[1]
			var aim := centre + Vector3.UP * .19
			camera.fov = shot[2]
			camera.global_position = Freight.FRAME * eye
			camera.look_at(Freight.FRAME * aim)
			for settle in 44:
				await RenderingServer.frame_post_draw
			var image := surface.get_texture().get_image()
			var file := "cargo-%s-%s.png" % [shot[0], mode]
			if not image or image.get_size() != Vector2i(3840, 2160) or image.save_png(directory.path_join(file)) != OK:
				return false
			frames.append({"file": file, "light": mode, "eye_m": [eye.x, eye.y, eye.z],
				"aim_m": [aim.x, aim.y, aim.z], "fov": camera.fov,
				"pixels": [image.get_width(), image.get_height()], "viewport_scale_3d": surface.scaling_3d_scale})
	return true
