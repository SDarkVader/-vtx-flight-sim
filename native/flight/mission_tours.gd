extends Node3D
## The four independent tour clients own their rigs and presentation clocks.
## The player's body, recorded views and pilot commands never enter this group.

const Phantom = preload("res://flight/phantom_view.gd")
const AirVehicle = preload("res://flight/road_air_vehicle.gd")
const Ricochet = preload("res://flight/road_ricochet_view.gd")
const FAMILIES := ["phantom", "r6", "harpie", "ricochet"]

var _actors: Dictionary[String, Node3D] = {}
var _ready_views := {}
var _motion := {}


const Motion := preload("res://flight/pose_playback.gd")


func setup(asset_root: String) -> void:
	if not _actors.is_empty():
		return
	name = "MissionTours"
	_mount("phantom", Phantom.new())
	for family: String in ["r6", "harpie"]:
		var actor := AirVehicle.new()
		if actor.setup(family, asset_root):
			_mount(family, actor)
		else:
			actor.free()
			push_warning("Cannot load verified tour model for " + family)
	# The marina hull requires its own profile, geometry and model hashes.
	# These come with its first observation.


func _mount(family: String, actor: Node3D) -> void:
	actor.name = "Tour_" + family
	actor.hide()
	add_child(actor)
	_actors[family] = actor


func _bind_marina(view: Dictionary) -> bool:
	var boat: Variant = view.get("boat")
	if not boat is Dictionary or boat.get("id") != "ricochet-marina":
		return false
	if _actors.has("ricochet") and _actors.ricochet.matches_boat(boat):
		return true
	var model: Variant = view.get("boat_model")
	if not model is Dictionary:
		return false
	var hull := Ricochet.new()
	if not hull.setup(boat, model):
		hull.free()
		return false
	if _actors.has("ricochet"):
		_retire("ricochet")
		_actors.ricochet.queue_free()
	_mount("ricochet", hull)
	return true


func _retire(family: String) -> void:
	if _ready_views.erase(family):
		var actor = _actors[family]
		actor.set_cockpit_cutaway(false)
		actor.hide()
		actor.pose_ready = false
	_motion.erase(family)


func update_fleet(views: Dictionary, delta: float) -> void:
	for family: String in FAMILIES:
		var view: Variant = views.get(family)
		if not view is Dictionary or view.get("vehicle_family") != family \
				or not view.get("rendering_truth") is Dictionary \
				or (family == "ricochet" and not _bind_marina(view)) or not _actors.has(family):
			_retire(family)
			continue
		var actor = _actors[family]
		actor.update_from_view(view, delta)
		if not actor.pose_ready or not actor.articulation_ready:
			_retire(family)
			continue
		_ready_views[family] = view
		if family == "phantom" and view.get("active", false):
			# The live A10-D already interpolates between solver samples.
			_motion.erase(family)
			continue
		if not _motion.has(family):
			_motion[family] = Motion.new()
		_motion[family].present(actor, view, delta, true)


func actor_for(family: String) -> Node3D:
	return _actors.get(family) if _ready_views.has(family) else null


func available_views() -> Dictionary:
	return _ready_views.duplicate()
