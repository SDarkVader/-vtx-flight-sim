extends SceneTree
## Exercise Options without creating a GPU, connection or game session.
const Settings = preload("res://graphics/graphics_settings.gd")
const Options = preload("res://graphics/advanced_graphics.gd")

class SimulatedNvidia extends "res://graphics/nvidia_presentation.gd":
	var dlss_enabled := false

	func _ready() -> void:
		_setup_hud()
		api = self

	func apply(mode: int, _requested: bool, _saved_vsync := false) -> void:
		dlss_enabled = mode > 0

	func get_dlss_status() -> String:
		return "simulated"

	func _exit_tree() -> void:
		api = null


var scene := SubViewport.new()
var camera := Camera3D.new()
var path := "user://motion-probe-%d.cfg" % OS.get_process_id()
var panel: Options
var failures: Array[String] = []
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)


func _open(nvidia: SimulatedNvidia = null) -> void:
	panel = Options.new()
	panel.settings_path = path
	panel.nvidia = nvidia
	root.add_child(panel)
	panel.configure(scene, camera)
	panel.show()


func _motion() -> float:
	return camera.get_meta(&"vtx_light_motion", -1.0)


func _run() -> void:
	if DisplayServer.get_name() != "headless" or RenderingServer.get_rendering_device() != null:
		push_error("Use --headless for the graphics motion probe.")
		quit(1)
		return
	root.add_child(scene)
	scene.add_child(camera)
	_check(Settings.validated({}).light_motion_percent == 25, "old settings default")
	for pair in [[-2, 0], [1, 1], [101, 100], ["0", 25], [false, 25], [42.0, 25]]:
		_check(Settings.validated({"light_motion_percent": pair[0]}).light_motion_percent == pair[1], "validate " + str(pair[0]))
	var legacy := ConfigFile.new()
	legacy.set_value("graphics", "gpu_index", 1)
	legacy.set_value("graphics", "frame_cap", 30)
	_check(legacy.save(path) == OK, "write isolated old profile")
	_open()
	var slider := panel.light_motion_slider
	var scene_motion := panel.motion_blur_slider
	var focus := panel.depth_of_field_slider
	_check(scene_motion.value == 0 and focus.value == 0, "new effects default off")
	var level_readout := scene_motion.get_node("../Level") as Label
	for pair in [
		[0, "Off"], [25, "Low 25%"], [33, "Low 33%"], [34, "Medium 34%"],
		[50, "Medium 50%"], [66, "Medium 66%"], [67, "High 67%"], [100, "High 100%"]
	]:
		scene_motion.value = pair[0]
		_check(level_readout.text == pair[1], "scene blur readout " + str(pair[0]))
	scene_motion.value = 0
	_check(scene_motion.step == 1 and focus.step == 1, "independent fine levels")
	_check(slider.min_value == 0 and slider.max_value == 100 and slider.step == 1, "slider range")
	_check(_motion() == 0.25 and slider.value == 25 and panel._light_motion_readout.text == "25%", "load old profile")
	slider.value = 0
	_check(_motion() == 0.25 and panel._light_motion_readout.text == "Off", "draft only")
	panel._apply_or_keep()
	_check(_motion() == 0.0 and Settings.load_settings(path).light_motion_percent == 25, "trial only")
	panel._defaults_or_revert()
	_check(_motion() == 0.25 and slider.value == 25, "revert")
	slider.value = 100
	panel._apply_or_keep()
	_check(_motion() == 1.0 and panel._light_motion_readout.text == "100%", "full effect")
	panel._poll_trial(panel._deadline_msec + 1)
	_check(_motion() == 0.25 and slider.value == 25, "expired trial")
	slider.value = 61
	scene_motion.value = 29
	focus.value = 42
	panel._apply_or_keep()
	_check(is_equal_approx(camera.get_meta("vtx_motion_blur"), .29) and is_equal_approx(camera.get_meta("vtx_depth_of_field"), .42), "separate trial amounts")
	panel._apply_or_keep()
	_check(Settings.load_settings(path).light_motion_percent == 61, "keep")
	panel.free()
	camera.remove_meta(&"vtx_light_motion")
	var simulated := SimulatedNvidia.new()
	root.add_child(simulated)
	_open(simulated)
	_check(is_equal_approx(_motion(), 0.61) and panel.light_motion_slider.value == 61, "reopen")
	_check((panel.motion_blur_slider.get_node("../Level") as Label).text == "Low 29%", "restored blur readout")
	_check(panel.motion_blur_slider.value == 29 and panel.depth_of_field_slider.value == 42, "recall lens levels")
	panel._dlss.select(1)
	panel._dlss.item_selected.emit(1)
	panel.light_motion_slider.value = 0
	panel._apply_or_keep()
	_check(simulated.dlss_enabled and panel.light_motion_slider.editable and _motion() == 0.0, "independent of DLSS")
	panel._apply_or_keep()
	_check(Settings.load_settings(path).light_motion_percent == 0, "persist Off")
	_check(Settings.load_settings(path).motion_blur_percent == 29 and Settings.load_settings(path).depth_of_field_percent == 42, "light trails independent")
	panel._defaults_or_revert()
	_check(not panel._gpu_index_supported and panel._trial.get("gpu_index") == 1, "retain unavailable adapter preference")
	_check(_motion() == 0.25 and Engine.max_fps == 0, "defaults still reset motion and cap")
	panel._apply_or_keep()
	var saved := Settings.load_settings(path)
	_check(saved.motion_blur_percent == 0 and saved.depth_of_field_percent == 0, "restore defaults")
	_check(saved.light_motion_percent == 25 and saved.gpu_index == 1 and saved.frame_cap == 0, "keep other defaults")
	panel.free()
	simulated.free()
	DirAccess.remove_absolute(path)
	print(JSON.stringify({"checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
