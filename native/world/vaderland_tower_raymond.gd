extends RefCounted
## The original district.js tower station, including its fixed controller pose.
## The glTF uses Godot's Y-up basis already. Only the surveyed heading remains.

const RAYMOND: PackedScene = preload("res://world/office_assets/raymond-winston-fa124932.glb")
const VIEW_RANGE := 215.0


static func mount(parent: Node3D, world: Dictionary) -> bool:
	var tower: Dictionary = world.get("vaderland", {}).get("operations", {}).get("tower", {})
	var station: Array = tower.get("station", [])
	if station.size() != 3 or not tower.has("heading_rad"):
		return false
	var actor := RAYMOND.instantiate() as Node3D
	var rigs := actor.find_children("*", "Skeleton3D", true, false)
	if rigs.size() != 1:
		actor.free()
		return false
	var rig: Skeleton3D = rigs[0]
	# The browser loader strips dots from bone names. Godot preserves them.
	var reach := Quaternion(Vector3.RIGHT, -1.05)
	for arm: StringName in [&"upper_arm.L", &"upper_arm.R"]:
		var index := rig.find_bone(arm)
		if index < 0:
			actor.free()
			return false
		rig.set_bone_pose_rotation(index, reach * rig.get_bone_pose_rotation(index))
	actor.name = "Raymond Winston at air traffic control"
	actor.position = Vector3(float(station[0]), float(station[2]), -float(station[1]))
	actor.rotation.y = float(tower.heading_rad)
	for part: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
		part.visibility_range_end = VIEW_RANGE
	parent.add_child(actor)
	rig.force_update_all_bone_transforms()
	for attachment: BoneAttachment3D in actor.find_children("*", "BoneAttachment3D", true, false):
		attachment.on_skeleton_update()
	return true
