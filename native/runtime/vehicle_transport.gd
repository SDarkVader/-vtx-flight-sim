extends Node
## Authenticated transport for the Road Harpie and harbour APIs.

signal stock_selected(family: String, view: Dictionary)
signal snapshot(view: Dictionary)
signal operation_finished(path: String, error: String)
signal parked(run_id: String)

# A position save may wait up to 120 s for water state publication,
# then verify support and construct a fresh vehicle on the same request.
const SAVE_TIMEOUT_SEC := 180.0
const MeridianView = preload("res://flight/meridian_vehicle_view.gd")
const MERIDIAN_FAMILIES := ["habilis", "nevaldi-nv001"]
const MERIDIAN_API := "/api/native/meridian-vehicle"
const BOATS := ["ricochet-airport", "ricochet-marina"]
const PROFILES := ["rc01-planing-3pt-v1", "rc01-hydrofoil-ski-v1"]
const WEATHER := ["calm", "headwind", "crosswind-gust"]
const HARPIE_VARIANT := "harpie-zipline-concept"
const HARPIE_ASSET := "918dd1cd4749ad04f110c8f2a6bdc6b929a29ca4799881759eb28bf924166917"
const HARPIE_XML := "7645f07a785e7130190a0af0abfd413a01753655299a31bc7be2ae5c89a508e4"
const HARBOUR := "/api/native/harbour"
const HARBOUR_ACTION := HARBOUR + "/action"
const HARBOUR_MODEL := "/api/harbour/model"
const HARPIE := "/api/harpie"
const HARPIE_NEUTRAL := {"pitch": 0.0, "roll": 0.0, "yaw": 0.0, "throttle": 0.0, "posture": "standing"}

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
	if family in MERIDIAN_FAMILIES and _state.get("active") == true:
		_finish("vehicle/select", "End this manual run before selecting another vehicle.")
		return
	if old_run is String and (family_name in ["harpie", "ricochet"] or family_name in MERIDIAN_FAMILIES):
		var saved := await _exchange("/api/save-flight", {"run_id": old_run}, SAVE_TIMEOUT_SEC)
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
	elif family == "ricochet" and _helm_active:
		error = await _end_helm()
	if error.is_empty() and not _stopping:
		match family_name:
			"habilis", "nevaldi-nv001":
				var request := {"action":"select", "family":family_name}
				for key in ["departure", "departure_heading_deg", "placement_id", "placement_world", "height_offset_m", "surface_z_m"]:
					if options.has(key):
						request[key] = options[key]
				var selected := await _exchange(MERIDIAN_API, request, 120.0)
				error = selected.error
				if error.is_empty() and not _stopping:
					error = _adopt_meridian(selected.data, family_name, "select")
			"harpie":
				if family != "harpie":
					error = await _prepare_harpie(weather)
			"ricochet":
				error = await _select_boat(boat_id, profile)
			"phantom", "r6":
				var reply := await _exchange("/api/model-preview", options, SAVE_TIMEOUT_SEC if old_run is String else 120.0)
				error = reply.error
				if error.is_empty() and not _stopping:
					_clear()
					stock_selected.emit(family_name, reply.data)
					if old_run is String:
						parked.emit(old_run)
	_finish("vehicle/select", error)


func can_place(selected: String) -> bool:
	if _stopping or selected != family or _state.get("active") != false or _state.get("paused") != false \
			or _state.get("mode") != "inspection" or _state.get("run_id") != null:
		return false
	if family in MERIDIAN_FAMILIES:
		return _state.get("generation") is String and MeridianView.valid_identity(family, _state.meridian_vehicle)
	if family == "harpie":
		return _state.get("stage") == "ready" and _state.get("engaged") == true
	return family == "ricochet" and not _helm_active and _selected_hull()


func _selected_hull() -> bool:
	var boat: Dictionary = _state.get("boat", {})
	var fleet: Dictionary = _state.get("harbour", {})
	return _generation is String and not _generation.is_empty() and fleet.get("generation") == _generation \
		and fleet.get("selectedId") == _boat_id and boat.get("id") == _boat_id and boat.get("profile_id") == _profile \
		and boat.get("configuration", {}).get("model_xml_sha256") == _model_xml and not fleet.get("error")


func _hull_identity() -> Dictionary:
	var identity := {"generation": _generation, "profile": _profile}
	if _helm_active:
		identity.run_id = _state.get("run_id")
		if _state.boat.has("authority_revision"):
			identity.authority_revision = int(_state.boat.authority_revision)
	return identity


func place(selected: String, options: Dictionary, permitted: Callable) -> void:
	busy = true
	operating = true
	var error := "The vehicle changed before placement could be confirmed."
	if permitted.call():
		var reply: Dictionary
		match selected:
			"habilis", "nevaldi-nv001":
				reply = await _exchange(MERIDIAN_API, _meridian_body("place", options), 120.0)
			"harpie":
				reply = await _exchange(HARPIE + "/place", options, 120.0)
			"ricochet":
				var body := _hull_identity()
				body.merge(options)
				reply = await _boat_action("place", body, 120.0)
			_:
				reply = await _exchange("/api/model-preview", options, 120.0)
		if not reply.error.is_empty():
			error = reply.error
		elif not _stopping and permitted.call():
			if selected in MERIDIAN_FAMILIES:
				if _confirmed_departure(reply.data, options):
					error = _adopt_meridian(reply.data, selected, "place")
			elif selected == "harpie":
				if reply.data.get("stage") == "ready" and reply.data.get("active") == false \
						and reply.data.get("paused") == false and reply.data.get("run_id") == null \
						and reply.data.get("harpie", {}).get("weather") == options.weather \
						and _confirmed_departure(reply.data, options):
					error = _adopt_harpie(reply.data)
			elif selected == "ricochet":
				var boat := _find_boat(reply.data, _boat_id)
				if _confirmed_departure(boat, options):
					error = _adopt_boat(reply.data)
			elif _matches_placement(reply.data, options):
				error = ""
				stock_selected.emit(selected, reply.data)
	_finish("vehicle/place", error)


static func _receipt_matches(data: Dictionary, options: Dictionary) -> bool:
	if not options.has("placement_id"):
		return true
	var receipt: Variant = data.get("placement_receipt")
	if not receipt is Dictionary or receipt.get("placement_id") != options.placement_id or receipt.get("placement_world") != options.placement_world:
		return false
	for key in ["surface_z_m", "height_offset_m"]:
		if options.has(key):
			var measured: Variant = receipt.get(key)
			if not (measured is float or measured is int) or not is_finite(measured) or absf(measured - options[key]) > 0.001:
				return false
	return true


static func _confirmed_departure(data: Dictionary, options: Dictionary) -> bool:
	if not _receipt_matches(data, options):
		return false
	var xy: Variant = data.get("departure")
	var bearing: Variant = data.get("departure_heading_deg")
	if not xy is Array or xy.size() != 2 or not (bearing is int or bearing is float) \
			or not is_finite(bearing) or absf(angle_difference(deg_to_rad(bearing), deg_to_rad(options.departure_heading_deg))) > 0.0001:
		return false
	for axis in 2:
		if not (xy[axis] is int or xy[axis] is float) or not is_finite(xy[axis]) \
				or absf(xy[axis] - options.departure[axis]) > 0.01:
			return false
	return true


static func _matches_placement(view: Dictionary, options: Dictionary) -> bool:
	if not _receipt_matches(view, options):
		return false
	if view.get("mode") != "inspection" or view.get("inspection_selection_known") != true \
			or view.get("active") != false or view.get("paused") != false or view.get("recovery_blocked") == true \
			or not view.has("run_id") or view.run_id != null:
		return false
	var frame: Variant = view.get("rendering_truth")
	if not frame is Dictionary:
		return false
	var variant: Variant = frame.get("variant")
	if variant == null and frame.get("provenance") is Dictionary:
		variant = frame.provenance.get("airframe_variant")
	if variant != options.get("airframe_variant") or not view.get("environment") is Dictionary \
			or view.environment.get("id") != options.get("environment"):
		return false
	for key in ["body_poses", "airframe", "position"]:
		if not frame is Dictionary:
			return false
		frame = frame.get(key)
	var position: Variant = frame
	if not position is Array or position.size() != 3 or not (position[2] is int or position[2] is float) or not is_finite(position[2]):
		return false
	for axis in 2:
		if not (position[axis] is float or position[axis] is int) or not is_finite(float(position[axis])) \
				or absf(position[axis] - options.departure[axis]) > 0.002:
			return false
	if options.has("departure_heading_deg"):
		var heading: Variant = view.get("departure_heading_deg")
		return (heading is int or heading is float) and is_equal_approx(heading, options.departure_heading_deg) \
			and (options.get("airframe_variant") == "r6" or view.get("start_configuration") == options.start_configuration)
	return true


func start(weather: String, authority := "manual", engineering_recording := false) -> void:
	busy = true
	operating = true
	var error := ""
	if family in MERIDIAN_FAMILIES:
		error = await _meridian_action("start", {"authority":authority, "engineering_recording":engineering_recording})
		if error.is_empty() and _state.get("authority") != authority:
			error = "The vehicle did not confirm its pilot."
	elif family == "harpie":
		var prepare_only: bool = _state.get("stage") == "ended"
		if _state.get("stage") == "ready" and _state.get("harpie", {}).get("weather") != weather:
			# Changing wind must not silently return a rooftop start to Cirque.
			var site := {"departure":_state.departure, "departure_heading_deg":_state.departure_heading_deg, "weather":weather}
			var receipt: Variant = _state.get("placement_receipt")
			if receipt is Dictionary and receipt.has("placement_world"):
				site.placement_id = Crypto.new().generate_random_bytes(16).hex_encode()
				for key in ["placement_world","surface_z_m","height_offset_m"]:
					site[key] = receipt[key]
			var placement := await _exchange(HARPIE + "/place", site, 120.0)
			error = placement.error
			if error.is_empty():
				if placement.data.get("stage") != "ready" or placement.data.get("harpie",{}).get("weather") != weather \
						or not _confirmed_departure(placement.data,site):
					error = "Harpie could not confirm the selected start in this weather."
				else:
					error = _adopt_harpie(placement.data)
		elif _state.get("stage") != "ready":
			error = await _leave_harpie()
			if error.is_empty():
				error = await _prepare_harpie(weather)
		if error.is_empty() and not prepare_only:
			var request := {"authority": authority}
			if _state.get("recording_optional") == true:
				request.engineering_recording = engineering_recording
			var reply := await _exchange(HARPIE + "/start", request, 120.0)
			error = reply.error
			if error.is_empty() and (reply.data.get("authority") != authority or reply.data.get("active") != true):
				error = "Harpie did not confirm the requested pilot."
			if error.is_empty():
				held = HARPIE_NEUTRAL.duplicate()
				error = _adopt_harpie(reply.data)
	else:
		var body := _hull_identity()
		body.authority = authority
		if _state.get("recording_optional") == true:
			body.engineering_recording = engineering_recording
		var reply := await _boat_action("start", body)
		error = reply.error
		if error.is_empty():
			var confirmed := _find_boat(reply.data, _boat_id)
			if confirmed.get("authority") != authority or confirmed.get("active") != true \
					or not confirmed.get("run_id") is String or confirmed.run_id.is_empty():
				error = "Ricochet did not confirm the requested pilot and active helm."
		if error.is_empty():
			error = _adopt_boat(reply.data, true)
	if error.is_empty() and _state.get("active") and _state.get("recording_optional") == true:
		if _state.get("recording_mode") != ("engineering" if engineering_recording else "off"):
			error = "The simulator did not confirm the selected recording mode."
	_finish("/api/mission", error)


func can_change_pilot(run_id: Variant, current: String) -> bool:
	return run_id is String and not run_id.is_empty() and _state.get("run_id") == run_id \
		and _state.get("active") == true and _state.get("authority") == current and not _stopping \
		and (family in MERIDIAN_FAMILIES or family == "harpie" or (family == "ricochet" and _helm_active and _selected_hull()))


func _harpie_command(fields: Dictionary) -> Dictionary:
	fields.run_id = _state.run_id
	if _state.has("authority_revision"):
		fields.authority_revision = int(_state.authority_revision)
	return fields


func change_pilot(run_id: Variant, authority: String) -> void:
	busy = true
	operating = true
	_pending.clear()
	var error := "The pilot or vehicle changed before handover."
	var previous := "manual" if authority == "colin" else "colin"
	if authority not in ["manual", "colin"] or not can_change_pilot(run_id, previous):
		_finish("/api/operator", error)
		return
	if family in MERIDIAN_FAMILIES:
		error = await _meridian_action("authority", {"authority": authority})
		if error.is_empty() and (_state.authority != authority or not _state.paused):
			error = "The pilot handover was not confirmed."
	elif family == "harpie":
		var reply := await _exchange(HARPIE + "/pause", _harpie_command({"paused": true, "authority": authority}))
		if not reply.error.is_empty():
			error = reply.error
		elif reply.data.get("authority") == authority and reply.data.get("run_id") == run_id \
				and reply.data.get("paused") == true and reply.data.get("active") == true:
			error = _adopt_harpie(reply.data)
	else:
		var body := _hull_identity()
		body.authority = authority
		var reply := await _boat_action("authority", body)
		if not reply.error.is_empty():
			error = reply.error
		elif _find_boat(reply.data, _boat_id).get("authority") == authority \
				and _find_boat(reply.data, _boat_id).get("run_id") == run_id:
			error = _adopt_boat(reply.data)
	_finish("/api/operator", error)


func pause(paused: bool, run_id: String, authority: String) -> void:
	busy = true
	operating = true
	_pending.clear()
	var error := "The pilot or flight changed before the pause request completed."
	if family == "ricochet" and can_change_pilot(run_id, authority):
		var body := _hull_identity()
		body.paused = paused
		var reply := await _boat_action("pause", body)
		if not reply.error.is_empty():
			error = reply.error
		else:
			var boat := _find_boat(reply.data, _boat_id)
			if boat.get("run_id") == run_id and boat.get("authority") == authority and boat.get("paused") == paused:
				error = _adopt_boat(reply.data)
	elif family in MERIDIAN_FAMILIES and can_change_pilot(run_id, authority):
		error = await _meridian_action("pause", {"paused":paused})
	elif family == "harpie" and can_change_pilot(run_id, authority):
		var reply := await _exchange(HARPIE + "/pause", _harpie_command({"paused": paused}))
		if not reply.error.is_empty():
			error = reply.error
		elif reply.data.get("authority") == authority and reply.data.get("run_id") == run_id \
				and reply.data.get("active") == true and reply.data.get("paused") == paused:
			error = _adopt_harpie(reply.data)
	_finish("/api/operator", error)


func end() -> void:
	busy = true
	operating = true
	_pending.clear()
	var error := ""
	if family in MERIDIAN_FAMILIES:
		error = await _meridian_action("end")
	elif family == "harpie":
		var reply := await _exchange(HARPIE + "/end", _harpie_command({}))
		error = reply.error if not reply.error.is_empty() else _adopt_harpie(reply.data)
	else:
		error = await _end_helm()
	_finish("/api/stop", error)


func _end_helm() -> String:
	var reply := await _boat_action("end", _hull_identity())
	if not reply.error.is_empty():
		return reply.error
	var boat := _find_boat(reply.data, _boat_id)
	if boat.get("active") != false or boat.get("run_id") != null or boat.get("command", {}).get("throttle") != 0 \
			or reply.data.get("saved") != true:
		return "Ricochet did not confirm a stopped and saved helm."
	return _adopt_boat(reply.data)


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
	if _state.get("authority") != "manual" or not _state.get("active", false) or _state.get("paused", false):
		return
	if family in MERIDIAN_FAMILIES:
		for field in patch:
			if held.has(field):
				held[field] = patch[field]
				_pending[field] = patch[field]
	elif family == "harpie":
		for field in HARPIE_NEUTRAL:
			if patch.has(field):
				held[field] = patch[field]
				_pending[field] = patch[field]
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
	accepts_controls = accepts_controls and _state.get("authority") == "manual" \
		and _state.get("active", false) and not _state.get("paused", false)
	if family in MERIDIAN_FAMILIES:
		_next_poll = now + (40 if _state.get("active", false) and not _state.get("paused", false) else 100)
		var update := {}
		if accepts_controls:
			update = {"command":held.duplicate(), "sequence":int(_state.sequence) + 1}
		_pending.clear()
		reply = await _exchange(MERIDIAN_API, _meridian_body("poll", update), 2.0)
		if not reply.error.is_empty() and not _stopping:
			reply = await _exchange(MERIDIAN_API, _meridian_body("poll"), 2.0)
		if reply.error.is_empty() and not _stopping:
			_adopt_meridian(reply.data, family, "poll")
	elif family == "harpie":
		if accepts_controls and (not _pending.is_empty() or now >= _next_command):
			_next_command = now + 250
			# A bare heartbeat keeps the launch lease live. Only deliberate
			# pilot input overrides the release guidance before pullout.
			var command := _pending.duplicate() if _state.harpie.get("launch_assist", false) else held.duplicate()
			_pending.clear()
			command.sequence = int(_state.harpie.control_sequence) + 1
			reply = await _exchange(HARPIE + "/command", _harpie_command(command), 2.0)
			if not reply.error.is_empty() and not _stopping:
				# A lease may have expired. Re-read before any further target.
				_pending.clear()
				reply = await _exchange(HARPIE, null, 2.0)
		else:
			if not accepts_controls:
				_pending.clear()
			reply = await _exchange(HARPIE, null, 2.0)
		if reply.error.is_empty():
			_adopt_harpie(reply.data)
	else:
		if accepts_controls and not _pending.is_empty():
			var patch := _pending.duplicate()
			_pending.clear()
			var body := _hull_identity()
			body.sequence = int(_state.boat.control_sequence) + 1
			body.command = patch
			reply = await _boat_action("command", body, 2.0)
			if not reply.error.is_empty() and not _stopping:
				_pending.clear()
				reply = await _exchange(HARBOUR, null, 2.0)
		else:
			_pending.clear()
			reply = await _exchange(HARBOUR, null, 2.0)
		if reply.error.is_empty():
			_adopt_boat(reply.data)
	busy = false


func _meridian_body(action: String, fields := {}) -> Dictionary:
	var body := {"action":action, "family":family, "generation":_state.generation, "run_id":_state.run_id}
	body.authority_revision = int(_state.get("authority_revision", 0))
	body.merge(fields)
	return body


func _meridian_action(action: String, fields := {}) -> String:
	var reply := await _exchange(MERIDIAN_API, _meridian_body(action, fields))
	if not reply.error.is_empty():
		return reply.error
	if action == "pause" and reply.data.get("paused") != fields.paused:
		return "The vehicle did not confirm the pause state."
	return _adopt_meridian(reply.data, family, action)


func _adopt_meridian(view: Dictionary, expected: String, action: String) -> String:
	var rig: Dictionary = view.get("meridian_vehicle", {})
	var active: bool = action == "start" or (action in ["poll", "pause", "authority"] and _state.get("active") == true)
	if view.get("vehicle_family") != expected or view.get("authority") not in ["manual", "colin"] \
			or view.get("environment", {}).get("displayed_world_sha256") != _world.get("displayed_world_sha256") \
			or not MeridianView.valid_identity(expected, rig) or not view.get("generation") is String \
			or not view.get("held") is Dictionary or view.get("active") != active \
			or (active and not view.get("run_id") is String) or (not active and view.get("run_id") != null) \
			or (action in ["poll","pause","authority"] and view.get("run_id") != _state.get("run_id")) \
			or (action in ["poll","pause","start","authority"] and view.generation != _state.get("generation")):
		return "The package identity, world or pilot session changed."
	if action != "poll":
		_pending.clear()
	if action == "select":
		_clear()
	family = expected
	held = view.held.duplicate()
	held.merge(_pending, true)
	_state = view
	_state.held = held.duplicate()
	_state.iris = _iris
	snapshot.emit(_state)
	return ""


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
	if view.get("authority") != _state.get("authority") or view.get("run_id") != _state.get("run_id") \
			or view.get("paused") != _state.get("paused"):
		_pending.clear()
		_next_command = 0
	if view.get("run_id") != _state.get("run_id") or view.get("authority") == "colin" or _state.get("authority") == "colin" \
			or view.harpie.get("launch_assist", false) or _state.get("harpie", {}).get("launch_assist", false):
		var measured: Variant = view.get("harpie", {}).get("controls")
		held = HARPIE_NEUTRAL.duplicate()
		if measured is Dictionary:
			for field in HARPIE_NEUTRAL:
				if measured.has(field):
					held[field] = measured[field]
		held.merge(_pending, true)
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
	var generation: Variant = reply.data.get("generation")
	if not generation is String or generation.is_empty():
		return "The harbour did not confirm an active fleet."
	reply = await _exchange(HARBOUR_ACTION, {"action": "select", "boatId": boat_id, "generation": generation})
	if not reply.error.is_empty():
		return reply.error
	var boat := _find_boat(reply.data, boat_id)
	if boat.get("profile_id") != profile:
		reply = await _exchange(HARBOUR_ACTION, {"action": "set_profile", "boatId": boat_id, "profile": profile, "generation": generation}, 120.0)
		if not reply.error.is_empty():
			return reply.error
		boat = _find_boat(reply.data, boat_id)
	var model_xml: Variant = boat.get("configuration", {}).get("model_xml_sha256")
	if reply.data.get("generation") != generation or reply.data.get("selectedId") != boat_id or boat.get("profile_id") != profile \
			or boat.get("variant") != "ricochet-concept-a" or not model_xml is String or model_xml.length() != 64:
		return "The harbour did not confirm the requested Ricochet and profile."
	var model := await _exchange(HARBOUR_MODEL + "?boatId=" + boat_id.uri_encode(), null, 30.0)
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


func _adopt_boat(fleet: Dictionary, starting := false) -> String:
	var boat := _find_boat(fleet, _boat_id)
	if fleet.get("schema") != "vtx-harbour-fleet-public-v1" or fleet.get("selectedId") != _boat_id \
			or fleet.get("generation") != _generation or boat.get("profile_id") != _profile \
			or boat.get("configuration", {}).get("model_xml_sha256") != _model_xml \
			or not boat.get("command") is Dictionary or not boat.get("body_poses") is Dictionary \
			or not boat.get("surface_limits") is Dictionary or not boat.body_poses.has("airframe"):
		return "The current harbour state changed vessel or profile."
	var underway: bool = boat.get("active") == true
	if underway:
		if not (starting or (_helm_active and boat.get("run_id") == _state.get("run_id"))) \
				or not boat.get("run_id") is String or boat.run_id.is_empty() or boat.get("authority") not in ["manual", "colin"] \
				or not (boat.get("control_sequence") is float or boat.get("control_sequence") is int) \
				or boat.get("crashed") or boat.get("capsized") or fleet.get("error") or boat.get("dockedAt") != null:
			return "The active Ricochet helm changed."
	elif starting or boat.get("run_id") != null:
		return "The requested Ricochet helm was not confirmed."
	_helm_active = underway
	held = boat.command.duplicate()
	held.merge(_pending, true)
	_state = {
		"vehicle_family": family, "run_id": boat.get("run_id"), "authority": boat.get("authority", "manual"), "paused": boat.get("paused", false),
		"pilot_epoch": boat.get("pilot_epoch", 0), "pilot_owner": boat.get("pilot_owner"),
		"authority_revision": boat.get("authority_revision", 0),
		"recording_optional": boat.get("recording_optional", false),
		"recording_mode": boat.get("recording_mode"),
		"last_departure": boat.get("last_departure"),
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
	if response[0] != HTTPRequest.RESULT_SUCCESS:
		return {"data": {}, "error": "Vehicle response interrupted (transport %d). Wait for the verified position." % response[0]}
	var detail := str(data.get("detail", "")) if data is Dictionary else ""
	if path == "/api/model-preview" and response[1] == 422 and not detail.is_empty():
		return {"data": {}, "error": "Cannot place here · " + detail}
	return {"data": {}, "error": "Vehicle request failed (HTTP %d). %s" % [response[1], detail]}
