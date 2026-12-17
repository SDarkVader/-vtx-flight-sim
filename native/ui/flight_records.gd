extends PanelContainer

signal replay_started
signal replay_ended

const NONE := &""
const INDEX := &"index"
const REPLAY := &"replay"
const MAX_RESPONSE_BYTES := 48 * 1024 * 1024

class DecodedReply extends RefCounted:
	var document: Variant

	func decode(bytes: PackedByteArray) -> void:
		var parser := JSON.new()
		if parser.parse(bytes.get_string_from_utf8()) == OK:
			document = parser.data


var context: Dictionary = {}
var recording: Dictionary = {}
var frames: Array = []
var frame_index := 0
var clock := 0.0
var playing := false
var _mode: StringName = NONE
var _fetch: Callable
var _can_replay: Callable
var _restore: Callable
var _can_restore: Callable
var _request: HTTPRequest
var _heading: Label
var _status: Label
var _list: ItemList
var _open: Button
var _refresh: Button
var _timeline: VBoxContainer
var _play: Button
var _time: Label
var _channels: RichTextLabel
var _slider: HSlider
var _selected_record: Dictionary = {}
var _requested_record: Dictionary = {}
var _decoders: Array[Dictionary] = []
var _request_generation := 0
var _audit_notice := ""


func setup(fetch: Callable, can_replay: Callable, restore: Callable, can_restore: Callable, style: StyleBoxFlat) -> void:
	_fetch = fetch
	_can_replay = can_replay
	_restore = restore
	_can_restore = can_restore
	name = "FlightRecords"
	set_process(false)
	hide()
	add_theme_stylebox_override("panel", style)

	var contents := VBoxContainer.new()
	contents.add_theme_constant_override("separation", 7)
	add_child(contents)
	var heading_row := HBoxContainer.new()
	contents.add_child(heading_row)
	_heading = Label.new()
	_heading.text = "Flight records"
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_heading.add_theme_font_size_override("font_size", 18)
	heading_row.add_child(_heading)
	_refresh = _button(heading_row, "Refresh", load_index)
	_button(heading_row, "Close", close)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	contents.add_child(_status)
	_list = ItemList.new()
	_list.name = "RecordedFlights"
	_list.focus_mode = Control.FOCUS_NONE
	_list.custom_minimum_size = Vector2(335, 185)
	_list.item_selected.connect(_record_selected)
	_list.item_activated.connect(func(_index: int) -> void: open_record())
	contents.add_child(_list)
	_open = _button(contents, "Open replay", open_record)
	_open.disabled = true

	_timeline = VBoxContainer.new()
	_timeline.hide()
	contents.add_child(_timeline)
	_time = Label.new()
	_timeline.add_child(_time)
	_channels = RichTextLabel.new()
	_channels.custom_minimum_size = Vector2(330, 188)
	_channels.hide()
	_timeline.add_child(_channels)
	_slider = HSlider.new()
	_slider.focus_mode = Control.FOCUS_NONE
	_slider.step = 1
	_slider.value_changed.connect(_seek)
	_timeline.add_child(_slider)
	var actions := HBoxContainer.new()
	_timeline.add_child(actions)
	_play = _button(actions, "Play", _toggle_play)
	_button(actions, "Return to live", close)

	_request = HTTPRequest.new()
	_request.use_threads = true
	_request.timeout = 60.0
	_request.max_redirects = 0
	_request.body_size_limit = MAX_RESPONSE_BYTES
	_request.request_completed.connect(_received)
	add_child(_request)


func _button(parent: Control, caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func load_index() -> void:
	if _mode != NONE:
		return
	_request_generation += 1
	_mode = INDEX
	_status.text = "Loading flight records…"
	_open.disabled = true
	_refresh.disabled = true
	var error: Error = _fetch.call(_request, "/api/native/flight-records")
	if error != OK:
		_failed("Flight records are available after the local simulator connects.")


func _record_selected(index: int) -> void:
	_selected_record = _list.get_item_metadata(index)
	_refresh_action()
	var parent: Variant = _selected_record.get("continuation")
	if parent is Dictionary:
		_status.text = "Continued from %s at %s s" % [str(parent.get("parent_run_id", "unknown")), str(parent.get("checkpoint_time_s", "unknown"))]
	else:
		_status.text = str(_selected_record.get("outcome", "Outcome unavailable"))


func open_record() -> void:
	if _mode != NONE:
		return
	if _selected_record.get("saved", false):
		var checkpoint := _selected_record.duplicate(true)
		if _can_restore.call(checkpoint) and _restore.call(checkpoint):
			close()
		else:
			_status.text = "Select the checkpoint's original aircraft and world while the simulator is idle."
		return
	if not _selected_record.get("replay_available", false):
		return
	if not bool(_can_replay.call()):
		_status.text = "End the active flight before opening recorded states."
		return
	_request_generation += 1
	_mode = REPLAY
	_requested_record = _selected_record.duplicate(true)
	_open.disabled = true
	_refresh.disabled = true
	_status.text = "Loading the retained physical states…"
	var path := "/api/native/flight-records/%s/%s/replay" % [
		str(_requested_record.source).uri_encode(), str(_requested_record.run_id).uri_encode()
	]
	var error: Error = _fetch.call(_request, path)
	if error != OK:
		_failed("The local simulator could not open this recording.")


func _received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if _mode == NONE:
		return
	var decoded := DecodedReply.new()
	var task := WorkerThreadPool.add_task(decoded.decode.bind(body), false, "Decode recorded flight")
	_decoders.append({"task": task, "reply": decoded, "mode": _mode, "requested": _requested_record,
		"generation": _request_generation, "result": result, "code": code})
	set_process(true)


func _process(_delta: float) -> void:
	for index in range(_decoders.size() - 1, -1, -1):
		var pending := _decoders[index]
		if not WorkerThreadPool.is_task_completed(pending.task):
			continue
		WorkerThreadPool.wait_for_task_completion(pending.task)
		_decoders.remove_at(index)
		if pending.generation == _request_generation:
			_complete_response(pending)
	set_process(not _decoders.is_empty())


func _exit_tree() -> void:
	for pending: Dictionary in _decoders:
		WorkerThreadPool.wait_for_task_completion(pending.task)
	_decoders.clear()


func _complete_response(pending: Dictionary) -> void:
	var mode: StringName = pending.mode
	var document: Variant = pending.reply.document
	_mode = NONE
	_requested_record = {}
	if pending.result != HTTPRequest.RESULT_SUCCESS or pending.code != 200 or not document is Dictionary:
		var detail := str(document.get("detail", "")) if document is Dictionary else ""
		_failed(detail if not detail.is_empty() else "Could not read the selected flight evidence.")
		return
	if mode == INDEX:
		_show_index(document)
	else:
		_show_record(document, pending.requested)


func _show_index(document: Dictionary) -> void:
	_list.clear()
	_selected_record = {}
	_refresh.disabled = false
	for group: String in ["saved", "records", "historical_summaries"]:
		var rows: Variant = document.get(group, [])
		if not rows is Array:
			continue
		for item: Variant in rows:
			if not item is Dictionary or not item.get("run_id") is String:
				continue
			if group == "saved":
				item = item.duplicate()
				item.saved = true
				item.source_label = "Saved checkpoint"
				item.outcome = "Restore this flight paused" if item.get("available") else "Checkpoint unavailable; evidence retained"
			var source := str(item.get("source_label", "Historical summary"))
			var place: Variant = item.get("environment")
			var caption := "%s   ·   %s" % [item.run_id, source if group == "saved" or not place is String or place.is_empty() else place]
			if item.get("engineering_only", false):
				caption = "Engineering only   ·   " + caption
			var index := _list.add_item(caption)
			_list.set_item_metadata(index, item)
			_list.set_item_tooltip(index, "%s\n%s" % [source, str(item.get("outcome", item.get("recorded_outcome", "")))])
	_status.text = "No flight evidence found." if _list.item_count == 0 else "Select a flight to inspect its recorded states."


func _show_record(document: Dictionary, requested: Dictionary) -> void:
	if not bool(_can_replay.call()):
		_failed("The live flight view must be current and idle before replay can open.")
		return
	if not requested.get("run_id") is String or document.get("run_id") != requested.run_id \
			or document.get("source") != requested.get("source"):
		_failed("The returned evidence does not identify the requested recording.")
		return
	var samples: Variant = document.get("frames")
	if document.get("mode") != "POST_FLIGHT_AUDIT_ONLY" or not samples is Array or samples.is_empty() or samples.size() > 1200:
		_failed("This flight has no usable recorded physical states.")
		return
	var previous := -INF
	for sample: Variant in samples:
		var time: Variant = sample.get("t_s") if sample is Dictionary else null
		if not _finite(time) or float(time) < previous:
			_failed("The recording is missing ordered physical timestamps.")
			return
		previous = float(time)
	frames = samples
	var recorded_context: Variant = document.get("recorded_context")
	context = recorded_context if recorded_context is Dictionary else {}
	recording = requested
	_heading.text = str(recording.run_id)
	_slider.max_value = frames.size() - 1
	_slider.set_value_no_signal(0)
	_list.hide()
	_open.hide()
	_refresh.hide()
	_timeline.show()
	_play.disabled = frames.size() <= 1
	_audit_notice = "%d of %d recorded states" % [frames.size(), int(document.get("total_frames", frames.size()))] 		if document.get("downsampled", false) else "Recorded state · read only"
	_status.text = _audit_notice
	_seek(0)
	reset_size()
	replay_started.emit()


func _failed(message: String) -> void:
	_mode = NONE
	_requested_record = {}
	_status.text = message
	_refresh.disabled = false
	_refresh_action()


func refresh_actions() -> void:
	if visible and not active():
		_refresh_action()


func _refresh_action() -> void:
	var saved := bool(_selected_record.get("saved", false))
	_open.text = "Restore paused flight" if saved else "Open replay"
	var enabled := bool(_can_restore.call(_selected_record)) if saved else bool(_selected_record.get("replay_available", false))
	_open.disabled = _mode != NONE or not enabled


func active() -> bool:
	return not frames.is_empty()


func frame() -> Dictionary:
	return frames[frame_index] if active() else {}


func advance(delta: float) -> void:
	if not playing:
		return
	clock += maxf(0.0, delta)
	var next := frame_index
	while next + 1 < frames.size() and float(frames[next + 1].t_s) <= clock:
		next += 1
	if next != frame_index:
		_show_frame(next)
	if next == frames.size() - 1:
		_set_playing(false)


func compatibility_notice(message: String) -> void:
	if context.get("telemetry_only") == true:
		_status.text = "%s · recorded instruments only" % str(context.family)
		return
	var notice := _audit_notice if message.is_empty() else message
	if _status.text != notice:
		_status.text = notice


func _seek(index: float) -> void:
	if not active():
		return
	_set_playing(false)
	_show_frame(clampi(int(index), 0, frames.size() - 1))
	clock = float(frame().t_s)


func _show_frame(index: int) -> void:
	frame_index = index
	_slider.set_value_no_signal(index)
	_time.text = "%.2f s   ·   %d / %d" % [float(frame().t_s), index + 1, frames.size()]
	_channels.visible = context.get("telemetry_only") == true
	if _channels.visible:
		var lines := PackedStringArray()
		for group in ["instruments", "controls"]:
			lines.append(group.to_upper())
			var values: Dictionary = frame().get(group, {})
			for key in values:
				var value: Variant = values[key]
				lines.append("%s    %s" % [str(key).replace("_", " "), "%.4f" % value if _finite(value) else str(value)])
		_channels.text = "\n".join(lines)


func _toggle_play() -> void:
	if not active():
		return
	if not playing and frame_index == frames.size() - 1:
		_seek(0)
	_set_playing(not playing)


func _set_playing(value: bool) -> void:
	playing = value
	_play.text = "Pause replay" if value else "Play"


func close() -> void:
	var was_active := active()
	_request_generation += 1
	_mode = NONE
	_requested_record = {}
	_request.cancel_request()
	_set_playing(false)
	frames = []
	context = {}
	recording = {}
	_heading.text = "Flight records"
	_list.show()
	_open.show()
	_refresh.show()
	_refresh.disabled = false
	_timeline.hide()
	hide()
	if was_active:
		replay_ended.emit()


static func _finite(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))
