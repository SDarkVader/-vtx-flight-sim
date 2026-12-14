extends RefCounted
## Survey coordinates are (east, north). Generate the water and its banks together:
## the exact same crest vertices form the edge of both meshes. Never move dry land.

const ROCK := preload("res://world/vaderland_bank.gdshader")
const GNEISS := preload("res://world/surface_textures/gneiss.jpg")


static func bank_material(level: float, night: float, sun: Vector3) -> ShaderMaterial:
	var result := ShaderMaterial.new()
	result.shader = ROCK
	result.set_shader_parameter("gneiss", GNEISS)
	result.set_shader_parameter("level", level)
	result.set_shader_parameter("night_amount", night)
	result.set_shader_parameter("sun_direction", sun)
	return result


static func _at(p: Vector2, height: float) -> Vector3:
	return Vector3(p.x, height, -p.y)


static func _open(a: Vector2, b: Vector2, half: float) -> bool:
	return (absf(a.x) == half and a.x == b.x) or (absf(a.y) == half and a.y == b.y)


# Each terrain triangle is affine. The extrema on a segment can only occur at
# its ends or crossings of an east, north or SW-NE diagonal grid line.
static func _floor_on(a: Vector2, b: Vector2, step: float, ground: Callable) -> float:
	var low := minf(ground.call(a), ground.call(b))
	var start := Vector3(a.x, a.y, a.x - a.y)
	var finish := Vector3(b.x, b.y, b.x - b.y)
	for axis in 3:
		var u := start[axis]
		var v := finish[axis]
		for k in range(floori(minf(u,v) / step) + 1, ceili(maxf(u,v) / step)):
			low = minf(low, ground.call(a.lerp(b, (k * step - u) / (v - u))))
	return low


static func _bank(ring: PackedVector2Array, island: bool, half: float, step: float,
		level: float, ground: Callable, bank, metrics: Dictionary) -> PackedVector2Array:
	var n := ring.size()
	var shore := PackedVector2Array()
	var toe := PackedVector2Array()
	var floor_y := PackedFloat32Array()
	var faces := PackedVector2Array()
	var winding := 1.0 if Geometry2D.is_polygon_clockwise(ring) != island else -1.0
	for i in n:
		var a := ring[i]
		var b := ring[(i+1)%n]
		var normal := (b-a).normalized().orthogonal() * winding
		faces.append(normal)
		if _open(a,b,half):
			metrics.open_sea_m += a.distance_to(b)
			floor_y.append(level)
			continue
		var bed := _floor_on(a,b,step,ground)
		metrics.coast_m += a.distance_to(b)
		metrics.segments += 1
		metrics.max_gap_m = maxf(metrics.max_gap_m, level - bed)
		if bed < level:
			metrics.exposed_segments += 1
		floor_y.append(bed)
	for i in n:
		var direction := (faces[i-1] + faces[i]).normalized()
		var relief := maxf(0.0, level - minf(floor_y[i-1],floor_y[i]))
		# A submerged shingle shoulder rises to meet the sheet where the
		# crossing cut or a coarse terrain triangle has left a hanging edge.
		# Spread deep grade cuts over a longer shoulder. Limit curvature
		# at tight bends so the inside of the ring cannot fold back.
		var bend := absf(faces[i-1].cross(faces[i]))
		var run := minf(ring[i-1].distance_to(ring[i]), ring[i].distance_to(ring[(i+1)%n]))
		var inset := minf(2.1 * relief, 0.39 * run / maxf(0.05, bend))
		# Never let a shoreline miter pull an entire open-ocean edge
		# away from the map boundary.
		if absf(ring[i].x) == half:
			direction.x = 0.0
		if absf(ring[i].y) == half:
			direction.y = 0.0
		shore.append(ring[i] + direction * inset)
		toe.append(shore[i] + direction * minf(4.0, 1.15 * relief))
	for i in n:
		var j := (i+1)%n
		if _open(ring[i],ring[j],half):
			# Seal the volume below the horizon. This is the sea cross
			# section at the playable limit, never a bank or a foam source.
			var lower := _floor_on(shore[i],shore[j],step,ground) - 0.04
			if lower < level:
				bank.quad(_at(shore[i],lower), _at(shore[j],lower),
					_at(shore[j],level), _at(shore[i],level), Color.BLACK)
			continue
		if ring[i] == shore[i] and ring[j] == shore[j]:
			continue
		var crest_a := _at(shore[i],level)
		var crest_b := _at(shore[j],level)
		var ya := minf(level,minf(floor_y[i-1],floor_y[i])) - 0.04
		var yb := minf(level,minf(floor_y[i],floor_y[j])) - 0.04
		# Ease both ends of the dry slope rather than drawing a vertical
		# curtain. The first row penetrates the lowest terrain triangle.
		var last_a := _at(ring[i],ya)
		var last_b := _at(ring[j],yb)
		for fraction: float in [0.22,0.52,0.79,1.0]:
			var blend := smoothstep(0.0,1.0,fraction)
			var a := _at(ring[i].lerp(shore[i],fraction),lerpf(ya,level,blend))
			var b := _at(ring[j].lerp(shore[j],fraction),lerpf(yb,level,blend))
			if fraction == 1.0:
				a = crest_a
				b = crest_b
			bank.quad(last_a,last_b,b,a,Color.WHITE)
			last_a = a
			last_b = b
		var base_y := minf(ya, minf(yb, _floor_on(toe[i],toe[j],step,ground) - 0.04))
		# Red tags the submerged toe. White is dry land and black closes the ocean.
		bank.quad(crest_a, crest_b, _at(toe[j],base_y), _at(toe[i],base_y), Color.RED)
	return shore


static func _crossing(edge: Vector4, y: float) -> float:
	if y == edge.y:
		return edge.x
	if y == edge.w:
		return edge.z
	return lerpf(edge.x, edge.z, (y - edge.y) / (edge.w - edge.y))


# Sweep monotone trapezoids. Even/odd spans cut holes for *all* islands,
# including the skerries beyond the original 4.4 km harbour texture.
static func build(rings: Array[PackedVector2Array], half: float, step: float,
		level: float, ground: Callable, sheet, bank) -> Dictionary:
	var starts := {}
	var events := {}
	var metrics := {"islands": rings.size()-1, "coast_m": 0.0, "open_sea_m": 0.0,
		"segments": 0, "exposed_segments": 0, "max_gap_m": 0.0}
	for k in rings.size():
		var rim := _bank(rings[k],k>0,half,step,level,ground,bank,metrics)
		for i in rim.size():
			var a := rim[i-1]
			var b := rim[i]
			if a.y == b.y:
				continue
			var edge := Vector4(a.x,a.y,b.x,b.y) if a.y < b.y else Vector4(b.x,b.y,a.x,a.y)
			if not starts.has(edge.y):
				starts[edge.y] = []
			starts[edge.y].append(edge)
			events[edge.y] = true
			events[edge.w] = true
	var rows := events.keys()
	rows.sort()
	var active: Array = []
	for row in range(1, rows.size()):
		var low: float = rows[row-1]
		var high: float = rows[row]
		active = active.filter(func(e: Vector4) -> bool: return e.w > low)
		active.append_array(starts.get(low, []))
		var mid := 0.5 * (low + high)
		active.sort_custom(func(a: Vector4, b: Vector4) -> bool: return _crossing(a,mid) < _crossing(b,mid))
		if active.size()%2:
			push_error("Invalid harbour contour at northing %f" % mid)
			return {}
		for i in range(0,active.size(),2):
			var l: Vector4 = active[i]
			var r: Vector4 = active[i+1]
			sheet.quad(Vector3(_crossing(l,low),level,-low), Vector3(_crossing(r,low),level,-low),
				Vector3(_crossing(r,high),level,-high), Vector3(_crossing(l,high),level,-high), Color.WHITE)
	metrics["water_triangles"] = sheet.points.size() / 3
	metrics["bank_triangles"] = bank.points.size() / 3
	return metrics
