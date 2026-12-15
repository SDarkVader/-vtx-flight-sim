extends Control
## Show both energy and instantaneous power limits. The indicated time is a
## projection at current draw. It is never a promise of remaining flight time.
const Style := preload("road_instrument_style.gd")
const NORMAL := Color("#87f0ef")
const ADVISORY := Color("#ffd588")
const LIMIT := Color("#ff9a80")
const FAULTS := {
	"BUFFER_THERMAL": "Battery temperature limit",
	"BUFFER_RESERVE": "Battery reserve reached",
	"BUFFER_POWER": "Battery power limited",
	"FUEL_EXHAUSTED": "Fuel exhausted",
	"MOTOR_THERMAL": "Motor temperature limit",
}

var _bar := PanelContainer.new()
var _case := StyleBoxFlat.new()
var _readout := Label.new()
var _alert := Label.new()


func _ready() -> void:
	name = "PhantomPower"
	visible = false
	mouse_filter = MOUSE_FILTER_IGNORE
	_bar.mouse_filter = MOUSE_FILTER_IGNORE
	_case.bg_color = Color("#071722ef")
	_case.set_corner_radius_all(4)
	_case.set_content_margin_all(5.)
	_case.content_margin_left = 13.
	_case.content_margin_right = 13.
	_case.border_width_left = 3
	_bar.add_theme_stylebox_override("panel", _case)
	add_child(_bar)
	var stack := VBoxContainer.new()
	stack.mouse_filter = MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", 1)
	_bar.add_child(stack)
	for entry: Label in [_alert, _readout]:
		entry.mouse_filter = MOUSE_FILTER_IGNORE
		entry.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		entry.add_theme_font_override("font", Style.DISPLAY if entry == _alert else Style.READOUT)
		entry.add_theme_font_size_override("font_size", 15 if entry == _alert else 13)
		stack.add_child(entry)
	_readout.add_theme_color_override("font_color", Color("#d8edf3"))
	resized.connect(_place)
	_bar.minimum_size_changed.connect(_place)


func _place() -> void:
	_bar.size = _bar.get_combined_minimum_size()
	var ratio := clampf((size.x - 12.) / maxf(_bar.size.x, 1.), 0.01, 1.)
	_bar.scale = Vector2.ONE * ratio
	_bar.position = Vector2((size.x - _bar.size.x * ratio) * 0.5, size.y - _bar.size.y * ratio).round()


static func _clock(seconds: Variant) -> String:
	if not (seconds is int or seconds is float) or not is_finite(float(seconds)) or seconds < 0:
		return "—"
	var t := int(seconds)
	return "%d:%02d" % [t / 60, t % 60] if t < 3600 else "1h+"


func present(obs: Dictionary) -> void:
	if not obs.has_all(["buffer_soc", "buffer_temperature_c", "buffer_limit_c", "takeoff_rating_remaining_s"]):
		hide()
		return
	var lamps: Array = obs.get("warning_lamps", [])
	var cause := str(obs.get("power_limit_reason", ""))
	var boost := _clock(obs.takeoff_rating_remaining_s)
	var rating := "GEN continuous" if boost == "0:00" else "GEN boost " + boost
	var reserve := _clock(obs.get("buffer_reserve_s"))
	var report := "BAT %d%%   %.1f / %.0f°C    ·    %s    ·    To reserve ~%s" % [
		roundi(obs.buffer_soc * 100.), obs.buffer_temperature_c, obs.buffer_limit_c, rating, reserve]
	if reserve == "—":
		report = report.replace("~—", "—")
	var alert := ""
	var accent := ADVISORY
	if cause != "" or "POWER_LIMITED" in lamps:
		alert = FAULTS.get(cause, "Propulsion power limited")
		if obs.get("power_unmet_kw", 0.) >= 1.:
			alert += "   ·   %.0f kW shortfall" % obs.power_unmet_kw
		accent = LIMIT
	elif "COOLANT_LIMIT" in lamps:
		alert = "Coolant limit reached   ·   Reduce demand"
		accent = LIMIT
	elif "BUFFER_HOT" in lamps:
		alert = "Battery near heat limit   ·   Reduce demand"
	elif "BUFFER_LOW" in lamps:
		alert = "Battery reserve approaching   ·   Plan landing"
	elif "COOLANT_HOT" in lamps:
		alert = "Coolant near limit   ·   Reduce demand"
	elif "GENERATOR_RATING_ENDING" in lamps:
		alert = "Takeoff power ending   ·   Check battery draw"
	if ("COOLANT_HOT" in lamps or "COOLANT_LIMIT" in lamps) and obs.has_all(["loop_temperature_c", "loop_limit_c"]):
		alert += "   ·   Loop %.1f / %.0f°C" % [obs.loop_temperature_c, obs.loop_limit_c]
	if report != _readout.text or alert != _alert.text:
		_readout.text = report
		_alert.text = alert
		_alert.visible = alert != ""
		_alert.add_theme_color_override("font_color", accent)
		_case.border_color = NORMAL if alert.is_empty() else accent
		accessibility_name = (alert + " " + report).strip_edges()
		_place.call_deferred()
	show()
