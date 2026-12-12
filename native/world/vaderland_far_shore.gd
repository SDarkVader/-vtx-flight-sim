extends RefCounted
## A single distant silhouette mesh beyond the surveyed coastline. Everything
## shares world coordinates with the foreground, including the light ribbons.
## No bodies, lights, height queries, path registrations or navigation nodes.

const MATERIAL := preload("res://world/vaderland_far_shore.gdshader")
const STEPS := 2048
var points := PackedVector3Array()
var uv := PackedVector2Array()
var indices := PackedInt32Array()

func _join(a: Vector3,b: Vector3,c: Vector3,d: Vector3,kind: float,shade: float) -> void:
	var n := points.size()
	points.append(a)
	points.append(b)
	points.append(c)
	points.append(d)
	for i in 4:
		uv.append(Vector2(kind,shade))
	indices.append_array(PackedInt32Array([n,n+1,n+2,n,n+2,n+3]))

func _ridgeline(noise: FastNoiseLite,layer: int) -> void:
	# Work in metres along the divide. A broad watershed sets the peak
	# heights. Shorter spurs can deflect the face, never multiply its height.
	var radius := 16800.0 + 4100.0 * layer
	var heights := PackedFloat32Array()
	var folds := PackedFloat32Array()
	var spurs := PackedFloat32Array()
	var directions := PackedVector3Array()
	for i in STEPS:
		var theta := TAU*i/STEPS
		var out := Vector3(cos(theta),0,sin(theta))
		var arc := Vector2(out.x,out.z)*radius
		var chain := noise.get_noise_2dv(arc*.53)
		var crest := noise.get_noise_2dv(arc*1.29)
		var spur := noise.get_noise_2dv(arc*4.6)
		var north := smoothstep(-.83,.88,out.x-out.z+chain*.37)
		var relief := lerpf(185.,1450.+420.*layer,north)
		var divide := clampf(.88+.46*chain-.34*absf(crest)+.12*crest,.24,1.28)
		heights.append(relief*divide+minf(105.,relief*.12)*spur)
		directions.append(out)
		folds.append(chain)
		spurs.append(spur)
	# Limit successive slopes around the seam as well. Two complete sweeps
	# in each direction close the ring without a vertical edge at station 0.
	var rise := .84*TAU*radius/STEPS
	for k in 2*STEPS:
		var i := k%STEPS
		heights[i] = minf(heights[i],heights[(i+STEPS-1)%STEPS]+rise)
	for k in 2*STEPS:
		var i := STEPS-1-k%STEPS
		heights[i] = minf(heights[i],heights[(i+1)%STEPS]+rise)
	var previous := PackedVector3Array()
	for k in STEPS+1:
		var i := k%STEPS
		var out := directions[i]
		var r := radius+folds[i]*720.
		var h := heights[i]
		var spur := spurs[i]
		var row := PackedVector3Array([
			out*(r-2900.+180.*spur)-Vector3.UP*32.,
			out*(r-1940.+300.*spur)+Vector3.UP*h*(.19+.09*spur),
			out*(r-930.+235.*spur)+Vector3.UP*h*(.60+.11*spur),
			out*r+Vector3.UP*h
		])
		if k:
			for j in 3:
				var along := row[j+1]-previous[j+1]
				var slope := row[j+1]-row[j]
				var normal := along.cross(slope).normalized()
				var exposure := normal.dot(Vector3(-.72,.51,-.47))
				_join(previous[j],row[j],row[j+1],previous[j+1],float(layer),exposure)
		previous = row

# Continuous shore south of the open chart. Use surveyed Meridian building
# profiles for the opposite shore, with the tallest roofs read in silhouette.
func _quay(x: float) -> Vector3:
	return Vector3(x,18.0+6.0*sin(x*.0017),13800.0+220.0*sin(.0013*x)+340.0*sin(.00048*x))

func _sound(obstacles: Array) -> void:
	for i in range(-160,160):
		var a := _quay(i*36.0)
		var b := _quay((i+1)*36.0)
		var inland := Vector3(0,50,1500)
		var toe := Vector3(0,-55,-230)
		_join(a+toe,b+toe,b,a,2,.1)
		_join(a,b,b+inland,a+inland,2,.27)
		_join(a,b,b+Vector3.UP*4.0,a+Vector3.UP*4.0,3,1)
	for site: Dictionary in obstacles:
		var id := str(site.id)
		if not id.begins_with("ward-") or not id.ends_with("-body"):
			continue
		var x := float(site.center[0])
		var z := float(site.center[1])
		var h := float(site.half[2])*2.0
		var w := float(site.half[0])
		if h<24.0 or w<6.0 or absf(x)>3200.0:
			continue
		var axis := x * 1.46
		var centre := _quay(axis)+Vector3(0,-16,clampf(z*.19,120,1160))
		var roof := centre+Vector3.UP*(h+28)
		var side := Vector3.RIGHT*w
		var shade := 0.5+0.5*cos(x*1.71)
		_join(centre-side,centre+side,roof+side,roof-side,4,shade)
		_join(roof-side,roof+side,roof+.70*side+Vector3.UP*7,roof-.80*side+Vector3.UP*7,4,shade)
		if h>146.0:
			var mast := Vector3.RIGHT * 2.8
			_join(roof-mast,roof+mast,roof+mast+Vector3.UP*31,roof-mast+Vector3.UP*31,5,shade)

func build(parent: Node3D,obstacles: Array) -> void:
	var noise := FastNoiseLite.new()
	noise.frequency = 0.000105
	noise.fractal_octaves = 3
	noise.fractal_gain = .38
	for layer in 2:
		noise.seed = 72326 + layer
		_ridgeline(noise,layer)
	_sound(obstacles)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var mat := ShaderMaterial.new()
	mat.shader = MATERIAL
	var node := MeshInstance3D.new()
	node.name = "Outer Sound and receding divides"
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.material_override = mat
	parent.add_child(node)
