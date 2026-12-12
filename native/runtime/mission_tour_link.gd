extends Node
## One outstanding local request, independent of ownship commands and snapshots.
## Only the selected tour worker can receive manual commands.

const FAMILIES := ["phantom", "r6", "harpie", "ricochet"]
const ENDPOINT := "/api/native/mission-tours"
const LEASE_MS := 1500

var views: Dictionary = {}
var family := ""
var mode := ""
var pending := false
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
	var body := {"boat_generation": _boat_generation, "action": _requested, "controls": _submitted,
		"family": family, "mode": mode, "serial": _serial}
	_next = now + 40
	_busy = true
	if _client.request(_bridge._url(ENDPOINT), _bridge._headers(), HTTPClient.METHOD_POST, JSON.stringify(body)) != OK:
		_lost()


func _clear() -> void:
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
		_submitted.merge(_patch, true)
		_patch = _submitted.duplicate(true)
	_submitted.clear()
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
