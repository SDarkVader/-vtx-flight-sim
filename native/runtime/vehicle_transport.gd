extends Node
## Authenticated transport for the Road Harpie and harbour APIs.

signal stock_selected(family: String, view: Dictionary)
signal snapshot(view: Dictionary)
signal operation_finished(path: String, error: String)
signal parked(run_id: String)

const BOATS := ["ricochet-airport", "ricochet-marina"]
const PROFILES := ["rc01-planing-3pt-v1", "rc01-hydrofoil-ski-v1"]
const WEATHER := ["calm", "headwind", "crosswind-gust"]
const HARPIE_VARIANT := "harpie-zipline-concept"
const HARPIE_ASSET := "43760d2c3f1005493dfe916133f1a0fd86b065c35a0f90060487e0cee65bb5d0"
const HARPIE_XML := "7645f07a785e7130190a0af0abfd413a01753655299a31bc7be2ae5c89a508e4"
const HARBOUR := "/api/harbour"
const HARBOUR_ACTION := "/api/harbour/action"
const HARPIE := "/api/harpie"
const HARPIE_NEUTRAL := {"pitch": 0.0, "roll": 0.0, "yaw": 0.0, "throttle": 0.18, "posture": "standing"}

var family := ""
var busy := false
var operating := false
var held: Dictionary = {}
var _request: HTTPRequest
var _origin := ""
var _headers: PackedStringArray
var _world: Dictionary
var _state: Dictionary = {}
var _pending: Dictionary = {}
var _model: Dictionary = {}
var _iris: Dictionary = {}
var _boat_id := ""
var _profile := ""
var _generation: Variant
var _model_xml := ""
var _helm_active := false
var _stopping := false
var _next_poll := 0
var _next_command := 0


func configure(port: int, token: String, world: Dictionary) -> void:
	_origin = "http://127.0.0.1:%d" % port
	_headers = PackedStringArray(["Authorization: Bearer " + token, "Content-Type: application/json"])
	_world = world
	_request = HTTPRequest.new()
	_request.use_threads = true
	_request.max_redirects = 0
	_request.body_size_limit = 8 * 1024 * 1024
	add_child(_request)


func close() -> void:
	_stopping = true
	_pending.clear()
	if _request != null:
		_request.cancel_request()


func select(family_name: String, options: Dictionary, boat_id: String, profile: String, weather: String) -> void:
	busy = true
	operating = true
	_pending.clear()
	var error := ""
	var old_run: Variant = options.get("save_run_id")
	if old_run is String and family_name in ["harpie", "ricochet"]:
		var saved := await _exchange("/api/save-flight", {"run_id": old_run}, 120.0)
		if not saved.error.is_empty() or saved.data.get("saved") != true or saved.data.get("run_id") != old_run:
			_finish("vehicle/select", saved.error if not saved.error.is_empty() else "The simulator did not confirm the previous flight was saved.")
			return
		parked.emit(old_run)
		var settled := await _exchange("/api/view")
		if not settled.error.is_empty() or settled.data.get("active") != false or settled.data.get("paused") != true \
				or settled.data.get("run_id") != old_run:
			_finish("vehicle/select", "The previous flight was saved. The cockpit could not confirm it was parked.")
			return
	if family == "harpie" and (family_name != family or _state.get("harpie", {}).get("weather") != weather):
		error = await _leave_harpie()
	if error.is_empty() and not _stopping:
		match family_name:
			"harpie":
				if family != "harpie":
					error = await _prepare_harpie(weather)
			"ricochet":
				error = await _select_boat(boat_id, profile)
			"phantom", "r6":
				var reply := await _exchange("/api/model-preview", options, 120.0)
				error = reply.error
				if error.is_empty() and not _stopping:
					_clear()
					stock_selected.emit(family_name, reply.data)
					if old_run is String:
						parked.emit(old_run)
	_finish("vehicle/select", error)


func start(weather: String) -> void:
	busy = true
	operating = true
	var error := ""
	if family == "harpie":
		var prepare_only: bool = _state.get("stage") == "ended"
		if _state.get("stage") != "ready" or _state.get("harpie", {}).get("weather") != weather:
			error = await _leave_harpie()
			if error.is_empty():
				error = await _prepare_harpie(weather)
		if error.is_empty() and not prepare_only:
			var reply := await _exchange(HARPIE + "/start", {}, 120.0)
			error = reply.error
			if error.is_empty():
				held = HARPIE_NEUTRAL.duplicate()
				error = _adopt_harpie(reply.data)
	else:
		if _state.boat.get("dockedAt") != null:
			var reply := await _boat_action("undock")
			error = reply.error
			if error.is_empty():
				error = _adopt_boat(reply.data)
		if error.is_empty():
			if _state.boat.get("dockedAt") != null or _state.boat.get("crashed") or _state.boat.get("capsized"):
				error = "The selected Ricochet cannot take the helm in its current state."
			else:
				_helm_active = true
				_publish_boat()
	_finish("/api/mission", error)


func pause(paused: bool) -> void:
	busy = true
	operating = true
	_pending.clear()
	var reply := await _exchange(HARPIE + "/pause", {"run_id": _state.run_id, "paused": paused})
	var error: String = reply.error if not reply.error.is_empty() else _adopt_harpie(reply.data)
	_finish("/api/operator", error)


func end() -> void:
	busy = true
	operating = true
	_pending.clear()
	var error := ""
	if family == "harpie":
		var reply := await _exchange(HARPIE + "/end", {"run_id": _state.run_id})
		error = reply.error if not reply.error.is_empty() else _adopt_harpie(reply.data)
	else:
		var reply := await _boat_action("command", {"command": {"throttle": 0.0}})
		error = reply.error
		if error.is_empty():
			_helm_active = false
			error = _adopt_boat(reply.data)
		if error.is_empty():
			reply = await _exchange(HARBOUR_ACTION, {"action": "save"})
			error = reply.error if not reply.error.is_empty() else _adopt_boat(reply.data)
	_finish("/api/stop", error)


func request_iris(body: Dictionary) -> void:
	busy = true
	operating = true
	var reply := await _exchange("/api/scenery/iris", body)
	var error: String = reply.error
	if error.is_empty():
		if not reply.data.get("iris") is Dictionary or reply.data.get("door") != body.door or reply.data.get("open") != body.open:
			error = "The simulator did not confirm the requested iris state."
		else:
			_iris = reply.data.iris
			_state.iris = _iris
			snapshot.emit(_state)
	_finish("/api/scenery/iris", error)


func send_controls(patch: Dictionary) -> void:
	if family == "harpie":
		for field in HARPIE_NEUTRAL:
			if patch.has(field):
				held[field] = patch[field]
	else:
		var limits: Dictionary = _state.boat.get("surface_limits", {})
		for field in patch:
			if limits.has(field):
				_pending[field] = patch[field]
				held[field] = patch[field]


func poll(now: int, accepts_controls: bool) -> void:
	if busy or _stopping or family.is_empty() or now < _next_poll:
		return
	_next_poll = now + 100
	busy = true
	var reply: Dictionary
	if family == "harpie":
		if accepts_controls and now >= _next_command:
			_next_command = now + 250
			var command := held.duplicate()
			command.run_id = _state.run_id
			command.sequence = int(_state.harpie.control_sequence) + 1
			reply = await _exchange(HARPIE + "/command", command, 2.0)
		else:
			reply = await _exchange(HARPIE, null, 2.0)
		if reply.error.is_empty():
			_adopt_harpie(reply.data)
	else:
		if accepts_controls and not _pending.is_empty():
			var patch := _pending.duplicate()
			_pending.clear()
			reply = await _boat_action("command", {"command": patch}, 2.0)
		else:
			_pending.clear()
			reply = await _exchange(HARBOUR, null, 2.0)
		if reply.error.is_empty():
			_adopt_boat(reply.data)
	busy = false


func _leave_harpie() -> String:
	var reply := await _exchange(HARPIE + "/leave", {"run_id": _state.get("run_id")})
	if reply.error.is_empty():
		if reply.data.get("engaged") != false:
			return "Harpie did not confirm the selection was released."
		_clear()
	return reply.error


func _prepare_harpie(weather: String) -> String:
	var reply := await _exchange(HARPIE + "/select", {"weather": weather}, 120.0)
	if not reply.error.is_empty():
		return reply.error
	if reply.data.get("harpie", {}).get("weather") != weather or reply.data.get("stage") != "ready":
		return "Harpie did not confirm the selected release weather."
	if not _valid_harpie(reply.data):
		return "Harpie did not return the pinned flight study and world."
	_clear()
	family = "harpie"
	held = HARPIE_NEUTRAL.duplicate()
	return _adopt_harpie(reply.data)


func _valid_harpie(view: Dictionary) -> bool:
	if not view.get("rendering_truth") is Dictionary or not view.get("environment") is Dictionary \
			or not view.get("harpie") is Dictionary or not view.rendering_truth.get("provenance") is Dictionary \
			or not view.rendering_truth.get("joint_rad") is Dictionary:
		return false
	var truth: Dictionary = view.get("rendering_truth", {})
	var provenance: Dictionary = truth.get("provenance", {})
	var environment: Dictionary = view.get("environment", {})
	return view.get("engaged") == true and truth.get("variant") == HARPIE_VARIANT \
		and provenance.get("render_asset_sha256") == HARPIE_ASSET and provenance.get("model_xml_sha256") == HARPIE_XML \
		and environment.get("displayed_world_sha256") == _world.get("displayed_world_sha256") \
		and environment.get("id") == _world.get("id") and environment.get("version") == _world.get("version") \
		and view.get("harpie", {}).get("weather") in WEATHER and truth.get("joint_rad", {}).size() == 19


func _adopt_harpie(view: Dictionary) -> String:
	if not _valid_harpie(view):
		return "Harpie did not return the pinned flight study and world."
	_state = view
	_state.vehicle_family = family
	_state.held = held.duplicate()
	_state.iris = _iris
	snapshot.emit(_state)
	return ""


func _select_boat(boat_id: String, profile: String) -> String:
	var reply := await _exchange(HARBOUR_ACTION, {"action": "activate"}, 120.0)
	if not reply.error.is_empty():
		return reply.error
	reply = await _exchange(HARBOUR_ACTION, {"action": "select", "boatId": boat_id})
	if not reply.error.is_empty():
		return reply.error
	var boat := _find_boat(reply.data, boat_id)
	if boat.get("profile_id") != profile:
		reply = await _exchange(HARBOUR_ACTION, {"action": "set_profile", "boatId": boat_id, "profile": profile}, 120.0)
		if not reply.error.is_empty():
			return reply.error
		boat = _find_boat(reply.data, boat_id)
	var model_xml: Variant = boat.get("configuration", {}).get("model_xml_sha256")
	if reply.data.get("selectedId") != boat_id or boat.get("profile_id") != profile \
			or boat.get("variant") != "ricochet-concept-a" or not model_xml is String or model_xml.length() != 64:
		return "The harbour did not confirm the requested Ricochet and profile."
	var model := await _exchange(HARBOUR + "/model?boatId=" + boat_id.uri_encode(), null, 30.0)
	if not model.error.is_empty():
		return model.error
	if model.data.get("geometry_sha256") != boat.get("configuration", {}).get("geometry_sha256") \
			or model.data.get("meshes", []).is_empty():
		return "The Ricochet renderer did not receive the selected hull geometry."
	_clear()
	family = "ricochet"
	_model = model.data
	_boat_id = boat_id
	_profile = profile
	_model_xml = model_xml
	_generation = reply.data.get("generation")
	return _adopt_boat(reply.data)


func _adopt_boat(fleet: Dictionary) -> String:
	var boat := _find_boat(fleet, _boat_id)
	if fleet.get("schema") != "vtx-harbour-fleet-public-v1" or fleet.get("selectedId") != _boat_id \
			or fleet.get("generation") != _generation or boat.get("profile_id") != _profile \
			or boat.get("configuration", {}).get("model_xml_sha256") != _model_xml \
			or not boat.get("command") is Dictionary or not boat.get("body_poses") is Dictionary \
			or not boat.get("surface_limits") is Dictionary or not boat.body_poses.has("airframe"):
		return "The current harbour state changed vessel or profile."
	if boat.get("crashed") or boat.get("capsized") or fleet.get("error") or boat.get("dockedAt") != null:
		_helm_active = false
	held = boat.command.duplicate()
	held.merge(_pending, true)
	_state = {
		"vehicle_family": family, "run_id": null, "authority": "manual", "paused": false,
		"environment": _world, "boat": boat, "harbour": fleet, "boat_model": _model,
		"observation": {"t_s": fleet.get("t_s"), "configuration": {"airframe_variant": boat.variant}},
		"rendering_truth": {"variant": boat.variant, "t_s": fleet.get("t_s"), "body_poses": boat.body_poses},
		"iris": fleet.get("iris", _iris),
	}
	_publish_boat()
	return ""


func _publish_boat() -> void:
	_state.active = _helm_active
	_state.mode = "live" if _helm_active else "inspection"
	_state.held = held.duplicate()
	snapshot.emit(_state)


func _find_boat(fleet: Dictionary, id: String) -> Dictionary:
	for boat: Dictionary in fleet.get("boats", []):
		if boat.get("id") == id:
			return boat
	return {}


func _boat_action(action: String, options := {}, timeout := 20.0) -> Dictionary:
	var body := {"action": action, "boatId": _boat_id}
	body.merge(options)
	return await _exchange(HARBOUR_ACTION, body, timeout)


func _clear() -> void:
	family = ""
	_state = {}
	held.clear()
	_iris = {}
	_pending.clear()
	_model = {}
	_helm_active = false


func _finish(path: String, error: String) -> void:
	busy = false
	operating = false
	if not _stopping:
		operation_finished.emit(path, error)


func _exchange(path: String, body: Variant = null, timeout := 20.0) -> Dictionary:
	if _stopping:
		return {"data": {}, "error": "The cockpit is closing."}
	_request.timeout = timeout
	var method := HTTPClient.METHOD_GET if body == null else HTTPClient.METHOD_POST
	var text := "" if body == null else JSON.stringify(body)
	if _request.request(_origin + path, _headers, method, text) != OK:
		return {"data": {}, "error": "The cockpit could not send the vehicle request."}
	var response: Array = await _request.request_completed
	var data: Variant = JSON.parse_string(response[3].get_string_from_utf8())
	if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200 and data is Dictionary:
		return {"data": data, "error": ""}
	var detail := str(data.get("detail", "")) if data is Dictionary else ""
	return {"data": {}, "error": "Vehicle request failed (HTTP %d). %s" % [response[1], detail]}
