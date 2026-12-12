extends RefCounted

signal changed

const Exchange = preload("res://tools/exchange_file.gd")
const PROFILE_PATH := "user://vaderland-console-layouts.json"
const DEFAULT_NAME := "Road default"
const MAX_IMPORT_BYTES := 2_000_000
const MAX_LAYERS := 3000
const MAX_NAME_LENGTH := 100
const NUMERIC_BOUNDS := {
	"x": Vector2(-4000, 4000), "y": Vector2(-3000, 3000),
	"w": Vector2(0, 3840), "h": Vector2(0, 2160),
	"opacity": Vector2(0, 100), "order": Vector2(-100, 100), "z": Vector2(-100, 999),
	"native_scale_percent": Vector2(50, 150),
	"fontSize": Vector2(0, 160), "borderWidth": Vector2(0, 30), "radius": Vector2(0, 100),
	"padding": Vector2(0, 100), "margin": Vector2(0, 150), "gap": Vector2(0, 100),
	"cols": Vector2(1, 12), "sliderHeight": Vector2(4, 200),
}
const THEME_BOUNDS := {
	"fontSize": Vector2(10, 40), "panelWidth": Vector2(200, 1600), "headerHeight": Vector2(35, 250),
	"footerHeight": Vector2(25, 200), "radius": Vector2(0, 40), "gap": Vector2(0, 40),
}
const LAYER_CHOICES := {
	"align": ["left", "center", "right"], "flow": ["column", "row", "grid"],
	"justify": ["start", "center", "end", "space-between", "space-around", "space-evenly"],
	"items": ["start", "center", "end", "stretch"], "slider": ["standard", "thick", "round thumb", "vertical"],
	"readback": ["show", "hide"], "range": ["show", "hide"],
}
const DEFAULT_DOCUMENT := {
	"version": 2.0,
	"canvas": {"w": 1920.0, "h": 1080.0},
	"theme": {
		"font": "Segoe UI", "fontSize": 16.0, "panelWidth": 762.0, "headerHeight": 52.0,
		"footerHeight": 29.0, "hudDock": "top", "dock": "right", "accent": "#d5e985",
		"feedback": "#83d6cd", "bg": "#111617", "panel": "#171d1e", "panel2": "#1d2425",
		"line": "#374243", "text": "#e3ebea", "muted": "#9eaeaf", "radius": 2.0, "gap": 5.0,
	},
	"layers": {},
	"name": DEFAULT_NAME,
}

var _path := PROFILE_PATH
var _profiles := {DEFAULT_NAME: DEFAULT_DOCUMENT}
var _active := DEFAULT_NAME
var _draft: Dictionary = {}
var _load_error := OK


func load_profiles(path := PROFILE_PATH) -> Error:
	if is_arranging():
		return ERR_BUSY
	_path = path
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_load_error = FileAccess.get_open_error()
		if _load_error == ERR_FILE_NOT_FOUND:
			_load_error = OK
			_profiles = {DEFAULT_NAME: DEFAULT_DOCUMENT}
			_active = DEFAULT_NAME
			_draft = {}
			changed.emit()
		return _load_error
	var length := file.get_length()
	if length <= 0 or length > Exchange.MAX_DOCUMENT_BYTES:
		_load_error = ERR_FILE_CORRUPT
		return _load_error
	var bytes := file.get_buffer(length)
	file.close()
	var parser := JSON.new()
	if bytes.size() != length or parser.parse(Exchange.utf8(bytes)) != OK \
			or not parser.data is Dictionary:
		_load_error = ERR_FILE_CORRUPT
		return _load_error
	var library: Dictionary = parser.data
	var profiles: Variant = library.get("profiles")
	if not profiles is Dictionary or not library.get("active") is String \
			or not profiles.has(library.active):
		_load_error = ERR_FILE_CORRUPT
		return _load_error
	for profile_name: Variant in profiles:
		var document: Variant = profiles[profile_name]
		if not validate_document(document) or document.name != profile_name:
			_load_error = ERR_FILE_CORRUPT
			return _load_error
	var active: String = library.active
	var old_default: Dictionary = profiles.get(DEFAULT_NAME, {})
	_load_error = OK
	if old_default != DEFAULT_DOCUMENT:
		profiles[DEFAULT_NAME] = DEFAULT_DOCUMENT
		if not old_default.is_empty():
			var recovered_name := "Road default (previous edit)"
			var suffix := 2
			while profiles.has(recovered_name):
				recovered_name = "Road default (previous edit %d)" % suffix
				suffix += 1
			old_default.name = recovered_name
			profiles[recovered_name] = old_default
			if active == DEFAULT_NAME:
				active = recovered_name
		_load_error = _write_profiles(profiles, active)
	_profiles = profiles
	_active = active
	_draft.clear()
	changed.emit()
	return _load_error


static func decode_document(bytes: PackedByteArray) -> Dictionary:
	if bytes.is_empty() or bytes.size() > MAX_IMPORT_BYTES:
		return {}
	var parser := JSON.new()
	if parser.parse(Exchange.utf8(bytes)) != OK or not validate_document(parser.data):
		return {}
	return parser.data


static func encode_document(document: Dictionary) -> PackedByteArray:
	if not validate_document(document):
		return PackedByteArray()
	# The published Studio imports through an exact 2 MB byte limit.
	var bytes := JSON.stringify(document, "", false, true).to_utf8_buffer()
	return bytes if bytes.size() <= MAX_IMPORT_BYTES else PackedByteArray()


static func validate_document(document: Variant) -> bool:
	if not document is Dictionary or document.get("version") != 2 \
			or not document.get("canvas") is Dictionary or not document.get("theme") is Dictionary \
			or not document.get("layers") is Dictionary or not document.get("name") is String \
			or document.name.is_empty() or document.name.length() > MAX_NAME_LENGTH:
		return false
	var canvas: Dictionary = document.canvas
	if not _between(canvas.get("w"), 640.0, 3840.0) or not _between(canvas.get("h"), 480.0, 2160.0):
		return false
	if not _valid_appearance(document.theme, true):
		return false
	var layers: Dictionary = document.layers
	if layers.size() > MAX_LAYERS:
		return false
	for key: Variant in layers:
		if not key is String or not _valid_layer_id(key) or not layers[key] is Dictionary:
			return false
		if not _valid_appearance(layers[key], false):
			return false
	return true


# Check only fields this version understands. Studio extensions survive round trips.
static func _valid_appearance(style: Dictionary, theme: bool) -> bool:
	var bounds := THEME_BOUNDS if theme else NUMERIC_BOUNDS
	var colours := ["accent", "feedback", "bg", "panel", "panel2", "line", "text", "muted"] if theme \
		else ["color", "background", "borderColor", "accent", "feedback", "track"]
	var choices := {"dock":["right", "left", "bottom"], "hudDock":["top", "bottom"]} if theme else LAYER_CHOICES
	for key: Variant in style:
		if not (key is String or key is StringName):
			return false
		var value: Variant = style[key]
		if bounds.has(key):
			if not _between(value, bounds[key].x, bounds[key].y):
				return false
		elif key in colours:
			if parse_colour(value) == null:
				return false
		elif choices.has(key):
			if not value is String or not value in choices[key]:
				return false
		elif key == "font":
			if not _valid_font(value):
				return false
		elif not theme:
			if key in ["hidden", "native_forward_anchor", "native_bottom_anchor"] and not value is bool:
				return false
			if key == "label" and (not value is String or value.length() > MAX_NAME_LENGTH):
				return false
			if key == "weight":
				if value is String:
					if value not in ["300", "400", "500", "600", "700", "800", "900"]:
						return false
				elif not _between(value, 300, 900) or fmod(value, 100.0) != 0:
					return false
	return true


static func _valid_font(value: Variant) -> bool:
	# The in-game picker also accepts the name of an installed font.
	return value is String and not value.strip_edges().is_empty() and value.length() <= MAX_NAME_LENGTH \
		and not value.contains("\n") and not value.contains("\r")


static func parse_colour(value: Variant) -> Variant:
	if not value is String or value.length() > MAX_NAME_LENGTH:
		return null
	var css: String = value.to_lower()
	if css == "transparent":
		return Color.TRANSPARENT
	if css.begins_with("#") and Color.html_is_valid(css):
		return Color.html(css)
	var fn := css.get_slice("(", 0)
	if fn not in ["rgb", "rgba", "hsl", "hsla"] or not css.ends_with(")"):
		return null
	var parts := css.substr(fn.length() + 1, css.length() - fn.length() - 2).split(",")
	if parts.size() != fn.length():
		return null
	var rgba := Color.WHITE
	for i in parts.size():
		var text := parts[i].strip_edges()
		var percent := text.ends_with("%")
		var number := text.trim_suffix("%")
		if not number.is_valid_float() or not is_finite(number.to_float()):
			return null
		var scale := 100.0 if percent else (1.0 if i == 3 else 255.0)
		if fn.begins_with("hsl") and i != 3:
			if percent != (i > 0):
				return null
			if i == 0:
				rgba[i] = fposmod(number.to_float(), 360.0) / 360.0
				continue
			scale = 100.0
		rgba[i] = clampf(number.to_float() / scale, 0, 1)
	if fn.begins_with("hsl"):
		var lightness := rgba.b
		var brightness := lightness + rgba.g * minf(lightness, 1.0 - lightness)
		var saturation := 0.0 if brightness == 0.0 else 2.0 * (1.0 - lightness / brightness)
		return Color.from_hsv(rgba.r, saturation, brightness, rgba.a)
	return rgba


static func _valid_layer_id(layer_id: String) -> bool:
	return layer_id.length() <= 500 and layer_id not in ["__proto__", "constructor", "prototype"]


static func _between(value: Variant, low: float, high: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) \
		and float(value) >= low and float(value) <= high


static func _profile_name(requested: String, current: String) -> String:
	return requested.left(MAX_NAME_LENGTH) if not requested.is_empty() else current


func _current_document() -> Dictionary:
	return _draft if is_arranging() else _profiles[_active]


func get_document() -> Dictionary:
	return _current_document().duplicate(true)


func get_theme_settings() -> Dictionary:
	return (_current_document().theme as Dictionary).duplicate()


func get_layout(layer_ids: Array) -> Dictionary:
	var document := _current_document()
	var layout := {"canvas": document.canvas.duplicate(), "layers": {}}
	for layer_id: String in layer_ids:
		if document.layers.has(layer_id):
			layout.layers[layer_id] = document.layers[layer_id].duplicate(true)
	return layout


func get_active_name() -> String:
	return _active


func list_profiles() -> Array:
	var names := _profiles.keys()
	names.sort()
	return names


func select_profile(profile_name: String) -> Error:
	if is_arranging():
		return ERR_BUSY
	if not _profiles.has(profile_name):
		return ERR_DOES_NOT_EXIST
	if _active == profile_name:
		return OK
	return _commit(_profiles, profile_name)


func apply_document(document: Dictionary, profile_name := "") -> Error:
	if is_arranging():
		return ERR_BUSY
	if _load_error != OK:
		return _load_error
	if not validate_document(document):
		return ERR_INVALID_DATA
	var copy := document.duplicate(true)
	copy.name = _profile_name(profile_name, document.name)
	var bytes := encode_document(copy)
	if bytes.is_empty():
		return ERR_OUT_OF_MEMORY
	# Compare JSON values with Godot's JSON number type before checking for a name collision.
	copy = decode_document(bytes)
	if copy.is_empty():
		return ERR_INVALID_DATA
	if _profiles.has(copy.name) and _profiles[copy.name] != copy:
		return ERR_ALREADY_EXISTS
	if copy.name == _active and _profiles[_active] == copy:
		return OK
	var profiles := _profiles.duplicate()
	profiles[copy.name] = copy
	return _commit(profiles, copy.name)


func begin_arrange() -> bool:
	if is_arranging() or _load_error != OK:
		return false
	_draft = get_document()
	changed.emit()
	return true


func is_arranging() -> bool:
	return not _draft.is_empty()


func set_layer_offset(layer_id: String, offset: Vector2, forward_anchor := false, bottom_anchor := false) -> void:
	if not offset.is_finite():
		return
	# Preserve subpixel placement without storing floating-point noise from a drag.
	offset = offset.snapped(Vector2(0.125, 0.125))
	set_layer_adjustments(layer_id, {"x": clampf(offset.x, NUMERIC_BOUNDS.x.x, NUMERIC_BOUNDS.x.y),
		"y": clampf(offset.y, NUMERIC_BOUNDS.y.x, NUMERIC_BOUNDS.y.y)}, forward_anchor, bottom_anchor)


func set_layer_adjustments(layer_id: String, adjustments: Dictionary, forward_anchor := false, bottom_anchor := false) -> void:
	if not is_arranging() or layer_id.is_empty() or not _valid_layer_id(layer_id) or adjustments.is_empty():
		return
	var layers: Dictionary = _draft.layers
	if layers.size() >= MAX_LAYERS and not layers.has(layer_id):
		return
	var initial: Dictionary = layers.get(layer_id, {})
	var next := initial.duplicate()
	for field: String in adjustments:
		var value: Variant = adjustments[field]
		if field == "hidden":
			if not value is bool:
				return
		elif not NUMERIC_BOUNDS.has(field) or not _between(value, NUMERIC_BOUNDS[field].x, NUMERIC_BOUNDS[field].y):
			return
		next[field] = value
	if forward_anchor:
		next.native_forward_anchor = true
	elif bottom_anchor:
		next.native_bottom_anchor = true
	if next == initial:
		return
	layers[layer_id] = next
	changed.emit()


func set_layout_font(family: String) -> void:
	var name := family.strip_edges()
	if not is_arranging() or not _valid_font(name) or _draft.theme.get("font") == name:
		return
	_draft.theme.font = name
	changed.emit()


func set_arrangement(profile_name: String = "") -> Error:
	if not is_arranging():
		return ERR_UNCONFIGURED
	var name := _profile_name(profile_name, _active)
	if name == DEFAULT_NAME or (_active == DEFAULT_NAME and name.strip_edges().is_empty()) \
			or (_profiles.has(name) and name != _active):
		return ERR_ALREADY_EXISTS
	var document := _draft.duplicate(true)
	document.name = name
	if encode_document(document).is_empty():
		return ERR_OUT_OF_MEMORY
	var profiles := _profiles.duplicate()
	profiles[name] = document
	return _commit(profiles, name)


func cancel_arrangement() -> void:
	if is_arranging():
		_draft.clear()
		changed.emit()


func _commit(profiles: Dictionary, active: String) -> Error:
	if _load_error != OK:
		return _load_error
	var error := _write_profiles(profiles, active)
	if error == OK:
		_profiles = profiles
		_active = active
		_draft = {}
		changed.emit()
	return error


func _write_profiles(profiles: Dictionary, active: String) -> Error:
	var bytes := JSON.stringify({"profiles": profiles, "active": active}, "", false, true).to_utf8_buffer()
	if bytes.size() > Exchange.MAX_DOCUMENT_BYTES:
		return ERR_OUT_OF_MEMORY
	return Exchange.save_copy(_path, bytes)
