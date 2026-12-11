extends RefCounted

const BENCH_RECEIPT := "harpie-component-assembly-receipt-v1"
const AERO_RECEIPT := "vtx.aero.sweep-result/1.0.0"
const MAX_DOCUMENT_BYTES := 16 * 1024 * 1024
const MAX_ASSET_BYTES := 128 * 1024 * 1024
const MAX_ASSEMBLY_BYTES := 64 * 1024
const CUE_HEADER := "Type,Start timecode,End timecode,Start seconds,End seconds,Duration seconds,Track,Label,Asset,Source in seconds,Source out seconds,Fade in seconds,Fade out seconds,Cinematic look,Foley effect,Effect intensity,Source link,Notes"


static func open(path: String, tool: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"error": "Could not open the selected file."}
	var extension := path.get_extension().to_lower()
	var limit := MAX_DOCUMENT_BYTES if extension in ["json", "csv"] else MAX_ASSET_BYTES
	var length := file.get_length()
	if length <= 0 or length > limit:
		return {"error": "Choose a nonempty file of at most %d MiB." % int(limit / 1048576.0)}
	var data := file.get_buffer(length)
	if data.size() != length:
		return {"error": "Could not read the complete file."}
	match extension:
		"json":
			return from_json(path.get_file(), data, tool)
		"csv":
			if tool == "Producer":
				var source := utf8(data)
				if source.get_slice("\n", 0).trim_suffix("\r") == CUE_HEADER:
					return record(path.get_file(), "cue sheet", data, source.left(4000))
		"glb":
			if tool in ["Blendstra", "Engineering Inspection"]:
				return glb(path.get_file(), data)
		"wav", "mp3", "ogg":
			if tool == "Producer":
				return record(path.get_file(), "audio", data)
		"webm", "mp4":
			if tool == "Producer":
				return record(path.get_file(), "film", data)
	return {"error": "The selection does not match this tool's export formats."}


static func from_json(file_name: String, data: PackedByteArray, tool: String) -> Dictionary:
	var value := JSON.new()
	if data.size() > MAX_DOCUMENT_BYTES or value.parse(utf8(data)) != OK or not value.data is Dictionary:
		return {"error": "Choose a valid UTF-8 JSON document."}
	var project: Dictionary = value.data
	match tool:
		"Console Studio":
			if not project.is_empty():
				return record(file_name, "layout export", data, project)
		"Producer":
			var payload: Variant = project.get("project") if project.get("format") == "vtx-studio" else project
			if payload is Dictionary and ((payload.get("tracks") is Array and payload.get("clips") is Array) 					or payload.get("app") in ["VTX Producer", "VTX Sound Studio"]):
				return record(file_name, "Producer project", data, payload)
			var pitch := _producer_pitch_preview(project)
			if not pitch.is_empty():
				return record(file_name, "pitch analysis", data, pitch)
		"Engineering Inspection", "Component Workbench":
			if project.get("schema") == BENCH_RECEIPT and project.get("components") is Array \
					and (not project.has("load_trace") or project.load_trace is Array):
				return record(file_name, "bench receipt", data, project)
			if tool == "Engineering Inspection" and project.get("rendering_truth") is Dictionary:
				return record(file_name, "flight snapshot", data, project)
			if project.get("schema") == AERO_RECEIPT and project.get("assessment") == "isolated_section_estimate":
				return record(file_name, "aero sweep", data, project)
			if project.get("components") is Array and project.has("steps") and data.size() <= MAX_ASSEMBLY_BYTES:
				return record(file_name, "bench assembly", data, project)
			if tool == "Component Workbench" and not project.is_empty():
				return record(file_name, "component export", data, project)
	return {"error": "This JSON does not match the selected export format."}


static func _producer_pitch_preview(report: Dictionary) -> String:
	# Producer Studio v11 exports the unwrapped analyzePitch result as JSON.
	var source: Variant = report.get("source")
	var cadence: Variant = report.get("frame_seconds")
	var frames: Variant = report.get("frames")
	var notes: Variant = report.get("notes")
	if not source is String or source not in ["file", "library", "audio"] \
			or not _finite(cadence) or not is_equal_approx(float(cadence), 0.02) \
			or not frames is Array or frames.size() > 6000 or not notes is Array or notes.size() > frames.size():
		return ""
	var previous := -1.0
	for frame: Variant in frames:
		if not frame is Dictionary or not _finite(frame.get("t")) or frame.t < 0.0 \
				or frame.t <= previous or not _finite(frame.get("db")):
			return ""
		for key: String in ["hz", "midi", "confidence"]:
			if not frame.has(key) or (frame[key] != null and not _finite(frame[key])):
				return ""
		previous = frame.t
	var lines := PackedStringArray(["%d stable notes · %d analysed frames" % [notes.size(), frames.size()]])
	for index in notes.size():
		var note: Variant = notes[index]
		if not note is Dictionary or not _finite(note.get("start_s")) or note.start_s < 0.0 \
				or not _finite(note.get("end_s")) or note.end_s < note.start_s \
				or not note.get("note") is String or note.note.is_empty() \
				or not _finite(note.get("hz")) or note.hz <= 0.0:
			return ""
		if index < 130:
			lines.append("%.3f s   %s   %.1f Hz" % [note.start_s, note.note, note.hz])
	if notes.is_empty():
		lines.append("No stable monophonic pitch was detected.")
	return "\n".join(lines)


static func _finite(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func record(file_name: String, kind: String, data: PackedByteArray, details: Variant = null) -> Dictionary:
	var sha := HashingContext.new()
	sha.start(HashingContext.HASH_SHA256)
	sha.update(data)
	return {"name": file_name, "kind": kind, "data": data, "sha256": sha.finish().hex_encode(), "details": details}


static func utf8(data: PackedByteArray) -> String:
	if data.size() >= 3 and data[0] == 0xef and data[1] == 0xbb and data[2] == 0xbf:
		data = data.slice(3)
	var source := data.get_string_from_utf8()
	return source if source.to_utf8_buffer() == data else ""


static func glb(file_name: String, data: PackedByteArray) -> Dictionary:
	if data.size() < 20 or data.decode_u32(0) != 0x46546c67 or data.decode_u32(4) != 2 			or data.decode_u32(8) != data.size() or data.decode_u32(16) != 0x4e4f534a:
		return {"error": "Choose a Blender or Blendstra glTF 2 binary export."}
	var json_length := data.decode_u32(12)
	var chunk_end := 20 + json_length
	if json_length < 4 or json_length % 4 != 0 or json_length > MAX_DOCUMENT_BYTES or chunk_end > data.size():
		return {"error": "The GLB metadata chunk is incomplete."}
	var parser := JSON.new()
	if parser.parse(utf8(data.slice(20, chunk_end))) != OK or not parser.data is Dictionary:
		return {"error": "The GLB metadata could not be decoded."}
	var metadata: Dictionary = parser.data
	if not metadata.get("asset") is Dictionary or metadata.asset.get("version") != "2.0":
		return {"error": "The GLB metadata does not identify glTF 2."}
	for collection: String in ["buffers", "images"]:
		var entries: Variant = metadata.get(collection, [])
		if not entries is Array:
			return {"error": "Expected GLB %s metadata." % collection}
		for entry: Variant in entries:
			if not entry is Dictionary or entry.has("uri"):
				return {"error": "Choose a self-contained GLB with embedded geometry and textures."}
	if chunk_end < data.size():
		if data.size() < chunk_end + 8 or data.decode_u32(chunk_end + 4) != 0x004e4942 				or data.size() != chunk_end + 8 + data.decode_u32(chunk_end):
			return {"error": "The GLB binary geometry chunk is incomplete."}
	var meshes: Variant = metadata.get("meshes")
	var nodes: Variant = metadata.get("nodes")
	if not meshes is Array or meshes.is_empty():
		return {"error": "The GLB contains no model meshes."}
	return record(file_name, "GLB asset", data, {
		"meshes": meshes.size(),
		"nodes": nodes.size() if nodes is Array else 0,
	})


static func save_copy(path: String, data: PackedByteArray) -> Error:
	var temporary := path + "." + Crypto.new().generate_random_bytes(6).hex_encode() + ".part"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(data)
	file.flush()
	var error := file.get_error()
	file.close()
	if error == OK:
		error = DirAccess.rename_absolute(temporary, path)
	if error != OK:
		DirAccess.remove_absolute(temporary)
	return error
