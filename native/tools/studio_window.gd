extends PanelContainer

signal return_requested

const VehicleSoundEditor = preload("res://tools/vehicle_sound_editor.gd")
const Exchange = preload("res://tools/exchange_file.gd")
const Engineering = preload("res://tools/engineering_client.gd")
const StudioProfile = preload("res://tools/studio_profile.gd")
const InstrumentStyle = preload("res://ui/road_instrument_style.gd")
const CockpitLayout = preload("res://ui/road_cockpit_layout.gd")
const TOOLS := ["Console Studio", "Component Workbench", "Producer", "Engineering Inspection"]
const FILE_FILTERS := [
	["*.json ; VTX Studio v2 design"],
	["*.json ; Assembly or component export"],
	["*.json ; Producer project", "*.csv ; Foley cues", "*.wav,*.mp3,*.ogg ; Rendered audio", "*.mp4,*.webm ; Rendered film"],
	["*.glb ; glTF 2 model", "*.json ; Assembly or solver receipt"],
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

var catalog: Callable
var _snapshot: Callable
var _add_radio: Callable
var _entries := {}
var _assembly := {}
var _selected := 0
var _profile: StudioProfile
var _workspace_controls: Dictionary
var _developer_mode := false
var _overlay_mounted := false
var _current_page := "controls"
var _pages := {}
var _page_buttons := {}
var _page_host := VBoxContainer.new()
var _page_style: StyleBoxFlat
var _arrange_style: StyleBoxFlat
var _rail := PanelContainer.new()
var _body := VBoxContainer.new()
var _header := HBoxContainer.new()
var _wordmark := Label.new()
var _page_margin := MarginContainer.new()
var _header_panel := PanelContainer.new()
var _heading: Label
var _exit_button: Button
var _settings := BoxContainer.new()
var _developer_toggle: Button
var _tool_body: VBoxContainer
var _tool_selector: HFlowContainer
var _files: HBoxContainer
var _layout: VBoxContainer
var _profiles: HBoxContainer
var _layout_import := {}
var _layout_from := ""
var _profile_picker: OptionButton
var _layout_name: LineEdit
var _layout_apply: Button
var _layout_set: Button
var _layout_cancel: Button
var _layout_export: Button
var _layout_status: Label
var _panel_editor := HFlowContainer.new()
var _panel_picker := OptionButton.new()
var _panel_values := {}
var _panel_shown := CheckButton.new()
var _layout_font := LineEdit.new()
var _file_import: Button
var _import_tool := ""
const Workspace = preload("res://tools/workspace.gd")
const TABS := ["VTX Studio", "Component Workbench", "Producer Studio", "Engineering Inspection", "Sound & radio", "Blendstra · online"]
var _embedded := Workspace.new()
var _tabs: Array[Button] = []
var _transfer := false
var _bench_ticket := ""
var _transfer_button: Button
var _arrange_button: Button
var _saving := {}
var _open: FileDialog
var _save: FileDialog
var _preview: RichTextLabel
var _notice: Label
var _copy: Button
var _radio: Button
var _vehicle_editor: VehicleSoundEditor
var _bench: HBoxContainer
var _run: Button
var _port: SpinBox
var _plot: LoadPlot
var _client: Engineering
var _running := false

## Shared with packaging/workspaces/vaderland.css and the original Road interface.
const INSPECTION_BG := InstrumentStyle.PAGE
const INSPECTION_RAIL := InstrumentStyle.RAIL
const INSPECTION_SURFACE := InstrumentStyle.PANEL
const INSPECTION_BORDER := InstrumentStyle.BORDER
const INSPECTION_TEXT := InstrumentStyle.INK
const INSPECTION_MUTED := InstrumentStyle.MUTED
const INSPECTION_ACCENT := InstrumentStyle.SELECTED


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
	theme = _inspection_theme()
	_arrange_style = frame_style
	_page_style = _inspection_surface(INSPECTION_BG, INSPECTION_BG, 0, 0)
	add_theme_stylebox_override("panel", _page_style)

	var body := _body
	body.add_theme_constant_override("separation", 0)
	add_child(body)
	var header := _header
	header.add_theme_constant_override("separation", 14)
	_header_panel.add_theme_stylebox_override("panel", _inspection_surface(InstrumentStyle.HEADER, INSPECTION_BORDER, 18, 10))
	body.add_child(_header_panel)
	_header_panel.add_child(header)
	InstrumentStyle.style_wordmark(_wordmark, 24)
	header.add_child(_wordmark)
	_heading = Label.new()
	_heading.text = "Options"
	_heading.add_theme_font_override("font", InstrumentStyle.MEDIUM)
	_heading.add_theme_font_size_override("font_size", 16)
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_heading)
	_rail.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	header.add_child(_rail)
	_rail.add_child(_settings)
	_settings.add_theme_constant_override("separation", 5)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	var back := _button(header, "Back to game", func() -> void: return_requested.emit())
	back.name = "BackToGame"
	_primary_style(back)
	if (_workspace_controls.get("exit", Callable()) as Callable).is_valid():
		_exit_button = _button(header, "Exit VTX", _open_option.bind("exit"))
		_exit_button.name = "ExitVTX"
		_tab_style(_exit_button)
		_exit_button.add_theme_color_override("font_color", Color("#ffc1b7"))
	_page_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_page_margin)
	var pages := VBoxContainer.new()
	pages.add_theme_constant_override("separation", 12)
	_page_margin.add_child(pages)
	for spec: Array in [["controls", "Controls", "OpenNativeControls"], ["graphics", "Advanced graphics", "OpenAdvancedGraphics"]]:
		var key: String = spec[0]
		var page: Variant = _workspace_controls.get(key + "_page")
		var fallback: Callable = _workspace_controls.get(key, Callable())
		if page is Control or fallback.is_valid():
			var button := _button(_settings, spec[1], _open_option.bind(key))
			button.name = spec[2]
			button.toggle_mode = true
			_tab_style(button)
			_page_buttons[key] = button
		if page is Control:
			_pages[key] = page
			page.hide()
			page.reparent(_page_host, false)
			page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_developer_toggle = Button.new()
	_developer_toggle.toggle_mode = true
	_tab_style(_developer_toggle)
	_developer_toggle.text = "Developer tools"
	_developer_toggle.name = "OpenNativeDeveloperTools"
	_developer_toggle.pressed.connect(set_developer_mode.bind(true))
	_settings.add_child(_developer_toggle)
	_page_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pages.add_child(_page_host)

	_tool_body = VBoxContainer.new()
	_tool_body.add_theme_constant_override("separation", 5)
	_tool_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pages.add_child(_tool_body)
	_tool_selector = HFlowContainer.new()
	_tool_selector.add_theme_constant_override("h_separation", 4)
	_tool_body.add_child(_tool_selector)
	for index in TABS.size():
		var tab := _button(_tool_selector, TABS[index], _select.bind(index))
		tab.toggle_mode = true
		_tab_style(tab)
		tab.name = Workspace.IDS[index]
		_tabs.append(tab)
	_transfer_button = _button(_tool_selector, "Design profiles", _toggle_transfer)
	_transfer_button.toggle_mode = true
	_arrange_button = _button(_tool_selector, "Move HUD panels", _arrange)
	if _workspace_controls.has("permissions"):
		_tool_selector.add_child(_workspace_controls.permissions)
	if _workspace_controls.has("pointer_option"):
		_tool_selector.add_child(_workspace_controls.pointer_option)
	_embedded.hide()
	_tool_body.add_child(_embedded)
	_embedded.received.connect(_from_workspace)

	_files = HBoxContainer.new()
	_tool_body.add_child(_files)
	_file_import = _button(_files, "Import file", _choose_import)
	_copy = _button(_files, "Save copy", _choose_copy)
	_radio = _button(_files, "Add to cockpit radio", _send_to_radio)
	if _workspace_controls.has("vehicle_sounds"):
		_vehicle_editor = VehicleSoundEditor.new()
		_vehicle_editor.setup(_workspace_controls.vehicle_sounds)
		_vehicle_editor.notice.connect(func(message: String) -> void: _notice.text = message)
		_tool_body.add_child(_vehicle_editor)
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
	_preview.add_theme_font_override("normal_font", InstrumentStyle.READOUT)
	_preview.add_theme_font_size_override("normal_font_size", 14)
	_preview.selection_enabled = false
	_preview.scroll_active = true
	_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview.add_theme_stylebox_override("normal", _inspection_surface(INSPECTION_SURFACE, INSPECTION_BORDER, 14, 12))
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
	_overlay_mounted = true
	get_viewport().size_changed.connect(_fit_overlay)
	_fit_overlay()


func open_tool(application_name: String = "", page_name: String = "") -> void:
	if _profile.is_arranging():
		return
	var index := TABS.find(application_name)
	if application_name == "Console Studio":
		index = 0
	if application_name == "Blendstra":
		index = 5
	if application_name == "Producer":
		index = 2
	if index >= 0:
		set_developer_mode(true)
	elif not page_name.is_empty():
		_select_page(page_name)
	else:
		_select_page(_current_page)
	show()
	if index >= 0:
		_select(index)
	_fit_overlay()


func close_tool() -> void:
	if _profile.is_arranging():
		_cancel_layout()
	_open.hide()
	_save.hide()
	for page: Control in _pages.values():
		page.hide()
	hide()


func set_developer_mode(enabled: bool) -> void:
	if not enabled and _profile.is_arranging():
		_cancel_layout()
	_developer_mode = enabled
	_developer_toggle.set_pressed_no_signal(enabled)
	_select_page("developer" if enabled else "controls")


func _open_option(option: String) -> void:
	if _pages.has(option):
		_select_page(option)
		return
	close_tool()
	var callback: Callable = _workspace_controls[option]
	callback.call()


func _select_page(page_name: String) -> void:
	_current_page = page_name
	_developer_mode = _current_page == "developer"
	_developer_toggle.set_pressed_no_signal(_developer_mode)
	for choice: String in _page_buttons:
		_page_buttons[choice].set_pressed_no_signal(choice == _current_page)
	for choice: String in _pages:
		_pages[choice].visible = choice == _current_page
	_show_entry()


func _profile_changed() -> void:
	var compact := _developer_mode and _profile.is_arranging()
	if _settings.visible == compact:
		_show_entry()
	else:
		_refresh_layout()


static func _inspection_surface(fill: Color, edge: Color, x: int, y: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = edge
	style.set_border_width_all(1)
	style.content_margin_left = x
	style.content_margin_right = x
	style.content_margin_top = y
	style.content_margin_bottom = y
	return style


static func _primary_style(button: Button) -> void:
	for state: String in ["normal", "hover", "pressed"]:
		var fill := InstrumentStyle.HOVER if state == "hover" else INSPECTION_ACCENT
		button.add_theme_stylebox_override(state, _inspection_surface(fill, fill, 13, 7))
	for key: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(key, INSPECTION_BG)


static func _tab_style(button: Button) -> void:
	for state: String in ["normal", "hover", "pressed", "hover_pressed"]:
		var active := state.contains("pressed")
		var fill := InstrumentStyle.ACTIVE if active else (INSPECTION_SURFACE if state == "hover" else Color.TRANSPARENT)
		var face := _inspection_surface(fill, INSPECTION_ACCENT, 12, 7)
		face.set_border_width_all(0)
		face.border_width_bottom = 2 if active else 0
		button.add_theme_stylebox_override(state, face)
	button.add_theme_color_override("font_color", INSPECTION_MUTED)
	button.add_theme_font_override("font", InstrumentStyle.MEDIUM)


static func _inspection_theme() -> Theme:
	var result := Theme.new()
	result.default_font = InstrumentStyle.BODY
	result.default_font_size = 16
	result.set_font("font", "Button", InstrumentStyle.MEDIUM)
	result.set_font("font", "OptionButton", InstrumentStyle.BODY)
	for widget: String in ["Button", "CheckButton", "OptionButton", "SpinBox", "LineEdit"]:
		result.set_font_size("font_size", widget, 14)
	result.set_color("font_color", "Label", INSPECTION_TEXT)
	result.set_color("font_color", "RichTextLabel", INSPECTION_TEXT)
	var divider := StyleBoxLine.new()
	divider.color = INSPECTION_BORDER
	divider.thickness = 1
	result.set_stylebox("separator", "HSeparator", divider)
	for type: String in ["Button", "OptionButton", "CheckButton"]:
		result.set_stylebox("normal", type, _inspection_surface(InstrumentStyle.RAISED, INSPECTION_BORDER, 11, 6))
		result.set_stylebox("hover", type, _inspection_surface(Color("#172637"), Color("#4b7c83"), 11, 6))
		result.set_stylebox("pressed", type, _inspection_surface(InstrumentStyle.ACTIVE, Color("#35675e"), 11, 6))
		result.set_stylebox("hover_pressed", type, result.get_stylebox("pressed", type))
		result.set_stylebox("disabled", type, _inspection_surface(INSPECTION_RAIL, INSPECTION_BORDER, 11, 6))
		if type == "OptionButton":
			for state: String in ["normal", "hover", "pressed", "disabled"]:
				var face := result.get_stylebox(state, type) as StyleBoxFlat
				face.set_border_width_all(0)
				face.border_width_bottom = 1
				face.content_margin_left = 9
		result.set_color("font_color", type, INSPECTION_TEXT)
		result.set_color("font_hover_color", type, INSPECTION_ACCENT)
		result.set_color("font_pressed_color", type, INSPECTION_ACCENT)
		result.set_color("font_hover_pressed_color", type, INSPECTION_ACCENT)
		result.set_color("font_disabled_color", type, Color("#7e93a8"))
	result.set_stylebox("normal", "LineEdit", _inspection_surface(InstrumentStyle.FIELD, INSPECTION_BORDER, 8, 5))
	result.set_color("font_color", "LineEdit", INSPECTION_TEXT)
	result.set_color("font_placeholder_color", "LineEdit", INSPECTION_MUTED)
	result.set_stylebox("panel", "PopupMenu", _inspection_surface(INSPECTION_SURFACE, INSPECTION_BORDER, 6, 5))
	result.set_stylebox("hover", "PopupMenu", _inspection_surface(InstrumentStyle.ACTIVE, INSPECTION_BORDER, 6, 5))
	result.set_color("font_color", "PopupMenu", INSPECTION_TEXT)
	result.set_color("font_hover_color", "PopupMenu", INSPECTION_ACCENT)
	result.set_font_size("font_size", "PopupMenu", 14)
	return result


static func page_margins(width: float, controls := false) -> Vector2:
	var inset := clampf(roundf(width * 0.032), 12, 40)
	return Vector2(maxf(inset, roundf((width - (760.0 if controls else 1260.0)) * 0.5)), inset)


func _fit_overlay() -> void:
	if not _overlay_mounted:
		return
	var arranging := _profile.is_arranging()
	var width := get_viewport_rect().size.x
	var narrow := width < 980.0
	var parent: Control = _body if narrow else _header
	if _rail.get_parent() != parent:
		_rail.reparent(parent, false)
		parent.move_child(_rail, 1 if narrow else 2)
	_settings.alignment = BoxContainer.ALIGNMENT_CENTER
	var insets := Vector2(10, 10) if arranging else (Vector2(6, 6) if _developer_mode else page_margins(width, _current_page == "controls"))
	for edge: String in ["left", "top", "right", "bottom"]:
		var margin := insets.x if edge in ["left", "right"] else insets.y
		_page_margin.add_theme_constant_override("margin_" + edge, roundi(margin))
	var room: Callable = _workspace_controls.get("arrangement_clearance", Callable())
	if arranging:
		add_theme_stylebox_override("panel", _arrange_style)
		set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		offset_top = 44.0
		offset_bottom = offset_top + get_combined_minimum_size().y
	else:
		add_theme_stylebox_override("panel", _page_style)
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if room.is_valid():
		room.call(offset_bottom + 10.0 if arranging else 0.0)


func _build_layout_controls(body: Control) -> void:
	_layout = VBoxContainer.new()
	_layout.add_theme_constant_override("separation", 7)
	body.add_child(_layout)
	_profiles = HBoxContainer.new()
	_layout.add_child(_profiles)
	var label := Label.new()
	label.text = "Interface profile"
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
	_layout_set = _button(controls, "Set", _set_layout)
	_layout_set.add_theme_stylebox_override("normal", _inspection_surface(InstrumentStyle.ACTIVE, InstrumentStyle.SELECTED, 11, 6))
	_layout_set.add_theme_color_override("font_color", InstrumentStyle.SELECTED)
	_layout_name.text_changed.connect(func(_value: String) -> void: _refresh_set_availability())
	_layout_cancel = _button(controls, "Cancel", _cancel_layout)
	_layout_cancel.add_theme_color_override("font_color", Color("#ffcc75"))
	_layout_status = Label.new()
	_layout_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_layout.add_child(_layout_status)
	_build_panel_editor()


func _build_panel_editor() -> void:
	_layout.add_child(_panel_editor)
	_panel_editor.add_theme_constant_override("h_separation", 9)
	_panel_editor.add_theme_constant_override("v_separation", 5)
	_panel_editor.add_child(_panel_picker)
	for id: StringName in CockpitLayout.LAYERS:
		_panel_picker.add_item(CockpitLayout.CAPTIONS[id])
		_panel_picker.set_item_metadata(_panel_picker.item_count - 1, id)
	_panel_picker.select(0)
	_panel_picker.item_selected.connect(func(_index: int) -> void: _refresh_panel_editor())
	for spec: Array in [["x", "X offset"], ["y", "Y offset"], ["native_scale_percent", "Size"], ["opacity", "Opacity"]]:
		var controls := HBoxContainer.new()
		_panel_editor.add_child(controls)
		var label := Label.new()
		label.text = spec[1]
		controls.add_child(label)
		var field := SpinBox.new()
		var bounds: Vector2 = StudioProfile.NUMERIC_BOUNDS[spec[0]]
		field.min_value = bounds.x
		field.max_value = bounds.y
		field.step = 1.0
		if spec[0] in ["native_scale_percent", "opacity"]:
			field.suffix = "%"
		field.value_changed.connect(_adjust_panel.bind(spec[0]))
		controls.add_child(field)
		_panel_values[spec[0]] = field
	_panel_shown.text = "Visible"
	_panel_shown.toggled.connect(func(visible_panel: bool) -> void: _adjust_panel(not visible_panel, "hidden"))
	_panel_editor.add_child(_panel_shown)
	_layout_font.placeholder_text = "Font family"
	_layout_font.custom_minimum_size.x = 152.0
	_layout_font.max_length = 100
	_layout_font.tooltip_text = "Enter an installed font family and press Enter"
	_layout_font.context_menu_enabled = false
	_layout_font.text_submitted.connect(_profile.set_layout_font)
	_panel_editor.add_child(_layout_font)


func _adjust_panel(value: Variant, key: String) -> void:
	if not _profile.is_arranging():
		return
	var id: StringName = _panel_picker.get_selected_metadata()
	var layer_id: String = CockpitLayout.LAYERS[id]
	var saved: Dictionary = _profile.get_layout([layer_id]).layers.get(layer_id, {})
	_profile.set_layer_adjustments(layer_id, {key: value}, id == &"pfd" and CockpitLayout.takes_forward_anchor(saved),
		id == &"pfd" and CockpitLayout.takes_bottom_anchor(saved))


func _refresh_panel_editor() -> void:
	if not _profile.is_arranging():
		return
	var id: StringName = _panel_picker.get_selected_metadata()
	var layer_id: String = CockpitLayout.LAYERS[id]
	var saved: Dictionary = _profile.get_layout([layer_id]).layers.get(layer_id, {})
	var defaults := {"x": 0.0, "y": 0.0, "native_scale_percent": CockpitLayout.DEFAULT_SCALE.get(id, 100.0), "opacity": 100.0}
	for property: String in _panel_values:
		_panel_values[property].set_value_no_signal(saved.get(property, defaults[property]))
	_panel_shown.set_pressed_no_signal(saved.get("hidden") != true)
	if not _layout_font.has_focus():
		_layout_font.text = str(_profile.get_theme_settings().get("font", "Segoe UI"))


func _button(parent: Control, caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _select(index: int) -> void:
	if index < 0 or index >= TABS.size() or _profile.is_arranging():
		return
	_embedded.select_tab(index)
	_selected = 2 if index == 4 else (3 if index == 5 else index)
	_transfer = false
	_notice.text = ""
	_show_entry()
	_embedded._sync.call_deferred()


func _toggle_transfer() -> void:
	_transfer = not _transfer
	_show_entry()


func _from_workspace(kind: String, content: String) -> void:
	if kind == "catalog" and _embedded.selected == 0:
		var data: Dictionary = catalog.call() if catalog.is_valid() else {}
		_embedded.send_catalog(data, _profile.get_document())
	elif kind == "switch":
		_select(Workspace.IDS.find(content))
	elif kind == "layout" and _selected == 0:
		var doc := StudioProfile.decode_document(content.to_utf8_buffer())
		if doc.is_empty():
			_notice.text = "This design is outside the supported interface limits."
			return
		_layout_import = doc
		_layout_from = TABS[0]
		_layout_name.text = doc.name
		if doc.name in _profile.list_profiles() and doc != _profile.get_document():
			var index := 2
			var base := str(doc.name).left(90)
			while ("%s %d" % [base, index]) in _profile.list_profiles():
				index += 1
			_layout_name.text = "%s %d" % [base, index]
		_notice.text = "Name this design and choose Apply import. Keep the original by using a new name."
		_transfer = true
		_show_entry()
	elif kind == "audio":
		var fields := content.split("\n", false, 2)
		if fields.size() != 3 or fields[0] not in ["producer", "sound"] or fields[1].length() != 36 \
				or not fields[1].replace("-", "").is_valid_hex_number():
			return
		var extension := fields[2].get_extension().to_lower()
		if extension not in ["wav","mp3","ogg"]:
			return
		var path := _embedded.inbox.path_join(fields[1] + "." + extension)
		var accepted: bool = _embedded.is_visible_in_tree() and fields[0] == Workspace.IDS[_embedded.selected]
		var audio := Exchange.open(path, "Producer") if accepted else {"error": "Transfer interrupted."}
		DirAccess.remove_absolute(path)
		_embedded.audio_result(fields[0], fields[1], not audio.has("error"))
		if not audio.has("error"):
			audio.name = fields[2].get_file()
			_entries["Producer"] = audio
			_transfer = true
			_notice.text = "Review the render, then add it to the radio or apply it to a vehicle."
			_show_entry()
	elif kind == "snapshot" and _selected == 3:
		_embedded.reply({"flight":_snapshot.call()})
	elif kind == "assembly":
		var ticket := content.get_slice(":", 0)
		if ticket.length() != 36 or not ticket.replace("-", "").is_valid_hex_number():
			return
		var entry := Exchange.from_json("assembly.json", content.substr(37).to_utf8_buffer(), ENGINEERING_TOOL)
		if not _embedded.is_visible_in_tree() or _selected != 3 or _running or entry.get("kind") != "bench assembly" or not _client.has_packaged_bench():
			_embedded.reply({"ticket":ticket, "result":{"error":"Check the selected tool, assembly and bench availability."}})
			return
		_bench_ticket = ticket
		_assembly = entry
		_run_assembly()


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
	if _import_tool == ENGINEERING_TOOL:
		_assembly = {}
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
		_notice.text = "Choose a nonempty VTX Studio JSON file of up to 2 MB."
		return
	var document := StudioProfile.decode_document(file.get_buffer(length))
	if document.is_empty():
		_notice.text = "Expected a valid VTX Studio v2 design."
		return
	_layout_import = document
	_layout_from = path.get_file()
	_layout_name.text = _layout_import.name
	_notice.text = "Imported %s. Choose Apply import to use it in the game." % _layout_from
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
		_notice.text = "This layout cannot be exported as a 2 MB VTX Studio v2 file."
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
	_layout_set.visible = working
	_refresh_set_availability()
	_layout_cancel.visible = working or not _layout_import.is_empty()
	_profiles.visible = not working
	_layout_status.visible = not working
	_panel_editor.visible = working
	_refresh_panel_editor()
	_layout_status.text = "%s · VTX Studio v2" % name if _layout_import.is_empty() \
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
	var extension := str(_saving.get("name", "")).get_extension()
	if extension.is_empty() or path.get_extension().to_lower() != extension.to_lower():
		_notice.text = "Use the .%s extension for this export." % extension
		return
	var error := Exchange.save_copy(path, _saving.data)
	if error != OK:
		_notice.text = "Could not save the export. " + error_string(error)
	elif _saving.get("layout", false):
		_notice.text = "Exported the VTX Studio v2 design."
	elif _saving.get("kind") == "GLB asset":
		_notice.text = "Exported the original GLB model."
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
	_assembly = {}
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
	if not _bench_ticket.is_empty():
		_embedded.reply({"ticket":_bench_ticket, "result":receipt.get("details", {"error":message})})
		_bench_ticket = ""
	if not receipt.is_empty() and not _assembly.is_empty():
		_entries[ENGINEERING_TOOL] = receipt
	if TOOLS[_selected] == ENGINEERING_TOOL:
		_notice.text = message
	_show_entry()


func _show_entry() -> void:
	var selection: String = TOOLS[_selected]
	var entry: Dictionary = _entries.get(selection, {})
	var tool_chosen := _transfer
	var working := _developer_mode and _profile.is_arranging()
	_heading.text = "Arrange cockpit layout" if working else "Options"
	_heading.add_theme_color_override("font_color", InstrumentStyle.SELECTED if working else INSPECTION_MUTED)
	if _exit_button != null:
		_exit_button.visible = not working
	_settings.visible = not working
	_rail.visible = not working
	_page_host.visible = not working and _current_page in _pages
	_tool_body.visible = _developer_mode and _current_page == "developer"
	_tool_selector.visible = not working
	_embedded.visible = _developer_mode and not working and not _transfer
	_transfer_button.set_pressed_no_signal(_transfer)
	_transfer_button.text = "Design profiles" if _selected == 0 else "Cockpit transfer"
	_transfer_button.visible = _embedded.selected != 5
	_arrange_button.visible = _selected == 0
	for index in _tabs.size():
		_tabs[index].set_pressed_no_signal(_embedded.selected == index)
	_files.visible = tool_chosen and not working
	_preview.visible = tool_chosen and not working
	_file_import.text = {"Console Studio": "Import JSON", "Engineering Inspection": "Import model or data", "Blendstra": "Import model"}.get(selection, "Import file")
	_file_import.disabled = false
	_copy.visible = selection != "Console Studio"
	_copy.disabled = entry.is_empty()
	_copy.text = "Export model" if entry.get("kind") == "GLB asset" else "Save copy"
	_radio.visible = entry.get("kind") == "audio"
	if _vehicle_editor != null:
		_vehicle_editor.visible = _files.visible and selection == "Producer"
		if _vehicle_editor.visible:
			_vehicle_editor.review(entry)
	_bench.visible = tool_chosen and selection == ENGINEERING_TOOL and not working
	_layout.visible = working or (tool_chosen and selection == "Console Studio")
	_run.disabled = _assembly.is_empty() or _running
	_run.tooltip_text = "" if _assembly.is_empty() else "Run " + str(_assembly.name)
	_file_import.disabled = _running and selection == ENGINEERING_TOOL
	_plot.hide()
	_preview.clear()
	_fit_overlay.call_deferred()
	if _layout.visible:
		_refresh_layout()
		_preview.add_text("VTX STUDIO     /     INTERFACE DESIGN\n\n")
		var doc := _layout_import if not _layout_import.is_empty() else _profile.get_document()
		_preview.add_text("%s     ·     %d × %d     ·     %d edited layers\n\n" % [doc.name, doc.canvas.w, doc.canvas.h, doc.layers.size()])
		_preview.add_text("Use Game interface, Controls or Advanced graphics in Studio to edit the game. Choose a profile above to restore a saved layout.\n\n")
		for key: String in doc.layers:
			_preview.add_text("%s    %s\n" % [key.get_file(), JSON.stringify(doc.layers[key]).left(240)])
		return
	if entry.is_empty():
		if selection == "Producer" and _vehicle_editor != null:
			return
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
