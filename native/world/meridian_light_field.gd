extends RefCounted
## Ground bounce in survey coordinates. One four-metre irradiance atlas per
## detailed city, shared by paving, terrain and the air volume. Mipmaps keep
## the street network stable at altitude without thousands of dynamic lights.
const ORIGIN := Vector2(-3648.0, 480.0)
const SIZE := Vector2i(1824, 1104)
const CELL := 4.0
var counts := {"lamps": 0, "shops": 0, "residences": 0}


func bake(fixtures: Dictionary, lots: Array, structures: Array) -> Texture2D:
	var field := Image.create(SIZE.x, SIZE.y, false, Image.FORMAT_RGBA8)
	for fixture: Dictionary in fixtures.values():
		if is_finite(fixture.level):
			continue
		var head := Vector2(fixture.base.x, -fixture.base.z)
		var along := Vector2(fixture.inward.x, -fixture.inward.z)
		var reach := clampf(fixture.width * 0.33, 5.0, 12.0)
		# A warm lamp on local streets and a broad cool cone over the arterial lanes.
		var flux := Color(0.28, 0.97, 0, 0) if fixture.cool else Color(0.94, 0.07, 0, 0)
		_pool(field, head + along * reach * 0.69, along, Vector2(reach + 8.0, 28.0), flux)
		counts.lamps += 1
	for lot: Dictionary in lots:
		var door := Vector2(lot.door[0], lot.door[1])
		var out := Vector2(lot.front[0], lot.front[1])
		_pool(field, door + out * 2.0, out, Vector2(15.0, clampf(lot.width * 0.72, 8., 32.)), Color(0,0,1,0))
		counts.shops += 1
	for item: Dictionary in structures:
		var id: String = item.id
		if not ((id.begins_with("ward-") and id.ends_with("-body")) or id.begins_with("courtyard-")):
			continue
		var centre := Vector2(item.center[0], item.center[1])
		if not Rect2(ORIGIN, Vector2(SIZE) * CELL).has_point(centre):
			continue
		# Diffuse returns at the foot of occupied blocks. Their footprint
		# occludes the middle of each lobe.
		var radius := Vector2(item.half[0], item.half[1]) + Vector2(22, 22)
		_pool(field, centre, Vector2.RIGHT, radius, Color(0,0,0,0.66))
		counts.residences += 1
	field.generate_mipmaps()
	return ImageTexture.create_from_image(field)


static func _pool(field: Image, site: Vector2, normal: Vector2, radius: Vector2, flux: Color) -> void:
	var centre := (site - ORIGIN) / CELL - Vector2(0.5, 0.5)
	var extent := normal.abs() * radius.x / CELL + normal.orthogonal().abs() * radius.y / CELL
	var first := Vector2i((centre - extent).ceil()).max(Vector2i.ZERO)
	var last := Vector2i((centre + extent).floor()).min(SIZE - Vector2i.ONE)
	var across := normal * (CELL / radius.x)
	var along := normal.orthogonal() * (CELL / radius.y)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var delta := Vector2(x, y) - centre
			var weight := 1.0 - Vector2(delta.dot(across), delta.dot(along)).length_squared()
			if weight > 0.0:
				field.set_pixel(x, y, field.get_pixel(x, y) + flux * (weight * weight))
