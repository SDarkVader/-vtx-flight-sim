extends SubViewportContainer
## Optional Vulkan path. The NVIDIA extension processes the root 3D render target.
## Keeping the interactive HUD at output resolution also keeps its text out of DLSS.

const SINGLETON := "LatencyUpscaling"
const MODES := ["Off", "DLAA", "Quality", "Balanced", "Performance", "Ultra Performance"]
const SAMPLE_COUNT := 90
const RECHECK_INTERVAL := 30

var hud_view := SubViewport.new()
var api: Object
var fg_available := false
var fg_status := ""
var _restore_vsync := false
var _samples := 0
var _presented := 0
var _verified := false
var _inactive := 0


static func available() -> bool:
	if RenderingServer.get_current_rendering_driver_name().to_lower() != "vulkan" \
			or RenderingServer.get_current_rendering_method() != "forward_plus" or not Engine.has_singleton(SINGLETON):
		return false
	var extension := Engine.get_singleton(SINGLETON)
	return extension.has_method("is_dlss_supported") and extension.has_method("is_frame_generation_recomposing") \
		and extension.is_dlss_supported()


func _ready() -> void:
	api = Engine.get_singleton(SINGLETON)
	api.frame_generation = 0
	api.dlss_enabled = false
	fg_available = api.get_status().upscaling.frame_generation.available
	_setup_hud()


func reflex_mode() -> int:
	# LatencyUpscaling defaults to On (1). Preserve any explicit plugin setting.
	return int(api.get_reflex_mode()) if is_instance_valid(api) and api.has_method("get_reflex_mode") else -1


func _setup_hud() -> void:
	name = "FlightPresentation"
	# This viewport is composited one-to-one at the output pixel size.
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_PASS
	hud_view.name = "FlightInstruments"
	hud_view.disable_3d = true
	hud_view.transparent_bg = true
	hud_view.handle_input_locally = false
	hud_view.gui_embed_subwindows = true
	hud_view.size_2d_override_stretch = true
	add_child(hud_view)
	hud_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	get_window().size_changed.connect(_fit_hud, CONNECT_DEFERRED)
	_fit_hud()
	set_process(false)


func _fit_hud() -> void:
	if not is_inside_tree() or get_window().mode == Window.MODE_MINIMIZED:
		return
	# Match the root camera's physical target inside any letterboxing. Keep
	# instruments and pointer events in the original logical canvas.
	var viewport := get_viewport()
	var logical := viewport.get_visible_rect().size
	var pixels := (viewport.get_final_transform() * Rect2(Vector2.ZERO, logical)).size.round()
	if pixels.x < 2 or pixels.y < 2:
		return
	hud_view.size_2d_override = Vector2i(logical.round())
	hud_view.oversampling_override = maxf(1.0, pixels.x / logical.x)
	size = pixels
	scale = logical / pixels


func apply(mode: int, request_fg: bool, saved_vsync := false) -> void:
	api.frame_generation = 0
	var requested := request_fg and mode > 0 and fg_available
	_restore_vsync = saved_vsync and requested
	_inactive = 0
	_reset_verification(requested)
	if mode > 0:
		api.dlss_quality = mode
	api.dlss_enabled = mode > 0
	api.reset_dlss_history()
	if requested:
		api.mfg_multiplier = 2
		api.frame_generation = 1
	else:
		_release_layers()
	set_process(requested)


func _reset_verification(requested := true) -> void:
	_samples = 0
	_presented = 0
	_verified = false
	fg_status = "Checking frame presentation" if requested else ""


func _process(_delta: float) -> void:
	if get_window().mode == Window.MODE_MINIMIZED:
		return
	if get_viewport().disable_3d or not api.is_dlss_active():
		_reset_verification()
		# A loading screen can hold 3D indefinitely. Only count playable frames.
		if get_viewport().disable_3d:
			_inactive = 0
		else:
			_inactive += 1
			if _inactive >= SAMPLE_COUNT:
				_stop_generation("DLSS inactive")
		self_modulate.a = 1.0
		return
	_inactive = 0
	api.set_hudless_source(get_viewport().get_texture().get_rid())
	api.set_ui_layer(hud_view.get_texture().get_rid())
	var recomposing: bool = api.is_frame_generation_recomposing()
	self_modulate.a = 0.0 if recomposing else 1.0
	# Recomposition can drop or stop producing extra presents while DLSS stays
	# active. Poll the full status sparingly once verified. A suspect frame
	# starts a fresh sample window so a brief interruption can recover.
	if _verified:
		_samples += 1
		if recomposing and _samples < RECHECK_INTERVAL:
			return
		_samples = 0
	var presents := int(api.get_status().upscaling.frame_generation.num_frames_presented) if recomposing else 0
	if _verified:
		if presents >= 2:
			return
		_reset_verification()
	_samples += 1
	_presented += presents
	if _samples < SAMPLE_COUNT:
		return
	# eOk by itself does not establish delivery of interpolated frames.
	if _presented >= _samples * 1.5:
		# A single missed composition at the boundary should not fail a good window.
		if not recomposing:
			return
		_verified = true
		_samples = 0
		_presented = 0
		fg_status = "2× frame generation"
	elif not recomposing:
		_stop_generation("Recomposition unavailable")
	else:
		_stop_generation("%d presents in %d samples" % [_presented, _samples])


func _stop_generation(reason: String) -> void:
	api.frame_generation = 0
	fg_status = "Frame generation off · " + reason
	_release_layers()
	if _restore_vsync:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED, get_window().get_window_id())
	set_process(false)


func _release_layers() -> void:
	self_modulate.a = 1.0
	api.set_hudless_source(RID())
	api.set_ui_layer(RID())


func _exit_tree() -> void:
	if is_instance_valid(api):
		api.frame_generation = 0
		_release_layers()
		api.dlss_enabled = false
