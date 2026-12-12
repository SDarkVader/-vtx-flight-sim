extends SceneTree
## Exercise Main's actual draw gate on a disposable visible viewport.
## Run with the compatibility renderer on an isolated Xvfb display.

class FixtureBridge extends "res://runtime/bridge.gd":
	var started := false
	var fresh := false

	func start() -> void:
		started = true

	func accepts_world(payload: Dictionary) -> bool:
		return payload.get("id") == "startup_fixture"

	func has_fresh_snapshot() -> bool:
		return fresh


class FixtureGame extends "res://main.gd":
	var world_builds := 0
	var recovery_reads := 0

	func _init() -> void:
		bridge.free()
		bridge = FixtureBridge.new()
		bridge.requires_recovery = true

	func build_world() -> void:
		world_builds += 1
		var geometry := MeshInstance3D.new()
		geometry.mesh = BoxMesh.new()
		geometry.scale = Vector3(8.0, 4.0, 8.0)
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color("#4cbb83")
		geometry.material_override = material
		camera.add_child(geometry)
		geometry.position = Vector3(0,0,-20) # Keep the draw fixture in frame at the city and runway cameras.
		world_ready = true

	func lookup_road_recovery() -> void:
		recovery_reads += 1


var failures: Array[String] = []
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, detail: String) -> void:
	checks += 1
	if not condition:
		failures.append(detail)


func draw_frames(count: int) -> void:
	for index in count:
		await RenderingServer.frame_post_draw
		await process_frame


func cancel_is_available(game: FixtureGame) -> bool:
	var button := game.startup_screen._close
	return button.is_visible_in_tree() and not button.disabled and button.text == "Cancel loading" \
		and root.get_visible_rect().encloses(button.get_global_rect())


func run() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("The startup probe needs a rendering display.")
		quit(1)
		return
	root.size = Vector2i(1024, 720)
	var game := FixtureGame.new()
	root.add_child(game)
	check(game.startup_load_active() and not game.bridge.started, "Loading cover exists before simulator startup")
	await draw_frames(4)
	check(game.bridge.started, "Simulator startup follows initial display frames")
	check(cancel_is_available(game), "Cancel loading is visible and reachable during simulator startup")
	check(game.startup_load_active(), "An engine frame alone cannot uncover the game")
	check(game.startup_screen.get_node("LoadingBackdrop/VTXLoadingArtwork").texture != null, "The supplied VTX artwork is loaded")
	var initial_image := root.get_texture().get_image()
	check(initial_image.get_pixel(0, int(initial_image.get_height() * 0.5)) == Color.BLACK, "The actual loading framebuffer covers the cockpit")
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		initial_image.save_png(args[0])

	game.bridge.ready_to_fly.emit({"id": "startup_fixture"})
	check(game.world_builds == 0 and game.startup_load_active(), "World construction defers behind the loading screen")
	check(cancel_is_available(game), "Cancel remains available when world building begins")
	await draw_frames(4)
	check(game.world_builds == 1 and game.startup_load_active(), "Construction alone does not reveal the cockpit")
	check(cancel_is_available(game), "Cancel remains available while waiting for verified flight data")
	game.bridge.view_received.emit({"mode": "inspection", "vehicle_family": "unselected", "active": false,
		"inspection_selection_known": false, "recovery_blocked": true})
	await draw_frames(12)
	check(game.startup_load_active() and game.flight_render_viewport().disable_3d, "A stale backend snapshot cannot start the warmup")
	game.bridge.fresh = true
	game.live_vehicle_family = "phantom"
	await draw_frames(12)
	check(game.startup_load_active() and game.flight_render_viewport().disable_3d, "A selected aircraft without a ready pose keeps the cover")

	game.bridge.view_received.emit({"mode": "inspection", "vehicle_family": "unselected", "active": false,
		"inspection_selection_known": false, "recovery_blocked": true})
	await draw_frames(4)
	check(game.startup_load_active() and not game.flight_render_viewport().disable_3d, "The actual 3D scene renders unseen during warmup")
	check(cancel_is_available(game), "Cancel remains available while the renderer warms up")
	game.bridge.fresh = false
	await draw_frames(12)
	check(game.startup_load_active(), "Freshness lost mid-warmup prevents reveal")
	game.bridge.fresh = true
	await draw_frames(4)
	check(game.startup_load_active(), "Warmup frame evidence resets after a stale snapshot")
	for frame in 90:
		if not game.startup_load_active():
			break
		await draw_frames(1)
	check(not game.startup_load_active(), "A valid unselected world reveals after real draws settle")
	check(game.startup_receipt.get("steady_draw_frames") == 8, "The receipt attests the stable draw gate")
	check(game.bridge.requires_recovery and game.recovery_reads == 1, "The retained-flight recovery view survives the handoff")
	if args.size() > 1:
		await draw_frames(1)
		root.get_texture().get_image().save_png(args[1])
	var receipt: Dictionary = game.startup_receipt.duplicate(true)
	game.queue_free()
	await draw_frames(1)

	var failure := FixtureGame.new()
	root.add_child(failure)
	await draw_frames(3)
	failure.bridge.fault.emit("Fixture simulator failed")
	await draw_frames(10)
	check(failure.startup_load_active() and failure.startup_screen._phase.text == "Fixture simulator failed",
		"A startup failure stays on the cover and displays the actual error")
	check(failure.startup_screen._close.visible and failure.startup_screen._close.text == "Close VTX" and not failure.startup_screen._progress.visible,
		"The failure screen replaces loading activity with a close action")
	check(failure.startup_receipt.is_empty(), "A failed startup never records a reveal")
	failure.queue_free()
	await draw_frames(1)

	var cancelled := FixtureGame.new()
	root.add_child(cancelled)
	await draw_frames(3)
	var session := OS.get_temp_dir().path_join("VTX-loading-cancel-%s" % OS.get_process_id())
	check(DirAccess.make_dir_absolute(session) == OK, "An isolated bridge session is available for shutdown")
	cancelled.bridge.session_path = session
	var position := cancelled.startup_screen._close.get_global_rect().get_center()
	var stop_marker := session.path_join("stop-server.flag")
	var pressed_msec := Time.get_ticks_msec()
	for pressed: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.position = position
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		root.push_input(click, true)
	var dispatch_msec := Time.get_ticks_msec() - pressed_msec
	check(cancelled.closing and cancelled.bridge._closing, "Clicking Cancel enters Main and bridge shutdown")
	check(FileAccess.file_exists(stop_marker), "The normal bridge shutdown wrote the simulator stop marker")
	check(cancelled.startup_receipt.is_empty() and cancelled.world_builds == 0, "Cancellation did not reveal or build the flight scene")
	check(dispatch_msec < 15000, "The responsive loading fixture handled the click within fifteen seconds")
	print(JSON.stringify({"checks": checks, "failures": failures, "startup_graphics": receipt, "cancel_dispatch_msec": dispatch_msec}))
	cancelled.bridge.session_path = ""
	DirAccess.remove_absolute(stop_marker)
	DirAccess.remove_absolute(session)
	if not failures.is_empty():
		quit(1)
	# A successful run exits via Main.request_close on the next frame.
