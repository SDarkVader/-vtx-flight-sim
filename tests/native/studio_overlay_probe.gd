extends SceneTree
## Run in an isolated user directory. An optional argument is a genuine Studio v2 JSON export.

const Profile = preload("res://tools/studio_profile.gd")
const Layout = preload("res://ui/road_cockpit_layout.gd")

class ReadyBridge extends "res://runtime/bridge.gd":
	func has_fresh_snapshot() -> bool:
		return true

class Cockpit extends "res://main.gd":
	var exit_requested := false

	func _ready() -> void:
		bridge.free()
		bridge = ReadyBridge.new()
		add_child(bridge)
		world.free()
		add_child(aircraft)
		add_child(camera)
		create_hud()
		world_ready = true
		flight_ready = true
		set_process(false)

	func request_close(_exit_code: int = 0) -> void:
		exit_requested = true

var failures: Array[String] = []


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, detail: String) -> void:
	if not condition:
		failures.append(detail)
		push_error(detail)


func settle() -> void:
	for frame in 5:
		await process_frame


func click(surface: SubViewport, button: Button) -> void:
	var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		surface.push_input(event, true)
	await settle()


func drag(surface: SubViewport, grip: Control, shift: Vector2) -> void:
	var origin := grip.get_global_transform_with_canvas() * (grip.size * 0.5)
	var press := InputEventMouseButton.new()
	press.position = origin
	press.button_index = MOUSE_BUTTON_LEFT
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	press.pressed = true
	surface.push_input(press, true)
	var motion := InputEventMouseMotion.new()
	motion.position = origin + shift
	motion.relative = shift
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	surface.push_input(motion, true)
	var release := InputEventMouseButton.new()
	release.position = origin + shift
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	surface.push_input(release, true)
	await settle()


func run() -> void:
	var arguments := OS.get_cmdline_user_args()
	var folder := ProjectSettings.globalize_path("user://")
	var fixture_path := folder.path_join("site-fixture.json")
	if not arguments.is_empty():
		fixture_path = arguments[0]
	else:
		var fixture := Profile.DEFAULT_DOCUMENT.duplicate(true)
		fixture.name = "Published design"
		fixture.canvas.w = 1600
		fixture.layers[Layout.LAYERS[&"pfd"]] = {"x": 125, "y": -48, "opacity": 70}
		fixture.layers["shared/#stage/custom-browser-only-layer"] = {"slider": "vertical"}
		var file := FileAccess.open(fixture_path, FileAccess.WRITE)
		file.store_buffer(Profile.encode_document(fixture))
		file.close()
	var fixture := Profile.decode_document(FileAccess.get_file_as_bytes(fixture_path))
	check(not fixture.is_empty(), "Studio v2 file is available")

	var surface := SubViewport.new()
	surface.size = Vector2i(1920, 1080)
	root.add_child(surface)
	var app := Cockpit.new()
	surface.add_child(app)
	app.set_camera_mode(app.COCKPIT_CAMERA)
	await settle()
	var dialog := app.developer_studio
	var workspace := app.cockpit_workspace
	var layout := workspace._floating_panels
	var displays = layout._panels[&"pfd"]
	var flight_controls = layout._panels[&"quick"]
	var profile = dialog._profile
	var default_displays: Vector2 = displays.position
	var default_controls: Vector2 = flight_controls.position
	check(dialog is PanelContainer and not dialog.visible, "Game starts with the Options panel closed")
	check(default_displays.x < default_controls.x and displays.visible and flight_controls.visible,
		"Road default shows the display panel left of the flight controls")

	var menu := app.find_child("OpenDeveloperTools", true, false) as Button
	menu.pressed.emit()
	await settle()
	check(dialog.visible and dialog._heading.text == "Options" and not dialog._tool_body.visible,
		"Options must explicitly enable Developer mode")
	var controls_option := dialog.find_child("OpenNativeControls", true, false) as Button
	var graphics_option := dialog.find_child("OpenAdvancedGraphics", true, false) as Button
	check(controls_option != null and graphics_option != null, "Options exposes separate native Controls and Advanced graphics actions")
	if controls_option != null and graphics_option != null:
		await click(surface, controls_option)
		check(app.help_panel.visible and not dialog.visible, "Controls closes Options and opens the existing Controls panel")
		menu.pressed.emit()
		await settle()
		await click(surface, graphics_option)
		check(app.graphics_panel.visible and not dialog.visible, "Advanced graphics closes Options and opens the existing settings")
		menu.pressed.emit()
		await settle()
	dialog._arrange()
	check(not workspace.is_arranging_cockpit, "Arrange is guarded while Developer mode is off")
	await drag(surface, displays.grip, Vector2(75, -100))
	check(displays.position == default_displays, "A direct mouse drag does not move locked displays")

	dialog._developer_toggle.button_pressed = true
	await settle()
	var options_height: float = dialog.size.y
	check(dialog._tool_body.visible and dialog._picker.item_count == dialog.TOOLS.size(),
		"Developer mode reveals the five existing tools in Options")
	check(not dialog._preview.selection_enabled, "Read-only developer previews do not select text")
	dialog._layout_arrange.pressed.emit()
	await settle()
	check(workspace.is_arranging_cockpit and dialog.size.y < options_height
		and displays.grip.visible and flight_controls.grip.visible and flight_controls.shield.visible,
		"Arrange leaves the game visible and equips both panels for shielded dragging")
	check(dialog._layout_name.text.is_empty() and dialog._layout_set.disabled,
		"The authored layout requires a new name before Set is available")
	await drag(surface, displays.grip, Vector2(85, -115))
	await drag(surface, flight_controls.grip, Vector2(-110, -48))
	var draft: Dictionary = profile.get_document()
	check(draft.layers.get(Layout.LAYERS[&"pfd"], {}).get("y", 0.0) < -50.0
		and draft.layers.get(Layout.LAYERS[&"quick"], {}).get("x", 0.0) < -50.0,
		"Viewport mouse input moves both the display and flight control panels")

	dialog._layout_cancel.pressed.emit()
	await settle()
	check(not workspace.is_arranging_cockpit and displays.position == default_displays
		and flight_controls.position == default_controls and profile.get_document().layers.is_empty(),
		"Cancel restores both authored positions without persisting the draft")
	dialog._layout_arrange.pressed.emit()
	await settle()
	await drag(surface, displays.grip, Vector2(130, -140))
	await drag(surface, flight_controls.grip, Vector2(-140, -125))
	dialog._layout_name.text = "Road field layout"
	dialog._layout_name.text_changed.emit(dialog._layout_name.text)
	check(not dialog._layout_set.disabled, "A new name enables Set for the first arrangement")
	dialog._layout_set.pressed.emit()
	await settle()
	var saved_displays: Vector2 = displays.position
	var saved_controls: Vector2 = flight_controls.position
	check(not workspace.is_arranging_cockpit and not displays.grip.visible and not flight_controls.shield.visible
		and saved_displays.distance_to(default_displays) > 50.0 and saved_controls.distance_to(default_controls) > 50.0,
		"Set preserves both new positions and locks the cockpit")
	await drag(surface, displays.grip, Vector2(300, -80))
	check(displays.position == saved_displays, "A locked, saved layout rejects further dragging")
	var reloaded := Profile.new()
	check(reloaded.load_profiles() == OK and reloaded.get_document() == profile.get_document()
		and reloaded.list_profiles().has(Profile.DEFAULT_NAME), "A second load retains both named layouts")

	dialog._file_import.pressed.emit()
	dialog._open.file_selected.emit(fixture_path)
	dialog._open.hide()
	check(dialog._layout_apply.visible and dialog._layout_name.text == fixture.name
		and profile.get_active_name() == "Road field layout", "Import stages the real name before Apply")
	dialog._layout_apply.pressed.emit()
	await settle()
	check(profile.get_document() == fixture and profile.list_profiles().size() == 3,
		"Apply imports v2 without replacing the existing names")
	var export_path := folder.path_join("re-export.json")
	dialog._layout_export.pressed.emit()
	dialog._save.file_selected.emit(export_path)
	dialog._save.hide()
	check(Profile.decode_document(FileAccess.get_file_as_bytes(export_path)) == fixture,
		"Export preserves source theme and unmapped fields")
	dialog._layout_arrange.pressed.emit()
	await settle()
	dialog.close_tool()
	await settle()
	check(not dialog.visible and not workspace.is_arranging_cockpit
		and profile.get_document() == fixture, "Closing Options discards the unfinished draft")
	dialog.set_developer_mode(false)
	menu.pressed.emit()
	dialog._developer_toggle.button_pressed = true
	dialog._picker.item_selected.emit(dialog.TOOLS.find(dialog.ENGINEERING_TOOL))
	await settle()
	check(dialog.visible and dialog._tool_body.visible and dialog._bench.visible,
		"Engineering Inspection opens through the VTX Sites picker in Options")
	dialog.close_tool()
	check(profile.select_profile(Profile.DEFAULT_NAME) == OK, "Use the authored layout for pointer comparison")
	await settle()
	var deck_section := app.road_cockpit_deck._section
	var section_was_open := deck_section.button_pressed
	await click(surface, deck_section)
	check(deck_section.button_pressed != section_was_open, "A click reaches the visible aircraft deck")
	await click(surface, deck_section)

	var transparent := Profile.DEFAULT_DOCUMENT.duplicate(true)
	transparent.name = "Transparent aircraft controls"
	transparent.layers[Layout.LAYERS[&"quick"]] = {"opacity": 0.0}
	check(profile.apply_document(transparent) == OK, "Apply the transparent cockpit profile")
	await settle()
	check(is_zero_approx(flight_controls.holder.modulate.a), "The imported flight controls are fully transparent")
	section_was_open = deck_section.button_pressed
	await click(surface, deck_section)
	check(deck_section.button_pressed == section_was_open, "A fully transparent aircraft deck cannot consume a mouse click")
	dialog.open_tool("Console Studio")
	dialog._layout_arrange.pressed.emit()
	await settle()
	check(flight_controls.grip.visible and flight_controls.outline.visible,
		"Arrange exposes the fully transparent flight deck's placeholder and drag grip")
	await drag(surface, flight_controls.grip, Vector2(-100, -100))
	var transparent_draft: Dictionary = profile.get_document()
	check(transparent_draft.layers[Layout.LAYERS[&"quick"]].get("x", 0.0) < -50.0
		and transparent_draft.layers[Layout.LAYERS[&"quick"]].opacity == 0.0,
		"The transparent deck can be repositioned in Arrange while retaining its opacity")
	dialog.close_tool()
	menu.pressed.emit()
	await settle()
	var exit := dialog.find_child("ExitVTX", true, false) as Button
	check(exit != null, "Options exposes the native Exit VTX action")
	if exit != null:
		await click(surface, exit)
		check(app.exit_requested and not dialog.visible, "Exit VTX dismisses Options and calls the graceful close path")
	root.remove_child(surface)
	surface.free()
	print("Console Studio overlay, genuine mouse drag, lock and v2 import/export: ",
		"PASS" if failures.is_empty() else str(failures))
	quit(0 if failures.is_empty() else 1)
