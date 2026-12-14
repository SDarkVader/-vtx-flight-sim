extends RefCounted
## Form both sides of each shutter from its surveyed strips. Inset into
## the original 114 mm plate so the hinge, tip and meeting edges stay put.

# Per transverse section: fraction across, cut into face (m), finish.
enum { SKIN = 4, SATIN = 8, WALL = 9, SEAL = 10, BRONZE = 11 }
const SECTIONS := [
	[[0.,0.], [.080,0.,WALL], [.116,.013,SATIN], [.202,.028,SEAL],
		[.26,.028,SEAL], [.3,.009,BRONZE], [.59,0.,SKIN], [1.,0.,SKIN]],
	[[0.,0.], [.10,.004,SKIN], [.19,.024,WALL], [.28,.033,SATIN],
		[.78,.033,WALL], [.84,.024,WALL], [.94,.004,SATIN], [1.,0.,SKIN]],
	[[0.,0.], [.55,.008,SKIN], [.71,.019,WALL], [.79,.023,SEAL],
		[.87,.007,SATIN], [.94,.0,WALL], [1.,0.,WALL]]
]

static func _radial(p: Vector3) -> float:
	return p.y*p.y+p.z*p.z

static func _ordered(a: Vector3, b: Vector3) -> bool:
	return a.y*b.z - a.z*b.y > 0.0

static func form(mesh, obstacle: Dictionary, vertices: PackedVector3Array, centre: Vector3,
		pivot: Vector3) -> bool:
	var id := str(obstacle.id)
	if vertices.size()!=8 or not "-leaf-" in id or obstacle.skin!="blade":
		return false
	var band := int(id.get_slice("-",4))
	var strip := int(id.get_slice("-",5))
	if band < 1 or band>5 or strip<0 or strip>2:
		return false
	var mid := (vertices[0].x+vertices[7].x)*.5
	var faces: Array = [[],[]]
	for v in vertices:
		faces[int(v.x>mid)].append(v)
	if faces[0].size()!=4 or faces[1].size()!=4:
		return false
	# Preserve every side and perimeter edge. Shared longitudinal lands
	# converge at the original tip and again at the outboard heel.
	for tri: Array in obstacle.faces:
		var a := vertices[tri[0]]
		var b := vertices[tri[1]]
		var c := vertices[tri[2]]
		if a.x!=b.x or b.x!=c.x:
			mesh.triangle(a,b,c,centre,pivot,WALL)
	var shift := pivot-centre
	for side in 2:
		var pts: Array = faces[side]
		pts.sort_custom(func(a: Vector3,b: Vector3)->bool: return _radial(a+shift)<_radial(b+shift))
		if not _ordered(pts[0]+shift,pts[1]+shift):
			var swap = pts[0]
			pts[0] = pts[1]
			pts[1] = swap
		if not _ordered(pts[2]+shift,pts[3]+shift):
			var swap = pts[2]
			pts[2] = pts[3]
			pts[3] = swap
		var inward := Vector3.RIGHT if side==0 else Vector3.LEFT
		var prev_a := Vector3.ZERO
		var prev_b := Vector3.ZERO
		for row: Array in SECTIONS[strip]:
			var a: Vector3 = pts[0].lerp(pts[1],row[0])
			var b: Vector3 = pts[2].lerp(pts[3],row[0])
			if band>1:
				a += inward*row[1]
			if band<5:
				b += inward*row[1]
			if row.size()>2:
				mesh.triangle(prev_a,prev_b,b,centre,pivot,row[2])
				mesh.triangle(b,a,prev_a,centre,pivot,row[2])
			prev_a = a
			prev_b = b
	return true
