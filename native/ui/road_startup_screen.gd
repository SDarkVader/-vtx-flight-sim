extends CanvasLayer
## Cover the first scene while the actual flight viewport renders behind it.

signal ready_to_reveal(receipt: Dictionary)
signal close_requested

const SETTLED_DRAWS := 8
const ARTWORK_PATH := "res://ui/vtx_loading_brand.jpg"
const INK := Color("#e8f0ee")
const AMBER := Color("#f5a051")

var _phase := Label.new()
var _progress := ProgressBar.new()
var _close := Button.new()
var _flight_viewport: Viewport
var _scene_ready: Callable
var _tracking := false
var failed := false
var _pipeline_counts := PackedInt64Array()
var _settled_draws := 0
var _settled_frame_intervals_msec: Array[int] = []
var _first_scene_draw_msec := 0
var _last_scene_draw_msec := -1


func _ready() -> void:
	name = "VTXLoadingScreen"
	layer = 100
	var backdrop := ColorRect.new()
	backdrop.name = "LoadingBackdrop"
	backdrop.color = Color.BLACK
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var artwork := TextureRect.new()
	artwork.name = "VTXLoadingArtwork"
	artwork.mouse_filter = Control.MOUSE_FILTER_IGNORE
	artwork.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	artwork.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if ResourceLoader.exists(ARTWORK_PATH, "Texture2D"):
		artwork.texture = load(ARTWORK_PATH) as Texture2D
	backdrop.add_child(artwork)
	artwork.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	artwork.offset_left = 24.0
	artwork.offset_top = 18.0
	artwork.offset_right = -24.0
	artwork.offset_bottom = -124.0
	if artwork.texture == null:
		var brand := Label.new()
		brand.text = "VTX"
		brand.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		brand.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		brand.add_theme_color_override("font_color", AMBER)
		brand.add_theme_font_size_override("font_size", 58)
		artwork.add_child(brand)
		brand.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var messages := VBoxContainer.new()
	messages.add_theme_constant_override("separation", 8)
	backdrop.add_child(messages)
	messages.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	messages.offset_left = 24.0
	messages.offset_right = -24.0
	messages.offset_bottom = -22.0
	messages.offset_top = -106.0
	messages.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_phase.add_theme_color_override("font_color", INK)
	_phase.add_theme_font_size_override("font_size", 17)
	_phase.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_phase.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_phase.text = "Starting VTX simulator"
	messages.add_child(_phase)
	_progress.custom_minimum_size = Vector2(232.0, 4.0)
	_progress.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_progress.show_percentage = false
	_progress.indeterminate = true
	var track := StyleBoxFlat.new()
	track.bg_color = Color("#282725")
	var fill := StyleBoxFlat.new()
	fill.bg_color = AMBER
	_progress.add_theme_stylebox_override("background", track)
	_progress.add_theme_stylebox_override("fill", fill)
	messages.add_child(_progress)
	_close.text = "Cancel loading"
	_close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_close.pressed.connect(close_requested.emit)
	messages.add_child(_close)


func watch_scene(flight_viewport: Viewport, scene_ready: Callable) -> void:
	_flight_viewport = flight_viewport
	_scene_ready = scene_ready
	RenderingServer.frame_post_draw.connect(_observe_draw)


func set_phase(message: String) -> void:
	if not failed:
		_phase.text = message


func show_failure(message: String) -> void:
	failed = true
	stop_watching()
	_phase.add_theme_color_override("font_color", AMBER)
	_phase.text = message
	_progress.hide()
	_close.text = "Close VTX"


func stop_watching() -> void:
	if RenderingServer.frame_post_draw.is_connected(_observe_draw):
		RenderingServer.frame_post_draw.disconnect(_observe_draw)


func _observe_draw() -> void:
	if failed or not is_instance_valid(_flight_viewport) or not _scene_ready.is_valid():
		return
	var draw_calls := _flight_viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
	if not _scene_ready.call() or draw_calls <= 0:
		_settled_draws = 0
		_settled_frame_intervals_msec.clear()
		_last_scene_draw_msec = -1
		return
	var now := Time.get_ticks_msec()
	var previous := _last_scene_draw_msec
	_last_scene_draw_msec = now
	if not _tracking:
		_tracking = true
		_first_scene_draw_msec = now
		_phase.text = "Preparing flight graphics"
	var counts := PackedInt64Array([
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION),
	])
	if counts != _pipeline_counts:
		_pipeline_counts = counts
		_settled_draws = 0
		_settled_frame_intervals_msec.clear()
		return
	_settled_draws += 1
	if previous >= 0:
		_settled_frame_intervals_msec.append(now - previous)
	if _settled_draws < SETTLED_DRAWS:
		return
	stop_watching()
	ready_to_reveal.emit({
		"renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"adapter_api_version": RenderingServer.get_video_adapter_api_version(),
		"visible_3d_draw_calls": draw_calls,
		"steady_draw_frames": _settled_draws,
		"steady_frame_intervals_msec": _settled_frame_intervals_msec.duplicate(),
		"rendering_device_available": RenderingServer.get_rendering_device() != null,
		"steady_pipeline_counts": {
			"canvas": counts[0], "mesh": counts[1], "surface": counts[2],
			"draw": counts[3], "specialization": counts[4],
		},
		"first_scene_draw_to_reveal_msec": now - _first_scene_draw_msec,
	})
