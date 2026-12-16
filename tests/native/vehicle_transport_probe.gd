extends SceneTree
## Check Road vehicle routing against the pinned request and reply shapes.

const Transport = preload("res://runtime/vehicle_transport.gd")

class Fixture extends "res://runtime/vehicle_transport.gd":
	var sent: Array[Dictionary] = []
	var replies: Array[Dictionary] = []

	func _exchange(path: String, body: Variant = null, _timeout := 20.0) -> Dictionary:
		sent.append({"path": path, "body": body})
		return replies.pop_front() if not replies.is_empty() else {"data": {}, "error": "No fixture reply"}


class StockBridge extends "res://runtime/bridge.gd":
	var sent: Dictionary

	func _send(path: String, body: Dictionary) -> bool:
		_command_path = path
		sent = body
		return true


var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)


func ok(data: Dictionary) -> Dictionary:
	return {"data": data, "error": ""}


func harpie(world: Dictionary, weather: String, stage := "ready", sequence := 0) -> Dictionary:
	var active := stage == "flying"
	var hinges := {}
	for index in 19:
		hinges[str(index)] = 0.0
	return {
		"engaged": true, "stage": stage, "authority": "manual", "active": active, "paused": false,
		"mode": "live" if active else "inspection", "inspection_selection_known": true,
		"run_id": "harpie-live" if active else null, "environment": world,
		"harpie": {"weather": weather, "control_sequence": sequence},
		"rendering_truth": {"variant": Transport.HARPIE_VARIANT, "joint_rad": hinges, "provenance": {
			"render_asset_sha256": Transport.HARPIE_ASSET, "model_xml_sha256": Transport.HARPIE_XML}},
	}


func run() -> void:
	var side := Fixture.new()
	root.add_child(side)
	var world := {"id": "vaderland-33-playgrounds", "version": "33.1-playgrounds-r1",
		"key": "vaderland-33-playgrounds", "seed": 41031,
		"displayed_world_sha256": "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c"}
	side.configure(8770, "fixture", world)
	var outcomes: Array[String] = []
	var parked_runs: Array[String] = []
	side.operation_finished.connect(func(_path: String, error: String) -> void: outcomes.append(error))
	side.parked.connect(func(run_id: String) -> void: parked_runs.append(run_id))

	side.replies = [{"data": {}, "error": "Flight changed"}]
	await side.select("harpie", {"save_run_id": "stock-one"}, "", "", "calm")
	check(side.sent.size() == 1 and side.sent[0].path == "/api/save-flight", "Rejected parking prevents side selection")
	check(outcomes.back() == "Flight changed" and parked_runs.is_empty(), "Parking rejection is surfaced")

	side.sent.clear()
	side.replies = [ok({"saved": true, "run_id": "stock-two"}),
		ok({"active": true, "run_id": "stock-three", "paused": false})]
	await side.select("harpie", {"save_run_id": "stock-two"}, "", "", "calm")
	check(side.sent.size() == 2 and side.family.is_empty(), "Side selection waits for matching inactive parked state")
	check(parked_runs == ["stock-two"] and not outcomes.back().is_empty(), "Retained run is identified when confirmation fails")

	side.sent.clear()
	side.replies = [ok({"saved": true, "run_id": "stock-three"}),
		ok({"active": false, "run_id": "stock-three", "paused": true}), ok(harpie(world, "headwind"))]
	await side.select("harpie", {"save_run_id": "stock-three"}, "", "", "headwind")
	check(side.sent.size() == 3 and side.sent[2].body.weather == "headwind" and side.family == "harpie",
		"Confirmed stock parking opens Harpie with the exact requested weather")
	check(outcomes.back().is_empty(), "Valid selection completes")

	var site := {"departure": [236.62, 2769.27], "departure_heading_deg": 90.0, "weather": "headwind"}
	var released := harpie(world, "headwind")
	released.merge(site)
	side.replies = [ok(released)]
	await side.place("harpie", site, func() -> bool: return true)
	check(side.sent.back().path == "/api/harpie/place" and side.sent.back().body == site \
			and side._state.get("departure") == site.departure and not side._state.active, "Ready launch point without release")
	var missed := site.duplicate()
	missed.departure = [-200.0, 410.0]
	side.replies = [ok(released)]
	await side.place("harpie", missed, func() -> bool: return true)
	check(not outcomes.back().is_empty(), "Wrong release ledge cannot replace the requested one")
	var fence := [true, false]
	side.replies = [ok(released)]
	await side.place("harpie", site, func() -> bool: return fence.pop_front())
	check(not outcomes.back().is_empty() and fence.is_empty(), "Late Harpie response fenced")

	side.sent.clear()
	var neutral := {"pitch": 0.0, "roll": 0.0, "yaw": 0.0, "throttle": 0.0, "posture": "standing"}
	check(side.held == neutral, "A ready Harpie has zero throttle before the initial pilot command")
	var started := harpie(world, "crosswind-gust", "flying")
	started.harpie.controls = neutral.duplicate()
	started.harpie.launch_assist = false
	var windy := site.merged({"weather":"crosswind-gust"},true)
	var prepared := harpie(world,"crosswind-gust").merged(windy)
	side.replies = [ok(prepared),ok(started)]
	await side.start("crosswind-gust")
	check(side.sent.size() == 2 and side.sent[0].path == "/api/harpie/place" and side.sent[0].body == windy
		and side.sent[1].path == "/api/harpie/start", "Changing weather retains the exact roof and bearing")
	check(side.held == neutral and side._state.held == neutral, "Manual start preserves zero throttle")
	var first := started.duplicate(true)
	first.harpie.control_sequence = 1
	side.replies = [ok(first)]
	await side.poll(1000, true)
	check(side.sent.back().path == "/api/harpie/command"
		and side.sent.back().body == neutral.merged({"run_id": "harpie-live", "sequence": 1}),
		"First idle heartbeat leaves all manual targets neutral")
	side.send_controls({"roll": 0.3})
	side.send_controls({"pitch": -0.1})
	var steering := first.duplicate(true)
	steering.harpie.control_sequence = 2
	steering.harpie.controls.roll = 0.3
	steering.harpie.controls.pitch = -0.1
	side.replies = [ok(steering)]
	await side.poll(1500, true)
	check(side.sent.back().body == steering.harpie.controls.merged({"run_id": "harpie-live", "sequence": 2}),
		"Explicit roll and pitch leave the initial throttle at zero")
	side.send_controls({"throttle": 0.42})
	var powered := steering.duplicate(true)
	powered.harpie.control_sequence = 3
	powered.harpie.controls.throttle = 0.42
	side.replies = [ok(powered)]
	await side.poll(2000, true)
	check(side.sent.back().body == powered.harpie.controls.merged({"run_id": "harpie-live", "sequence": 3}),
		"Only an explicit throttle change powers up Harpie")
	side.send_controls({"throttle": 0.9})
	var fresh := started.duplicate(true)
	fresh.run_id = "fresh-harpie"
	side._adopt_harpie(fresh)
	check(side.held == neutral and side._pending.is_empty(), "Fresh pilot telemetry clears old throttle and inputs")
	var delegated := harpie(world, "headwind", "flying")
	delegated.authority = "colin"
	side._adopt_harpie(released)
	side.replies = [ok(delegated)]
	await side.start("headwind", "colin")
	check(side.sent.back().body == {"authority": "colin"} and side._state.authority == "colin",
		"Harpie release preserves chosen external authority")
	var paused := delegated.duplicate(true)
	paused.paused = true
	side._adopt_harpie(paused)
	var manual := paused.duplicate(true)
	manual.authority = "manual"
	manual.harpie.controls = {"throttle": 0.41}
	side.replies = [ok(manual)]
	await side.change_pilot("other", "manual")
	check(side.replies.size() == 1 and side._state.authority == "colin", "Wrong Harpie run cannot take control")
	await side.change_pilot(paused.run_id, "manual")
	check(side.sent.back().body == {"run_id": paused.run_id, "authority": "manual", "paused": true}
		and side._state.paused and side._state.authority == "manual" and side.held.throttle == 0.41,
		"Harpie handover remains paused and uses measured input")
	side.replies = [ok(paused)]
	await side.change_pilot(paused.run_id, "colin")
	check(side.sent.back().body == {"run_id": paused.run_id, "authority": "colin", "paused": true}
		and side._state.paused and side._state.authority == "colin", "Paused Harpie returns to Colin on the same run")
	side.replies = [ok(delegated)]
	await side.pause(false, paused.run_id, "colin")
	check(not side._state.paused and side._state.authority == "colin", "Resume retains the external pilot")
	side.replies = [ok(delegated)]
	side.send_controls({"roll": 0.95})
	await side.poll(2300, true)
	check(side.sent.back().body == null and side._pending.is_empty(), "Colin has exclusive Harpie controls")
	side.replies = [ok(manual)]
	await side.change_pilot(paused.run_id, "manual")
	check(side._state.paused and side._state.authority == "manual", "A running Harpie can be interrupted directly")
	manual.authority_revision = 3
	side._adopt_harpie(manual)
	var resumed := manual.duplicate(true)
	resumed.paused = false
	side.replies = [ok(resumed)]
	await side.pause(false, manual.run_id, "manual")
	check(side.sent.back().body.authority_revision == 3, "Harpie resumes only for the same authority revision")
	side.replies = [ok(resumed)]
	await side.poll(2500, true)
	side.send_controls({"pitch":0.15})
	side.replies = [ok(resumed)]
	await side.poll(2600, true)
	check(side.sent.back().body.authority_revision == 3 and side.sent.back().body.pitch == 0.15,
		"Explicit Harpie input uses the next read slot without waiting for the idle heartbeat")

	var out := {"boat": {"id": "ricochet-airport", "variant": "ricochet-concept-a",
		"profile_id": "rc01-planing-3pt-v1", "dockedAt": "airport-landing-ricochet", "command": {"throttle": 0.0},
		"body_poses": {"airframe": {}}, "surface_limits": {"throttle": {"min": 0, "max": 1}},
		"configuration": {"model_xml_sha256": "1".repeat(64), "geometry_sha256": "2".repeat(64)}}}
	var fleet := {"schema": "vtx-harbour-fleet-public-v1", "selectedId": "ricochet-airport",
		"generation": "fleet-one", "boats": [out.boat], "t_s": 5.0}
	side._clear()
	side.replies = [ok(fleet), ok(fleet), ok({"geometry_sha256": "2".repeat(64), "meshes": [{}]})]
	await side.select("ricochet", {}, "ricochet-airport", "rc01-planing-3pt-v1", "calm")
	check(side.family == "ricochet" and side._state.boat.id == "ricochet-airport", "Helm publishes the selected boat")
	var stale := fleet.duplicate()
	stale["generation"] = "fleet-two"
	check(not side._adopt_boat(stale).is_empty(), "An unrelated fleet generation cannot refresh current controls")
	check(not side._state.active, "Selecting a moored boat does not grant an underway helm")
	var water := {"departure": [157.0, -675.0], "departure_heading_deg": 180.0}
	out.boat.merge(water)
	side.replies = [ok(stale)]
	await side.place("ricochet", water, func() -> bool: return true)
	check(not outcomes.back().is_empty(), "Stale generation cannot confirm a boat placement")
	side.replies = [ok(fleet)]
	await side.place("ricochet", water, func() -> bool: return true)
	var posted: Dictionary = side.sent.back().body
	check(side.sent.back().path == "/api/native/harbour/action" and posted.action == "place"
		and posted.generation == "fleet-one" and posted.profile == out.boat.profile_id and posted.boatId == out.boat.id
		and posted.departure == water.departure and posted.departure_heading_deg == 180.0
		and not side._state.active and outcomes.back().is_empty(), "Placed only the selected hull without acquiring its helm")
	out.boat.dockedAt = null
	out.boat.active = false
	fleet.saved = true
	var helm := fleet.duplicate(true)
	helm.boats[0].merge({"active": true, "run_id": "helm-one", "authority": "manual", "control_sequence": -1}, true)
	side.replies = [ok(helm)]
	await side.start("calm")
	check(side._state.active and side._state.run_id == "helm-one", "A confirmed undock enables the local helm")
	side.send_controls({"throttle": 0.4})
	check(is_equal_approx(side.held.throttle, 0.4), "Helm reports desired controls between posts")
	side.replies = [ok(helm)]
	await side.poll(3000, true)
	check(side.sent.back().body.command.throttle == 0.4 and side.sent.back().body.sequence == 0
		and side.sent.back().body.run_id == "helm-one", "Manual control fenced by run and sequence")
	side.replies = [ok(fleet)]
	await side.end()
	check(not side._state.active and side.sent[-1].body.action == "end" and side.sent[-1].body.run_id == "helm-one",
		"Ending the named helm requires a neutral, saved fleet")
	var colin_fleet := helm.duplicate(true)
	colin_fleet.boats[0].run_id = "helm-two"
	colin_fleet.boats[0].authority = "colin"
	side.replies = [ok(colin_fleet)]
	await side.start("calm", "colin")
	check(side.sent.back().body.action == "start" and side.sent.back().body.authority == "colin"
		and side.can_change_pilot("helm-two", "colin"), "Ricochet accepts acknowledged external authority")
	var operator_fleet := colin_fleet.duplicate(true)
	operator_fleet.boats[0].authority = "manual"
	operator_fleet.boats[0].authority_revision = 1
	side.replies = [ok(operator_fleet)]
	await side.change_pilot("helm-one", "manual")
	check(side.replies.size() == 1 and side.can_change_pilot("helm-two", "colin"), "Old run cannot change the current helm")
	await side.change_pilot("helm-two", "manual")
	check(side.sent.back().body.action == "authority" and side.sent.back().body.authority == "manual"
		and side._state.authority == "manual" and not side.can_change_pilot("helm-two", "colin"), "Manual Ricochet helm requires acknowledgement")
	side.send_controls({"throttle": 0.8})
	side.replies = [ok(colin_fleet)]
	await side.change_pilot("helm-two", "colin")
	check(side.sent.back().body == {"action":"authority", "authority":"colin", "generation":"fleet-one",
			"profile":out.boat.profile_id, "boatId":out.boat.id, "run_id":"helm-two", "authority_revision":1}
		and side._state.authority == "colin" and side._pending.is_empty() and not side._state.paused,
		"Ricochet delegates the same moving hull and cancels pending manual input")
	side.replies = [ok(colin_fleet)]
	await side.poll(3600, true)
	check(side.sent.back().body == null, "A pending manual command cannot cross a helm handover")
	var monitor := StockBridge.new()
	root.add_child(monitor)
	monitor._ready = true
	monitor._vehicles = side
	monitor._on_vehicle_snapshot(side._state)
	monitor._pilot_run = "helm-two"
	monitor._pilot_requested_msec = Time.get_ticks_msec()
	monitor._pilot_started_msec = monitor._pilot_requested_msec
	var seat := {"active":true,"authority":"colin","vehicle_family":"ricochet","run_id":"helm-one","pilot_owner":"external"}
	monitor._on_pilot_status(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify(seat).to_utf8_buffer())
	check(monitor.pilot_assignment() == "Checking pilot", "A previous helm cannot confirm the assigned pilot")
	seat.run_id = "helm-two"
	monitor._on_pilot_status(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify(seat).to_utf8_buffer())
	check(monitor.pilot_assignment() == "Pilot assigned", "The current helm confirms assignment")
	monitor._pilot_sampled_msec -= monitor.CONTROL_FRESHNESS_MSEC + 1
	monitor._pilot_started_msec = monitor._pilot_sampled_msec
	check(monitor.pilot_assignment() == "Pilot status delayed" and monitor.can_change_pilot(),
		"A slow status reply never obstructs manual takeover")
	monitor._vehicles = null
	monitor.queue_free()
	side.queue_free()

	var bridge := StockBridge.new()
	root.add_child(bridge)
	bridge.select_scenario("playgrounds")
	bridge._ready = true
	bridge.runtime_identity = {"runtime_source_sha256": "fixture-runtime"}
	bridge._world = world.duplicate(true)
	bridge._world["vaderland"] = {"operations": {"annex": {"doors": [{"id": "west"}]}}}
	bridge._on_stock_selected("r6", {
		"active": true, "paused": false, "mode": "live", "run_id": "r6-live", "authority": "manual",
		"runtime_source_sha256": "fixture-runtime", "environment": world,
		"runtime_hash_scheme": "vtx-python-tree-at-import-v1", "inspection_selection_known": true,
		"observation": {"observation_id": 12, "configuration": {"airframe_variant": "r6"}},
		"rendering_truth": {"body_poses": {"airframe": {}}, "command": {"engine": 1.0, "collective_deg": [0, 0, 0, 0]},
			"provenance": {"airframe_variant": "r6", "render_asset": "/assets/airframe-r6.glb",
				"ledger_sha256": "787b032b82c724984a88df596e81708687a5ae5f4d23396113e88fc1a162ab3e"}}})
	check(bridge.vehicle_family() == "r6" and bridge.accepts_controls(), "Stock R6 uses the pinned legacy truth shape")
	bridge.send_controls({"collective_deg": [1, 2, 3, 4]})
	check(bridge.held_controls().collective_deg == [1, 2, 3, 4] and bridge.held_controls().engine == 1.0,
		"R6 partial edit retains the full target before a network acknowledgement")
	check(not bridge.request_iris("east", true) and bridge.request_iris("west", true),
		"Only doors in the selected world can enter the normal command lane")
	check(not bridge.pause(true), "An iris mutation prevents a concurrent lifecycle operation")
	bridge._process_session_command(Time.get_ticks_msec())
	check(bridge.sent == {"environment": world.id, "door": "west", "open": true}, "Iris mutation uses exact Road field names")
	bridge._on_command(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(),
		JSON.stringify({"door": "west", "open": true, "iris": {"west": {"target": 1.0}}}).to_utf8_buffer())
	check(bridge.last_view.iris.has("west") and bridge._session_command.is_empty(), "Iris acknowledgement updates the visible physical state")
	var external := bridge.last_view.duplicate(true)
	external.authority = "colin"
	bridge._accept_stock_snapshot(external, Time.get_ticks_msec(), true)
	external.rendering_truth.command.collective_deg = [5, 6, 7, 8]
	bridge._accept_stock_snapshot(external, Time.get_ticks_msec(), true)
	check(bridge.held_controls().collective_deg == [5,6,7,8] and not bridge.accepts_controls(),
		"R6 externally commanded targets track each live snapshot")
	var resumed_r6 := external.duplicate(true)
	resumed_r6.authority = "manual"
	resumed_r6.paused = true
	resumed_r6.rendering_truth.command.tilt_deg = [[0,0],[0,0],[0,0],[0,0]]
	bridge._accept_stock_snapshot(resumed_r6, Time.get_ticks_msec(), true)
	check(bridge._r6_last_command_msec == 0 and not bridge.accepts_controls(), "Paused R6 handover sends no manual commands")
	var flying := resumed_r6.duplicate(true)
	flying.paused = false
	bridge._accept_stock_snapshot(flying, Time.get_ticks_msec(), true)
	check(bridge._r6_last_command_msec > 0 and bridge.held_controls().collective_deg == [5,6,7,8],
		"R6 resume renews the measured controls before the bench lease can expire")
	bridge.queue_free()
	if failures == 0:
		print("PASS Road vehicle transport: named parking, Harpie weather, Ricochet helm, R6 targets, and iris serialization")
	quit(0 if failures == 0 else 1)
