extends Node
## Select the startup path inside the exported game. Windows release exports disable
## command-line scene overrides.

const GPUTrial = preload("res://graphics/gpu_trial.gd")


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg == "--vtx-visual-route":
			add_child(preload("res://benchmark/visual_route.gd").new())
			return
		if arg.begins_with(GPUTrial.FLAG):
			add_child(GPUTrial.new())
			return
	var flight := preload("res://main.gd").new()
	flight.name = "FlightRuntime"
	add_child(flight)
