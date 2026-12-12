extends RefCounted
## Additional render skins only, applied to the six detached models returned
## by ovb_catalogue.preview(). Original manifest, fragments, names and pivots
## remain authoritative. A failed check leaves the entire original load intact.
const SHA256 := {
	"C01": "9a2d1f7a4c3e54df7a68daa2cc04152b86642c8f928b149bc8dba44cc8c88d39",
	"C02": "6bbfa97791d073cfcbc3091142f3d39747b282e4d8d2b7c7cffb8b42e94ffa07",
	"C03": "919a33296e433381e79b3e726cfa52d66fc0d628b32f7404213ce5e6143f66dc",
	"C04": "f261df2e51c50b26a1ac4e94c726e861abec0c30ab44fb109e95a6a5feb616f1",
	"C05": "ba08c13f0c24e55d7b839ba7dfed3633c455fd4c007fcc254201a35d30603f61",
	"C06": "766c052e15a77473386592928e45a4211cb4375d72705f10659100293db10935",
}
const TOLERANCE_M := .0001
const LIMIT_BYTES := 6 * 1024 * 1024


# GLBs have normals but no UVs. Project in each fragment's rest space so
# wear follows a detached body. Both ranges use the same metre scale.
const GRAIN := preload("res://world/surface_textures/alloy-rough.webp")
const TOOLING := preload("res://world/surface_textures/alloy-normal.webp")


static func _finish_mesh(mesh: Mesh, seen: Dictionary, near_view: bool) -> void:
	for i in mesh.get_surface_count():
		var surface := mesh.surface_get_material(i) as StandardMaterial3D
		if surface == null or seen.has(surface):
			continue
		seen[surface] = true
		var rubber := surface.resource_name == "VTX_rubber"
		var plate := surface.resource_name in ["VTX_contact", "mat_ais1018_plate"]
		surface.uv1_triplanar = true
		surface.uv1_triplanar_sharpness = 5.0
		surface.uv1_scale = Vector3.ONE * (4.0 if rubber else 2.0 if plate else 1.25)
		surface.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		# The shared grain averages 0.66. Preserve the source finish at distance.
		surface.roughness_texture = GRAIN
		surface.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		surface.roughness = clampf(surface.roughness * 1.5, 0.32, 1.0)
		if near_view:
			surface.normal_enabled = true
			surface.normal_texture = TOOLING
			surface.normal_scale = 0.14 if plate else 0.32 if rubber else 0.22
		if surface.resource_name == "mat_epm_flux_cyan":
			# The catalogue's distant pickup rim is a machinery marking.
			surface.emission = Color("#ffb331")
			surface.albedo_color = Color("#ffb331")


static func _fallback(code: String, reason: String) -> Dictionary:
	push_warning("OVB %s kept the original catalogue mesh. %s" % [code, reason])
	return {"applied": false, "reason": reason}


static func apply(model: Node3D, code: String, keep_distant := false) -> Dictionary:
	if not SHA256.has(code) or model.name != code or not model.has_meta(&"ovb_label"):
		return _fallback(code, "Not a pinned load.")
	var base := OS.get_environment("VTX_NATIVE_BUNDLE_ROOT")
	if base.is_empty():
		base = OS.get_executable_path().get_base_dir()
	var assets := DirAccess.open(base.path_join("game/assets"))
	var file_name := code + ".glb"
	var dir := "vtx_cargo_finish"
	var path := dir.path_join(file_name)
	if not assets or assets.is_link(dir) or assets.is_link(path):
		return _fallback(code, "Invalid finish directory.")
	var file := FileAccess.open(assets.get_current_dir().path_join(path), FileAccess.READ)
	if not file or file.get_length() < 20 or file.get_length() > LIMIT_BYTES:
		return _fallback(code, "Missing or invalid finish.")
	var raw := file.get_buffer(file.get_length())
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(raw)
	var digest := hash.finish().hex_encode()
	if digest != SHA256[code]:
		return _fallback(code, "Finish SHA-256 mismatch.")
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_buffer(raw, assets.get_current_dir().path_join(dir), state) != OK:
		return _fallback(code, "Unreadable finish GLB.")
	var refined := doc.generate_scene(state) as Node3D
	if not refined:
		return _fallback(code, "Finish scene unavailable.")
	var pairs := _match(model, refined, state.json.get("nodes", []))
	if pairs.is_empty():
		refined.free()
		return _fallback(code, "Body names, transforms or assembly bounds differ.")
	# Change only render resources, after every body and surface passed.
	var seen := {}
	for part: MeshInstance3D in pairs:
		var skin: MeshInstance3D = pairs[part]
		if keep_distant:
			_finish_mesh(part.mesh, seen, false)
			part.set_meta(&"ovb_far_mesh", part.mesh)
		_finish_mesh(skin.mesh, seen, true)
		part.mesh = skin.mesh
		for i in skin.mesh.get_surface_count():
			part.set_surface_override_material(i, skin.get_surface_override_material(i))
	refined.free()
	return {"applied": true, "source": path, "sha256": digest, "bytes": raw.size()}


static func _match(model: Node3D, refined: Node3D, nodes: Array) -> Dictionary:
	if refined.transform != Transform3D.IDENTITY or nodes.size() != model.get_child_count() \
			or refined.get_child_count() != nodes.size():
		return {}
	var names := {}
	for node: Dictionary in nodes:
		if not node.has("name") or names.has(node.name) or not node.has("mesh"):
			return {}
		names[node.name] = true
	var original := {}
	for part in model.get_children():
		original[str(part.name)] = part
	var pairs := {}
	var before := AABB()
	var after := AABB()
	for skin in refined.get_children():
		var key := str(skin.name)
		var part := original.get(key) as MeshInstance3D
		if not part or not names.has(key) or not skin is MeshInstance3D or not skin.mesh \
				or skin.mesh.get_surface_count() < 1 or skin.get_child_count() != 0 \
				or not skin.transform.is_finite() or not part.basis.is_equal_approx(skin.basis) \
				or part.position.distance_to(skin.position) > TOLERANCE_M:
			return {}
		for i in skin.mesh.get_surface_count():
			if not skin.get_active_material(i) is BaseMaterial3D or skin.mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES:
				return {}
		# Individual skins can meet differently at a seam. Use the original
		# body frame for both bounds, as it drives the rendered replacement.
		var a := part.transform * part.mesh.get_aabb()
		var b: AABB = part.transform * skin.mesh.get_aabb()
		if not b.is_finite():
			return {}
		before = a if pairs.is_empty() else before.merge(a)
		after = b if pairs.is_empty() else after.merge(b)
		pairs[part] = skin
	if before.position.distance_to(after.position) > TOLERANCE_M \
			or before.end.distance_to(after.end) > TOLERANCE_M:
		return {}
	return pairs
