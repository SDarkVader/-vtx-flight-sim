extends Node3D
## Maps the experimental Harpy's solver pose to its own wearable rig.

const Rig = preload("res://flight/harpy_rig.gd")
const VARIANT := "harpy-01-cirque-experimental"
const RENDER_ASSET := "res://flight/harpy_rig.gd"
const WORLD_FROM_VTX := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
const asset_sha256 := "cbbce0f232a93a64b4985b88f76f3d228e20fab1c2a66dc9b23192c7282eed85"
var articulation_ready := false
var pose_ready := false
var _rig := Rig.new()


func _ready() -> void:
	visible = false
	add_child(_rig)
	articulation_ready = true


func update_from_view(view: Dictionary, _delta: float) -> void:
	var truth: Dictionary = view.get("rendering_truth", {})
	if truth.get("variant") != VARIANT or truth.get("simulation_only") != true \
			or truth.get("provenance", {}).get("render_asset") != RENDER_ASSET:
		visible = false
		pose_ready = false
		return
	var position_enu: Array = truth.get("position_enu_m", [])
	var orientation: Array = truth.get("quaternion_wxyz", [])
	if position_enu.size() != 3 or orientation.size() != 4:
		return
	var coordinates := Vector3(position_enu[0], position_enu[1], position_enu[2])
	var rotation_enu := Quaternion(orientation[1], orientation[2], orientation[3], orientation[0])
	if not coordinates.is_finite() or not rotation_enu.is_finite() or rotation_enu.length_squared() <= 0.000001:
		return
	global_transform = Transform3D(WORLD_FROM_VTX * Basis(rotation_enu.normalized()), WORLD_FROM_VTX * coordinates)
	pose_ready = true
	visible = true
