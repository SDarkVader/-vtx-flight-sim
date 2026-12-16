extends RefCounted
## Local VTX rendering settings. Adapter choice is a startup argument.

const DisplayOutput = preload("res://graphics/display_output.gd")
const PATH := "user://graphics_settings.cfg"
const RESTART_MARKER := "--vtx-saved-gpu"
const QUALITY_PRESETS := {
	"low": {"scale_percent": 67, "msaa": 0, "anisotropy": 1},
	"medium": {"scale_percent": 85, "msaa": 1, "anisotropy": 3},
	"high": {"scale_percent": 100, "msaa": 1, "anisotropy": 4},
	"ultra": {"scale_percent": 100, "msaa": 2, "anisotropy": 4},
}
const DEFAULTS := {
	"output": "window",
	"quality": "high", "scale_percent": QUALITY_PRESETS.high.scale_percent, "scale_method": "bilinear",
	"dlss": 0, "frame_generation": false, "light_motion_percent": 25,
	"motion_blur_percent": 0, "depth_of_field_percent": 0,
	"msaa": QUALITY_PRESETS.high.msaa, "anisotropy": QUALITY_PRESETS.high.anisotropy,
	"vsync": true, "frame_cap": 0, "gpu_index": -1, "detailed_city": true, "expanded_cockpit": false,
}
const SCALE_METHODS := {
	"bilinear": Viewport.SCALING_3D_MODE_BILINEAR,
	"fsr1": Viewport.SCALING_3D_MODE_FSR,
	"fsr2": Viewport.SCALING_3D_MODE_FSR2,
}
const SCALE_NAMES := {
	Viewport.SCALING_3D_MODE_BILINEAR: "Bilinear",
	Viewport.SCALING_3D_MODE_FSR: "FSR 1",
	Viewport.SCALING_3D_MODE_FSR2: "FSR 2",
}
const FRAME_CAPS := [0, 30, 45, 60, 75, 90, 120, 144, 165, 240]
const MSAA_NAMES := ["Off", "2×", "4×"]
const ANISOTROPY_NAMES := ["Off", "2×", "4×", "8×", "16×"]


static func initial_settings(path := PATH) -> Dictionary:
	var values := DEFAULTS.duplicate()
	# Only the owner's isolated RTX export opts into this first-run profile.
	if path == PATH and ProjectSettings.get_setting("vtx/local_rtx_test", false):
		values.merge(QUALITY_PRESETS.ultra, true)
		values.quality = "ultra"
		values.output = "desktop"
		values.detailed_city = true
		values.expanded_cockpit = true
		values.dlss = 1 # DLAA at native resolution on a supported Vulkan device.
	return values


static func load_settings(path := PATH) -> Dictionary:
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return initial_settings(path)
	var values := DEFAULTS.duplicate()
	for key in values:
		values[key] = config.get_value("graphics", key, values[key])
	return validated(values)


static func validated(values: Dictionary) -> Dictionary:
	var config := DEFAULTS.duplicate()
	var output: Variant = values.get("output")
	if output is String and DisplayOutput.MODES.has(output):
		config.output = output
	var quality: Variant = values.get("quality")
	if quality is String and QUALITY_PRESETS.has(quality):
		config.quality = quality
	var method: Variant = values.get("scale_method")
	if method is String and SCALE_METHODS.has(method):
		config.scale_method = method
	var scale: Variant = values.get("scale_percent")
	if scale is int:
		config.scale_percent = clampi(scale, 50, max_scale(config.scale_method))
	var dlss: Variant = values.get("dlss")
	if dlss is int and dlss >= 0 and dlss <= 5:
		config.dlss = dlss
	var generation: Variant = values.get("frame_generation")
	if generation is bool and config.dlss > 0:
		config.frame_generation = generation
	for key: String in ["light_motion_percent", "motion_blur_percent", "depth_of_field_percent"]:
		var strength: Variant = values.get(key)
		if strength is int:
			config[key] = clampi(strength, 0, 100)
	var msaa: Variant = values.get("msaa")
	if msaa is int and msaa >= 0 and msaa < MSAA_NAMES.size():
		config.msaa = msaa
	var anisotropy: Variant = values.get("anisotropy")
	if anisotropy is int and anisotropy >= 0 and anisotropy < ANISOTROPY_NAMES.size():
		config.anisotropy = anisotropy
	var vsync: Variant = values.get("vsync")
	if vsync is bool:
		config.vsync = vsync
	var cap: Variant = values.get("frame_cap")
	if cap is int and FRAME_CAPS.has(cap):
		config.frame_cap = cap
	var device: Variant = values.get("gpu_index")
	if device is int and device >= -1:
		config.gpu_index = device
	for option: String in ["detailed_city", "expanded_cockpit"]:
		var choice: Variant = values.get(option)
		if choice is bool:
			config[option] = choice
	return config


static func save_settings(values: Dictionary, path := PATH) -> Error:
	var config := ConfigFile.new()
	var normalized := validated(values)
	for key in normalized:
		config.set_value("graphics", key, normalized[key])
	var temporary := "%s.%d.tmp" % [path, OS.get_process_id()]
	var result := config.save(temporary)
	if result == OK:
		result = DirAccess.rename_absolute(temporary, path)
	if result != OK and FileAccess.file_exists(temporary):
		DirAccess.remove_absolute(temporary)
	return result


static func fsr_supported() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus" and RenderingServer.get_rendering_device() != null


static func max_scale(method: String) -> int:
	return 150 if method == "bilinear" else 100


static func directx_msaa_fallback() -> bool:
	return RenderingServer.get_current_rendering_driver_name().to_lower() == "d3d12"


static func apply(viewport: Viewport, values: Dictionary) -> void:
	var settings := validated(values)
	var mode: Viewport.Scaling3DMode = SCALE_METHODS[settings.scale_method] if fsr_supported() else Viewport.SCALING_3D_MODE_BILINEAR
	if mode == Viewport.SCALING_3D_MODE_BILINEAR:
		viewport.scaling_3d_mode = mode
	viewport.scaling_3d_scale = float(settings.scale_percent) / 100.0
	if mode != Viewport.SCALING_3D_MODE_BILINEAR:
		viewport.scaling_3d_mode = mode
	# Multisampled D3D12 resolves leave black patches on the city and terrain.
	# Keep the requested sample count in the profile for other drivers.
	if directx_msaa_fallback():
		viewport.msaa_3d = Viewport.MSAA_DISABLED
		var temporal := viewport.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2 or viewport.use_taa
		var use_fxaa := int(settings.msaa) != Viewport.MSAA_DISABLED and not temporal
		viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if use_fxaa else Viewport.SCREEN_SPACE_AA_DISABLED
	else:
		viewport.msaa_3d = settings.msaa
	viewport.anisotropic_filtering_level = settings.anisotropy
	if DisplayServer.get_name() != "headless":
		var vsync := DisplayServer.VSYNC_ENABLED if settings.vsync else DisplayServer.VSYNC_DISABLED
		DisplayServer.window_set_vsync_mode(vsync, viewport.get_window().get_window_id())
	Engine.max_fps = settings.frame_cap


static func apply_saved_adapter() -> bool:
	if OS.get_name() != "Windows" or OS.has_feature("editor") or DisplayServer.get_name() == "headless":
		return false
	var user_arguments := OS.get_cmdline_user_args()
	if not user_arguments.is_empty() or not OS.get_cmdline_args().is_empty():
		return false
	var method := RenderingServer.get_current_rendering_method()
	if method != "mobile" and method != "forward_plus":
		return false
	var index: int = load_settings().gpu_index
	if index < 0 or not is_plain_windows_launch():
		return false
	OS.set_restart_on_exit(true, PackedStringArray(["--gpu-index", str(index), "--", RESTART_MARKER]))
	return true


static func is_plain_windows_launch() -> bool:
	# Godot removes handled engine flags from OS.get_cmdline_args(). Check this
	# process only, and leave explicit Windows invocations as authored.
	var windows := OS.get_environment("SystemRoot")
	if windows.is_empty():
		return false
	var powershell := windows.path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	if not FileAccess.file_exists(powershell):
		return false
	var query := "$p=Get-CimInstance Win32_Process -Filter 'ProcessId = %d' -OperationTimeoutSec 2 -ErrorAction SilentlyContinue; if ($p -and $p.ExecutablePath -and $p.CommandLine) {$c=$p.CommandLine.Trim(); if ($c -eq $p.ExecutablePath -or $c -eq (([char]34)+$p.ExecutablePath+([char]34))) {exit 0}}; exit 1" % OS.get_process_id()
	return OS.execute(powershell, PackedStringArray(["-NoProfile", "-NonInteractive", "-Command", query])) == 0
