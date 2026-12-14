extends Node
## Live Studio v2 catalogue and reversible overrides for the game's Control tree.
## A layer identifies a widget, never a command, current reading or user file.

const StudioProfile = preload("res://tools/studio_profile.gd")
const HEADER := "shared/#stage/header"
const VIEW := "shared/#stage/layout/viewport"
const CAMERA := VIEW + "/viewtop/#cameras"
const PILOT := "vehicle/phantom/pilot/#controls"
const FLOW := PILOT + "/console-flow/section:"
const GRAPHICS := "workspace/graphics/#overlay/modal/#modalContent"
const MISSION := "workspace/mission/phantom/#overlay/modal/#modalContent/missiongrid"
const ALIASES := {
	"header": HEADER, "brand": HEADER + "/#brand", "toolbar": HEADER + "/nav",
	"vehicle": HEADER + "/headgroup/#vehicle", "mission-button": HEADER + "/headgroup/nav:mission",
	"controls-button": HEADER + "/nav/#consoleToggle", "radio-button": HEADER + "/nav/nav:radio",
	"status": "shared/#stage/foot/status/#status", "footer": "shared/#stage/foot",
	"systems": "shared/#stage/layout/panel", "map": VIEW + "/viewbottom/#miniMap",
	"live-state": VIEW + "/viewtop/viewtitle", "compass": VIEW + "/#heading",
	"cameras": CAMERA, "cockpit": CAMERA + "/camera:cockpit", "free": CAMERA + "/camera:free",
	"top": CAMERA + "/camera:top", "zoom-out": CAMERA + "/#zoomOut", "zoom-in": CAMERA + "/#zoomIn",
	"reset-camera": CAMERA + "/#cameraReset",
	"graphics/quality-picker": GRAPHICS + "/settingsgrid/section/field:g-preset/#g-preset",
	"graphics/cap-picker": GRAPHICS + "/settingsgrid/section/field:g-cap/#g-cap",
	"graphics/msaa-picker": GRAPHICS + "/settingsgrid/section/field:g-aa/#g-aa",
	"graphics/anisotropy-picker": GRAPHICS + "/settingsgrid/section/field:g-anisotropic/#g-anisotropic",
	"graphics/apply-button": GRAPHICS + "/actions/#applyGraphics",
	"set-a": "workspace/map/#overlay/modal/#modalContent/#mapPickA",
	"set-b": "workspace/map/#overlay/modal/#modalContent/#mapPickB",
	"mission/presets": MISSION + "/field:missionpreset/#missionPreset",
	"mission/heading-slider": MISSION + "/field:missionheading/#missionHeading",
	"departure-picker": MISSION + "/field:phconfig/#phConfig",
	"start-button": MISSION + "/actions/#startMission",
	"radio/station": VIEW + "/viewbottom/radio-mini/#radioMiniTitle",
	"radio/power-button": VIEW + "/viewbottom/radio-mini/#miniPlay",
}
const INHERIT := ["font", "fontSize", "weight", "color", "align", "accent", "track", "feedback", "sliderHeight", "slider"]
const EXCLUDED := ["OpenDeveloperTools", "OpenNativeDeveloperTools", "BackToGame", "ExitVTX", "FlightPauseResume"]
const PROTECTED := ["header", "toolbar", "records", "launch"]

class Layer:
	var control: Control
	var id: String
	var parent: String
	var caption: String
	var page: String
	var alias: String
	var sample: Dictionary
	var style_only := false
	var rollback: Array[Callable] = []
	var geometry: Dictionary = {}
	var original_scale := Vector2.ONE
	var translation := Vector2.ZERO
	var written := Vector2.ZERO
	var writing := false
	var pending := false

var _main: Node
var _hud: CanvasLayer
var _profile: StudioProfile
var _layers: Dictionary[String, Layer] = {}
var _keys: Dictionary = {}
var _aliases: Dictionary = {}
var _excluded: Array = []
var _rebuild_pending := false
var _canvas := Vector2(1920, 1080)
var _fonts := {}
var _design := {}


func setup(main_node: Node, hud: CanvasLayer, profile: StudioProfile) -> void:
	_main = main_node
	_hud = hud
	_profile = profile
	_profile.changed.connect(_read_design)
	_hud.get_viewport().size_changed.connect(_resize)
	_queue_rebuild()


func _queue_rebuild() -> void:
	if not _rebuild_pending:
		_rebuild_pending = true
		_rebuild.call_deferred()


func _key(control: Variant, key: String, alias := "") -> void:
	if control is Control:
		_keys[control] = key
		if not alias.is_empty():
			_aliases[key] = alias


func _fields(owner: Node, prefix: String, names: String) -> void:
	if owner != null:
		for field: String in names.split(" ", false):
			_key(owner.get(field), prefix + field.trim_prefix("_").replace("_", "-"))


func _named_group(owner: Node, field: String, prefix: String) -> void:
	var entries: Variant = owner.get(field)
	if entries is Dictionary:
		for key: Variant in entries:
			_key(entries[key], prefix + str(key).to_lower().replace(" ", "-").replace("/", "-"))


func _watch(node: Node) -> void:
	if node != null and not node.child_order_changed.is_connected(_queue_rebuild):
		node.child_order_changed.connect(_queue_rebuild)


func _index_controls() -> void:
	# Declare semantic anchors wherever the game creates, moves or replaces a widget.
	# Anonymous static children use their original type and slot under that anchor.
	_excluded = [_main.get("developer_options_button"), _main.get("pause_button"), _main.get("pilot_button"), _main.get("end_button"),
		_main.get("road_recovery"), _main.get("developer_studio")]
	_fields(_main, "", "status start_button departure_picker camera_picker road_vehicle_identity road_weather_picker road_iris_picker road_iris_status road_place_picker road_quick_button road_down_button road_light_button")
	_fields(_main, "controls/", "help_header help_body help_scroll preset_row preset_picker binding_status")
	_named_group(_main, "help_key_buttons", "controls/binding/")
	_named_group(_main, "road_page_buttons", "toolbar/")
	_key(_main.get("road_camera_button"), "cockpit")
	_key(_main.get("road_free_button"), "free")
	_key(_main.get("radio_button"), "radio-button")
	_key(_main.get("road_toolbar"), "toolbar")
	var header: Control = _main.get("road_header")
	if header != null and header.get_child_count() and header.get_child(0).get_child_count():
		_key(header.get_child(0).get_child(0), "brand")
	var pages: Variant = _main.get("road_page_buttons")
	if pages is Dictionary:
		_key(pages.get("Mission"), "mission-button")
		_key(pages.get("Controls"), "controls-button")
	var workspace: Node = _main.get("cockpit_workspace")
	if workspace != null:
		_fields(workspace, "", "mission_content mission_panel systems_content airport_content dashboard_content experiments_content vehicle_card _mission_label _left_title _right_title _map_content _set_a _set_b _runway_start_button")
		_key(workspace.get("_nav"), "map")
		_named_group(workspace.get("_instrument"), "values", "readout/")
		_named_group(workspace, "_pages", "pages/")
		var mission: Node = workspace.get("mission_panel")
		_fields(mission, "mission/", "heading_controls _presets _heading _heading_slider _ignore _landing_precision _authority _time_scale _r6_fields _r6_fuel _r6_rpm _r6_power _r6_assist _r6_gear _r6_atmosphere")
		if mission != null:
			_key(mission.get("launch_row"), "launch")
		var selector: Node = _main.get("road_vehicle_selector")
		if selector != null:
			_key(selector.get("_current"), "vehicle")
		var cameras: Control = workspace.get("viewport_tools")
		if cameras != null:
			for button: Node in cameras.get_children():
				if button is Button:
					_key(button, {"Show aircraft":"reset-camera", "Top view":"top", "−":"zoom-out", "+":"zoom-in"}.get(button.text, _keys.get(button, "cameras/button-%d" % button.get_index())))
	_fields(_main.get("graphics_panel"), "graphics/", "quality_picker scale_slider scale_method_picker msaa_picker anisotropy_picker vsync_toggle cap_picker city_picker cockpit_picker apply_button defaults_button gpu_index_label gpu_next gpu_previous _device_readout _appearance_readout _buffer_readout _quality_readout _measure_readout _gpu_note _scale_readout _status _live_preview")
	_fields(_main.get("flight_records"), "records/", "_status _heading _open _refresh _list _play _slider _timeline _time")
	_fields(_main.get("radio"), "radio/", "station station_index power_button mute_button status volume_control knob")
	_index_aircraft()


# These are the paths produced by scan() in the published Studio's four consoles.
static func _phantom_alias(field: String, index := -1) -> String:
	var slot := ["collective", "vertical_speed_m_s", "pitch", "roll", "yaw", "engine"].find(field)
	if slot >= 0:
		var suffix := "~%d" % (slot + 1) if slot else ""
		return FLOW + "flight_%26_power/axisgrid/axisblock" + suffix + "/control:" + field
	if index < 0:
		return ""
	var pair := ["aileron_trim_deg", "flap_deg", "canard_pitch_deg", "booster_throttle"].find(field)
	var section := "ground_drive_%26_steering/wheelmatrix"
	if pair >= 0:
		section = "flight_surfaces_%26_boosters/pairedmatrix/matrixpair" + ("~%d" % (pair + 1) if pair else "")
	return FLOW + section + "/control:" + field + ":%d" % index


static func _vehicle_alias(family: String, field: String) -> String:
	if family == "r6" and field == "engine":
		return "vehicle/argon/pilot/#controls/console-flow/argon-common/section:engine/control:engine"
	if family == "harpie":
		return "vehicle/harpie/pilot/#controls/console-flow/section:manual_axes/control:" + field
	if family == "ricochet":
		var helm := field in ["throttle", "differential_thrust", "rudder_deg", "reverse_bucket"]
		var group := "propulsion_%26_helm/boat-prop" if helm else "trim_%26_planing/boat-trim"
		return "vehicle/ricochet/pilot/#controls/console-flow/section:" + group + "/control:" + field
	return ""


func _index_aircraft() -> void:
	var phantom: Node = _main.get("road_phantom_panel")
	var deck: Node = _main.get("road_cockpit_deck")
	var vehicle: Node = _main.get("road_vehicle_panel")
	_watch(phantom)
	_watch(vehicle)
	if deck != null:
		_fields(deck, "deck/", "_take _status _alerts _opacity _opacity_value _switch_grid _switch_deck _system_grid _axis_grid _section _detail ecu_host")
		_named_group(deck, "_switches", "deck/switch/")
		_named_group(deck, "_measurements", "deck/measurement/")
		_watch(deck.get("_switch_deck"))
		for toggle: String in ["brakes", "pods", "legs", "wings", "canards", "air-brake"]:
			var toggle_id: String = {"pods":"pod", "wings":"wing", "canards":"canard_fold", "air-brake":"airbrake"}.get(toggle, toggle)
			_aliases["deck/switch/" + toggle] = FLOW + "configuration/configline/twocol/toggle:" + toggle_id
		for row: Dictionary in deck.get("_axes"):
			var path := "deck/" + str(row.spec[1]) + ("/%d" % row.spec[5] if row.spec[5] >= 0 else "")
			var alias := _phantom_alias(row.spec[1], row.spec[5])
			_key(row.slider, path + "/slider", "" if alias.is_empty() else alias + "/slider:" + alias.get_slice("/control:", 1))
			_key(row.actual, path + "/actual")
	if phantom != null:
		_key(phantom, "phantom")
		_fields(phantom, "phantom/", "_ecu _ecu_axes _ecu_header _ecu_manual _ecu_speed _direct_lift _collective_name _collective_input _collective_feedback _flap_warning _ecu_state _mode _actions switch_host")
		for field: String in ["collective", "vertical_speed_m_s"]:
			var slider: Control = phantom.get("_collective" if field == "collective" else "_vertical_speed")
			if slider != null:
				var row_alias := _phantom_alias(field)
				_key(slider.get_parent(), "phantom/" + field + "-input", row_alias)
				_key(slider, "phantom/" + field + "/slider", row_alias + "/slider:" + field)
				_key(slider.get_parent().get("exact"), "phantom/" + field + "/exact")
		for row: Dictionary in phantom.get("_rows"):
			var path := "phantom/" + str(row.field) + ("/%d" % row.index if row.index >= 0 else "")
			# Mirrors keep separate placement IDs and share the original command.
			var mirror: bool = (row.bank == 0 and row.field in ["collective","vertical_speed_m_s","canard_pitch_deg"]) or (row.bank == 4 and row.field == "yaw")
			if mirror:
				path = "phantom/bank/" + path.trim_prefix("phantom/")
			var alias := "" if mirror else _phantom_alias(row.field, row.index)
			_key(row.container, path, alias)
			_key(row.slider, path + "/slider", "" if mirror else alias + "/slider:" + alias.get_slice("/control:", 1))
			_key(row.meter, path + "/meter", "" if mirror else alias + "/readbar")
			_key(row.output, path + "/output", "" if mirror else alias + "/readrow")
	if vehicle != null:
		var prefix := "vehicle/" + str(vehicle.get("_family"))
		_key(vehicle, prefix)
		var sliders: Dictionary = vehicle.get("_sliders")
		for field: String in sliders:
			var alias := _vehicle_alias(vehicle.get("_family"), field)
			_key(sliders[field].row, prefix + "/" + field, alias)
			_key(sliders[field].control, prefix + "/" + field + "/slider", "" if alias.is_empty() else alias + "/slider:" + field)


func _rebuild() -> void:
	if not _rebuild_pending or not is_instance_valid(_hud) or not _hud.is_inside_tree():
		return
	_rebuild_pending = false
	_restore()
	_layers.clear()
	_keys.clear()
	_aliases = ALIASES.duplicate()
	_index_controls()
	# Follow explicit roots only. The recovery dialog, layout grips, child Windows,
	# solver and Developer tools overlay never enter this registry.
	_root(_main.get("road_header"), "header")
	var workspace: Node = _main.get("cockpit_workspace")
	if workspace != null:
		_root(workspace.get("_left_dock"), "mission")
		_root(workspace.get("_right_dock"), "systems")
		_root(workspace.get("_scene_surface"), "live-view")
		_root(workspace.get("_live_state"), "live-state")
		_root(workspace.get("viewport_tools"), "cameras")
		_root(workspace.get("look_controls"), "look-controls")
		_root(workspace.get("_view_compass"), "compass")
		_root(workspace.get("_instrument"), "instruments")
		_root(workspace.get("_flight_strip"), "flight-telemetry")
		_root(workspace.get("quick_controls"), "flight-controls")
		_root(workspace.get("_map_content"), "map-content")
	_root(_main.get("radio"), "radio")
	_root(_main.get("road_down_view"), "down-view")
	_root(_main.get("speedway_panel"), "speedway")
	_root(_main.get("flight_records"), "records")
	_root(_main.get("footer_panel"), "footer")
	_root(_main.get("help_panel"), "controls", "Controls")
	_root(_main.get("graphics_panel"), "graphics", "Graphics")
	_read_design(true)


func _root(node: Control, key: String, page := "Game") -> void:
	if node != null and node.is_inside_tree() and not _layers.has("native/" + _keys.get(node, key)):
		_scan(node, key, "", page)


func _scan(node: Control, key: String, parent: String, page: String) -> void:
	if node in _excluded or str(node.name) in EXCLUDED or node.is_queued_for_deletion():
		return
	if node is Button and (node.text in ["Exit VTX", "Return to live", "Back to game"]
			or (node.text == "Close" and (page == "Graphics" or key.begins_with("records/")))):
		return
	key = _keys.get(node, key)
	var layer := Layer.new()
	layer.control = node
	layer.id = "native/" + key
	layer.alias = _aliases.get(key, "")
	layer.caption = _caption(node, key)
	layer.parent = parent
	layer.page = page
	layer.style_only = key in PROTECTED or parent == "native/header" or key in [
		"records/v_box_container-1", "records/v_box_container-1/h_box_container-1",
		"records/timeline", "records/timeline/h_box_container-1"]
	layer.sample = _appearance(node)
	_layers[layer.id] = layer
	var counts := {}
	for child: Node in node.get_children():
		if not child is Control or child is ScrollBar or child.is_queued_for_deletion():
			continue
		var role := child.get_class().to_snake_case()
		counts[role] = counts.get(role, 0) + 1
		_scan(child, key + "/" + role + "-" + str(counts[role]), layer.id, page)


func _caption(control: Control, key: String) -> String:
	if not control.accessibility_name.is_empty():
		return control.accessibility_name.left(88)
	if control is Button and not control is OptionButton and not control.text.is_empty() and not key.begins_with("controls/binding/"):
		return control.text.left(88)
	if control is Label and (not _keys.has(control) or key == "brand") and not control.text.is_empty() and control.text != "—":
		return control.text.get_slice("\n", 0).left(88)
	if control is Slider and not control.tooltip_text.is_empty():
		return control.tooltip_text.left(88)
	return key.replace("/", " · ").capitalize()


func _appearance(node: Control) -> Dictionary:
	var out := {}
	if node is Label or node is Button or node is LineEdit or node is ItemList:
		out.fontSize = node.get_theme_font_size("font_size")
		out.color = "#" + node.get_theme_color("font_color").to_html(false)
	var states := _states(node)
	if not states.is_empty():
		var box := node.get_theme_stylebox(states[0]) as StyleBoxFlat
		if box != null:
			out.background = "#" + box.bg_color.to_html(box.bg_color.a < 1)
			out.borderColor = "#" + box.border_color.to_html(false)
			out.borderWidth = box.border_width_top
			out.radius = box.corner_radius_top_left
	return out


# Godot leaves hidden containers unsorted until the first time they are opened.
# Ask an empty copy of the native container to lay out inert minimum-size boxes.
# No live widget is moved, shown, duplicated or sent visibility/input signals.
func _measure_children(source: Container, bounds: Vector2, slots: Dictionary) -> void:
	var shell := ClassDB.instantiate(source.get_class()) as Container
	if source is GridContainer:
		shell.columns = source.columns
	if source is BoxContainer:
		if shell.vertical != source.vertical:
			shell.vertical = source.vertical
		shell.alignment = source.alignment
	if source is ScrollContainer:
		shell.horizontal_scroll_mode = source.horizontal_scroll_mode
		shell.vertical_scroll_mode = source.vertical_scroll_mode
	for value: String in ["separation", "h_separation", "v_separation"]:
		if source.has_theme_constant(value):
			shell.add_theme_constant_override(value, source.get_theme_constant(value))
	if source.has_theme_stylebox("panel"):
		shell.add_theme_stylebox_override("panel", source.get_theme_stylebox("panel"))
	var proxies := {}
	for child: Node in source.get_children():
		if not child is Control or not child.visible or child is ScrollBar:
			continue
		var proxy := Control.new()
		proxy.custom_minimum_size = child.get_combined_minimum_size()
		proxy.size_flags_horizontal = child.size_flags_horizontal
		proxy.size_flags_vertical = child.size_flags_vertical
		proxy.size_flags_stretch_ratio = child.size_flags_stretch_ratio
		shell.add_child(proxy)
		proxies[child] = proxy
	shell.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	shell.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	shell.modulate = Color.TRANSPARENT
	_hud.add_child(shell)
	shell.size = bounds
	shell.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for child: Control in proxies:
		slots[child] = proxies[child].get_rect()
	shell.free()


func _options_rect(area: Vector2, controls: bool) -> Rect2:
	var studio: Control = _main.get("developer_studio")
	if studio == null:
		return Rect2(Vector2.ZERO, area)
	var top := (studio.get("_header_panel") as Control).get_combined_minimum_size().y
	var rail := studio.get("_rail") as Control
	if rail.get_parent() != studio.get("_header"):
		top += rail.get_combined_minimum_size().y
	var inset := preload("res://tools/studio_window.gd").page_margins(area.x, controls)
	return Rect2(inset + Vector2(0, top), area - Vector2(0, top) - 2.0 * inset)


func catalog() -> Dictionary:
	_rebuild()
	var area := _hud.get_viewport().get_visible_rect().size.max(Vector2.ONE)
	var items := []
	var homes := {}
	var slots := {}
	for layer: Layer in _layers.values():
		var node := layer.control
		if not is_instance_valid(node) or not node.is_inside_tree():
			continue
		# Remove our visual offsets and scale, including ancestors. Reopening an
		# edited layout must never bake its previous translation into the home box.
		var transform := node.get_transform()
		if not layer.geometry.is_empty():
			transform = Transform2D(node.rotation, layer.original_scale, 0, node.position - layer.translation)
		var parent := node.get_parent_control()
		var extent := node.size.max(node.get_combined_minimum_size())
		if not node.is_visible_in_tree() and layer.page != "Game" and layer.parent.is_empty():
			var panel := _options_rect(area, layer.page == "Controls")
			transform = Transform2D(0, panel.position)
			extent = panel.size
		elif parent != null:
			if slots.has(node):
				transform = Transform2D(0, slots[node].position)
				extent = slots[node].size
			transform = homes.get(parent, parent.get_global_transform()) * transform
		if node is Container and not node.is_visible_in_tree():
			_measure_children(node, extent, slots)
		homes[node] = transform
		var rect := transform * Rect2(Vector2.ZERO, extent)
		var item := {"id":layer.id, "name":layer.caption, "kind":node.get_class(), "parent":layer.parent,
			"page":layer.page, "visible":node.is_visible_in_tree(), "x":rect.position.x, "y":rect.position.y,
			"w":rect.size.x, "h":rect.size.y}
		if layer.style_only:
			item.styleOnly = true
		if not layer.alias.is_empty():
			item.alias = layer.alias
		item.merge(layer.sample)
		items.append(item)
	return {"w":area.x, "h":area.y, "items":items}


func _read_design(force := false) -> void:
	if _rebuild_pending:
		return
	var doc := _profile.get_document()
	var theme := {}
	for field: String in StudioProfile.DEFAULT_DOCUMENT.theme:
		if doc.theme.has(field) and doc.theme[field] != StudioProfile.DEFAULT_DOCUMENT.theme[field]:
			theme[field] = doc.theme[field]
	# Avoid reskinning the tree on every mouse motion in the floating-panel editor.
	var layers := {}
	var aliases := _aliases.values()
	for id: String in doc.layers:
		if _layers.has(id) or id in aliases:
			layers[id] = doc.layers[id]
	var next := {"canvas":doc.canvas, "layers":layers, "theme":theme}
	if not force and _design == next:
		return
	_restore()
	_design = next
	_canvas = Vector2(doc.canvas.w, doc.canvas.h)
	if layers.is_empty() and theme.is_empty():
		return
	var inherited := {}
	for layer: Layer in _layers.values():
		if not is_instance_valid(layer.control):
			continue
		var style: Dictionary = layers.get(layer.alias, {}).duplicate()
		style.merge(layers.get(layer.id, {}), true)
		var text: Dictionary = inherited.get(layer.parent, {}).duplicate()
		for field: String in INHERIT:
			if style.has(field):
				text[field] = style[field]
		if not text.is_empty():
			inherited[layer.id] = text
			style.merge(text)
		if style.is_empty() and theme.is_empty():
			continue
		_apply_style(layer, style, theme)
		if not layer.style_only:
			_place(layer, style)


func _restore() -> void:
	for layer: Layer in _layers.values():
		for undo: Callable in layer.rollback:
			if undo.is_valid():
				undo.call()
		layer.rollback.clear()
		if not layer.geometry.is_empty() and is_instance_valid(layer.control):
			layer.geometry.clear()
			_transform(layer, Vector2.ZERO, layer.original_scale)
	_fonts.clear()


func _exit_tree() -> void:
	if is_instance_valid(_profile) and _profile.changed.is_connected(_read_design):
		_profile.changed.disconnect(_read_design)
	_restore()


static func _number(value: Variant, low: float, high: float, fallback := 0.0) -> float:
	if (value is float or value is int) and is_finite(value):
		return clampf(value, low, high)
	return fallback


static func _colour(value: Variant, fallback: Color) -> Color:
	var parsed: Variant = StudioProfile.parse_colour(value)
	return parsed if parsed is Color else fallback


# Save only changed properties. A reset must not rewrite a new reading, disabled
# state, selection, original theme resource or a game's own visibility decision.
static func _restore_value(node: Control, key: String, old: Variant, applied: Variant) -> void:
	if is_instance_valid(node) and node.get(key) == applied:
		node.set(key, old)


func _change(layer: Layer, key: String, value: Variant) -> void:
	var old: Variant = layer.control.get(key)
	if old != value:
		layer.rollback.append(_restore_value.bind(layer.control, key, old, value))
		layer.control.set(key, value)


func _override(layer: Layer, group: String, key: String, value: Variant, target: Control = null) -> void:
	var node := target if target != null else layer.control
	var setter := Callable(node, "add_theme_" + group + "_override")
	if node.call("has_theme_" + group + "_override", key):
		var original: Variant = node.call("get_theme_" + group, key)
		if value == original:
			return
		layer.rollback.append(setter.bind(key, original))
	else:
		layer.rollback.append(Callable(node, "remove_theme_" + group + "_override").bind(key))
	setter.call(key, value)


static func _stack(studio: Control, node: Control, original: int, target: int) -> void:
	if is_instance_valid(node):
		node.z_index = original if studio.visible else target


func _place(layer: Layer, style: Dictionary) -> void:
	var node := layer.control
	var opacity := float(style.get("opacity", 100)) / 100.0
	if style.get("hidden", false) or opacity <= 0.0:
		# Leave visible untouched. Many mission widgets use it as application state.
		opacity = 0.0
		_change(layer, "mouse_behavior_recursive", Control.MOUSE_BEHAVIOR_DISABLED)
		_change(layer, "focus_behavior_recursive", Control.FOCUS_BEHAVIOR_DISABLED)
	if opacity < 1.0:
		_change(layer, "modulate", Color(node.modulate, node.modulate.a * opacity))
	if style.has("z"):
		var studio: Control = _main.get("developer_studio")
		if studio != null and layer.page == "Game":
			# A raised game widget must never draw above Options or its return controls.
			var sync := _stack.bind(studio, node, node.z_index, int(style.z))
			studio.visibility_changed.connect(sync)
			layer.rollback.append(studio.visibility_changed.disconnect.bind(sync))
			layer.rollback.append(_restore_value.bind(node, "z_index", node.z_index, int(style.z)))
			sync.call()
		else:
			_change(layer, "z_index", int(style.z))
	if not (style.has("x") or style.has("y") or style.has("w") or style.has("h")):
		return
	layer.original_scale = node.scale
	layer.geometry = style
	var refresh := _queue_transform.bind(layer)
	node.item_rect_changed.connect(refresh)
	layer.rollback.append(node.item_rect_changed.disconnect.bind(refresh))
	var parent := node.get_parent_control()
	if parent is Container:
		parent.sort_children.connect(refresh)
		layer.rollback.append(parent.sort_children.disconnect.bind(refresh))
	_update_transform(layer)


func _resize() -> void:
	for layer: Layer in _layers.values():
		if not layer.geometry.is_empty():
			_queue_transform(layer)


func _queue_transform(layer: Layer) -> void:
	if not layer.pending and not layer.writing:
		layer.pending = true
		_update_transform.call_deferred(layer)


func _update_transform(layer: Layer) -> void:
	layer.pending = false
	var node := layer.control
	var style := layer.geometry
	if style.is_empty() or not is_instance_valid(node) or not node.is_inside_tree():
		return
	var unit := node.get_viewport().get_visible_rect().size / _canvas
	var parent := node.get_parent_control()
	if parent != null:
		unit /= parent.get_global_transform().get_scale().abs().max(Vector2(0.001, 0.001))
	var factor := layer.original_scale
	if style.get("w", 0.0) > 0.0 and node.size.x > 0.0:
		factor.x = float(style.w) * unit.x / node.size.x
	if style.get("h", 0.0) > 0.0 and node.size.y > 0.0:
		factor.y = float(style.h) * unit.y / node.size.y
	_transform(layer, Vector2(style.get("x", 0.0), style.get("y", 0.0)) * unit, factor)


func _transform(layer: Layer, offset: Vector2, factor: Vector2) -> void:
	# A Container can replace any or all of our offsets during layout. Subtract
	# only offsets still present, using anchors so a viewport resize cannot drift.
	var node := layer.control
	var current := Vector2(node.offset_left, node.offset_top)
	for axis in 2:
		if not is_equal_approx(current[axis], layer.written[axis]):
			layer.translation[axis] = 0.0
	layer.writing = true
	if not offset.is_equal_approx(layer.translation):
		node.position += offset - layer.translation
	if not node.scale.is_equal_approx(factor):
		node.scale = factor
	layer.translation = offset
	layer.written = Vector2(node.offset_left, node.offset_top)
	layer.writing = false


func _apply_style(layer: Layer, style: Dictionary, theme: Dictionary) -> void:
	var node := layer.control
	var field: Control = node.get_line_edit() if node is SpinBox else node
	if field is Label or field is Button or field is LineEdit or field is ItemList or field is ProgressBar:
		_text_style(layer, field, style, theme)
	# A visual caption must not replace a user binding, live value, vehicle
	# identity or selection. Text changes never emit pressed or value_changed.
	if style.get("label") is String and not style.label.is_empty() and not layer.style_only:
		var caption: bool = field is Button and not field is OptionButton and not field.text.is_empty() \
			and not layer.id.begins_with("native/controls/binding/")
		if caption or (field is Label and (not _keys.has(field) or layer.id == "native/brand") and field.text == layer.caption):
			_change(layer, "text", style.label.left(100))
	if node is BoxContainer or node is GridContainer or node is FlowContainer:
		var gap := _number(style.get("gap", theme.get("gap")), 0, 100, -1)
		if gap >= 0:
			for name: String in (["separation"] if node is BoxContainer else ["h_separation", "v_separation"]):
				_override(layer, "constant", name, int(gap))
		if node is GridContainer and style.has("cols"):
			_change(layer, "columns", int(_number(style.cols, 1, 12, node.columns)))
		if node is BoxContainer and style.get("justify") in ["start", "center", "end"]:
			_change(layer, "alignment", ["start", "center", "end"].find(style.justify))
	_surface(layer, field, style, theme)


func _text_style(layer: Layer, node: Control, style: Dictionary, theme: Dictionary) -> void:
	var family: Variant = style.get("font", theme.get("font"))
	var weight := str(int(style.weight)) if style.has("weight") else ""
	if (family is String and not family.is_empty()) or weight.is_valid_int():
		var face := str(family).left(100) if family is String else "Segoe UI"
		var font_key := [face, weight]
		if not _fonts.has(font_key):
			var font := SystemFont.new()
			font.font_names = PackedStringArray([face, "Segoe UI", "sans-serif"])
			font.font_weight = clampi(int(weight), 300, 900) if weight.is_valid_int() else 400
			_fonts[font_key] = font
		_override(layer, "font", "font", _fonts[font_key], node)
	var size := _number(style.get("fontSize"), 0, 160)
	if size == 0 and theme.has("fontSize"):
		size = node.get_theme_font_size("font_size") * _number(theme.fontSize, 10, 40, 16) / 16.0
	if size > 0:
		_override(layer, "font_size", "font_size", maxi(1, roundi(size)), node)
	var ink := node.get_theme_color("font_color")
	var role := "text"
	if ink.g > ink.b + 0.25 and ink.g >= ink.r:
		role = "accent"
	elif ink.v < 0.78:
		role = "muted"
	elif layer.id.begins_with("native/readout/") or layer.id.ends_with("/output"):
		role = "feedback"
	var base: Variant = style.get("color", theme.get(role, theme.get("text")))
	if base != null:
		var colour := _colour(base, ink)
		_override(layer, "color", "font_color", colour, node)
		if node is Button:
			for state: String in ["hover", "pressed", "hover_pressed", "focus"]:
				_override(layer, "color", "font_" + state + "_color", colour, node)
	if node is Button and not style.has("color") and theme.has("accent") and not theme.has("text"):
		_override(layer, "color", "font_pressed_color", _colour(theme.accent, ink), node)
	if style.get("align") in ["left", "center", "right"] and node == layer.control:
		var align := ["left", "center", "right"].find(style.align)
		if node is Label:
			_change(layer, "horizontal_alignment", align)
		elif node is Button or node is LineEdit:
			_change(layer, "alignment", align)


static func _states(node: Control) -> Array:
	if node is PanelContainer or node is Panel or node is ScrollContainer or node is ItemList:
		return ["panel"]
	if node is Button:
		return ["normal", "hover", "pressed", "hover_pressed", "disabled"]
	if node is Label:
		return ["normal"]
	if node is LineEdit:
		return ["normal", "read_only"]
	if node is ProgressBar:
		return ["background"]
	if node is Slider:
		return ["slider"]
	return []


func _surface(layer: Layer, node: Control, style: Dictionary, theme: Dictionary) -> void:
	var states := _states(node)
	var panel := node is PanelContainer or node is Panel
	var background: Variant = style.get("background")
	if background == null and panel:
		background = theme.get("panel" if layer.parent.is_empty() else "panel2", theme.get("bg"))
	if background == null and node is Button:
		background = theme.get("panel2")
	if node is ProgressBar or node is Slider:
		background = style.get("track", background)
		var fill: Variant = style.get("feedback", theme.get("feedback")) if node is ProgressBar else style.get("accent", theme.get("accent"))
		if fill is String:
			var active := StyleBoxFlat.new()
			active.bg_color = _colour(fill, Color.WHITE)
			if node is ProgressBar:
				_override(layer, "stylebox", "fill", active)
			else:
				for part: String in ["grabber_area", "grabber_area_highlight"]:
					_override(layer, "stylebox", part, active)
	var themed := panel or node is Button or node is LineEdit
	var border: Variant = style.get("borderColor", theme.get("line") if themed else null)
	var radius := _number(style.get("radius", theme.get("radius") if themed else null), 0, 100, -1)
	var width := _number(style.get("borderWidth"), 0, 30, -1)
	var padding := _number(style.get("padding"), 0, 100, -1)
	var height := _number(style.get("sliderHeight"), 4, 200, 8 if style.get("slider") == "thick" else -1) if node is Slider else -1.0
	if background == null and border == null and maxf(maxf(radius, width), maxf(padding, height)) < 0:
		return
	for state: String in ([""] if states.is_empty() else states):
		var original := node.get_theme_stylebox(state) as StyleBoxFlat if not state.is_empty() else null
		var box := original.duplicate() as StyleBoxFlat if original != null else StyleBoxFlat.new()
		if original == null:
			box.bg_color = Color.TRANSPARENT
		box.bg_color = _colour(background, box.bg_color)
		box.border_color = _colour(border, box.border_color)
		if width >= 0:
			box.set_border_width_all(int(width))
		if radius >= 0:
			box.set_corner_radius_all(int(radius))
		if padding >= 0:
			box.set_content_margin_all(padding)
		if height >= 0:
			box.content_margin_top = height / 2
			box.content_margin_bottom = height / 2
		if state.is_empty():
			# Draw on containers without inserting a child into their layout.
			var draw := _draw_backdrop.bind(node, box)
			node.draw.connect(draw)
			layer.rollback.append(_remove_backdrop.bind(node, draw))
			node.queue_redraw()
		else:
			_override(layer, "stylebox", state, box, node)


static func _draw_backdrop(node: Control, box: StyleBoxFlat) -> void:
	node.draw_style_box(box, Rect2(Vector2.ZERO, node.size))


static func _remove_backdrop(node: Control, draw: Callable) -> void:
	if is_instance_valid(node):
		node.draw.disconnect(draw)
		node.queue_redraw()
