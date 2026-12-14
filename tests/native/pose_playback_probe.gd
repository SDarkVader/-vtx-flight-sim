extends SceneTree

const Playback = preload("res://flight/pose_playback.gd")
var failures := 0


func require(condition: bool, context: String) -> void:
	if not condition:
		failures += 1
		push_error(context)


func _initialize() -> void:
	for hz: int in [60, 120]:
		for rate: float in [1.0, 0.15]:
			check_motion(hz, rate)
	if failures == 0:
		print("PASS measured pose clock, slow time, stops, pause, restart and corrections")
	quit(int(failures != 0))


func check_motion(hz: int, rate: float) -> void:
	var player := Playback.new()
	var packet := {"rendering_truth": {"t_s": 0.0}, "time_scale": rate,
		"active": true, "paused": false, "run_id": "qa"}
	var pose := Transform3D.IDENTITY
	var prev := 0.0
	var dt := 1.0 / float(hz)
	var step := 0
	var worst := 0.0
	for frame in range(hz * 6):
		var time := float(frame) * dt
		if time >= step * 0.1 + (0.024 if step % 2 else 0.0):
			packet.rendering_truth.t_s = rate * step * 0.1
			pose.origin.x = 85.0 * packet.rendering_truth.t_s
			step += 1
		var x := player.sample(pose, packet, dt).origin.x
		require(x <= pose.origin.x + 0.0001 and x >= prev, "Unobserved or backwards position")
		if time > 0.5:
			worst = maxf(worst, absf((x - prev) / (85.0 * rate * dt) - 1.0))
		prev = x
	require(worst < 0.08, "Excessive motion ripple at %d Hz and %.2f speed" % [hz, rate])
	require(player.sample(pose, packet, 0.5) == pose, "Stream stops on last actual measurement")
	pose.origin.x += 1.0
	require(player.sample(pose, packet, dt) == pose, "Same-time correction")
	packet.paused = true
	pose.origin.x += 1.0
	require(player.sample(pose, packet, dt) == pose, "Pause")
	packet.paused = false
	packet.run_id = "next"
	packet.rendering_truth.t_s = 0.0
	pose.origin = Vector3(-3885, 1, 0)
	require(player.sample(pose, packet, dt) == pose, "Placement must not animate across the map")
