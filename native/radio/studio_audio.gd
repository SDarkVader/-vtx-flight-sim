extends RefCounted
## Only the metadata rename makes a render visible. Immutable files can be
## safely reused if a previous import was interrupted before that rename.

const Exchange = preload("res://tools/exchange_file.gd")
const FORMATS := ["wav", "mp3", "ogg"]
const FORMAT_HINT := "Choose WAV, MP3 or Ogg Vorbis audio. Ogg Opus is unsupported."


static func _digest(data: PackedByteArray) -> String:
	var sha := HashingContext.new()
	sha.start(HashingContext.HASH_SHA256)
	sha.update(data)
	return sha.finish().hex_encode()


static func decode(data: PackedByteArray, extension: String) -> AudioStream:
	if data.size() < 12 or data.size() > Exchange.MAX_ASSET_BYTES:
		return null
	var stream: AudioStream
	match extension:
		"wav":
			if data.decode_u32(0) != 0x46464952 or data.decode_u32(8) != 0x45564157 \
					or data.decode_u32(4) + 8 > data.size():
				return null
			stream = AudioStreamWAV.load_from_buffer(data)
		"mp3":
			var mp3 := AudioStreamMP3.new()
			mp3.data = data
			stream = mp3
		"ogg":
			# Vorbis identification packet follows the first page segment table.
			if data.size() < 28 or data.decode_u32(0) != 0x5367674f:
				return null
			var start := 27 + data[26]
			if data.slice(start, start + 7) != PackedByteArray([1, 118, 111, 114, 98, 105, 115]):
				return null
			stream = AudioStreamOggVorbis.load_from_buffer(data)
	if stream == null or not is_finite(stream.get_length()) or stream.get_length() <= 0.0:
		return null
	return stream


static func store(root: String, entry: Dictionary, radio: bool, existing := "") -> Dictionary:
	if entry.get("kind") != "audio" or not entry.get("data") is PackedByteArray \
			or not entry.get("name") is String:
		return {"error": FORMAT_HINT}
	var data: PackedByteArray = entry.data
	var extension: String = entry.name.get_extension().to_lower()
	if data.is_empty() or data.size() > Exchange.MAX_ASSET_BYTES or extension not in FORMATS:
		return {"error": FORMAT_HINT}
	var digest := _digest(data)
	if entry.get("sha256") != digest:
		return {"error": "Audio changed during transfer. Import the render again."}
	if decode(data, extension) == null:
		return {"error": "Could not decode this render. " + FORMAT_HINT}
	if not existing.is_empty() and FileAccess.file_exists(existing):
		if FileAccess.get_sha256(existing) == digest:
			return {"error": "This render is already in the cockpit radio."}
		return {"error": "The stored copy is damaged. Its bytes have been preserved."}
	var title: String = entry.name.get_file().get_basename().validate_filename().strip_edges().left(75)
	if title.is_empty():
		title = "Untitled"
	var directory := root.path_join(digest) if radio else root
	var path := directory.path_join(("Producer " + title if radio else digest) + "." + extension)
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return {"error": "Could not create the Studio audio folder."}
	if FileAccess.file_exists(path):
		if FileAccess.get_sha256(path) != digest:
			return {"error": "The stored copy is damaged. Its bytes have been preserved."}
	elif _write(path, data, digest) != OK:
		return {"error": "Could not save the audio copy. Check storage and permissions."}
	return {"title": title, "sha256": digest, "extension": extension, "path": path}


static func settings_source(path: String) -> String:
	# Recover an interrupted Windows replacement if the old name is absent.
	return path + ".bak" if not FileAccess.file_exists(path) and FileAccess.file_exists(path + ".bak") else path


static func commit(path: String, contents: String, revision: String) -> Error:
	if DirAccess.dir_exists_absolute(path):
		return ERR_FILE_CANT_WRITE
	# An older running instance must not silently discard a newer playlist.
	var source := settings_source(path)
	if FileAccess.file_exists(source):
		var previous := FileAccess.get_file_as_bytes(source)
		if previous.is_empty() or revision != _digest(previous):
			return ERR_BUSY
		if source == path and _write(path + ".bak", previous, revision) != OK:
			return ERR_FILE_CANT_WRITE
	elif not revision.is_empty():
		return ERR_BUSY
	var data := contents.to_utf8_buffer()
	return _write(path, data, _digest(data))


static func _write(path: String, data: PackedByteArray, digest: String) -> Error:
	var temporary := path + "." + Crypto.new().generate_random_bytes(8).hex_encode() + ".part"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(data)
	file.flush()
	var error := file.get_error()
	file.close()
	if error == OK and FileAccess.get_sha256(temporary) != digest:
		error = ERR_FILE_CANT_WRITE
	if error == OK:
		error = DirAccess.rename_absolute(temporary, path)
	if error != OK:
		DirAccess.remove_absolute(temporary)
	return error
