extends SceneTree
## Future headless probe. Pass -- --scratch=<new absolute QA directory>.
## No cockpit, backend, flight data, external recordings or persistent user paths.

const Radio = preload("res://radio/cockpit_radio.gd")
const Sounds = preload("res://radio/vehicle_sounds.gd")
const Editor = preload("res://tools/vehicle_sound_editor.gd")
const Exchange = preload("res://tools/exchange_file.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(passed: bool, label: String) -> void:
	if not passed:
		failures += 1
		printerr(label)


static func _wav(sample: int) -> Dictionary:
	# One second of stereo 16-bit PCM at 8 kHz. Same title, different bytes.
	var bytes := PackedByteArray()
	bytes.resize(32044)
	bytes.encode_u32(0, 0x46464952)
	bytes.encode_u32(4, bytes.size() - 8)
	bytes.encode_u32(8, 0x45564157)
	bytes.encode_u32(12, 0x20746d66)
	bytes.encode_u32(16, 16)
	bytes.encode_u16(20, 1)
	bytes.encode_u16(22, 2)
	bytes.encode_u32(24, 8000)
	bytes.encode_u32(28, 32000)
	bytes.encode_u16(32, 4)
	bytes.encode_u16(34, 16)
	bytes.encode_u32(36, 0x61746164)
	bytes.encode_u32(40, 32000)
	bytes.encode_u16(46, sample)
	return Exchange.record("fixture.wav", "audio", bytes)


func _radio(path: String) -> Radio:
	var radio := Radio.new()
	radio.settings_path = path
	root.add_child(radio)
	return radio


func _sounds(path: String) -> Sounds:
	var sounds := Sounds.new()
	sounds.settings_path = path
	root.add_child(sounds)
	return sounds


func _run() -> void:
	var base := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--scratch="):
			base = arg.trim_prefix("--scratch=").replace("\\", "/")
	if not base.is_absolute_path() or base.contains("://") or DirAccess.dir_exists_absolute(base) \
			or DirAccess.make_dir_recursive_absolute(base) != OK:
		printerr("A new private QA directory is required.")
		quit(2)
		return
	var a := _wav(1)
	var b := _wav(2)
	var folder := base.path_join("music")
	_check(DirAccess.make_dir_absolute(folder) == OK, "Private folder")
	_check(Exchange.save_copy(folder.path_join("original.wav"), _wav(3).data) == OK, "Original track")
	var config := base.path_join("radio.cfg")
	var radio := _radio(config)
	radio.use_folder(folder, "")
	radio.set_muted(true)
	_check(radio.add_producer_audio(a).contains("Added"), "Import first render")
	_check(radio.add_producer_audio(b).contains("Added"), "Keep same-name second render")
	_check(radio.add_producer_audio(a).contains("already"), "Deduplicate identical bytes")
	var damaged := b.duplicate()
	damaged.data = a.data
	_check(radio.add_producer_audio(damaged).contains("changed"), "Reject a false digest even on duplicates")
	var opus := Exchange.record("unsupported.ogg", "audio", "OggS000000000000000000000000OpusHead".to_ascii_buffer())
	_check(radio.add_producer_audio(opus).contains("Opus"), "Reject unsupported Ogg")
	radio.change(2)
	var again := _radio(config)
	_check(again.folder == folder and again.muted and again.index == 2 and again.tracks.size() == 3 \
		and FileAccess.get_sha256(again.tracks[2]) == b.sha256, "Relaunch keeps folder, selection and both renders")
	if again.producer_tracks.size() != 2:
		quit(1)
		return
	var first := again.producer_tracks[0]
	_check(DirAccess.rename_absolute(first, first + ".offline") == OK, "Simulate unavailable file")
	var offline := _radio(config)
	offline.set_muted(false)
	_check(again.add_producer_audio(_wav(5)).contains("Could not save"), "An older session cannot discard newer settings")
	_check(_radio(config).producer_tracks.size() == 2, "Muting does not discard a missing import")
	_check(offline.add_producer_audio(a).contains("Added") and offline.tracks.size() == 3, "Restore missing render")
	offline.settings_path = folder
	_check(offline.add_producer_audio(_wav(4)).contains("Could not save") and offline.tracks.size() == 3,
		"Failed metadata commit keeps previous playlist")
	var path := base.path_join("vehicle-sounds.json")
	var sounds := _sounds(path)
	var editor := Editor.new()
	editor.setup(sounds)
	root.add_child(editor)
	editor.review(a)
	_check(editor._rows.idle.Apply.disabled, "Editor requires explicit vehicle choice")
	for i in editor._target.item_count:
		if editor._target.get_item_metadata(i) == "phantom":
			editor._target.select(i)
			editor._target.item_selected.emit(i)
	editor._rows.idle.level.value = 37
	editor._rows.idle.Apply.pressed.emit()
	_check(sounds.assignment("phantom", "idle").get("sha256") == a.sha256, "Studio applies the exact render")
	_check(sounds.apply("phantom", "moving", b, 16).is_empty(), "Independent moving loop")
	_check(sounds.apply("r6", "idle", b, 25).is_empty(), "Independent R6 loop")
	_check(not sounds.apply("ricochet", "idle", b, 25).is_empty(), "Generic Ricochet disallowed")
	var profile := "rc01-planing-3pt-v1"
	_check(sounds.apply(profile, "idle", a, 40).is_empty(), "Planing loop")
	var live := _sounds(path)
	var view := {"vehicle_family":"phantom", "active":true, "paused":false, "mode":"live", "run_id":"qa",
		"observation":{"velocity_world_m_s":[0,0,0]}}
	live.present(view, "phantom")
	_check(live.player.playing and is_equal_approx(live.player.volume_linear, 0.37), "Reloaded idle volume")
	view.observation.velocity_world_m_s = [3,0,0]
	live.present(view, "phantom")
	_check(live.player.playing and is_equal_approx(live.player.volume_linear, 0.16), "Measured motion")
	view.paused = true
	live.present(view, "phantom")
	_check(not live.player.playing, "Paused")
	view.paused = false
	live.present(view, "r6")
	_check(not live.player.playing, "Unconfirmed switch")
	view.vehicle_family = "r6"
	view.observation = {"gnss_velocity_mps":[0,0,0]}
	live.present(view, "r6")
	_check(live.player.playing and is_equal_approx(live.player.volume_linear, 0.25), "R6 without Phantom")
	view.vehicle_family = "ricochet"
	view.boat = {"profile_id":profile, "speed_mps":0.0}
	live.present(view, "ricochet")
	_check(live.player.playing, "Planing profile")
	view.boat.profile_id = "rc01-hydrofoil-ski-v1"
	live.present(view, "ricochet")
	_check(not live.player.playing, "Never bleed into hydrofoil")
	for family: String in ["harpie", "habilis", "nevaldi-nv001"]:
		_check(live.apply(family, "moving", a, 11).is_empty(), "Assign " + family)
		view.vehicle_family = family
		view.observation = {"gnss_velocity_mps":[0,0,2]} if family == "harpie" else {"velocity_world_m_s":[0,0,2]}
		live.present(view, family)
		_check(live.player.playing, "Measured motion for " + family)
		view.observation = {}
		live.present(view, family)
		_check(not live.player.playing, "Missing measurement stops " + family)
	_check(live.apply("r6", "idle", a, 18).is_empty() and live.set_level("r6", "idle", 70).is_empty(), "Replace and adjust")
	_check(live.remove("phantom", "idle").is_empty(), "Remove only this assignment")
	var saved := _sounds(path)
	_check(saved.assignment("phantom", "idle").is_empty() and saved.assignment("r6", "idle").get("volume") == 70 \
		and saved.assignment("r6", "idle").get("sha256") == a.sha256 and saved.assignment(profile, "idle").get("sha256") == a.sha256,
		"Relaunch preserves edited and shared sounds")
	# Let the mixer process queued changes and release stopped voices before teardown.
	await create_timer(0.15).timeout
	for voice: AudioStreamPlayer in root.find_children("*", "AudioStreamPlayer", true, false):
		voice.stop()
		voice.stream = null
	await create_timer(0.15).timeout
	for child in root.get_children():
		child.queue_free()
	await process_frame
	await create_timer(0.2).timeout
	print("Studio audio failures ", failures)
	quit(1 if failures else 0)
