extends PanelContainer
## The online studio has no access to the local message bridge or flight endpoint.
signal received(kind: String, content: String)
const IDS := ["console", "workbench", "producer", "inspection", "sound", "blendstra"]
var selected := 0
var inbox := ""
var host_pid := -1
var status := Label.new()
var previous := ""
var next_poll := 0
var loaded_tabs := {}
var failed_tabs := {}


func select_tab(index: int) -> void:
	selected = index
	var key: String = IDS[index]
	if host_pid > 0 and failed_tabs.has(key):
		failed_tabs.erase(key)
		_save("retry", key)
		previous = ""

func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(status)
	visibility_changed.connect(_sync)
	get_window().size_changed.connect(_sync)
	set_process(false)

func _save(key: String, value: String) -> bool:
	var path := inbox.path_join(key)
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(value)
	file.close()
	return DirAccess.rename_absolute(path + ".tmp", path) == OK

func _start() -> bool:
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		status.text = "The embedded workspaces require the Windows desktop build."
		return false
	var root := OS.get_executable_path().get_base_dir()
	if OS.has_feature("editor") and OS.get_environment("VTX_STUDIO_QA_ROOT") != "":
		root = OS.get_environment("VTX_STUDIO_QA_ROOT")
	var host := root.path_join("devtools/WorkspaceHost.exe")
	if not FileAccess.file_exists(host):
		status.text = "The workspace package is missing. Install the full Windows candidate."
		return false
	inbox = OS.get_user_data_dir().path_join("workspaces").path_join(Crypto.new().generate_random_bytes(16).hex_encode())
	if DirAccess.make_dir_recursive_absolute(inbox) != OK or not _save("view","hide\n"):
		status.text = "Cannot create the local workspace session."
		return false
	var handle := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, get_window().get_window_id())
	host_pid = OS.create_process(host, PackedStringArray([str(handle), str(OS.get_process_id()), inbox]))
	if host_pid <= 0:
		status.text = "The Windows workspace host could not start."
		return false
	loaded_tabs.clear()
	failed_tabs.clear()
	set_process(true)
	return true

func _sync() -> void:
	if not is_inside_tree():
		return
	var state := "hide\n"
	if is_visible_in_tree() and size.x > 1 and size.y > 1:
		if host_pid <= 0 and not _start():
			return
		# Includes the canvas stretch, viewport offset and any letterboxing.
		var rect := get_viewport().get_final_transform() * get_global_transform_with_canvas() * Rect2(Vector2.ZERO, size)
		state = "%s %d %d %d %d\n" % [IDS[selected], roundi(rect.position.x), roundi(rect.position.y), roundi(rect.size.x), roundi(rect.size.y)]
	if state != previous and host_pid > 0 and _save("view", state):
		previous = state
		_refresh_status()


func _refresh_status() -> void:
	var key: String = IDS[selected]
	status.text = failed_tabs.get(key, "" if loaded_tabs.has(key) else "Opening " + key.capitalize() + "…")

func _process(_delta: float) -> void:
	if Time.get_ticks_msec() < next_poll:
		return
	next_poll = Time.get_ticks_msec() + (70 if is_visible_in_tree() else 400)
	if not OS.is_process_running(host_pid):
		host_pid = -1
		previous = ""
		status.text = "Workspace closed. Check Microsoft Edge WebView2 Runtime and reselect the tool."
		set_process(false)
		return
	_sync()
	for tab: String in IDS:
		var marker := inbox.path_join("status-" + tab)
		if not FileAccess.file_exists(marker):
			continue
		var message := FileAccess.get_file_as_string(marker)
		if DirAccess.remove_absolute(marker) != OK:
			continue
		if message == "ready":
			loaded_tabs[tab] = true
			failed_tabs.erase(tab)
		else:
			loaded_tabs.erase(tab)
			failed_tabs[tab] = message
		_refresh_status()
	for key in ["catalog", "layout", "assembly", "switch", "snapshot", "audio"]:
		var path := inbox.path_join(key)
		if not FileAccess.file_exists(path):
			continue
		var content := FileAccess.get_file_as_string(path)
		if DirAccess.remove_absolute(path) != OK:
			continue
		if is_visible_in_tree() or key in ["audio", "assembly"]:
			received.emit(key, content)

func audio_result(app: String, id: String, ok: bool) -> void:
	if host_pid > 0:
		_save("audio-result", app + "\n" + JSON.stringify({"audioId":id, "ok":ok}))


func send_catalog(catalog: Dictionary, design: Dictionary) -> void:
	if host_pid > 0:
		_save("interface", JSON.stringify({"catalog": catalog, "design": design}))


func reply(value: Dictionary) -> void:
	if host_pid > 0:
		_save("result", JSON.stringify(value))

func _exit_tree() -> void:
	if host_pid > 0:
		_save("quit", "quit")
