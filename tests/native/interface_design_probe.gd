extends SceneTree
## Native controls only, with an in-memory layout draft and no runtime start.

const Design = preload("res://tools/interface_design.gd")

class Fixture extends "res://main.gd":
	func _ready() -> void:
		world.free()
		bridge.scenario = {"multi_vehicle":true}
		add_child(bridge)
		bridge.set_process(false)
		add_child(camera)
		add_child(aircraft)
		create_hud()
		road_phantom_panel.update_view({}, {}, false)
		set_process(false)

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, reason: String) -> void:
	if not ok:
		failures += 1
		printerr(reason)


func _settle() -> void:
	for frame in 5:
		await process_frame


func _entries(design: Design) -> Dictionary:
	var result := {}
	var data := design.catalog()
	for item: Dictionary in data.items:
		_check(item.id.begins_with("native/") and not item.id.contains("@") and not result.has(item.id),
			"Duplicate or unstable key " + item.id)
		_check(item.parent.is_empty() or result.has(item.parent), "Missing parent for " + item.id)
		_check(item.kind == "Label" or not item.name in ["Options · Esc", "Back to game", "Exit VTX", "Developer tools"],
			"Session recovery must not depend on edited layers. " + item.id + ": " + item.name)
		result[item.id] = item
	return result


func _validate_profile() -> void:
	var profile := Design.StudioProfile.new()
	var clean := profile.get_document()
	var check := clean.duplicate(true)
	for pair: Array in [["font", []], ["font", "a".repeat(101)], ["fontSize", 9], ["panelWidth", "128"],
			["headerHeight", 251], ["line", 55], ["accent", "url(example)"], ["dock", "center"]]:
		check.theme = {pair[0]:pair[1]}
		_check(not Design.StudioProfile.validate_document(check), "Reject invalid theme field " + pair[0])
	check.theme = clean.theme
	for pair: Array in [["native_forward_anchor", 1], ["native_bottom_anchor", 1], ["font", {}], ["fontSize", 161], ["borderWidth", -2],
			["radius", INF], ["weight", "ultra"], ["align", "top"], ["color", "#oops"],
			["label", "a".repeat(101)], ["track", "rgba(1,2,3)"], ["sliderHeight", 2000]]:
		check.layers = {"native/sky":{pair[0]:pair[1]}}
		_check(not Design.StudioProfile.validate_document(check), "Reject invalid layer field " + pair[0])
	check.layers = {"native/sky":{"font":"Installed family", "native_forward_anchor":false, "weight":"700",
		"color":"rgba(0, 255, 50%, 0.25)", "background":"hsl(120, 100%, 50%)", "other":{"keep":true}}}
	var reopened := Design.StudioProfile.decode_document(Design.StudioProfile.encode_document(check))
	_check(reopened == check, "Keep forward-compatible fields and appearance values intact.")
	_check(Design.StudioProfile.parse_colour(check.layers["native/sky"].color).is_equal_approx(Color(0,1,0.5,0.25))
		and Design.StudioProfile.parse_colour(check.layers["native/sky"].background).is_equal_approx(Color.GREEN),
		"Native and Site CSS colours have the same meaning.")
	profile.begin_arrange()
	profile.set_layer_offset("native/sky", Vector2(12, 15))
	var draft := profile.get_document()
	_check(profile.load_profiles("user://unread-layout-probe.json") == ERR_BUSY and profile.get_document() == draft,
		"Reloading during arrangement must preserve the unsaved layout.")
	profile.cancel_arrangement()
	_check(profile.get_document() == clean, "The default design remains pristine.")


func _drag_probe(app: Fixture) -> void:
	var profile := app.developer_studio._profile
	var layout := app.cockpit_workspace._floating_panels
	var panel := layout._panels[&"pfd"]
	profile.begin_arrange()
	profile._draft.canvas = {"w":800, "h":600}
	# A saved top-anchored design keeps its original coordinates.
	profile._draft.layers[layout.LAYERS[&"pfd"]] = {"native_forward_anchor":true}
	profile.changed.emit()
	layout.set_arrangement_clearance(244)
	await _settle()
	var before := panel.position
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = panel.grip.size / 2
	layout._drag_input(press, &"pfd")
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.position = press.position + Vector2(38, 0) / panel.scale
	layout._drag_input(motion, &"pfd")
	await _settle()
	var layer: Dictionary = profile.get_document().layers[layout.LAYERS[&"pfd"]]
	_check(layer.x == 19 and layer.y == 0 and layer.native_forward_anchor,
		"A horizontal movement must not save the editor's temporary clearance as vertical movement.")
	_check(panel.position.is_equal_approx(before + Vector2(38, 0)), "Dragging follows the scaled pointer.")
	motion.position = press.position + Vector2(0, 30) / panel.scale
	layout._drag_input(motion, &"pfd")
	await _settle()
	layer = profile.get_document().layers[layout.LAYERS[&"pfd"]]
	_check(layer.x == 19 and layer.y == 20 and panel.position.is_equal_approx(before + Vector2(38, 30)),
		"Height follows its own canvas scale without drift.")
	press.pressed = false
	layout._drag_input(press, &"pfd")
	layout.set_arrangement_clearance(0)
	profile.cancel_arrangement()
	await _settle()


func _run() -> void:
	_validate_profile()
	var surface := SubViewport.new()
	surface.size = Vector2i(1600, 900)
	root.add_child(surface)
	var app := Fixture.new()
	surface.add_child(app)
	var profile := app.developer_studio._profile
	var design: Design
	for child: Node in app.find_children("*", "Node", true, false):
		if child is Design:
			design = child
			break
	_check(design != null and app.developer_studio.catalog.is_valid(), "The game must register its own native catalogue.")
	if design == null:
		quit(1)
		return
	await _settle()
	var initial := _entries(design)
	print("Native Studio layers ", initial.size())
	for page: String in ["controls", "graphics"]:
		app.developer_studio.open_tool("", page)
		await _settle()
		var opened := _entries(design)
		for key in ["native/"+page, "native/" + page + ("/quality-picker" if page == "graphics" else "/preset-picker")]:
			_check(Vector2(initial[key].x, initial[key].y).distance_to(Vector2(opened[key].x, opened[key].y)) < 2,
				"Hidden-page measurement should match opening " + key)
	app.developer_studio.close_tool()
	await _settle()
	for key: String in ["mission", "map", "cockpit", "cameras", "vehicle", "records", "phantom/collective/slider",
			"controls/preset-picker", "graphics/quality-picker", "radio/volume-control", "readout/altitude"]:
		_check(initial.has("native/" + key), "Missing native interface layer " + key)
	var button := app.road_camera_button
	var home := button.position
	var original_style := button.get_theme_stylebox("normal")
	var original_ink := button.get_theme_color("font_color")
	var original_font := button.get_theme_font("font")
	var original_size := button.get_theme_font_size("font_size")
	var original_caption := button.text
	var chooser := app.graphics_panel.quality_picker
	var selected := chooser.selected
	var map := app.cockpit_workspace._nav
	var map_position := map.position
	var binding := app.preset_picker
	var original_picker_position := binding.position
	var initial_mode := app.camera_mode

	_check(profile.begin_arrange(), "An isolated draft is available.")
	profile._draft.canvas = {"w":1600.0, "h":900.0}
	profile._draft.layers = {
		"native/cockpit":{"x":27, "y":13, "w":150, "h":32, "opacity":65, "z":15},
		"shared/#stage/layout/viewport/viewbottom/#miniMap":{"x":9, "y":-4},
		"native/graphics/quality-picker":{"hidden":true},
		"native/controls/preset-picker":{"x":-7}
	}
	profile.changed.emit()
	await _settle()
	_check(button.position.is_equal_approx(home + Vector2(27, 13)), "Move a toolbar button.")
	_check((button.size * button.scale).is_equal_approx(Vector2(150, 32)), "Size native widgets in canvas coordinates.")
	_check(is_equal_approx(button.modulate.a, 0.65), "Apply per-widget opacity.")
	_check(button.z_index == 15, "Raise a game widget.")
	app.developer_studio.show()
	_check(button.z_index == 0, "Options must always be above an edited game widget.")
	app.developer_studio.hide()
	_check(map.position.is_equal_approx(map_position + Vector2(9, -4)), "Resolve an original Studio map alias.")
	_check(binding.position.is_equal_approx(original_picker_position - Vector2(7, 0)), "Move the actual Controls preset selector.")
	_check(chooser.modulate.a == 0.0 and chooser.mouse_behavior_recursive == Control.MOUSE_BEHAVIOR_DISABLED,
		"Hidden graphics settings must not receive invisible input.")
	for repeat in 3:
		app.road_toolbar.queue_sort()
		await _settle()
	_check(button.position.is_equal_approx(home + Vector2(27, 13)), "A container relayout cannot undo or accumulate offsets.")
	var updated := _entries(design)
	_check(is_equal_approx(updated["native/cockpit"].x, initial["native/cockpit"].x), "Preview boxes exclude applied offsets.")
	surface.size = Vector2i(1280, 720)
	await _settle()
	_check((button.size * button.scale).is_equal_approx(Vector2(120, 25.6)), "Resize with the host viewport.")
	surface.size = Vector2i(1600, 900)
	await _settle()
	profile.cancel_arrangement()
	await _settle()
	_check(button.position.is_equal_approx(home) and button.scale.is_equal_approx(Vector2.ONE) and button.modulate.a == 1.0,
		"Cancel restores original geometry.")
	_check(chooser.modulate.a == 1.0 and chooser.mouse_behavior_recursive == Control.MOUSE_BEHAVIOR_INHERITED,
		"Cancel restores original interaction.")

	profile.begin_arrange()
	profile._draft.theme.merge({"text":"#fff8e8", "panel":"#123456", "gap":6, "fontSize":17}, true)
	profile._draft.layers = {
		"native/cockpit":{"font":"Consolas", "weight":"700", "fontSize":18, "align":"right",
			"color":"#f0ca55", "background":"#103030", "radius":6, "borderWidth":3, "borderColor":"#804040",
			"padding":4, "label":"Forward view"},
		"native/graphics/scale-slider":{"track":"#451122", "sliderHeight":6},
		"native/controls/preset-picker":{"opacity":0},
		"native/vehicle/harpie/pitch/slider":{"opacity":37, "x":10, "z":1}
	}
	profile.changed.emit()
	await _settle()
	var changed := button.get_theme_stylebox("normal") as StyleBoxFlat
	_check(button.text == "Forward view" and button.get_theme_font_size("font_size") == 18
		and button.get_theme_font("font").get("font_weight") == 700
		and button.get_theme_color("font_color").is_equal_approx(Color("#f0ca55")), "Native caption and typography override the theme.")
	_check(changed != original_style and changed.bg_color.is_equal_approx(Color("#103030"))
		and changed.border_width_left == 3 and changed.corner_radius_top_left == 6 and changed.content_margin_top == 4,
		"Studio skins duplicate authored style resources.")
	_check((app.road_header.get_theme_stylebox("panel") as StyleBoxFlat).bg_color.is_equal_approx(Color("#123456")),
		"Global theme reaches the actual header.")
	_check((app.graphics_panel.scale_slider.get_theme_stylebox("slider") as StyleBoxFlat).bg_color.is_equal_approx(Color("#451122")),
		"Edit graphics slider appearance.")
	_check(binding.modulate.a == 0.0, "An invisible Controls widget cannot capture input.")
	app.road_vehicle_panel.update_view("harpie", {}, {}, false)
	await _settle()
	_check(is_equal_approx(app.road_vehicle_panel._sliders.pitch.control.modulate.a, 0.37), "Apply designs to later-created vehicle controls.")
	app.road_vehicle_panel.update_view("unselected", {}, {}, false)
	await _settle()
	profile.cancel_arrangement()
	await _settle()
	_check(button.get_theme_stylebox("normal") == original_style and button.get_theme_color("font_color") == original_ink
		and button.get_theme_font("font") == original_font and button.get_theme_font_size("font_size") == original_size
		and button.text == original_caption, "Cancel restores actual resources and captions.")
	_check(app.camera_mode == initial_mode and chooser.selected == selected and app.bridge._pid == -1,
		"Interface edits must not invoke controls or start a session.")
	await _drag_probe(app)
	surface.queue_free()
	await _settle()
	print("Native interface failures ", failures)
	quit(1 if failures else 0)
