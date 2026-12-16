extends RefCounted
## Closed shells use the exact MuJoCo survey triangles. The apron follows
## the host road's heightfield clipping and receives no second tyre contact.
const FINISH := preload("res://world/meridian_summit.gdshader")
const SURFACES := preload("res://world/vaderland_surfaces.gd")
const LOUNGE := preload("res://world/facade_textures/meridian-lounge.webp")
const PARTS := {"stone": 0, "sill": 1, "eaves": 1, "glass": 2, "drum": 3, "bow": 4,
	"fin": 4, "rail": 5, "board": 6, "mast": 7, "beacon": 8}


static func _scene(v: Array) -> Vector3:
	return Vector3(v[0], v[2], -float(v[1]))


static func _shell(st: SurfaceTool, item: Dictionary, frame: Transform3D) -> void:
	var center := _scene(item.center) - frame.origin
	var inverse := frame.basis.transposed()
	var vertices := PackedVector3Array()
	var low := INF
	var high := -INF
	for v: Array in item.vertices:
		var p := inverse * (center + _scene(v))
		vertices.append(p)
		low = minf(low, p.y)
		high = maxf(high, p.y)
	var part: int = PARTS[item.part]
	for face: Array in item.faces:
		var a := vertices[int(face[0])]
		var b := vertices[int(face[1])]
		var c := vertices[int(face[2])]
		var normal := (b-a).cross(c-a).normalized()
		var tangent := Vector3(normal.z, 0, -normal.x).normalized()
		var across := absf(normal.z) > .99
		st.set_normal(normal)
		for order in [0, 2, 1]:
			var i := int(face[order])
			var pos := vertices[i]
			var uv := Vector2(pos.dot(tangent), (pos.y-low)/(high-low))
			if part == 4:
				# The extrusion runs in Z. Keep the return channels on
				# both sides of the rolled profile through each bend.
				uv.x = float(i%4 in [1,2]) if across else float(i>=4)
				uv.y = float(i%4 in [2,3])
			elif part == 5:
				uv = Vector2(pos.z, float(i%4 in [2,3]))
			st.set_uv(uv)
			st.set_uv2(Vector2(part, 0))
			st.add_vertex(pos)


static func _board(parent: Node3D, face: float) -> void:
	var label := Label3D.new()
	label.text = "S C R E E" if face > 0 else "S T A R T"
	label.name = "Pass name" if face > 0 else "Start"
	label.font_size = 144
	label.pixel_size = .0114
	label.modulate = Color(2.8, 2.27, 1.56)
	label.outline_size = 0
	label.rotation.y = 0. if face > 0 else PI
	label.position = Vector3(0, 3.97, 31.5 + 2.53*face)
	label.visibility_range_end = 440.
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(label)


static func build(root: Node3D, survey: Dictionary, obstacles: Array, ribbon: RefCounted) -> int:
	if survey.is_empty():
		return 0
	var forward := Vector3(survey.axis[0], 0, -float(survey.axis[1]))
	var frame := Transform3D(Basis(Vector3.UP.cross(forward), Vector3.UP, forward), _scene(survey.origin))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for item: Dictionary in obstacles:
		if item.get("role") == "meridian-summit":
			_shell(st, item, frame)
			count += 1
	if count == 0 or count != int(survey.sections):
		return 0
	var paint := ShaderMaterial.new()
	paint.shader = FINISH
	paint.set_shader_parameter("lounge", LOUNGE)
	paint.set_shader_parameter("stone", SURFACES.TERRAIN_MAPS.gneiss)
	for id in ["sky_day", "sky_night", "asphalt", "asphalt_roughness"]:
		paint.set_shader_parameter(id, SURFACES.PAVING_MAPS[id])
	var line := Vector3(survey.line[0], frame.origin.y, -float(survey.line[1]))
	paint.set_shader_parameter("start", (line-frame.origin).dot(forward))
	st.set_material(paint)
	st.index()
	var station := MeshInstance3D.new()
	station.name = "Scree Pass"
	station.transform = frame
	station.mesh = st.commit()
	root.add_child(station)
	_board(station, 1.)
	_board(station, -1.)
	# Two local pools light the vehicle and the pavement at the grid and
	# the beam. The rest of the lighting lives in the two opaque surfaces.
	for s in [12., 32.]:
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(0., 5.4-.15*s, s)
		lamp.light_color = Color("#ffcc91")
		lamp.light_energy = 3.8
		lamp.omni_range = 10.
		lamp.distance_fade_enabled = true
		lamp.distance_fade_begin = 98.
		lamp.distance_fade_length = 45.
		station.add_child(lamp)

	# A stone walk wraps round each gallery. Join the two banks where
	# the original road ended and taper down to its 11 m corridor at exit.
	for pair in [[-33., -17., 30., 36.], [-17., 15., 36., 36.], [15., 36., 36., 25.]]:
		var a: float = pair[0]
		var b: float = pair[1]
		var x: float = pair[2]
		var y: float = pair[3]
		var corners: Array[Vector3] = [
			frame * Vector3(-x, 0, a), frame * Vector3(-y, 0, b),
			frame * Vector3(y, 0, b), frame * Vector3(x, 0, a)]
		ribbon.add_section(corners, x, a, b, Color.WHITE)
	# Merge the draped apron into the same local frame as the steel, so
	# measurements and lamp reflections share one station coordinate system.
	var apron := SurfaceTool.new()
	apron.begin(Mesh.PRIMITIVE_TRIANGLES)
	apron.set_material(paint)
	var inverse := frame.basis.transposed()
	for i in ribbon.points.size():
		apron.set_normal(inverse * ribbon.normals[i])
		apron.set_uv(ribbon.alignment[i])
		apron.set_uv2(Vector2(9, 0))
		apron.add_vertex(inverse * (ribbon.points[i]-frame.origin))
	apron.index()
	apron.commit(station.mesh)
	return count
