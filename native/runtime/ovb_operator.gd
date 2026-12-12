extends Node
## The bridge owns the authenticated transport. This observer never writes
## aircraft controls. A lift or drop requires a fresh, explicit pilot input.
const FlightActions := preload("res://flight/flight_actions.gd")
const Dispatch := preload("res://world/ovb_dispatch.gd")
const Style := preload("res://ui/road_instrument_style.gd")
const ENDPOINT := "/api/native/ovb"
const CONTACT_M := 32.
const REPLY_MS := 650

var _bridge: Node
var _app: Node
var _root: Node3D
var _plates := {}
var _client: HTTPRequest
var _hud: Label
var _cable: MeshInstance3D
var _run := ""
var _serial := 0
var _sent := ""
var _intent := ""
var _intent_until := 0
var _next := 0
var _last := -REPLY_MS
var _active := false
var _held := ""
var _nearest := ""
var _delta := Vector3.INF
var _notice := ""
var _notice_until := 0


func _ready() -> void:
	_bridge = get_parent()
	_app = _bridge.get_parent()
	if _app.verify_only or _app.benchmark_requested:
		set_process(false)
		set_process_unhandled_key_input(false)
		return
	_client = HTTPRequest.new()
	_client.timeout = 1.5
	_client.max_redirects = 0
	_client.body_size_limit = 512 * 1024
	add_child(_client)
	_client.request_completed.connect(_reply)


func _attach(root: Node3D) -> void:
	_root = root
	_plates.clear()
	for model in root.get_children():
		for part in model.get_children():
			if str(part.name).ends_with("_MAGNETIC_PICKUP_PLATE"):
				_plates[str(model.name)] = part
				break
	var wire := CylinderMesh.new()
	wire.height = 1.
	wire.radial_segments = 10
	wire.rings = 0
	wire.top_radius = .016
	wire.bottom_radius = .016
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color("#ce9041")
	steel.metallic = .63
	steel.roughness = .36
	wire.material = steel
	_cable = MeshInstance3D.new()
	_cable.name = "Pickup sling"
	_cable.mesh = wire
	_cable.hide()
	_app.world.add_child(_cable)
	_hud = Label.new()
	_hud.name = "Cargo alignment"
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hud.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hud.clip_text = true
	_hud.add_theme_font_override("font", Style.MEDIUM)
	_hud.add_theme_font_size_override("font_size", 14)
	_hud.add_theme_constant_override("outline_size", 5)
	_hud.add_theme_color_override("font_outline_color", Color("#071221de"))
	_hud.hide()
	# Follow the same central flight surface as telemetry, including NV presentation.
	_app.cockpit_workspace.viewport_tools.get_parent().add_child(_hud)
	_hud.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_hud.offset_bottom = -52.
	_hud.offset_top = -77.


func _detach() -> void:
	if is_instance_valid(_hud):
		_hud.queue_free()
	if is_instance_valid(_cable):
		_cable.queue_free()
	_plates.clear()
	_root = null


func _exit_tree() -> void:
	_detach()


func _reset(run: String) -> void:
	if not _sent.is_empty():
		_client.cancel_request()
	_sent = ""
	_intent = ""
	_run = run
	_serial = 0
	_next = 0
	_last = -REPLY_MS
	_notice = ""
	_active = false
	_held = ""
	_nearest = ""
	_delta = Vector3.INF
	Dispatch.reset_poses(_app.world)


func _manual() -> bool:
	return is_instance_valid(_root) and _bridge.has_fresh_snapshot() and _bridge.vehicle_family() == "phantom" \
		and _bridge.last_view.get("run_id") == _run and FlightActions.manual_flight(_bridge.last_view) \
		and not _app._tour_locked() and not _app.replay_active() and _app.live_vehicle_family == "phantom" \
		and is_instance_valid(_app.aircraft) and _app.aircraft.pose_ready


func _can_input() -> bool:
	if not get_window().has_focus() or not _app.can_send_controls() or not _app.capture_action.is_empty() \
			or not _app.pilot.action_bound_to(KEY_V).is_empty() or _app.cockpit_workspace.map_pick_pending():
		return false
	for panel in [_app.graphics_panel, _app.help_panel, _app.flight_records, _app.speedway_panel]:
		if is_instance_valid(panel) and panel.is_visible_in_tree():
			return false
	var focus: Control = _app.interface_viewport().gui_get_focus_owner()
	return not (focus is LineEdit or focus is TextEdit)


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or event.get_modifiers_mask() != 0 \
			or event.physical_keycode != KEY_V or not _manual() or not _can_input():
		return
	var now := Time.get_ticks_msec()
	if now - _last >= REPLY_MS or _sent in ["lift", "drop"] or not _intent.is_empty():
		return
	if _held.is_empty() and not _aligned():
		return
	get_viewport().set_input_as_handled()
	# A poll may already be in flight. Never reinterpret a queued drop as a lift.
	_intent = "lift" if _held.is_empty() else "drop"
	_intent_until = now + 350
	_next = 0


func _process(_dt: float) -> void:
	if _app.closing or not _app.world_ready or not is_instance_valid(_app.cockpit_workspace):
		return
	var root := _app.world.get_node_or_null(^"OVBDispatch") as Node3D
	if root != _root:
		_detach()
		_reset("")
		if root:
			_attach(root)
	if not root:
		return
	var run = _bridge.last_view.get("run_id")
	if _run != (run if run is String else ""):
		_reset(run if run is String else "")
	if not _manual():
		_intent = ""
		_hud.hide()
		_cable.hide()
		return
	var now := Time.get_ticks_msec()
	var aircraft: Node3D = _app.aircraft
	var near_load := false
	for key in _plates:
		var plate: Node3D = _plates[key]
		if aircraft.global_position.distance_squared_to(plate.global_position) <= CONTACT_M * CONTACT_M:
			near_load = true
			break
	var fresh := now - _last < REPLY_MS
	_draw_sling(aircraft, fresh)
	if near_load or _active or not _held.is_empty():
		_present(now, fresh)
	else:
		_hud.hide()
		_intent = ""
		return
	if not _sent.is_empty() or now < _next:
		return
	var action := _intent
	_intent = ""
	if not action.is_empty():
		if now > _intent_until or not fresh or not _can_input() \
				or (action == "lift" and (not _held.is_empty() or not _aligned())) \
				or (action == "drop" and _held.is_empty()):
			return
		_serial += 1
	else:
		action = "poll"
	_sent = action
	_next = now + (40 if _active or not _held.is_empty() else 130)
	var packet := {"run_id": _run, "seq": _serial, "action": action}
	if _client.request(_bridge._url(ENDPOINT), _bridge._headers(), HTTPClient.METHOD_POST, JSON.stringify(packet)) != OK:
		_lost()


func _lost() -> void:
	_sent = ""
	_intent = ""
	_last = -REPLY_MS
	_next = Time.get_ticks_msec() + 400


func _reply(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if _sent.is_empty() or not is_instance_valid(_root) or _run != _bridge.last_view.get("run_id"):
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_lost()
		return
	var data = JSON.parse_string(body.get_string_from_utf8())
	if not data is Dictionary or data.get("run_id") != _run or data.get("seq") != _serial \
			or not data.get("held") is String or not data.get("active") is bool \
			or (not data.held.is_empty() and not _plates.has(data.held)) or not data.get("poses") is Dictionary \
			or not Dispatch.apply_poses(_app.world, data.poses):
		_lost()
		return
	_last = Time.get_ticks_msec()
	var settled: bool = _active and not data.active
	_active = data.active
	_held = data.held
	_nearest = str(data.get("nearest", ""))
	_delta = _vector(data.get("delta"))
	var message := str(data.get("status", "")).left(54)
	if _sent != "poll" or settled or message != _notice:
		_notice = message
		_notice_until = _last + 1800
	_sent = ""


static func _vector(values: Variant) -> Vector3:
	if not values is Array or values.size() != 3:
		return Vector3.INF
	for v in values:
		if not (v is int or v is float) or not is_finite(v):
			return Vector3.INF
	return Vector3(values[0], values[1], values[2])


func _aligned() -> bool:
	var velocity := _vector(_bridge.last_view.get("observation", {}).get("velocity_world_m_s"))
	return not _active and _plates.has(_nearest) and _delta.is_finite() and Vector2(_delta.x, _delta.y).length() <= 1.35 \
		and _delta.z <= -1.6 and _delta.z >= -8. and velocity.length() <= 3.


func _present(now: int, fresh: bool) -> void:
	var held := not _held.is_empty()
	if not fresh or not _can_input():
		_hud.hide()
		return
	if not held and (_active or not _plates.has(_nearest) or _delta.length() > 18.):
		_hud.visible = _active or (now < _notice_until and not _notice.is_empty())
		_hud.text = "Sling released    ·    Load in motion" if _active else _notice
		_hud.modulate = Style.INK
		return
	var target := _held if held else _nearest
	var content := target.get_slice("-", target.count("-"))
	var ready := held or _aligned()
	if held:
		content += "    •    Sling attached    ·    V   Drop"
	else:
		content += "    ·    %s %.1f    %s %.1f    %s %.1f m" % [
			"E" if _delta.x >= 0. else "W", absf(_delta.x), "N" if _delta.y >= 0. else "S", absf(_delta.y),
			"Above" if _delta.z > 0. else "Below", absf(_delta.z)]
		content += "    ·    V   Lift" if ready else "    ·    Align   1.6–8 m   ≤3 m/s"
	if now < _notice_until and not _notice.is_empty() and not held:
		content += "    ·    " + _notice
	_hud.text = content
	_hud.modulate = Style.COMMAND if ready else Style.INK
	_hud.show()


func _draw_sling(aircraft: Node3D, fresh: bool) -> void:
	if not fresh or _held.is_empty():
		_cable.hide()
		return
	var plate: Node3D = _plates[_held]
	# Phantom local axes are forward, left, up. Follow the displayed pose,
	# including roll and playback interpolation, and the actual GLB pickup plate.
	var hook := aircraft.global_position - aircraft.global_basis.z * .32
	var end := plate.global_position
	var link := end - hook
	var length := link.length()
	if length < .01:
		_cable.hide()
		return
	var basis := Basis(Quaternion(Vector3.UP, link / length)) * Basis.from_scale(Vector3(1., length, 1.))
	_cable.global_transform = Transform3D(basis, hook.lerp(end, .5))
	_cable.show()
