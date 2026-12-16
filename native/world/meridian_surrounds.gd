extends RefCounted
## Closed entrance cladding on the surveyed south walls. No new walkable
## interiors or collision surfaces. The threshold follows the path endpoint.
const STEEL := Color(.045,.083,.125,0.)
const TITANIUM := Color(.29,.39,.51,0.)
const GLASS := Color(.014,.052,.082,0.)
const AMBER := Color(1.,.52,.14,.5)
const ICE := Color(.14,.75,1.,.5)
var _parts := SurfaceTool.new()
var _box := BoxMesh.new().get_mesh_arrays()


func _plate(at: Vector3, size: Vector3, tone: Color) -> void:
	_parts.set_color(tone)
	for i in _box[Mesh.ARRAY_INDEX]:
		_parts.set_normal(_box[Mesh.ARRAY_NORMAL][i])
		_parts.add_vertex(at + size * _box[Mesh.ARRAY_VERTEX][i])


func build(layer: Node3D, walls: Array, height_at: Callable) -> int:
	var targets := preload("res://world/meridian_hill_walks.gd").THRESHOLDS
	_parts.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for wall: Dictionary in walls:
		if not targets.has(wall.id):
			continue
		var at: Vector2 = targets[wall.id]
		var south: float = wall.center[1]-wall.half[1]
		if absf(south-at.y) > .07 or absf(at.x-wall.center[0])+2.6 > wall.half[0]:
			continue
		var sill := Vector3(at.x,height_at.call(at),-south)
		var tone := ICE if count%2 else AMBER
		_plate(sill+Vector3(0,1.60,.02),Vector3(4.92,4.30,.12),STEEL)
		for side in [-1.,1.]:
			_plate(sill+Vector3(side*.69,1.38,.096),Vector3(1.29,3.14,.045),GLASS)
			_plate(sill+Vector3(side*.15,1.25,.15),Vector3(.05,1.07,.08),TITANIUM)
			_plate(sill+Vector3(side*.69,.95,.126),Vector3(1.28,.044,.014),tone)
			_plate(sill+Vector3(side*1.48,1.45,.12),Vector3(.13,3.72,.11),TITANIUM)
			_plate(sill+Vector3(side*1.58,1.52,.12),Vector3(.061,3.32,.075),AMBER)
			for i in 4:
				_plate(sill+Vector3(side*(1.77+i*.18),1.52,.125),Vector3(.084,3.85,.136),TITANIUM)
		_plate(sill+Vector3(0,3.39,.153),Vector3(5.14,.49,.294),STEEL)
		_plate(sill+Vector3(0,3.12,.175),Vector3(3.25,.09,.2),AMBER)
		_plate(sill+Vector3(0,3.50,.31),Vector3(4.84,.07,.03),tone)
		count += 1
	if count:
		_parts.index()
		var actor := MeshInstance3D.new()
		actor.name = "North hillside entrance surrounds"
		actor.mesh = _parts.commit()
		actor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var finish := ShaderMaterial.new()
		finish.shader = preload("res://world/meridian_spar.gdshader")
		actor.material_override = finish
		layer.add_child(actor)
	return count
