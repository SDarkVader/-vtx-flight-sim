extends Node
## Draws on the proposed Vulkan adapter before Options can save it.

const FLAG := "--vtx-gpu-trial="
const SECONDS := 15
const ROOT := "user://graphics-trials"
var directory := ""
var request := ConfigFile.new()


static func begin(settings: Dictionary) -> Dictionary:
	var token := Crypto.new().generate_random_bytes(16).hex_encode()
	var folder := ROOT.path_join(token)
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return {}
	var input := ConfigFile.new()
	input.set_value("trial", "settings", settings)
	input.set_value("trial", "until_unix", Time.get_unix_time_from_system() + SECONDS)
	if input.save(folder.path_join("request.cfg")) != OK:
		cleanup(folder)
		return {}
	var args := PackedStringArray(["--scene", "res://graphics/gpu_trial.tscn", "--rendering-driver", "vulkan", "--rendering-method",
		RenderingServer.get_current_rendering_method(), "--windowed", "--resolution", "128x128",
		"--position", "-10000,-10000",
		"--log-file", ProjectSettings.globalize_path(folder.path_join("device.log"))])
	if settings.gpu_index >= 0:
		args.append_array(PackedStringArray(["--gpu-index", str(settings.gpu_index)]))
	args.append_array(PackedStringArray(["--", FLAG + token]))
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid < 0:
		cleanup(folder)
		return {}
	return {"directory":folder, "pid":pid}


static func cleanup(folder: String) -> void:
	# Removing the request also cancels a still-running test window.
	for file in ["request.cfg", "response.tmp", "response.cfg", "device.log"]:
		var path := folder.path_join(file)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


static func vulkan_device(log_text: String) -> int:
	for line in log_text.split("\n"):
		var start := line.find(" - Using Device #")
		if line.strip_edges().begins_with("Vulkan ") and start >= 0:
			var number := line.substr(start + " - Using Device #".length()).get_slice(":", 0)
			if number.is_valid_int():
				return int(number)
	return -1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with(FLAG):
			var token := arg.trim_prefix(FLAG)
			if token.length() == 32 and token.is_valid_hex_number(false):
				directory = ROOT.path_join(token)
			break
	if directory.is_empty() or request.load(directory.path_join("request.cfg")) != OK or not _parent_waiting():
		get_tree().quit(2)
		return
	var settings: Dictionary = request.get_value("trial", "settings", {})
	var index: int = settings.get("gpu_index", -1)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(64, 64)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.transparent_bg = true
	add_child(viewport)
	var camera := Camera3D.new()
	camera.position.z = 3.0
	viewport.add_child(camera)
	camera.make_current()
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color.GREEN
	box.material_override = material
	viewport.add_child(box)
	for frame in 3:
		await RenderingServer.frame_post_draw
		if not _parent_waiting():
			get_tree().quit()
			return
	var log_path := directory.path_join("device.log")
	var actual := vulkan_device(FileAccess.get_file_as_string(log_path)) if FileAccess.file_exists(log_path) else -1
	var correct_adapter := RenderingServer.get_current_rendering_driver_name().to_lower() == "vulkan" \
		and RenderingServer.get_rendering_device() != null and actual >= 0 and (index < 0 or index == actual)
	var image := viewport.get_texture().get_image() if correct_adapter else null
	var pixel := image.get_pixel(32, 32) if image != null and not image.is_empty() else Color.TRANSPARENT
	if pixel.a > 0.9 and pixel.g > pixel.r and pixel.g > pixel.b:
		_publish("ready", "Vulkan #%d · %s" % [actual, RenderingServer.get_video_adapter_name()])
	else:
		_publish("failed", "The requested adapter did not complete a verified Vulkan draw.")
	get_tree().quit()


func _process(_delta: float) -> void:
	if not _parent_waiting():
		get_tree().quit()


func _parent_waiting() -> bool:
	return FileAccess.file_exists(directory.path_join("request.cfg")) \
		and Time.get_unix_time_from_system() <= float(request.get_value("trial", "until_unix", 0.0))


func _publish(state: String, device: String) -> void:
	if not _parent_waiting():
		return
	var status := ConfigFile.new()
	status.set_value("trial", "state", state)
	status.set_value("trial", "device", device)
	var temporary := directory.path_join("response.tmp")
	if status.save(temporary) == OK:
		DirAccess.rename_absolute(temporary, directory.path_join("response.cfg"))
