extends Window

const Exchange = preload("res://tools/exchange_file.gd")
const Engineering = preload("res://tools/engineering_client.gd")
const TOOLS := ["Console Studio", "Component Workbench", "Producer", "Engineering Inspection", "Blendstra"]
const FILE_FILTERS := [
	["*.json ; HUD layout export"],
	["*.json ; Assembly or component export"],
	["*.json ; Producer project", "*.csv ; Foley cues", "*.wav,*.mp3,*.ogg ; Rendered audio", "*.mp4,*.webm ; Rendered film"],
	["*.json ; Assembly or solver receipt"],
	["*.glb ; Blender or Blendstra export"],
]
const ENGINEERING_TOOL := "Engineering Inspection"
const COLORS := [Color("#94ebd1"), Color("#ffbf80"), Color("#92baff"), Color("#e6a5b3")]

class LoadPlot extends Control:
	var trace: Array = []

	func _draw() -> void:
		if trace.size() < 2:
			return
		var bounds := Rect2(Vector2(48, 8), size - Vector2(60, 28))
		if bounds.size.x <= 0 or bounds.size.y <= 0:
			return
		var elapsed := float(trace.back().time_s) - float(trace.front().time_s)
		if elapsed <= 0.0:
			return
		var peak := 1.0
		for row: Dictionary in trace:
			for force: Variant in row.tension_n:
				peak = maxf(peak, float(force))
		draw_rect(bounds, Color("#152a33"))
		draw_rect(bounds, Color("#4f747a"), false)
		var series := trace[0].tension_n.size() as int
		for index in series:
			var points := PackedVector2Array()
			for row: Dictionary in trace:
				var fraction := Vector2((float(row.time_s) - float(trace.front().time_s)) / elapsed, 1.0 - float(row.tension_n[index]) / peak)
				points.append(bounds.position + fraction * bounds.size)
			draw_polyline(points, COLORS[index % COLORS.size()], 1.5, true)
		var font := get_theme_default_font()
		draw_string(font, bounds.position - Vector2(44, -5), "%.1f N" % peak, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
		draw_string(font, bounds.end - Vector2(46, -14), "%.3f s" % elapsed, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)

var _snapshot: Callable
var _add_radio: Callable
var _entries := {}
var _assembly := {}
var _selected := 0
var _import_tool := ""
var _picker: OptionButton
var _saving := {}
var _open: FileDialog
var _save: FileDialog
var _preview: RichTextLabel
var _notice: Label
var _copy: Button
var _radio: Button
var _bench: HBoxContainer
var _run: Button
var _port: SpinBox
var _plot: LoadPlot
var _client: Engineering
var _running := false


func setup(snapshot: Callable, add_radio: Callable, frame_style: StyleBoxFlat) -> void:
	_snapshot = snapshot
	_add_radio = add_radio
	name = "VTXDeveloperTools"
	title = "VTX Developer Tools"
	size = Vector2i(690, 530)
	min_size = Vector2i(440, 380)
	visible = false
	transient = true
	exclusive = true
	close_requested.connect(hide)
	window_input.connect(func(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			hide()
	)

	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", frame_style)
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(frame)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	frame.add_child(body)
	_picker = OptionButton.new()
	_picker.name = "VTXToolPicker"
	for tool: String in TOOLS:
		_picker.add_item(tool)
	_picker.item_selected.connect(_select)
	body.add_child(_picker)

	var files := HBoxContainer.new()
	body.add_child(files)
	_button(files, "Import file", _choose_import)
	_copy = _button(files, "Save copy", _choose_copy)
	_radio = _button(files, "Add to cockpit radio", _send_to_radio)
	_bench = HBoxContainer.new()
	body.add_child(_bench)
	_button(_bench, "Flight snapshot", _read_snapshot)
	_port = SpinBox.new()
	_port.min_value = 1024
	_port.max_value = 65535
	_port.value = 8931
	_port.tooltip_text = "Port printed by the separate VTX Engineering Inspection service"
	_bench.add_child(_port)
	_run = _button(_bench, "Run assembly", _run_assembly)
	_notice = Label.new()
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_notice)
	_preview = RichTextLabel.new()
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview.selection_enabled = true
	_preview.scroll_active = true
	_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_preview)

	_plot = LoadPlot.new()
	_plot.custom_minimum_size.y = 105
	body.add_child(_plot)
	_button(body, "Close", hide)

	_open = FileDialog.new()
	_open.access = FileDialog.ACCESS_FILESYSTEM
	_open.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_open.use_native_dialog = true
	_open.file_selected.connect(_import)
	add_child(_open)
	_save = FileDialog.new()
	_save.access = FileDialog.ACCESS_FILESYSTEM
	_save.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_save.use_native_dialog = true
	_save.file_selected.connect(_export)
	add_child(_save)
	_client = Engineering.new()
	_client.completed.connect(_bench_finished)
	add_child(_client)
	_show_entry()


func _button(parent: Control, caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _select(index: int) -> void:
	_picker.select(index)
	_selected = index
	_notice.text = ""
	_show_entry()


func _choose_import() -> void:
	_import_tool = TOOLS[_selected]
	_open.filters = PackedStringArray(FILE_FILTERS[_selected])
	_open.popup_centered(Vector2i(630, 410))


func _import(path: String) -> void:
	var entry := Exchange.open(path, _import_tool)
	if entry.has("error"):
		_notice.text = entry.error
		return
	_entries[_import_tool] = entry
	if entry.kind == "bench assembly":
		_assembly = entry
		_entries[ENGINEERING_TOOL] = entry
	_notice.text = "Imported " + entry.name
	_show_entry()


func _choose_copy() -> void:
	_saving = _entries.get(TOOLS[_selected], {})
	if not _saving.is_empty():
		_save.current_file = _saving.name
		_save.filters = PackedStringArray(["*." + _save.current_file.get_extension()])
		_save.popup_centered(Vector2i(630, 410))


func _export(path: String) -> void:
	var error := Exchange.save_copy(path, _saving.data)
	_notice.text = "Saved an identical copy." if error == OK else "Copy failed. " + error_string(error)


func _send_to_radio() -> void:
	var entry: Dictionary = _entries.get("Producer", {})
	if entry.get("kind") == "audio":
		_notice.text = _add_radio.call(entry)


func _read_snapshot() -> void:
	var value: Dictionary = _snapshot.call()
	if value.is_empty():
		_notice.text = "No flight snapshot is available yet."
		return
	var bytes := JSON.stringify(value, "  ").to_utf8_buffer()
	_entries[ENGINEERING_TOOL] = Exchange.record("road-flight-snapshot.json", "flight snapshot", bytes, value)
	_notice.text = "Captured the current read-only Road view."
	_show_entry()


func _run_assembly() -> void:
	if _running or _assembly.is_empty():
		return
	_running = true
	_notice.text = "Submitting %s to the isolated bench." % _assembly.name
	_show_entry()
	_client.run(int(_port.value), _assembly)


func _bench_finished(receipt: Dictionary, message: String) -> void:
	_running = false
	if not receipt.is_empty():
		_entries[ENGINEERING_TOOL] = receipt
	if TOOLS[_selected] == ENGINEERING_TOOL:
		_notice.text = message
	_show_entry()


func _show_entry() -> void:
	var selection: String = TOOLS[_selected]
	var entry: Dictionary = _entries.get(selection, {})
	_copy.disabled = entry.is_empty()
	_radio.visible = entry.get("kind") == "audio"
	_bench.visible = selection == ENGINEERING_TOOL
	_run.disabled = _assembly.is_empty() or _running
	_plot.hide()
	_preview.clear()
	if entry.is_empty():
		_preview.add_text("Import an exported file." if selection != ENGINEERING_TOOL else
			"Inspect a Road flight snapshot, open an existing receipt, or send an assembly to the separate Engineering Inspection service.")
		return
	_preview.add_text("%s · %s\nSHA-256  %s\n\n" % [entry.name, entry.kind, entry.sha256])
	if entry.kind == "bench receipt":
		_show_receipt(entry.details)
	elif entry.details is Dictionary:
		_preview.add_text(JSON.stringify(entry.details, "  ").left(4000))
	elif entry.details is String:
		_preview.add_text(entry.details)


func _show_receipt(details: Dictionary) -> void:
	_preview.add_text("MuJoCo %s · %s steps\n" % [str(details.get("mujoco_version")), str(int(details.get("completed_steps", 0)))])
	_preview.add_text("Assembly SHA-256  %s\n" % str(details.get("assembly_json_sha256")))
	var components: Array = details.components
	for index in components.size():
		var link: Variant = components[index]
		if not link is Dictionary:
			return
		_preview.push_color(COLORS[index % COLORS.size()])
		_preview.add_text("%s · %s N peak\n" % [str(link.get("name")), str(link.get("peak_tension_n"))])
		_preview.pop()
	var trace: Array = details.load_trace
	if _valid_trace(trace, components.size()):
		_plot.trace = trace
		_plot.show()
		_plot.queue_redraw()


func _valid_trace(trace: Array, series: int) -> bool:
	if trace.size() < 2 or trace.size() > 10000 or series < 1 or series > 8:
		return false
	var last := -INF
	for row: Variant in trace:
		if not row is Dictionary or not row.get("tension_n") is Array or row.tension_n.size() != series:
			return false
		var seconds: Variant = row.get("time_s")
		if not _finite(seconds) or seconds <= last:
			return false
		last = float(seconds)
		for force: Variant in row.tension_n:
			if not _finite(force) or force < 0:
				return false
	return true


func _finite(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))
