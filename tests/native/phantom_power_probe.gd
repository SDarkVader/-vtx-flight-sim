extends SceneTree
const Strip = preload("res://ui/phantom_power_strip.gd")
var checks := 0
var failed := false


func _initialize() -> void:
	exercise.call_deferred()


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failed = true
		push_error(message)


func exercise() -> void:
	var strip := Strip.new()
	root.add_child(strip)
	strip.size = Vector2(425, 60)
	await process_frame
	strip.present({})
	check(not strip.visible, "No Phantom power estimate without current data")
	var obs := {"buffer_soc": 0.563, "buffer_temperature_c": 46.2, "buffer_limit_c": 60.,
		"takeoff_rating_remaining_s": 95, "buffer_reserve_s": 254, "warning_lamps": []}
	strip.present(obs)
	await process_frame
	check(strip.visible and not strip._alert.visible, "Unrestricted reading")
	check(strip._readout.text.contains("56%") and strip._readout.text.contains("46.2 / 60°C"), "Charge and heat")
	check(strip._readout.text.contains("1:35") and strip._readout.text.contains("4:14"), "Two independent estimates")
	obs.takeoff_rating_remaining_s = 0
	obs.buffer_reserve_s = null
	obs.warning_lamps = ["GENERATOR_CONTINUOUS"]
	strip.present(obs)
	check(strip._readout.text.contains("continuous") and strip._readout.text.contains("—"), "No time estimate during charge")
	obs.buffer_reserve_s = 25
	obs.warning_lamps = ["COOLANT_HOT"]
	obs.loop_temperature_c = 91.2
	obs.loop_limit_c = 95.
	strip.present(obs)
	check(strip._alert.text.contains("91.2 / 95°C"), "Coolant temperature and limit")
	obs.warning_lamps = ["BUFFER_LOW"]
	strip.present(obs)
	check(strip._alert.visible and strip._alert.text.contains("landing"), "Usable reserve warning")
	obs.warning_lamps = ["BUFFER_LOW", "BUFFER_HOT"]
	strip.present(obs)
	check(strip._alert.text.contains("heat"), "Heat warning priority")
	obs.warning_lamps.append("POWER_LIMITED")
	obs.power_limit_reason = "BUFFER_THERMAL"
	obs.power_unmet_kw = 345.
	strip.present(obs)
	await process_frame
	await process_frame
	check(strip._alert.text.contains("temperature") and strip._alert.text.contains("345 kW"), "Thermal diagnosis and deficit")
	check(strip._bar.position.x > 0 and strip._bar.position.y >= 0 and strip._bar.size.x * strip._bar.scale.x < strip.size.x, "Fits compact viewport")
	strip.present({})
	check(not strip.visible, "Clear stale or non-Phantom telemetry")
	print("Phantom power ", checks, " checks")
	quit(1 if failed else 0)
