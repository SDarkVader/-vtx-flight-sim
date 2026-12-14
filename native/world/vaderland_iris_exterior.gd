extends Node3D
## Visual finish and solver-driven poses for the surveyed Iris architecture.

const Leaves = preload("res://world/vaderland_iris_leaves.gd")
const METAL_SHADER := preload("res://world/vaderland_iris_exterior.gdshader")
const GLASS_SHADER := preload("res://world/vaderland_iris_glazing.gdshader")
const CHANNEL_SHADER := preload("res://world/vaderland_iris_channels.gdshader")
const ALLOY := preload("res://world/facade_textures/meridian-metal.webp")
const OFFICES := preload("res://world/facade_textures/meridian-offices.webp")
const SLATE := preload("res://world/facade_textures/slate-base.webp")
const DAY_SKY := preload("res://world/facade_textures/sky-day.webp")
const NIGHT_SKY := preload("res://world/environment_textures/sky-night.webp")

enum Finish { CASE, EDGE, SOFFIT, BRASS, BLADE, STONE, VAULT, GLASS,
	SATIN, RETURN, GASKET, COPPER, WINDOW, LINING, PLINTH, TREAD, FOLD, RECORDS }
const PORTAL_SKINS := {"blacksteel": Finish.CASE, "crestsilver": Finish.EDGE,
	"crestgold": Finish.BRASS, "blade": Finish.BLADE, "sandstone": Finish.STONE}
# These two folds can be cut by the separate opt-in office renderer.
const OFFICE_FOLDS := ["annex-fold--1-0", "annex-fold--1-1"]

class Geometry:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var uv := PackedVector2Array()
	var finish_uv := PackedVector2Array()

	func triangle(a: Vector3, b: Vector3, c: Vector3, centre: Vector3, offset: Vector3,
			finish: int, tint := Color.WHITE) -> void:
		var normal := (b - a).cross(c - a).normalized()
		if normal.length_squared() < 0.01:
			return
		var ordered := [a, c, b] # clockwise winding, with the original outward normal
		var along := PackedFloat32Array()
		for p: Vector3 in ordered:
			var polar := p + offset - centre
			along.append(atan2(polar.y, -polar.z))
		var wrap := maxf(along[0], maxf(along[1], along[2])) - minf(along[0], minf(along[1], along[2])) > PI
		for i in range(ordered.size()):
			var p: Vector3 = ordered[i]
			var relative := p + offset - centre
			var angle := along[i] + (TAU if wrap and along[i] < 0.0 else 0.0)
			vertices.append(p)
			normals.append(normal)
			colours.append(tint)
			uv.append(Vector2(angle * 6.0 / PI,
				(relative.x + Vector2(relative.y, relative.z).length() * 0.38) * 0.88))
			finish_uv.append(Vector2(finish, 0.0))

	# Survey sectors are closed solids. At a shared return two opposite
	# triangles often cover exactly the same plane. Keep one double-sided
	# skin on these seams, without touching any moving assembly or collider.
	func remove_shared_faces() -> int:
		var seen := {}
		var write := 0
		for i in range(0,vertices.size(),3):
			# Local-to-world float conversion can differ at the last bit.
			# Quantize the comparison key only. Preserve actual coordinates.
			var key := [Vector3i((vertices[i]*500.0).round()),Vector3i((vertices[i+1]*500.0).round()),
				Vector3i((vertices[i+2]*500.0).round())]
			key.sort()
			if seen.has(key):
				continue
			seen[key] = true
			if write != i:
				for j in 3:
					vertices[write+j] = vertices[i+j]
					normals[write+j] = normals[i+j]
					colours[write+j] = colours[i+j]
					uv[write+j] = uv[i+j]
					finish_uv[write+j] = finish_uv[i+j]
			write += 3
		var removed := (vertices.size()-write)/3
		vertices.resize(write)
		normals.resize(write)
		colours.resize(write)
		uv.resize(write)
		finish_uv.resize(write)
		return removed

	func mesh(material: Material) -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colours
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = finish_uv
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(0, material)
		return result

# Turned section in radius / axial stand-off from the corresponding door
# datum. The rotating back runs clear of the fixed spindle bolt faces. The
# rake skews the shoes only, the two bearing lands remain truly circular.
class Race:
	var batch := Geometry.new()
	var side: float
	var portal: Vector3

	func point(radius: float, depth: float, angle: float) -> Vector3:
		return portal + Vector3(side * depth, radius * sin(angle), -radius * cos(angle))

	func tri(a: Vector3, b: Vector3, c: Vector3, finish: int) -> void:
		batch.triangle(a, b, c, Vector3.ZERO, Vector3.ZERO, finish)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, finish: int) -> void:
		tri(a, b, c, finish)
		tri(c, d, a, finish)

	func course(profile: Array, start: float, end: float, divisions: int, shoe := false) -> void:
		var previous := PackedVector3Array()
		for i in range(divisions + 1):
			var ring := PackedVector3Array()
			var at := lerpf(start, end, float(i) / divisions)
			for row: Array in profile:
				var radius: float = row[0]
				var angle := at + (0.057 * (radius - 13.21) if shoe else 0.0)
				ring.append(point(radius, row[1], angle))
			for j in range(1, ring.size()):
				if i > 0:
					quad(previous[j-1], previous[j], ring[j], ring[j-1], profile[j][2])
			if shoe and (i == 0 or i == divisions):
				for j in range(2, ring.size()):
					tri(ring[0], ring[j-1], ring[j], Finish.RETURN)
			previous = ring

	# Captive countersunk socket. Keep the dark socket behind the machined head.
	func socket(angle: float, depth: float) -> void:
		var centre := point(13.21, depth, angle)
		var along := Vector3(0, cos(angle), sin(angle))
		var radial := Vector3(0, sin(angle), -cos(angle))
		var axis := Vector3.RIGHT * side
		var previous := PackedVector3Array()
		for i in 7:
			var a := TAU * i / 6.0
			var arm := radial * cos(a) + along * sin(a)
			var corners := PackedVector3Array([centre + arm * 0.116,
				centre + arm * 0.084 + axis * 0.037,
				centre + arm * 0.041 + axis * 0.037,
				centre + arm * 0.037 + axis * 0.006])
			if i > 0:
				for j in range(1, 4):
					quad(previous[j-1], previous[j], corners[j], corners[j-1],
						Finish.SATIN if j == 2 else Finish.RETURN)
				tri(centre + axis * 0.006, previous[3], corners[3], Finish.GASKET)
			previous = corners

	func build(door: Dictionary, centre: Vector3) -> void:
		portal = Vector3(door.center[0], door.center[2], -door.center[1]) - centre
		side = -1.0 if door.id == "west" else 1.0
		# Section of the full carriage. The 13.90 m cyan lens sits between
		# two polished shoulders. The 12.38 m amber channel remains inboard.
		course([
			[12.64,1.175], [12.61,1.24,Finish.RETURN], [12.61,1.53,Finish.RETURN],
			[12.68,1.62,Finish.SATIN], [12.79,1.62,Finish.SATIN],
			[12.83,1.53,Finish.RETURN], [12.83,1.32,Finish.GASKET],
			[13.64,1.32,Finish.GASKET], [13.68,1.53,Finish.RETURN],
			[13.74,1.54,Finish.SATIN], [13.77,1.36,Finish.RETURN],
			[14.03,1.36,Finish.GASKET], [14.06,1.52,Finish.RETURN],
			[14.14,1.52,Finish.SATIN], [14.23,1.37,Finish.RETURN],
			[14.23,1.175,Finish.GASKET], [12.64,1.175,Finish.RETURN]
		], 0.0, TAU, 144)
		# Unequal shoe spans and the long split bronze maintenance index
		# remain recognisable through a partial turn. The exposed joint
		# pockets let the viewer see depth even on the unlit side.
		var spans := [4,2,2,3,1,1,3,2,2,2,3,3,1,1,2]
		var pitch := TAU / 32.0
		var cursor := 0.92
		for i in spans.size():
			var start := cursor + 0.009
			cursor += pitch * spans[i]
			var end := cursor - 0.009
			var level := 1.93 if i == 0 else 1.79 if spans[i] >= 3 else 1.67
			var face := Finish.COPPER if i == 0 or i == 9 else Finish.SATIN
			if i in [1, 4, 5, 8, 12]:
				face = Finish.RETURN
			course([
				[12.864,1.31], [12.864,level-0.115,Finish.RETURN],
				[12.963,level-0.018,Finish.SATIN], [13.073,level,face],
				[13.365,level,face], [13.493,level-0.044,face],
				[13.588,level-0.15,Finish.RETURN], [13.588,1.31,Finish.RETURN]
			], start, end, spans[i] * 5, true)
			socket(start + 0.042, level)
			socket(end - 0.042, level)
			if spans[i] >= 2:
				# Recessed elongated bearing seal with a bright leading facet.
				course([[13.121,level+0.004], [13.143,level+0.019,Finish.SATIN],
					[13.278,level+0.019,Finish.GASKET], [13.303,level+0.004,Finish.RETURN]],
					start+0.108, end-0.108, spans[i] * 4, true)

# Formed sections replace the outer plane of the survey solids. Depth
# always runs inwards, including under the oblique arch and stair lintel.
class Pressings:
	var batch: Geometry
	var centre: Vector3
	var axis: Vector3
	var outside: Vector3
	var origin: Vector3
	var low: float
	var high_left: float
	var high_right: float
	var start: float
	var end: float
	var lights := 0
	var arches := 0
	var covers := 0
	var returns := 0
	var records_panes := 0

	func _init(shell: Geometry, datum: Vector3) -> void:
		batch = shell
		centre = datum

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, finish: int) -> void:
		batch.triangle(a, b, c, centre, Vector3.ZERO, finish)
		batch.triangle(a, c, d, centre, Vector3.ZERO, finish)

	func top(u: float) -> float:
		return lerpf(high_left, high_right, (u-start)/(end-start))

	func point(u: float, height: float, recess: float) -> Vector3:
		return origin + axis*u + Vector3.UP*height - outside*recess

	func rail(left: float, right: float, h0: float, h1: float, inset0: float, inset1: float, finish: int) -> void:
		if h0 >= maxf(top(left), top(right)) or h1 < low:
			return
		var a := clampf(h0,low,top(left))
		var b := clampf(h0,low,top(right))
		var c := clampf(h1,low,top(right))
		var d := clampf(h1,low,top(left))
		quad(point(left,a,inset0),point(right,b,inset0),point(right,c,inset1),point(left,d,inset1),finish)

	func stile(u: float, width: float, depth: float, finish: int) -> void:
		var l := u - width
		var r := u + width
		quad(point(l,low,depth),point(l,top(l),depth),point(l,top(l),0.0),point(l,low,0.0),Finish.RETURN)
		rail(l,r,low,maxf(high_left,high_right),0.0,0.0,finish)
		quad(point(r,low,depth),point(r,top(r),depth),point(r,top(r),0.0),point(r,low,0.0),Finish.RETURN)

	# Form one folded stair skin from the surveyed boxes. Omit only buried
	# faces (consecutive cast steps overlap by 2 mm). The side stringers
	# follow the actual run and rise, with every fold inside the cheeks.
	func stair(steps: Array[AABB]) -> void:
		steps.sort_custom(func(a: AABB,b: AABB) -> bool: return a.position.x<b.position.x)
		for i in steps.size():
			var box := steps[i]
			var landing := i+1==steps.size()
			var x := box.position.x
			var rear := box.end.x if landing else steps[i+1].position.x
			var height := box.end.y
			var foot := box.position.y
			var from := steps[i-1].end.y if i else foot
			var z := box.position.z
			var span := Vector3.BACK*box.size.z
			# The surveyed stair stops 159 mm before the gallery slab.
			# Keep its physical end and original 10.8 m level.
			var tread := [[x,from],[x,height-0.057,Finish.TREAD],
				[x,height-0.032,Finish.GASKET],[x,height-0.016,Finish.RETURN],
				[x+0.017,height,Finish.SATIN],[x+0.062,height,Finish.COPPER]]
			if landing:
				tread.append_array([[rear-0.09,height,Finish.LINING],
					[rear-0.062,height,Finish.COPPER],[rear,height,Finish.SATIN]])
			else:
				tread.append([rear,height,Finish.TREAD])
			var previous := Vector3(x,from,z)
			for j in range(1,tread.size()):
				var p := Vector3(tread[j][0],tread[j][1],z)
				quad(previous,p,p+span,previous+span,tread[j][2])
				previous = p
			for side: float in [-1.0,1.0]:
				var edge := box.get_center().z+side*box.size.z*0.5
				var toe := Vector3(x,from,edge)
				for j in range(2,tread.size()):
					batch.triangle(toe,Vector3(tread[j-1][0],tread[j-1][1],edge),
						Vector3(tread[j][0],tread[j][1],edge),centre,Vector3.ZERO,Finish.RETURN)
				var previous_row := PackedVector3Array()
				for station: float in [0.0,1.0]:
					var slope := lerpf(from,height,station)
					var skirt := minf(0.48,slope-0.64)
					var row := PackedVector3Array()
					var profile := [[slope,0.0],[slope-0.078,0.0,Finish.SATIN],
						[slope-0.12,0.071,Finish.RETURN],[slope-0.24,0.071,Finish.GASKET],
						[slope-0.31,0.008,Finish.COPPER],[slope-0.43,0.008,Finish.LINING],
						[slope-0.49,0.096,Finish.RETURN],[skirt,0.096,Finish.PLINTH],
						[skirt-0.09,0.012,Finish.SATIN],[foot,0.012,Finish.PLINTH]]
					for corner: Array in profile:
						row.append(Vector3(lerpf(x,rear,station),maxf(foot,corner[0]),edge-side*float(corner[1])))
					if not previous_row.is_empty():
						for j in range(1,row.size()):
							quad(previous_row[j-1],previous_row[j],row[j],row[j-1],profile[j][2])
					if landing and station==1.0:
						for j in range(1,row.size()):
							var a := row[j-1]
							var b := row[j]
							quad(a,b,Vector3(rear,b.y,box.get_center().z),
								Vector3(rear,a.y,box.get_center().z),Finish.RETURN)
					previous_row = row

	# Recessed soffit and door head above the west stair. All material
	# stays above the surveyed lintel level and inside its original depth.
	func stair_head(thickness: float) -> void:
		rail(start,end,low,low+0.09,0.018,0.018,Finish.RETURN)
		rail(start,end,low+0.09,low+0.16,0.018,0.083,Finish.SATIN)
		rail(start,end,low+0.16,low+0.28,0.083,0.083,Finish.GASKET)
		rail(start,end,low+0.28,low+0.35,0.083,0.268,Finish.COPPER)
		var previous := Vector3.ZERO
		for corner: Array in [[0.0,0.0],[0.10,0.0,Finish.RETURN],
			[0.18,0.053,Finish.SATIN],[0.36,0.053,Finish.GASKET],
			[0.42,0.0,Finish.COPPER],[thickness,0.0,Finish.RETURN]]:
			var at := point(start,low+float(corner[1]),corner[0])
			var run := axis*(end-start)
			if corner.size()==3:
				quad(previous,previous+run,at+run,at,corner[2])
			previous = at

	# A real furnished room and an inspection route sit behind this one
	# upper window. Fit single sheets inside the surveyed returns so the
	# original desk, people and light remain visible through the glazing.
	func records(v: PackedVector3Array, glazing: Geometry) -> void:
		var bounds := AABB(v[0],Vector3.ZERO)
		for p in v:
			bounds = bounds.expand(p)
		axis = Vector3.RIGHT
		outside = Vector3.BACK
		origin = outside*bounds.end.z
		start = bounds.position.x
		end = bounds.end.x
		low = bounds.position.y
		high_left = bounds.end.y
		high_right = high_left
		var depth := bounds.size.z
		var sheet := depth*0.69
		var sill := low+0.67
		var head := high_left-0.23
		# The stepped sill conceals the intersection with the folded eave.
		rail(start,end,low,sill-0.19,0.035,0.035,Finish.LINING)
		rail(start,end,sill-0.19,sill-0.09,0.035,0.0,Finish.RETURN)
		rail(start,end,sill-0.09,sill,0.0,depth,Finish.SATIN)
		rail(start,end,head,head+0.07,depth,0.023,Finish.RETURN)
		rail(start,end,head+0.07,high_left,0.023,0.023,Finish.LINING)
		var bays := maxi(2,roundi((end-start)/2.36))
		var pitch := (end-start)/bays
		for i in range(bays+1):
			var station := start+pitch*i
			var reveal := 0.09 if i%4==0 else 0.048
			var a := clampf(station,start+reveal,end-reveal)
			stile(a,reveal,depth,Finish.RETURN)
			if i == bays:
				continue
			var next_reveal := 0.09 if (i+1)%4==0 else 0.048
			var b := clampf(station+pitch,start+next_reveal,end-next_reveal)
			var left := point(a+reveal,sill,sheet)
			var right := point(b-next_reveal,sill,sheet)
			var up := Vector3.UP*(head-sill)
			glazing.triangle(left,right,right+up,centre,Vector3.ZERO,Finish.RECORDS)
			glazing.triangle(left,right+up,left+up,centre,Vector3.ZERO,Finish.RECORDS)
		records_panes += bays

	# The podium and the two wing ends are separate castings. Match the
	# ledges and shoe collars on both sides of the existing clearance,
	# without putting a new wall across it. Keep the entire top bearing.
	func podium(v: PackedVector3Array) -> void:
		var box := AABB(v[0],Vector3.ZERO)
		for p in v:
			box = box.expand(p)
		var dx := Vector3.RIGHT*box.size.x
		var dz := Vector3.BACK*box.size.z
		for h: float in [box.position.y,box.end.y]:
			var a := Vector3(box.position.x,h,box.position.z)
			quad(a,a+dx,a+dx+dz,a+dz,Finish.PLINTH)
		for z: float in [box.position.z,box.end.z]:
			var a := Vector3(box.position.x,box.position.y,z)
			var up := Vector3.UP*box.size.y
			quad(a,a+dx,a+dx+up,a+up,Finish.PLINTH)
		axis = Vector3.BACK
		low = box.position.y
		high_left = box.end.y
		high_right = high_left
		for x: float in [box.position.x,box.end.x]:
			origin = Vector3.RIGHT*x
			outside = Vector3.RIGHT*signf(x-centre.x)
			start = box.position.z
			end = box.end.z
			var course := [[low,0.0],[0.36,0.0,Finish.PLINTH],
				[0.46,0.079,Finish.SATIN],[0.61,0.079,Finish.GASKET],
				[0.69,0.029,Finish.RETURN],[2.22,0.133,Finish.PLINTH],
				[2.32,0.157,Finish.GASKET],[2.41,0.0,Finish.RETURN],
				[2.48,0.0,Finish.COPPER],[box.end.y,0.0,Finish.RETURN]]
			for j in range(1,course.size()):
				var lower: Array = course[j-1]
				var upper: Array = course[j]
				rail(start,end,lower[0],upper[0],lower[1],upper[1],upper[2])
				for edge: float in [start,end]:
					quad(point(edge,lower[0],0.0),point(edge,upper[0],0.0),
						point(edge,upper[0],upper[1]),point(edge,lower[0],lower[1]),Finish.RETURN)

	# The four inner returns used to stop on straight lines at 12.5 m,
	# hiding parts of the bearing when viewed from either approach. Sweep
	# the jamb around the 14.23 m carriage with a rolled transition back
	# into the original footing and sloping roof at each surveyed end.
	func curved_return(thickness: float) -> void:
		var direction := signf((start+end)*0.5-centre.z)
		var inside := start if direction>0.0 else end
		var outer := end if direction>0.0 else start
		var head := top(inside)
		var shoulder := top(outer)
		var height := head-low
		var spring := absf(inside-centre.z)
		var profile := [
			[0.00,1.00],[0.00,0.56,Finish.RETURN],[0.036,0.22,Finish.SATIN],
			[0.086,0.04,Finish.SATIN],[0.175,0.04,Finish.RETURN],
			[0.203,0.21,Finish.COPPER],[0.232,0.55,Finish.GASKET],
			[0.406,0.55,Finish.GASKET],[0.479,0.07,Finish.RETURN],
			[0.596,0.00,Finish.LINING],[0.774,0.00,Finish.LINING],
			[0.862,0.23,Finish.RETURN],[0.949,0.23,Finish.RETURN],
			[0.984,0.04,Finish.SATIN],[1.00,0.04,Finish.RETURN],
			[1.00,1.00,Finish.RETURN],[0.00,1.00,Finish.LINING],
		]
		var previous := PackedVector3Array()
		var levels: Array[float] = [low,0.36,0.46,0.61,0.69,1.04,1.21,
			2.22,2.32,2.41,2.48,2.64,shoulder,head]
		var sections := ceili(height/0.35)
		for i in range(1,sections):
			var h := low+height*i/sections
			if h>2.69:
				levels.append(h)
		levels.sort()
		for h in levels:
			var delta := h-centre.y
			var arc := sqrt(maxf(0.0,14.38*14.38-delta*delta))
			var shoulder_roll := maxf(0.0,0.26-absf(arc-spring))
			var clear := maxf(arc,spring)+shoulder_roll*shoulder_roll/1.04
			var edge := lerpf(outer,inside,clampf((h-shoulder)/(head-shoulder),0.0,1.0))
			var width := maxf(0.0,absf(edge-centre.z)-clear)
			var row := PackedVector3Array()
			# The two load flanges splay into a deep stone shoe below the
			# podium line. Roll a bronze band under the upper bearing seat.
			var spread := 1.0-smoothstep(0.69,4.35,h)
			var seat := 0.0
			if h<=0.36 or (h>=2.41 and h<=2.48):
				seat = 1.0
			elif h<=0.61 or (h>=2.22 and h<2.41):
				seat = 0.37
			for section: Array in profile:
				var u := float(section[0])
				var flare := lerpf(u, u*u*(3.0-2.0*u),spread*0.64)
				var offset := clear + width*flare
				var relief := float(section[1])
				if relief < 1.0:
					relief = lerpf(relief,0.031+0.32*relief,spread)
					relief = lerpf(relief,0.012+0.075*relief,seat)
					if h==0.46 or h==0.61 or h==2.32:
						relief += 0.17
				row.append(point(centre.z+direction*offset,h,thickness*relief))
			if previous.is_empty():
				for j in range(2,row.size()-1):
					batch.triangle(row[0],row[j-1],row[j],centre,Vector3.ZERO,Finish.PLINTH)
			else:
				for j in range(1,row.size()):
					var finish: int = profile[j][2]
					if h<=0.36 or (h>0.69 and h<=2.22 and j>=5 and j<=11):
						finish = Finish.PLINTH
					elif h==0.46 or h==2.41:
						finish = Finish.SATIN
					elif h==0.61 or h==2.32:
						finish = Finish.GASKET
					elif h==2.48:
						finish = Finish.COPPER
					elif h==0.69 or h==2.64:
						finish = Finish.RETURN
					quad(previous[j-1],previous[j],row[j],row[j-1],finish)
			previous = row
		returns += 1

	# Each sloped end wall is bounded by two actual eave stations. Divide
	# that run into glazed lights. Courses share one vertical datum across
	# both facades, with the missing bay over the records stair left open.
	func windows(v: PackedVector3Array, end_wall: bool) -> void:
		axis = Vector3.BACK if end_wall else Vector3.RIGHT
		outside = Vector3.RIGHT if end_wall else Vector3.BACK
		if (v[0]-centre).dot(outside)<0.0:
			outside = -outside
		var bounds := AABB(v[0], Vector3.ZERO)
		for p in v:
			bounds = bounds.expand(p)
		var thickness := absf(bounds.size.dot(outside))
		origin = outside * (bounds.get_center().dot(outside) + 0.5*thickness)
		start = bounds.position.dot(axis)
		end = bounds.end.dot(axis)
		low = bounds.position.y
		high_left = low
		high_right = low
		for p in v:
			if absf(p.dot(axis)-start) < 0.001:
				high_left = maxf(high_left,p.y)
			else:
				high_right = maxf(high_right,p.y)
		if end_wall and minf(absf(start-centre.z),absf(end-centre.z)) < 13.0:
			curved_return(thickness)
			return
		var count := maxi(1,roundi((end-start)/2.36))
		var step := (end-start)/count
		var topmost := maxf(high_left, high_right)
		# Deep jamb returns at the actual ends, not through gaps in the frontage.
		for edge: float in [start,end]:
			quad(point(edge,low,0.0),point(edge,low,thickness),
				point(edge,top(edge),thickness),point(edge,top(edge),0.0),Finish.RETURN)
		if end_wall and low>0.0:
			stair_head(thickness)
		else:
			quad(point(start,low,0.0),point(end,low,0.0),
				point(end,low,thickness),point(start,low,thickness),Finish.RETURN)
		quad(point(start,high_left,0.0),point(end,high_right,0.0),
			point(end,high_right,thickness),point(start,high_left,thickness),Finish.RETURN)
		rail(start,end,low,topmost,thickness,thickness,Finish.LINING)
		for i in count:
			var l := start + step*i
			var r := l + step
			var first := batch.vertices.size()
			rail(l,r,low,topmost,0.268,0.268,Finish.WINDOW)
			# Room coordinates are local to each light, never interpolated
			# across the triangular corner or discontinuous across an eave.
			for j in range(first,batch.vertices.size()):
				var vertex := batch.vertices[j]
				batch.uv[j] = Vector2((vertex.dot(axis)-l)/step,(vertex.y-0.62)/3.30)
				batch.finish_uv[j] = Vector2(Finish.WINDOW,l-centre.dot(axis))
			lights += 1
			if i>0:
				stile(l,0.082,0.268,Finish.RETURN)
				stile(l+0.105,0.023,0.268,Finish.SATIN)
		stile(start+0.087,0.086,0.268,Finish.RETURN)
		stile(end-0.087,0.086,0.268,Finish.RETURN)
		if low < 0.0:
			rail(start,end,low,0.42,0.012,0.012,Finish.PLINTH)
			rail(start,end,0.42,0.53,0.012,0.136,Finish.SATIN)
			rail(start,end,0.53,0.68,0.136,0.136,Finish.GASKET)
			rail(start,end,0.68,0.73,0.136,0.27,Finish.RETURN)
		for floor_index in range(1,ceili((topmost-0.62)/3.30)+1):
			var h := 0.62 + 3.30*floor_index
			rail(start,end,h-0.28,h-0.18,0.27,0.055,Finish.GASKET)
			rail(start,end,h-0.18,h+0.10,0.055,0.055,Finish.LINING)
			rail(start,end,h+0.10,h+0.16,0.055,0.096,Finish.SATIN)
			rail(start,end,h+0.16,h+0.22,0.096,0.27,Finish.RETURN)
		# Continuous slanted head flashing. Close its underside in shadow.
		quad(point(start,high_left,0.035),point(end,high_right,0.035),
			point(end,high_right-0.32,0.035),point(start,high_left-0.32,0.035),Finish.LINING)
		quad(point(start,high_left-0.32,0.035),point(end,high_right-0.32,0.035),
			point(end,high_right-0.40,0.27),point(start,high_left-0.40,0.27),Finish.RETURN)

	# Run a constant formed profile along each original quadrilateral. For
	# the silver arch the section spans the narrow edge. For the stationary
	# casing it follows the radius from the brass seal to the outer rim.
	func section(vertices: PackedVector3Array, faces: Array, arch: bool, service: bool) -> void:
		var outward := Vector3.RIGHT * signf(vertices[0].x-centre.x)
		var ids := range(vertices.size())
		ids.sort_custom(func(a: int,b: int) -> bool: return vertices[a].dot(outward)>vertices[b].dot(outward))
		var face := ids.slice(0,4)
		var outside_finish := Finish.EDGE if arch else Finish.CASE
		for f: Array in faces:
			if f[0] in face and f[1] in face and f[2] in face:
				continue
			batch.triangle(vertices[f[0]],vertices[f[1]],vertices[f[2]],centre,Vector3.ZERO,outside_finish)
		var pts: Array[Vector3] = []
		for id: int in face:
			pts.append(vertices[id])
		pts.sort_custom(func(a: Vector3,b: Vector3) -> bool: return (a-centre).length_squared()<(b-centre).length_squared())
		if arch:
			# Closest transverse partner of the inner corner, then the
			# corresponding pair at the other end of this arch segment.
			var first := pts[0]
			pts.sort_custom(func(a: Vector3,b: Vector3) -> bool: return a.distance_squared_to(first)<b.distance_squared_to(first))
			if (pts[2]-centre).length_squared()>(pts[3]-centre).length_squared():
				var swap := pts[2]
				pts[2] = pts[3]
				pts[3] = swap
			arches += 1
		else:
			var left := pts[0]
			var right := pts[1]
			var j := 2 if left.distance_squared_to(pts[2])<left.distance_squared_to(pts[3]) else 3
			var outer_left := pts[j]
			var outer_right := pts[5-j]
			pts[1] = outer_left
			pts[2] = right
			pts[3] = outer_right
			covers += 1
		var profile := [
			[0.0,0.0], [0.12,0.0,Finish.SATIN], [0.275,0.16,Finish.RETURN],
			[0.35,0.18,Finish.COPPER], [0.67,0.18,Finish.GASKET],
			[0.76,0.07,Finish.RETURN], [0.86,0.0,Finish.SATIN], [1.0,0.0,Finish.EDGE],
		] if arch else [
			[0.0,0.0], [0.315,0.0,Finish.CASE], [0.345,0.065,Finish.RETURN],
			[0.384,0.065,Finish.GASKET], [0.404,0.0,Finish.SATIN],
			[0.475,0.0,Finish.RETURN], [0.495,0.083,Finish.GASKET],
			[0.81,0.083,Finish.RETURN if service else Finish.LINING],
			[0.832,0.016,Finish.SATIN], [0.86,0.016,Finish.RETURN],
			[0.875,0.0,Finish.GASKET], [1.0,0.0,Finish.CASE],
		]
		var previous := PackedVector3Array()
		for seam: Array in [[0.0,0.0], [0.026,0.032], [0.974,0.032], [1.0,0.0]]:
			var row := PackedVector3Array()
			for edge: Array in profile:
				var p := pts[0].lerp(pts[1],edge[0])
				var q := pts[2].lerp(pts[3],edge[0])
				var inset: float = edge[1] + (seam[1] if edge[0]>0.0 and edge[0]<1.0 else 0.0)
				row.append(p.lerp(q,seam[0])-outward*inset)
			if not previous.is_empty():
				for i in range(1,row.size()):
					quad(previous[i-1],previous[i],row[i],row[i-1],
						profile[i][2] if seam[0]==0.974 else Finish.RETURN)
			previous = row

class DoorFrame:
	var pivot: Node3D
	var door: String
	var travel_rad: float
	var geometry := Geometry.new()

var metal_finish: ShaderMaterial
var owned_ids: Dictionary = {}
var stats: Dictionary = {}
var _frames: Dictionary = {}
var _channel_rotor: Node3D


static func _to_scene(point: Array) -> Vector3:
	return Vector3(float(point[0]), float(point[2]), -float(point[1]))


static func _finish(obstacle: Dictionary) -> int:
	var id := str(obstacle.get("id", ""))
	var skin := str(obstacle.get("skin", ""))
	if obstacle.get("kind") != "mesh" or obstacle.get("source_visual", false):
		return -1
	if id.begins_with("iris-west-") or id.begins_with("iris-east-"):
		return int(PORTAL_SKINS.get(skin, -1))
	if obstacle.has("motion"):
		return -1
	if id.begins_with("entrance-ribbon-") and skin == "crestsilver":
		return Finish.EDGE
	if id.begins_with("entrance-soffit-") and skin == "vault":
		return Finish.SOFFIT
	if id.begins_with("entrance-spandrel-") and skin == "blacksteel":
		return Finish.CASE
	if id.begins_with("records-stair-") and skin == "sandstone":
		return Finish.TREAD
	if id=="office-podium" and skin=="basalt":
		return Finish.PLINTH
	if (id.begins_with("annex-end-") or id == "records-stair-lintel") and skin == "wingglass":
		return Finish.WINDOW
	if id.begins_with("annex-frontage-") and skin == "officeglass":
		return Finish.WINDOW
	if id == "records-glass--349.2" and skin == "officeglass":
		return Finish.RECORDS
	if id.begins_with("barrel-"):
		return Finish.GLASS if skin == "barrelglass" else Finish.VAULT
	if id.begins_with("annex-fold-") and skin == "vault" and id not in OFFICE_FOLDS:
		return Finish.FOLD
	return -1


func build(world: Dictionary, night: float) -> bool:
	if not owned_ids.is_empty():
		return false
	var scene_data: Dictionary = world.get("vaderland", {})
	var annex: Dictionary = scene_data.get("operations", {}).get("annex", {})
	var origin: Array = annex.get("center", [])
	var doors: Array = annex.get("doors", [])
	if origin.size() != 3 or doors.size() != 2:
		return false
	var centre := _to_scene(origin)
	var metal := _material(METAL_SHADER, centre, doors, night)
	metal_finish = metal
	metal.set_shader_parameter("alloy", ALLOY)
	metal.set_shader_parameter("offices", OFFICES)
	metal.set_shader_parameter("slate", SLATE)
	var glazing := _material(GLASS_SHADER, centre, doors, night)
	var shell := Geometry.new()
	var glass := Geometry.new()
	var press := Pressings.new(shell,centre)
	var steps: Array[AABB] = []
	for obstacle: Dictionary in world.get("obstacles", []):
		var finish := _finish(obstacle)
		if finish < 0:
			continue
		var motion: Dictionary = obstacle.get("motion", {})
		var frame: DoorFrame = _door_frame(motion) if not motion.is_empty() else null
		if not motion.is_empty() and frame == null:
			continue
		var offset := frame.pivot.position if frame != null else Vector3.ZERO
		var position := _to_scene(obstacle["center"]) - offset
		var vertices := PackedVector3Array()
		for p: Array in obstacle["vertices"]:
			vertices.append(position + _to_scene(p))
		var id: String = obstacle.id
		var arch := id.begins_with("entrance-ribbon-")
		if finish == Finish.PLINTH:
			press.podium(vertices)
			owned_ids[id] = true
			continue
		if finish == Finish.TREAD:
			var bounds := AABB(vertices[0],Vector3.ZERO)
			for vertex in vertices:
				bounds = bounds.expand(vertex)
			steps.append(bounds)
			owned_ids[id] = true
			continue
		if finish == Finish.RECORDS:
			press.records(vertices,glass)
			owned_ids[id] = true
			continue
		if finish == Finish.WINDOW:
			press.windows(vertices,not id.begins_with("annex-frontage-"))
			owned_ids[id] = true
			continue
		if vertices.size()==8 and (arch or (finish==Finish.CASE and "-face-" in id)):
			press.section(vertices,obstacle.faces,arch,int(id.get_slice("-",3))%7==0)
			owned_ids[id] = true
			continue
		var batch := glass if finish == Finish.GLASS else shell
		if frame != null:
			batch = frame.geometry
			if Leaves.form(batch,obstacle,vertices,centre,offset):
				owned_ids[id] = true
				continue
		for face: Array in obstacle["faces"]:
			batch.triangle(vertices[face[0]], vertices[face[1]], vertices[face[2]], centre, offset, finish)
		owned_ids[obstacle["id"]] = true
	if shell.vertices.is_empty():
		return false

	press.stair(steps)
	var shared_faces := shell.remove_shared_faces()
	name = "Surveyed Iris exterior and door poses"
	_attach(shell, metal, "Iris graphite shell and formed ribs", self)
	_attach(glass, glazing, "Iris surveyed barrel glazing", self)
	var trim_faces := 0
	# The original trim strips are moving optical details, each on its own authored hinge.
	for trim: Dictionary in scene_data.get("frontage", {}).get("trims", []):
		var motion: Dictionary = trim.get("motion", {})
		var frame: DoorFrame = _frames.get(motion.get("name", ""))
		if frame == null:
			continue
		var offset := frame.pivot.position
		var edge: Array = trim.get("edge", [])
		for i in range(1, edge.size()):
			var a := _to_scene(edge[i - 1][0]) - offset
			var b := _to_scene(edge[i - 1][1]) - offset
			var c := _to_scene(edge[i][1]) - offset
			var d := _to_scene(edge[i][0]) - offset
			frame.geometry.triangle(a, b, c, centre, offset, Finish.BRASS)
			frame.geometry.triangle(a, c, d, centre, offset, Finish.BRASS)
			trim_faces += 2

	var moving_faces := 0
	for frame: DoorFrame in _frames.values():
		_attach(frame.geometry, metal, "Surveyed door alloy and trim", frame.pivot)
		moving_faces += frame.geometry.vertices.size() / 3
	var channels := _channels(doors, centre)
	var lenses := ShaderMaterial.new()
	lenses.shader = CHANNEL_SHADER
	lenses.set_shader_parameter("night_amount", night)
	# Optical rings carry the same phase as the rotating department inside.
	# The case and the two independent, solver-driven door mechanisms stay fixed to the site.
	_channel_rotor = Node3D.new()
	_channel_rotor.name = "Office axle"
	_channel_rotor.position = centre
	add_child(_channel_rotor)
	var race := Race.new()
	for door: Dictionary in doors:
		race.build(door, centre)
	_attach(race.batch, metal, "Iris turned bearings and swept shoes", _channel_rotor)
	_attach(channels, lenses, "Iris amber and cyan surveyed channels", _channel_rotor)
	stats = {
		"surveyed_ids": owned_ids.size(), "door_movers": _frames.size(),
		"shell_triangles": shell.vertices.size() / 3, "glazing_triangles": glass.vertices.size() / 3,
		"moving_triangles": moving_faces, "moving_trim_triangles": trim_faces,
		"channel_triangles": channels.vertices.size() / 3,
		"race_triangles": race.batch.vertices.size() / 3,
		"window_bays": press.lights, "ribbon_sections": press.arches, "case_sections": press.covers,
		"curved_returns": press.returns, "shared_faces_removed": shared_faces,
		"records_panes": press.records_panes, "records_steps": steps.size(),
	}
	return true


func set_office_angle(angle: float) -> void:
	if _channel_rotor != null and is_finite(angle):
		_channel_rotor.rotation.x = angle


func set_door_state(iris: Dictionary) -> void:
	for frame: DoorFrame in _frames.values():
		var amount = iris.get(frame.door, 0.0)
		var open := clampf(float(amount), 0.0, 1.0) if (amount is float or amount is int) and is_finite(float(amount)) else 0.0
		# ENU to Godot reorients about the same X axis, so it commutes with hinge travel.
		frame.pivot.rotation.x = frame.travel_rad * open


func _door_frame(motion: Dictionary) -> DoorFrame:
	var door := str(motion.get("door", ""))
	var key := str(motion.get("name", ""))
	var origin: Array = motion.get("origin", [])
	if (door != "west" and door != "east") or key.is_empty() or origin.size() != 3:
		return null
	if not _frames.has(key):
		var frame := DoorFrame.new()
		frame.pivot = Node3D.new()
		frame.pivot.name = key
		frame.pivot.position = _to_scene(origin)
		frame.door = door
		frame.travel_rad = float(motion["travel_rad"])
		add_child(frame.pivot)
		_frames[key] = frame
	return _frames[key]


static func _material(shader: Shader, centre: Vector3, doors: Array, night: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("annex_centre", centre)
	material.set_shader_parameter("portal_range", Vector2(_to_scene(doors[0]["center"]).x, _to_scene(doors[1]["center"]).x))
	material.set_shader_parameter("night_amount", night)
	material.set_shader_parameter("sky_day", DAY_SKY)
	material.set_shader_parameter("sky_night", NIGHT_SKY)
	return material


static func _channel_point(portal: Vector3, side: float, radius: float, angle: float) -> Vector3:
	var face := 1.395 if radius > 13.77 and radius < 14.03 else 1.064
	return Vector3(portal.x + side * face, portal.y + radius * sin(angle), portal.z - radius * cos(angle))


static func _channels(doors: Array, centre: Vector3) -> Geometry:
	var batch := Geometry.new()
	for door: Dictionary in doors:
		var portal := _to_scene(door["center"]) - centre
		var side := -1.0 if door["id"] == "west" else 1.0
		# Original radii, housing joints and segment counts. Only the guidance
		# glass advances with the depth of the new recessed bearing channel.
		for ring: Array in [[12.38, .145, 40, 40, Color("#ffae51").srgb_to_linear()],
				[17.98, .104, 56, 56, Color("#b98343").srgb_to_linear()],
				[13.90, .19, 44, 10, Color("#74edec").srgb_to_linear()]]:
			var inner := float(ring[0]) - float(ring[1]) * 0.5
			var outer := float(ring[0]) + float(ring[1]) * 0.5
			var step_angle := TAU / float(ring[2])
			var guidance: bool = ring[3] < ring[2]
			for i in range(int(ring[3])):
				var start := float(i) * step_angle + (0.92 if guidance else 0.0)
				for subdivision in range(4):
					var a := start + step_angle * 0.975 * float(subdivision) / 4.0
					var b := a + step_angle * 0.975 / 4.0
					var p0 := _channel_point(portal, side, inner, a)
					var p1 := _channel_point(portal, side, outer, a)
					var p2 := _channel_point(portal, side, outer, b)
					var p3 := _channel_point(portal, side, inner, b)
					batch.triangle(p0, p1, p2, Vector3.ZERO, Vector3.ZERO, 1 if guidance else 0, ring[4])
					batch.triangle(p0, p2, p3, Vector3.ZERO, Vector3.ZERO, 1 if guidance else 0, ring[4])
	return batch


static func _attach(batch: Geometry, material: Material, label: String, parent: Node3D) -> void:
	if batch.vertices.is_empty():
		return
	var instance := MeshInstance3D.new()
	instance.name = label
	instance.mesh = batch.mesh(material)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
