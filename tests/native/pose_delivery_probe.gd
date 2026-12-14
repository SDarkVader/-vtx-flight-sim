extends SceneTree
## An HTTP callback can run after the parent has positioned its camera.

class Vehicle extends Node3D:
	var pose_ready := true
	var articulation_ready := true

	func update_from_view(view: Dictionary, _delta: float) -> void:
		global_position.x = float(view.rendering_truth.t_s) * 85.0

	func matches_boat(_boat: Dictionary) -> bool:
		return true


class Fixture extends "res://main.gd":
	func _ready() -> void:
		set_process(false)
		world.free()
		camera.free()
		aircraft.free()
		aircraft = Vehicle.new()
		add_child(aircraft)
		world_ready = true

	func on_view(view: Dictionary) -> void:
		latest = view


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var app := Fixture.new()
	root.add_child(app)
	var failures := 0
	for family in ["r6", "harpie", "ricochet"]:
		app.live_vehicle_family = family
		var view := {"vehicle_family": family, "active": true, "run_id": family,
			"rendering_truth": {"t_s": 0.0}}
		app.on_measured_view(view)
		var worst := 0.0
		for frame in range(1, 121):
			app._present_live_vehicle(view, 1.0 / 60.0)
			if frame % 6 != 0:
				continue
			var before: float = app.aircraft.global_position.x
			view = view.duplicate(true)
			view.rendering_truth.t_s = float(frame) / 60.0
			app.on_measured_view(view)
			worst = maxf(worst, absf(app.aircraft.global_position.x - before))
		print(family, " max movement between camera and draw (m) ", worst)
		if worst > 0.0001 or app.aircraft.global_position.x < 150.0:
			failures += 1
		view.paused = true
		app.on_measured_view(view)
		if not is_equal_approx(app.aircraft.global_position.x, 170.0):
			failures += 1
	app.bridge.free()
	app.free()
	quit(int(failures != 0))
