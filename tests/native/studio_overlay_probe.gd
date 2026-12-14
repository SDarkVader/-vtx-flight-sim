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
	app.latest = {"active":true, "paused":true}
	app.set_camera_mode(app.COCKPIT_CAMERA)
	await settle()
	var dialog := app.developer_studio
	var sample := "Phantom A10-D · LIVE CONTROLS"
	var fonts := preload("res://ui/road_instrument_style.gd")
	check(fonts.MEDIUM.get_string_size(sample, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
		> fonts.SANS.get_string_size(sample, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
		and fonts.DISPLAY.get_string_size(sample, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
		> fonts.GROTESK.get_string_size(sample, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x,
		"Both shipped typefaces render distinct weights instead of falling back to the light master")
	check(dialog._wordmark.text == "VTX" and dialog._wordmark.visible
		and dialog._wordmark.get_theme_color("font_color") == Color("#ebf1f6"),
		"Options carries the VTX wordmark")
	check(dialog._tabs[0].text == "VTX Studio"
		and dialog._tabs[0].get_theme_stylebox("normal").get_corner_radius(CORNER_TOP_LEFT) == 0,
		"VTX Studio uses the game navigation and square tabs")
	check(dialog.get_theme_stylebox("panel").bg_color == Color("#0a111b")
		and dialog._header_panel.get_theme_stylebox("panel").bg_color == Color("#0c1520")
		and app.help_scroll.get_theme_stylebox("panel").bg_color == Color("#101c2a")
		and app.graphics_panel._settings_scroll.get_theme_stylebox("panel").bg_color == Color("#101c2a"),
		"Options, Controls and graphics use Engineering Inspection surfaces")
	var workspace := app.cockpit_workspace
	var layout := workspace._floating_panels
	var displays = layout._panels[&"pfd"]
	var flight_controls = layout._panels[&"quick"]
	var profile = dialog._profile
	var default_displays: Vector2 = displays.position
	var default_controls: Vector2 = flight_controls.position
	var default_controls_offset: Vector2 = flight_controls.position - flight_controls.home
	check(dialog is PanelContainer and not dialog.visible, "Game starts with the Options page closed")
	check(default_displays.x < default_controls.x and displays.visible and flight_controls.visible,
		"Road default shows the display panel left of the flight controls")
	var display_rect := Rect2(displays.position, displays.visual)
	var floating_panels := workspace._floating_panels
	var compass_bottom := workspace._view_compass.position.y + workspace._view_compass.size.y
	check(absf(display_rect.get_center().x - floating_panels.size.x * 0.5) < 2.0
		and display_rect.position.y >= compass_bottom and absf(display_rect.end.y - floating_panels.size.y + Layout.MARGIN) < 0.5
		and not display_rect.intersects(Rect2(flight_controls.position, flight_controls.visual)),
		"The instrument stays at the bottom center of the viewport clear of flight controls")
	var anchor: Vector2 = displays.position
	for show in [false, true]:
		workspace.quick_controls.visible = show
		app.radio.visible = not show
		await settle()
		check(displays.position.is_equal_approx(anchor), "Toggling radio and controls cannot move flight readings")
	workspace._left_width = 366
	workspace._reflow()
	await settle()
	check(absf(displays.position.x + displays.visual.x * 0.5 - floating_panels.size.x * 0.5) < 0.5,
		"The display stays centered on the flight view with unequal docks")
	workspace._left_width = 238
	workspace._reflow()
	await settle()

	# Ground and vertical speed belong to the primary display even with both
	# control areas closed. A stale source must clear the sample immediately.
	var sample_view := {"vehicle_family":"phantom", "active":true, "run_id":"hud-test",
		"observation":{"velocity_world_m_s":[3.0, 4.0, -1.25], "airspeed_m_s":9.5,
		"radar_altimeter_m":12.4, "radar_altimeter_ground_reference_m":0.4,
		"baro_m":143.0, "generator_kw":90.5, "fuel_kg":[61.83,61.83]}}
	var pfd := workspace._instrument
	var strip := workspace._flight_strip
	var screen := workspace._center.get_global_rect()
	var strip_bounds := strip.get_global_rect()
	check(strip.is_visible_in_tree() and strip_bounds.end.is_equal_approx(screen.end)
		and is_equal_approx(strip_bounds.position.x, screen.position.x)
		and absf(strip._face.get_global_rect().get_center().x - screen.get_center().x) < 1.0
		and not strip_bounds.intersects(displays.get_global_rect()), "Telemetry strip sits at the lower edge of the visual display only")
	workspace.update_view(sample_view, true)
	var observed: Array = strip._numbers.map(func(label: Label) -> String: return label.text)
	check(observed == ["12.00","-1.25","5.00","90.5","123.66"], "All five original bar readings in order with signed sink and summed tanks")
	check(pfd.values["Ground speed"].text == "5.00" and pfd.values["Vertical speed"].text == "-1.25"
		and pfd.values["Altitude"].text == "ALT 143 m", "Instrument shows measured speeds and barometric altitude")
	for digit: Label in pfd.values.values():
		check(digit.get_parent() == pfd and not workspace.systems_content.is_ancestor_of(digit),
			"Studio's telemetry belongs to the central instrument only")
	for item: Node in workspace.systems_content.find_children("*", "Label", true, false):
		check(item.text not in ["Ground speed","Vertical speed","Altitude","Clearance"]
			and not item.text.contains("Wing-borne") and not item.text.contains("Steer L/R"),
			"Controls must not regain a telemetry list")
	check(is_equal_approx(pfd._ground, 5.0) and pfd._speed == 9.5 and pfd._vertical == -1.25
		and is_equal_approx(pfd._height, 12.0) and pfd._power == 90.5 and is_equal_approx(pfd._fuel, 123.66),
		"All five readings reach the instrument, including GS independent of airspeed")
	workspace.update_view(sample_view, false)
	check(strip._numbers.all(func(label: Label) -> bool: return label.text == "—"), "The bar blanks immediately on stale data")
	check(pfd._ground == null and pfd._vertical == null and pfd._power == null and pfd._fuel == null,
		"Signal loss blanks stale readings immediately")
	workspace.update_view(sample_view, true)
	check(pfd._ground == 5.0 and strip._numbers[2].text == "5.00", "Reacquisition restores measured values immediately")
	workspace.update_view({"active":false, "observation":sample_view.observation}, true)
	check(pfd._ground == null and pfd._vertical == null, "Ending the mission clears the display")
	for mode in [0, app.ORBIT_CAMERA, app.COCKPIT_CAMERA]:
		app.set_camera_mode(mode)
		await settle()
		check(strip.is_visible_in_tree() and pfd.is_visible_in_tree() and displays.position.is_equal_approx(anchor),
			"Chase, orbit and cockpit keep the same bottom centre")
	var menu := app.find_child("OpenDeveloperTools", true, false) as Button
	menu.pressed.emit()
	await settle()
	check(dialog.visible and dialog._heading.text == "Options" and not dialog._tool_body.visible,
		"Options must explicitly enable Developer mode")
	check(dialog.get_global_rect().is_equal_approx(surface.get_visible_rect()) and app.help_panel.is_visible_in_tree(),
		"Options covers the game window and opens to the existing keyboard and Xbox controls")
	surface.size = Vector2i(1600, 900)
	await settle()
	check(dialog.get_global_rect().is_equal_approx(surface.get_visible_rect()), "Options fills a resized game window")
	surface.size = Vector2i(1920, 1080)
	await settle()
	var controls_option := dialog.find_child("OpenNativeControls", true, false) as Button
	var graphics_option := dialog.find_child("OpenAdvancedGraphics", true, false) as Button
	check(controls_option != null and graphics_option != null, "Options exposes separate native Controls and Advanced graphics actions")
	if controls_option != null and graphics_option != null:
		await click(surface, controls_option)
		check(app.help_panel.is_visible_in_tree() and dialog.visible and not app.graphics_panel.is_visible_in_tree(),
			"Controls displays inside the same Options page")
		app.guide_search.text = "brakes"
		app.guide_search.text_changed.emit("brakes")
		check(app.help_key_buttons.brakes.is_visible_in_tree() and not app.help_key_buttons.pitch_down.is_visible_in_tree(),
			"Control search filters bindings")
		app.guide_search.clear()
		app.guide_search.text_changed.emit("")
		check(app.help_key_buttons.pitch_down.is_visible_in_tree(), "Clearing search restores every binding")
		await click(surface, graphics_option)
		check(app.graphics_panel.is_visible_in_tree() and dialog.visible and not app.help_panel.is_visible_in_tree()
			and not app.graphics_panel._close_button.visible, "Advanced graphics replaces the page content in place")
	dialog._arrange()
	check(not workspace.is_arranging_cockpit, "Arrange is guarded while Developer mode is off")
	await drag(surface, displays.grip, Vector2(75, -100))
	check(displays.position == default_displays, "A direct mouse drag does not move locked displays")

	await click(surface, dialog._developer_toggle)
	var options_height: float = dialog.size.y
	check(dialog._tool_body.visible and dialog._tabs.size() == 6
		and dialog._embedded.IDS == ["console", "workbench", "producer", "inspection", "sound", "blendstra"]
		and dialog._embedded.visible and not dialog._transfer and not workspace.is_arranging_cockpit,
		"Five local tools and online Blendstra open without unlocking cockpit arrangement")
	check(not dialog._preview.selection_enabled, "Read-only developer previews do not select text")
	dialog._tabs[0].pressed.emit()
	dialog._arrange_button.pressed.emit()
	await settle()
	check(workspace.is_arranging_cockpit and dialog.size.y < options_height
		and displays.grip.visible and flight_controls.grip.visible and flight_controls.shield.visible,
		"Arrange in game opens the live editor and equips both panels for shielded dragging")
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
	check(not workspace.is_arranging_cockpit and displays.position.is_equal_approx(default_displays)
		and (flight_controls.position - flight_controls.home).is_equal_approx(default_controls_offset)
		and profile.get_document().layers.is_empty(),
		"Cancel restores both authored anchors without persisting the draft")
	dialog._tabs[0].pressed.emit()
	dialog._arrange_button.pressed.emit()
	await settle()
	await drag(surface, displays.grip, Vector2(130, -140))
	await drag(surface, flight_controls.grip, Vector2(-140, -125))
	var original_display_scale: float = displays.scale.x
	for index in dialog._panel_picker.item_count:
		if dialog._panel_picker.get_item_metadata(index) == &"pfd":
			dialog._panel_picker.select(index)
			dialog._panel_picker.item_selected.emit(index)
			break
	dialog._panel_values.native_scale_percent.value = 68
	dialog._panel_values.opacity.value = 84
	dialog._layout_font.text = "Segoe UI"
	dialog._layout_font.text_submitted.emit("Segoe UI")
	await settle()
	check(displays.scale.x < original_display_scale and is_equal_approx(displays.holder.modulate.a, 0.84),
		"The native display reads and applies the developer's size and opacity adjustments")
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
	check(reloaded.get_document().layers[Layout.LAYERS[&"pfd"]].native_scale_percent == 68.0
		and reloaded.get_document().layers[Layout.LAYERS[&"pfd"]].opacity == 84.0
		and reloaded.get_document().layers[Layout.LAYERS[&"pfd"]].native_bottom_anchor
		and reloaded.get_theme_settings().font == "Segoe UI", "Set saves size, opacity and font in the selected layout")

	dialog._transfer_button.pressed.emit()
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
	dialog._tabs[0].pressed.emit()
	dialog._arrange_button.pressed.emit()
	await settle()
	dialog.close_tool()
	await settle()
	check(not dialog.visible and not workspace.is_arranging_cockpit
		and profile.get_document() == fixture, "Closing Options discards the unfinished draft")
	dialog.set_developer_mode(false)
	menu.pressed.emit()
	await settle()
	await click(surface, dialog._developer_toggle)
	dialog._tabs[3].pressed.emit()
	dialog._transfer_button.pressed.emit()
	await settle()
	check(dialog.visible and dialog._tool_body.visible and dialog._bench.visible,
		"Engineering Inspection opens with its cockpit transfer panel in Options")
	var packaged_model := ProjectSettings.globalize_path("res://../public/assets/phantom-a10b-visual.glb").simplify_path()
	dialog._file_import.pressed.emit()
	dialog._open.file_selected.emit(packaged_model)
	dialog._open.hide()
	check(dialog._copy.text == "Export model" and not dialog._copy.disabled,
		"Engineering recognizes the authored Phantom GLB from its native importer")
	if not dialog._copy.disabled:
		dialog._copy.pressed.emit()
		var copy_path := folder.path_join("phantom-model-copy.glb")
		dialog._save.file_selected.emit(copy_path)
		dialog._save.hide()
		check(FileAccess.get_sha256(copy_path) == FileAccess.get_sha256(packaged_model),
			"Exported model has exactly the same bytes as the source")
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
	dialog.open_tool("VTX Studio")
	dialog._arrange_button.pressed.emit()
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
	print("VTX Studio overlay, genuine mouse drag, lock and v2 import/export: ",
		"PASS" if failures.is_empty() else str(failures))
	quit(0 if failures.is_empty() else 1)
