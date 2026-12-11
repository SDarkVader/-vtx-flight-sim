extends VBoxContainer
## Review the same local offline run evidence served to Road's experiments page.

const ROOT := "/api/experiments"
const PREFERENCES := "user://road_experiments.cfg"
const AIRCRAFT := ["Phantom A10-B", "Phantom A10-A with P6", "Phantom A10-A without P6", "R6 Argon"]
const CATALOGUES := ["phantom-a10b", "phantom-fx", "phantom-fx", ""]

var _fetch: Callable
var _aircraft := OptionButton.new()
var _parameters := OptionButton.new()
var _parameter_info := Label.new()
var _runs := OptionButton.new()
var _status := Label.new()
var _evidence := HFlowContainer.new()
var _mass := Label.new()
var _comparison := Label.new()
var _export_status := Label.new()
var _save := FileDialog.new()
var _poll := Timer.new()
var _selected := ""
var _run_status := ""
var _index_version := 0
var _detail_version := 0
var _catalogue_version := 0
var _download_route := ""


func setup(fetch: Callable) -> void:
	_fetch = fetch
	var preferences := ConfigFile.new()
	if preferences.load(PREFERENCES) == OK:
		var previous: Variant = preferences.get_value("runs", "selected", "")
		if _valid_id(previous):
			_selected = previous
	name = "RoadExperiments"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 5)
	_heading("Runs and evidence")
	_button(self, "Refresh", refresh)
	_picker(_runs, _select_run)
	_text(_status)
	add_child(_evidence)
	_text(_mass)
	_text(_export_status)
	_heading("Compare completed runs")
	_text(_comparison)
	_heading("Aircraft parameters")
	_picker(_aircraft, _load_catalogue)
	for caption: String in AIRCRAFT:
		_aircraft.add_item(caption)
	_picker(_parameters, _select_parameter)
	_text(_parameter_info)
	_save.access = FileDialog.ACCESS_FILESYSTEM
	_save.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_save.use_native_dialog = true
	_save.file_selected.connect(_save_evidence)
	add_child(_save)
	_poll.one_shot = true
	_poll.wait_time = 0.7
	_poll.timeout.connect(_refresh_selected)
	add_child(_poll)
	visibility_changed.connect(_visibility_changed)
	_visibility_changed.call_deferred()


func _visibility_changed() -> void:
	if is_visible_in_tree():
		refresh()
	else:
		_poll.stop()
		_index_version += 1
		_detail_version += 1
		_catalogue_version += 1


func refresh() -> void:
	if not _fetch.is_valid() or not is_inside_tree():
		return
	_load_catalogue(_aircraft.selected)
	_load_index()


func _heading(caption: String) -> void:
	var label := Label.new()
	label.text = caption
	label.add_theme_color_override("font_color", Color("#d4f66a"))
	_text(label)


func _text(label: Label) -> void:
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 12)
	add_child(label)


func _picker(picker: OptionButton, action: Callable) -> void:
	picker.fit_to_longest_item = false
	picker.clip_text = true
	picker.focus_mode = Control.FOCUS_NONE
	picker.item_selected.connect(action)
	add_child(picker)


func _button(parent: Control, caption: String, action: Callable) -> void:
	var button := Button.new()
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 12)
	button.pressed.connect(action)
	parent.add_child(button)


func _load_catalogue(index: int) -> void:
	_catalogue_version += 1
	var version := _catalogue_version
	_parameters.clear()
	_parameters.hide()
	_parameter_info.text = ""
	if index < 0 or index >= CATALOGUES.size() or CATALOGUES[index] == "":
		return
	_parameter_info.text = "Loading parameters…"
	var result := await _json("/api/experiment-parameters/" + CATALOGUES[index])
	if version != _catalogue_version:
		return
	if not result.has("data") or not result.data.get("parameters") is Array:
		_parameter_info.text = result.get("error", "The parameter catalogue is unavailable.")
		return
	for item: Variant in result.data.parameters:
		if item is Dictionary and item.get("name") is String:
			_parameters.add_item(item.name)
			_parameters.set_item_metadata(_parameters.item_count - 1, item)
	_parameters.visible = _parameters.item_count > 0
	_select_parameter(_parameters.selected)


func _select_parameter(index: int) -> void:
	if index < 0 or index >= _parameters.item_count:
		_parameter_info.text = "No parameters recorded."
		return
	var row: Dictionary = _parameters.get_item_metadata(index)
	var bounds := "%s to %s" % [_value(row.get("minimum")), _value(row.get("maximum"))]
	if row.get("length"):
		bounds += " (%s values)" % row.length
	_parameter_info.text = "%s\nValue  %s %s\nAllowed input  %s\n%s\n%s" % [
		row.name, JSON.stringify(row.get("value")), row.get("unit", ""), bounds, row.get("label", ""), row.get("source", "")]


func _load_index() -> void:
	_index_version += 1
	var version := _index_version
	_status.text = "Loading recorded experiments…"
	var result := await _json(ROOT)
	if version != _index_version:
		return
	_runs.clear()
	if not result.has("data") or not result.data.get("experiments") is Array:
		_clear_detail()
		_runs.hide()
		_status.text = result.get("error", "The run index is unavailable.")
		_comparison.text = ""
		return
	var completed: Array[Dictionary] = []
	var selection := 0
	for item: Variant in result.data.experiments:
		if not item is Dictionary or not _valid_id(item.get("id")):
			continue
		var index := _runs.item_count
		_runs.add_item("%s · %s · %s" % [item.id.left(8), item.get("airframe_variant", "unknown"), item.get("status", "unknown")])
		_runs.set_item_metadata(index, item)
		if item.id == _selected:
			selection = index
		if completed.size() < 20 and item.get("status") == "completed":
			completed.append(item)
	_runs.visible = _runs.item_count > 0
	if _runs.visible:
		_runs.select(selection)
		_select_run(selection)
	else:
		_clear_detail()
		_status.text = "No offline experiment runs recorded."
	_compare(completed, version)


func _clear_detail() -> void:
	_detail_version += 1
	_poll.stop()
	_selected = ""
	_mass.text = ""
	_clear_links()


func _clear_links() -> void:
	for button in _evidence.get_children():
		_evidence.remove_child(button)
		button.queue_free()


func _select_run(index: int) -> void:
	_poll.stop()
	var item: Dictionary = _runs.get_item_metadata(index)
	if _selected != item.id:
		var preferences := ConfigFile.new()
		preferences.set_value("runs", "selected", item.id)
		preferences.save(PREFERENCES)
	_selected = item.id
	_run_status = str(item.get("status", ""))
	_mass.text = ""
	_clear_links()
	_status.text = "Loading run %s…" % _selected.left(8)
	_refresh_selected()


func _refresh_selected() -> void:
	if not _valid_id(_selected):
		return
	_detail_version += 1
	var version := _detail_version
	var route := ROOT + "/" + _selected
	var result := await _json(route)
	if version != _detail_version:
		return
	if not result.has("data") or result.data.get("id") != _selected:
		_status.text = result.get("error", "The selected run is unavailable.")
		return
	var state: Dictionary = result.data
	var status := str(state.get("status", "unknown"))
	if _run_status in ["queued", "running"] and status not in ["queued", "running"]:
		_run_status = status
		_load_index()
		return
	_run_status = status
	var details := PackedStringArray([_selected.left(8), status])
	if state.get("progress_s") is float or state.get("progress_s") is int:
		details.append("%.2f simulated seconds" % float(state.progress_s))
	for field: String in ["outcome", "error", "abort_reason"]:
		if state.get(field):
			details.append(str(state[field]))
	_status.text = " · ".join(details)
	_clear_links()
	if status in ["queued", "running"]:
		_poll.start()
		return
	var files := PackedStringArray(["request.json"])
	var has_run: bool = state.get("run_id") is String and not state.run_id.is_empty()
	var phantom := has_run and str(state.get("airframe_variant", "")).begins_with("phantom")
	if has_run:
		_button(_evidence, "Save evidence ZIP", _choose_file.bind(route + "/export", "vtx-experiment-%s.zip" % _selected))
		files.append_array(["summary.json", "events.jsonl"])
	if phantom:
		files.append_array(["phantom_parameters.json", "phantom_ledger.json"])
	if state.get("outcome") == "collision":
		files.append("crash_ring.npz")
	for filename: String in files:
		_button(_evidence, filename, _choose_file.bind(route + "/files/" + filename, filename))
	_mass.text = "Start mass properties unavailable for this run."
	if phantom:
		var ledger := await _json(route + "/files/phantom_ledger.json")
		if version != _detail_version:
			return
		var mass: Variant = ledger.get("data", {}).get("actual_start_mass_properties")
		_mass.text = "Start mass properties\n" + (JSON.stringify(mass, "  ") if mass != null else "Unavailable for this run.")


func _compare(completed: Array[Dictionary], version: int) -> void:
	_comparison.text = "No completed runs." if completed.is_empty() else "Loading comparisons…"
	var rows := PackedStringArray()
	for item: Dictionary in completed:
		var route: String = ROOT + "/" + item.id + "/files/"
		var summary := await _json(route + "summary.json")
		if version != _index_version:
			return
		var line := "%s · %s\n" % [item.id.left(8), item.get("airframe_variant", "unknown")]
		if summary.has("data"):
			var data: Dictionary = summary.data
			line += "%s · %s s · max origin altitude %s m" % [_value(data.get("outcome")),
				_value(data.get("simulated_seconds")), _value(data.get("max_airframe_origin_altitude_m"))]
			if str(item.get("airframe_variant", "")).begins_with("phantom"):
				var params := await _json(route + "phantom_parameters.json")
				if version != _index_version:
					return
				line += "\nConfiguration " + str(params.get("data", {}).get("config_sha256", "unavailable")).left(12)
		else:
			line += "Evidence unavailable"
		rows.append(line)
		_comparison.text = "\n\n".join(rows)


func _choose_file(route: String, filename: String) -> void:
	_download_route = route
	_save.current_file = filename
	_save.popup_centered_clamped(Vector2i(660, 420), 0.9)


func _save_evidence(path: String) -> void:
	var route := _download_route
	if route.is_empty():
		return
	# Keep an existing export intact until the server has returned the complete file.
	var part := path.get_base_dir().path_join(".vtx-%s.part" % ResourceUID.create_id())
	var client := _client()
	client.download_file = part
	_export_status.text = "Saving %s…" % path.get_file()
	var error: Error = _fetch.call(client, route)
	var message := "Could not reach the local simulator."
	if error == OK:
		var response: Array = await client.request_completed
		if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200:
			error = DirAccess.rename_absolute(part, path)
			message = "Saved %s" % path if error == OK else "Could not save %s (%s)." % [path.get_file(), error_string(error)]
		else:
			message = "Evidence unavailable (HTTP %d)." % response[1] if response[1] else "Evidence download failed."
	client.queue_free()
	if FileAccess.file_exists(part):
		DirAccess.remove_absolute(part)
	_export_status.text = message


func _client() -> HTTPRequest:
	var client := HTTPRequest.new()
	client.timeout = 60.0
	client.use_threads = true
	client.max_redirects = 0
	add_child(client)
	return client


func _json(route: String) -> Dictionary:
	var client := _client()
	client.body_size_limit = 8 * 1024 * 1024
	var error: Error = _fetch.call(client, route)
	if error != OK:
		client.queue_free()
		return {"error": "Experiments are available when the local simulator connects."}
	var response: Array = await client.request_completed
	client.queue_free()
	var bytes: PackedByteArray = response[3]
	var parser := JSON.new()
	var parsed: bool = parser.parse(bytes.get_string_from_utf8()) == OK and parser.data is Dictionary
	if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200 and parsed:
		return {"data": parser.data}
	if parsed and parser.data.get("detail") is String:
		return {"error": parser.data.detail}
	return {"error": "Experiment request failed (HTTP %s)." % response[1]}


static func _valid_id(value: Variant) -> bool:
	return value is String and value.length() == 32 and value == value.to_lower() \
		and value.is_valid_hex_number(false) and value[0] not in ["+", "-"]


static func _value(value: Variant) -> String:
	return str(value) if value != null else "—"
