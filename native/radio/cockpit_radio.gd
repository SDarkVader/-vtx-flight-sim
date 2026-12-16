extends PanelContainer
## Cockpit radio. Plays the player's own music from a folder on this PC; no audio ships with the game.
## It reads no flight data and sends no commands.

const StudioAudio = preload("res://radio/studio_audio.gd")
const InstrumentStyle = preload("res://ui/road_instrument_style.gd")
const FORWARD_CAMERA := 1
const OUTSIDE_LEVEL := 0.5
const DEGREES_PER_SONG := 30.0
const BUS := &"CockpitRadio"
const EXTENSIONS := ["mp3", "mpeg", "ogg", "wav"]
const INK := Color("#e8f0ee")
const SUBDUED := Color("#a5bab8")
const ACCENT := Color("#94ebd1")
const AMBER := Color("#ffc173")

var settings_path := "user://cockpit_radio.cfg"
var folder := ""
var tracks: PackedStringArray = []
var producer_tracks: PackedStringArray = []
var index := -1
var powered := false
var _transport_power: Button
var _transport_mute: Button
var _transport_level: HSlider
var volume := 1.0
var muted := false
var in_cockpit := false
var use_compact_console := false

var player := AudioStreamPlayer.new()
var station: Label
var station_index: Label
var status: Label
var power_button: Button
var mute_button: Button
var volume_control: HSlider
var body: VBoxContainer
var knob: Knob
var dialog: FileDialog
var _track_failed := false
var _settings_error := OK
var _revision := ""


class Knob extends Control:
	signal turned(steps: int)
	var position_index := 0
	var _last := 0.0
	var _dragged := 0.0
	var _dragging := false

	func _init() -> void:
		custom_minimum_size = Vector2(56, 56)
		focus_mode = Control.FOCUS_NONE
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		tooltip_text = "Drag round or scroll to change song"

	func _draw() -> void:
		var centre := size / 2.0
		var radius := minf(size.x, size.y) / 2.0 - 2.0
		for tick in range(12):
			var direction := Vector2.from_angle(tick * TAU / 12.0)
			draw_line(centre + direction * (radius - 3.0), centre + direction * radius, SUBDUED, 1.0, true)
		draw_circle(centre, radius - 5.0, Color("#252626"), true, -1.0, true)
		draw_arc(centre, radius - 5.0, 0.0, TAU, 48, Color("#7d7161"), 1.0, true)
		draw_circle(centre, radius - 9.0, Color("#141515"), true, -1.0, true)
		var angle := deg_to_rad(position_index * DEGREES_PER_SONG - 90.0)
		draw_line(centre + Vector2.from_angle(angle) * radius * 0.32,
			centre + Vector2.from_angle(angle) * radius * 0.63, AMBER, 2.5, true)

	## Feed a drag angle in degrees; one song for each 30 degrees turned.
	func drag_to(angle: float) -> void:
		_dragged += wrapf(angle - _last, -180.0, 180.0)
		_last = angle
		var steps := int(_dragged / DEGREES_PER_SONG)
		if steps != 0:
			_dragged -= steps * DEGREES_PER_SONG
			turned.emit(steps)

	func start_drag(angle: float) -> void:
		_dragging = true
		_last = angle
		_dragged = 0.0

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			if event.button_index == MOUSE_BUTTON_LEFT:
				_dragging = false
				if event.pressed:
					start_drag(rad_to_deg((event.position - size / 2.0).angle()))
			elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
				turned.emit(1)
			elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				turned.emit(-1)
			accept_event()
		elif event is InputEventMouseMotion and _dragging:
			drag_to(rad_to_deg((event.position - size / 2.0).angle()))
			accept_event()


static func title_of(path: String) -> String:
	return path.get_file().get_basename().replace("_", " ")


static func step_track(from: int, delta: int, count: int) -> int:
	return posmod(from + delta, count) if count > 0 else -1


static func scan(directory: String) -> PackedStringArray:
	var found := PackedStringArray()
	var access := DirAccess.open(directory)
	if access == null:
		return found
	for file in access.get_files():
		if file.get_extension().to_lower() in EXTENSIONS:
			found.append(directory.path_join(file))
	found.sort()
	return found


static func load_stream(path: String) -> AudioStream:
	var kind := path.get_extension().to_lower()
	if kind == "ogg":
		return AudioStreamOggVorbis.load_from_file(path)
	if kind == "wav":
		return AudioStreamWAV.load_from_file(path)
	var data := FileAccess.get_file_as_bytes(path)
	if data.is_empty():
		return null
	var stream := AudioStreamMP3.new()
	stream.data = data
	return stream if stream.get_length() > 0.0 else null


func _ready() -> void:
	_make_bus()
	add_child(player)
	player.bus = BUS
	player.finished.connect(func() -> void:
		if powered:
			change(1))
	_make_panel()
	var saved := ConfigFile.new()
	var chosen := ""
	var last := ""
	var source := StudioAudio.settings_source(settings_path)
	if FileAccess.file_exists(source):
		_revision = FileAccess.get_sha256(source)
		_settings_error = saved.load(source)
		if _settings_error == OK:
			var imports: Variant = saved.get_value("radio", "producer_tracks", PackedStringArray())
			var level: Variant = saved.get_value("radio", "volume", 1.0)
			if not saved.has_section("radio") or not imports is PackedStringArray \
					or not saved.get_value("radio", "folder", "") is String \
					or not saved.get_value("radio", "track", "") is String \
					or not saved.get_value("radio", "muted", false) is bool \
					or not (level is int or level is float) or not is_finite(level):
				_settings_error = ERR_FILE_CORRUPT
			else:
				chosen = saved.get_value("radio", "folder", "")
				last = saved.get_value("radio", "track", "")
				producer_tracks = imports
				volume = clampf(level, 0.0, 3.0)
				muted = saved.get_value("radio", "muted", false)
	volume_control.set_value_no_signal(volume)
	use_folder(chosen, last)
	_apply_level()


## Cabin speaker: band-limited so it sits with the engines.
func _make_bus() -> void:
	if AudioServer.get_bus_index(BUS) >= 0:
		return
	AudioServer.add_bus()
	var bus := AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus, BUS)
	var low := AudioEffectHighPassFilter.new()
	low.cutoff_hz = 140.0
	var high := AudioEffectLowPassFilter.new()
	high.cutoff_hz = 7000.0
	AudioServer.add_bus_effect(bus, low)
	AudioServer.add_bus_effect(bus, high)
	AudioServer.add_bus_effect(bus, AudioEffectHardLimiter.new())


func _label(text: String, font_size: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	return label


func _button(text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.custom_minimum_size.y = 23 if use_compact_console else 29
	button.add_theme_font_size_override("font_size", 12 if use_compact_console else 14)
	InstrumentStyle.style_key(button)
	button.pressed.connect(action)
	return button


func _make_panel() -> void:
	theme = InstrumentStyle.cockpit_theme()
	custom_minimum_size = Vector2(228 if use_compact_console else 338, 0)
	add_theme_stylebox_override("panel", InstrumentStyle.rule(Color("#121515"), AMBER))
	body = VBoxContainer.new()
	body.add_theme_constant_override("separation", 4 if use_compact_console else 6)
	add_child(body)
	var heading := HBoxContainer.new()
	body.add_child(heading)
	var title := _label("VTX RADIO", 13 if use_compact_console else 16, INK)
	title.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(title)
	status = _label("", 13, SUBDUED)
	heading.add_child(status)

	var display := PanelContainer.new()
	display.add_theme_stylebox_override("panel", InstrumentStyle.rule(Color("#090d0d"), Color("#54473b")))
	body.add_child(display)
	var tuning_display := HBoxContainer.new()
	tuning_display.add_theme_constant_override("separation", 10)
	display.add_child(tuning_display)
	station = _label("", 13 if use_compact_console else 17, AMBER)
	station.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	station.name = "Station"
	station.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	station.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tuning_display.add_child(station)
	station_index = _label("", 13, SUBDUED)
	tuning_display.add_child(station_index)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 4 if use_compact_console else 7)
	body.add_child(row)
	power_button = _button("Power", func() -> void: set_power(not powered))
	power_button.toggle_mode = true
	row.add_child(power_button)
	row.add_child(_button("Prev", func() -> void: change(-1)))
	knob = Knob.new()
	if use_compact_console:
		knob.custom_minimum_size = Vector2(37, 37)
	knob.turned.connect(change)
	row.add_child(knob)
	row.add_child(_button("Next", func() -> void: change(1)))

	var level_row := HBoxContainer.new()
	level_row.add_theme_constant_override("separation", 8)
	body.add_child(level_row)
	level_row.add_child(_label("Vol", 13, SUBDUED))
	volume_control = HSlider.new()
	volume_control.name = "Volume"
	volume_control.max_value = 3.0
	volume_control.step = 0.05
	volume_control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	volume_control.focus_mode = Control.FOCUS_NONE
	volume_control.scrollable = false
	volume_control.tooltip_text = "Radio volume"
	InstrumentStyle.style_axis(volume_control)
	volume_control.value_changed.connect(_set_volume)
	level_row.add_child(volume_control)
	mute_button = _button("Mute", func() -> void: set_muted(not muted))
	mute_button.toggle_mode = true
	level_row.add_child(mute_button)
	level_row.add_child(_button("Folder…", choose_folder))


func _set_volume(value: float) -> void:
	volume = clampf(value, volume_control.min_value, volume_control.max_value)
	volume_control.set_value_no_signal(volume)
	if is_instance_valid(_transport_level):
		_transport_level.set_value_no_signal(volume)
	_apply_level()
	save()


func make_transport() -> HBoxContainer:
	# Keep mouse operations out of the flight focus chain. The full panel
	# retains its original layout, knob and keyboard shortcut scope.
	var row := HBoxContainer.new()
	row.name = "RadioTransport"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 3)
	_transport_power = _button("Play", func() -> void: set_power(not powered))
	row.add_child(_transport_power)
	for direction: int in [-1, 1]:
		var skip := _button("‹" if direction < 0 else "›", change.bind(direction))
		skip.tooltip_text = "Previous track" if direction < 0 else "Next track"
		skip.custom_minimum_size.x = 24
		row.add_child(skip)
	_transport_level = HSlider.new()
	_transport_level.name = "RadioLevel"
	_transport_level.focus_mode = Control.FOCUS_NONE
	_transport_level.scrollable = false
	_transport_level.tooltip_text = "Radio volume"
	_transport_level.custom_minimum_size.x = 72
	_transport_level.max_value = volume_control.max_value
	_transport_level.step = volume_control.step
	_transport_level.set_value_no_signal(volume)
	_transport_level.value_changed.connect(_set_volume)
	InstrumentStyle.style_axis(_transport_level)
	row.add_child(_transport_level)
	_transport_mute = _button("Mute", func() -> void: set_muted(not muted))
	_transport_mute.toggle_mode = true
	row.add_child(_transport_mute)
	var browse := _button("…", choose_folder)
	browse.tooltip_text = "Choose a music folder"
	row.add_child(browse)
	_show()
	return row


func choose_folder() -> void:
	if dialog == null:
		dialog = FileDialog.new()
		dialog.access = FileDialog.ACCESS_FILESYSTEM
		dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		dialog.use_native_dialog = true
		dialog.title = "Choose your music folder"
		dialog.dir_selected.connect(func(path: String) -> void:
			use_folder(path, "")
			save())
		add_child(dialog)
	dialog.current_dir = folder if DirAccess.dir_exists_absolute(folder) else OS.get_system_dir(OS.SYSTEM_DIR_MUSIC)
	dialog.popup_centered(Vector2i(900, 600))


func use_folder(path: String, last: String) -> void:
	powered = false
	player.stop()
	_track_failed = false
	folder = path
	tracks = scan(path) if not path.is_empty() else PackedStringArray()
	for imported: String in producer_tracks:
		if FileAccess.file_exists(imported) and not tracks.has(imported):
			tracks.append(imported)
	index = tracks.find(last)
	if index < 0 and not tracks.is_empty():
		index = 0
	player.stream = null
	_show()


func add_producer_audio(entry: Dictionary) -> String:
	if _settings_error != OK:
		return "Radio settings could not be read. The existing playlist has been preserved."
	var directory := settings_path.get_base_dir().path_join("producer-radio")
	var previous := -1
	var digest: String = str(entry.get("sha256", ""))
	for i in producer_tracks.size():
		var imported := producer_tracks[i]
		if imported.get_base_dir() != directory.path_join(digest):
			continue
		previous = i
		break
	var existing := producer_tracks[previous] if previous >= 0 else ""
	var copy := StudioAudio.store(directory, entry, true, existing)
	if copy.has("error"):
		return copy.error
	var next := producer_tracks.duplicate()
	if previous < 0:
		next.append(copy.path)
	else:
		next[previous] = copy.path
	var selected: String = tracks[index] if index >= 0 else copy.path
	if selected == existing:
		selected = copy.path
	if _save_playlist(next, selected) != OK:
		return "Could not save the radio playlist. The previous list is unchanged."
	producer_tracks = next
	if tracks.has(existing):
		tracks[tracks.find(existing)] = copy.path
	elif not tracks.has(copy.path):
		tracks.append(copy.path)
	if index < 0:
		index = 0
	_show()
	return "Added %s to the cockpit radio." % copy.title


func set_power(on: bool) -> void:
	powered = on and not tracks.is_empty()
	if not powered:
		player.stream_paused = true
	elif player.stream == null:
		_start()
	elif player.stream_paused:
		player.stream_paused = false
	_show()


func set_muted(on: bool) -> void:
	muted = on
	_apply_level()
	_show()
	save()


func change(delta: int) -> void:
	if tracks.is_empty():
		return
	index = step_track(index, delta, tracks.size())
	player.stop()
	player.stream = null
	_track_failed = false
	if powered:
		_start()
	_show()
	save()


func _start() -> void:
	var path := tracks[index]
	var stream: AudioStream
	if not producer_tracks.has(path) or FileAccess.get_sha256(path) == path.get_base_dir().get_file():
		stream = load_stream(path)
	_track_failed = stream == null
	if stream == null:
		powered = false
		return
	player.stream = stream
	player.stream_paused = false
	player.play()


func _show() -> void:
	power_button.set_pressed_no_signal(powered)
	mute_button.set_pressed_no_signal(muted)
	status.text = ("Muted" if muted else "Playing") if powered else ("Unavailable" if _track_failed else "Off")
	if _settings_error != OK:
		status.text = "Settings unavailable"
	status.add_theme_color_override("font_color", ACCENT if powered and not muted else SUBDUED)
	if tracks.is_empty():
		station.text = "Choose a music folder" if folder.is_empty() else "No supported tracks"
		station_index.text = "—"
	else:
		station.text = title_of(tracks[index])
		station_index.text = "%02d / %02d" % [index + 1, tracks.size()]
	station.tooltip_text = station.text
	if is_instance_valid(_transport_power):
		_transport_power.disabled = tracks.is_empty()
		_transport_power.text = "Pause" if powered else "Play"
		_transport_power.tooltip_text = status.text + " · " + station.text
		_transport_mute.set_pressed_no_signal(muted)
		_transport_mute.tooltip_text = "Unmute radio" if muted else "Mute radio"
	knob.position_index = maxi(index, 0)
	knob.queue_redraw()


func set_camera_mode(mode: int) -> void:
	var cockpit := mode == FORWARD_CAMERA
	if cockpit != in_cockpit:
		in_cockpit = cockpit
		_apply_level()


func _apply_level() -> void:
	var level := volume * (1.0 if in_cockpit else OUTSIDE_LEVEL)
	player.volume_linear = 0.0 if muted else level


func save() -> void:
	if _save_playlist(producer_tracks, tracks[index] if index >= 0 else "") != OK:
		status.text = "Not saved"


func _save_playlist(imports: PackedStringArray, selected: String) -> Error:
	if _settings_error != OK:
		return _settings_error
	var config := ConfigFile.new()
	config.set_value("radio", "folder", folder)
	config.set_value("radio", "producer_tracks", imports)
	config.set_value("radio", "track", selected)
	config.set_value("radio", "volume", volume)
	config.set_value("radio", "muted", muted)
	var contents := config.encode_to_text()
	var error := StudioAudio.commit(settings_path, contents, _revision)
	if error == OK:
		_revision = contents.sha256_text()
	return error


## Main dispatches only after checking the active flight bindings.
func handle_shortcut(event: InputEventKey) -> bool:
	if not event.pressed or event.echo or not is_visible_in_tree() \
			or event.get_physical_keycode_with_modifiers() != event.physical_keycode:
		return false
	match event.physical_keycode:
		KEY_COMMA:
			change(-1)
		KEY_PERIOD:
			change(1)
		KEY_SLASH:
			set_power(not powered)
		_:
			return false
	return true
