extends Node3D
## The authored Road orrery, instrument shop and dials. These are the same
## convex faces and timed pivots used in public/vtx-env/vaderland/instrument-room.js.
const SURFACE := preload("res://world/vaderland_instruments.gdshader")
const GLASS := preload("res://world/vaderland_instrument_glass.gdshader")
const KINDS := ["roomStone", "roomFloor", "roomBronze", "roomMetal", "roomWood",
	"roomDial0", "roomDial1", "roomWarm", "roomCyan", "roomGlass", "roomOptic"]
var owned_ids := {}
var stats := {}
var pivots := {}
var periods := {}
var material := ShaderMaterial.new()


static func _point(v: Array) -> Vector3:
	return Vector3(v[0], v[2], -v[1])


func build(data: Dictionary, night: float) -> bool:
	var room: Dictionary = data.get("vaderland",{}).get("instrument_room",{})
	if room.is_empty() or room.lights.size() != 15:
		return false
	var origin := _point(room.origin)
	var axis := _point(room.basis[0]).normalized()
	var front := _point(room.basis[1]).normalized()
	var lamps := PackedVector3Array()
	for l: Array in room.lights:
		lamps.append(origin + axis*l[0] + front*l[1] + Vector3.UP*l[2])
	var glass := ShaderMaterial.new()
	glass.shader = GLASS
	material.shader = SURFACE
	for finish: ShaderMaterial in [material,glass]:
		finish.set_shader_parameter("night_amount",night)
		finish.set_shader_parameter("survey_sky_day",preload("res://world/facade_textures/sky-day.webp"))
		finish.set_shader_parameter("survey_sky_night",preload("res://world/environment_textures/sky-night.webp"))
	material.set_shader_parameter("lamps",lamps)
	material.set_shader_parameter("slate",preload("res://world/facade_textures/slate-base.webp"))
	material.set_shader_parameter("steel",preload("res://world/facade_textures/meridian-metal.webp"))
	var batches := {}
	var faces := 0
	for part: Dictionary in data.obstacles:
		var id: String = part.id
		if not id.begins_with("instrument-"):
			continue
		var kind := KINDS.find(part.skin)
		if part.kind != "mesh" or kind < 0:
			return false
		var motion: Dictionary = part.get("motion",{})
		var group: String = motion.get("name","fixed")
		if not pivots.has(group):
			var pivot := Node3D.new()
			pivot.name = group
			pivot.position = origin if motion.is_empty() else _point(motion.origin)
			add_child(pivot)
			pivots[group] = pivot
			if not motion.is_empty():
				periods[group] = float(motion.period_s)
		var centre := _point(part.center)
		var key := group + (" glazing" if kind>=9 else " fittings")
		if not batches.has(key):
			var builder := SurfaceTool.new()
			builder.begin(Mesh.PRIMITIVE_TRIANGLES)
			builder.set_material(glass if kind>=9 else material)
			batches[key] = [builder,pivots[group]]
		var surface: SurfaceTool = batches[key][0]
		var points := PackedVector3Array()
		for v: Array in part.vertices:
			points.append(_point(v))
		for face: Array in part.faces:
			var a := points[face[0]]
			var b := points[face[1]]
			var c := points[face[2]]
			var normal := (b-a).cross(c-a).normalized()
			if normal.dot((a+b+c)/3.0)<0.0:
				normal = -normal
				var tmp := c
				c = b
				b = tmp
			for v: Vector3 in [a,c,b]:
				var relative := centre - origin + v
				var st := Vector2(relative.dot(axis),relative.dot(front))
				if kind==5 or kind==6:
					st = Vector2(v.dot(axis),v.y)/part.half[2]
				surface.set_normal(normal)
				surface.set_uv(st)
				surface.set_uv2(Vector2(kind,relative.y))
				surface.add_vertex(centre + v - pivots[group].position)
			faces += 1
		owned_ids[id] = true
	if faces == 0:
		return false
	for key: String in batches:
		var instance := MeshInstance3D.new()
		instance.name = key
		instance.mesh = batches[key][0].commit()
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		batches[key][1].add_child(instance)
	var sign := Label3D.new()
	sign.text = "INSTRUMENT ROOM"
	sign.font_size = 108
	sign.pixel_size = .00213
	sign.modulate = Color("#ffb873")
	sign.outline_size = 14
	sign.outline_modulate = Color("#231b16")
	sign.transform = Transform3D(Basis(-axis,Vector3.UP,front),origin+front*.097+Vector3.UP*3.83)
	add_child(sign)
	stats = {"ids":owned_ids.size(),"triangles":faces,"clocks":periods,"materials":KINDS.size(),
		"batches":batches.size(),"door_m":room.door_width_m}
	return true


func set_simulation_time(seconds: float) -> void:
	for key: String in periods:
		pivots[key].rotation.y = fmod(seconds,periods[key])*TAU/periods[key]
	material.set_shader_parameter("seconds",seconds)

