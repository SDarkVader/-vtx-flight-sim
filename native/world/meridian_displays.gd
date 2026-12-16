extends RefCounted
## Printed lightboxes on surveyed convex building shells. Clip the artwork triangle
## by triangle so a wrap across a corner cannot bridge the pavement or float in air.
const ART := preload("res://world/meridian_prints.svg")
const FINISH := preload("res://world/meridian_displays.gdshader")

var _points := PackedVector3Array()
var _coord := PackedVector2Array()
var _phase := PackedColorArray()
var _film := PackedVector2Array()


# Clip the original wall in projection space. Every new point is an interpolation
# of the actual triangle. Use one offset per panel to keep facet seams watertight.
static func _trim(wall: PackedVector3Array, axis: Vector3, limit: float) -> PackedVector3Array:
	var output := PackedVector3Array()
	if wall.is_empty():
		return output
	var a := wall[-1]
	var da := a.dot(axis) - limit
	for b in wall:
		var db := b.dot(axis) - limit
		if (da > 0.) != (db > 0.):
			output.append(a.lerp(b, da / (da - db)))
		if db <= 0.:
			output.append(b)
		a = b
		da = db
	return output


func _panel(shell: Dictionary, normal: Vector3, graphic: int, width: float, height: float, bottom: float) -> bool:
	var origin := Vector3(shell.center[0], shell.center[2], -shell.center[1])
	var across := Vector3.UP.cross(normal)
	var local := PackedVector3Array()
	for v: Array in shell.vertices:
		local.append(Vector3(v[0], float(v[2]) + float(shell.half[2]) - bottom, -float(v[1])))
	var first := _points.size()
	var bias := origin + normal * 0.036 + Vector3.UP * (bottom - float(shell.half[2]))
	var covered := 0.
	for face: Array in shell.faces:
		var a := local[int(face[0])]
		var b := local[int(face[1])]
		var c := local[int(face[2])]
		if (b - a).cross(c - a).normalized().dot(normal) < 0.13:
			continue
		var wall := _trim(PackedVector3Array([a, c, b]), across, 0.5 * width)
		wall = _trim(wall, -across, 0.5 * width)
		wall = _trim(wall, Vector3.UP, height)
		wall = _trim(wall, Vector3.DOWN, 0.)
		for i in range(2, wall.size()):
			var area := absf((wall[i - 1] - wall[0]).cross(wall[i] - wall[0]).dot(normal)) * 0.5
			if area < 0.00001:
				continue
			covered += area
			for p: Vector3 in [wall[0], wall[i - 1], wall[i]]:
				_points.append(bias + p)
				_coord.append(Vector2(0.5 + p.dot(across) / width, 1. - p.y / height))
				_film.append(Vector2(graphic, width / height))
				_phase.append(Color(float(int(shell.id.get_slice("-",2))*97%251)/251.,0.,0.))
	# Skip panels that do not fit a tapered or raked wall in full.
	if covered < width * height * 0.9999:
		_points.resize(first)
		_coord.resize(first)
		_film.resize(first)
		_phase.resize(first)
		return false
	return true


func build(layer: Node3D, obstacles: Array, lots: Array, replaced: Dictionary) -> Dictionary:
	var street := {}
	for lot: Dictionary in lots:
		street[str(lot.id).trim_suffix("-shops")] = lot.street
	var prints := 0
	var wraps := 0
	for shell: Dictionary in obstacles:
		var key := str(shell.id)
		if not key.begins_with("market-block-") or not replaced.has(key):
			continue
		var tower := key.ends_with("-shaft")
		if not tower and not key.ends_with("-upper"):
			continue
		var block := key.get_slice("-", 2)
		var avenue: bool = street.get("market-block-" + block) == "Meridian Avenue"
		var seed := key.hash()
		# Reserve large signs for a few shops. Leave the tower frames and
		# most of the façades exposed, especially on the approach.
		# Surveyed from both driving directions. The former 17 is hidden by 16.
		var arterial := int(block) in [3,8,10,13,16,18,22,27,33,40,47,51,53,54,59,66,71]
		var district := int(block) in [86,95,124,128,130,149,276,357,410,420,433,476,500,563]
		if tower or (avenue and not arterial) or (not avenue and not district and seed % 14 != 0):
			continue
		var rise := 2. * float(shell.half[2])
		if rise < 10. or not shell.has_all(["front", "vertices", "faces"]):
			continue
		var front := Vector3(shell.front[0], 0., -float(shell.front[1])).normalized()
		var radius := minf(shell.half[0], shell.half[1])
		var forward := front.rotated(Vector3.UP, -signf(front.x) * (0.68 if avenue else 0.34))
		if not tower and seed % 4 == 0:
			forward = front.rotated(Vector3.UP, signf(front.x) * 0.56)
		if rise > 18. and seed % 3 != 2:
			var tall := minf(2.10 * radius, minf(0.60 * rise, 21.))
			var art: int = [0, 2, 3, 4, 6, 7][int(block) % 6]
			var offset := 0.54 * (rise - tall)
			if _panel(shell, forward, art, tall * 0.5, tall, offset):
				prints += 1
		elif avenue or district or seed % 2 == 0:
			var span := minf(1.24 * radius, minf(16.5, rise * 1.55))
			if _panel(shell, forward, 8 + (int(block) + int(front.x > 0.)) % 3, span, span * 0.375, (rise - span * 0.375) * 0.5):
				wraps += 1
	if not _points.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _points
		arrays[Mesh.ARRAY_TEX_UV] = _coord
		arrays[Mesh.ARRAY_TEX_UV2] = _film
		arrays[Mesh.ARRAY_COLOR] = _phase
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var finish := ShaderMaterial.new()
		finish.shader = FINISH
		finish.set_shader_parameter("prints", ART)
		mesh.surface_set_material(0, finish)
		var displays := MeshInstance3D.new()
		displays.name = "Meridian illuminated frontage"
		displays.mesh = mesh
		displays.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		layer.add_child(displays)
	return {"posters": prints, "landscape": wraps, "triangles": _points.size() / 3}
