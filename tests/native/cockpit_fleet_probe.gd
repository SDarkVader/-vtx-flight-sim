## Offline only. Pass a private directory of six captured family JSON snapshots.
## Ricochet uses the selected hull from the harbour response. No live connection.
extends SceneTree
const Workspace = preload("res://ui/road_cockpit_workspace.gd")
const Radio = preload("res://radio/cockpit_radio.gd")

func _initialize():
	run.call_deferred()

func run():
	var dir = OS.get_cmdline_user_args()[0]
	var ws = Workspace.new()
	root.add_child(ws)
	ws.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var radio = Radio.new()
	radio.use_compact_console = true
	ws.mount_cockpit_panel(&"radio",radio)
	radio.hide()
	var bar = radio.make_transport()
	ws.viewport_tools.add_child(bar)
	var failures = 0
	for family in ["nevaldi-nv001","habilis","r6","phantom-a10d","harpie","ricochet"]:
		var path = dir+"/"+family+".json"
		if not FileAccess.file_exists(path):
			failures += 1
			continue
		var v = JSON.parse_string(FileAccess.get_file_as_string(path))
		if family == "ricochet":
			v = {"boat":v, "observation":{}, "active":true, "run_id":v.run_id}
		v.vehicle_family = family
		for cockpit in [true,false]:
			ws.show_flight_instrument(true,cockpit)
			ws.update_view(v,true)
			radio.show()
			await process_frame
			await RenderingServer.frame_post_draw
			var instrument = ws._instrument
			var readings = []
			for key in instrument.values:
				readings.append(instrument.values[key].text)
			var screen = root.get_visible_rect()
			var visible = screen.encloses(radio.get_global_rect()) and screen.encloses(bar.get_global_rect()) and radio.is_visible_in_tree() and bar.is_visible_in_tree() and instrument.is_visible_in_tree()
			print(family," ",cockpit," ",visible," ",readings," ",radio.get_global_rect()," ",bar.get_global_rect())
			if not visible or (readings[0]=="—" and family != "r6") or readings[4]=="—":
				failures += 1
			if family == "habilis" and (ws._flight_strip._titles[0].text != "DEPTH" or readings[10].contains("—")):
				failures += 1
			if family == "nevaldi-nv001" and not readings[9].begins_with("STAND"):
				failures += 1
			if family == "r6" and (readings[0] != "—" or readings[2] == "—"):
				failures += 1
			if family == "ricochet" and (readings[10].contains("—") or readings[8].contains("—")):
				failures += 1
			if cockpit:
				root.get_texture().get_image().save_png(dir+"/"+family+".png")
			radio.hide()
			ws.update_view(v,false)
			if instrument.values["Airspeed"].text != "—" or instrument.values["RPM"].text.contains("CONTACT"):
				failures += 1
	print("failures ",failures)
	quit(int(failures>0))
