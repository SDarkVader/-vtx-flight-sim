extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var actor = preload("res://flight/meridian_vehicle_view.gd").new()
	var packet = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	if not packet or not actor.setup(packet):
		quit(3)
		return
	root.add_child(actor)
	actor.update_from_view(packet, .016)
	if not actor.pose_ready or not actor._sparks or not actor._sparks.emitting:
		quit(1)
		return
	print("Emitting ",actor._sparks.amount, " particles from ", actor._sparks.global_position)
	packet.paused=true
	actor.update_from_view(packet,.016)
	if actor._sparks.visible or actor._sparks.emitting:
		quit(2)
		return
	actor.queue_free()
	await process_frame
	print("PASS triggered scraped hull, paused effect off")
	quit()
