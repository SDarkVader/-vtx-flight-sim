extends RefCounted
## Variable typefaces packaged with the original VTX Road workspace.
const SANS = preload("fonts/dm-sans.ttf")
const GROTESK = preload("fonts/space-grotesk.ttf")
static var BODY := _weight(SANS, 550)
static var MEDIUM := _weight(SANS, 650)
static var DISPLAY := _weight(GROTESK, 700)
static var READOUT := _face("Consolas", 700)


# Preserve the font rasterizer's antialiasing without filtering the glyph
# atlas a second time. Leave maps, camera feeds and artwork on their own filters.
static func fit_text(node: Node) -> void:
	if node is Label or node is LineEdit or node is RichTextLabel or node is Button or node is TextEdit:
		if node.texture_filter == CanvasItem.TEXTURE_FILTER_PARENT_NODE:
			node.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


static func _weight(base: Font, weight: int) -> FontVariation:
	var font := FontVariation.new()
	font.base_font = base
	# Godot resolves the axis by its full name. The string "wght" silently leaves the light face active.
	font.variation_opentype = {"weight": weight}
	return font


static func _face(family: String, weight: int) -> SystemFont:
	var face := SystemFont.new()
	face.font_names = PackedStringArray([family, "Segoe UI", "sans-serif"])
	face.font_weight = weight
	return face


const RULE := Color("#42586a")
const COMMAND := Color("#d4f66a")
const FEEDBACK := Color("#9fe6d6")
# Engineering Inspection's base surfaces. Keep authored layer overrides independent.
const PAGE := Color("#0a111b")
const HEADER := Color("#0c1520")
const RAIL := Color("#0b1420")
const PANEL := Color("#101c2a")
const RAISED := Color("#132232")
const FIELD := Color("#0a1623")
const BORDER := Color("#233344")
const ACTIVE := Color("#112c31")
const INK := Color("#ebf1f6")
const MUTED := Color("#a1b2c4")
const SELECTED := Color("#75e5c7")
const HOVER := Color("#a7f3dd")

static var _workspace: Theme
static var _cockpit_themes := {}
static var _cursors := {}


## Use the same product signature on the HUD and each full-screen page.
static func style_wordmark(label: Label, size: int) -> void:
	label.text = "VTX"
	label.add_theme_font_override("font", DISPLAY)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", INK)
	label.add_theme_constant_override("shadow_offset_y", 1)
	label.add_theme_color_override("font_shadow_color", Color("#00000085"))
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER


static func workspace_theme() -> Theme:
	if _workspace == null:
		_workspace = Theme.new()
		_workspace.default_font = BODY
		_workspace.default_font_size = 13
		_workspace.set_font("font", "Button", MEDIUM)
		_workspace.set_font_size("font_size", "Button", 12)
		_workspace.set_font_size("font_size", "OptionButton", 12)
		_workspace.set_font_size("font_size", "LineEdit", 12)
		_workspace.set_color("font_color", "Label", INK)
		_workspace.set_color("font_color", "LineEdit", INK)
		_workspace.set_color("font_uneditable_color", "LineEdit", Color("#bdccda"))
		_workspace.set_stylebox("normal", "LineEdit", inset(FIELD))
		_workspace.set_stylebox("read_only", "LineEdit", inset(Color("#0a141e")))
		_workspace.set_stylebox("focus", "LineEdit", rule(Color.TRANSPARENT, COMMAND))
		for kind in ["Button", "OptionButton"]:
			_workspace.set_font("font", kind, MEDIUM)
			_workspace.set_stylebox("normal", kind, inset(Color("#1a2a39")))
			_workspace.set_stylebox("disabled", kind, inset(Color("#101d29")))
			_workspace.set_stylebox("hover", kind, inset(Color("#2a4352")))
			_workspace.set_stylebox("pressed", kind, inset(Color("#253427")))
			_workspace.set_color("font_color", kind, INK)
			_workspace.set_color("font_disabled_color", kind, Color("#a8bac8"))
			_workspace.set_color("font_pressed_color", kind, COMMAND)
		_workspace.set_stylebox("panel", "PopupMenu", inset(PANEL))
		_workspace.set_stylebox("hover", "PopupMenu", inset(ACTIVE))
		_workspace.set_color("font_color", "PopupMenu", INK)
	return _workspace


static func inset(color: Color) -> StyleBoxFlat:
	var face := StyleBoxFlat.new()
	face.bg_color = color
	face.border_color = RULE
	face.border_width_bottom = 1
	face.content_margin_left = 5
	face.content_margin_right = 5
	face.content_margin_top = 3
	face.content_margin_bottom = 3
	return face


# A shallow edge highlight over the navy surface, independent of the scene.
static var _light: GradientTexture2D


static func edge_light(control: Control) -> void:
	if _light == null:
		_light = GradientTexture2D.new()
		_light.width = 1
		_light.height = 128
		_light.fill_to = Vector2.DOWN
		var gradient := Gradient.new()
		gradient.colors = PackedColorArray([Color("#d8f1ff26"), Color("#75a0ce0e"), Color("#00102300"), Color("#00000025")])
		gradient.offsets = PackedFloat32Array([0.0, 0.18, 0.65, 1.0])
		_light.gradient = gradient
	control.draw_texture_rect(_light, Rect2(Vector2.ZERO, control.size), false)
	control.draw_line(Vector2(0, 0.5), Vector2(control.size.x, 0.5), Color("#e0f1ff30"))


static func cockpit_theme(family := "Segoe UI") -> Theme:
	if not _cockpit_themes.has(family):
		# Road's cockpit stylesheet uses the Windows system UI face.
		var font := SystemFont.new()
		font.font_names = PackedStringArray([family, "Segoe UI", "sans-serif"])
		font.font_weight = 400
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
	var face := rule(RAISED, BORDER)
	face.set_border_width_all(1)
	button.add_theme_stylebox_override("normal", face)
	button.add_theme_stylebox_override("disabled", rule())
	button.add_theme_stylebox_override("pressed", rule(Color("#172f2b"), SELECTED))
	button.add_theme_stylebox_override("hover", rule(Color("#233c47"), INK))
	button.add_theme_stylebox_override("hover_pressed", rule(Color("#234537"), SELECTED))
	button.add_theme_color_override("font_color", INK)
	button.add_theme_color_override("font_pressed_color", SELECTED)


static func style_axis(slider: HSlider, deck := false) -> void:
	if not _cursors.has(deck):
		var grips: Array[ImageTexture] = []
		for tint: Color in [Color("#daefff") if deck else COMMAND, INK, Color("#8599aa")]:
			var image := Image.create_empty(12, 14, false, Image.FORMAT_RGBA8)
			if deck:
				for y in range(1, 13):
					for x in range(12):
						if Vector2(x - 5.5, y - 6.5).length_squared() <= 36:
							image.set_pixel(x, y, tint)
			else:
				image.fill_rect(Rect2i(4, 2, 4, 9), tint)
			grips.append(ImageTexture.create_from_image(image))
		_cursors[deck] = grips
	var rail := StyleBoxFlat.new()
	rail.bg_color = Color("#6191aa") if deck else Color("#40576c")
	rail.content_margin_top = 1.0
	rail.content_margin_bottom = 1.0
	slider.add_theme_stylebox_override("slider", rail)
	for style: String in ["grabber_area", "grabber_area_highlight"]:
		slider.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	for index in range(3):
		slider.add_theme_icon_override(["grabber", "grabber_highlight", "grabber_disabled"][index], _cursors[deck][index])
