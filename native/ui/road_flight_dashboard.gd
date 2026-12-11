extends VBoxContainer

const SECTIONS := ["Overview", "All experiments", "Geometry & mass", "Hinge & actuators", "Static trim", "Derivatives", "Rate control", "Recovery & acceptance", "Run log"]
const STATES := ["Not started", "In progress", "Blocked", "Passed", "Failed"]
const GATE_FIELDS := {
	"title": "Experiment", "depends": "Dependencies (gate IDs)", "gain": "Information gain",
	"inputs": "Inputs and evidence state", "output": "Required output", "criterion": "Pass criterion",
	"result": "Result", "action": "Next action",
}
const RUN_FIELDS := {
	"id": "Run ID (required)", "date": "Date", "model": "Model revision / SHA", "config": "Configuration / SHA",
	"runtime": "Runtime conditions & observations", "assessment": "Assessment method & criterion",
	"result": "Result / evidence state", "action": "Next action", "evidence": "Evidence link or path",
}

var _send: Callable
var _store_request: HTTPRequest
var _live_request: HTTPRequest
var _runs_request: HTTPRequest
var _refresh_timer: Timer
var _ready_to_save := false
var _store_busy := false
var _store_version := 0
var _next_store: Dictionary = {}
var _store: Dictionary = {}
var _runtime: Dictionary = {}
var _source_runs: Array = []
var _selected_gate := "01"
var _selected_runs: Array[String] = []
var _store_status: Label
var _live_status: Label
var _section: OptionButton
var _filter: OptionButton
var _import: OptionButton
var _summary: Label
var _program: VBoxContainer
var _gate_list: ItemList
var _detail: VBoxContainer
var _run_log: VBoxContainer
var _run_rows: VBoxContainer
var _comparison: VBoxContainer
var _form: Window
var _form_rows: VBoxContainer
var _form_status: Label
var _form_save: Button
var _form_fields: Dictionary = {}
var _form_gate: OptionButton
var _form_state: OptionButton
var _editing: Dictionary = {}
var _editing_gate := false
var _export_dialog: FileDialog


func setup(send: Callable) -> void:
	_send = send
	if is_node_ready() and is_visible_in_tree():
		_enter_page()


func _ready() -> void:
	name = "RoadFlightTestDashboard"
	add_theme_constant_override("separation", 8)
	_store = {"gates": INITIAL_GATES.duplicate(true), "runs": []}
	_store_request = _make_request(_store_received)
	_live_request = _make_request(_live_received)
	_runs_request = _make_request(_runs_received)
	_store_status = _label(self, "Loading…")
	var actions := HFlowContainer.new()
	add_child(actions)
	_button(actions, "Refresh", _refresh)
	_button(actions, "Export", _export)
	_button(actions, "Record a run", func() -> void: _open_form(false, _blank_run()))
	_section = _options(self, SECTIONS)
	_section.item_selected.connect(func(_index: int) -> void: _render())
	_label(self, "Live simulator", true)
	_live_status = _label(self, "Connecting to simulator…")
	_label(self, "Import a simulator run into this gate")
	_import = _options(self, ["Choose a run…"])
	_import.item_selected.connect(_import_run)
	_program = VBoxContainer.new()
	add_child(_program)
	_summary = _label(_program, "")
	_filter = _options(_program, ["All"] + STATES)
	_filter.item_selected.connect(func(_index: int) -> void: _render_gates())
	_gate_list = ItemList.new()
	_gate_list.custom_minimum_size.y = 122.0
	_gate_list.item_selected.connect(_select_gate)
	_program.add_child(_gate_list)
	_detail = VBoxContainer.new()
	_program.add_child(_detail)
	_run_log = VBoxContainer.new()
	add_child(_run_log)
	_label(_run_log, "Run history", true)
	_label(_run_log, "Select up to two runs to compare their configuration and outcome.")
	_run_rows = VBoxContainer.new()
	_run_log.add_child(_run_rows)
	_comparison = VBoxContainer.new()
	_run_log.add_child(_comparison)
	_create_form()
	_export_dialog = FileDialog.new()
	_export_dialog.title = "Export flight test dashboard"
	_export_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_export_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_export_dialog.add_filter("*.json", "Dashboard backup")
	_export_dialog.file_selected.connect(_export_to)
	add_child(_export_dialog)
	_refresh_timer = Timer.new()
	_refresh_timer.wait_time = 5.0
	_refresh_timer.timeout.connect(_refresh_live)
	add_child(_refresh_timer)
	visibility_changed.connect(_enter_page)
	_render()
	_enter_page()


func _enter_page() -> void:
	if not is_node_ready() or not _send.is_valid():
		return
	if is_visible_in_tree():
		_refresh()
		_refresh_timer.start()
	else:
		_refresh_timer.stop()


func _refresh() -> void:
	if not _store_busy and _send.is_valid():
		_load_store()
	_refresh_live()


func _refresh_live() -> void:
	if not _send.is_valid() or not is_visible_in_tree():
		return
	if _live_request.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
		if _send.call(_live_request, "/api/observe", HTTPClient.METHOD_GET, "") != OK:
			_live_status.text = "Simulator connection unavailable"
	if _runs_request.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
		_send.call(_runs_request, "/api/runs", HTTPClient.METHOD_GET, "")


func _load_store() -> void:
	_store_busy = true
	_store_status.text = "Loading…"
	if _send.call(_store_request, "/api/data", HTTPClient.METHOD_GET, "") != OK:
		_store_failed("Storage unavailable. Refresh to retry.")


func _store_received(result: int, code: int, _headers: PackedStringArray, bytes: PackedByteArray) -> void:
	var saving := not _next_store.is_empty()
	var response: Variant = _decode(result, bytes)
	if code != 200 or not response is Dictionary:
		var error: Variant = response.get("error") if response is Dictionary else null
		_store_failed(str(error) if error is String else ("Save failed" if saving else "Storage unavailable. Refresh to retry."))
		return
	var revision: Variant = response.get("version")
	var loaded: Variant = response.get("data")
	if loaded is String:
		loaded = JSON.parse_string(loaded)
	if not DashboardSchema.is_revision(revision) or not DashboardSchema.is_document(loaded):
		_store_failed("Dashboard storage returned an invalid record.")
		return
	if loaded.is_empty():
		loaded = {"gates": INITIAL_GATES.duplicate(true), "runs": []}
	_store = loaded
	_store_version = int(revision)
	_ready_to_save = true
	_store_busy = false
	_next_store.clear()
	_store_status.text = "Saved to dashboard"
	if saving:
		_form.hide()
		if not _editing_gate:
			_section.select(SECTIONS.find("Run log"))
	_render()
	_update_save_button()


func _store_failed(message: String) -> void:
	var saving := not _next_store.is_empty()
	_store_busy = false
	_next_store.clear()
	if not saving:
		_ready_to_save = false
	_store_status.text = message
	if saving:
		_form_status.text = message
	_update_save_button()


func _live_received(result: int, code: int, _headers: PackedStringArray, bytes: PackedByteArray) -> void:
	var data: Variant = _decode(result, bytes)
	if code != 200 or not data is Dictionary:
		_runtime = {}
		_live_status.text = "Simulator connection unavailable"
		return
	_runtime = data
	var state := "Ready for a mission"
	if data.get("active") == true:
		state = "Paused" if data.get("paused") == true else "Running"
	var configuration := _object(data.get("configuration"))
	var mission := _object(data.get("mission"))
	var world: Variant = mission.get("environment_version")
	_live_status.text = "%s\n%s · %s\nConfiguration: %s" % [state,
		configuration.get("airframe_revision", "No active aircraft"),
		"World version %s" % world if world != null else "No active world record",
		configuration.get("config_sha256", "Not available")]


func _runs_received(result: int, code: int, _headers: PackedStringArray, bytes: PackedByteArray) -> void:
	var data: Variant = _decode(result, bytes)
	if code != 200 or not data is Array:
		return
	_source_runs = data.filter(func(row: Variant) -> bool: return row is Dictionary and row.get("run_id") is String)
	_import.clear()
	_import.add_item("Choose a run…")
	for row: Dictionary in _source_runs:
		_import.add_item("%s — %s" % [row.run_id, row.get("outcome", "unknown")])
	_import.select(0)
	_import.disabled = _source_runs.is_empty()


func _import_run(index: int) -> void:
	if index < 1 or index > _source_runs.size():
		return
	var row: Dictionary = _source_runs[index - 1]
	var run := _blank_run()
	var phantom := _object(row.get("phantom"))
	var live := _object(_runtime.get("configuration"))
	run.id = row.run_id
	run.model = phantom.get("variant", live.get("airframe_revision", ""))
	run.config = phantom.get("config_sha256", live.get("config_sha256", "") if row.get("active") == true else "")
	run.runtime = "Simulator record: %s; simulated seconds: %s" % [row.get("outcome", "unknown"), row.get("simulated_seconds", "unknown")]
	run.evidence = "/api/runs"
	_import.select(0)
	_open_form(false, run)


func _render() -> void:
	var show_runs := _section.get_item_text(_section.selected) == "Run log"
	_program.visible = not show_runs
	_run_log.visible = show_runs
	if show_runs:
		_render_run_log()
	else:
		_render_gates()


func _render_gates() -> void:
	var area := _section.get_item_text(_section.selected)
	var state := _filter.get_item_text(_filter.selected)
	_gate_list.clear()
	var passed := 0
	for gate: Dictionary in _store.gates:
		if gate.status == "Passed":
			passed += 1
		if area not in ["Overview", "All experiments"] and gate.area != area:
			continue
		if state != "All" and gate.status != state:
			continue
		var index := _gate_list.add_item("%s  %s · %s" % [gate.id, gate.title, gate.status])
		_gate_list.set_item_metadata(index, gate.id)
		if gate.id == _selected_gate:
			_gate_list.select(index)
	_summary.text = "Experiments %d   ·   Gates passed %d / %d\nRecorded runs %d" % [_store.gates.size(), passed, _store.gates.size(), _store.runs.size()]
	_render_gate_detail()


func _select_gate(index: int) -> void:
	_selected_gate = _gate_list.get_item_metadata(index)
	_render_gate_detail()


func _render_gate_detail() -> void:
	_clear(_detail)
	var gate := _find_gate(_selected_gate)
	if _gate_list.item_count == 0:
		_label(_detail, "No experiments match this filter.")
		return
	if gate.is_empty() or not _gate_list.is_anything_selected():
		_gate_list.select(0)
		_selected_gate = _gate_list.get_item_metadata(0)
		gate = _find_gate(_selected_gate)
	_label(_detail, "%s · %s" % [gate.id, gate.title], true)
	_label(_detail, "%s · %s priority" % [gate.status, gate.priority])
	for key: String in ["depends", "gain", "inputs", "output", "criterion", "result", "action"]:
		_label(_detail, GATE_FIELDS[key], true)
		_label(_detail, gate[key])
	_button(_detail, "Edit experiment", _open_form.bind(true, gate))
	_button(_detail, "Record a run for this gate", func() -> void: _open_form(false, _blank_run()))


func _render_run_log() -> void:
	_clear(_run_rows)
	if _store.runs.is_empty():
		_label(_run_rows, "No runs recorded yet")
	for row: Dictionary in _store.runs:
		_label(_run_rows, row.id, true)
		_label(_run_rows, "%s · Gate %s\n%s" % [row.date, row.gate, _or_unknown(row.result, "Result not recorded")])
		var compare := CheckBox.new()
		compare.text = "Compare"
		compare.set_pressed_no_signal(row.id in _selected_runs)
		compare.toggled.connect(_compare_run.bind(row.id))
		_run_rows.add_child(compare)
		_button(_run_rows, "Edit run", _open_form.bind(false, row))
	_clear(_comparison)
	if not _selected_runs.is_empty():
		_label(_comparison, "Run comparison", true)
	for row: Dictionary in _store.runs:
		if not row.id in _selected_runs:
			continue
		_label(_comparison, row.id, true)
		for key: String in ["date", "model", "config", "runtime", "assessment", "result", "action", "evidence"]:
			_label(_comparison, RUN_FIELDS[key], true)
			_label(_comparison, _or_unknown(row[key], "Not recorded"))


func _compare_run(enabled: bool, id: String) -> void:
	if enabled:
		if _selected_runs.size() >= 2:
			_selected_runs.pop_front()
		_selected_runs.append(id)
	else:
		_selected_runs.erase(id)
	_render_run_log()


func _create_form() -> void:
	_form = Window.new()
	_form.visible = false
	_form.transient = true
	_form.exclusive = true
	_form.close_requested.connect(_close_form)
	add_child(_form)
	var panel := PanelContainer.new()
	_form.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var content := VBoxContainer.new()
	panel.add_child(content)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(scroll)
	_form_rows = VBoxContainer.new()
	_form_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_form_rows)
	_form_status = _label(content, "")
	var actions := HBoxContainer.new()
	content.add_child(actions)
	_button(actions, "Cancel", _close_form)
	_form_save = _button(actions, "Save changes", _save_form)


func _open_form(editing_gate: bool, values: Dictionary) -> void:
	if _form.visible:
		return
	_editing = values.duplicate()
	_editing_gate = editing_gate
	_form.title = "Edit experiment" if editing_gate else "Record a run"
	_form_save.text = "Save changes" if editing_gate else "Save run"
	_form_status.text = ""
	_form_fields.clear()
	_clear(_form_rows)
	var fields := GATE_FIELDS if editing_gate else RUN_FIELDS
	var multi := ["gain", "inputs", "output", "criterion", "runtime", "assessment", "result", "action"]
	for key: String in fields:
		_label(_form_rows, fields[key])
		if key in multi:
			var text := TextEdit.new()
			text.custom_minimum_size.y = 60.0
			text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
			text.text = str(values.get(key, ""))
			_form_rows.add_child(text)
			_form_fields[key] = text
		else:
			var line := LineEdit.new()
			line.text = str(values.get(key, ""))
			_form_rows.add_child(line)
			_form_fields[key] = line
			if key == "id":
				line.text_changed.connect(func(_text: String) -> void: _update_save_button())
	if editing_gate:
		_label(_form_rows, "Assessment status")
		_form_state = _options(_form_rows, STATES)
		_form_state.select(maxi(0, STATES.find(values.status)))
	else:
		_label(_form_rows, "Experiment")
		_form_gate = OptionButton.new()
		_form_gate.fit_to_longest_item = false
		_form_rows.add_child(_form_gate)
		for gate: Dictionary in _store.gates:
			var index := _form_gate.item_count
			_form_gate.add_item("%s — %s" % [gate.id, gate.title])
			_form_gate.set_item_metadata(index, gate.id)
			if gate.id == values.get("gate"):
				_form_gate.select(index)
	_update_save_button()
	_form.popup_centered_clamped(Vector2i(700, 750), 0.85)


func _update_save_button() -> void:
	if not is_instance_valid(_form_save):
		return
	var id: LineEdit = _form_fields.get("id")
	_form_save.disabled = not _ready_to_save or _store_busy or (not _editing_gate and (not is_instance_valid(id) or id.text.strip_edges().is_empty()))


func _close_form() -> void:
	if _next_store.is_empty():
		_form.hide()


func _save_form() -> void:
	if _form_save.disabled:
		return
	for key: String in _form_fields:
		_editing[key] = _form_fields[key].text
	if _editing_gate:
		_editing.status = _form_state.get_item_text(_form_state.selected)
	else:
		_editing.gate = _form_gate.get_selected_metadata()
		_editing.id = _editing.id.strip_edges()
	_next_store = _store.duplicate(true)
	var rows: Array = _next_store.gates if _editing_gate else _next_store.runs
	var index := rows.find_custom(func(row: Dictionary) -> bool: return row.id == _editing.id)
	if index == -1:
		rows.append(_editing.duplicate())
	else:
		rows[index] = _editing.duplicate()
	_store_busy = true
	_store_status.text = "Saving…"
	_form_status.text = "Saving…"
	_update_save_button()
	var body := JSON.stringify({"data": _next_store, "version": _store_version})
	if _send.call(_store_request, "/api/data", HTTPClient.METHOD_PUT, body) != OK:
		_store_failed("Save failed")


func _export() -> void:
	_export_dialog.current_file = "vtx-flight-test-backup.json"
	_export_dialog.popup_centered_ratio(0.65)


func _export_to(path: String) -> void:
	var output := FileAccess.open(path, FileAccess.WRITE)
	if output == null:
		_store_status.text = "Could not export dashboard backup."
		return
	output.store_string(JSON.stringify(_store, "  ") + "\n")
	_store_status.text = "Dashboard backup exported."


func _blank_run() -> Dictionary:
	return {"id": "", "date": Time.get_date_string_from_system(), "gate": _selected_gate, "model": "", "config": "",
		"runtime": "", "assessment": "", "result": "", "action": "", "evidence": ""}


func _find_gate(id: String) -> Dictionary:
	for gate: Dictionary in _store.gates:
		if gate.id == id:
			return gate
	return {}


func _make_request(completed: Callable) -> HTTPRequest:
	var request := HTTPRequest.new()
	request.use_threads = true
	request.max_redirects = 0
	request.body_size_limit = 2 * 1024 * 1024
	request.timeout = 15.0
	request.request_completed.connect(completed)
	add_child(request)
	return request


static func _decode(result: int, bytes: PackedByteArray) -> Variant:
	return JSON.parse_string(bytes.get_string_from_utf8()) if result == HTTPRequest.RESULT_SUCCESS else null


static func _object(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}


static func _or_unknown(value: String, fallback: String) -> String:
	return fallback if value.is_empty() else value


static func _clear(parent: Control) -> void:
	for child: Node in parent.get_children():
		parent.remove_child(child)
		child.queue_free()


static func _label(parent: Control, value: String, heading := false) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text = value
	label.add_theme_font_size_override("font_size", 12)
	if heading:
		label.add_theme_color_override("font_color", Color("#d4f66a"))
	parent.add_child(label)
	return label


static func _options(parent: Control, entries: Array) -> OptionButton:
	var options := OptionButton.new()
	options.fit_to_longest_item = false
	for value: String in entries:
		options.add_item(value)
	parent.add_child(options)
	return options


static func _button(parent: Control, caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.add_theme_font_size_override("font_size", 11)
	button.pressed.connect(action)
	parent.add_child(button)
	return button


class DashboardSchema:
	static func is_revision(value: Variant) -> bool:
		return (value is float or value is int) and is_finite(float(value)) and value >= 0 and floorf(float(value)) == float(value)

	static func is_document(value: Variant) -> bool:
		if not value is Dictionary:
			return false
		if value.is_empty():
			return true
		var gates: Variant = value.get("gates")
		var runs: Variant = value.get("runs")
		if not gates is Array or gates.is_empty() or not runs is Array:
			return false
		return _rows(gates, GATE_FIELDS.keys() + ["id", "area", "priority", "status"]) and _rows(runs, RUN_FIELDS.keys() + ["gate"])

	static func _rows(rows: Array, fields: Array) -> bool:
		var ids := {}
		for row: Variant in rows:
			if not row is Dictionary:
				return false
			for field: String in fields:
				if not row.get(field) is String:
					return false
			if row.id.is_empty() or ids.has(row.id):
				return false
			ids[row.id] = true
		return true


# The seven default gates are the reviewed c3f6364 dashboard-page.tsx program.
const INITIAL_GATES := [
	{
		"id": "01",
		"title": "Evidence integrity audit",
		"area": "Foundations",
		"priority": "Critical",
		"depends": "None",
		"gain": "Establish which runs and configurations can be trusted.",
		"inputs": "Implemented: run and configuration identifiers. Measured simulation: telemetry; hashes and coverage unknown.",
		"output": "Dataset manifest, model/config hashes, gaps and rejected-run list.",
		"criterion": "Proposed: all sources and configurations identified; timestamp gaps explained or quantified.",
		"result": "Not assessed",
		"action": "Index the local archive and reconcile selected runs with their configurations.",
		"status": "Not started"
	},
	{
		"id": "02",
		"title": "Geometry & mass reconciliation",
		"area": "Geometry & mass",
		"priority": "Critical",
		"depends": "01",
		"gain": "Resolve CG, inertia, stations and geometry mismatches before interpreting trim.",
		"inputs": "Implemented: parameter ledger and visual assets. Geometry version and current mass properties require reconciliation.",
		"output": "Coordinate table, mass/CG/inertia ledger and swept clearances.",
		"criterion": "Proposed: no unidentified mass terms; agree station tolerances before comparison.",
		"result": "Unknown",
		"action": "Match CAD, loaded GLB and parameter ledger by revision; export stations.",
		"status": "Not started"
	},
	{
		"id": "03",
		"title": "Hinge-load & actuator maps",
		"area": "Hinge & actuators",
		"priority": "Critical",
		"depends": "02",
		"gain": "Determine surface torque and rate capability under load.",
		"inputs": "Derived: current engineering estimates. Hinge-moment coefficients, linkage losses and torque–speed–temperature maps unknown.",
		"output": "Hinge torque versus condition and actuator capability envelope.",
		"criterion": "Proposed: required motion achieved with agreed torque and transient margin. Threshold to confirm.",
		"result": "Not measured",
		"action": "Define sweep axes, linkage geometry and source for actuator maps.",
		"status": "Not started"
	},
	{
		"id": "04",
		"title": "Static trim grid",
		"area": "Static trim",
		"priority": "Critical",
		"depends": "02, 03",
		"gain": "Find feasible operating points and remaining control authority.",
		"inputs": "Implemented: plant and parameter ledger. Derived: numerical trim; physical validation pending.",
		"output": "Six-axis residuals, trim controls, α, power and effector margins by speed/configuration.",
		"criterion": "Proposed: feasible trim; force residual <1% weight and moment residual <2% available axis authority. Confirm before use.",
		"result": "Not run",
		"action": "Define speed/configuration grid and build or locate trim harness.",
		"status": "Not started"
	},
	{
		"id": "05",
		"title": "Effector-derivative grid",
		"area": "Derivatives",
		"priority": "High",
		"depends": "04",
		"gain": "Identify control authority and cross-axis coupling at each trim.",
		"inputs": "Measured simulation: independent perturbations around trim. Physical effector maps remain tentative.",
		"output": "Force/moment Jacobian, singular values and saturation headroom.",
		"criterion": "Proposed: sufficient rank for controlled axes; compare perturbation results with dynamic response.",
		"result": "Not run",
		"action": "Specify perturbation size and independently step each effector.",
		"status": "Not started"
	},
	{
		"id": "06",
		"title": "Wingborne rate-control tests",
		"area": "Rate control",
		"priority": "High",
		"depends": "04, 05",
		"gain": "Test whether the controller stabilises the measured plant without hiding saturation.",
		"inputs": "Measured simulation: trimmed states, effector response and actuator limits. Controller design remains a candidate.",
		"output": "Axis doublets, settling, overshoot, α and actuator saturation traces.",
		"criterion": "Proposed: no divergence; <20% overshoot; no >90% actuator saturation for more than 0.25 s. Confirm applicability.",
		"result": "Not run",
		"action": "Select a trimmed condition and define test inputs and abort limits.",
		"status": "Not started"
	},
	{
		"id": "07",
		"title": "Recovery & acceptance evidence",
		"area": "Recovery & acceptance",
		"priority": "High",
		"depends": "01, 04, 05, 06",
		"gain": "Show repeatable recovery and preserve evidence for the acceptance decision.",
		"inputs": "Measured simulation: run traces and disturbances. Acceptance envelope and recovery limits not yet agreed.",
		"output": "Recovery traces, baseline comparison, evidence links and decision record.",
		"criterion": "To be agreed for each manoeuvre and configuration.",
		"result": "Not assessed",
		"action": "Define disturbances, recovery envelope and acceptance decision owner.",
		"status": "Not started"
	}
]
