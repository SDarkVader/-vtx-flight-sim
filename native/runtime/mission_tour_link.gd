extends Node
## One outstanding local request, independent of ownship commands and snapshots.
## Only the selected tour worker can receive manual commands.

const FlightActions = preload("res://flight/flight_actions.gd")
const FAMILIES := ["phantom", "r6", "harpie", "ricochet"]
const ENDPOINT := "/api/native/mission-tours"
const LEASE_MS := 1500

var views: Dictionary = {}
var family := ""
var mode := ""
var pending := false
var preparing := ""
var _role := ""
var _deadline := 0
var reason := ""
var _bridge: Node
var _client: HTTPRequest
var _last_reply := -LEASE_MS
var _next := 0
var _busy := false
var _action := {}
var _submitted := {}
var _held := {}
var _patch := {}
var _serial := 0
var _boat_generation := ""
var _boat_model := {}
var _requested: Dictionary = {}


func setup(bridge: Node) -> void:
	if _client != null:
		return
	_bridge = bridge
	_client = HTTPRequest.new()
	_client.use_threads = true
	_client.timeout = 2.0
	_client.max_redirects = 0
	_client.body_size_limit = 12 * 1024 * 1024
	add_child(_client)
	_client.request_completed.connect(_on_reply)


func has_fresh_snapshot() -> bool:
	return Time.get_ticks_msec() - _last_reply < LEASE_MS and (family.is_empty() or views.has(family))


func field_in_transit(field: String) -> bool:
	return _patch.has(field) or _submitted.has(field)


func held_controls() -> Dictionary:
	var held := _held.duplicate(true)
	held.merge(_submitted, true)
	held.merge(_patch, true)
	return held


func prepare(vehicle: String, role: String) -> void:
	if pending or not family.is_empty() or vehicle not in FAMILIES or role not in ["ride", "control"]:
		return
	preparing = vehicle
	_role = role
	pending = true
	reason = ""
	_deadline = Time.get_ticks_msec() + 95000
	_next = 0


func elapsed_seconds() -> int:
	return maxi(0, int((Time.get_ticks_msec() - _deadline + 95000) / 1000.0))


func cancel_prepare() -> void:
	if not preparing.is_empty():
		_clear()
		reason = ""


func finish_prepare(actor_ready: bool, idle: bool) -> void:
	if preparing.is_empty():
		return
	if not idle or Time.get_ticks_msec() > _deadline or not reason.is_empty():
		if reason.is_empty():
			reason = "Tour preparation interrupted. Select Ride to retry."
		_clear()
		return
	if not actor_ready or not has_fresh_snapshot() or _busy:
		return
	var vehicle := preparing
	preparing = ""
	pending = false
	join(vehicle, _role)


func join(vehicle: String, role: String) -> void:
	if pending or vehicle not in FAMILIES or role not in ["control", "ride", "leave"]:
		return
	if role == "leave":
		if vehicle != family:
			return
	elif not has_fresh_snapshot() or not views.has(vehicle):
		return
	elif not family.is_empty() and not (family == vehicle and mode == "ride" and role == "control"):
		return
	reason = ""
	_serial += 1
	_action = {"family": vehicle, "mode": role, "serial": _serial,
		"generation": views.get(vehicle, {}).get("tour_generation", "")}
	pending = true
	_patch.clear()
	_next = 0


func submit(patch: Dictionary) -> void:
	if mode == "control" and not pending and has_fresh_snapshot():
		if family == "phantom":
			FlightActions.queue_phantom_controls(_patch, patch)
		else:
			_patch.merge(patch, true)


func _process(_delta: float) -> void:
	if not is_instance_valid(_bridge) or _client == null or _bridge._port <= 0 or _bridge._closing:
		return
	var now := Time.get_ticks_msec()
	if not has_fresh_snapshot() and not family.is_empty():
		reason = "Tour link lost"
		_clear()
		views.clear()
	if _busy or now < _next or not _bridge.has_fresh_snapshot():
		return
	_requested = _action.duplicate()
	_submitted = _patch.duplicate(true)
	_patch.clear()
	var body := {"prepare": preparing, "boat_generation": _boat_generation, "action": _requested, "controls": _submitted,
		"family": family, "mode": mode, "serial": _serial}
	_next = now + 40
	_busy = true
	if _client.request(_bridge._url(ENDPOINT), _bridge._headers(), HTTPClient.METHOD_POST, JSON.stringify(body)) != OK:
		_lost()


func _clear() -> void:
	preparing = ""
	family = ""
	mode = ""
	_held.clear()
	_patch.clear()
	_submitted.clear()
	_action.clear()
	pending = false


func _lost() -> void:
	_busy = false
	_next = Time.get_ticks_msec() + 175
	if not pending and mode == "control":
		if family == "phantom":
			FlightActions.queue_phantom_controls(_submitted, _patch)
		else:
			_submitted.merge(_patch, true)
		_patch = _submitted.duplicate(true)
	_submitted.clear()
	# Preparation carries no seat or inputs. A cold solver can outlast
	# one HTTP poll. Retry only preparation, never extend a pilot lease.
	if not preparing.is_empty() and Time.get_ticks_msec() < _deadline:
		views.clear()
		return
	if not has_fresh_snapshot():
		_clear()
		views.clear()
		reason = "Waiting for tour link"


func _on_reply(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_lost()
		return
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not data is Dictionary or not data.get("views") is Dictionary \
			or data.get("world_hash") != _bridge.scenario.world_hash:
		_lost()
		return
	_last_reply = Time.get_ticks_msec()
	views = data.views
	if views.has("ricochet"):
		var boat: Dictionary = views.ricochet
		if boat.has("boat_model"):
			_boat_model = boat.boat_model
			_boat_generation = boat.tour_generation
		elif boat.tour_generation == _boat_generation:
			boat.boat_model = _boat_model
	_submitted.clear()
	if pending and _requested.is_empty():
		if not preparing.is_empty():
			reason = data.get("reason", "")
		return
	if not _requested.is_empty() and _requested.get("serial") != _action.get("serial"):
		return
	_action.clear()
	pending = false
	reason = data.get("reason", "")
	var accepted: String = data.get("family", "")
	var role: String = data.get("mode", "")
	if accepted in FAMILIES and views.has(accepted) and role in ["ride", "control"]:
		family = accepted
		mode = role
		_held = data.get("held", {})
	else:
		_clear()
