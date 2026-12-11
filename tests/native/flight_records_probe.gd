extends SceneTree

const Records = preload("res://ui/flight_records.gd")
const Identity = preload("res://runtime/replay_identity.gd")
const AirVehicle = preload("res://flight/road_air_vehicle.gd")

var _failure := false
var _active := false
var _path := ""
var _restored: Dictionary = {}


func _initialize() -> void:
	_verify.call_deferred()


func _check(passed: bool, message: String) -> void:
	if not passed:
		printerr(message)
		_failure = true


func _fetch(_request: HTTPRequest, path: String) -> Error:
	_path = path
	return OK


func _restore(record: Dictionary) -> bool:
	_restored = record.duplicate()
	return true


func _replay(run_id: String, source: String) -> PackedByteArray:
	return JSON.stringify({"mode": "POST_FLIGHT_AUDIT_ONLY", "run_id": run_id, "source": source,
		"frames": [{"t_s": 0.05, "fuel_kg": [2.0]}, {"t_s": 0.30, "fuel_kg": [1.9]}]}).to_utf8_buffer()


func _wait_for_decode(records: Control) -> void:
	var deadline := Time.get_ticks_msec() + 10000
	while not records._decoders.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(records._decoders.is_empty(), "Replay decode must finish without blocking the cockpit")


func _verify() -> void:
	var records := Records.new()
	root.add_child(records)
	records.setup(_fetch, func() -> bool: return not _active, _restore,
		func(record: Dictionary) -> bool: return not _active and record.get("available") == true, StyleBoxFlat.new())
	records.show()
	var previous := "bc83a3b22aa12fd665e495cc23ffad68"
	var fixture := {
		"records": [
			{"run_id": "flight-A", "replay_available": true, "source": "current"},
			{"run_id": "flight-B", "replay_available": true, "source": previous},
		],
		"saved": [{"run_id": "parked", "source": previous, "available": true}],
	}
	records._show_index(fixture)
	records._record_selected(1)
	records.open_record()
	_check(_path == "/api/native/flight-records/current/flight-A/replay", "A must be requested by exact run ID")
	records._record_selected(2)
	records._received(HTTPRequest.RESULT_SUCCESS, 200, [], _replay("flight-A", "current"))
	await _wait_for_decode(records)
	_check(records.active() and records.recording.get("run_id") == "flight-A", "Selecting B must not relabel A's frames")
	records._toggle_play()
	records.advance(0.26)
	_check(not records.playing and records.frame_index == 1, "Replay must advance in recorded time and stop at its last frame")
	records._seek(0)
	_check(records.frame_index == 0 and is_equal_approx(records.clock, 0.05), "Scrubbing must preserve the selected timestamp")
	records.close()

	records.show()
	records._show_index(fixture)
	records._record_selected(2)
	records.open_record()
	records._received(HTTPRequest.RESULT_SUCCESS, 200, [], _replay("flight-A", "current"))
	await _wait_for_decode(records)
	_check(not records.active() and "requested recording" in records._status.text, "A mismatched reply must remain out of replay")
	records._record_selected(1)
	records.open_record()
	_active = true
	records._received(HTTPRequest.RESULT_SUCCESS, 200, [], _replay("flight-A", "current"))
	await _wait_for_decode(records)
	_check(not records.active() and "live flight" in records._status.text, "An active flight must win over a pending replay")
	records._record_selected(0)
	records.open_record()
	_check(_restored.is_empty(), "Checkpoint restore must remain locked during a live flight")
	_active = false
	records.open_record()
	_check(_restored.get("run_id") == "parked" and _restored.get("source") == previous,
		"Explicit restore must use the selected saved checkpoint and original session ID")

	records.show()
	records._show_index(fixture)
	records._record_selected(1)
	records.open_record()
	records._received(HTTPRequest.RESULT_SUCCESS, 200, [], _replay("flight-A", "current"))
	records.close()
	await _wait_for_decode(records)
	_check(not records.active(), "Closing the panel must discard an in-flight decode")

	var reading := Identity.telemetry_frame({"fuel_kg": [64.0, 65.0]})
	_check(reading.observation == {"fuel_kg": [64.0, 65.0]}, "A physical frame must not invent unavailable sensor values")
	reading = Identity.telemetry_frame({"observation": {"baro_m": 17.0, "velocity_world_m_s": [1.0, "bad", 0.0]},
		"fuel_kg": [21.0, null]})
	_check(reading.observation == {"baro_m": 17.0}, "Only valid recorded sensors and fuel may appear in the standard cockpit")
	var r6 := AirVehicle.new()
	var assets := ProjectSettings.globalize_path("res://../public/assets")
	_check(r6.setup_recorded_r6(assets) and r6.asset_sha256 == AirVehicle.R6_RECORDED_SHA,
		"R6 replay must bind the exact recorded raw GLB")
	r6.free()
	if not _failure:
		print("Flight Records selection, provenance, timing, restore and recorded telemetry checks passed")
	quit(1 if _failure else 0)
