extends PanelContainer
## Controls the native flight viewport and reports the effective rendering state.

signal appearance_applied(detailed_city: bool, expanded_cockpit: bool)
signal quality_applied(quality: String)

const GPUTrial = preload("res://graphics/gpu_trial.gd")
const Settings = preload("res://graphics/graphics_settings.gd")
const RenderSizeProbe = preload("res://graphics/render_size_probe.gd")
const InstrumentStyle = preload("res://ui/road_instrument_style.gd")
const INK := InstrumentStyle.INK
const SUBDUED := InstrumentStyle.MUTED
const ACCENT := InstrumentStyle.SELECTED

const NvidiaPresentation = preload("res://graphics/nvidia_presentation.gd")
var nvidia: NvidiaPresentation
var _dlss: OptionButton
var _generation: CheckButton
var quality_picker: OptionButton
var output_picker: OptionButton
var _previous_window: Dictionary = {}
var scale_slider: HSlider
var light_motion_slider: HSlider
var motion_blur_slider: HSlider
var depth_of_field_slider: HSlider
var scale_method_picker: OptionButton
var msaa_picker: OptionButton
var anisotropy_picker: OptionButton
var vsync_toggle: CheckButton
var cap_picker: OptionButton
var city_picker: OptionButton
var cockpit_picker: OptionButton
var apply_button: Button
var defaults_button: Button
var gpu_index_label: Label
var gpu_next: Button
var gpu_previous: Button

var _target_viewport: Viewport
var _target_camera: Camera3D
var _probe: RenderSizeProbe
var _has_render_device := false
var _gpu_index_supported := false
var _monitoring := false
var _draft_gpu_index := -1
var _saved_gpu_index := -1
var _launch_gpu_index := -1
var settings_path := Settings.PATH
var _confirmed: Dictionary = {}
var _trial: Dictionary = {}
var _gpu_trial: Dictionary = {}
var _deadline_msec := 0
var _active_quality := "high"
var _active_detailed_city: Variant = null
var _active_expanded_cockpit: Variant = null
var _refresh_elapsed := 0.0
var _device_readout: Label
var _appearance_readout: Label
var _buffer_readout: Label
var _quality_readout: Label
var _measure_readout: Label
var _gpu_note: Label
var _scale_readout: Label
var _light_motion_readout: Label
var _status: Label
var _close_button: Button
var _content: VBoxContainer
var _settings_scroll: ScrollContainer
var _settings_body: VBoxContainer
var _live_preview: TextureRect
var _display_summary: VBoxContainer
var _side_by_side: BoxContainer
var _dock_end := Vector2.ZERO


func _ready() -> void:
	_build_panel()
	hide()
	set_process(false)
	visibility_changed.connect(_update_monitoring)


static func apply_saved_adapter() -> bool:
	return Settings.apply_saved_adapter()


func configure(viewport: Viewport, camera: Camera3D = null) -> void:
	_target_viewport = viewport
	_target_camera = camera
	_has_render_device = RenderingServer.get_rendering_device() != null
	_gpu_index_supported = OS.get_name() == "Windows" and not OS.has_feature("editor") and _has_render_device and RenderingServer.get_current_rendering_driver_name().to_lower() == "vulkan"
	if camera != null and _has_render_device:
		_attach_probe(camera)
		if not viewport.size_changed.is_connected(_probe.invalidate):
			viewport.size_changed.connect(_probe.invalidate)
	var saved := Settings.load_settings(settings_path)
	_confirmed = saved.duplicate()
	_launch_gpu_index = saved.gpu_index
	_saved_gpu_index = saved.gpu_index
	_apply_display(saved)
	_active_quality = saved.quality
	for index in range(1, scale_method_picker.item_count):
		scale_method_picker.set_item_disabled(index, not Settings.fsr_supported())
	_read_controls(saved)
	anisotropy_picker.disabled = not _has_render_device
	_status.text = "Startup settings loaded."
	_update_gpu_note()
	_update_monitoring()
	_update_effective_values()


func set_active_appearance(detailed_city: bool, expanded_cockpit: bool) -> void:
	_active_detailed_city = detailed_city
	_active_expanded_cockpit = expanded_cockpit
	var city := "Detailed" if detailed_city else "Original"
	var cockpit := "Expanded" if expanded_cockpit else "Original"
	_appearance_readout.text = "Active city %s   ·   Cockpit %s" % [city, cockpit]


func set_appearance_error(message: String) -> void:
	_status.text = message
	_status.tooltip_text = message


func toggle_panel() -> void:
	visible = not visible
	if visible:
		_close_button.grab_focus()


func mount_in_options(heading_color: Color) -> void:
	_close_button.hide()
	var studio := preload("res://tools/studio_window.gd")
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var title := find_child("AdvancedGraphicsHeading", true, false) as Label
	title.add_theme_color_override("font_color", heading_color)
	title.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	title.add_theme_font_size_override("font_size", 30)
	_content.add_theme_constant_override("separation", 12)
	_settings_scroll.add_theme_stylebox_override("panel", studio._inspection_surface(InstrumentStyle.PANEL, InstrumentStyle.BORDER, 18, 14))
	studio._primary_style(apply_button)
	InstrumentStyle.style_axis(scale_slider)
	_scale_readout.add_theme_font_override("font", InstrumentStyle.READOUT)
	InstrumentStyle.style_axis(light_motion_slider)
	InstrumentStyle.style_axis(motion_blur_slider)
	InstrumentStyle.style_axis(depth_of_field_slider)
	_light_motion_readout.add_theme_font_override("font", InstrumentStyle.READOUT)
	_settings_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_settings_scroll.custom_minimum_size.y = 0.0
	_side_by_side = BoxContainer.new()
	_side_by_side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_side_by_side.add_theme_constant_override("separation", 24)
	_content.add_child(_side_by_side)
	_content.move_child(_side_by_side, _settings_scroll.get_index())
	_settings_scroll.reparent(_side_by_side, false)
	_settings_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_display_summary = VBoxContainer.new()
	_display_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_display_summary.add_theme_constant_override("separation", 10)
	_side_by_side.add_child(_display_summary)
	var output := _label("CURRENT OUTPUT", 13, ACCENT)
	output.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	_display_summary.add_child(output)
	for line: Label in [_device_readout, _appearance_readout, _buffer_readout, _quality_readout, _measure_readout]:
		if line == _device_readout:
			line.add_theme_font_override("font", InstrumentStyle.MEDIUM)
		elif line in [_buffer_readout, _measure_readout]:
			line.add_theme_font_override("font", InstrumentStyle.READOUT)
		line.reparent(_display_summary, false)
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.custom_minimum_size.y = 19
	if _target_viewport is SubViewport or nvidia:
		_live_preview = TextureRect.new()
		_live_preview.name = "LiveGraphicsPreview"
		if nvidia:
			# The scene is already behind this transparent HUD. Open a window
			# through the Options background without sampling our own render target.
			var cutout := ColorRect.new()
			cutout.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var material := ShaderMaterial.new()
			material.shader = Shader.new()
			material.shader.code = "shader_type canvas_item; render_mode blend_disabled; void fragment() { COLOR = vec4(0.0); }"
			cutout.material = material
			_live_preview.add_child(cutout)
			cutout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		else:
			_live_preview.texture = _target_viewport.get_texture()
		_live_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_live_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_live_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_live_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_display_summary.add_child(_live_preview)
	get_viewport().size_changed.connect(_fit_display_summary)
	_fit_display_summary()


func _fit_display_summary() -> void:
	if _side_by_side == null:
		return
	_side_by_side.vertical = get_viewport_rect().size.x < 1060.0
	if _live_preview != null:
		_live_preview.visible = not _side_by_side.vertical or not _trial.is_empty()


func dock_at(end: Vector2, top_limit: float) -> void:
	_dock_end = end
	fit_height(end.y - top_limit)
	_apply_dock.call_deferred()


func _apply_dock() -> void:
	reset_size()
	position = _dock_end - size


func fit_height(maximum_height: float) -> void:
	var fixed_height := get_theme_stylebox("panel").get_minimum_size().y
	fixed_height += _content.get_theme_constant("separation") * (_content.get_child_count() - 1)
	for child: Control in _content.get_children():
		if child != _settings_scroll:
			fixed_height += child.get_combined_minimum_size().y
	_settings_scroll.custom_minimum_size.y = clampf(
		maximum_height - fixed_height, 0.0, _settings_body.get_combined_minimum_size().y
	)


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		hide()
		get_viewport().set_input_as_handled()


func effective_settings() -> Dictionary:
	if not is_instance_valid(_target_viewport):
		return {}
	var viewport_size := Vector2i.ZERO
	if DisplayServer.get_name() != "headless":
		viewport_size = (_target_viewport as SubViewport).size if _target_viewport is SubViewport \
			else get_window().size
	var measured_sizes := _probe.snapshot() if _probe != null else {}
	var measured_output: Vector2i = measured_sizes.get("output", Vector2i.ZERO)
	if measured_output.x > 0 and measured_output.y > 0:
		viewport_size = measured_output
	var gpu_ms := 0.0
	if _monitoring:
		gpu_ms = RenderingServer.viewport_get_measured_render_time_gpu(_target_viewport.get_viewport_rid())
	var vsync := -1
	if DisplayServer.get_name() != "headless":
		vsync = DisplayServer.window_get_vsync_mode(_target_viewport.get_window().get_window_id())
	return {
		"adapter": RenderingServer.get_video_adapter_name(),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"api_version": RenderingServer.get_video_adapter_api_version(),
		"renderer": RenderingServer.get_current_rendering_method(),
		"quality": _active_quality,
		"detailed_city": _active_detailed_city,
		"expanded_cockpit": _active_expanded_cockpit,
		"window_px": get_window().size,
		"fullscreen": get_window().mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN],
		"viewport_px": viewport_size,
		"reflex": str(nvidia.api.get_reflex_status()) if nvidia and nvidia.api.has_method("get_reflex_status") else "",
		"dlss_status": str(nvidia.api.get_dlss_status()) if nvidia else "",
		"reflex_mode": nvidia.reflex_mode() if nvidia else -1,
		"frame_generation_available": nvidia.fg_available if nvidia else false,
		"frame_generation_status": nvidia.fg_status if nvidia else "",
		"hud_px": nvidia.hud_view.size if nvidia else get_window().size,
		"internal_px": measured_sizes.get("internal", Vector2i.ZERO),
		"scale": _target_viewport.scaling_3d_scale,
		"scaling_mode": _target_viewport.scaling_3d_mode,
		"measured_scaling_mode": measured_sizes.get("scaling_mode", -1),
		"msaa": _target_viewport.msaa_3d,
		"screen_space_aa": _target_viewport.screen_space_aa,
		"use_taa": _target_viewport.use_taa,
		"anisotropy": _target_viewport.anisotropic_filtering_level,
		"vsync": vsync,
		"frame_cap": Engine.max_fps,
		"fps": Engine.get_frames_per_second(),
		"gpu_ms": gpu_ms,
	}


func _build_panel() -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.058, 0.075, 0.95)
	style.border_color = Color(0.30, 0.47, 0.50, 0.55)
	style.set_border_width_all(1)
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 11
	style.content_margin_bottom = 11
	add_theme_stylebox_override("panel", style)
	_content = VBoxContainer.new()
	_content.custom_minimum_size.x = 560
	_content.add_theme_constant_override("separation", 6)
	add_child(_content)

	var header := HBoxContainer.new()
	_content.add_child(header)
	var title := _label("Advanced graphics", 21, INK)
	title.name = "AdvancedGraphicsHeading"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_close_button = _button("Close", hide)
	header.add_child(_close_button)
	_device_readout = _label("", 15, ACCENT)
	_content.add_child(_device_readout)
	_appearance_readout = _label("Active city loading   ·   Cockpit loading", 14, INK)
	_content.add_child(_appearance_readout)
	_buffer_readout = _label("", 14, INK)
	_content.add_child(_buffer_readout)
	_quality_readout = _label("", 14, SUBDUED)
	_content.add_child(_quality_readout)
	_measure_readout = _label("", 14, SUBDUED)
	_content.add_child(_measure_readout)
	_content.add_child(HSeparator.new())

	_settings_scroll = ScrollContainer.new()
	_settings_scroll.follow_focus = true
	_settings_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_content.add_child(_settings_scroll)
	_settings_body = VBoxContainer.new()
	_settings_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_body.add_theme_constant_override("separation", 6)
	_settings_scroll.add_child(_settings_body)

	var options := GridContainer.new()
	options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	options.columns = 2
	options.add_theme_constant_override("h_separation", 18)
	options.add_theme_constant_override("v_separation", 7)
	_settings_body.add_child(options)
	options.add_child(_label("Display", 14, SUBDUED))
	output_picker = _picker(Settings.DisplayOutput.MODES.values())
	options.add_child(output_picker)
	options.add_child(_label("Quality preset", 14, SUBDUED))
	var quality_names: Array[String] = []
	for preset_name: String in Settings.QUALITY_PRESETS:
		quality_names.append(preset_name.capitalize())
	quality_picker = _picker(quality_names)
	quality_picker.tooltip_text = "Sets scene effects and rendering defaults. Ultra requests 4× MSAA and adds indirect lighting on Forward+. You can adjust the render settings afterwards."
	quality_picker.item_selected.connect(_quality_changed)
	options.add_child(quality_picker)
	if nvidia:
		options.add_child(_label("NVIDIA DLSS", 14, SUBDUED))
		_dlss = _picker(NvidiaPresentation.MODES)
		options.add_child(_dlss)
		_dlss.item_selected.connect(_on_nvidia_changed)
		if nvidia.fg_available:
			options.add_child(_label("Frame generation · 2×", 14, SUBDUED))
			_generation = CheckButton.new()
			options.add_child(_generation)
			_generation.toggled.connect(_on_nvidia_changed)
	options.add_child(_label("3D scaling method", 14, SUBDUED))
	scale_method_picker = _picker(Settings.SCALE_NAMES.values())
	scale_method_picker.tooltip_text = "Bilinear works on all renderers. FSR 1 and FSR 2 require Forward+."
	scale_method_picker.item_selected.connect(_scale_method_changed)
	options.add_child(scale_method_picker)
	options.add_child(_label("3D render scale", 14, SUBDUED))
	var scale_row := HBoxContainer.new()
	scale_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scale_row.add_theme_constant_override("separation", 8)
	options.add_child(scale_row)
	scale_slider = HSlider.new()
	scale_slider.custom_minimum_size = Vector2(190, 20)
	scale_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scale_slider.min_value = 50
	scale_slider.max_value = 150
	scale_slider.step = 1
	scale_slider.scrollable = false
	scale_slider.focus_mode = Control.FOCUS_ALL
	scale_slider.tooltip_text = "Scales the 3D scene. The cockpit display remains at output resolution."
	scale_slider.value_changed.connect(_scale_changed)
	scale_row.add_child(scale_slider)
	_scale_readout = _label("100%", 14, INK)
	_scale_readout.custom_minimum_size.x = 48
	scale_row.add_child(_scale_readout)

	options.add_child(_label("Light motion blur", 14, SUBDUED))
	var motion_row := HBoxContainer.new()
	motion_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	motion_row.add_theme_constant_override("separation", 8)
	options.add_child(motion_row)
	light_motion_slider = HSlider.new()
	light_motion_slider.custom_minimum_size = Vector2(190, 20)
	light_motion_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	light_motion_slider.min_value = 0
	light_motion_slider.max_value = 100
	light_motion_slider.step = 1
	light_motion_slider.scrollable = false
	light_motion_slider.focus_mode = Control.FOCUS_ALL
	light_motion_slider.tooltip_text = "Streaks bright lights as the camera moves. Zero turns light trails off."
	motion_row.add_child(light_motion_slider)
	_light_motion_readout = _label("", 14, INK)
	_light_motion_readout.custom_minimum_size.x = 48
	motion_row.add_child(_light_motion_readout)
	light_motion_slider.value_changed.connect(_light_motion_changed)
	motion_blur_slider = _lens_slider(options, "Motion blur",
		"Blurs passing scenery in Chase, Cockpit and close orbit. Try 25% for Low, 50% for Medium or 100% for High. Zero turns this off.", true)
	depth_of_field_slider = _lens_slider(options, "Depth of field",
		"Softens the distant background in Chase, Cockpit and close orbit. Zero keeps the full view sharp.")

	options.add_child(_label("MSAA preference" if Settings.directx_msaa_fallback() else "3D antialiasing", 14, SUBDUED))
	msaa_picker = _picker(Settings.MSAA_NAMES)
	msaa_picker.tooltip_text = "Multisample antialiasing of 3D edges. FSR 2 includes temporal antialiasing."
	if Settings.directx_msaa_fallback():
		msaa_picker.tooltip_text = "DirectX 12 uses FXAA for either MSAA level unless temporal AA is active. Your selected sample count is saved for other drivers."
	options.add_child(msaa_picker)
	options.add_child(_label("Anisotropic limit", 14, SUBDUED))
	anisotropy_picker = _picker(Settings.ANISOTROPY_NAMES)
	anisotropy_picker.tooltip_text = "Maximum samples for textures whose materials enable anisotropic filtering."
	options.add_child(anisotropy_picker)
	options.add_child(_label("Vertical sync", 14, SUBDUED))
	vsync_toggle = CheckButton.new()
	vsync_toggle.focus_mode = Control.FOCUS_ALL
	vsync_toggle.add_theme_font_size_override("font_size", 14)
	vsync_toggle.toggled.connect(_vsync_changed)
	options.add_child(vsync_toggle)
	options.add_child(_label("Frame cap", 14, SUBDUED))
	var caps: Array[String] = []
	for cap in Settings.FRAME_CAPS:
		caps.append("Uncapped" if cap == 0 else "%d FPS" % cap)
	cap_picker = _picker(caps)
	options.add_child(cap_picker)
	options.add_child(_label("City appearance", 14, SUBDUED))
	city_picker = _picker(["Original", "Detailed"])
	city_picker.tooltip_text = "Choose the original city or detailed roads, lamps and facades."
	options.add_child(city_picker)
	options.add_child(_label("Cockpit layout", 14, SUBDUED))
	cockpit_picker = _picker(["Original", "Expanded"])
	cockpit_picker.tooltip_text = "The expanded layout includes persistent heading and trim instruments."
	options.add_child(cockpit_picker)
	_settings_body.add_child(HSeparator.new())

	var gpu_row := HBoxContainer.new()
	gpu_row.add_theme_constant_override("separation", 6)
	_settings_body.add_child(gpu_row)
	var gpu_title := _label("GPU on next launch", 14, SUBDUED)
	gpu_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gpu_row.add_child(gpu_title)
	gpu_previous = _button("−", _change_gpu_index.bind(-1))
	gpu_row.add_child(gpu_previous)
	gpu_index_label = _label("Automatic", 14, INK)
	gpu_index_label.custom_minimum_size.x = 86
	gpu_index_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	gpu_row.add_child(gpu_index_label)
	gpu_next = _button("+", _change_gpu_index.bind(1))
	gpu_row.add_child(gpu_next)
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 6)
	_settings_body.add_child(tools)
	var verbose := _button("Copy device-list launch", _copy_device_list_launch)
	verbose.tooltip_text = "Copies a VTX launch command with --verbose. Its startup log lists the engine's GPU indices."
	tools.add_child(verbose)
	var system_settings := _button("Windows graphics settings", _open_windows_settings)
	system_settings.disabled = OS.get_name() != "Windows"
	tools.add_child(system_settings)
	_gpu_note = _label("", 13, SUBDUED)
	_content.add_child(_gpu_note)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	_content.add_child(actions)
	_status = _label("", 14, SUBDUED)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	actions.add_child(_status)
	defaults_button = _button("Defaults", _defaults_or_revert)
	actions.add_child(defaults_button)
	apply_button = _button("Apply", _apply_or_keep)
	actions.add_child(apply_button)
	fit_height(INF)


func _label(value: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


func _button(value: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = value
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_size_override("font_size", 14)
	button.pressed.connect(callback)
	return button


func _picker(options: Array) -> OptionButton:
	var picker := OptionButton.new()
	picker.focus_mode = Control.FOCUS_ALL
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.add_theme_font_size_override("font_size", 14)
	picker.get_popup().add_theme_font_size_override("font_size", 14)
	for option: String in options:
		picker.add_item(option)
	picker.item_selected.connect(_setting_changed)
	return picker


static func _blur_label(level: int) -> String:
	if level <= 0:
		return "Off"
	var band := "Low" if level <= 33 else ("Medium" if level <= 66 else "High")
	return "%s %d%%" % [band, level]


func _lens_slider(options: GridContainer, title: String, hint: String, graded := false) -> HSlider:
	options.add_child(_label(title, 14, SUBDUED))
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)
	options.add_child(row)
	var slider := HSlider.new()
	slider.custom_minimum_size = Vector2(190, 20)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.focus_mode = Control.FOCUS_ALL
	slider.max_value = 100
	slider.step = 1
	slider.scrollable = false
	slider.tooltip_text = hint
	row.add_child(slider)
	var readout := _label("Off", 14, INK)
	readout.name = "Level"
	readout.add_theme_font_override("font", InstrumentStyle.READOUT)
	readout.custom_minimum_size.x = 96 if graded else 48
	row.add_child(readout)
	slider.value_changed.connect(func(level: float) -> void:
		readout.text = _blur_label(int(level)) if graded else _light_motion_label(int(level))
		_setting_changed(level))
	return slider


func _set_lens_level(slider: HSlider, level: int) -> void:
	slider.set_value_no_signal(level)
	(slider.get_node("../Level") as Label).text = _blur_label(level) if slider == motion_blur_slider else _light_motion_label(level)


func _read_controls(values: Dictionary) -> void:
	output_picker.select(Settings.DisplayOutput.MODES.keys().find(values.output))
	quality_picker.select(Settings.QUALITY_PRESETS.keys().find(values.quality))
	scale_method_picker.select(Settings.SCALE_METHODS.keys().find(values.scale_method))
	scale_slider.max_value = Settings.max_scale(values.scale_method)
	scale_slider.set_value_no_signal(values.scale_percent)
	_scale_readout.text = "%d%%" % int(scale_slider.value)
	light_motion_slider.set_value_no_signal(values.light_motion_percent)
	_light_motion_readout.text = _light_motion_label(values.light_motion_percent)
	_set_lens_level(motion_blur_slider, values.motion_blur_percent)
	_set_lens_level(depth_of_field_slider, values.depth_of_field_percent)
	msaa_picker.select(values.msaa)
	anisotropy_picker.select(values.anisotropy)
	vsync_toggle.set_pressed_no_signal(values.vsync)
	vsync_toggle.text = "On" if values.vsync else "Off"
	cap_picker.select(Settings.FRAME_CAPS.find(values.frame_cap))
	city_picker.select(int(values.detailed_city))
	cockpit_picker.select(int(values.expanded_cockpit))
	if nvidia:
		_dlss.select(values.dlss)
		if _generation:
			_generation.set_pressed_no_signal(values.frame_generation)
		_update_nvidia_inputs()
	_draft_gpu_index = values.gpu_index
	_update_gpu_control()


func _update_nvidia_inputs() -> void:
	var enabled := _dlss.selected > 0
	scale_method_picker.disabled = enabled
	scale_slider.editable = not enabled
	msaa_picker.disabled = enabled
	if _generation:
		_generation.disabled = not enabled
		vsync_toggle.disabled = enabled and _generation.button_pressed
		vsync_toggle.text = "Off during generation" if vsync_toggle.disabled else ("On" if vsync_toggle.button_pressed else "Off")
		_generation.text = "Requested" if enabled and _generation.button_pressed else "Off"


func _on_nvidia_changed(value: Variant) -> void:
	_update_nvidia_inputs()
	_setting_changed(value)


func _quality_changed(index: int) -> void:
	var preset: Dictionary = Settings.QUALITY_PRESETS.values()[index]
	scale_method_picker.select(0)
	scale_slider.max_value = Settings.max_scale("bilinear")
	scale_slider.set_value_no_signal(preset.scale_percent)
	msaa_picker.select(preset.msaa)
	anisotropy_picker.select(preset.anisotropy)
	_scale_changed(scale_slider.value)


func _scale_method_changed(index: int) -> void:
	var method: String = Settings.SCALE_METHODS.keys()[index]
	scale_slider.max_value = Settings.max_scale(method)
	_scale_changed(scale_slider.value)


func _scale_changed(value: float) -> void:
	_scale_readout.text = "%d%%" % int(value)
	_setting_changed(value)


static func _light_motion_label(percent: int) -> String:
	return "Off" if percent == 0 else "%d%%" % percent


func _light_motion_changed(value: float) -> void:
	_light_motion_readout.text = _light_motion_label(int(value))
	_setting_changed(value)


func _vsync_changed(enabled: bool) -> void:
	vsync_toggle.text = "On" if enabled else "Off"
	_setting_changed(enabled)


func _setting_changed(_value: Variant) -> void:
	_status.text = "Changes pending · select Apply"
	_status.tooltip_text = ""


func _change_gpu_index(step: int) -> void:
	_draft_gpu_index = maxi(-1, _draft_gpu_index + step)
	_update_gpu_control()
	_setting_changed(_draft_gpu_index)


func _update_gpu_control() -> void:
	gpu_index_label.text = "Automatic" if _draft_gpu_index < 0 else "Device #%d" % _draft_gpu_index
	gpu_previous.disabled = not _gpu_index_supported or _draft_gpu_index < 0
	gpu_next.disabled = not _gpu_index_supported


func _update_gpu_note() -> void:
	var preference := "Automatic" if _saved_gpu_index < 0 else "Device #%d" % _saved_gpu_index
	if _saved_gpu_index == _launch_gpu_index:
		_gpu_note.text = "GPU preference %s   ·   Active GPU shown above" % preference
	else:
		_gpu_note.text = "Saved GPU preference %s   ·   Applies on reopen" % preference


func _defaults_or_revert() -> void:
	if _trial.is_empty():
		_restore_defaults()
	else:
		_revert("Previous graphics settings restored.")


func _apply_or_keep() -> void:
	if _trial.is_empty():
		_apply_controls()
	else:
		_keep()


func _restore_defaults() -> void:
	var defaults := Settings.initial_settings(settings_path)
	# Other drivers cannot start a Vulkan adapter trial. Preserve that preference.
	if not _gpu_index_supported:
		defaults.gpu_index = _confirmed.gpu_index
	_read_controls(defaults)
	_apply_controls()


func _apply_controls() -> void:
	if not is_instance_valid(_target_viewport):
		return
	var settings := {
		"output": Settings.DisplayOutput.MODES.keys()[output_picker.selected],
		"quality": Settings.QUALITY_PRESETS.keys()[quality_picker.selected],
		"scale_percent": int(scale_slider.value),
		"light_motion_percent": int(light_motion_slider.value),
		"motion_blur_percent": int(motion_blur_slider.value),
		"depth_of_field_percent": int(depth_of_field_slider.value),
		"scale_method": Settings.SCALE_METHODS.keys()[scale_method_picker.selected],
		"dlss": _dlss.selected if _dlss else _confirmed.dlss,
		"frame_generation": _generation.button_pressed if _generation else _confirmed.frame_generation,
		"msaa": msaa_picker.selected,
		"anisotropy": anisotropy_picker.selected,
		"vsync": vsync_toggle.button_pressed,
		"frame_cap": Settings.FRAME_CAPS[cap_picker.selected],
		"gpu_index": _draft_gpu_index,
		"detailed_city": city_picker.selected == 1,
		"expanded_cockpit": cockpit_picker.selected == 1,
	}
	if not _trial.is_empty():
		return
	_trial = Settings.validated(settings)
	# A window override or an external fullscreen toggle can leave the saved
	# selection out of sync with the actual window. Allow an explicit reapply.
	var resize: bool = _trial.output != _confirmed.output
	if _trial == _confirmed and DisplayServer.get_name() != "headless":
		var fullscreen := get_window().mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]
		resize = fullscreen != Settings.DisplayOutput.fullscreen_requested(get_window(), _trial.output)
		if not fullscreen and Settings.DisplayOutput.SIZES.has(_trial.output):
			resize = resize or get_window().size != Settings.DisplayOutput.SIZES[_trial.output]
	if _trial == _confirmed and not resize:
		_trial.clear()
		_status.text = "These settings are already saved."
		return
	_deadline_msec = Time.get_ticks_msec() + GPUTrial.SECONDS * 1000
	if _trial.gpu_index != _confirmed.gpu_index:
		if not _gpu_index_supported:
			_revert("Vulkan GPU selection requires the Windows Vulkan renderer.")
			return
		_gpu_trial = GPUTrial.begin(_trial)
		if _gpu_trial.is_empty():
			_revert("Could not start the Vulkan GPU check.")
			return
	if resize:
		_previous_window = Settings.DisplayOutput.snapshot(get_window())
		Settings.DisplayOutput.apply(get_window(), _trial.output)
	_apply_runtime(_trial)
	_show_trial()
	_poll_trial(Time.get_ticks_msec())


func _apply_display(settings: Dictionary) -> void:
	if is_instance_valid(_target_camera):
		_target_camera.set_meta(&"vtx_light_motion", float(settings.light_motion_percent) / 100.0)
		_target_camera.set_meta(&"vtx_motion_blur", float(settings.motion_blur_percent) / 100.0)
		_target_camera.set_meta(&"vtx_depth_of_field", float(settings.depth_of_field_percent) / 100.0)
	if not nvidia:
		Settings.apply(_target_viewport, settings)
		return
	var effective := settings.duplicate()
	var generate: bool = settings.frame_generation and nvidia.fg_available and settings.dlss > 0
	nvidia.apply(0, false)
	if settings.dlss > 0:
		effective.msaa = 0
		effective.scale_method = "bilinear"
		effective.scale_percent = 100
		if generate:
			effective.vsync = false
	Settings.apply(_target_viewport, effective)
	nvidia.apply(settings.dlss, generate, settings.vsync)


func _apply_runtime(settings: Dictionary) -> void:
	var previous_mode := _target_viewport.scaling_3d_mode
	var previous_scale := _target_viewport.scaling_3d_scale
	_apply_display(settings)
	if _probe != null and (previous_mode != _target_viewport.scaling_3d_mode or not is_equal_approx(_target_viewport.scaling_3d_scale, previous_scale)):
		_probe.invalidate()
	appearance_applied.emit(settings.detailed_city, settings.expanded_cockpit)
	_active_quality = settings.quality
	quality_applied.emit(settings.quality)
	_update_effective_values()


func _show_trial() -> void:
	var pending := not _trial.is_empty()
	_settings_scroll.visible = not pending
	if is_instance_valid(_live_preview):
		_fit_display_summary()
	defaults_button.text = "Revert" if pending else "Defaults"
	apply_button.text = "Keep" if pending else "Apply"
	apply_button.disabled = pending and not _gpu_trial.is_empty()
	if pending:
		defaults_button.grab_focus()
	_update_monitoring()


func _poll_trial(now: int) -> void:
	if _trial.is_empty():
		return
	if now >= _deadline_msec:
		_revert("Confirmation expired. Previous settings restored.")
		return
	var left := ceili((_deadline_msec - now) / 1000.0)
	if _gpu_trial.is_empty():
		_status.text = "Keep graphics settings? Reverting in %d s" % left
		return
	if not _gpu_trial.has("verified_device"):
		var state := ConfigFile.new()
		var folder: String = _gpu_trial.directory
		if state.load(folder.path_join("response.cfg")) == OK:
			var device := str(state.get_value("trial", "device", ""))
			if state.get_value("trial", "state", "") != "ready" or device.is_empty():
				_revert("Vulkan GPU check failed. " + device)
				return
			# The engine can fall back to another Vulkan adapter. Read its startup
			# line after the child closes and releases the Windows log handle.
			if OS.is_process_running(_gpu_trial.pid):
				return
			var log_text := FileAccess.get_file_as_string(folder.path_join("device.log"))
			var index := GPUTrial.vulkan_device(log_text)
			if index < 0 or (_trial.gpu_index >= 0 and _trial.gpu_index != index):
				_revert("The requested Vulkan GPU was unavailable. Previous settings restored.")
				return
			_gpu_trial.verified_device = "Vulkan #%d · %s" % [index, device]
			apply_button.disabled = false
		elif not OS.is_process_running(_gpu_trial.pid):
			_revert("Vulkan GPU check stopped. Previous settings restored.")
			return
		else:
			_status.text = "Checking Vulkan GPU… %d s" % left
			return
	_status.text = "%s · Reverting in %d s" % [_gpu_trial.verified_device, left]
	_status.tooltip_text = _status.text


func _keep() -> void:
	var verified_gpu := _gpu_trial.has("verified_device")
	if _trial.is_empty() or (not _gpu_trial.is_empty() and not verified_gpu):
		return
	if Time.get_ticks_msec() >= _deadline_msec:
		_revert("Confirmation expired. Previous settings restored.")
		return
	if Settings.load_settings(settings_path) != _confirmed:
		_confirmed = Settings.load_settings(settings_path)
		_revert("Graphics settings changed in another window. Loaded its confirmed settings.")
		return
	if Settings.save_settings(_trial, settings_path) != OK:
		_revert("Could not save these settings. Previous settings restored.")
		return
	_confirmed = _trial.duplicate()
	_saved_gpu_index = _confirmed.gpu_index
	_finish_trial("Graphics settings saved. GPU choice applies on reopen." if verified_gpu else "Graphics settings saved.")


func _revert(message: String) -> void:
	if _trial.is_empty():
		return
	Settings.DisplayOutput.restore(get_window(), _previous_window)
	_apply_runtime(_confirmed)
	_finish_trial(message)


func _finish_trial(message: String) -> void:
	_previous_window = {}
	_trial = {}
	if not _gpu_trial.is_empty():
		GPUTrial.cleanup(_gpu_trial.directory)
		_gpu_trial = {}
	_read_controls(_confirmed)
	_show_trial()
	_update_gpu_note()
	_status.text = message
	_status.tooltip_text = message


func _copy_device_list_launch() -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.clipboard_set('"%s" --verbose' % OS.get_executable_path())
	_status.text = "Copied verbose launch command. Check the startup log for devices."


func _open_windows_settings() -> void:
	if OS.get_name() == "Windows":
		var result := OS.shell_open("ms-settings:display-advancedgraphics")
		_status.text = "Windows graphics settings opened." if result == OK else "Windows graphics settings could not open."


func _attach_probe(camera: Camera3D) -> void:
	_probe = RenderSizeProbe.new()
	RenderSizeProbe.attach(camera, _probe)


func _update_monitoring() -> void:
	var page_visible := is_visible_in_tree()
	if is_inside_tree() and not page_visible and not _trial.is_empty():
		_revert("Graphics panel closed. Previous settings restored.")
	var should_measure := page_visible and _has_render_device and is_instance_valid(_target_viewport)
	if _monitoring != should_measure:
		_monitoring = should_measure
		if is_instance_valid(_target_viewport):
			RenderingServer.viewport_set_measure_render_time(_target_viewport.get_viewport_rid(), _monitoring)
		if _probe != null:
			_probe.invalidate()
			_probe.enabled = _monitoring
	set_process(page_visible or not _trial.is_empty())
	if page_visible:
		_refresh_elapsed = 0.0
		_update_effective_values()


func _process(delta: float) -> void:
	_poll_trial(Time.get_ticks_msec())
	_refresh_elapsed += delta
	if _refresh_elapsed >= 0.25:
		_refresh_elapsed = 0.0
		_update_effective_values()


func _update_effective_values() -> void:
	var info := effective_settings()
	if info.is_empty():
		return
	var method: String = {"mobile": "Forward Mobile", "forward_plus": "Forward+", "gl_compatibility": "Compatibility"}.get(info.renderer, info.renderer)
	_device_readout.text = "Active GPU %s   ·   %s %s   ·   %s" % [info.adapter, str(info.driver).to_upper(), info.api_version, method]
	var internal: Vector2i = info.internal_px
	var output: Vector2i = info.viewport_px
	var size := "%d×%d" % [internal.x, internal.y] if internal.x > 0 else "—"
	var scale := roundi(float(info.scale) * 100.0)
	var mode: int = info.measured_scaling_mode if info.measured_scaling_mode >= 0 else info.scaling_mode
	var filter: String = Settings.SCALE_NAMES.get(mode, "Unavailable")
	if scale == 100:
		filter = "FSR 2 temporal AA" if mode == Viewport.SCALING_3D_MODE_FSR2 else "Native"
	var window_size: Vector2i = info.window_px
	var window_label := "Fullscreen" if info.fullscreen else "Window"
	_buffer_readout.text = "%s %d×%d   ·   Flight %d×%d\n3D %s   ·   %d%% %s" % [
		window_label, window_size.x, window_size.y, output.x, output.y, size, scale, filter]
	var anisotropy: String = Settings.ANISOTROPY_NAMES[info.anisotropy] if _has_render_device else "unavailable"
	var aa := "MSAA %s" % Settings.MSAA_NAMES[info.msaa]
	if info.screen_space_aa == Viewport.SCREEN_SPACE_AA_FXAA:
		aa = "FXAA"
	elif info.msaa == Viewport.MSAA_DISABLED:
		if mode == Viewport.SCALING_3D_MODE_FSR2:
			aa = "FSR 2 temporal AA"
		elif info.use_taa:
			aa = "TAA"
	if nvidia and nvidia.api.dlss_enabled:
		_buffer_readout.text = "%s %d×%d   ·   Flight %d×%d\nNVIDIA %s" % [
			window_label, window_size.x, window_size.y, output.x, output.y, info.dlss_status]
		aa = nvidia.fg_status if not nvidia.fg_status.is_empty() else "Frame generation off"
	_quality_readout.text = "%s scene   ·   %s   ·   Anisotropic limit %s" % [info.quality.capitalize(), aa, anisotropy]
	if not info.reflex.is_empty():
		_quality_readout.text += "   ·   Reflex " + info.reflex
	if scale_method_picker.selected > 0 and not Settings.fsr_supported():
		_quality_readout.text += "   ·   Saved FSR requires Forward+"
	var gpu_text := "%.2f ms viewport GPU" % info.gpu_ms if float(info.gpu_ms) > 0.0 else "Viewport GPU —"
	var cap_text := "%d FPS cap" % info.frame_cap if info.frame_cap > 0 else "No FPS cap"
	var sync_text: String = {
		DisplayServer.VSYNC_DISABLED: "VSync off", DisplayServer.VSYNC_ENABLED: "VSync on",
		DisplayServer.VSYNC_ADAPTIVE: "VSync adaptive", DisplayServer.VSYNC_MAILBOX: "VSync mailbox",
	}.get(info.vsync, "VSync unavailable")
	_measure_readout.text = "%s   ·   %d engine FPS   ·   %s   ·   %s" % [gpu_text, info.fps, cap_text, sync_text]


func _exit_tree() -> void:
	if not _gpu_trial.is_empty():
		GPUTrial.cleanup(_gpu_trial.directory)
	if _monitoring and is_instance_valid(_target_viewport):
		RenderingServer.viewport_set_measure_render_time(_target_viewport.get_viewport_rid(), false)
	if _probe != null:
		_probe.enabled = false
