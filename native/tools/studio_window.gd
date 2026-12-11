extends PanelContainer

const Exchange = preload("res://tools/exchange_file.gd")
const Engineering = preload("res://tools/engineering_client.gd")
const StudioProfile = preload("res://tools/studio_profile.gd")
const TOOLS := ["Console Studio", "Component Workbench", "Producer", "Engineering Inspection", "Blendstra"]
const FILE_FILTERS := [
	["*.json ; Console Studio v2 design"],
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
var _profile: StudioProfile
var _workspace_controls: Dictionary
var _developer_mode := false
var _overlay_mounted := false
var _heading: Label
var _settings: HBoxContainer
var _developer_toggle: CheckButton
var _tool_body: VBoxContainer
var _tool_selector: HBoxContainer
var _files: HBoxContainer
var _layout: VBoxContainer
var _profiles: HBoxContainer
var _layout_import := {}
var _layout_from := ""
var _profile_picker: OptionButton
var _layout_name: LineEdit
var _layout_apply: Button
var _layout_arrange: Button
var _layout_set: Button
var _layout_cancel: Button
var _layout_export: Button
var _layout_status: Label
var _file_import: Button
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


func setup(snapshot: Callable, add_radio: Callable, frame_style: StyleBoxFlat,
		profile: StudioProfile = null, workspace_controls: Dictionary = {}) -> void:
	_snapshot = snapshot
	_add_radio = add_radio
	_profile = profile
	if _profile == null:
		_profile = StudioProfile.new()
		_profile.load_profiles()
	_workspace_controls = workspace_controls
	name = "VTXDeveloperTools"
	hide()
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_stylebox_override("panel", frame_style)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	add_child(body)
	var header := HBoxContainer.new()
	body.add_child(header)
	_heading = Label.new()
	_heading.text = "Options"
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_heading)
	_button(header, "Close", close_tool)
	_settings = HBoxContainer.new()
	body.add_child(_settings)
	if (_workspace_controls.get("controls", Callable()) as Callable).is_valid():
		_button(_settings, "Controls", _open_option.bind("controls")).name = "OpenNativeControls"
	if (_workspace_controls.get("graphics", Callable()) as Callable).is_valid():
		_button(_settings, "Advanced graphics", _open_option.bind("graphics")).name = "OpenAdvancedGraphics"
	if (_workspace_controls.get("exit", Callable()) as Callable).is_valid():
		_button(_settings, "Exit VTX", _open_option.bind("exit")).name = "ExitVTX"
	_developer_toggle = CheckButton.new()
	_developer_toggle.text = "Developer mode"
	_developer_toggle.toggled.connect(set_developer_mode)
	_settings.add_child(_developer_toggle)

	_tool_body = VBoxContainer.new()
	_tool_body.add_theme_constant_override("separation", 8)
	_tool_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_tool_body)
	_tool_selector = HBoxContainer.new()
	_tool_body.add_child(_tool_selector)
	var apps := Label.new()
	apps.text = "VTX Sites"
	_tool_selector.add_child(apps)
	_picker = OptionButton.new()
	_picker.name = "VTXToolPicker"
	_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_picker.fit_to_longest_item = false
	for tool: String in TOOLS:
		_picker.add_item(tool)
	_picker.item_selected.connect(_select)
	_tool_selector.add_child(_picker)

	_files = HBoxContainer.new()
	_tool_body.add_child(_files)
	_file_import = _button(_files, "Import file", _choose_import)
	_copy = _button(_files, "Save copy", _choose_copy)
	_radio = _button(_files, "Add to cockpit radio", _send_to_radio)
	_build_layout_controls(_tool_body)
	_bench = HBoxContainer.new()
	_tool_body.add_child(_bench)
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
	_tool_body.add_child(_notice)
	_preview = RichTextLabel.new()
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview.selection_enabled = false
	_preview.scroll_active = true
	_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tool_body.add_child(_preview)

	_plot = LoadPlot.new()
	_plot.custom_minimum_size.y = 105
	_tool_body.add_child(_plot)

	_open = FileDialog.new()
	_open.access = FileDialog.ACCESS_FILESYSTEM
	_open.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_open.use_native_dialog = false
	_open.file_selected.connect(_import)
	add_child(_open)
	_save = FileDialog.new()
	_save.access = FileDialog.ACCESS_FILESYSTEM
	_save.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_save.use_native_dialog = false
	_save.file_selected.connect(_export)
	add_child(_save)
	_client = Engineering.new()
	_client.completed.connect(_bench_finished)
	add_child(_client)
	_port.visible = not _client.has_packaged_bench()
	_profile.changed.connect(_profile_changed)
	_show_entry()


func mount_in_overlay() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_overlay_mounted = true
	get_viewport().size_changed.connect(_fit_overlay)
	_fit_overlay()


func open_tool(application_name: String = "") -> void:
	if _profile.is_arranging():
		return
	var index := TOOLS.find(application_name)
	if index >= 0:
		_select(index)
		set_developer_mode(true)
	show()
	_fit_overlay()


func close_tool() -> void:
	if _profile.is_arranging():
		_cancel_layout()
	_open.hide()
	_save.hide()
	hide()


func set_developer_mode(enabled: bool) -> void:
	if not enabled and _profile.is_arranging():
		_cancel_layout()
	_developer_mode = enabled
	_developer_toggle.set_pressed_no_signal(enabled)
	_show_entry()


func _open_option(option: String) -> void:
	close_tool()
	var callback: Callable = _workspace_controls[option]
	callback.call()


func _profile_changed() -> void:
	var compact := _developer_mode and _profile.is_arranging()
	if _settings.visible == compact:
		_show_entry()
	else:
		_refresh_layout()


func _fit_overlay() -> void:
	if not _overlay_mounted:
		return
	var available := get_viewport_rect().size
	var desired_width := 690.0 if _developer_mode and not _profile.is_arranging() else 475.0
	var desired_height := 515.0 if _developer_mode and not _profile.is_arranging() else 0.0
	size = Vector2(minf(desired_width, maxf(1.0, available.x - 32.0)),
		minf(desired_height, maxf(0.0, available.y - 74.0)))
	position = Vector2(roundf((available.x - size.x) * 0.5), 46.0)


func _build_layout_controls(body: Control) -> void:
	_layout = VBoxContainer.new()
	_layout.add_theme_constant_override("separation", 7)
	body.add_child(_layout)
	_profiles = HBoxContainer.new()
	_layout.add_child(_profiles)
	var label := Label.new()
	label.text = "Cockpit layout"
	_profiles.add_child(label)
	_profile_picker = OptionButton.new()
	_profile_picker.fit_to_longest_item = false
	_profile_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_profile_picker.item_selected.connect(_choose_layout)
	_profiles.add_child(_profile_picker)
	_layout_export = _button(_profiles, "Export JSON", _export_layout)

	var controls := HBoxContainer.new()
	_layout.add_child(controls)
	_layout_name = LineEdit.new()
	_layout_name.max_length = 100
	_layout_name.placeholder_text = "Layout name"
	_layout_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	controls.add_child(_layout_name)
	_layout_apply = _button(controls, "Apply import", _apply_layout)
	_layout_arrange = _button(controls, "Arrange", _arrange)
	_layout_set = _button(controls, "Set", _set_layout)
	_layout_name.text_changed.connect(func(_value: String) -> void: _refresh_set_availability())
	_layout_cancel = _button(controls, "Cancel", _cancel_layout)
	_layout_status = Label.new()
	_layout_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_layout.add_child(_layout_status)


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
	if not _developer_mode or _profile.is_arranging():
		return
	_import_tool = TOOLS[_selected]
	_open.filters = PackedStringArray(FILE_FILTERS[_selected])
	_open.popup_centered(Vector2i(630, 410))


func _import(path: String) -> void:
	if not _developer_mode or _profile.is_arranging():
		return
	if _import_tool == "Console Studio":
		_import_layout(path)
		return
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


func _import_layout(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.READ)
	var length := file.get_length() if file != null else 0
	if length <= 0 or length > StudioProfile.MAX_IMPORT_BYTES:
		_notice.text = "Choose a nonempty Console Studio JSON file of up to 2 MB."
		return
	var document := StudioProfile.decode_document(file.get_buffer(length))
	if document.is_empty():
		_notice.text = "Expected a valid Vaderland Console Studio v2 design."
		return
	_layout_import = document
	_layout_from = path.get_file()
	_layout_name.text = _layout_import.name
	_notice.text = "Imported %s. Choose Apply import to use it in the cockpit." % _layout_from
	_refresh_layout()


func _choose_layout(index: int) -> void:
	var error := _profile.select_profile(_profile_picker.get_item_text(index))
	if error != OK:
		_notice.text = "Could not load the selected layout. " + error_string(error)
	_refresh_layout()


func _apply_layout() -> void:
	if not _developer_mode:
		return
	var error := _profile.apply_document(_layout_import, _layout_name.text)
	if error != OK:
		_notice.text = _layout_error("Could not apply the import.", error)
		return
	_layout_import = {}
	_layout_from = ""
	_layout_name.clear()
	_notice.text = "Applied " + _profile.get_active_name() + "."
	_refresh_layout()


func _arrange() -> void:
	if not _developer_mode or not is_visible_in_tree():
		return
	var callback: Callable = _workspace_controls.get("arrange", _profile.begin_arrange)
	if not callback.call():
		_notice.text = "The cockpit layout cannot be arranged right now."
		return
	var use_new_name := _profile.get_active_name() == StudioProfile.DEFAULT_NAME
	_layout_name.text = "" if use_new_name else _profile.get_active_name()
	_notice.text = "Move the panels and name the new layout." if use_new_name \
		else "Move the cockpit panels, then choose Set or Cancel."
	_show_entry()
	_refresh_layout()


func _set_layout() -> void:
	var callback: Callable = _workspace_controls.get("set", _profile.set_arrangement)
	var error: Error = callback.call(_layout_name.text)
	if error != OK:
		_notice.text = _layout_error("Could not set the layout.", error)
		return
	_layout_name.clear()
	_notice.text = "Set " + _profile.get_active_name() + "."
	_refresh_layout()


func _refresh_set_availability() -> void:
	var name := _layout_name.text
	_layout_set.disabled = _profile.get_active_name() == StudioProfile.DEFAULT_NAME \
		and (name.strip_edges().is_empty() or name == StudioProfile.DEFAULT_NAME)


func _cancel_layout() -> void:
	if _profile.is_arranging():
		var callback: Callable = _workspace_controls.get("cancel", _profile.cancel_arrangement)
		callback.call()
		_notice.text = "Canceled the arrangement."
	else:
		_layout_import = {}
		_layout_from = ""
		_notice.text = "Discarded the pending import."
	_layout_name.clear()
	_refresh_layout()


func _export_layout() -> void:
	var document := _profile.get_document()
	var bytes := StudioProfile.encode_document(document)
	if bytes.is_empty():
		_notice.text = "This layout cannot be exported as a 2 MB Console Studio v2 file."
		return
	_saving = {"name": str(document.name).validate_filename() + ".json", "data": bytes, "layout": true}
	_show_save_dialog()


func _layout_error(prefix: String, error: Error) -> String:
	if error == ERR_ALREADY_EXISTS:
		return "A different layout already has this name. Choose another name."
	return "%s %s" % [prefix, error_string(error)]


func _refresh_layout() -> void:
	if not _developer_mode or TOOLS[_selected] != "Console Studio":
		return
	var working := _profile.is_arranging()
	var name := _profile.get_active_name()
	var profiles := _profile.list_profiles()
	if _profile_picker.item_count != profiles.size() or _profile_picker.get_item_text(
			maxi(0, _profile_picker.selected)) != name:
		_profile_picker.clear()
		for profile_name: String in profiles:
			_profile_picker.add_item(profile_name)
	_profile_picker.select(profiles.find(name))
	_file_import.disabled = working
	_profile_picker.disabled = working
	_layout_export.disabled = working
	_layout_name.visible = working or not _layout_import.is_empty()
	_layout_apply.visible = not working and not _layout_import.is_empty()
	_layout_arrange.visible = not working and _layout_import.is_empty()
	_layout_set.visible = working
	_refresh_set_availability()
	_layout_cancel.visible = working or not _layout_import.is_empty()
	_profiles.visible = not working
	_layout_status.visible = not working
	_layout_status.text = "%s · Console Studio v2" % name if _layout_import.is_empty() \
		else "Ready to apply %s" % _layout_from


func _choose_copy() -> void:
	_saving = _entries.get(TOOLS[_selected], {})
	if not _saving.is_empty():
		_show_save_dialog()


func _show_save_dialog() -> void:
	_save.current_file = _saving.name
	_save.filters = PackedStringArray(["*." + _save.current_file.get_extension()])
	_save.popup_centered(Vector2i(630, 410))


func _export(path: String) -> void:
	var error := Exchange.save_copy(path, _saving.data)
	if error != OK:
		_notice.text = "Could not save the export. " + error_string(error)
	elif _saving.get("layout", false):
		_notice.text = "Exported the Console Studio v2 design."
	else:
		_notice.text = "Saved an identical copy."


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
	var working := _developer_mode and _profile.is_arranging()
	_heading.text = "Arrange cockpit layout" if working else "Options"
	_settings.visible = not working
	_tool_body.visible = _developer_mode
	_tool_selector.visible = not working
	_files.visible = not working
	_preview.visible = not working
	_file_import.text = "Import JSON" if selection == "Console Studio" else "Import file"
	_file_import.disabled = false
	_copy.visible = selection != "Console Studio"
	_copy.disabled = entry.is_empty()
	_radio.visible = entry.get("kind") == "audio"
	_bench.visible = selection == ENGINEERING_TOOL and not working
	_layout.visible = selection == "Console Studio"
	_run.disabled = _assembly.is_empty() or _running
	_plot.hide()
	_preview.clear()
	_fit_overlay.call_deferred()
	if _layout.visible:
		_refresh_layout()
		_preview.add_text("Arrange cockpit panels or apply placement, size, visibility, opacity, and order from a Studio design. Export JSON to continue editing the complete design in Console Studio.")
		return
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
	var exceeded: Variant = details.get("rated_load_exceeded")
	if exceeded is bool:
		if exceeded:
			_preview.push_color(Color("#ffbf80"))
			_preview.add_text("Rated component load exceeded.\n")
			_preview.pop()
		else:
			_preview.add_text("Peak loads stayed within the recorded ratings.\n")
	else:
		_preview.add_text("Rated-load outcome unavailable.\n")
	var components: Array = details.components
	for index in components.size():
		var link: Variant = components[index]
		if not link is Dictionary:
			return
		_preview.push_color(COLORS[index % COLORS.size()])
		var load := "%s · %s N peak" % [str(link.get("name")), str(link.get("peak_tension_n"))]
		if _finite(link.get("rated_load_n")):
			load += " / %s N rated" % str(link.rated_load_n)
		_preview.add_text(load + "\n")
		_preview.pop()
	if not details.has("load_trace"):
		_preview.add_text("\nLoad trace unavailable for this receipt.\n")
		return
	var trace: Array = details.load_trace
	if _valid_trace(trace, components.size()):
		_plot.trace = trace
		_plot.show()
		_plot.queue_redraw()
	else:
		_preview.add_text("\nLoad trace has no usable chart points.\n")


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
