extends SceneTree
## Check the presentation state machine against controlled driver replies.
## Run headless with no extension, renderer, game session, or display changes.

class HudFixture extends "res://graphics/nvidia_presentation.gd":
	func _ready() -> void:
		_setup_hud()


class Driver extends RefCounted:
	var frame_generation := 0
	var dlss_enabled := false
	var dlss_quality := 0
	var mfg_multiplier := 0
	var active := true
	var recomposing := true
	var presents := 2
	var status_calls := 0

	func is_dlss_active() -> bool: return active
	func reset_dlss_history() -> void: pass
	func set_hudless_source(_source: RID) -> void: pass
	func set_ui_layer(_layer: RID) -> void: pass
	func is_frame_generation_recomposing() -> bool: return recomposing

	func get_status() -> Dictionary:
		status_calls += 1
		return {"upscaling": {"frame_generation": {"num_frames_presented": presents}}}


var driver := Driver.new()
var hud := HudFixture.new()
var failures: Array[String] = []
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)


func _frames(count: int, recomposing := true, presents := 2) -> void:
	driver.recomposing = recomposing
	driver.presents = presents
	for frame in count:
		if hud.is_processing():
			hud._process(1.0 / 60.0)


func _run() -> void:
	if DisplayServer.get_name() != "headless" or RenderingServer.get_rendering_device() != null:
		push_error("Use --headless for the simulated driver probe.")
		quit(1)
		return
	# A headless root reports MODE_MINIMIZED. An embedded viewport is windowed.
	root.gui_embed_subwindows = true
	var window := Window.new()
	root.add_child(window)
	window.add_child(hud)
	hud.api = driver
	hud.fg_available = true
	hud.apply(1, true)
	window.disable_3d = true
	_frames(hud.SAMPLE_COUNT * 2, false, 0)
	_check(driver.frame_generation == 1 and driver.status_calls == 0, "loading excluded")
	window.disable_3d = false
	_frames(hud.SAMPLE_COUNT)
	_check(hud._verified and hud.fg_status == "2× frame generation", "initial delivery")
	driver.status_calls = 0
	_frames(hud.SAMPLE_COUNT * 2)
	_check(hud._verified and driver.status_calls > 0 and driver.status_calls < 12, "infrequent recheck")
	_frames(1, false, 1)
	_check(not hud._verified and hud.fg_status == "Checking frame presentation", "stop claiming delivery")
	_check(hud.self_modulate.a == 1.0 and driver.frame_generation == 1, "show HUD during interruption")
	_frames(hud.SAMPLE_COUNT - 2)
	_frames(1, false, 1)
	_check(not hud._verified and driver.frame_generation == 1, "tolerate one missed composition at the boundary")
	_frames(1)
	_check(hud._verified and hud.self_modulate.a == 0.0, "recover after brief interruption")
	_frames(hud.SAMPLE_COUNT * 2, false, 1)
	_check(driver.frame_generation == 0 and not hud.is_processing(), "sustained loss of recomposition")
	_check(hud.fg_status.begins_with("Frame generation off") and hud.self_modulate.a == 1.0, "visible fallback")
	hud.apply(1, true)
	_frames(hud.SAMPLE_COUNT)
	_frames(hud.SAMPLE_COUNT * 2, true, 1)
	_check(driver.frame_generation == 0 and not hud.is_processing(), "recomposition without additional presents")
	_check(hud.fg_status.contains("90 presents in 90 samples") and hud.self_modulate.a == 1.0, "single-present fallback")
	hud.apply(1, true)
	_frames(hud.SAMPLE_COUNT)
	window.disable_3d = true
	_frames(hud.SAMPLE_COUNT * 2, false, 0)
	_check(not hud._verified and hud.fg_status == "Checking frame presentation", "loading resets status")
	window.disable_3d = false
	_frames(hud.SAMPLE_COUNT)
	_check(hud._verified, "verify again after loading")
	driver.active = false
	_frames(hud.SAMPLE_COUNT)
	_check(driver.frame_generation == 0 and hud.fg_status.contains("DLSS inactive"), "DLSS inactive")
	driver.active = true
	hud.apply(1, true)
	_frames(hud.SAMPLE_COUNT, true, 1)
	_check(driver.frame_generation == 0 and not hud._verified, "failed startup")
	hud.apply(0, false)
	_check(not hud.is_processing() and hud.fg_status.is_empty() and not driver.dlss_enabled, "turn off")
	print(JSON.stringify({"simulated_driver": true, "checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
