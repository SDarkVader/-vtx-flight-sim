extends HTTPRequest

signal completed(receipt: Dictionary, message: String)

const Exchange = preload("res://tools/exchange_file.gd")

var _address := ""
var _assembly: Dictionary = {}
var _submitting := false


func _ready() -> void:
	timeout = 12.0
	max_redirects = 0
	body_size_limit = Exchange.MAX_DOCUMENT_BYTES
	request_completed.connect(_receive)


func run(port: int, assembly: Dictionary) -> void:
	if not _assembly.is_empty():
		return
	_address = "http://127.0.0.1:%d" % port
	_assembly = assembly
	_submitting = false
	if request(_address + "/api/engineering/bench") != OK:
		_finish({}, "Could not connect to the isolated Engineering Inspection service.")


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
	var receipt := Exchange.from_json("engineering-receipt.json", bytes, "Engineering Inspection")
	if receipt.get("kind") != "bench receipt" or receipt.details.get("assembly_json_sha256") != _assembly.sha256:
		_finish({}, "The bench did not return a receipt matching the submitted assembly.")
		return
	_finish(receipt, "Completed the isolated bench run.")


func _finish(receipt: Dictionary, message: String) -> void:
	_assembly = {}
	completed.emit(receipt, message)
