extends SceneTree
## Exercise the real HTTPRequest transport against placement_http.py's private server.

const Transport = preload("res://runtime/vehicle_transport.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var transport := Transport.new()
	root.add_child(transport)
	transport.configure(int(OS.get_environment("VTX_QA_PORT")), OS.get_environment("VTX_CLOUD_ACCESS_TOKEN"), {})
	var options := {"airframe_variant":"r6","environment":"vaderland-33-meridian","departure":[-26.4,1237.7],
		"departure_heading_deg":90.0,"start_configuration":"vtol"}
	var confirmed: Array = []
	transport.stock_selected.connect(func(family: String, view: Dictionary) -> void:
		confirmed.append([family, view.get("departure_heading_deg")]))
	var permitted := func() -> bool: return true
	transport.place("r6", options, permitted)
	var accepted: Array = await transport.operation_finished
	options.departure = [125.0, 125.0]
	transport.place("r6", options, permitted)
	var denied: Array = await transport.operation_finished
	print("HTTP placement ", accepted, " ", confirmed, " ", denied)
	var passed: bool = accepted == ["vehicle/place", ""] and confirmed == [["r6", 90.0]] and denied[0] == "vehicle/place" and str(denied[1]).contains("obstacle")
	transport.close()
	transport.queue_free()
	await process_frame
	quit(0 if passed else 1)
