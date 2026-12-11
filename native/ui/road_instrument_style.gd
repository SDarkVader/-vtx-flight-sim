extends RefCounted
## The bundled Road workspace faces from public/vendor/fonts/workspace.css.

const BODY = preload("fonts/dm-sans.ttf")
const DISPLAY = preload("fonts/space-grotesk.ttf")
const RULE := Color("#526879")
const INK := Color("#eef2ed")
const SELECTED := Color("#d4f66a")

static var _workspace: Theme
static var _cockpit_themes := {}
static var _cursors: Array[ImageTexture] = []


static func workspace_theme() -> Theme:
	if _workspace == null:
		_workspace = Theme.new()
		_workspace.default_font = BODY
		_workspace.default_font_size = 14
	return _workspace


static func cockpit_theme(family := "Segoe UI") -> Theme:
	if not _cockpit_themes.has(family):
		# Road's cockpit stylesheet uses the Windows system UI face.
		var font := SystemFont.new()
		font.font_names = PackedStringArray([family, "Segoe UI", "sans-serif"])
		var result := Theme.new()
		result.default_font = font
		result.default_font_size = 13
		_cockpit_themes[family] = result
	return _cockpit_themes[family]


static func rule(background := Color.TRANSPARENT, edge := RULE) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = edge
	style.border_width_top = 1
	style.content_margin_left = 5.0
	style.content_margin_right = 5.0
	style.content_margin_top = 4.0
	style.content_margin_bottom = 4.0
	return style


static func style_key(button: Button) -> void:
	button.add_theme_stylebox_override("normal", rule())
	button.add_theme_stylebox_override("disabled", rule())
	button.add_theme_stylebox_override("pressed", rule(Color("#172f2b"), SELECTED))
	button.add_theme_stylebox_override("hover", rule(Color("#233c47"), INK))
	button.add_theme_stylebox_override("hover_pressed", rule(Color("#234537"), SELECTED))
	button.add_theme_color_override("font_color", INK)
	button.add_theme_color_override("font_pressed_color", SELECTED)


static func style_axis(slider: HSlider) -> void:
	if _cursors.is_empty():
		for tint: Color in [INK, SELECTED, Color("#8c9ea7")]:
			var image := Image.create_empty(12, 18, false, Image.FORMAT_RGBA8)
			image.fill_rect(Rect2i(4, 2, 4, 14), tint)
			image.fill_rect(Rect2i(2, 2, 8, 2), tint)
			_cursors.append(ImageTexture.create_from_image(image))
	var rail := StyleBoxFlat.new()
	rail.bg_color = RULE
	rail.content_margin_top = 1.0
	rail.content_margin_bottom = 1.0
	slider.add_theme_stylebox_override("slider", rail)
	for style: String in ["grabber_area", "grabber_area_highlight"]:
		slider.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	for index: int in _cursors.size():
		slider.add_theme_icon_override(["grabber", "grabber_highlight", "grabber_disabled"][index], _cursors[index])
