extends SceneTree
## Offline window, persistence and timeout checks on an isolated user profile.
const OptionsPanel = preload("res://graphics/advanced_graphics.gd")
const Settings = preload("res://graphics/graphics_settings.gd")
const Output = preload("res://graphics/display_output.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func check(value: bool, description: String) -> void:
	checks += 1
	if not value:
		failures.append(description)

func settle() -> void:
	for i in 6:
		await process_frame

func _run() -> void:
	var screen := DisplayServer.screen_get_size(root.current_screen)
	print("Screen ", screen, " usable ", DisplayServer.screen_get_usable_rect(root.current_screen))
	var panel := OptionsPanel.new()
	panel.settings_path = "user://qa-%d.cfg" % OS.get_process_id()
	root.add_child(panel)
	panel.configure(root)
	panel.show()
	await settle()
	var initial := Output.snapshot(root)
	check(Settings.validated({"output": "other"}).output == "window", "invalid selection")
	check(panel.output_picker.item_count == 5, "display choices")
	panel.output_picker.select(Output.MODES.keys().find("desktop"))
	panel._apply_or_keep()
	await settle()
	print("Fullscreen ", root.size, " mode ", root.mode)
	check(root.mode == Window.MODE_FULLSCREEN and root.size == screen, "native fullscreen")
	panel._poll_trial(panel._deadline_msec + 1)
	await settle()
	check(root.mode == initial.mode and root.size == initial.size and root.position == initial.position, "timeout restores window")
	check(Settings.load_settings(panel.settings_path).output == "window", "unconfirmed preference")
	for choice in ["1440p", "2160p", "1080p", "desktop", "window"]:
		panel.output_picker.select(Output.MODES.keys().find(choice))
		panel._apply_or_keep()
		await settle()
		var desired: Vector2i = Output.SIZES.get(choice, screen if choice == "desktop" else Vector2i(1920,1080))
		print(choice, " ", root.size, " requested ", desired)
		if desired == screen or (desired.x + 32 <= screen.x and desired.y + 96 <= screen.y):
			check(root.size == desired, "exact size " + choice)
		else:
			check(root.size.x <= screen.x and root.size.y <= screen.y, "clamp " + choice)
		panel._apply_or_keep()
		check(Settings.load_settings(panel.settings_path).output == choice, "persist " + choice)
		check(panel.effective_settings().window_px == root.size, "readback " + choice)
		if choice == "desktop":
			root.mode = Window.MODE_WINDOWED
			await settle()
			panel._apply_or_keep()
			await settle()
			check(root.mode == Window.MODE_FULLSCREEN and not panel._trial.is_empty(), "reapply saved fullscreen")
			panel._apply_or_keep()
		check(root.get_visible_rect().size.is_equal_approx(Vector2(1920,1080)), "HUD layout " + choice)
	panel.output_picker.select(0)
	panel._apply_or_keep()
	await settle()
	panel.hide()
	await settle()
	check(root.mode == Window.MODE_WINDOWED and panel._trial.is_empty(), "closing options reverts")
	ProjectSettings.set_setting("vtx/local_rtx_test", true)
	if not FileAccess.file_exists(Settings.PATH):
		var defaults := Settings.load_settings()
		check(defaults.output == "desktop" and defaults.quality == "ultra" and defaults.anisotropy == 4 and defaults.dlss == 1 and defaults.scale_percent == 100, "RTX first run")
	print(JSON.stringify({"checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
