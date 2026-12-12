extends RefCounted
## Opt-in preflight survey only. The R0.2 fortress and its 120 x 100 m apron
## exceed R01's fort allocation. Show only the complete, unscaled assembly at
## each site centre. There are no extra pads, physics bodies or world edits.

const Catalogue = preload("res://world/ovb_catalogue.gd")
# Godot coordinates are east, up, south. Y here is the surveyed terrain high.
const SITES := {
	"west": Vector3(-6700.0, 109.9, 1460.0),
	"east": Vector3(4600.0, 118.4, 2940.0),
}


static func supported(world_hash: String) -> bool:
	return world_hash in [
		"79ad672bce465326f0d94c3b9d8e7e114e1498acee29fea9b2b6723de3ffe9a9",
		"3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c",
	]


static func preview(world: Node3D, side: String) -> Dictionary:
	if not SITES.has(side) or not is_instance_valid(world) or not world.has_method("terrain_height_at"):
		push_error("Outer survey needs a built terrain.")
		return {}
	var catalogue := Catalogue.new()
	var model := catalogue.preview("ovb_fortress")
	if model == null:
		push_error(catalogue.last_error)
		return {}
	var slab := model.get_node_or_null("OVB_Ground_Apron") as MeshInstance3D
	if slab == null or not (slab.transform * slab.get_aabb()).is_equal_approx(
			AABB(Vector3(-60.0, -0.2, -50.0), Vector3(120.0, 0.2, 100.0))):
		model.free()
		push_error("Unexpected outer survey apron.")
		return {}
	var bounds := slab.transform * slab.get_aabb()
	var root := Node3D.new()
	root.name = "Outer survey preview"
	var result := {"root": root}
	var site: Vector3 = SITES[side]
	var ground := _terrain_span(world, site)
	if not ground.is_finite() or absf(ground.y - site.y) > 0.01:
		root.free()
		model.free()
		push_error("Outer %s survey no longer matches this terrain." % side)
		return {}
	# The apron runs from -0.20 m to zero. Seat its underside at the high
	# point. The returned centre is the visible apron surface.
	var centre := Vector3(site.x, ground.y - bounds.position.y, site.z)
	var group := Node3D.new()
	group.name = side
	group.position = centre
	root.add_child(group)
	group.add_child(model)
	# Extend below the lowest sample and finish just inside the concrete.
	# Inset the skirt by 10 mm to keep the slab's original edge exposed.
	var bottom := ground.x - centre.y - 0.25
	var top := bounds.position.y + 0.01
	var plinth := BoxMesh.new()
	plinth.size = Vector3(bounds.size.x - 0.02, top - bottom, bounds.size.z - 0.02)
	plinth.material = slab.get_active_material(0)
	var support := MeshInstance3D.new()
	support.name = "Apron foundation"
	support.mesh = plinth
	support.position.y = (bottom + top) * 0.5
	group.add_child(support)
	result["centre"] = centre
	world.add_child(root)
	return result


static func _terrain_span(world: Node3D, centre: Vector3) -> Vector2:
	# Both site centres lie on the 20 m terrain grid. A 10 m step also
	# includes all apron-edge intersections with its triangular diagonals.
	var low := INF
	var high := -INF
	for x in range(-60, 61, 10):
		for z in range(-50, 51, 10):
			var h: float = world.call("terrain_height_at", centre + Vector3(x, 0, z))
			if not is_finite(h):
				return Vector2.INF
			low = minf(low, h)
			high = maxf(high, h)
	return Vector2(low, high)
