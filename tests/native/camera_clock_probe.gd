extends SceneTree

class Fixture extends "res://main.gd":
	func _ready() -> void:
		set_process(false)
		world.free()
		bridge.free()
		aircraft.free()
		camera.free()

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var app := Fixture.new()
	root.add_child(app)
	var baseline := Vector3.ZERO
	for hz in [30,60,120]:
		app.orbit_azimuth = PI - 0.01
		app.orbit_elevation = deg_to_rad(89.8)
		app.orbit_distance = 60.0
		app.cockpit_look = Vector2.ZERO
		app.reset_camera_motion()
		app.orbit_dragging = true
		var event := InputEventMouseMotion.new()
		event.screen_relative = Vector2(-20.0,0.0)
		app._input(event)
		app.orbit_dragging = false
		app.orbit_distance *= 0.82
		app.cockpit_look = Vector2(0.7,0.3)
		for frame in range(hz / 5):
			var before := app.shown_orbit.z
			app.smooth_camera_motion(1.0 / hz)
			if app.shown_orbit.z >= before or app.shown_orbit.z < 49.2:
				quit(1)
				return
		var sample := Vector3(app.shown_orbit.x,app.shown_orbit.z,app.shown_look.x)
		if absf(app.shown_orbit.y - deg_to_rad(89.8)) > 0.0001 or sample.x <= PI or (hz > 30 and sample.distance_to(baseline)>0.0001):
			push_error("camera response changed")
			quit(1)
			return
		print(hz," Hz ",sample)
		baseline = sample
	var ui := preload("res://ui/road_cockpit_workspace.gd").new()
	root.add_child(ui)
	for active in [false,true,false]:
		ui.update_view({"active":active,"vehicle_family":"phantom","observation":{"baro_m":32.0}},true)
		if ui._instrument.values.Altitude.text.contains("32") != active:
			push_error("mission telemetry leaked")
			quit(1)
			return
		app.advance_world_clock(0.1)
	if absf(app.world_seconds - 0.3) > 0.0001:
		quit(1)
		return
	print("PASS orbit, cockpit, world clock and mission telemetry")
	quit(0)
