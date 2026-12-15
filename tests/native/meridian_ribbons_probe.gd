extends SceneTree
## Godot --headless --path native --script <this file> -- <pinned R03 world.json>
const Facades := preload("res://world/meridian_facade_geometry.gd")
const PIN := "f605eeb521285c9134e64483f38b579b5c84079bad05d8c9274cbb8ca07e8d8c"
var invalid := 0
var secondary := 0
var triangles := 0
var outside := 0.
var channels := 0


# Read the actual strips out of a tapered test wall. Any unpaired end
# along a curved shoulder, or where two adjacent facets meet, is a gap.
func _joins(heads: PackedVector3Array, tails: PackedVector3Array, anchor: float) -> int:
	var open := 0
	for head in heads:
		var matches := 0
		for tail in tails:
			if head.distance_to(tail) < .001:
				matches += 1
		if matches == 0 and absf(head.y-anchor)<.001:
			open += 1
		elif matches != 1:
			invalid += 1
	return open


func _fixture(count: int, hanging: bool, simple: bool) -> void:
	var frame := Facades.Frontage.new()
	frame.mesh = Facades.Batch.new()
	frame.finish = Color.WHITE
	var centre := Vector3(105.,0.,-2110.)
	for lane in count:
		var x := (lane-count*.5)*6.
		var a := centre+Vector3(x,0.,20.)
		var b := centre+Vector3(x+6.,0.,20.)
		var c := centre+Vector3((x+6.)*.75,40.,15.)
		var d := centre+Vector3(x*.75,40.,15.)
		frame._ribbon(a,b,c,d,centre,.12,lane,count,.90,hanging,hanging,simple)
	var heads := PackedVector3Array()
	var tails := PackedVector3Array()
	var points := frame.mesh.positions
	for i in range(0,points.size(),6):
		var kind := int(frame.mesh.attributes[i*4])
		if kind not in [17,18]:
			continue
		if kind != (17 if hanging else 18) or frame.mesh.normals[i].z <= 0.:
			invalid += 1
		for k in 6:
			var p := points[i+k]-centre
			var depth := (20.-p.y*.125)-p.z
			if absf(depth-(.0 if simple else (20.-p.y*.125)*.12*.075))>.001:
				invalid += 1
		heads.append((points[i]+points[i+2])*.5)
		tails.append((points[i+1]+points[i+4])*.5)
	var anchor := 40. if hanging else 0.
	var expected := 1 if simple else 2
	if _joins(heads,tails,anchor)!=expected or _joins(tails,heads,anchor)!=expected:
		invalid += 1
	if heads.size() < (count+6)*expected:
		invalid += 1
	channels += expected


# These secondary boxes lie outside the detailed tower test, or below
# its height threshold. Exercise the normal parcel and wall selection.
func _ward(item: Dictionary) -> void:
	var district := {"quarter":{"lots":[]},"city_lights":{"enabled":true}}
	var building := {"obstacles":[item],"vaderland":district,"id":"vaderland-33-meridian","displayed_world_sha256":PIN}
	var out := Facades.build(building,920.)
	if out.meshes.size() != 1:
		printerr(item.id, " missing folded wall")
		invalid += 1
		return
	var arrays: Array = out.meshes[0].surface_get_arrays(0)
	var data: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var lamps := 0
	for i in range(0,points.size(),3):
		if int(data[i*4]) in [17,18]:
			lamps += 1
	if lamps == 0:
		return
	secondary += 1
	var half := Facades._to_scene(item.half).abs()
	var centre := Facades._to_scene(item.center)
	for point in points:
		var excess := (point-centre).abs()-half
		outside = maxf(outside,maxf(excess.x,maxf(excess.y,excess.z)))
	for i in range(0,points.size(),3):
		var normal := (points[i+2]-points[i]).cross(points[i+1]-points[i])
		if not normal.is_finite() or normal.length_squared()<1.e-12 or normal.dot(normals[i])<=0.:
			printerr(item.id," invalid triangle ",i)
			invalid += 1
		triangles += 1


func _initialize() -> void:
	for bays: int in [3,5,6,8]:
		for hanging: bool in [false,true]:
			_fixture(bays,hanging,false)
			if bays == 3:
				_fixture(bays,hanging,true)
	var args := OS.get_cmdline_user_args()
	var world: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if world.get("displayed_world_sha256") != PIN:
		quit(2)
		return
	for item: Dictionary in world.obstacles:
		var id: String = item.id
		if not (id.begins_with("ward-") or id.begins_with("courtyard-")):
			continue
		if item.kind != "box" or id.ends_with("-crown") or id.ends_with("-loft"):
			continue
		if minf(item.half[0],item.half[1])<=4. or item.half[2]<=2.:
			continue
		if id.begins_with("ward-") and id.ends_with("-body") and item.half[2]>15. and absf(item.center[0])<335. and 620.<item.center[1] and item.center[1]<3050.:
			continue
		_ward(item)
	print(JSON.stringify({"secondary_wings":secondary,"triangles":triangles,"fixture_channels":channels,
		"max_outside_m":outside,"invalid":invalid}))
	quit(0 if outside < .001 and secondary>0 and invalid==0 else 1)
