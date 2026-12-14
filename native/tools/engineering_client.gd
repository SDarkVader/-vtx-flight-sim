extends HTTPRequest

signal completed(receipt: Dictionary, message: String)

const Exchange = preload("res://tools/exchange_file.gd")
const BENCH_DIRECTORY := "game/tools/harpie"
const MAX_PACKAGED_RUN_MSEC := 40000

var _address := ""
var _assembly: Dictionary = {}
var _submitting := false
var _bench_pid := -1
var _bench_directory := ""
var _bench_deadline := 0


func _ready() -> void:
	timeout = 12.0
	max_redirects = 0
	body_size_limit = Exchange.MAX_DOCUMENT_BYTES
	request_completed.connect(_receive)
	set_process(false)


func run(port: int, assembly: Dictionary) -> void:
	if not _assembly.is_empty():
		return
	_assembly = assembly
	if has_packaged_bench():
		_run_packaged_bench()
		return
	_address = "http://127.0.0.1:%d" % port
	_submitting = false
	if request(_address + "/api/engineering/bench") != OK:
		_finish({}, "Could not connect to the isolated Engineering Inspection service.")


func _installation() -> String:
	if OS.has_feature("editor") and OS.get_environment("VTX_STUDIO_QA_ROOT") != "":
		return OS.get_environment("VTX_STUDIO_QA_ROOT")
	return OS.get_executable_path().get_base_dir()


func has_packaged_bench() -> bool:
	var installation := _installation()
	var bench := installation.path_join(BENCH_DIRECTORY)
	return FileAccess.file_exists(installation.path_join("runtime/pythonw.exe")) \
		and FileAccess.file_exists(bench.path_join("run_component_assembly.py")) \
		and FileAccess.file_exists(bench.path_join("engineering_bench.xml"))


func _run_packaged_bench() -> void:
	var details: Dictionary = _assembly.details
	var steps: Variant = details.get("steps")
	var components: Variant = details.get("components")
	if not (steps is int or steps is float) or not is_finite(float(steps)) or steps != floorf(steps) \
			or steps < 1 or steps > 2000 or not components is Array or components.is_empty() \
			or components.size() > 8 or _assembly.data.size() > Exchange.MAX_ASSEMBLY_BYTES:
		_finish({}, "The bench accepts 1–2000 steps, 1–8 components and a JSON file up to 64 KiB.")
		return
	var run_id := Crypto.new().generate_random_bytes(12).hex_encode()
	_bench_directory = ProjectSettings.globalize_path("user://engineering-bench").path_join(run_id)
	var input := _bench_directory.path_join("assembly.json")
	if DirAccess.make_dir_recursive_absolute(_bench_directory) != OK or Exchange.save_copy(input, _assembly.data) != OK:
		_finish({}, "Could not prepare the isolated bench input.")
		return
	var installation := _installation()
	var bench := installation.path_join(BENCH_DIRECTORY)
	var args := PackedStringArray(["-B", bench.path_join("run_component_assembly.py"),
		"--model", bench.path_join("engineering_bench.xml"), "--assembly", input,
		"--output", _bench_directory.path_join("receipt.json"), "--record-loads"])
	_bench_pid = OS.create_process(installation.path_join("runtime/pythonw.exe"), args)
	if _bench_pid < 0:
		_finish({}, "Could not start the included Engineering bench.")
		return
	_bench_deadline = Time.get_ticks_msec() + MAX_PACKAGED_RUN_MSEC
	set_process(true)


func _process(_delta: float) -> void:
	if OS.is_process_running(_bench_pid):
		if Time.get_ticks_msec() >= _bench_deadline:
			_finish({}, "The included Engineering bench did not complete in time.")
		return
	_bench_pid = -1
	var receipt := Exchange.open(_bench_directory.path_join("receipt.json"), "Engineering Inspection")
	if receipt.has("error"):
		_finish({}, "The included Engineering bench did not produce a receipt. Check the assembly inputs.")
		return
	_confirm_receipt(receipt)


func _clear_packaged_bench() -> void:
	set_process(false)
	if _bench_pid >= 0 and OS.is_process_running(_bench_pid):
		OS.kill(_bench_pid)
	_bench_pid = -1
	if not _bench_directory.is_empty():
		DirAccess.remove_absolute(_bench_directory.path_join("receipt.json"))
		DirAccess.remove_absolute(_bench_directory.path_join("assembly.json"))
		DirAccess.remove_absolute(_bench_directory)
		_bench_directory = ""


func _exit_tree() -> void:
	_clear_packaged_bench()


func _receive(result: int, status: int, _headers: PackedStringArray, bytes: PackedByteArray) -> void:
	var parser := JSON.new()
	var value: Variant = parser.data if parser.parse(bytes.get_string_from_utf8()) == OK else null
	if result != RESULT_SUCCESS or status != 200:
		var reason := value.get("error", "") as String if value is Dictionary else ""
		_finish({}, reason if not reason.is_empty() else "Start the Engineering Inspection service at the selected loopback port.")
		return
	if not _submitting:
		if not value is Dictionary or not value.get("sites") is Array or not value.get("demo") is Dictionary 				or not value.has("maxSteps") or not value.has("maxComponents"):
			_finish({}, "The selected port did not identify the isolated MuJoCo bench.")
			return
		_submitting = true
		if request_raw(_address + "/api/engineering/run", ["Content-Type: application/json"], HTTPClient.METHOD_POST, _assembly.data) != OK:
			_finish({}, "The assembly could not be submitted.")
		return
	_confirm_receipt(Exchange.from_json("engineering-receipt.json", bytes, "Engineering Inspection"))


func _confirm_receipt(receipt: Dictionary) -> void:
	if receipt.get("kind") != "bench receipt" or receipt.details.get("assembly_json_sha256") != _assembly.sha256:
		_finish({}, "The bench did not return a receipt matching the submitted assembly.")
		return
	var message := "Completed the isolated bench run."
	if receipt.details.get("rated_load_exceeded") == true:
		message += " Rated component load exceeded."
	_finish(receipt, message)


func _finish(receipt: Dictionary, message: String) -> void:
	_clear_packaged_bench()
	_assembly = {}
	completed.emit(receipt, message)
