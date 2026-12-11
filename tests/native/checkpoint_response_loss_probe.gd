extends SceneTree
## A dropped recovery response must never cause a second POST or accept the wrong paused flight.

class RecordingBridge extends "res://runtime/bridge.gd":
	var posts := 0
	var finished: Array[String] = []

	func _send(path: String, _body: Dictionary) -> bool:
		posts += 1
		_command_path = path
		return true

	func deliver(view: Dictionary) -> void:
		_accept_snapshot(JSON.stringify(view, "", true, true).to_utf8_buffer(), Time.get_ticks_msec(), true)

const SOURCE := "11111111111111111111111111111111"
const RUN := "historical-phantom"
const CHILD := "continued-phantom"
const CLOCK := 77.17999999996606
const CONFIG := "58d12857e3d38b50deeefa982974f4e54bd37f72823218a3e5c31b9000144ba3"
const MODEL := "Phantom retained checkpoint"
var failures: Array[String] = []
var checked := 0
var profile := ""

func check(value: bool, label: String) -> void:
	checked += 1
	if not value:
		failures.append(label)
		push_error(label)

func store(path: String, contents: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(contents)
	file.close()

func bridge_for(action: String) -> RecordingBridge:
	var b := RecordingBridge.new()
	b.select_scenario("playgrounds")
	b._stock_unselected = true
	b._stock_variant = "r6"
	b._ready = true
	b._last_snapshot_msec = Time.get_ticks_msec()
	b.runtime_identity.runtime_source_sha256 = b.ROAD_RUNTIME_SHA256
	b.session_path = profile.path_join(action.md5_text())
	b.requires_recovery = action != "saved"
	b.last_view = {"active":false, "paused":false, "mode":"inspection", "run_id":null}
	b.session_command_finished.connect(func(_path: String, error: String) -> void: b.finished.append(error))
	return b

func token() -> String:
	return ('{"live-flight-checkpoint.json": "' + MODEL.sha256_text() + '"}').sha256_text()

func offer() -> Dictionary:
	return {"source":SOURCE, "available":true, "restore_available":true, "fork_available":true,
		"fresh_start_available":true, "run_id":RUN, "variant":"phantom-a10d", "checkpoint_time_s":CLOCK,
		"checkpoint_sha256":MODEL.sha256_text(), "recovery_token":token()}

func ownership(b: RecordingBridge, source: String, phase: String) -> void:
	var claim := {"source":source, "owner":b.session_path.get_file(), "run_id":RUN, "phase":phase}
	store(profile.path_join(".native-flight-ownership").path_join(RUN + ".json"), JSON.stringify(claim))

func snapshot(b: RecordingBridge, run_id: Variant = RUN, variant := "phantom-a10d") -> Dictionary:
	var fresh: bool = run_id == null
	var truth := {"t_s":CLOCK, "variant":variant, "config_sha256":CONFIG}
	if variant == "r6":
		truth = {"t_s":CLOCK, "body_poses":{"airframe":{}}, "provenance":{"airframe_variant":"r6",
			"render_asset":"/assets/airframe-r6.glb", "ledger_sha256":"787b032b82c724984a88df596e81708687a5ae5f4d23396113e88fc1a162ab3e"}}
	return {"active":not fresh, "paused":not fresh, "mode":"inspection" if fresh else "live",
		"authority":"manual", "run_id":run_id, "recovery_blocked":false, "inspection_selection_known":not fresh,
		"environment":{"id":b.scenario.environment,"key":b.scenario.environment,"version":b.scenario.version,
			"seed":41031,"displayed_world_sha256":b.scenario.world_hash},
		"runtime_hash_scheme":"vtx-python-tree-at-import-v1", "runtime_source_sha256":b.ROAD_RUNTIME_SHA256,
		"observation":{"configuration":{"airframe_variant":variant}}, "rendering_truth":truth}

func record_identity(b: RecordingBridge, run_id: String) -> void:
	store(b.session_path.path_join("evidence/flights").path_join(run_id).path_join("aircraft_identity.json"),
		JSON.stringify({"verified":true, "variant":"phantom-a10d", "config_sha256":CONFIG}))

func dispatch(b: RecordingBridge, action: String, data: Dictionary) -> void:
	var admitted: bool
	if action == "saved":
		admitted = b.restore_saved_flight({"source":SOURCE,"run_id":RUN,"t_s":CLOCK,"available":true,
			"environment":b.scenario.environment,"variant":"phantom-a10d"})
	else:
		admitted = b.resolve_checkpoint_recovery(action,data)
	check(admitted, action + " admitted")
	b._process_session_command(Time.get_ticks_msec())
	check(b.posts == 1, action + " sent one POST")

func lose_reply(b: RecordingBridge) -> void:
	b._on_command(HTTPRequest.RESULT_TIMEOUT,0,PackedStringArray(),PackedByteArray())
	b._process_session_command(Time.get_ticks_msec())
	check(b.posts == 1 and b.finished.is_empty() and not b.accepts_controls(), "Timeout fences input without resending")

func _initialize() -> void:
	profile = ProjectSettings.globalize_path("user://").path_join("response-loss-" + Crypto.new().generate_random_bytes(6).hex_encode())
	store(profile.path_join(SOURCE).path_join("pilot/live-flight-checkpoint.json"), MODEL)
	for action: String in ["resume","fork","fresh","saved"]:
		var b := bridge_for(action)
		var data := offer()
		dispatch(b,action,data)
		lose_reply(b)
		var id: Variant = null if action == "fresh" else (CHILD if action == "fork" else RUN)
		var view := snapshot(b,id,"r6" if action == "fresh" else "phantom-a10d")
		if id is String:
			record_identity(b,id)
		ownership(b,SOURCE,"importing")
		b.deliver(view)
		check(b.finished.is_empty(), action + " refuses uncommitted ownership")
		ownership(b,"22222222222222222222222222222222","restored")
		b.deliver(view)
		check(b.finished.is_empty(), action + " refuses different source")
		ownership(b,SOURCE,"restored")
		if action == "fork":
			var txn := b.session_path.path_join("pilot/fork-transactions").path_join(MODEL.sha256_text() + ".json")
			var lineage := {"state":"publish_started","parent_run_id":RUN,"child_run_id":CHILD,"checkpoint_sha256":MODEL.sha256_text()}
			store(txn,JSON.stringify(lineage))
			b.deliver(view)
			check(b.finished.is_empty(), "A prepared fork is insufficient")
			lineage.state = "committed"
			store(txn,JSON.stringify(lineage))
		elif action == "fresh":
			var saved := b.session_path.path_join("pilot/checkpoint-history/start-fresh-" + token()).path_join("live-flight-checkpoint.json")
			store(saved,"other bytes")
			b.deliver(view)
			check(b.finished.is_empty(), "Idle view with incorrect archive is insufficient")
			store(saved,MODEL)
		else:
			b.deliver(snapshot(b,"wrong-run"))
			var drifted := view.duplicate(true)
			drifted.rendering_truth.t_s = CLOCK + 0.0025
			b.deliver(drifted)
			check(b.finished.is_empty(), "Different run/time cannot complete restore")
		b.deliver(view)
		check(b.posts == 1 and b.finished == [""] and b._session_command.is_empty() and not b.requires_recovery
			and b.last_view.run_id == id and b.last_view.paused == (action != "fresh"), action + " accepted post-commit snapshot")
		b.free()
	var r6 := bridge_for("r6")
	var argon := offer()
	argon.variant = "r6"
	dispatch(r6,"resume",argon)
	lose_reply(r6)
	ownership(r6,SOURCE,"restored")
	check(r6._check_snapshot_watchdog(Time.get_ticks_msec() + r6.SNAPSHOT_TIMEOUT_MSEC + 1),
		"A late transaction can outlast the ordinary snapshot watchdog")
	var r6_view := snapshot(r6,RUN,"r6")
	r6.deliver(r6_view)
	check(r6.finished == [""] and r6.last_view.vehicle_family == "r6" and r6.last_view.paused,
		"Matching Argon body/ledger and source identity restore paused")
	r6.free()
	var expired := bridge_for("uncertain")
	dispatch(expired,"resume",offer())
	lose_reply(expired)
	check(not expired._check_snapshot_watchdog(Time.get_ticks_msec() + expired.START_TIMEOUT_MSEC + 1)
		and expired._failed and expired.posts == 1 and not expired.resolve_checkpoint_recovery("resume", offer()),
		"An unconfirmed mutation remains fenced at the end of reconciliation; no duplicate request")
	expired.free()
	var rejected := bridge_for("reject")
	dispatch(rejected,"resume",offer())
	rejected._on_command(HTTPRequest.RESULT_SUCCESS,409,PackedStringArray(),'{"detail":"saved records changed"}'.to_utf8_buffer())
	check(rejected.finished.size()==1 and "saved records changed" in rejected.finished[0] and rejected.requires_recovery,
		"Definitive 409 remains a failure")
	rejected.free()
	print(JSON.stringify({"checks":checked,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
