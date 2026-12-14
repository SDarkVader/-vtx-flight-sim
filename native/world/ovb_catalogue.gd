extends RefCounted
## Pinned, local OVB catalogue. A preview is a detached visual owned by its
## caller. The matching fragment is checked as data and never instantiated.

const MANIFEST_SHA256 := "47b8b223036ed2de6f8fd912e337fd955f79e82fc49929b6054c76c1907c7615"

var last_error := ""
var _root: DirAccess
var _entries := {}


func _init(catalogue_root: String = "") -> void:
	if catalogue_root.is_empty():
		var bundle := OS.get_environment("VTX_NATIVE_BUNDLE_ROOT")
		if bundle.is_empty():
			bundle = OS.get_executable_path().get_base_dir()
		catalogue_root = bundle.path_join("game/assets/vtx_ovb")
	var path := catalogue_root.replace("\\", "/")
	if not path.is_absolute_path() or path.begins_with("//") or path.contains("://"):
		last_error = "Expected an absolute local catalogue directory."
		return
	_root = DirAccess.open(path)
	if _root == null:
		last_error = "OVB catalogue directory unavailable."
		return
	var manifest := _read_pinned("manifest.json", MANIFEST_SHA256)
	if manifest.is_empty():
		return
	var catalogue: Dictionary = JSON.parse_string(manifest.get_string_from_utf8())
	for item: Dictionary in catalogue.assets:
		_entries[item.id] = item


func entries() -> Array:
	return _entries.values().duplicate(true)


func preview(id: String) -> Node3D:
	if _entries.is_empty():
		return null
	last_error = ""
	if not _entries.has(id):
		last_error = "Unknown OVB asset ID."
		return null
	var item: Dictionary = _entries[id]
	if _read_pinned(item.fragment_mjcf, item.fragment_sha256).is_empty():
		return null
	var data := _read_pinned(item.glb, item.glb_sha256)
	if data.is_empty():
		return null
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_buffer(data, _root.get_current_dir(), state) != OK:
		last_error = "Cannot import " + item.glb
		return null
	var model := document.generate_scene(state) as Node3D
	if model == null or not _matches(model, state.json, item.bounds_enu_m):
		if model != null:
			model.free()
		last_error = "Unexpected OVB preview geometry or materials for " + id
		return null
	model.name = id
	model.set_meta(&"ovb_label", item.label)
	return model


func _read_pinned(relative: String, expected: String) -> PackedByteArray:
	# Paths come exclusively from the pinned manifest. Refuse links in the
	# catalogue as well, including intermediate cargo and fragment directories.
	var path := ""
	for part in relative.split("/"):
		path = path.path_join(part)
		if part in ["", ".", ".."] or not part.is_valid_filename() or _root.is_link(path):
			last_error = "Invalid OVB catalogue path."
			return PackedByteArray()
	var file := FileAccess.open(_root.get_current_dir().path_join(path), FileAccess.READ)
	if file == null or file.get_length() == 0 or file.get_length() > 1024 * 1024:
		last_error = "Missing or invalid OVB file " + relative
		return PackedByteArray()
	var raw := file.get_buffer(file.get_length())
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(raw)
	if hash.finish().hex_encode() != expected:
		last_error = "OVB SHA-256 mismatch for " + relative
		return PackedByteArray()
	return raw


# These GLBs have flat, named mesh roots in Godot axes already. Compare the
# actual vertices with the visual ENU bounds without recentering the pivot.
static func _matches(model: Node3D, source: Dictionary, bounds: Dictionary) -> bool:
	if model.transform != Transform3D.IDENTITY or model.get_child_count() != source.nodes.size():
		return false
	var meshes := {}
	for node: Dictionary in source.nodes:
		meshes[node.name] = source.meshes[int(node.mesh)].primitives
	var low := Vector3.INF
	var high := -Vector3.INF
	for child in model.get_children():
		var part := child as MeshInstance3D
		if part == null or part.mesh == null or not meshes.has(str(part.name)):
			return false
		var primitives: Array = meshes[str(part.name)]
		if part.mesh.get_surface_count() != primitives.size():
			return false
		for i in primitives.size():
			var mat := part.get_active_material(i) as BaseMaterial3D
			if mat == null or mat.resource_name != source.materials[int(primitives[i].material)].name:
				return false
			var vertices: PackedVector3Array = part.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
			for point in part.transform * vertices:
				low = low.min(point)
				high = high.max(point)
	var a: Array = bounds["min"]
	var b: Array = bounds["max"]
	return low.distance_to(Vector3(a[0], a[2], -b[1])) < 0.00002 \
		and high.distance_to(Vector3(b[0], b[2], -a[1])) < 0.00002
