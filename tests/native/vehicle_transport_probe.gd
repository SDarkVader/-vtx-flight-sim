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

	side.sent.clear()
	side.replies = [ok({"engaged": false}), ok(harpie(world, "crosswind-gust")), ok(harpie(world, "crosswind-gust", "flying"))]
	await side.start("crosswind-gust")
	check(side.sent.size() == 3 and side.sent[1].body.weather == "crosswind-gust"
		and side.sent[2].path == "/api/harpie/start", "Changed weather gets a prepared release before Start")
	side.send_controls({"roll": 0.3})
	side.send_controls({"pitch": -0.1})
	side.replies = [ok(harpie(world, "crosswind-gust", "flying", 1))]
	await side.poll(1000, true)
	var command: Dictionary = side.sent.back().body
	check(command.run_id == "harpie-live" and command.sequence == 1 and is_equal_approx(command.pitch, -0.1)
		and is_equal_approx(command.roll, 0.3) and is_equal_approx(command.throttle, 0.18),
		"Harpie sends a named, monotonically sequenced, full target")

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
	out.boat.dockedAt = null
	side.replies = [ok(fleet)]
	await side.start("calm")
	check(side._state.active, "A confirmed undock enables the local helm")
	side.send_controls({"throttle": 0.4})
	check(is_equal_approx(side.held.throttle, 0.4), "Helm reports desired controls between posts")
	side.replies = [ok(fleet), ok(fleet)]
	await side.end()
	check(not side._state.active and side.sent[-2].body.command.throttle == 0.0 and side.sent[-1].body.action == "save",
		"Ending helm cuts throttle before saving the fleet")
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
	bridge.queue_free()
	if failures == 0:
		print("PASS Road vehicle transport: named parking, Harpie weather, Ricochet helm, R6 targets, and iris serialization")
	quit(0 if failures == 0 else 1)
