extends RefCounted
## Visual mirror only. The shared ENU manifest supplies the initial survey.
## Subsequent body poses are absolute solver outputs, including detached parts.
const Catalogue := preload("res://world/ovb_catalogue.gd")
const Finish := preload("res://world/ovb_finish.gd")
const Links := preload("res://world/meridian_links.gd")
const Airfield := preload("res://world/vaderland_airfield_data.gd")
const SITES := "res://runtime/ovb_sites.json"
const CODES := ["C01", "C02", "C03", "C04", "C05", "C06"]
const ROOT := ^"OVBDispatch"

class Dispatch extends Node3D:
	var parts := {}
	var rest := {}
	var from_world := {}
	var receipt := {}


static func build(parent: Node3D, world: Dictionary, terrain_height: Callable) -> Dictionary:
	var pin := str(world.get("displayed_world_sha256", ""))
	if world.get("id") != "vaderland-33-meridian" or not Links.supports(world.id, pin):
		return {"count": 0}
	var existing := parent.get_node_or_null(ROOT) as Dispatch
	if existing:
		return existing.receipt
	var data = JSON.parse_string(FileAccess.get_file_as_string(SITES))
	if not data is Dictionary or data.get("world_id") != world.id or data.get("world_sha256") != pin \
			or not data.get("sites") is Array or data.sites.size() < CODES.size():
		return {"count": 0, "error": "Invalid OVB site survey"}
	var catalogue := Catalogue.new()
	var entries := {}
	for item: Dictionary in catalogue.entries():
		entries[item.id] = item
	var root := Dispatch.new()
	root.name = "OVBDispatch"
	var platforms := {}
	for obstacle: Dictionary in world.get("obstacles", []):
		if obstacle.id in ["outer-west-apron", "outer-east-apron", "f01-nose"]:
			platforms[obstacle.id] = obstacle
		if obstacle.get("kind") != "box":
			continue
		if obstacle.get("role") == "dock" or (obstacle.get("landable", false) and obstacle.id in ["freight", "dispatch"]):
			platforms[obstacle.id] = obstacle
	var apron := Marshalls.base64_to_raw(Airfield.PLAN.hardstanding.vertices).to_float32_array()
	var placed := {}
	var masters := {}
	var finishes := {}
	for site in data.sites:
		if not site is Dictionary or not site.get("id") is String or site.id.is_empty() \
				or site.id.validate_node_name() != site.id or placed.has(site.id) \
				or site.get("code") not in CODES or not entries.has(site.code) \
				or not _supported(site, entries[site.code].bounds_enu_m, terrain_height, platforms, apron):
			root.free()
			return {"count": 0, "error": "Unsupported OVB site", "site": site, "catalogue": catalogue.last_error}
		var model: Node3D
		if masters.has(site.code):
			model = _instance(masters[site.code])
		else:
			model = catalogue.preview(site.code)
			if not model:
				root.free()
				return {"count": 0, "error": catalogue.last_error}
			finishes[site.code] = Finish.apply(model, site.code, true)
			masters[site.code] = model
		model.name = site.id
		model.set_meta(&"ovb_code", site.code)
		root.add_child(model)
		var p: Array = site.enu_m
		model.transform = Transform3D(Basis(Vector3.UP, site.yaw_rad), Vector3(p[0], p[2], -p[1]))
		placed[site.id] = p
		root.from_world[site.id] = model.transform.inverse()
		var parts := {}
		for part: MeshInstance3D in model.get_children():
			parts[str(part.name)] = part
			root.rest[part] = part.transform
			part.visibility_range_end = 600.
			part.visibility_range_end_margin = 20.
			if part.has_meta(&"ovb_far_mesh"):
				# Both range checks use the same centre, even where the two
				# skins differ at seams. The child follows detached fragments.
				var far_view := MeshInstance3D.new()
				far_view.name = "Distance"
				far_view.mesh = part.get_meta(&"ovb_far_mesh")
				var box := part.mesh.get_aabb().merge(far_view.mesh.get_aabb())
				part.custom_aabb = box
				far_view.custom_aabb = box
				far_view.visibility_range_end = part.visibility_range_end
				far_view.visibility_range_end_margin = part.visibility_range_end_margin
				far_view.visibility_range_begin = 110.
				part.visibility_range_end = far_view.visibility_range_begin
				part.visibility_range_end_margin = 0.
				part.add_child(far_view)
		root.parts[site.id] = parts
	if masters.size() != CODES.size():
		root.free()
		return {"count": 0, "error": "Incomplete OVB dispatch roster"}
	root.receipt = {"count": placed.size(), "parts": root.rest.size(), "models": masters.size(),
		"sites": data.sites, "placements": placed, "finishes": finishes}
	parent.add_child(root)
	return root.receipt


# The pinned catalogue permits only named, direct mesh children. Keep independent
# rigid transforms per instance while sharing the original GPU meshes and finishes.
static func _instance(master: Node3D) -> Node3D:
	var model := Node3D.new()
	model.set_meta(&"ovb_label", master.get_meta(&"ovb_label"))
	for source: MeshInstance3D in master.get_children():
		var part := MeshInstance3D.new()
		part.name = source.name
		part.mesh = source.mesh
		part.transform = source.transform
		if source.has_meta(&"ovb_far_mesh"):
			part.set_meta(&"ovb_far_mesh", source.get_meta(&"ovb_far_mesh"))
		for i in source.get_surface_override_material_count():
			var material := source.get_surface_override_material(i)
			if material:
				part.set_surface_override_material(i, material)
		model.add_child(part)
	return model


# Verify the ground pivot and footprint corners against the actual surface.
# The airport's thin apron sits above the terrain. Read the same baked
# triangles as vaderland_airfield.gd rather than adding a blanket offset.
static func _supported(site: Dictionary, bounds: Dictionary, height: Callable,
		platforms: Dictionary, apron: PackedFloat32Array) -> bool:
	var yaw = site.get("yaw_rad")
	if not site.get("enu_m") is Array or site.enu_m.size() != 3 \
			or (not yaw is float and not yaw is int) or not is_finite(yaw):
		return false
	var p: Array = site.enu_m
	for axis in p:
		if (not axis is float and not axis is int) or not is_finite(axis):
			return false
	var origin := Vector2(p[0], p[1])
	var low: Array = bounds.min
	var high: Array = bounds.max
	for offset: Vector2 in [Vector2.ZERO, Vector2(low[0], low[1]), Vector2(low[0], high[1]),
			Vector2(high[0], low[1]), Vector2(high[0], high[1])]:
		var q := origin + offset.rotated(yaw)
		var z := INF
		match site.get("support"):
			"terrain":
				z = height.call(q)
			"hardstanding":
				z = _apron_height(apron, Vector2(q.x, -q.y))
			_:
				if not platforms.has(site.get("support")):
					return false
				var c: Array = platforms[site.support].center
				var h: Array = platforms[site.support].half
				if absf(q.x-c[0]) > h[0] or absf(q.y-c[1]) > h[1]:
					return false
				z = c[2] + h[2]
				if platforms[site.support].kind == "mesh":
					for plane in platforms[site.support].planes:
						if plane[0]*(q.x-c[0])+plane[1]*(q.y-c[1])+plane[2]*h[2]+plane[3] > .001:
							return false
		if not is_finite(z) or absf(z-p[2]) > .001:
			return false
	return true


static func _apron_height(v: PackedFloat32Array, p: Vector2) -> float:
	var top := -INF
	for i in range(0, v.size(), 9):
		var a := Vector2(v[i], v[i+2])
		var ab := Vector2(v[i+3], v[i+5]) - a
		var ac := Vector2(v[i+6], v[i+8]) - a
		var area := ab.cross(ac)
		if absf(area) < 1e-7:
			continue
		var u := (p-a).cross(ac) / area
		var w := ab.cross(p-a) / area
		if u >= 0. and w >= 0. and u + w <= 1.:
			top = maxf(top, v[i+1] + u*(v[i+4]-v[i+1]) + w*(v[i+7]-v[i+1]))
	return top


# Solver keys are exact GLB node names, without the MJCF fragment prefix.
# Convert ENU to Godot (east, up, -north) for both translation and the
# quaternion vector part. Reject a bad frame before touching any mesh.
static func apply_poses(world_node: Node3D, poses: Dictionary) -> bool:
	if poses.is_empty():
		return true
	var root := world_node.get_node_or_null(ROOT) as Dispatch
	if not root or poses.size() > root.parts.size():
		return false
	var updates := {}
	for site_id in poses:
		var bodies = poses[site_id]
		if not root.parts.has(site_id) or not bodies is Dictionary:
			return false
		var parts: Dictionary = root.parts[site_id]
		var local: Transform3D = root.from_world[site_id]
		for key in bodies:
			var p = bodies[key]
			if not parts.has(key) or not p is Array or p.size() != 7:
				return false
			for value in p:
				if (not value is float and not value is int) or not is_finite(value):
					return false
			var q := Quaternion(p[4], p[6], -p[5], p[3])
			var point := Vector3(p[0], p[2], -p[1])
			if not point.is_finite() or not q.is_finite() or absf(q.length_squared()-1.) > .002:
				return false
			updates[parts[key]] = local * Transform3D(Basis(q.normalized()), point)
	for part: MeshInstance3D in updates:
		part.transform = updates[part]
	return true


static func reset_poses(world_node: Node3D) -> void:
	var root := world_node.get_node_or_null(ROOT) as Dispatch
	if root:
		for part: MeshInstance3D in root.rest:
			part.transform = root.rest[part]
