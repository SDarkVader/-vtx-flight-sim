extends RefCounted
## Render-only stationing. Retain every surveyed centreline control point.
## Generate the same edge vectors for ownership, asphalt, paint and lamps.
const Ownership := preload("res://world/meridian_road_ownership.gd")
const ROAD_TYPES := ["street","boulevard","arterial","local","lane","track","viaduct"]
const APPROACHES := ["Gallery east approach","Gallery west approach"]
const EXITS := ["Cathedral Grand Loop access","Cathedral Grand Loop return",
	"Cathedral Switchback access","Cathedral Switchback return","Cathedral east return",
	"Cathedral west return","Proving ground access"]
const RETURN := "Proving Apron Grand Loop return to Gallery east approach"
const BRIDGES := ["Falls bridge","Crown viaduct","Sound crossing"]
const SCALE := 80.0
const ROAD_STEP := 12.0

var points: Array[PackedVector2Array] = []
var joins: Array[PackedVector2Array] = []
var feathers: Array[Dictionary] = []
var gallery: Ownership
var transitions: Array[Dictionary] = []
var _obstacles := {}
var _plans := {}
var _names := []
var _paving := {}
var _paint := {}
var _base := PackedFloat32Array()
var _gallery_approaches := {}
var _length := {}
var _seams := {}


func plan(surveyed: Array, routes: Array, obstacles: Array,
		read: Callable, miter: Callable) -> Dictionary:
	var started := Time.get_ticks_usec()
	points.clear()
	joins.clear()
	feathers.clear()
	transitions.clear()
	_names.clear()
	_plans.clear()
	_paving.clear()
	_paint.clear()
	_base.clear()
	_gallery_approaches.clear()
	_length.clear()
	_seams.clear()
	gallery = Ownership.new(Rect2(2400,-4610,2580,1140))
	var nodes := {}
	for i in surveyed.size():
		var road: Dictionary = surveyed[i]
		var p: PackedVector2Array = read.call(road)
		points.append(p)
		joins.append(miter.call(p) if p.size()>1 else PackedVector2Array())
		_names.append(str(road.get("name","")))
		_base.append(float(road.get("width_m",0.0)))
		_register(nodes,road,p,i)
	for route: Dictionary in routes:
		if route.get("name") == "Falls bridge" and not _names.has("Falls bridge"):
			_register(nodes,route,read.call(route),-1)
	_index_obstacles(obstacles)
	for arms: Array in nodes.values():
		if arms.size()>1:
			_connect(arms)
	_obstacles.clear()
	for i: int in _plans:
		_resample(i,surveyed[i])
	# Separate road ownership at the Cathedral. The subordinate lines stop
	# at the express road boundary instead of painting over live lanes.
	for i in surveyed.size():
		var label: String = _names[i]
		if label in APPROACHES:
			_gallery_approaches[i] = true
			_length[i] = _distances(points[i])[-1]
		if label in APPROACHES or label in EXITS or label == "Sunset circuit":
			var priority := "boulevard" if label == "Sunset circuit" else ("arterial" if label in APPROACHES else "lane")
			gallery.add(i,{"kind":priority,"width_m":_base[i]},points[i],joins[i],ROAD_STEP)
	# This return is drawn separately below Gallery level. Its footprint
	# cuts the white edge only and never replaces the main running surface.
	for road: Dictionary in routes:
		if road.get("name") == RETURN:
			var p: PackedVector2Array = read.call(road)
			gallery.add(surveyed.size(),{"kind":"lane","width_m":road.width_m},p,miter.call(p),ROAD_STEP)
	return {"plan_ms":(Time.get_ticks_usec()-started)/1000.0,"connections":transitions.size(),"tapered_roads":feathers.size(),
		"gallery_approaches":_gallery_approaches.size()}


func _register(nodes: Dictionary, road: Dictionary, p: PackedVector2Array, i: int) -> void:
	if p.size()<2 or p[0].distance_to(p[-1])<0.05 or road.get("kind") not in ROAD_TYPES:
		return
	var label := str(road.get("name",""))
	var deck := road.has("deck_z_m")
	if (deck and label not in BRIDGES) or label in EXITS or label in APPROACHES:
		return
	var w := float(road.get("width_m",0.0))
	if w<=0.0:
		return
	var length := _distances(p)[-1]
	for end: int in [0,-1]:
		var at := p[end]
		var arm := p[1 if end==0 else -2]-at
		if arm.length()<0.1:
			continue
		var key := Vector2i((at*100.0).round())
		if not nodes.has(key):
			nodes[key] = []
		nodes[key].append({"id":i,"name":label,"pos":at,"end":end,"dir":arm.normalized(),
			"width":w,"first":arm.length(),"length":length,"deck":deck})


static func _distances(p: PackedVector2Array) -> PackedFloat64Array:
	var distances := PackedFloat64Array([0.0])
	for i in range(1,p.size()):
		distances.append(distances[-1]+p[i-1].distance_to(p[i]))
	return distances


func _index_obstacles(obstacles: Array) -> void:
	for o: Dictionary in obstacles:
		var c: Array = o.get("center",[])
		var h: Array = o.get("half",[])
		if c.size()<2 or h.size()<2:
			continue
		var half := Vector2(h[0],h[1])+Vector2.ONE*0.48
		var box := Rect2(Vector2(c[0],c[1])-half,half*2.0)
		var first := Vector2i((box.position/SCALE).floor())
		var last := Vector2i((box.end/SCALE).floor())
		for x in range(first.x,last.x+1):
			for y in range(first.y,last.y+1):
				var key := Vector2i(x,y)
				if not _obstacles.has(key):
					_obstacles[key] = []
				_obstacles[key].append([box,str(o.get("id",""))])


func _free(arm: Dictionary, maximum: float, run: float, bridge: String) -> bool:
	var p := points[int(arm.id)]
	var s := 0.0
	for k in p.size()-1:
		var a := p[k if arm.end==0 else -1-k]
		var b := p[k+1 if arm.end==0 else -2-k]
		var n := maxi(1,ceili(a.distance_to(b)/3.0))
		for j in n:
			var station := s+a.distance_to(b)*j/n
			if station>run:
				return true
			var centre := a.lerp(b,float(j)/n)
			var reach := lerpf(maximum,arm.width,smoothstep(0.0,run,station))*0.5+1.6
			var key := Vector2i((centre/SCALE).floor())
			for dx in range(-1,2):
				for dy in range(-1,2):
					for item: Array in _obstacles.get(key+Vector2i(dx,dy),[]):
						var rect: Rect2 = item[0]
						if centre.distance_squared_to(centre.clamp(rect.position,rect.end))<reach*reach:
							if bridge.is_empty() or not str(item[1]).begins_with(bridge+"-"):
								return false
		s += a.distance_to(b)
	return true


func _connect(arms: Array) -> void:
	# A tee has one continuing pair. Keep side streets, cycle paths and
	# parallel slip roads independent, even if their endpoint keys coincide.
	var best := -INF
	var narrow := {}
	var broad := {}
	for a: Dictionary in arms:
		for b: Dictionary in arms:
			if a.id==b.id or (a.deck and b.deck):
				continue
			var angle := absf(rad_to_deg(a.dir.angle_to(b.dir)))
			if angle<80.0 and not (a.deck or b.deck):
				continue
			var score := angle+minf(a.width,b.width)*0.50+maxf(a.width,b.width)*0.28
			if score>best:
				best = score
				narrow = a if a.width<b.width else b
				broad = b if a.width<b.width else a
	if narrow.is_empty() or is_equal_approx(narrow.width,broad.width):
		return
	var bridge := bool(narrow.deck or broad.deck)
	var target: Dictionary = broad if narrow.deck else narrow
	var other: Dictionary = narrow if narrow.deck else broad
	var change := float(broad.width)-float(narrow.width)
	# Smoothstep has maximum derivative 1.5. Allow at least 8 m of
	# longitudinal transition per metre of lateral movement where possible.
	var run := minf(maxf(30.0,change*6.0),float(target.length)*0.46)
	var road_id := int(target.id)
	if run<10.0:
		return
	var shoulder := bool(narrow.deck)
	if not shoulder and (not _free(narrow,broad.width,run,str(broad.name) if bridge else "") or
			_folds(narrow,broad.width,run)):
		if bridge:
			return
		target = broad
		other = narrow
		road_id = int(target.id)
		shoulder = true
		# The wider road now owns the taper. Recompute its available
		# length instead of inheriting the short feeder's cap.
		run = minf(maxf(30.,change*6.),float(target.length)*.46)
	if not bridge and not shoulder:
		var na := Vector2(-narrow.dir.y,narrow.dir.x)
		var nb := Vector2(-broad.dir.y,broad.dir.x)
		var joint := (na-nb)/maxf(0.01,1.0-na.dot(nb))
		var shift := absf(joint.dot(narrow.dir))*float(broad.width)*0.5
		if shift<0.80*minf(narrow.first,broad.first):
			_set_join(narrow,joint)
			_set_join(broad,-joint)
			# Pair *both* arms at the same mitre. The wider arm has no
			# width correction, but its paint must continue the merge.
			for arm: Dictionary in [narrow,broad]:
				var id := int(arm.id)
				if not _seams.has(id):
					_seams[id] = []
				var reach := minf(run,float(arm.length)*0.46)
				_seams[id].append({"at":arm.pos,"end":arm.end,"length":arm.length,
					"axis":Vector2(-joint.y,joint.x).normalized(),"run":reach,
					"split":change>6.4 and broad.width>=23.0,"wide":broad.width})
	if not _plans.has(road_id):
		_plans[road_id] = {}
	var spec := {"id":road_id,"to":other.name,"from":target.name,"end":target.end,
		"at":target.pos,"metres":run,"original":target.width,"target":other.width,
		"shoulder":shoulder,"bridge":bridge}
	_plans[road_id][target.end] = spec
	transitions.append(spec)


# Very tight urban curves can already have an inner radius smaller than
# half a carriageway. Move the merge paint onto the broad approach there.
func _folds(arm: Dictionary, widest: float, run: float) -> bool:
	var p := points[int(arm.id)]
	var j := joins[int(arm.id)]
	var distance := 0.0
	for k in p.size()-1:
		var start := k if arm.end==0 else -1-k
		var end := k+1 if arm.end==0 else -2-k
		var delta := p[end]-p[start]
		var axis := delta.normalized()
		var from := j[start]*lerpf(widest,arm.width,smoothstep(0.0,run,distance))
		distance += delta.length()
		var to := j[end]*lerpf(widest,arm.width,smoothstep(0.0,run,distance))
		if absf(axis.dot(to-from)) > delta.length()*1.90:
			return true
		if distance>=run:
			break
	return false


func _set_join(arm: Dictionary, v: Vector2) -> void:
	var id := int(arm.id)
	var index := int(arm.end)
	var scratch := joins[id]
	scratch[index] = v if index==0 else -v
	joins[id] = scratch
	if not _plans.has(id):
		_plans[id] = {}


# Preserve the 12 m subdivisions away from the actual merge. In particular,
# a city avenue can have a single 600 m segment and a 240 m throat.
static func _stations(a: float, b: float, length: float, profiles: Dictionary) -> PackedFloat64Array:
	var stations := PackedFloat64Array()
	if profiles.has(0) and a<profiles[0].metres:
		var last := minf(b,profiles[0].metres)
		var n := maxi(1,ceili((last-a)/clampf(profiles[0].metres/15.0,2.5,6.0)))
		for k in range(1,n+1):
			var s := lerpf(a,last,float(k)/n)
			if s-a>0.11 and b-s>0.11:
				stations.append(s)
	if profiles.has(-1) and length-b<profiles[-1].metres:
		var first := maxf(a,length-profiles[-1].metres)
		var n := maxi(1,ceili((b-first)/clampf(profiles[-1].metres/15.0,2.5,6.0)))
		for k in n:
			var s := lerpf(first,b,float(k)/n)
			if s-a>0.11 and b-s>0.11:
				stations.append(s)
	stations.append(b)
	return stations


func _resample(i: int, road: Dictionary) -> void:
	var profiles: Dictionary = _plans[i]
	if profiles.is_empty():
		return
	var p := points[i]
	var j := joins[i]
	var d := _distances(p)
	var new_p := PackedVector2Array()
	var new_j := PackedVector2Array()
	var full := PackedFloat32Array()
	var edge := PackedFloat32Array()
	for k in p.size()-1:
		var span := d[k+1]-d[k]
		var samples := _stations(d[k],d[k+1],d[-1],profiles)
		if k==0:
			samples.insert(0,0.0)
		for station in samples:
			var f := (station-d[k])/span if span>0.0 else 1.0
			var w := _base[i]
			for end: int in profiles:
				var spec: Dictionary = profiles[end]
				var offset := station if end==0 else d[-1]-station
				if offset<spec.metres:
					w = lerpf(spec.target,spec.original,smoothstep(0.0,spec.metres,offset))
			var paved := maxf(_base[i],w)
			full.append(paved)
			edge.append(w)
			new_p.append(p[k+1] if f>=1.0 else p[k].lerp(p[k+1],f))
			new_j.append(j[k].lerp(j[k+1],f)*(paved/_base[i]))
	points[i] = new_p
	joins[i] = new_j
	_paving[i] = full
	_paint[i] = edge
	if full.has(_base[i]) and full.count(_base[i]) != full.size():
		feathers.append({"points":new_p,"widths":full,"kind":road.kind})


func has(i: int) -> bool:
	return _plans.has(i) or gallery.has(i)


# Keep the two asphalt batches independent. Blend their binder and
# reflection normals across the actual mitre, including clipped vertices.
# Vertex alpha is a categorical paving material. Never interpolate it.
func blend(sheet: RefCounted, first: int, i: int, station: float, length: float, tint: Color) -> void:
	if not _seams.has(i):
		return
	for join: Dictionary in _seams[i]:
		var d := station if join.end==0 else float(join.length)-station-length
		var radius := minf(36.0,float(join.run)*0.8)
		if d>radius*1.6+float(join.wide)*0.6:
			continue
		var mix_color := Color("#3d444b")
		mix_color.a = tint.a
		var height: Callable = sheet.terrain_height
		var normal_axis: Vector2 = join.axis
		for k in range(first,sheet.points.size()):
			var v: Vector3 = sheet.points[k]
			var p := Vector2(v.x,-v.z)
			var delta: Vector2 = p-join.at
			var distance := maxf(absf(delta.dot(normal_axis)),delta.length()-float(join.wide))
			if distance>=radius:
				continue
			var factor := smoothstep(0.0,radius,distance)
			sheet.colors[k] = mix_color.lerp(tint,factor)
			# A centred survey gradient avoids a light discontinuity where
			# strips on opposite arms use different triangle diagonals.
			var dx := float(height.call(p+Vector2(2,0)))-float(height.call(p-Vector2(2,0)))
			var dy := float(height.call(p+Vector2(0,2)))-float(height.call(p-Vector2(0,2)))
			var normal := Vector3(-dx,4.0,dy).normalized()
			sheet.normals[k] = normal.lerp(sheet.normals[k],factor).normalized()


func active(i: int, segment: int) -> bool:
	if _gallery_approaches.has(i) or _seams.has(i):
		return true
	if not _paint.has(i):
		return false
	var widths: PackedFloat32Array = _paint[i]
	return widths[segment]!=_base[i] or widths[segment+1]!=_base[i]


func width(i: int, segment: int, f: float) -> float:
	if not _paving.has(i):
		return _base[i]
	var row: PackedFloat32Array = _paving[i]
	return lerpf(row[segment],row[segment+1],f)


func add_footway_exclusions(links: Ownership) -> void:
	for i: int in _paving:
		links.add(100000+i,{"kind":"street","width_m":_base[i]},points[i],joins[i],ROAD_STEP)


func paint(batch: RefCounted, corners: Array[Vector3], marks: Array, original: float,
		station: float, length: float, ownership: Ownership, i: int, segment: int,
		start_fraction: float, end_fraction: float, drape: Callable) -> int:
	var width0 := width(i,segment,start_fraction)
	var width1 := width(i,segment,end_fraction)
	var line0 := width0
	var line1 := width1
	var is_gallery := _gallery_approaches.has(i)
	if _paint.has(i):
		var edge: PackedFloat32Array = _paint[i]
		line0 = lerpf(edge[segment],edge[segment+1],start_fraction)
		line1 = lerpf(edge[segment],edge[segment+1],end_fraction)
	var drawn := 0
	var phase := station
	var fade0 := 1.0
	var fade1 := 1.0
	if is_gallery:
		var west: bool = _names[i] == "Gallery west approach"
		if west:
			phase -= float(_length[i])
		fade0 = smoothstep(0.0,24.0,absf(phase))
		fade1 = smoothstep(0.0,24.0,absf(phase+length))
	var lines: Array = marks.duplicate()
	if not is_gallery:
		if marks.is_empty():
			# Narrow alleys and tracks acquire a short edge line at the join.
			for side: float in [-1.0,1.0]:
				lines.append([side*(original*0.5-0.64),0.23,Color(0.69,0.68,0.62),0.0,0.0])
	# A single yellow warning stripe spans the actual bend. Carry lane
	# dividers through the join and peel them out to the edge on both
	# arms, with their dash clocks meeting in the middle of a dash.
	var centre0 := 0.0
	var centre1 := 0.0
	var fork0 := 0.0
	var fork1 := 0.0
	var split_phase := station
	if _seams.has(i):
		for join: Dictionary in _seams[i]:
			var s := station if join.end==0 else station-float(join.length)
			var run := float(join.run)
			if minf(absf(s),absf(s+length))>=run:
				continue
			var warning := minf(34.0,run)
			centre0 = maxf(centre0,1.0-smoothstep(0.0,warning,absf(s)))
			centre1 = maxf(centre1,1.0-smoothstep(0.0,warning,absf(s+length)))
			if join.split:
				split_phase = s+1.4
				fork0 = 1.0-smoothstep(0.0,run,absf(s))
				fork1 = 1.0-smoothstep(0.0,run,absf(s+length))
	if maxf(fork0,fork1)>0.001:
		for side: float in [-1.0,1.0]:
			lines.append([side,0.18,Color(0.79,0.77,0.66),7.5,2.8,true])
	for line: Array in lines:
		var lateral := float(line[0])
		var outer := line.size()==5 and absf(absf(lateral)-(original*0.5-0.64)) < 0.01
		var a := signf(lateral)*(line0*0.5-lerpf(0.27,0.64,fade0)) if outer else lateral
		var b := signf(lateral)*(line1*0.5-lerpf(0.27,0.64,fade1)) if outer else lateral
		var thickness := float(line[1])
		var tunnel_width := (0.14 if absf(lateral)<1.0 else 0.18) if is_gallery else thickness
		var band0 := lerpf(tunnel_width,thickness,fade0)*0.5
		var band1 := lerpf(tunnel_width,thickness,fade1)*0.5
		var origin := phase
		var warning := is_zero_approx(lateral) and maxf(centre0,centre1)>0.0
		if warning:
			band0 = lerpf(band0,0.235,centre0)
			band1 = lerpf(band1,0.235,centre1)
		elif line.size()==6:
			origin = split_phase
			a = lateral*lerpf(line0*0.5-0.64,line0*0.25,fork0)
			b = lateral*lerpf(line1*0.5-0.64,line1*0.25,fork1)
			band0 *= smoothstep(0.0,0.16,fork0)
			band1 *= smoothstep(0.0,0.16,fork1)
		# Paint measures in metres independent of the taper and centreline
		# miter. Use the same width interpolation that emitted the paving.
		var left0 := corners[0].lerp(corners[3],0.5+(a-band0)/width0)
		var left1 := corners[1].lerp(corners[2],0.5+(b-band1)/width1)
		var right0 := corners[0].lerp(corners[3],0.5+(a+band0)/width0)
		var right1 := corners[1].lerp(corners[2],0.5+(b+band1)/width1)
		var tint: Color = line[2]
		tint.a = 0.0
		var step := float(line[3])
		if warning:
			step = 0.0
			tint = tint.lerp(Color(0.82,0.69,0.44,0.0),0.5*(centre0+centre1))
		var dash := origin if step==0.0 else floorf(origin/step)*step
		while dash<origin+length:
			var u := maxf(0.0,(dash-origin)/length)
			var v := 1.0 if step==0.0 else minf(1.0,(dash+float(line[4])-origin)/length)
			if v-u>0.001:
				var footprint := PackedVector2Array()
				for vertex: Vector3 in [left0.lerp(left1,u),left0.lerp(left1,v),right0.lerp(right1,v),right0.lerp(right1,u)]:
					footprint.append(Vector2(vertex.x,-vertex.z))
				if ownership!=null and (not is_gallery or outer):
					drape.call(batch,ownership,i,footprint,tint,false)
				else:
					batch.drape_polygon(footprint,tint)
				drawn += 1
			if step==0.0:
				break
			dash += step
	return drawn
