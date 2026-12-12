extends SceneTree
## Exercise the optional root-camera HUD without loading or changing the NVIDIA plugin.
const LOGICAL := Vector2(1920, 1080)
const RenderSize = preload("res://graphics/render_size_probe.gd")

class HudFixture extends "res://graphics/nvidia_presentation.gd":
	func _ready() -> void:
		_setup_hud()


class InactiveDriver extends RefCounted:
	var frame_generation := 0
	var dlss_enabled := false
	var dlss_quality := 0
	var mfg_multiplier := 0
	func is_dlss_active() -> bool: return false
	func reset_dlss_history() -> void: pass
	func set_hudless_source(_source: RID) -> void: pass
	func set_ui_layer(_layer: RID) -> void: pass


var hud := HudFixture.new()
var button := Button.new()
var clicks := 0
var failures: Array[String] = []
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)


func _run() -> void:
	if RenderingServer.get_rendering_device() == null or root.mode != Window.MODE_WINDOWED:
		push_error("Use a windowed Forward+ Vulkan fixture")
		quit(1)
		return
	root.borderless = true
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	var probe := RenderSize.new()
	RenderSize.attach(camera, probe)
	probe.enabled = true
	root.add_child(hud)
	var layer := CanvasLayer.new()
	hud.hud_view.add_child(layer)
	layer.add_child(button)
	button.text = "Instruments"
	button.size = Vector2(150, 56)
	button.position = Vector2(1632, 922)
	button.pressed.connect(func(): clicks += 1)
	for requested in [Vector2i(1920, 1080), Vector2i(3840, 2160), Vector2i(2560, 1440),
			Vector2i(2560, 1600), Vector2i(2560, 1080), Vector2i(1920, 1080)]:
		root.size = requested
		probe.invalidate()
		for frame in 5:
			await RenderingServer.frame_post_draw
		var client := DisplayServer.window_get_size(root.get_window_id())
		var ratio := minf(requested.x / LOGICAL.x, requested.y / LOGICAL.y)
		var pixels := (LOGICAL * ratio).round()
		var margin := (Vector2(requested) - pixels) / 2
		var label := str(requested)
		var texture := hud.hud_view.get_texture()
		var target: Vector2i = probe.snapshot().output
		var image := texture.get_image()
		print("client=", client, " camera=", target, " logical=", hud.hud_view.get_visible_rect().size, " texture=", image.get_size(), " margin=", margin)
		_check(client == requested and root.mode == Window.MODE_WINDOWED, label + " window")
		_check(hud.hud_view.get_visible_rect().size == LOGICAL, label + " HUD canvas")
		_check(texture.get_size() == pixels, label + " HUD pixels")
		_check(image.get_size() == target and target == Vector2i(pixels), label + " root target")
		_check(image.get_pixelv(Vector2i((button.position + Vector2(10, 10)) * ratio)).a > 0.1, label + " physical button")
		var center := margin + button.get_global_rect().get_center() * ratio
		var before := clicks
		_click(center)
		_check(clicks == before + 1, label + " hit")
		_click(center - Vector2(0, 50) * ratio)
		_check(clicks == before + 1, label + " miss")
	probe.enabled = false
	hud.api = InactiveDriver.new()
	hud.fg_available = true
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	hud.apply(1, true, true)
	root.disable_3d = true
	for i in hud.SAMPLE_COUNT:
		hud._process(0.01)
	_check(hud.api.frame_generation == 1, "loading screen preserves request")
	root.disable_3d = false
	for i in hud.SAMPLE_COUNT:
		hud._process(0.01)
	_check(hud.api.frame_generation == 0 and not hud.is_processing(), "inactive DLSS releases FG")
	_check(DisplayServer.window_get_vsync_mode() == DisplayServer.VSYNC_ENABLED, "inactive DLSS restores VSync")
	print(JSON.stringify({"checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)


func _click(client: Vector2) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = client
		event.global_position = client
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, false)
