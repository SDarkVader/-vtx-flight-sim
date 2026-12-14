extends SceneTree
## UI-only fixture. No simulator, network listener, or live aircraft.
const Studio = preload("res://tools/studio_window.gd")

class Fixture extends "res://main.gd":
	func _ready() -> void:
		world.free()
		bridge.scenario = {"multi_vehicle":true}
		add_child(bridge)
		bridge.set_process(false)
		add_child(camera)
		add_child(aircraft)
		create_hud()
		road_phantom_panel.update_view({}, {}, false)
		set_process(false)


func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	root.title = "VTX • Offline workspace verification"
	var app := Fixture.new()
	root.add_child(app)
	var radio := app.radio
	radio.settings_path = "user://workspace-qa-" + str(OS.get_process_id()) + "/radio.cfg"
	var studio := app.developer_studio
	studio._snapshot = func(): return {"run_id":"qa-flight"}
	studio.open_tool("", "controls")
	for frame in 12:
		await process_frame
	var target := OS.get_environment("VTX_STUDIO_QA_ROOT").path_join("qa")
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(target.path_join("controls.png"))
	studio.open_tool("", "graphics")
	for frame in 12:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(target.path_join("graphics.png"))
	studio.open_tool("VTX Studio")
	var panel := studio._embedded
	var order := [0,2,1,3,4]
	if "--online" in OS.get_cmdline_user_args():
		order.append(5)
	for i in order:
		if i == 4:
			panel._save("qa-open-fault", "once")
			studio._tabs[i].pressed.emit()
			for frame in 60:
				await create_timer(0.1).timeout
				if panel.failed_tabs.has("sound"):
					break
			if not panel.status.text.contains("Test open interrupted"):
				push_error("Failed tab did not report a retry")
				quit(1)
				return
		if i != 3:
			studio._tabs[i].pressed.emit()
		var name: String = panel.IDS[i]
		for frame in 1250:
			await create_timer(0.1).timeout
			if FileAccess.file_exists(panel.inbox.path_join(name+".test")):
				break
			if FileAccess.file_exists(panel.inbox.path_join("qa-failure")) or panel.status.text.contains("closed"):
				break
		print(name, " ",panel.status.text," ",panel.inbox)
		if not FileAccess.file_exists(panel.inbox.path_join(name+".test")):
			quit(1)
			return
		if i == 0:
			await create_timer(0.35).timeout
			studio._layout_name.text = "QA layout"
			studio._apply_layout()
			if studio._profile.get_active_name() != "QA layout":
				push_error("Console export did not apply")
				quit(1)
				return
			var layer: Dictionary = studio._profile.get_document().layers.get("native/graphics/quality-picker", {})
			if layer.get("x") != 18 or layer.get("fontSize") != 17 or layer.get("opacity") != 86:
				push_error("Studio geometry and appearance transfer failed " + JSON.stringify(layer))
				quit(1)
				return
			studio._select_page("graphics")
			await create_timer(0.25).timeout
			var quality := app.graphics_panel.quality_picker
			if quality.get_theme_font_size("font_size") != 17 or absf(quality.modulate.a - 0.86) > 0.01:
				push_error("Native graphics picker did not adopt design")
				quit(1)
				return
			studio.set_developer_mode(true)
		if i == 2:
			await create_timer(0.4).timeout
			studio._send_to_radio()
			var proof: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(panel.inbox.path_join("producer-result.json")))
			if radio.producer_tracks.size() != 1 or FileAccess.get_sha256(radio.producer_tracks[0]) != proof.wav.sha256:
				push_error("Producer to radio lost WAV bytes " + studio._notice.text)
				quit(1)
				return
			var stream := radio.load_stream(radio.producer_tracks[0])
			if stream == null or absf(stream.get_length() - 1.8) > 0.08:
				push_error("Native WAV duration or decode failed")
				quit(1)
				return
			print("Producer decode verified ", proof.wav.sha256, " seconds ", stream.get_length())
			studio._send_to_radio()
			if radio.producer_tracks.size() != 1 or not studio._notice.text.contains("already"):
				push_error("Producer repeat transfer created a duplicate")
				quit(1)
				return
			radio.player.volume_db = -80
			radio.index = radio.tracks.find(radio.producer_tracks[0])
			radio.set_power(true)
			await create_timer(0.25).timeout
			if not radio.player.playing or radio.player.get_playback_position() < 0.05:
				push_error("Radio did not advance through the imported WAV")
				quit(1)
				return
			radio.set_power(false)
			print("Verified radio transport advance and repeat suppression")
		if i == 3 and studio._entries.get(studio.ENGINEERING_TOOL,{}).get("kind") != "bench receipt":
			push_error("Missing bench receipt")
			quit(1)
			return
		if i == 4:
			await create_timer(0.45).timeout
			studio._send_to_radio()
			if radio.producer_tracks.size() != 2:
				push_error("Radio transfer failed: " + studio._notice.text)
				quit(1)
				return
	var persisted := preload("res://tools/studio_profile.gd").new()
	if persisted.load_profiles() != OK or persisted.get_document() != studio._profile.get_document():
		push_error("Applied interface did not round trip")
		quit(1)
		return
	print("PASS layout, storage, assembly, snapshot, solver receipt and audio decode")
	studio.close_tool()
	quit(0)
