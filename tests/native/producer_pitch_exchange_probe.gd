extends SceneTree

const Exchange = preload("res://tools/exchange_file.gd")

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	var report := {
		"source": "library", "frame_seconds": 0.02,
		"frames": [
			{"t": 0.035, "hz": 440.03, "midi": 69, "db": -13.0, "confidence": 0.998},
			{"t": 0.055, "hz": 440.03, "midi": 69, "db": -13.0, "confidence": 0.998},
			{"t": 0.075, "hz": 440.03, "midi": 69, "db": -13.0, "confidence": 0.998},
			{"t": 0.095, "hz": 440.03, "midi": 69, "db": -13.0, "confidence": 0.998},
		],
		"notes": [{"start_s": 0.025, "end_s": 0.105, "duration_s": 0.08, "note": "A4", "midi": 69,
			"hz": 440.0, "from_first": 0, "step": null}],
	}
	var bytes := (JSON.stringify(report, "  ") + "\n").to_utf8_buffer()
	var accepted := Exchange.from_json("session-pitch.json", bytes, "Producer")
	_expect(accepted.get("kind") == "pitch analysis", "Producer recognises analysis JSON")
	_expect(accepted.get("data") == bytes, "Save copy uses the exact original export")
	_expect("0.025 s   A4   440.0 Hz" in str(accepted.get("details")), "Preview shows the stable note")
	_expect(Exchange.from_json("session-pitch.json", bytes, "Engineering Inspection").has("error"),
		"Pitch reports stay in Producer")
	var silence := {"source": "file", "frame_seconds": 0.02,
		"frames": [{"t": 0.035, "hz": null, "midi": null, "db": -120.0, "confidence": null}], "notes": []}
	_expect("No stable monophonic pitch" in str(_parse(silence).get("details")), "Silent analysis retains its result")
	report.frames[1].t = report.frames[0].t
	_expect(_parse(report).has("error"), "Repeated frame times are rejected")
	report.frames[1].t = 0.055
	report.notes[0].hz = "unknown"
	_expect(_parse(report).has("error"), "Malformed notes are rejected")
	_expect(_parse({"source": "library", "frame_seconds": 0.02, "frames": []}).has("error"), "Unrelated JSON is rejected")
	for path: String in OS.get_cmdline_user_args():
		var published := Exchange.open(path, "Producer")
		_expect(published.get("kind") == "pitch analysis", "Source-generated analysis fixture")
		_expect(published.get("sha256") == FileAccess.get_sha256(path), "Source-generated file bytes are retained")
	print(JSON.stringify({"checks": _checks, "failures": _failures}))
	quit(0 if _failures.is_empty() else 1)


func _parse(report: Dictionary) -> Dictionary:
	return Exchange.from_json("report.json", JSON.stringify(report).to_utf8_buffer(), "Producer")


func _expect(ok: bool, context: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(context)
