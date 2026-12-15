extends SceneTree
## Real loopback connection reuse, reply loss, newer inputs and handoff.
const Bridge = preload("res://runtime/bridge.gd")
var listener := TCPServer.new()
var bridge := Bridge.new()
var peer: StreamPeerTCP
var requests := 0
var payloads := []
var connections := 0
var buffer := ""
var drop := 0
var fails := 0


func _initialize() -> void:
	run.call_deferred()


func check(test: bool, msg: String) -> void:
	if not test:
		fails += 1
		push_error(msg)


func serve() -> void:
	if listener.is_connection_available():
		peer = listener.take_connection()
		connections += 1
		buffer = ""
	if peer == null:
		return
	peer.poll()
	if peer.get_available_bytes() > 0:
		buffer += peer.get_utf8_string(peer.get_available_bytes())
	var split := buffer.find("\r\n\r\n")
	if split < 0:
		return
	var n := int(buffer.to_lower().get_slice("content-length: ",1).get_slice("\r\n",0))
	var body := buffer.substr(split+4)
	if body.length()<n:
		return
	check(buffer.begins_with("POST /api/action HTTP/1.1"),"action only")
	check(buffer.contains("Authorization: Bearer test-local"),"auth")
	buffer = ""
	requests += 1
	var data: Dictionary = JSON.parse_string(body)
	check(data.expected_run_id == "run-a" and data.authority == "manual","fenced")
	payloads.append(data)
	if drop>0:
		drop -= 1
		peer.disconnect_from_host()
		peer = null
		return
	var reply := '{"accepted":true,"apply_t_s":0.2}'
	peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n%s" % [reply.length(), reply]).to_utf8_buffer())


func send(data: Dictionary, supersede := false, handoff := false) -> void:
	bridge._submitted_controls = data.duplicate()
	bridge._submitted_run = "run-a"
	var payload := data.duplicate()
	payload.merge({"authority":"manual","expected_run_id":"run-a","schema":"phantom-fbw-1","reason":"fixture"})
	bridge._last_snapshot_msec = Time.get_ticks_msec()
	check(bridge._send("/api/action",payload),"send")
	var start := Time.get_ticks_msec()
	while not bridge._command_path.is_empty() and not bridge._failed and Time.get_ticks_msec()-start<3200:
		await process_frame
		serve()
		var now := Time.get_ticks_msec()
		bridge._last_snapshot_msec = now
		bridge._poll_axes(now)
		if bridge._axis_attempt==2 and supersede:
			bridge.send_controls({"pitch":0.,"vertical_speed_m_s":0.})
			supersede=false
		if bridge._axis_attempt==2 and handoff:
			bridge.last_view.pilot_epoch += 1
			handoff=false
	check(bridge._command_path.is_empty() or bridge._failed,"bounded completion")


func run() -> void:
	if listener.listen(0,"127.0.0.1")!=OK:
		quit(2)
		return
	root.add_child(bridge)
	bridge.set_process(false)
	bridge._ready = true
	bridge._port = listener.get_local_port()
	bridge._token = "test-local"
	bridge.last_view = {"active":true,"paused":false,"authority":"manual","mode":"live","run_id":"run-a","pilot_epoch":4}
	bridge._command_request = bridge._new_request()
	bridge._command_request.request_completed.connect(bridge._on_command)
	for key in ["pti","airbrake","stability_mode","wing","canard_fold","trim_delta"]:
		check(not Bridge._absolute_axes({key:1}),"one-shot field "+key)
	for i in 20:
		await send({"pitch":i*.01,"yaw":0.})
		if bridge._failed:
			break
	check(connections==1 and requests==20,"persistent connection")
	check(is_equal_approx(bridge._acknowledged_controls.get("pitch",-1.),.19),"accepted pitch")
	drop=1
	await send({"pitch":.85,"roll":.16,"collective":.7},true)
	check(requests==22 and connections==2,"only one repeat")
	check(payloads.size()==22 and payloads[-1].pitch==0. and payloads[-1].roll==.16 and payloads[-1].vertical_speed_m_s==0. and not payloads[-1].has("collective"),"freshest values")
	drop=1
	await send({"pitch":.43},false,true)
	check(requests==23 and not bridge._failed,"no retry over pilot fence")
	drop=5
	await send({"pitch":.33})
	check(requests==26 and bridge._failed,"bounded attempts")
	print("AXIS ",JSON.stringify({"requests":requests,"connections":connections,"failed_checks":fails}))
	bridge.free()
	listener.stop()
	quit(1 if fails else 0)
