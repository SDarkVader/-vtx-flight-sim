extends RefCounted
## Window output and the flight render scale are independent.
const MODES := {
	"desktop": "Fullscreen · native",
	"window": "Windowed · resizable",
	"1080p": "1920 × 1080",
	"1440p": "2560 × 1440",
	"2160p": "3840 × 2160 · 4K",
}
const SIZES := {"1080p": Vector2i(1920, 1080), "1440p": Vector2i(2560, 1440), "2160p": Vector2i(3840, 2160)}


static func snapshot(window: Window) -> Dictionary:
	return {"mode": window.mode, "screen": window.current_screen, "size": window.size, "position": window.position}


static func restore(window: Window, before: Dictionary) -> void:
	if before.is_empty() or DisplayServer.get_name() == "headless":
		return
	window.mode = Window.MODE_WINDOWED
	if before.screen >= 0 and before.screen < DisplayServer.get_screen_count():
		window.current_screen = before.screen
		window.size = before.size
		window.position = before.position
	window.mode = before.mode


static func fullscreen_requested(window: Window, choice: String) -> bool:
	return choice == "desktop" or (SIZES.has(choice) and SIZES[choice] == DisplayServer.screen_get_size(window.current_screen))


static func apply(window: Window, choice: String) -> void:
	if DisplayServer.get_name() == "headless" or not MODES.has(choice):
		return
	var screen := window.current_screen
	var target: Vector2i = SIZES.get(choice, Vector2i(1920, 1080))
	if fullscreen_requested(window, choice):
		# Borderless fullscreen preserves the desktop mode and refresh rate.
		window.mode = Window.MODE_FULLSCREEN
		return
	window.mode = Window.MODE_WINDOWED
	var usable := DisplayServer.screen_get_usable_rect(screen)
	var trim := (window.get_size_with_decorations() - window.size).max(Vector2i.ZERO)
	var available := (usable.size - trim).max(Vector2i(2, 2))
	var ratio := minf(1.0, minf(float(available.x) / target.x, float(available.y) / target.y))
	window.size = Vector2i((Vector2(target) * ratio).floor())
	var edge := window.position - window.get_position_with_decorations()
	window.position = usable.position + Vector2i(Vector2(available - window.size) * 0.5) + edge


static func startup(window: Window, choice: String) -> void:
	# Preserve explicit engine window overrides and normal resizable starts.
	if choice == "window" or window.mode != Window.MODE_WINDOWED or window.size != Vector2i(1920, 1080):
		return
	apply(window, choice)
