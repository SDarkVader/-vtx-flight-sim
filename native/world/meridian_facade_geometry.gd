extends RefCounted
## Port of the occupied façade groups in Vaderland's market.js, city-facades.js
## and district.js. The pinned world supplies the same collision survey to both renderers.

const SignAtlas = preload("res://world/facade_textures/meridian_sign_atlas.gd")
const SIGN_TEXTURE = preload("res://world/facade_textures/meridian_signs.png")
const CYLINDER_FACETS := 32

const MARKET_STYLES := {
	"shopfront": 0, "apartments": 1, "workrooms": 2, "masonry": 3, "galleryhouse": 4,
	"officeglass16": 5, "roof16": 6, "awning16": 7, "citybark16": 8, "canopy16": 9,
	"fixture16": 10,
}
const DISTRICT_STYLES := {
	"twist": [11, "3e606e"], "sail": [11, "6b7782"], "flute": [11, "647b77"],
	"lantern": [11, "4c5d77"], "exchange": [11, "3b505c"], "wingglass": [13, "426270"],
	"parallaxGlass": [12, "405564"], "store": [13, "956d4f"],
	"parallaxBronze": [14, "aa754b"], "city17brass": [14, "aa754b"],
	"bronze": [14, "ab7741"], "brightbronze": [14, "e2b274"], "darkbronze": [14, "47392f"],
	"crestgold": [14, "ffbb61"], "courtBronze": [14, "9f6337"], "gardenBronze": [14, "a8794a"],
	"parallaxAlloy": [15, "8b9aa2"], "city17titanium": [15, "8b9aa2"],
	"crestsilver": [15, "c8d2db"], "blacksteel": [15, "8091a4"],
	"city17soffit": [16, "3e4a58"], "courtShell": [16, "263749"], "gardenSteel": [16, "32404c"],
	"courtAmber": [17, "ffbf6e"], "gardenWarm": [17, "ffc565"], "lamplens": [17, "ffe4a4"],
	"beacon": [17, "f2ba70"], "courtTeal": [18, "76e5f6"], "city17signal": [18, "7ceee8"],
	"gardenPearl": [18, "c6ecfc"], "sandstone": [19, "a99a88"], "basalt": [19, "85888d"],
	"courtStone": [19, "5a6065"], "gardenStone": [19, "928371"], "planterstone": [19, "a39d92"],
	"courtBark": [8, "644529"], "gardenBark": [8, "795635"], "gardenWood": [8, "866048"],
	"gardenGlass": [20, "4d798a"], "officeglass": [20, "6c8c90"], "hallglass": [20, "385e75"],
	"cabglass": [20, "7197a3"], "barrelglass": [20, "526d84"], "city17atrium": [21, "41515a"],
	"gold": [22, "ffc566"],
}
const PLAZA_STYLES := {"walnut": [25, "8e6040"], "pavestone": [26, "918778"]}


class Batch:
	var belt_styles := Vector3i.ZERO
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	var colors := PackedColorArray()
	var attributes := PackedFloat32Array()
	var envelopes := PackedFloat32Array()

	func vertex(point: Vector3, normal: Vector3, wall: Vector2, tint: Color, data: Vector4, envelope: Vector4) -> void:
		positions.append(point)
		normals.append(normal)
		uv.append(wall)
		colors.append(tint)
		attributes.append(data.x)
		attributes.append(data.y)
		attributes.append(data.z)
		attributes.append(data.w)
		envelopes.append(envelope.x)
		envelopes.append(envelope.y)
		envelopes.append(envelope.z)
		envelopes.append(envelope.w)

	func finish() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_CUSTOM0] = attributes
		arrays[Mesh.ARRAY_CUSTOM1] = envelopes
		var mesh := ArrayMesh.new()
		var flags := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
		return mesh


# Fold the straight part of a surveyed shop wall inward. The perimeter,
# walkable cap, corner returns and planes of every adjacent lot remain fixed.
class Frontage:
	var mesh: Batch
	var origin: Vector3
	var axis: Vector3
	var front: Vector3
	var seed: float
	var district: int
	var finish: Color
	var alloy: int
	var street_form := -1
	var corner_leaf := -1
	var corner_span := PackedVector3Array()

	func _face(a: Vector3, b: Vector3, c: Vector3, d: Vector3, kind: int, colour: Color, bay := 0) -> void:
		var normal := (b - a).cross(c - a).normalized()
		if normal.is_zero_approx():
			return
		var data := Vector4(kind, district, seed, 7.85)
		if kind == 31:
			data.w = a.distance_to(b)
		var envelope := Vector4(district, 0, -1, 0)
		var vertices := [a, b, c, d]
		var corner := [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN]
		for index in [0, 2, 1, 0, 3, 2]:
			var uv: Vector2 = corner[index]
			# Crop each pane just inside the photo opening. The surrounding
			# structure and recession are modelled at full scale here.
			if kind == 0:
				uv = Vector2((bay + 0.057) * 3.34 - seed * 13.0, 0.91) + uv * Vector2(2.96, 5.92)
			mesh.vertex(vertices[index], normal, uv, colour, data, envelope)

	# Only the surveyed leaves are replaced. Use their actual trapezoids
	# on both sides of the wall and retain every cap and free end.
	func curtain(batch: Batch, corners: PackedVector3Array, faces: Array, centre: Vector3,
			id: String, parcel_seed: float) -> Array[int]:
		var removed: Array[int] = []
		if corners.size() != 8:
			return removed
		var cab := id.begins_with("operations-cab-")
		var index := int(id.get_slice("-", 2))
		var angle := TAU * (index + 0.5) / (32.0 if cab else 64.0)
		front = Vector3(cos(angle), 0, -sin(angle))
		mesh = batch
		seed = parcel_seed
		var frames: Array[Array] = []
		for direction: float in [1.0, -1.0]:
			var ring: Array[int] = []
			for n in faces.size():
				var tri: Array = faces[n]
				var a := corners[int(tri[0])]
				var normal := (corners[int(tri[1])] - a).cross(corners[int(tri[2])] - a).normalized()
				if normal.dot(front) * direction < 0.94:
					continue
				removed.append(n)
				for v in tri:
					if int(v) not in ring:
						ring.append(int(v))
			if ring.size() != 4:
				removed.clear()
				return removed
			axis = Vector3.UP.cross(front) * direction
			ring.sort_custom(func(i: int, j: int) -> bool:
				return corners[i].dot(axis) < corners[j].dot(axis) if corners[i].y == corners[j].y else corners[i].y < corners[j].y)
			frames.append([corners[ring[0]] + centre, corners[ring[1]] + centre,
				corners[ring[3]] + centre, corners[ring[2]] + centre])
		var panes := 1 if cab else 3
		for side in 2:
			var frame := frames[side]
			var back := frames[1 - side]
			district = index
			var finish_colour := Color("71879b").srgb_to_linear()
			for column in panes:
				var l := float(column) / panes
				var r := float(column + 1) / panes
				var a: Vector3 = frame[0].lerp(frame[1], l)
				var b: Vector3 = frame[0].lerp(frame[1], r)
				var c: Vector3 = frame[3].lerp(frame[2], r)
				var d: Vector3 = frame[3].lerp(frame[2], l)
				var bottom := 0.087 if cab else 0.058
				var top := 0.93 if cab else 0.945
				var post := 0.043 if cab or column == 0 else 0.023
				var cap := 0.957 if cab or column == panes - 1 else 0.977
				var left := a.lerp(b, post)
				var right := a.lerp(b, cap)
				var left_top := d.lerp(c, post)
				var right_top := d.lerp(c, cap)
				var bl := left.lerp(left_top, bottom)
				var br := right.lerp(right_top, bottom)
				var tr := right.lerp(right_top, top)
				var tl := left.lerp(left_top, top)
				_face(a, left, left_top, d, 15, finish_colour)
				_face(right, b, c, right_top, 15, finish_colour)
				_face(left, right, br, bl, 16, finish_colour)
				_face(tl, tr, right_top, left_top, 16, finish_colour)
				# Lerp inward to the opposite shell to follow the sloping
				# cab profile and keep both faces inside all clipping planes.
				var deep := [bl, br, tr, tl]
				var inset: Array[Vector3] = []
				for k in 4:
					var x := lerpf(l, r, post if k in [0,3] else cap)
					var other: Vector3 = back[1].lerp(back[0], x).lerp(back[2].lerp(back[3], x), bottom if k < 2 else top)
					inset.append(deep[k].lerp(other, 0.33))
				for k in 4:
					var nxt := (k + 1) % 4
					_face(deep[k], deep[nxt], inset[nxt], inset[k], 14 if k == 2 else 16, finish_colour.darkened(0.38))
				district = index * panes + (column if side == 0 else panes - 1 - column)
				_face(inset[0], inset[1], inset[2], inset[3], 24 if cab else 23, finish_colour)
		return removed

	func _edge(a: Vector3, b: Vector3, c: Vector3, d: Vector3, part: int) -> void:
		district = part
		_face(a, b, c, d, 31, finish)

	# Two points per front. The return to the next front is a structural
	# facet. At the original square shoe and roof lip it closes to a point.
	func _ward_ring(corners: PackedVector3Array, level: float, reveal: float,
			cut: float, handed: float) -> PackedVector3Array:
		var ring := PackedVector3Array()
		for i in 4:
			var start := corners[i]
			var end := corners[(i+1)%4]
			var run := (end-start).normalized()
			var setback := -run.cross(Vector3.UP)*reveal
			var bias := handed if i%2==0 else -handed
			var left := origin + start + setback + run*(reveal+cut*(1.+bias))
			var right := origin + end + setback - run*(reveal+cut*(1.-bias))
			left.y = level
			right.y = level
			ring.append(left)
			ring.append(right)
		return ring

	# Close a folded corner at each bearing with a single triangle. The
	# tip is on the existing survey edge and the return stays inside it.
	func _ward_corner(a: Vector3, b: Vector3, c: Vector3, d: Vector3, part: int) -> void:
		if a != b and c != d:
			_edge(a,b,c,d,part)
		elif a != b or c != d:
			var p := a if a != b else c
			var q := b if a != b else d
			var tip := c if a != b else a
			var n := (q-p).cross(tip-p).normalized()
			var data := Vector4(31,part,seed,p.distance_to(q))
			var span := Vector4(part,0,-1,0)
			mesh.vertex(p,n,Vector2.ZERO,finish,data,span)
			mesh.vertex(tip,n,Vector2(.5,1.),finish,data,span)
			mesh.vertex(q,n,Vector2.RIGHT,finish,data,span)

	# The ward and courtyard survey contains no individual shop lots.
	# Fold the space between the original bearing and landing planes into
	# occupied bays, weather shoulders and an occasional open plant storey.
	func ward(batch: Batch, corners: PackedVector3Array, centre: Vector3, datum: float,
			tint: Color, style: Vector4, limits: Vector4, wall: PackedFloat32Array,
			id: String, landmark: bool, kit: RefCounted) -> void:
		mesh = batch
		origin = centre
		seed = style.z
		finish = Color("44505c").srgb_to_linear()
		var base := centre.y + corners[0].y
		var height := corners[4].y - corners[0].y
		var half := minf(absf(corners[0].x),absf(corners[0].z))
		var podium := id.begins_with("ward-") and id.right(1).is_valid_int()
		var crown := id.ends_with("-crown") or id.ends_with("-loft")
		var family := floori(fposmod(seed*41.73,1.)*3.)
		var hand := [-.37,.0,.37][family] as float
		var breadth := minf(half*.28,2.3+2.2*seed)
		var recess := minf(half*.12,1.14 if podium else .74)
		if landmark:
			breadth = minf(half*.44,5.4+3.2*seed)
			# The frame meets the four limit planes of the survey.
			# The curtain itself is folded behind that frame below.
			recess = 0.
		var sill := base + clampf(height*.062,.28,.69)
		var head := base + height - clampf(height*.066,.43,1.12)
		var plant := minf(height*.22,4.65) if height>13. and family!=0 and not crown else 0.
		var low := sill + minf(.45,height*.058)
		var high := head - minf(1.2,height*.119)
		var bottom := _ward_ring(corners,base,0.,0.,0.)
		var shoe := _ward_ring(corners,sill,0.,0.,0.)
		var foot := _ward_ring(corners,low,recess,breadth*(.94 if family==0 else .49),hand)
		var spring := _ward_ring(corners,high-plant,recess*(.55 if podium else .82),
				breadth*(.47 if family==0 else 1.),-hand)
		var shoulder := spring
		if plant>0.:
			shoulder = _ward_ring(corners,high,recess*1.36,breadth*.67,-hand)
		var lip := _ward_ring(corners,head,0.,0.,0.)
		var cap := _ward_ring(corners,base+height,0.,0.,0.)
		for side in 4:
			var i := 2*side
			var j := i+1
			var k := (j+1)%8
			_edge(bottom[i],bottom[j],shoe[j],shoe[i],0)
			_edge(shoe[i],shoe[j],foot[j],foot[i],0)
			_ward_corner(shoe[j],shoe[k],foot[k],foot[j],0)
			# Occupied walls keep their surveyed chainage, tenancy,
			# original height above grade and continuous parcel seed.
			var run := (shoe[j]-shoe[i]).normalized()
			var normal := run.cross(Vector3.UP)
			var pane := [foot[i],foot[j],spring[j],spring[i]]
			var bay := 0.
			if kit != null and not landmark and not crown:
				bay = kit.bay(id,side,centre,shoe[i],normal,pane)
			if bay > 0.:
				for vertex in 4:
					pane[vertex] += normal*((shoe[i]-pane[vertex]).dot(normal)-bay)
					# Keep the neighbour's reveal clear at both ends of the return.
					var end := shoe[i] if vertex==0 or vertex==3 else shoe[j]
					var inward := run if vertex==0 or vertex==3 else -run
					pane[vertex] += inward*maxf(0.,bay+.04-inward.dot(pane[vertex]-end))
				_edge(foot[i],foot[j],pane[1],pane[0],5)
				_edge(pane[3],pane[2],spring[j],spring[i],7)
				_edge(foot[i],pane[0],pane[3],spring[i],7)
				_edge(foot[j],spring[j],pane[2],pane[1],7)
			if landmark:
				var depth := minf(.125,2.45/absf((foot[i]-centre).dot(normal)))
				_ward_frame(foot[i],foot[j],spring[j],spring[i],centre,depth,side,family)
				for vertex in 4:
					pane[vertex] = _recess(pane[vertex],centre,depth)
				_edge(foot[i],foot[j],pane[1],pane[0],5)
				_edge(pane[3],pane[2],spring[j],spring[i],7)
				# The frame returns flank the original chamfered corners.
				_edge(foot[i],pane[0],pane[3],spring[i],7)
				_edge(foot[j],spring[j],pane[2],pane[1],7)
			for index in [0,2,1,0,3,2]:
				var point: Vector3 = pane[index]
				var along := wall[side]+(point-shoe[i]).dot(run)
				mesh.vertex(point,normal,Vector2(along,point.y-datum),tint,style,limits)
			if landmark:
				var l := foot[j].lerp(foot[k],.27)
				var r := foot[j].lerp(foot[k],.37)
				var p := spring[j].lerp(spring[k],.57)
				var q := spring[j].lerp(spring[k],.67)
				_edge(foot[j],l,p,spring[j],6 if family == 0 else 5)
				_light(l,r,q,p,family == 1)
				_edge(r,foot[k],spring[k],q,7)
			else:
				_edge(foot[j],foot[k],spring[k],spring[j],0)
			if plant>0.:
				_edge(spring[i],spring[j],shoulder[j],shoulder[i],1)
				_edge(spring[j],spring[k],shoulder[k],shoulder[j],3)
			_edge(shoulder[i],shoulder[j],lip[j],lip[i],3)
			_ward_corner(shoulder[j],shoulder[k],lip[k],lip[j],3)
			_edge(lip[i],lip[j],cap[j],cap[i],4 if podium or crown else 0)
			# Two substantial steel haunches carry the canopy back to the
			# shoe. Side returns close each rib into the recessed curtain.
			var span := foot[i].distance_to(foot[j])
			if bay>0. or landmark or crown or span<13. or (side+family)%2==1:
				continue
			# Give the secondary streets one curved front on the side
			# facing the Exchange. Keep the opposite weather braces, the
			# paired chamfers and the load-bearing cap exactly in place.
			var towards := Vector3(-centre.x,0.,-2400.-centre.z)
			var prominent := id.ends_with("-body") or podium or seed>.56
			var margin := recess*1.36+breadth*1.37
			var clear := shoe[i].distance_to(shoe[j])-2.*margin
			if prominent and height>11. and clear>9. and normal.dot(towards)>0.:
				var depth := (recess*1.36+.16)/absf((shoe[i]-centre).dot(normal))
				var hanging := family == 2 and not podium
				var rise := Vector3.UP*(head-sill)
				var start := shoe[i]+run*margin
				var stations := [.0,.29,.71,1.] if family == 0 else [.0,.38,.62,1.]
				for lane in 3:
					var a := start+run*(clear*float(stations[lane]))
					var b := start+run*(clear*float(stations[lane+1]))
					_ribbon(a,b,b+rise,a+rise,centre,depth,lane,3,
						.79 if hanging else .91,family != 1,hanging,true)
				continue
			var girth := clampf(span*.049,.68,1.64)
			var runout := minf(.26*span,(high-low)*(.52 if family==1 else .32))
			for end in 2:
				var offset := i+end
				var inward := run if end==0 else -run
				var heel := foot[offset]+inward*(girth+runout)
				var collar := shoulder[offset]+inward*girth
				if family==2:
					heel -= inward*runout
					collar += inward*runout
				var toe := heel+normal*(shoe[i]-heel).dot(normal)
				var seat := collar+normal*(lip[i]-collar).dot(normal)
				toe.y = sill
				seat.y = head
				var edge := run*girth*.5
				_edge(toe-edge,toe+edge,seat+edge,seat-edge,2)
				_edge(toe-edge,seat-edge,collar-edge,heel-edge,3)
				_edge(toe+edge,heel+edge,collar+edge,seat+edge,3)

	# The service spine still runs through both bearings. The wider wing
	# turns in two continuous rolled shoulders around the occupied glass.
	func _ward_frame(a: Vector3, b: Vector3, c: Vector3, d: Vector3, centre: Vector3,
			depth: float, side: int, family: int) -> void:
		var width := minf(a.distance_to(b), d.distance_to(c))
		var phase := (side+family)%2
		if absf(centre.x)>=335.:
			# On the second row, a broad raking spine carries a fan of
			# terraces. Alternate the open side on each return. Each shelf
			# terminates at the interpolated spine, even where it slopes.
			var heel := .16+.18*family
			var toe := .72-.25*family
			var girth := minf(.19,4.5/width)
			_girder(a.lerp(b,heel),a.lerp(b,heel+girth),d.lerp(c,toe+girth),d.lerp(c,toe),
				centre,depth,5 if phase==0 else 6,17 if family==0 else 18)
			var tiers := clampi(floori((d.y-a.y)/23.),2,5)
			for n in tiers:
				var t := (n+.63)/tiers
				var s := t-minf(.084,2.1/(d.y-a.y))
				var low := a.lerp(d,s)
				var high := a.lerp(d,t)
				var inside := lerpf(heel,toe,s)
				var outside := lerpf(heel,toe,t)
				var left := phase==0
				var p := low.lerp(b.lerp(c,s),.01 if left else inside+girth)
				var q := low.lerp(b.lerp(c,s),inside if left else .99)
				var l := high.lerp(b.lerp(c,t),.01 if left else outside+girth)
				var r := high.lerp(b.lerp(c,t),outside if left else .99)
				_girder(q,r,l,p,centre,depth,6 if family==1 else 5,17 if n==tiers-1 else 0)
				if left:
					_edge(p,l,_recess(l,centre,depth),_recess(p,centre,depth),7)
				else:
					_edge(q,_recess(q,centre,depth),_recess(r,centre,depth),r,7)
			return
		var start := .60 if phase == 0 else .74
		var core := minf(.14,3.25/width)
		_girder(a.lerp(b,start),a.lerp(b,start+core),d.lerp(c,start+core),d.lerp(c,start),
			centre,depth,5)
		var apron := .33 if family == 0 else .44
		var left := start*apron
		var right := start*(1.-apron)
		var cap := .94 if phase == 0 else .81
		var turns := [0., left, right, start]
		for lane in 3:
			var x: float = turns[lane]
			var y: float = turns[lane+1]
			_ribbon(a.lerp(b,x),a.lerp(b,y),d.lerp(c,y),d.lerp(c,x),centre,depth,
				lane,3,cap,phase == 0,family == 1)
		# Balconies stop beside the spine. Their tips pick up the same
		# champagne trim as the curled band on the opposite wing.
		var opening := start+core
		if family == 2 or width < 16.:
			var decks := clampi(floori((d.y-a.y)/18.),2,6)
			for n in decks:
				var height := (n+.52)/decks
				var extent := .98 if n%2 == 0 else .92
				_ledge(a.lerp(b,opening),a.lerp(b,extent),d.lerp(c,extent),d.lerp(c,opening),
					centre,depth,height,false,true,phase == 0)
		else:
			for rib in 2:
				var u := opening+.026+rib*.049
				_girder(a.lerp(b,u),a.lerp(b,u+.021),d.lerp(c,u+.021),d.lerp(c,u),
					centre,depth,6)

	# Cylindrical wards have a regular lower drum followed by the
	# existing stepped clerestory. Replace the sides of the drum only.
	func drum(batch: Batch, corners: PackedVector3Array, faces: Array, centre: Vector3,
			datum: float, style: Vector4, tint: Color, limits: Vector4, wall: PackedFloat32Array) -> Array[int]:
		var removed: Array[int] = []
		var count := CYLINDER_FACETS
		for n in faces.size():
			var tri: Array = faces[n]
			var lo := mini(tri[0],mini(tri[1],tri[2]))
			var hi := maxi(tri[0],maxi(tri[1],tri[2]))
			if lo < count and hi >= count and hi < 2*count:
				removed.append(n)
		if removed.size() != 2*count:
			removed.clear()
			return removed
		mesh = batch
		seed = style.z
		finish = Color("44505c").srgb_to_linear()
		var form := floori(fposmod(seed*37.31,1.)*3.)
		for i in count:
			var j := (i+1)%count
			var v := wall[j] if wall[j] >= wall[i] else wall[j]+limits.z
			_tower_wall(centre+corners[i],centre+corners[j],centre+corners[count+j],centre+corners[count+i],
				wall[i],v,centre,datum,style,tint,limits,form,i,count,false)
		return removed

	# Civic towers have independent surveyed rings, including the rotating
	# octagons. Match by angle, then ease only the glazing back from the
	# prescribed perimeter. Retain the survey's actual top and foot triangles.
	func civic(batch: Batch, corners: PackedVector3Array, faces: Array, centre: Vector3,
			style: Vector4, tint: Color, limits: Vector4, id: String, skin: String) -> Array[int]:
		var removed: Array[int] = []
		var rings := {}
		for v in corners:
			if not rings.has(v.y):
				rings[v.y] = []
			rings[v.y].append(v)
		var beacon := skin == "beacon"
		if rings.size() != (3 if beacon else 2):
			return removed
		var levels := rings.keys()
		levels.sort()
		var lower: Array = rings[levels[0]]
		var higher: Array = rings[levels[1]]
		var count := lower.size()
		if count != higher.size() or count < 6:
			return removed
		var winding := func(a: Vector3, b: Vector3) -> bool:
			return atan2(-a.z,a.x)<atan2(-b.z,b.x)
		lower.sort_custom(winding)
		higher.sort_custom(winding)
		var start := 0
		for i in count:
			if lower[0].distance_squared_to(higher[i]) < lower[0].distance_squared_to(higher[start]):
				start = i
		for n in faces.size():
			var tri: Array = faces[n]
			var heights := Vector3(corners[tri[0]].y,corners[tri[1]].y,corners[tri[2]].y)
			if heights[heights.min_axis_index()] == levels[0] and heights[heights.max_axis_index()] == levels[1]:
				removed.append(n)
		if removed.size() != count*2:
			removed.clear()
			return removed
		mesh = batch
		seed = limits.w
		finish = Color("44505c").srgb_to_linear()
		var address := int(id.get_slice("-",2))
		var floor_id := 0 if beacon else int(id.get_slice("-",4))
		# The new civic steel carries its own illumination. Suppress the
		# old flat collar treatment on the glass behind those members.
		style.y = -1.
		var along := 0.
		for i in count:
			var a: Vector3 = lower[i]+centre
			var b: Vector3 = lower[(i+1)%count]+centre
			var c: Vector3 = higher[(start+i+1)%count]+centre
			var d: Vector3 = higher[(start+i)%count]+centre
			var span := .5*(a.distance_to(b)+d.distance_to(c))
			var depth := .168 if beacon else .126 if skin=="sail" else .092
			var foot_l := _recess(a,centre,depth)
			var foot_r := _recess(b,centre,depth)
			var head_l := _recess(d,centre,depth)
			var head_r := _recess(c,centre,depth)
			_edge(a,b,foot_r,foot_l,5)
			_edge(head_l,head_r,c,d,7)
			if beacon:
				# Amber lamps behind a proper turbine housing. A brass cap
				# and a slanted return separate the illuminated openings.
				_light(foot_l,foot_r,head_r,head_l,true)
				var slant := .14 if address==1 else -.14
				var width := .57 if address==8 else .34
				_girder(a.lerp(b,.2),a.lerp(b,.2+width),d.lerp(c,.2+width+slant),
					d.lerp(c,.2+slant),centre,depth,6 if address==10 else 5)
				continue
			_glazing(foot_l,foot_r,head_r,head_l,along,along+span,0.,style,tint,limits)
			along += span
			var warm := address in [1,5,7,9]
			match skin:
				"twist":
					# Each radial support follows the changing yaw of the
					# octagonal shaft from its base to the next transfer.
					_girder(a.lerp(b,.032),a.lerp(b,.198),d.lerp(c,.198),d.lerp(c,.032),
						centre,depth,5 if warm else 6,17 if warm else 18)
					if floor_id%3 == 2:
						_ledge(a.lerp(b,.21),b,c,d.lerp(c,.21),centre,depth,.91,true,true,!warm)
				"lantern":
					var lane := (i+address)%5
					if lane == 0:
						var width := .48 if address==10 else .67
						_girder(a.lerp(b,.10),a.lerp(b,.10+width),d.lerp(c,.10+width),d.lerp(c,.10),
							centre,depth,5,17 if warm else 18)
					elif address==8 or (floor_id+address)%3 == 0:
						_ribbon(a,b,c,d,centre,depth,lane-1,4,.94,!warm,floor_id%2==1,true,1.84)
					else:
						_ledge(a,b,c,d,centre,depth,.88,lane==1,lane==4,warm)
				"flute":
					if i%4 == 0 or i==15:
						_girder(a.lerp(b,.26),a.lerp(b,.68),d.lerp(c,.68),d.lerp(c,.26),
							centre,depth,6 if warm else 5,17 if warm else 18)
					elif i<15:
						_ledge(a,b,c,d,centre,depth,.83 if floor_id==2 else .54,i%4==1,i%4==3 or i==14,!warm)
				"sail":
					var gauge := minf(.235,2.38/span)
					var heel := .08 if floor_id%2==0 else .71
					var toe := .79-heel
					_girder(a.lerp(b,heel),a.lerp(b,heel+gauge),d.lerp(c,toe+gauge),
						d.lerp(c,toe),centre,depth,5,17 if warm else 18)
					_girder(a.lerp(b,.018),a.lerp(b,.068),d.lerp(c,.068),d.lerp(c,.018),centre,depth,5)
		return removed

	# The end rings of each occupied lift coincide with the measured
	# silhouette. Move inwards along the horizontal radius to form a glass
	# curtain behind the load-bearing frame. Using the same fraction at a
	# shared corner keeps even the tapered, off-centre courses closed.
	func _recess(p: Vector3, centre: Vector3, amount: float) -> Vector3:
		return Vector3(lerpf(p.x,centre.x,amount), p.y, lerpf(p.z,centre.z,amount))

	func _light(a: Vector3, b: Vector3, c: Vector3, d: Vector3, warm: bool) -> void:
		_face(a,b,c,d,17 if warm else 18,Color("ffbd68" if warm else "35fcfa").srgb_to_linear())

	# A deep rail or column. The edges a-d and b-c return to the glazing
	# and the two open ends meet a bearing slab or the next member.
	func _girder(a: Vector3, b: Vector3, c: Vector3, d: Vector3,
			centre: Vector3, depth: float, metal: int, lamp := 0) -> void:
		_edge(a,d,_recess(d,centre,depth),_recess(a,centre,depth),7)
		_edge(b,_recess(b,centre,depth),_recess(c,centre,depth),c,7)
		if lamp == 0:
			_edge(a,b,c,d,metal)
			return
		# The luminous inlay replaces part of the flange. No coincident
		# decal faces, post-process glow or additional light nodes.
		var l := a.lerp(b,.22)
		var r := a.lerp(b,.47)
		var p := d.lerp(c,.22)
		var q := d.lerp(c,.47)
		_edge(a,l,p,d,metal)
		_edge(r,b,c,q,metal)
		_light(l,r,q,p,lamp == 17)

	# The section is read from the outer edge of the arch to its inside.
	# Two bevels meet a recessed lighting channel. The central web and
	# both reveals are solid faces, so they mask the lamps when seen
	# edge-on. The channel follows the same radius as the inset glazing.
	func _rolled(a: Vector3, b: Vector3, c: Vector3, d: Vector3, centre: Vector3,
			depth: float, warm: bool, secondary := false) -> void:
		if secondary:
			_girder(a,b,c,d,centre,depth,5,17 if warm else 18)
			return
		_edge(a,d,_recess(d,centre,depth),_recess(a,centre,depth),7)
		_edge(b,_recess(b,centre,depth),_recess(c,centre,depth),c,7)
		var rebate := depth*.075
		var l := _recess(a.lerp(b,.29),centre,rebate)
		var r := _recess(a.lerp(b,.74),centre,rebate)
		var p := _recess(d.lerp(c,.29),centre,rebate)
		var q := _recess(d.lerp(c,.74),centre,rebate)
		var left := l.lerp(r,.26)
		var right := l.lerp(r,.80)
		var top_l := p.lerp(q,.26)
		var top_r := p.lerp(q,.80)
		_edge(a,l,p,d,5)
		_light(l,left,top_l,p,warm)
		_edge(left,right,top_r,top_l,7)
		_light(right,r,q,top_r,warm)
		_edge(r,b,c,q,6 if warm else 5)

	# Work in the measured trapezoid of each bay. A shoulder spans one
	# bay and ends tangent to the brow. Neighbours share the same brow
	# level and gauge even on a taper. Turning a whole run upside down
	# creates a suspended gallery without reversing the front faces.
	func _ribbon(a: Vector3, b: Vector3, c: Vector3, d: Vector3, centre: Vector3,
			depth: float, lane: int, count: int, level: float, warm: bool, hanging: bool,
			secondary := false, section_width := 2.18) -> void:
		if hanging:
			var bottom_l := a
			var bottom_r := b
			a = c
			b = d
			c = bottom_l
			d = bottom_r
			lane = count-1-lane
		var height := absf(d.y-a.y)
		var gauge := minf(.119,section_width/height)
		if lane > 0 and lane < count-1:
			_rolled(a.lerp(d,level),a.lerp(d,level-gauge),b.lerp(c,level-gauge),b.lerp(c,level),
				centre,depth,warm,secondary)
			return
		var mirror := lane != 0
		if mirror:
			var lower := a
			var higher := d
			a = b
			d = c
			b = lower
			c = higher
		var span := minf(a.distance_to(b),d.distance_to(c))
		var girth := minf(.42,section_width/span)
		# Bias one shoulder deeper than the other. The parcel seed is
		# common to every storey, so its shorter turn stays on one side.
		var bias := (2.*seed-1.)*(-1. if mirror else 1.)
		var radius := .82+.12*bias
		var rise := clampf(.92*span/height,.215,.36)*(1.+.21*bias)
		var spring := level-rise
		# A slight rake opens the legs at the foot. Use concentric
		# quarter ellipses for the two edges. Secondary fronts use three
		# chords and a single inlay, main fronts use five and two.
		var outer := a.lerp(b,.045)
		var inner := a.lerp(b,.045+girth*.83)
		var chords := 3 if secondary else 5
		for step in range(chords+1):
			var angle := step*PI*.5/chords
			var x := cos(angle)
			var y := sin(angle)
			var high := spring+rise*y
			var low := spring+(rise-gauge)*y
			var p := b.lerp(c,high).lerp(a.lerp(d,high),radius*x)
			var q := b.lerp(c,low).lerp(a.lerp(d,low),(radius-girth)*x)
			if mirror:
				_rolled(p,q,inner,outer,centre,depth,warm,secondary)
			else:
				_rolled(outer,inner,q,p,centre,depth,warm,secondary)
			outer = p
			inner = q

	# Curved observation ledges project out of the recessed skin on
	# selected sides only. Close both free ends back to the inner curtain.
	func _ledge(a: Vector3, b: Vector3, c: Vector3, d: Vector3, centre: Vector3,
			depth: float, level: float, start: bool, end: bool, warm: bool) -> void:
		var thick := minf(.135,1.62/(d.y-a.y))
		var l := a.lerp(d,level-thick)
		var r := b.lerp(c,level-thick)
		var p := a.lerp(d,level)
		var q := b.lerp(c,level)
		_girder(r,q,p,l,centre,depth,6 if warm else 5,17 if warm else 18)
		if start:
			_edge(l,p,_recess(p,centre,depth),_recess(l,centre,depth),7)
		if end:
			_edge(r,_recess(r,centre,depth),_recess(q,centre,depth),q,7)

	func _glazing(a: Vector3, b: Vector3, c: Vector3, d: Vector3, u: float, v: float,
			datum: float, style: Vector4, tint: Color, limits: Vector4) -> void:
		var pane := [a,b,c,d]
		var normal := (b-a).cross(c-a).normalized()
		for index in [0,2,1,0,3,2]:
			var point: Vector3 = pane[index]
			mesh.vertex(point,normal,Vector2(u if index in [0,3] else v,point.y-datum),tint,style,limits)

	func _tower_wall(a: Vector3, b: Vector3, c: Vector3, d: Vector3, u: float, v: float,
			centre: Vector3, datum: float, style: Vector4, tint: Color, limits: Vector4,
			form: int, bay: int, count: int, upper: bool) -> void:
		var depth := [.13,.115,.16][form] as float
		# Separate the recessed sill from the original bearing face.
		# A short solid toe avoids two skins sharing the same plane.
		var toe := minf(.05,.38/(d.y-a.y))
		_edge(a,b,b.lerp(c,toe),a.lerp(d,toe),5)
		a = a.lerp(d,toe)
		b = b.lerp(c,toe)
		var left := _recess(a,centre,depth)
		var right := _recess(b,centre,depth)
		var top_l := _recess(d,centre,depth)
		var top_r := _recess(c,centre,depth)
		_edge(a,b,right,left,5)
		_edge(top_l,top_r,c,d,7)
		_glazing(left,right,top_r,top_l,u,v,datum,style,tint,limits)

		# Four faces per tower, split across 20, 24 or 32 surveyed
		# facets. Stagger the bays by parcel, never by individual floor.
		var width := count >> 2
		var slot := (bay + floori(seed*119.)) % count
		var quadrant := floori(float(slot)/width)
		var lane := slot % width
		var warm := (quadrant%2 == 1) != upper
		var height := d.y-a.y
		match form:
			0:
				# Full, raised wings look out over open stacked terraces.
				if quadrant%2 == 0:
					_ribbon(a,b,c,d,centre,depth,lane,width,.95,warm,false)
				elif lane == 0:
					var l := .45 if upper else .07
					_rolled(a.lerp(b,l),a.lerp(b,l+.43),d.lerp(c,.95-l),d.lerp(c,.52-l),
						centre,depth,warm)
				else:
					var level := .78 if warm else .42
					_ledge(a,b,c,d,centre,depth,level,lane == 1,lane == width-1,warm)
					if height > 23. and warm:
						_ledge(a,b,c,d,centre,depth,.26,lane == 1,lane == width-1,true)
			1:
				# Opposing wings share their foot with the transfer slab.
				# Between them, two bays hang from the upper bearing.
				var suspended := (quadrant%2 == 0) != upper
				var cap := .80 if suspended else .93
				_ribbon(a,b,c,d,centre,depth,lane,width,cap,warm,suspended)
			2:
				# Narrower sweeps flank a vertical service slot and
				# terraced bays, set back from the split bronze fins.
				if lane == 0:
					_girder(a.lerp(b,.24),a.lerp(b,.72),d.lerp(c,.92),d.lerp(c,.10),
						centre,depth,5,18)
				elif lane == 1:
					_girder(a.lerp(b,.16),a.lerp(b,.34),d.lerp(c,.40),d.lerp(c,.16),
						centre,depth,6)
				elif warm:
					_ribbon(a,b,c,d,centre,depth,lane-2,width-2,.88,true,upper)
				else:
					_ledge(a,b,c,d,centre,depth,.64,lane == 2,lane == width-1,false)

	# The sloped lanterns and paired towers have no common upper plane.
	# Finish the frame below the lowest roof corner, then follow the
	# original rake with a stepped line of clerestory windows and trim.
	func _raked_head(a: Vector3, b: Vector3, c: Vector3, d: Vector3, u: float, v: float,
			datum: float, style: Vector4, tint: Color, limits: Vector4, form: int, bay: int) -> void:
		var l := d.lerp(a,1.28/(d.y-a.y))
		var r := c.lerp(b,1.28/(c.y-b.y))
		var p := d.lerp(a,.84/(d.y-a.y))
		var q := c.lerp(b,.84/(c.y-b.y))
		if (bay+form)%5 == 0:
			_edge(a,b,r,l,5)
			_edge(l,r,q,p,7)
		else:
			_glazing(a,b,r,l,u,v,datum,style,tint,limits)
			_light(l,r,q,p,form == 0)
		_edge(p,q,c,d,6 if form == 0 else 5)

	# A street corner is surveyed as four short chords. Recut the interior
	# into a single chamfer or a pair of facets. The original lower and
	# upper rings, side jambs and the full sign-bearing waist stay fixed.
	func _chamfer(point: Vector3, edge: int, amount: float) -> Vector3:
		if edge == 0 or edge == 4:
			return point
		var l := corner_span[0]
		var r := corner_span[1]
		var p := corner_span[2]
		var q := corner_span[3]
		var lane := edge*.25
		var level := (point.y-l.y)/(p.y-l.y)
		var target := l.lerp(r,lane).lerp(p.lerp(q,lane),level)
		return point.lerp(target,amount)

	func _corner_shop(a: Vector3, b: Vector3, c: Vector3, d: Vector3,
			u: float, v: float, datum: float, style: Vector4, tint: Color, limits: Vector4) -> void:
		var h := d.y-a.y
		var sill := minf(.08,.88/h)
		var ledge := minf(.05,.49/h)
		var shoulder := [.44,.54,.50,.46][street_form] as float
		var width := ledge*(2.7 if street_form == 0 else 1.5)
		var heavy := street_form in [1,3]
		var lower := .38 if street_form == 2 else 1.
		var upper := .26 if street_form == 0 else 1.
		var leaf := corner_leaf
		var foot_l := _chamfer(a.lerp(d,sill),leaf,lower)
		var foot_r := _chamfer(b.lerp(c,sill),leaf+1,lower)
		var head_l := _chamfer(a.lerp(d,shoulder-sill),leaf,lower)
		var head_r := _chamfer(b.lerp(c,shoulder-sill),leaf+1,lower)
		var l := a.lerp(d,shoulder)
		var r := b.lerp(c,shoulder)
		var p := a.lerp(d,shoulder+width)
		var q := b.lerp(c,shoulder+width)
		var step_l := _chamfer(a.lerp(d,shoulder+width+sill),leaf,upper)
		var step_r := _chamfer(b.lerp(c,shoulder+width+sill),leaf+1,upper)
		var top_l := _chamfer(a.lerp(d,1.-sill),leaf,upper)
		var top_r := _chamfer(b.lerp(c,1.-sill),leaf+1,upper)
		_edge(a,b,foot_r,foot_l,7)
		if heavy and leaf == 0:
			_edge(foot_l,foot_r,head_r,head_l,5)
		else:
			_glazing(foot_l,foot_r,head_r,head_l,u,v,datum,style,tint,limits)
		_edge(head_l,head_r,r,l,7)
		if street_form in [0,2]:
			var band_l := a.lerp(d,shoulder+ledge*.54)
			var band_r := b.lerp(c,shoulder+ledge*.54)
			_light(l,r,band_r,band_l,street_form == 2)
			_edge(band_l,band_r,q,p,5)
		else:
			_edge(l,r,q,p,6 if street_form == 1 else 7)
		_edge(p,q,step_r,step_l,5)
		if heavy and leaf == 3:
			_edge(step_l,step_r,top_r,top_l,6)
		else:
			_glazing(step_l,step_r,top_r,top_l,u,v,datum,style,tint,limits)
		_edge(top_l,top_r,c,d,7)

	# Fold an opening into its actual surveyed bay. Use separate top and
	# bottom widths for the stone portals and independent depths for the
	# serrated workshop windows. The returns close on all four sides.
	func _shop_bay(a: Vector3, b: Vector3, c: Vector3, d: Vector3, u: float, v: float,
			centre: Vector3, datum: float, style: Vector4, tint: Color, limits: Vector4,
			bay: int, row: int) -> void:
		var span := minf(a.distance_to(b),d.distance_to(c))
		var h := d.y-a.y
		var inset := minf(.095,.51/span)
		var foot := minf(.115,.62/h)
		var head := minf(.18,1.07/h)
		var left := inset
		var right := inset
		var jamb_l := left
		var jamb_r := right
		var depth_l := .13
		var depth_r := .13
		var metal := 5
		var lamp := 0
		var odd := (bay+row+floori(seed*173.))%2 == 1
		match street_form:
			0:
				# Upper galleries project over the deeply undercut arcade.
				depth_l = .045 if row == 1 else .26
				depth_r = depth_l
				jamb_l = inset*2.1 if odd else inset*.52
				jamb_r = inset*.52 if odd else inset*2.1
				metal = 6 if odd else 5
				lamp = 18 if row == 0 else 0
			1:
				# Splayed portals with a broad lintel and inset warm soffit.
				jamb_l = .21
				jamb_r = .21
				head *= 1.32
				depth_l = .18
				depth_r = .18
				metal = 6 if odd else 7
				lamp = 17
			2:
				# Offset winter gardens alternate with shallow glazed bays.
				depth_l = .245 if odd else .035
				depth_r = depth_l
				metal = 6 if odd else 7
				left = inset*1.8 if odd else inset*.42
				right = inset*.42 if odd else inset*1.8
				jamb_l = left
				jamb_r = right
				lamp = 17 if odd else 0
			3:
				depth_l = .035 if odd else .24
				depth_r = .24 if odd else .035
				jamb_l = inset*.58
				jamb_r = inset*.58
				metal = 5 if odd else 7
				lamp = 18 if odd else 0
		var lip_l := a.lerp(d,1.-head*.52)
		var lip_r := b.lerp(c,1.-head*.52)
		var l := _recess(a.lerp(d,foot).lerp(b.lerp(c,foot),left),centre,depth_l)
		var r := _recess(b.lerp(c,foot).lerp(a.lerp(d,foot),right),centre,depth_r)
		var p := _recess(d.lerp(a,head).lerp(c.lerp(b,head),jamb_l),centre,depth_l)
		var q := _recess(c.lerp(b,head).lerp(d.lerp(a,head),jamb_r),centre,depth_r)
		_edge(a,b,r,l,5)
		_edge(a,l,p,lip_l,metal)
		_edge(b,lip_r,q,r,metal)
		_glazing(l,r,q,p,lerpf(u,v,left),lerpf(v,u,right),datum,style,tint,limits)
		_edge(p,q,lip_r,lip_l,7)
		if lamp != 0:
			var strip_l := lip_l.lerp(d,.44)
			var strip_r := lip_r.lerp(c,.44)
			_light(lip_l,lip_r,strip_r,strip_l,lamp == 17)
			lip_l = strip_l
			lip_r = strip_r
		_edge(lip_l,lip_r,c,d,metal)

	# Along the busy streets the broad curve of a full loggia wraps several
	# shop bays. Two deep vertical bearings at each end keep signs supported
	# on the original plane. The steel meets glass behind the opening.
	func _loggia(a: Vector3, b: Vector3, c: Vector3, d: Vector3, u: float, v: float,
			centre: Vector3, datum: float, style: Vector4, tint: Color, limits: Vector4) -> void:
		var span := a.distance_to(b)
		var height := d.y-a.y
		var recess := minf(.11,1.18/maxf(1.,a.lerp(b,.5).distance_to(centre)))
		var mirrored := street_form in [2,3]
		var warm := street_form in [0,1]
		var openings := 2 if (span>23. and street_form in [1,3]) else 1
		for i in openings:
			var start := float(i)/openings
			var stop := float(i+1)/openings
			var inset := minf(.023,.31/span)
			for k in [start, start+inset, stop-2.*inset, stop-inset]:
				_edge(a.lerp(b,k),a.lerp(b,k+inset),d.lerp(c,k+inset),d.lerp(c,k),5 if k==start or k==stop-inset else 7)
			start += 2.*inset
			stop -= 2.*inset
			var l := a.lerp(b,start)
			var r := a.lerp(b,stop)
			var p := d.lerp(c,start)
			var q := d.lerp(c,stop)
			var s := _recess(l,centre,recess)
			var t := _recess(r,centre,recess)
			var m := _recess(p,centre,recess)
			var n := _recess(q,centre,recess)
			_edge(l,r,t,s,7)
			_edge(l,s,m,p,5)
			_edge(t,r,q,n,5)
			_edge(m,n,q,p,7)
			_glazing(s,t,n,m,lerpf(u,v,start),lerpf(u,v,stop),datum,style,tint,limits)
			var gauge := minf(.97,height*.089)
			var hanging := mirrored != (i==1)
			for lane in 3:
				var x := lane/3.
				var y := (lane+1)/3.
				_ribbon(l.lerp(r,x),l.lerp(r,y),p.lerp(q,y),p.lerp(q,x),centre,
					recess,lane,3,.947,warm,hanging,false,gauge)
			if height > 11.:
				var deck := .62 if hanging else .37
				var lower_l := l.lerp(p,deck)
				var lower_r := r.lerp(q,deck)
				var upper_l := l.lerp(p,deck+.035)
				var upper_r := r.lerp(q,deck+.035)
				# The terrace stops short of the two main ribs.
				var x := .18
				_girder(lower_l.lerp(lower_r,x),lower_r.lerp(lower_l,x),
					upper_r.lerp(upper_l,x),upper_l.lerp(upper_r,x),centre,recess,5,0)

	func _shop_wall(a: Vector3, b: Vector3, c: Vector3, d: Vector3, u: float, v: float,
			centre: Vector3, datum: float, style: Vector4, tint: Color, limits: Vector4, facing := Vector3.ZERO) -> void:
		if corner_leaf < 4:
			_corner_shop(a,b,c,d,u,v,datum,style,tint,limits)
			return
		var side := (b-a).normalized()
		var primary := side.cross(Vector3.UP).dot(facing)>.95
		var corner_return := absf(side.dot(facing))>.98 and seed>.34
		if (primary or corner_return) and minf(a.distance_to(b),d.distance_to(c))>10. and d.y-a.y>7.8:
			_loggia(a,b,c,d,u,v,centre,datum,style,tint,limits)
			return
		var pitch := [10.2,6.5,8.6,5.7][street_form] as float
		var count := clampi(roundi(a.distance_to(b)/pitch),2,6)
		var rows := 1
		if street_form == 0:
			rows = 2
		elif street_form == 2:
			rows = clampi(roundi((d.y-a.y)/8.),2,4)
		for bay in count:
			var x := float(bay)/count
			var y := float(bay+1)/count
			# Full-height bearing strips remain on the original face.
			# Survey-mounted lightboxes can span several of these bays.
			var jamb := minf(.065/count,.26/a.distance_to(b))
			_edge(a.lerp(b,x),a.lerp(b,x+jamb),d.lerp(c,x+jamb),d.lerp(c,x),7)
			_edge(a.lerp(b,y-jamb),a.lerp(b,y),d.lerp(c,y),d.lerp(c,y-jamb),5)
			x += jamb
			y -= jamb
			var l := a.lerp(b,x)
			var r := a.lerp(b,y)
			var p := d.lerp(c,x)
			var q := d.lerp(c,y)
			for row in rows:
				var start := float(row)/rows
				var end := float(row+1)/rows
				if street_form == 0:
					var shelf := .35 if bay%2 == 0 else .57
					start = 0. if row == 0 else shelf
					end = shelf if row == 0 else 1.
				_shop_bay(l.lerp(p,start),r.lerp(q,start),r.lerp(q,end),l.lerp(p,end),
					lerpf(u,v,x),lerpf(u,v,y),centre,datum,style,tint,limits,bay,row)

	# A belt follows a complete structural storey. Inset by interpolating
	# toward the centre plane so no face extends past the convex hull.
	func _belt(a: Vector3, b: Vector3, c: Vector3, d: Vector3, u: float, v: float,
			centre: Vector3, datum: float, style: Vector4, tint: Color, limits: Vector4,
			form: int, bay: int, tower_facets: int) -> void:
		var pitch := 3.53 / (d.y - a.y)
		var upper := roundf((0.43 + 0.12*form) / pitch) * pitch
		var left := a.lerp(d,upper-pitch)
		var right := b.lerp(c,upper-pitch)
		var rim_l := a.lerp(d,upper)
		var rim_r := b.lerp(c,upper)
		var top_l := rim_l.lerp(left,.072)
		var top_r := rim_r.lerp(right,.072)
		var core := Vector3(centre.x,left.y,centre.z)
		var depth := .055 + form * .035
		var back_l := left.lerp(core,depth)
		var back_r := right.lerp(core,depth)
		core.y = top_l.y
		var sill_l := top_l.lerp(core,depth)
		var sill_r := top_r.lerp(core,depth)
		var normal := (b-a).cross(c-a).normalized()
		if tower_facets in [20,24]:
			# The transfer slab has a distinct soffit and bearing plane.
			var seat_l := a.lerp(d,upper-pitch*1.12)
			var seat_r := b.lerp(c,upper-pitch*1.12)
			_tower_wall(a,b,seat_r,seat_l,u,v,centre,datum,style,tint,limits,form,bay,tower_facets,false)
			_edge(seat_l,seat_r,right,left,5)
			_tower_wall(rim_l,rim_r,c,d,u,v,centre,datum,style,tint,limits,form,bay,tower_facets,true)
		elif street_form >= 0:
			_shop_wall(a,b,right,left,u,v,centre,datum,style,tint,limits)
			_shop_wall(rim_l,rim_r,c,d,u,v,centre,datum,style,tint,limits)
		else:
			for panel: Array in [[a,b,right,left],[rim_l,rim_r,c,d]]:
				for k in [0,2,1,0,3,2]:
					var point: Vector3 = panel[k]
					mesh.vertex(point,normal,Vector2(u if k in [0,3] else v,point.y-datum),tint,style,limits)
		_edge(left,right,back_r,back_l,0)
		_edge(back_l,back_r,sill_r,sill_l,1)
		_edge(sill_l,sill_r,top_r,top_l,3)
		# Uprights, zigzags and paired V outriggers, all with deep returns.
		for j in (2 if form == 2 else 1):
			var foot := .12 if (j+bay)%2 == 0 else .88
			var head := 1.-foot
			if form == 0:
				foot = .5
				head = .5
			elif form == 2:
				head = .44 if foot < .5 else .56
			var x := left.lerp(right,foot)
			var y := top_l.lerp(top_r,head)
			var wx := (right-left)*.043
			var wy := (top_r-top_l)*.043
			_edge(x-wx,x+wx,y+wy,y-wy,2)
			for side: float in [-1.,1.]:
				var k := side*.043
				_edge(x+wx*side,y+wy*side,sill_l.lerp(sill_r,head+k),back_l.lerp(back_r,foot+k),3)
		var lamp := Color("ffb05b" if form == 2 else "2ae8e9").srgb_to_linear()
		_face(top_l,top_r,rim_r,rim_l,17 if form == 2 else 18,lamp)

	# A folded top storey hangs below the measured landing surface. Keep
	# both perimeter rings and every original contact triangle on the roof.
	# The intervening walls, steel yokes and clerestory all fold inward.
	func gallery(batch: Batch, points: PackedVector3Array, faces: Array, centre: Vector3,
			datum: float, tint: Color, style: Vector4, limits: Vector4, wall: PackedFloat32Array,
			tower: bool, promenade: bool, street: Dictionary = {}) -> Array[int]:
		var removed: Array[int] = []
		if points.size() < 16:
			return removed
		var bottom: Array[int] = []
		var top: Array[int] = []
		var base := points[0].y
		var peak := -INF
		var eave := INF
		for p in points:
			base = minf(base, p.y)
			peak = maxf(peak, p.y)
		if peak - base < 8.0:
			return removed
		for i in points.size():
			if is_equal_approx(points[i].y, base):
				bottom.append(i)
			elif is_equal_approx(points[i].y, peak) or (tower and promenade and points[i].y > 0.):
				top.append(i)
				eave = minf(eave,points[i].y)
		if top.size() != bottom.size() or bottom.size() * 2 != points.size():
			return removed
		var raked := not is_equal_approx(eave,peak)
		if raked and (eave-base < 25. or top.size() not in [20,24]):
			return removed
		var winding := func(i: int, j: int) -> bool:
			return atan2(-points[i].z, points[i].x) < atan2(-points[j].z, points[j].x)
		bottom.sort_custom(winding)
		top.sort_custom(winding)
		var count := top.size()
		# Pair corresponding corners across the polar seam of a tapered
		# section. The lower and upper rings may straddle the branch cut.
		var offset := 0
		var best := INF
		for candidate in range(-2,3):
			var score := 0.0
			for i in count:
				score += points[bottom[i]].distance_squared_to(points[top[posmod(i+candidate,count)]])
			if score < best:
				best = score
				offset = candidate
		for n in faces.size():
			var tri: Array = faces[n]
			# Never remove a roof triangle, including across a sloped cap.
			var on_base := is_equal_approx(points[int(tri[0])].y,base)
			if on_base != is_equal_approx(points[int(tri[1])].y,base) or on_base != is_equal_approx(points[int(tri[2])].y,base):
				removed.append(n)
		if removed.size() != count * 2:
			removed.clear()
			return removed
		mesh = batch
		seed = style.z
		finish = Color("44505c").srgb_to_linear()
		var form := floori(fposmod(seed * 37.31, 1.0) * 3.0)
		var rise := peak - base
		var depth := minf(0.32 * rise, (8.4 if tower else 3.1) + form * (2.35 if tower else 0.87))
		var fraction := 1.0 - depth / rise
		var modular := promenade and not raked and rise > 30.0
		if modular:
			batch.belt_styles[form] += 1
		var first_curve := -1
		if not street.is_empty() and count == 20 and not raked:
			var direction := Vector3(street.front[0],0.,-street.front[1]).normalized()
			for index in 5:
				var side := (points[bottom[(index+1)%count]]-points[bottom[index]]).normalized()
				var alignment := absf(side.dot(direction))
				if alignment < .01 or alignment > .999:
					first_curve = index+1
					break
			if first_curve >= 0:
				street_form = {1:2,2:3,3:1,4:0}.get(int(style.x),0)
				if street.street == "Exchange Boulevard":
					street_form = 0 if seed < .5 else 1
				elif street.street.begins_with("Terrace") and style.x == 4.:
					street_form = 3
		var fold := 0.76 if tower else 0.55
		for i in count:
			var j := (i + 1) % count
			var a := points[bottom[i]]
			var b := points[bottom[j]]
			var c := points[top[posmod(j+offset,count)]]
			var d := points[top[posmod(i+offset,count)]]
			var toe_a := a.lerp(d, fraction)
			var toe_b := b.lerp(c, fraction)
			var u := wall[bottom[i]]
			var v := wall[bottom[j]]
			if v < u:
				v += limits.z
			if street_form >= 0:
				corner_leaf = posmod(i-first_curve,5)
				if corner_leaf < 4:
					var start := posmod(i-corner_leaf,count)
					var end := (start+4)%count
					corner_span = PackedVector3Array([centre+points[bottom[start]],centre+points[bottom[end]],
						centre+points[top[posmod(start+offset,count)]],centre+points[top[posmod(end+offset,count)]]])
				if not modular:
					var facing := Vector3(street.front[0],0.,-street.front[1]).normalized()
					_shop_wall(centre+a,centre+b,centre+c,centre+d,u,v,centre,datum,style,tint,limits,facing)
					continue
			if raked:
				var shoulder := eave-base-4.2
				toe_a = a.lerp(d,shoulder/(d.y-a.y))
				toe_b = b.lerp(c,shoulder/(c.y-b.y))
				_tower_wall(centre+a,centre+b,centre+toe_b,centre+toe_a,u,v,centre,datum,style,tint,limits,
					form,i,count,true)
				_raked_head(centre+toe_a,centre+toe_b,centre+c,centre+d,u,v,datum,style,tint,limits,form,i)
				continue
			if modular:
				_belt(centre+a,centre+b,centre+toe_b,centre+toe_a,u,v,centre,datum,style,tint,limits,
					form,i,count if tower else 0)
			else:
				var normal := (b - a).cross(toe_b - a).normalized()
				for k in [0,2,1,0,3,2]:
					var point: Vector3 = centre + [a,b,toe_b,toe_a][k]
					mesh.vertex(point, normal, Vector2(u if k in [0,3] else v, point.y-datum), tint, style, limits)
			var back_l := -Vector3(toe_a.x,0,toe_a.z).normalized() * fold
			var back_r := -Vector3(toe_b.x,0,toe_b.z).normalized() * fold
			var l := centre + toe_a
			var r := centre + toe_b
			var p := centre + d
			var q := centre + c
			var lip_l := l.lerp(p, 0.87)
			var lip_r := r.lerp(q, 0.87)
			var s := l.lerp(p, 0.105) + back_l
			var t := r.lerp(q, 0.105) + back_r
			var m := l.lerp(p, 0.78) + back_l
			var n := r.lerp(q, 0.78) + back_r
			_edge(l,r,t,s,0)
			_edge(s,t,n,m,1)
			_edge(m,n,lip_r,lip_l,3)
			_edge(lip_l,lip_r,q,p,4)
			var span := l.distance_to(r)
			# The clear face of the deeper plant galleries takes a 1.1 m
			# folded steel guard. Its top and foot stay between the retained
			# leading edge and the recessed clerestory, clear of roof contact.
			if span>6.0 and depth>3.3 and (tower or style.x==2.0):
				var level := 0.105 + 1.1/depth
				var edge_l := l.lerp(p,level)+back_l*0.35
				var edge_r := r.lerp(q,level)+back_r*0.35
				var underside := Vector3.DOWN*0.112
				_edge(edge_l,edge_r,edge_r+back_r*0.26,edge_l+back_l*0.26,0)
				_edge(edge_l+underside,edge_r+underside,edge_r,edge_l,2)
				_edge(edge_l+back_l*0.26,edge_r+back_r*0.26,
					edge_r+back_r*0.26+underside,edge_l+back_l*0.26+underside,3)
				var uprights := ceili(span/2.1)
				for j_post in uprights:
					var u_post := (j_post+0.5)/uprights
					var width := (r-l)*(0.044/span)
					var head := edge_l.lerp(edge_r,u_post)+underside
					var shoe := l.lerp(r,u_post).lerp(s.lerp(t,u_post),0.44)
					var return_depth := back_l.lerp(back_r,u_post)*0.18
					_edge(shoe-width,shoe+width,head+width,head-width,0)
					_edge(shoe-width+return_depth,shoe-width,head-width,head-width+return_depth,3)
			if span < 2.7 or (span < 5.2 and (i + form) % 2 == 1):
				continue
			var bays := maxi(1,roundi(span / (5.9 if tower else 4.8)))
			for k in bays:
				var reverse := (k + i + form) % 2 == 0
				var left := 0.10 if reverse else 0.71
				var right := 0.68 if reverse else 0.05
				if form == 2:
					right = 0.33 if reverse else 0.48
				var u0 := float(k + left) / bays
				var u1 := float(k + left + 0.15) / bays
				var v0 := float(k + right) / bays
				var v1 := float(k + right + 0.22) / bays
				var foot_l := l.lerp(r,u0)
				var foot_r := l.lerp(r,u1)
				var end_l := lip_l.lerp(lip_r,v0)
				var end_r := lip_l.lerp(lip_r,v1)
				_edge(foot_l,foot_r,end_r,end_l,2)
				_edge(foot_l,end_l,m.lerp(n,v0),s.lerp(t,u0),3)
				_edge(foot_r,s.lerp(t,u1),m.lerp(n,v1),end_r,3)
		return removed

	func _panel(x0: float, x1: float, z0: float, z1: float, kind: int, colour: Color) -> void:
		if x1 <= x0 or z1 <= z0:
			return
		var a := origin + axis * x0 + Vector3.UP * z0
		var b := origin + axis * x1 + Vector3.UP * z0
		var up := Vector3.UP * (z1 - z0)
		_face(a, b, b + up, a + up, kind, colour)

	# Sloping light shelves and visible return folds at the top of the
	# display. Everything fits between the original jamb and recessed glass.
	func _display_head(a: Vector3, b: Vector3, c: Vector3, d: Vector3,
			inset: Vector3, bay: int) -> void:
		var warm := district==1 or seed>.53
		var high := .88 if street_form==0 else .74 if street_form==1 else .80
		var lean := .117 if street_form==2 else .0
		var heel := high - (lean if bay%2 == 0 else 0.)
		var toe := high - (lean if bay%2 != 0 else 0.)
		var l := a.lerp(d,heel)
		var r := b.lerp(c,toe)
		var p := a.lerp(d,heel+.066)
		var q := b.lerp(c,toe+.066)
		var near := inset*.10
		var lip := inset*.28
		var back := inset*.98
		var trim := 14 if warm else 15
		_face(l+back,r+back,r+near,l+near,16,finish)
		_face(l+near,r+near,r.lerp(q,.35)+near,l.lerp(p,.35)+near,trim,finish)
		_light(l.lerp(p,.35)+near,r.lerp(q,.35)+near,r.lerp(q,.67)+near,l.lerp(p,.67)+near,warm)
		_face(l.lerp(p,.67)+near,r.lerp(q,.67)+near,q+lip,p+lip,trim,finish)
		_face(p+lip,q+lip,q+back,p+back,trim,finish)
		if street_form==1:
			# Fixed angled sun fins behind the clerestory transom.
			for i in 2:
				var inner := 0.29+i*.42
				var outer := inner+.08
				_face(p.lerp(q,inner)+inset*.74,p.lerp(q,outer)+inset*.31,
					d.lerp(c,outer)+inset*.31,d.lerp(c,inner)+inset*.74,trim,finish)

	func _windows(x0: float, x1: float, head: float, bay: int) -> int:
		var width := x1 - x0
		var sill := [0.34, 0.47, 0.65, 0.78][district] as float
		var inset: Vector3 = -front * [0.52, 0.47, 0.27, 0.32][district]
		var post := [0.135, 0.165, 0.09, 0.15][district] as float
		var count := maxi(1, roundi(width / [3.78, 3.22, 3.56, 2.88][district]))
		if width < 1.0:
			_panel(x0, x1, 0, head, alloy, finish)
			return 0
		_panel(x0, x1, 0, sill, 19, Color("72675b").srgb_to_linear())
		# Adjacent bays share the same inclined pier. End jambs stay plumb
		# where they meet the door and the wraparound survey corners.
		var lean: float = [0.84, 0.52, 0.29, 0.0][district]
		var shoulder := Vector3.ZERO
		for i in count:
			var left := x0 + i * width / count
			var right := x0 + (i + 1) * width / count
			var x_shift := axis * lean * (-1.0 if i % 2 == 0 else 1.0) if i < count - 1 else Vector3.ZERO
			var a := origin + axis * (left + post) + Vector3.UP * sill
			var b := origin + axis * (right - post) + Vector3.UP * sill
			var c := b + Vector3.UP * (head - sill) + x_shift
			var d := a + Vector3.UP * (head - sill) + shoulder
			shoulder = x_shift
			_face(a - axis * post, a, d, d - axis * post, alloy, finish)
			_face(b, b + axis * post, c + axis * post, c, alloy, finish)
			var lining := finish.darkened(0.32)
			_face(a, a + inset, d + inset, d, alloy, lining)
			_face(b + inset, b, c, c + inset, alloy, lining)
			_face(a, b, b + inset, a + inset, alloy, finish)
			_face(d + inset, c + inset, c, d, 16, lining)
			_face(a + inset, b + inset, c + inset, d + inset, 0, finish, bay + i)
			if street_form >= 0:
				_display_head(a,b,c,d,inset,i)
			# A continuous waist rail with a returned top edge intersects
			# the sloping jambs, 76 mm clear of the display glazing.
			var rail_fraction := (1.10 - sill) / (head - sill)
			var stop := inset + front * 0.076
			var l := a.lerp(d, rail_fraction) + stop
			var r := b.lerp(c, rail_fraction) + stop
			var rise := Vector3.UP * 0.078
			_face(l, r, r + rise, l + rise, 15, Color("626e71").srgb_to_linear())
			_face(l + rise, r + rise, r + rise - front * 0.072, l + rise - front * 0.072, 14, finish)
		return count

	# Fold the underside of the actual sloping awning into a fan of
	# bronze ribs. Every fold is above the existing lower clearance plane.
	func soffit(batch: Batch, corners: PackedVector3Array, faces: Array, centre: Vector3,
			lot: Dictionary, parcel_seed: float) -> Array[int]:
		var removed: Array[int] = []
		if corners.size() != 8:
			return removed
		var bottom := {}
		for i in corners.size():
			var plan := Vector2(corners[i].x, corners[i].z)
			if not bottom.has(plan) or corners[i].y < corners[bottom[plan]].y:
				bottom[plan] = i
		if bottom.size() != 4:
			return removed
		var pair: Array[int] = []
		pair.assign(bottom.values())
		for n in faces.size():
			var tri: Array = faces[n]
			if int(tri[0]) in pair and int(tri[1]) in pair and int(tri[2]) in pair:
				removed.append(n)
		if removed.size() != 2:
			removed.clear()
			return removed
		mesh = batch
		seed = parcel_seed
		front = Vector3(lot.front[0], 0, -lot.front[1]).normalized()
		axis = Vector3.UP.cross(front)
		pair.sort_custom(func(i: int, j: int) -> bool: return corners[i].dot(front) < corners[j].dot(front))
		var rear := [corners[pair[0]] + centre, corners[pair[1]] + centre]
		var lip := [corners[pair[2]] + centre, corners[pair[3]] + centre]
		if axis.dot(rear[1] - rear[0]) < 0.0:
			rear.reverse()
		if axis.dot(lip[1] - lip[0]) < 0.0:
			lip.reverse()
		var bronze := Color("bc8757").srgb_to_linear()
		var lining := Color("574334").srgb_to_linear()
		var rise := Vector3.UP * 0.095
		var count := maxi(4, roundi(lip[0].distance_to(lip[1]) / 2.45))
		var a: Vector3 = rear[0]
		var d: Vector3 = lip[0]
		for i in range(1, count + 1):
			var t := float(i) / count
			var b: Vector3 = rear[0].lerp(rear[1], t + 0.031 * sin(TAU * t))
			var c: Vector3 = lip[0].lerp(lip[1], t)
			var l := a.lerp(d, 0.88)
			var r := b.lerp(c, 0.88)
			var inner := a.lerp(b, 0.067) + rise
			var outer := l.lerp(r, 0.049) + rise
			_face(a, inner, outer, l, 14, bronze)
			_face(inner, b + rise, r + rise, outer, 16, lining)
			_face(b + rise, b, r, r + rise, 14, bronze)
			_face(l, outer, r + rise, r, 14, bronze)
			_face(l, r, r.lerp(c, 0.4), l.lerp(d, 0.4), 17, bronze)
			_face(l.lerp(d, 0.4), r.lerp(c, 0.4), c, d, 14, bronze)
			a = b
			d = c
		return removed

	func cut(batch: Batch, corners: PackedVector3Array, faces: Array, centre: Vector3,
			lot: Dictionary, terrain_height: Callable, parcel_seed: float, entries: Dictionary,
			meridian := false) -> Array[int]:
		var removed: Array[int] = []
		mesh = batch
		seed = parcel_seed
		var street: String = lot.street
		district = 0 if street == "Meridian Avenue" else 1 if street == "Exchange Boulevard" else 2 if street.begins_with("North") else 3
		if meridian and district < 2:
			street_form = floori(fposmod(seed*21.41,1.)*3.)
		alloy = 14 if district in [0, 3] else 15
		finish = Color(["7c6757", "637583", "49626d", "795644"][district]).srgb_to_linear()
		var door := Vector2(lot.door[0], lot.door[1])
		front = Vector3(lot.front[0], 0, -lot.front[1]).normalized()
		axis = Vector3.UP.cross(front)
		origin = Vector3(door.x, lot.datum, -door.y)
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		var edge: Array[int] = []
		var depth := 0.0
		for i in corners.size():
			var delta := centre + corners[i] - origin
			# Door markers are 35 mm ahead of the surveyed glass line.
			var offset := delta.dot(front)
			if absf(offset + 0.035) > 0.002:
				continue
			var point := Vector2(delta.dot(axis), delta.y)
			lo = lo.min(point)
			hi = hi.max(point)
			edge.append(i)
			depth += offset
		# In particular, never fill the open Instrument Room or modify a
		# clipped shell, an existing arcade, or a differently shaped survey.
		if edge.size() != 4 or hi.y < 7.6 or lo.y > 0.05 or minf(hi.x, -lo.x) < 1.85:
			return removed
		for n in faces.size():
			var tri: Array = faces[n]
			if tri[0] in edge and tri[1] in edge and tri[2] in edge:
				removed.append(n)
		if removed.size() != 2:
			removed.clear()
			return removed
		var ground := float(terrain_height.call(door)) if terrain_height.is_valid() else origin.y
		var threshold := ground + 0.045 - origin.y
		origin += front * (depth * 0.25) + Vector3.UP * threshold
		var half: float = [1.53, 1.39, 1.12, 1.20][district]
		var height: float = [3.02, 2.89, 2.63, 2.76][district]
		var opening := half + 0.14
		var top := hi.y - threshold
		var head: float = top - [0.66, 0.96, 0.78, 1.12][district]
		_panel(lo.x, hi.x, minf(lo.y - threshold, -0.08), 0.0, 19, Color("645e57").srgb_to_linear())
		var bays := _windows(lo.x, -opening, head, 0)
		bays += _windows(opening, hi.x, head, bays + 1)
		# The spandrel above the doors carries a shadowed return and deep
		# vertical fins. No false room is projected through its backplate.
		var lower := height + 0.15
		var side := axis * opening
		var foot := origin + Vector3.UP * lower
		var crown := origin + Vector3.UP * head
		var recess := front * -0.16
		var back := finish.darkened(0.47)
		_face(foot - side + recess, foot + side + recess, crown + side + recess, crown - side + recess, 16, back)
		_face(foot - side, foot + side, foot + side + recess, foot - side + recess, alloy, finish)
		_face(crown - side + recess, crown + side + recess, crown + side, crown - side, alloy, back)
		for i in 7:
			var pos := axis * lerpf(-opening + 0.043, opening - 0.043, float(i) / 6.0)
			var blade := axis * 0.043
			var a := foot + pos - blade
			var b := foot + pos + blade
			var c := crown + pos + blade
			var d := crown + pos - blade
			_face(a, b, c, d, alloy, finish)
			_face(a, a + recess, d + recess, d, 16, back)
			_face(b + recess, b, c, c + recess, 16, back)
		_panel(lo.x, hi.x, head, top - 0.112, 16, finish.darkened(0.33))
		_panel(lo.x, hi.x, top - 0.112, top, alloy, finish)
		entries[lot.id] = {"origin":origin, "front":front, "axis":axis, "half":half,
			"height":height, "district":district, "bays":bays, "seed":seed, "span":Vector2(lo.x, hi.x)}
		return removed


static func build(world: Dictionary, tile_metres: float, terrain_height := Callable(), excluded := {}, kit: RefCounted = null) -> Dictionary:
	var survey: Dictionary = world.get("vaderland", {})
	var quarter: Dictionary = survey.get("quarter", {})
	var meridian: bool = world.get("id") == "vaderland-33-meridian" and world.get("displayed_world_sha256") == preload("res://world/meridian_links.gd").PINS["vaderland-33-meridian"]
	var city_lights: bool = not survey.get("city_lights", {}).is_empty()
	var obstacles: Array = world.get("obstacles", [])
	var meshes: Array[ArrayMesh] = []
	var result := {"meshes": meshes, "ids": {}, "stats": {}, "signs": null, "entrances":{}}
	if quarter.is_empty() or tile_metres <= 0.0:
		return result

	var retained := {}
	for id: String in quarter.get("retained", []):
		retained[id] = true
	var parcel_names := {}
	var parcels := {}
	var lots := {}
	if city_lights:
		# Meridian grades the lot and all its solids together, while datum_m
		# remains the historical pre-grade survey. The finished entrance is
		# the origin for an entire stack, including its wrapped side walls.
		var finished_floors := {}
		for lot: Dictionary in quarter.get("lots", []):
			if lot.has_all(["id", "datum"]):
				finished_floors[str(lot.id).trim_suffix("-shops")] = float(lot.datum)
				if lot.has_all(["street", "front", "door"]):
					lots[lot.id] = lot
		var parcel_pattern := RegEx.create_from_string("^(market-block-\\d+|ward-\\d+-\\d+-\\d+|courtyard-\\d+-\\d+-\\d+)(?:-|$)")
		var crown_pattern := RegEx.create_from_string("-(?:body|crown)$")
		for obstacle: Dictionary in obstacles:
			var id: String = obstacle["id"]
			var match_result := parcel_pattern.search(id)
			var parcel_id := ""
			if match_result != null:
				parcel_id = match_result.get_string(1)
			elif id.begins_with("courtyard-"):
				parcel_id = crown_pattern.sub(id, "")
			if parcel_id.is_empty():
				continue
			parcel_names[id] = parcel_id
			if not parcels.has(parcel_id):
				parcels[parcel_id] = Vector3(_parcel_seed(parcel_id), INF, -INF)
			var parcel: Vector3 = parcels[parcel_id]
			var centre_height: float = obstacle["center"][2]
			var half_height: float = obstacle["half"][2]
			parcel.y = minf(parcel.y, float(finished_floors.get(parcel_id, obstacle.get("datum_m", centre_height - half_height))))
			parcel.z = maxf(parcel.z, centre_height + half_height)
			parcels[parcel_id] = parcel

	var batches := {}
	var authored_extents := {}
	for obstacle: Dictionary in obstacles:
		var id: String = obstacle["id"]
		var stack := _tower_stack(id)
		if stack.is_empty() or excluded.has(id):
			continue
		var height: float = obstacle["center"][2]
		var half_height: float = obstacle["half"][2]
		var span: Vector2 = authored_extents.get(stack, Vector2(INF, -INF))
		authored_extents[stack] = Vector2(minf(span.x, height - half_height), maxf(span.y, height + half_height))
	var ids: Dictionary = result["ids"]
	var kinds := {}
	var geometry_groups := {"avenue": 0, "market": 0, "authored": 0}
	for obstacle: Dictionary in obstacles:
		var id: String = obstacle["id"]
		var motion: Dictionary = obstacle.get("motion", {})
		var vesper: bool = id.begins_with("vesper-") and motion.get("name") == "vesper-sunshade" and float(motion.get("period_s", 0.0)) > 0.0
		if excluded.has(id) or (obstacle.has("motion") and not vesper) or obstacle.has("source_visual"):
			continue
		var parcel_id: String = parcel_names.get(id, "")
		var market := bool(obstacle.get("city", false)) or retained.has(id)
		var avenue := not parcel_id.is_empty()
		var skin: String = obstacle.get("skin", "")
		var authored := not avenue and not market
		var plaza := id.begins_with("plaza-") and PLAZA_STYLES.has(skin)
		if authored and (not (DISTRICT_STYLES.has(skin) or plaza) or obstacle.get("kind") != "mesh"):
			continue

		var centre_world: Array = obstacle["center"]
		var half: Array = obstacle["half"]
		var centre := _to_scene(centre_world)
		var seed := _parcel_seed(id)
		var datum := float(obstacle.get("datum_m", float(centre_world[2]) - float(half[2])))
		var roof := float(centre_world[2]) + float(half[2])
		var tint := Color.from_string(obstacle.get("color", ""), Color("68767b")).srgb_to_linear()
		var kind: int
		var tile_width: float
		var group: String
		if authored:
			var finish: Array = PLAZA_STYLES[skin] if plaza else DISTRICT_STYLES[skin]
			kind = finish[0]
			tint = Color(finish[1]).srgb_to_linear()
			tile_width = tile_metres
			group = "authored"
		else:
			if avenue:
				var parcel: Vector3 = parcels[parcel_id]
				seed = parcel.x
				datum = parcel.y
				roof = parcel.z
			else:
				seed = fposmod(absf(sin(centre_world[0] * 0.741 + centre_world[1] * 0.274) * 937.333), 1.0)
				if not obstacle.has("datum_m") and terrain_height.is_valid():
					datum = terrain_height.call(Vector2(centre.x, -centre.z))
			var is_podium := float(half[2]) < 12.0 and (not avenue or absf(centre.y - float(half[2]) - datum) < 1.0)
			kind = MARKET_STYLES.get(skin, 0 if is_podium else 5)
			tile_width = 230.0 if market else 920.0
			group = "avenue" if avenue else "market"

		var tile := Vector3i(floori(centre.x / tile_width), floori(-centre.z / tile_width), int(tile_width))
		if not batches.has(tile):
			batches[tile] = Batch.new()
		var batch: Batch = batches[tile]
		var before := batch.positions.size()
		var tenant := float(obstacle.get("tenancy", floorf(seed * 4.0)))
		var shader_style := kind + 32 if group == "market" else kind
		var style := Vector4(shader_style, tenant, seed, roof - datum)
		var stack := _tower_stack(id) if authored else ""
		var span: Vector2 = authored_extents.get(stack,
			Vector2(float(centre_world[2]) - float(half[2]), float(centre_world[2]) + float(half[2])))
		var envelope := Vector4(span.x, span.y, 2.0 * maxf(half[0], half[1]),
			_parcel_seed(stack) if not stack.is_empty() else seed)
		# Avenue walls already carry their parcel seed in CUSTOM0.z. Keep Road's
		# ward discriminator separate so the tenancy and seed stay unchanged.
		if avenue:
			envelope.w = 1.0 if parcel_id.begins_with("ward-") else 0.0
		elif vesper:
			# The Vesper vanes share the timed pivot from district.js, including
			# the steel turntable. Only the 37 surveyed moving solids rotate.
			var pivot := _to_scene(motion.origin)
			envelope = Vector4(pivot.x, pivot.z, pivot.y, float(motion.period_s))
			style.x = 27 if skin == "city17brass" else 28 if skin == "city17titanium" else 29
		elif plaza:
			envelope = Vector4(centre.x, centre.z, centre.y, float(half[2]))
			style.y = 1.0 if id == "plaza-compass" or id.begins_with("plaza-canopy-") else 0.0
		elif id.begins_with("court-column-"):
			style.x = 30
		var frontage_id := str(obstacle.get("parent", "")) if id.ends_with("-awning") else id
		if id.ends_with("-upper") or id.ends_with("-shaft") or id.ends_with("-lantern") \
				or id.ends_with("-podium") or id.ends_with("-twin-1") or id.ends_with("-twin1"):
			frontage_id = parcel_id + "-shops"
		_append_shell(batch, obstacle, centre, datum, tint, style, envelope, avenue, authored,
			lots.get(frontage_id, {}), terrain_height, result.entrances, meridian, kit)
		if batch.positions.size() > before:
			ids[id] = true
			kinds[kind] = int(kinds.get(kind, 0)) + 1
			geometry_groups[group] += 1

	var belts := Vector3i.ZERO
	var triangles := 0
	for tile: Vector3i in batches:
		var batch: Batch = batches[tile]
		if batch.positions.is_empty():
			continue
		belts += batch.belt_styles
		var mesh := batch.finish()
		mesh.resource_name = "Meridian facade %sm %s,%s" % [tile.z, tile.x, tile.y]
		meshes.append(mesh)
		triangles += floori(batch.positions.size() / 3.0)
	var signs := _build_signs(quarter, survey.get("parallax_court", {}))
	result["signs"] = signs[0]
	result["stats"] = {"structures": ids.size(), "batches": meshes.size(), "triangles": triangles,
		"groups": geometry_groups, "styles": kinds, "signs": signs[1], "belt_styles": [belts.x,belts.y,belts.z]}
	return result


static func _parcel_seed(id: String) -> float:
	var value := 2166136261
	for index in range(id.length()):
		value = ((value ^ id.unicode_at(index)) * 16777619) & 0xffffffff
	return float(value) / 4294967296.0


static func _tower_stack(id: String) -> String:
	if id.begins_with("meridian-"):
		var floor_marker := id.rfind("-floor-")
		if floor_marker > 0 and id.substr(floor_marker + 7).is_valid_int():
			return id.left(floor_marker)
	if id.begins_with("parallax-wing-") and id.get_slice_count("-") >= 4:
		return id.left(id.rfind("-"))
	return ""


static func _to_scene(point: Array) -> Vector3:
	return Vector3(point[0], point[2], -point[1])


static func _append_shell(
	batch: Batch, obstacle: Dictionary, centre: Vector3, datum: float,
	tint: Color, style: Vector4, envelope: Vector4, avenue: bool, authored: bool,
	lot: Dictionary, terrain_height: Callable, entries: Dictionary, meridian := false, kit: RefCounted = null
) -> void:
	var shell_kind: String = obstacle.get("kind", "")
	var vertices: Array = obstacle.get("vertices", [])
	var faces: Array = obstacle.get("faces", [])
	var half: Array = obstacle["half"]
	var id := str(obstacle.id)
	var folded: bool = avenue and shell_kind=="box" and lot.is_empty() \
		and (id.begins_with("ward-") or id.begins_with("courtyard-")) \
		and minf(half[0],half[1])>4. and half[2]>2.
	if shell_kind == "box" or shell_kind == "cylinder":
		var serviced: bool = kit!=null and avenue and shell_kind=="cylinder" and kit.peripheral(centre) and id.begins_with("ward-") and id.right(1).is_valid_int()
		var shell := _prism(half, shell_kind == "box", id if avenue and not folded else "", style.z, serviced)
		vertices = shell[0]
		faces = shell[1]
	if vertices.is_empty() or faces.is_empty():
		return

	var corners := PackedVector3Array()
	for point: Array in vertices:
		corners.append(_to_scene(point))
	var wall: PackedFloat32Array
	var perimeter := TAU
	if kit != null and shell_kind == "cylinder" and avenue:
		kit.collar(id,centre,half)
	var use_round_uv := not authored and (shell_kind == "mesh" or shell_kind == "cylinder")
	if avenue:
		var projected := _wall_perimeter(vertices)
		perimeter = projected[0]
		wall = projected[1]
		envelope.z = perimeter
		if style.x == 6.0:
			envelope = Vector4(centre.x, centre.z, half[0], half[1])
	elif use_round_uv:
		for point: Array in vertices:
			wall.append(atan2(float(point[1]) / maxf(0.001, half[1]), float(point[0]) / maxf(0.001, half[0])))

	var smooth := str(obstacle.get("skin")) == "parallaxGlass"
	var normals := PackedVector3Array()
	var average := PackedVector3Array()
	if smooth:
		average.resize(vertices.size())
		for face: Array in faces:
			var normal := _face_normal(corners, face)
			normals.append(normal)
			for index: int in face:
				average[index] += normal

	var openings: Array[int] = []
	var promenade := meridian and absf(centre.x) < 335. and -centre.z > 620. and -centre.z < 3050.
	var second_row := meridian and absf(centre.x) >= 335. and absf(centre.x) < 700. and -centre.z > 620. and -centre.z < 3050.
	var high_rise := (promenade or second_row) and id.begins_with("ward-") and id.ends_with("-body") and float(half[2]) > 15.
	if folded:
		Frontage.new().ward(batch,corners,centre,datum,tint,style,envelope,wall,id,high_rise,kit)
		for n in faces.size():
			var tri: Array = faces[n]
			if corners[int(tri[0])].y != corners[int(tri[2])].y:
				openings.append(n)
	elif high_rise and shell_kind == "cylinder" and avenue:
		openings = Frontage.new().drum(batch,corners,faces,centre,datum,style,tint,envelope,wall)
	elif meridian and authored and id.begins_with("meridian-") and obstacle.get("skin") in ["twist","lantern","sail","flute","beacon"]:
		openings = Frontage.new().civic(batch,corners,faces,centre,style,tint,envelope,id,obstacle.skin)
		if obstacle.skin == "beacon" and not openings.is_empty():
			style.x = 15 # Retained bevel and solid cap of the housing.
	elif authored and (str(obstacle.id).begins_with("operations-facade-") or str(obstacle.id).begins_with("operations-cab-")):
		openings = Frontage.new().curtain(batch, corners, faces, centre, obstacle.id, style.z)
	elif not lot.is_empty() and str(obstacle.id).ends_with("-awning"):
		openings = Frontage.new().soffit(batch, corners, faces, centre, lot, style.z)
	elif not lot.is_empty() and obstacle.id != lot.id:
		var tower := style.x == 5.0
		var trade: bool = obstacle.get("skin","") in ["workrooms","masonry"]
		var gallery: bool = trade or tower or obstacle.id.ends_with("-podium") or lot.street in ["Meridian Avenue","Exchange Boulevard"] or style.z > 0.72
		var market_upper := promenade and id.begins_with("market-block-") and id.ends_with("-upper")
		if gallery or market_upper:
			openings = Frontage.new().gallery(batch, corners, faces, centre, datum, tint, style, envelope, wall,
				tower,promenade and gallery,lot if market_upper else {})
	elif not lot.is_empty():
		openings = Frontage.new().cut(batch, corners, faces, centre, lot, terrain_height, style.z, entries, meridian)
	for face_number in range(faces.size()):
		if face_number in openings:
			continue
		var face: Array = faces[face_number]
		var normal := normals[face_number] if smooth else _face_normal(corners, face)
		if normal.is_zero_approx():
			continue
		var x := int(face[0])
		var y := int(face[1])
		var z := int(face[2])
		var split_seam := false
		if not wall.is_empty():
			split_seam = maxf(wall[x], maxf(wall[y], wall[z])) - minf(wall[x], minf(wall[y], wall[z])) > perimeter * 0.5
		# Godot uses clockwise front faces. The sampled normal still points outwards.
		for index: int in [x, z, y]:
			var point: Vector3 = corners[index] + centre
			var along := corners[index].x
			var height := point.y - datum
			if authored:
				along = -point.z if absf(normal.x) > absf(normal.z) else point.x
				if style.x == 12.0:
					along = -point.z * 0.76 + point.x * 0.65
				height = point.y
			elif absf(normal.y) < 0.99875:
				if avenue:
					along = wall[index]
					if split_seam and along < perimeter * 0.5:
						along += perimeter
				elif use_round_uv:
					var phase := wall[index]
					if split_seam and phase < 0.0:
						phase += TAU
					along = phase * (float(half[0]) + float(half[1])) * 0.5
				elif absf(normal.x) > absf(normal.z):
					along = -corners[index].z
			var shaded_normal := average[index].normalized() if smooth and absf(normal.y) < 0.92 else normal
			batch.vertex(point, shaded_normal, Vector2(along, height), tint, style, envelope)


static func _face_normal(corners: PackedVector3Array, face: Array) -> Vector3:
	var a := corners[int(face[0])]
	return (corners[int(face[1])] - a).cross(corners[int(face[2])] - a).normalized()


static func _prism(half: Array, box: bool, id := "", seed := 0.0, serviced := false) -> Array:
	var a: float = half[0]
	var b: float = half[1]
	var c: float = half[2]
	var vertices := []
	var faces := []
	var count := 4 if box else CYLINDER_FACETS
	var rectangle := [[-a, -b], [a, -b], [a, b], [-a, b]]
	# Recess clerestories below the original landable footprint. Keep
	# the exact cap, base and every leading corner of the collision hull.
	var profile := [Vector2(-c, 0), Vector2(c, 0)]
	var court := id.begins_with("courtyard-")
	var crown := id.ends_with("-crown") or id.ends_with("-loft")
	var ward := id.begins_with("ward-")
	if (court or ward or crown) and minf(a, b) > 1.5 and c > 1.1:
		var drop := minf(c * 0.67, 1.45 + seed * 2.05)
		var inset := 0.20 if court else 0.32 if crown else 0.26
		profile = [Vector2(-c, 0), Vector2(c - drop, 0), Vector2(c - drop + 0.16, inset),
			Vector2(c - 0.39, inset), Vector2(c - 0.22, 0), Vector2(c, 0)]
		if box and minf(a,b)>5.0 and c>2.4:
			# A chamfered bearing and a recessed two-part weather ledge
			# keep the original lower corners, landing cap and roof edge.
			profile = [Vector2(-c,0),Vector2(-c+0.45,0),Vector2(-c+0.59,0.19),
				Vector2(-c+0.78,0.19),Vector2(-c+0.84,0)]+profile.slice(1)
	if serviced and c>2.75:
		profile=[Vector2(-c,0),Vector2(-c+.25,0),Vector2(-c+.45,.98),
			Vector2(c-1.66,.98),Vector2(c-1.49,.26),Vector2(c-.39,.26),Vector2(c-.22,0),Vector2(c,0)]
	for ring: Vector2 in profile:
		var h := ring.x
		for i in range(count):
			if box:
				vertices.append([signf(rectangle[i][0]) * (a - ring.y), signf(rectangle[i][1]) * (b - ring.y), h])
			else:
				var angle := TAU * i / count
				vertices.append([(a - ring.y) * cos(angle), (a - ring.y) * sin(angle), h])
	var top := count * (profile.size() - 1)
	for i in range(count):
		var j := (i + 1) % count
		for base in range(0, top, count):
			faces.append([base + i, base + j, base + count + j])
			faces.append([base + i, base + count + j, base + count + i])
		if i > 0 and i < count - 1:
			faces.append([0, i + 1, i])
			faces.append([top, top + i, top + i + 1])
	return [vertices, faces]


static func _wall_perimeter(vertices: Array) -> Array:
	var points: Array[Vector2] = []
	for v: Array in vertices:
		points.append(Vector2(v[0], v[1]))
	points.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		return a.x < b.x or (a.x == b.x and a.y < b.y))
	var unique: Array[Vector2] = []
	for point in points:
		if unique.is_empty() or point != unique.back():
			unique.append(point)
	var ring := _hull_chain(unique)
	unique.reverse()
	ring.append_array(_hull_chain(unique))
	var edges: Array[Vector2] = []
	var offsets := PackedFloat32Array()
	var length := 0.0
	for index in range(ring.size()):
		var edge := ring[(index + 1) % ring.size()] - ring[index]
		edges.append(edge)
		offsets.append(length)
		length += edge.length()
	var along := PackedFloat32Array()
	along.resize(vertices.size())
	for index in range(vertices.size()):
		var vertex: Array = vertices[index]
		var ray := Vector2(vertex[0], vertex[1])
		for k in range(edges.size()):
			var determinant := ray.cross(edges[k])
			if determinant <= 0.0000000001:
				continue
			var fraction := ring[k].cross(ray) / determinant
			if fraction >= -0.000001 and fraction <= 1.000001:
				along[index] = offsets[k] + clampf(fraction, 0.0, 1.0) * edges[k].length()
				break
	return [length, along]


static func _hull_chain(points: Array[Vector2]) -> Array[Vector2]:
	var chain: Array[Vector2] = []
	for point in points:
		while chain.size() >= 2:
			var a := chain[-2]
			var b := chain[-1]
			if (b - a).cross(point - a) > 0.00000001:
				break
			chain.pop_back()
		chain.append(point)
	if not chain.is_empty():
		chain.pop_back()
	return chain

static func _build_signs(quarter: Dictionary, court: Dictionary) -> Array:
	var positions := PackedVector3Array()
	var uv := PackedVector2Array()
	for sign: Dictionary in quarter.get("signs", []):
		var xy: Array = sign["xy"]
		var front: Array = sign["front"]
		var position := Vector3(float(xy[0]) + float(front[0]) * 0.055, float(sign["height_m"]),
			-(float(xy[1]) + float(front[1]) * 0.055))
		var axis := Vector3(-float(front[1]), 0.0, -float(front[0]))
		_append_sign(positions, uv, position, axis, Vector2(float(sign["width_m"]), 1.18), sign["name"])
	if court.has_all(["door", "front", "axis", "datum"]):
		var door: Array = court["door"]
		var front: Array = court["front"]
		var axis: Array = court["axis"]
		var position := Vector3(float(door[0]) + float(front[0]) * 0.19, float(court["datum"]) + 6.41,
			-(float(door[1]) + float(front[1]) * 0.19))
		_append_sign(positions, uv, position, Vector3(-float(axis[0]), 0.0, float(axis[1])),
			Vector2(10.8, 1.32), "PARALLAX EXCHANGE")
	if positions.is_empty():
		return [null, 0]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_TEX_UV] = uv
	var mesh := ArrayMesh.new()
	mesh.resource_name = "Meridian surveyed storefront signs"
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := StandardMaterial3D.new()
	material.albedo_texture = SIGN_TEXTURE
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mesh.surface_set_material(0, material)
	return [mesh, floori(positions.size() / 6.0)]


static func _append_sign(
	positions: PackedVector3Array, uv: PackedVector2Array, position: Vector3,
	axis: Vector3, size: Vector2, text: String
) -> void:
	var row := SignAtlas.NAMES.find(text)
	if row < 0:
		return
	var rows := float(SignAtlas.NAMES.size())
	for corner: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]:
		positions.append(position + axis * (corner.x - 0.5) * size.x + Vector3.UP * (0.5 - corner.y) * size.y)
		# Half-texel padding keeps neighbouring rows out of the sign at the atlas edge.
		uv.append(Vector2(lerpf(0.5 / 1024.0, 1.0 - 0.5 / 1024.0, corner.x),
			(row + lerpf(0.5 / 128.0, 1.0 - 0.5 / 128.0, corner.y)) / rows))
