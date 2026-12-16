extends RefCounted
## Ground bounce in survey coordinates. One four-metre irradiance atlas per
## detailed city, shared by paving, terrain and the air volume. Mipmaps keep
## the street network stable at altitude without thousands of dynamic lights.
const ORIGIN := Vector2(-3648.0, 480.0)
const SIZE := Vector2i(1824, 1312)
const CELL := 4.0
var counts := {"lamps": 0, "shops": 0, "residences": 0}


static func _centrality(en: Vector2) -> float:
	var radius := ((en - Vector2(0.,2280.)) / Vector2(1370.,1190.)).length()
	return 1. - smoothstep(.18,1.16,radius)


func bake(fixtures: Dictionary, lots: Array, structures: Array, works: Array[Vector2] = []) -> Texture2D:
	var field := Image.create(SIZE.x, SIZE.y, false, Image.FORMAT_RGBA8)
	for fixture: Dictionary in fixtures.values():
		if is_finite(fixture.level):
			continue
		var head := Vector2(fixture.base.x, -fixture.base.z)
		var along := Vector2(fixture.inward.x, -fixture.inward.z)
		var core := _centrality(head)
		var main := smoothstep(12.,46.,float(fixture.width))
		var reach := clampf(fixture.width * 0.36, 5.0, 17.0)
		# A warm lamp on local streets and a broad cool cone over the arterial lanes.
		var flux := Color(0.28, 0.97, 0, 0) if fixture.cool else Color(0.94, 0.07, 0, 0)
		flux *= lerpf(.46,.89,main) + core * lerpf(.28,.56,main)
		var spread := lerpf(19.,26.,main) + core*4.
		_pool(field, head + along * reach * .74, along, Vector2(reach + 8.,spread), flux)
		if fixture.has("upper"):
			# Opposing long throws overlap at mid-lane even between two stations.
			_pool(field,head+along*fixture.width*.40,along,Vector2(21.,30.),Color(.032,.32+.16*core,0.,0.))
		elif fixture.get("avenue",false) and fixture.width >= 65.:
			# A paired split optic reaches into the two fast lanes. Preserve dark intervals.
			_pool(field,head + along*fixture.width*.46,along,Vector2(20.,15.),Color(.04,.26+.48*core,0.,0.))
		counts.lamps += 1
	for lot: Dictionary in lots:
		var door := Vector2(lot.door[0], lot.door[1])
		var out := Vector2(lot.front[0], lot.front[1])
		_pool(field, door + out * 2.0, out, Vector2(15.0, clampf(lot.width * 0.72, 8., 32.)), Color(0,0,.66+.34*_centrality(door),0))
		counts.shops += 1
	for item: Dictionary in structures:
		var id: String = item.id
		if item.get("role") == "meridian-crossing" and item.get("part") == "deck":
			# Recessed amber and blue under-deck strips across the Avenue.
			# Use actual deck vertices. Skip approach slabs below the lighting height.
			var centre := Vector2(item.center[0], item.center[1])
			if item.center[2] > 52. and item.vertices.size() >= 4:
				var l: Array = item.vertices[0]
				var r: Array = item.vertices[1]
				var axis := Vector2(r[0]-l[0],r[1]-l[1]).normalized()
				for side in [-1.,1.]:
					_pool(field,centre+axis*(item.half[1]-1.23)*side,axis,Vector2(26.,8.),Color(.30,.085,0.,0.))
					_pool(field,centre+axis*2.86*side,axis,Vector2(12.,8.),Color(.024,.17,0.,0.))
		if not ((id.begins_with("ward-") and id.ends_with("-body")) or id.begins_with("courtyard-")):
			continue
		var centre := Vector2(item.center[0], item.center[1])
		if not Rect2(ORIGIN, Vector2(SIZE) * CELL).has_point(centre):
			continue
		# Diffuse returns at the foot of occupied blocks. Their footprint
		# occludes the middle of each lobe.
		var radius := Vector2(item.half[0], item.half[1]) + Vector2(22, 22)
		_pool(field, centre, Vector2.RIGHT, radius, Color(0,0,0,.43+.51*_centrality(centre)))
		counts.residences += 1
	var walks := preload("res://world/meridian_walks.gd").LIGHTS + preload("res://world/meridian_hill_walks.gd").LIGHTS
	for point: Array in walks:
		var p := Vector2(point[0],point[1])
		_pool(field,p,Vector2.RIGHT,Vector2(5.5,5.5),Color(.19,.075,0.,0.))
	for entry: Vector2 in preload("res://world/meridian_hill_walks.gd").THRESHOLDS.values():
		_pool(field,entry-Vector2(0.,2.),Vector2.RIGHT,Vector2(6.5,9.),Color(.8,.14,.32,0.))
	for p in works:
		_pool(field,p,Vector2.RIGHT,Vector2(10.,10.),Color(.44,.14,.20,0.))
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
