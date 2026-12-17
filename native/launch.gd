extends Node
## Select the startup path inside the exported game. Windows release exports disable
## command-line scene overrides.

const GPUTrial = preload("res://graphics/gpu_trial.gd")


func _ready() -> void:
	if ProjectSettings.get_setting("vtx/modular", false):
		var base := OS.get_executable_path().get_base_dir()
		for file in ["audio.pck", "environment.pck", "vehicles.pck"]:
			if not ProjectSettings.load_resource_pack(base.path_join(file), false):
				push_error("Missing R10 component " + file)
				get_tree().quit(2)
				return
		if "--verify-packs" in OS.get_cmdline_user_args():
			var main: Script = load("res://main.gd")
			if main == null or not main.can_instantiate() or not FileAccess.file_exists("res://world/freight01/surfaces.bin"):
				get_tree().quit(2)
			else:
				print("R10 components mounted and main script loaded")
				get_tree().quit()
			return
	for arg: String in OS.get_cmdline_user_args():
		if arg == "--vtx-visual-route":
			add_child(load("res://benchmark/visual_route.gd").new())
			return
		if arg.begins_with(GPUTrial.FLAG):
			add_child(GPUTrial.new())
			return
	var flight: Node = load("res://main.gd").new()
	flight.name = "FlightRuntime"
	add_child(flight)
