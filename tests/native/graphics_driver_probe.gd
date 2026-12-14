extends SceneTree
## Runs offline on D3D12 and Vulkan. Never persists the owner's graphics preferences.

const Settings = preload("res://graphics/graphics_settings.gd")
const Presentation = preload("res://graphics/nvidia_presentation.gd")
var checks := 0
var failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)


func _run() -> void:
	var scene := SubViewport.new()
	root.add_child(scene)
	var driver := RenderingServer.get_current_rendering_driver_name().to_lower()
	var dx := driver == "d3d12"
	var prefs := Settings.DEFAULTS.duplicate()
	prefs.dlss = 2
	prefs.frame_generation = true
	prefs.gpu_index = 3
	var validated := Settings.validated(prefs)
	_check(validated == prefs, "preserve user profile")
	_check(not Settings.validated({"dlss": 0, "frame_generation": true}).frame_generation, "no SR")
	_check(Settings.validated({"dlss": 7}).dlss == 0, "invalid mode")
	_check(not Settings.validated({"dlss": 2, "frame_generation": "true"}).frame_generation, "invalid FG")
	_check(Settings.directx_msaa_fallback() == dx, "driver guard")
	for choice in [[1,"bilinear"], [0,"bilinear"], [2,"bilinear"], [2,"fsr2"], [1,"bilinear"]]:
		prefs.msaa = choice[0]
		prefs.scale_method = choice[1]
		var before := prefs.duplicate()
		Settings.apply(scene, prefs)
		var temporal: bool = choice[1] == "fsr2" and Settings.fsr_supported()
		_check(prefs == before, "render path changed preference")
		_check(scene.msaa_3d == (0 if dx else int(choice[0])), "sample count " + str(choice))
		var fxaa: bool = dx and int(choice[0]) > 0 and not temporal
		_check((scene.screen_space_aa == Viewport.SCREEN_SPACE_AA_FXAA) == fxaa, "fallback " + str(choice))
	_check(not Presentation.available() or driver == "vulkan", "Vulkan only")
	print(JSON.stringify({"driver": driver, "checks": checks, "failures": failures}))
	scene.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
