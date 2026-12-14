extends SceneTree
const Studio = preload("res://tools/studio_window.gd")
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	root.title="Vaderland • Release tool verification"
	var studio := Studio.new()
	studio.setup(func(): return {},func(_item): pass,StyleBoxFlat.new())
	root.add_child(studio)
	studio.mount_in_overlay()
	studio.open_tool("Console Studio")
	var p := studio._embedded
	for i in 5:
		studio._tabs[i].pressed.emit()
		var key: String = p.IDS[i]
		for frame in 100:
			await create_timer(0.1).timeout
			if p.loaded_tabs.has(key):
				break
		print(key," loaded ",p.loaded_tabs.has(key)," ",p.status.text)
		if not p.loaded_tabs.has(key):
			quit(1)
			return
	root.size=Vector2i(1280,800)
	await create_timer(0.5).timeout
	print("resized ",p.previous)
	studio.close_tool()
	await create_timer(0.3).timeout
	print("hidden ",p.previous)
	var pid:=p.host_pid
	studio.queue_free()
	await create_timer(1.0).timeout
	print("host stopped ",not OS.is_process_running(pid))
	quit(int(OS.is_process_running(pid)))
