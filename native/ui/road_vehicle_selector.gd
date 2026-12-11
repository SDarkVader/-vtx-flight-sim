extends VBoxContainer
## The main vehicles and Ricochet choices from Road's model selector.

signal vehicle_requested(family: String, berth: String, profile: String)

const VEHICLES := {
	"phantom": "Phantom A10-D",
	"r6": "Argon R6",
	"ricochet": "Ricochet RC-01",
	"harpie": "Harpie",
}
const BERTHS := {"ricochet-airport": "Airport Landing", "ricochet-marina": "Lantern Marina"}
const PROFILES := {"rc01-planing-3pt-v1": "RC01-P1-R1 · Planing skis", "rc01-hydrofoil-ski-v1": "RC01-H1-R1 · Hydrofoil skis"}

var _current := OptionButton.new()
var _dialog := ConfirmationDialog.new()
var _berth := OptionButton.new()
var _profile := OptionButton.new()
var _message := Label.new()
var _family := "phantom"
var _boat_id := ""
var _active := false
var _enabled := false


func _ready() -> void:
	name = "RoadVehicleSelector"
	_labeled(self, "Vehicle", _current, VEHICLES, "Choose a vehicle")
	_current.name = "MainVehicle"
	_current.fit_to_longest_item = false
	# Selecting the already-loaded Ricochet opens its profile choices again.
	_current.allow_reselect = true
	_current.item_selected.connect(_choose_main)
	_current.disabled = true
	_dialog.title = "Ricochet RC-01"
	_dialog.ok_button_text = "Load Ricochet"
	_dialog.get_cancel_button().text = "Close"
	_dialog.dialog_hide_on_ok = false
	add_child(_dialog)
	var content := VBoxContainer.new()
	content.custom_minimum_size.x = 310.0
	_dialog.add_child(content)
	_labeled(content, "Berth", _berth, BERTHS)
	_berth.name = "RicochetBerth"
	_labeled(content, "Nine-surface profile", _profile, PROFILES, "Choose a profile")
	_profile.name = "RicochetProfile"
	_profile.item_selected.connect(func(_index: int) -> void: _update_dialog())
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_message)
	_dialog.confirmed.connect(_load_ricochet)


func _open_ricochet() -> void:
	_select(_berth, "ricochet-airport" if _boat_id.is_empty() else _boat_id)
	_profile.select(0)
	_message.text = "Changing aircraft saves the current flight in Flight records." if _active else ""
	_update_dialog()
	_dialog.popup_centered()


func update_view(family: String, boat_id: String, active: bool, enabled: bool) -> void:
	_family = family
	_boat_id = boat_id
	_active = active
	_enabled = enabled
	_select(_current, family)
	_current.disabled = not enabled
	if _dialog.visible:
		_update_dialog()


func finish(error: String) -> void:
	if not _dialog.visible:
		return
	if error.is_empty():
		_dialog.hide()
	else:
		_message.text = error
		_update_dialog()


func _choose_main(index: int) -> void:
	var family: String = _current.get_item_metadata(index)
	_select(_current, _family)
	if not _enabled or family.is_empty():
		return
	if family == "ricochet":
		_open_ricochet()
	elif family != _family:
		vehicle_requested.emit(family, "", "")


func _load_ricochet() -> void:
	if not _enabled or not _dialog.visible or _profile.selected <= 0:
		return
	vehicle_requested.emit("ricochet", _berth.get_selected_metadata(), _profile.get_selected_metadata())
	if not _enabled:
		_message.text = "Loading vehicle…"
		_update_dialog()


func _update_dialog() -> void:
	_berth.disabled = not _enabled
	_profile.disabled = not _enabled
	_dialog.get_ok_button().disabled = not _enabled or _profile.selected <= 0


static func _labeled(parent: Control, title: String, control: OptionButton, items: Dictionary, placeholder := "") -> void:
	var label := Label.new()
	label.text = title
	parent.add_child(label)
	if not placeholder.is_empty():
		control.add_item(placeholder)
		control.set_item_metadata(0, "")
		control.set_item_disabled(0, true)
	for key: String in items:
		control.add_item(items[key])
		control.set_item_metadata(control.item_count - 1, key)
	control.focus_mode = Control.FOCUS_NONE
	parent.add_child(control)


static func _select(control: OptionButton, value: String) -> void:
	for index in control.item_count:
		if control.get_item_metadata(index) == value:
			control.select(index)
			return
	control.select(0)
