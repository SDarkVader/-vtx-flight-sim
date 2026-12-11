extends SceneTree

const Profile = preload("res://tools/studio_profile.gd")
const PFD := "shared/#stage/layout/viewport/#hud"
const SLIDER := "vehicle/phantom/pilot/#controls/section:flight_%26_power/control:collective/slider:collective"

var _failures := 0


func _initialize() -> void:
	_verify.call_deferred()


func _check(passed: bool, message: String) -> void:
	if not passed:
		_failures += 1
		printerr(message)


func _check_factory_profile(path: String) -> void:
	var profile := Profile.new()
	_check(profile.load_profiles(path) == OK and profile.begin_arrange(), "Arrange from the factory layout.")
	profile.set_layer_offset(PFD, Vector2(67, -40))
	_check(profile.set_arrangement() == ERR_ALREADY_EXISTS and profile.is_arranging(),
		"A first Set without a new name must preserve Road default and keep the draft.")
	if profile.is_arranging():
		_check(profile.set_arrangement(Profile.DEFAULT_NAME) == ERR_ALREADY_EXISTS,
			"Typing the reserved Road default name cannot replace it.")
		_check(profile.set_arrangement("New Road layout") == OK, "Save the draft under a new name.")
	var reopened := Profile.new()
	_check(reopened.load_profiles(path) == OK and reopened.get_active_name() == "New Road layout"
		and reopened.get_document().layers.get(PFD, {}).get("x") == 67,
		"The newly named layout remains active after reload.")
	_check(reopened.select_profile(Profile.DEFAULT_NAME) == OK and reopened.get_document() == Profile.DEFAULT_DOCUMENT,
		"The authored default is still available after saving and reloading.")
	DirAccess.remove_absolute(path)


func _check_legacy_default(path: String) -> void:
	var legacy := Profile.DEFAULT_DOCUMENT.duplicate(true)
	legacy.theme.accent = "#32e3dc"
	legacy.layers[PFD] = {"x": 180.0, "opacity": 54.0, "flow": "grid"}
	legacy.layers[SLIDER] = {"slider": "vertical", "readback": "hide"}
	var existing := Profile.DEFAULT_DOCUMENT.duplicate(true)
	existing.name = "Road default (previous edit)"
	existing.layers[PFD] = {"x": 80.0}
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"profiles": {Profile.DEFAULT_NAME: legacy, existing.name: existing},
		"active": Profile.DEFAULT_NAME}))
	file.close()

	var profile := Profile.new()
	_check(profile.load_profiles(path) == OK and profile.get_active_name() != Profile.DEFAULT_NAME
		and profile.get_active_name() != existing.name,
		"Loading a legacy custom Road default keeps its selection under a distinct name.")
	var recovered := legacy.duplicate(true)
	recovered.name = profile.get_active_name()
	_check(profile.get_document() == recovered and profile.list_profiles().size() == 3,
		"Migration retains every legacy layout field alongside the authored and prior named layouts.")
	var migrated_bytes := FileAccess.get_file_as_bytes(path)
	var reopened := Profile.new()
	_check(reopened.load_profiles(path) == OK and reopened.get_document() == recovered
		and FileAccess.get_file_as_bytes(path) == migrated_bytes,
		"Reloading a migrated library keeps the same active layout and changes no bytes.")
	_check(reopened.select_profile(existing.name) == OK and reopened.get_document() == existing,
		"The collision with an existing recovery name must preserve that profile.")
	_check(reopened.select_profile(Profile.DEFAULT_NAME) == OK and reopened.get_document() == Profile.DEFAULT_DOCUMENT,
		"Return to the actual authored default after migrating an old customization.")
	DirAccess.remove_absolute(path)


func _verify() -> void:
	var arguments := OS.get_cmdline_user_args()
	var document: Dictionary
	if arguments.is_empty():
		document = Profile.DEFAULT_DOCUMENT.duplicate(true)
		document.name = "  Runway profile · Source v2  "
		document.theme.font = "Consolas"
		document.layers[PFD] = {"x": 75.25, "y": -32, "w": 220, "opacity": 92.25, "order": 1,
			"hidden": false, "flow": "grid", "cols": 2}
		document.layers[SLIDER] = {"slider": "vertical", "sliderHeight": 65, "readback": "hide"}
		document = Profile.decode_document(Profile.encode_document(document))
	else:
		document = Profile.decode_document(FileAccess.get_file_as_bytes(arguments[0]))
	_check(not document.is_empty(), "The published Studio v2 document decodes.")
	if document.is_empty():
		quit(1)
		return
	var name: String = document.name
	var invalid := document.duplicate(true)
	for case: Array in [["x", INF], ["y", -3001], ["w", -1], ["h", 2161],
			["opacity", {}], ["opacity", 101], ["order", "ascending"], ["order", 101], ["hidden", "false"]]:
		invalid.layers[PFD] = {case[0]: case[1]}
		_check(not Profile.validate_document(invalid), "Reject malformed Studio field " + case[0])
	var oversized := PackedByteArray()
	oversized.resize(Profile.MAX_IMPORT_BYTES + 1)
	_check(Profile.decode_document(oversized).is_empty(), "Enforce the source's 2 MB import limit.")

	var path := "user://studio-profile-probe-%d.json" % Time.get_ticks_usec()
	var profile := Profile.new()
	_check(profile.load_profiles(path) == OK, "Start with a new local layout library.")
	var default_export := Profile.encode_document(profile.get_document())
	_check(profile.apply_document(Profile.decode_document(default_export)) == OK
		and profile.get_active_name() == Profile.DEFAULT_NAME, "The built-in layout can round-trip under its existing name.")
	_check(profile.apply_document(document) == OK and profile.get_active_name() == name,
		"Import preserves the supplied name and selects the saved profile.")
	var initial_bytes := FileAccess.get_file_as_bytes(path)
	invalid = document.duplicate(true)
	invalid.layers[PFD].x = 120
	_check(profile.apply_document(invalid) == ERR_ALREADY_EXISTS and FileAccess.get_file_as_bytes(path) == initial_bytes,
		"Importing a different design under the same name leaves the original file intact.")
	_check(profile.begin_arrange(), "Start an arrangement from the active layout.")
	profile.set_layer_offset(PFD, Vector2(-190, 80))
	var preview := profile.get_layout([PFD])
	_check(preview.layers.size() == 1 and preview.layers[PFD].x == -190 and preview.canvas == document.canvas,
		"The cockpit sees only the requested layer with its working coordinates.")
	preview.layers[PFD].x = 20
	_check(profile.get_layout([PFD]).layers[PFD].x == -190, "Layout reads cannot mutate the arrangement.")
	profile.cancel_arrangement()
	_check(profile.get_document() == document and FileAccess.get_file_as_bytes(path) == initial_bytes,
		"Cancel restores the exact document without writing the draft.")
	_check(profile.begin_arrange(), "Start a second arrangement.")
	profile.set_layer_offset(PFD, Vector2(-175.125, 91.75))
	_check(profile.set_arrangement(Profile.DEFAULT_NAME) == ERR_ALREADY_EXISTS and profile.is_arranging(),
		"A conflicting Save As retains the draft for another name.")
	_check(profile.set_arrangement("Runway profile from Road") == OK, "Save as a separate named profile.")
	var expected := document.duplicate(true)
	expected.name = "Runway profile from Road"
	expected.layers[PFD].x = -175.125
	expected.layers[PFD].y = 91.75
	var exported := Profile.encode_document(profile.get_document())
	_check(Profile.decode_document(exported) == expected, "Export retains theme, browser-only layers, and native edits.")
	if arguments.size() >= 2:
		var output := FileAccess.open(arguments[1], FileAccess.WRITE)
		_check(output != null, "Open the scratch export file for the published validator.")
		if output != null:
			output.store_buffer(exported)
			output.close()

	var reopened := Profile.new()
	_check(reopened.load_profiles(path) == OK and reopened.get_document() == expected,
		"Restart restores the active name and exact design.")
	_check(reopened.select_profile(name) == OK and reopened.get_document() == document,
		"The untouched source design remains selectable after restart.")
	var corrupt := FileAccess.open(path, FileAccess.WRITE)
	if corrupt != null:
		corrupt.store_string("broken layout library")
		corrupt.close()
		var blocked := Profile.new()
		_check(blocked.load_profiles(path) == ERR_FILE_CORRUPT and blocked.apply_document(document) == ERR_FILE_CORRUPT
			and FileAccess.get_file_as_string(path) == "broken layout library",
			"A damaged library is reported and preserved.")
	_check(DirAccess.remove_absolute(path) == OK, "Remove the test-only library.")
	_check_factory_profile(path)
	_check_legacy_default(path)
	if _failures == 0:
		print("Console Studio v2 profile exchange, named saves, and arrangement checks passed")
	quit(0 if _failures == 0 else 1)
