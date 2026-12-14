extends Node3D
## Native finishes for the outlying surveys. Register the original convex hulls
## exactly once. Only the open spans need a new underside below the street mesh.
const Frames := preload("res://world/vertical_loops.gd")
const Finish := preload("res://world/vaderland_outlying_sites.gdshader")
const Station := preload("res://world/east_ridge_station.gdshader")
const Gallery := preload("res://world/lantern_gallery.gd")
const Ridge := preload("res://world/east_ridge_architecture.gd")
const RaceFinish := preload("res://world/vaderland_race_surfaces.gdshader")
const RACE_COATS := {"rampDeck":0, "waterRamp":1, "trailRamp":2, "slipway":3, "raceRock":4, "basaltShelf":5}
const SPANS := ["Sound crossing", "Crown viaduct"]
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK

enum Coat { STONE, BASALT, STEEL, ALLOY, APRON, GLASS, LAMP, PAINT, SHAFT, BAY,
	TIMBER, RECESS, MARK, LOCK, WORK, WARNING }
const SURFACES := {
	"eastStone": [Coat.STONE, "#a19e96"], "eastBasalt": [Coat.BASALT, "#68605b"],
	"eastSteel": [Coat.STEEL, "#455060"], "eastAmberGlass": [Coat.GLASS, "#334454"],
	"eastApron": [Coat.APRON, "#565861"],
	"yardStone": [Coat.STONE, "#908b82"], "yardMetal": [Coat.STEEL, "#3c464f"],
	"blacksteel": [Coat.STEEL, "#363a45"], "crestsilver": [Coat.ALLOY, "#bac5cc"],
}
# Corresponding linear radiances in cathedral-east.js and meridian-yard.js.
const LAMPS := {
	"eastGold": Vector3(3.20,1.03,0.23), "eastCream": Vector3(2.35,1.48,0.68),
	"eastViolet": Vector3(0.70,0.32,2.72), "yardAmber": Vector3(2.42,0.94,0.27),
	"yardTeal": Vector3(0.17,1.50,1.49),
	"velocityCyan": Vector3(0.24,1.70,2.76), "velocityViolet": Vector3(1.56,0.62,2.75),
}

var owned_ids := {}
var stats := {"station_batches": 0, "glazing_batches": 0, "workshops": 0,
	"paddock": 0, "yard": 0, "velocity": 0, "velocity_lenses": 0,
	"signs": 0, "spans": {}, "race_hulls": {}, "race_posts": 0, "banners": 0, "speedway_panels": 0, "approach_seats": 0}
var _finish := ShaderMaterial.new()
var _bays := Bays.new()


func build(world: Dictionary, resort: Node3D, night: float, mitres: Callable, terrain := Callable()) -> void:
	name = "East Ridge, race facilities and elevated roads"
	_stations(resort, night)
	_finish.shader = Finish
	_finish.set_shader_parameter("granite", Frames.GRANITE)
	_finish.set_shader_parameter("alloy", Frames.ALLOY)
	_finish.set_shader_parameter("asphalt", Frames.ASPHALT)
	_finish.set_shader_parameter("night_amount", night)
	_finish.set_shader_parameter("offices",preload("res://world/facade_textures/meridian-offices.webp"))
	if terrain.is_valid():
		stats.alpine_joinery = Ridge.new().fit(self,resort,terrain,_finish)
	var survey: Dictionary = world.vaderland
	var paddock := Frames.Batch.new()
	var yard := Frames.Batch.new()
	var speedway := Frames.Batch.new()
	var race := Frames.Batch.new()
	var race_posts := Frames.Batch.new()
	var race_wards := {}
	var lantern: Dictionary = survey.get("lantern_race", {})
	var sectors := {}
	var seats := {}
	var spans := {}
	for span: Dictionary in survey.get("spans", []):
		spans[span.name] = span
	var sources := {}
	var panels: Array[Dictionary] = []
	for solid: Dictionary in world.get("obstacles", []):
		var key := str(solid.id)
		if key.begins_with("east-") or key.begins_with("yard-"):
			sources[key] = solid
		elif key.begins_with("velocity-"):
			var tile := Vector2i(floori(solid.center[0]/450.0), floori(solid.center[1]/450.0))
			if not sectors.has(tile):
				sectors[tile] = Frames.Batch.new()
			_hull(sectors[tile], solid, "velocity", {})
		elif key.begins_with("nbr-") and solid.get("skin") == "rampDeck":
			var ward := key.get_slice("-",1)
			if not race_wards.has(ward):
				race_wards[ward] = Frames.Batch.new()
			_race_hull(race_wards[ward],solid)
		elif key.begins_with("lr-"):
			if solid.get("kind") == "mesh" and RACE_COATS.has(solid.get("skin")):
				_race_hull(race,solid)
			elif solid.get("kind") == "cylinder" and solid.get("role") == "architecture":
				_race_post(race_posts,race,solid,lantern)
		elif key.begins_with("proving-loop-west-run-up-pier-"):
			# A bearing plate in the existing intersection of pier and road.
			var tile := floori(solid.center[0]/800.0)
			if not seats.has(tile):
				seats[tile] = Frames.Batch.new()
			_bearing(seats[tile], solid)
		elif key.begins_with("gallery-") and solid.get("kind") == "box":
			panels.append(solid)
		elif solid.get("role") == "pier":
			sources[key] = solid
	stats.gallery_hulls = Gallery.new().build(self,survey.get("gallery",{}),panels,owned_ids,night)
	for key: String in sources:
		if key.begins_with("east-"):
			_hull(paddock, sources[key], "paddock", sources)
		elif key.begins_with("yard-"):
			_hull(yard, sources[key], "yard", sources)
	for sign: Dictionary in survey.get("cathedral_east", {}).get("signs", []):
		_sign(paddock, _scene(sign.point), sign.normal, sign.label, sign.width, sign.height)
	var courses: Dictionary = survey.get("meridian_yard", {})
	for i in mini(courses.get("boards", []).size(), courses.get("courses", []).size()):
		_sign(yard, _scene(courses.boards[i]), "west", str(courses.courses[i].name).to_upper(), 6.2, 1.98)
	paddock.attach(self, "Lantern Quarry paddock, control and stands", _finish, true)
	yard.attach(self, "Handling yard shelter and timing stations", _finish, true)
	for tile: Vector2i in sectors:
		sectors[tile].attach(self, "Velocity lamps %s" % tile, _finish)
	for tile: int in seats:
		seats[tile].attach(self, "West run-up bearings %s" % tile, _finish)
	for route: Dictionary in survey.get("routes", []):
		if route.name in SPANS and spans.has(route.name):
			_span(route, spans[route.name], sources, mitres)
	var surface := ShaderMaterial.new()
	surface.shader = RaceFinish
	surface.set_shader_parameter("asphalt",Frames.ASPHALT)
	surface.set_shader_parameter("granite",Frames.GRANITE)
	surface.set_shader_parameter("night_amount",night)
	surface.set_shader_parameter("race_level",float(lantern.get("water_level_m",0.0)))
	for ward: String in race_wards:
		race_wards[ward].attach(self,ward+" ramp decks",surface,true)
	race.attach(self,"Lantern Race rocks, jumps, overlook and banners",surface,true)
	race_posts.attach(self,"Lantern beacon and banner masts",_finish)
	_speedway(speedway, survey.get("cathedral_speedway", {}))
	speedway.attach(self, "Cathedral Speedway crossing", _finish)


func _stations(resort: Node3D, night: float) -> void:
	for instance: MeshInstance3D in resort.find_children("*", "MeshInstance3D", true, false):
		for i in instance.mesh.get_surface_count():
			var source := instance.mesh.surface_get_material(i) as StandardMaterial3D
			if not source or not source.resource_name.begins_with("East Ridge station "):
				continue
			var role := source.resource_name.trim_prefix("East Ridge station ")
			var glass := role != "cladding" and role != "alloy"
			var surface := ShaderMaterial.new()
			surface.shader = Station
			surface.set_shader_parameter("glazing", glass)
			surface.set_shader_parameter("alloy", role == "alloy")
			surface.set_shader_parameter("night_amount", night)
			if glass:
				stats.glazing_batches += 1
				if source.emission_enabled:
					var light := source.emission.srgb_to_linear()
					surface.set_shader_parameter("room_emission",
						Vector3(light.r, light.g, light.b) * source.emission_energy_multiplier)
			else:
				instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
			instance.set_surface_override_material(i, surface)
			stats.station_batches += 1


static func _scene(p: Array) -> Vector3:
	return Vector3(p[0],p[2],-p[1])


static func _ink(kind: int, tint: String) -> Color:
	return Frames.tint(kind, Color(tint))


static func _lamp(key: String) -> Color:
	var intensity: Vector3 = LAMPS[key] * 0.25
	# The route retains its two lane colours. Building luminaires and
	# industrial markers use the linked work or safety light spectra.
	if key.begins_with("east") or key=="yardAmber":
		var finish := Coat.WORK if key=="eastCream" else Coat.WARNING
		return Color(maxf(intensity.x,intensity.z),0,0,float(finish)/16.0)
	return Color(intensity.x,intensity.y,intensity.z,float(Coat.LAMP)/16.0)


# Model the four walls as inset trays between each pair of actual survey
# rings. A tray starts on the rim, turns through the machined edge and
# returns to its back panel. Every interpolation is inside a convex hull.
class Bays:
	var batch: Frames.Batch
	var foot_l: Vector3
	var foot_r: Vector3
	var head_l: Vector3
	var head_r: Vector3
	var inward: Vector3
	var height: float
	var width: float
	var steel := Frames.tint(Coat.STEEL,Color("424b56"))
	var satin := Frames.tint(Coat.ALLOY,Color("858d91"))
	var base := Frames.tint(Coat.STONE,Color("827e77"))
	var glass := Frames.tint(Coat.GLASS,Color("283746"))
	var shadow := Frames.tint(Coat.RECESS,Color("18222c"))
	var amber := Frames.tint(Coat.MARK,Color("c27a27"))
	var lock := Frames.tint(Coat.LOCK)
	var guide := Color(0.42,0.0,0.0,float(Coat.WARNING)/16.0)
	var inner := Frames.tint(Coat.STEEL,Color("45505b"))
	var panes := 0

	func at(u: float, y: float, inset: float) -> Vector3:
		var a := foot_l.lerp(head_l,y/height)
		var b := foot_r.lerp(head_r,y/height)
		return a.lerp(b,u/width)+inward*inset

	func tray(left: float,right: float,bottom: float,top: float,depth: float,
			lip: float,face: Color,edge: Color,seed := 0) -> void:
		var previous := PackedVector3Array()
		for section: Array in [[0.0,0.0],[lip*0.41,0.0,edge],
			[lip*0.77,depth*0.33,satin],[lip,depth,shadow]]:
			var b: float = section[0]
			var d: float = section[1]
			var row := PackedVector3Array([at(left+b,bottom+b,d),at(right-b,bottom+b,d),
				at(right-b,top-b,d),at(left+b,top-b,d)])
			if not previous.is_empty():
				for j in 4:
					var k := (j+1)%4
					batch.quad(previous[j],previous[k],row[j],row[k],section[2])
			previous = row
		var a := previous[0]
		var b := previous[1]
		var c := previous[2]
		var d := previous[3]
		if face==glass:
			# Local, unwrapped room coordinates. Use the same room on the
			# two triangles even at the oblique corners of the control box.
			var key := Vector2(seed*2,0)
			batch.face(a,b,c,face,key,key+Vector2.RIGHT,key+Vector2.ONE)
			batch.face(a,c,d,face,key,key+Vector2.ONE,key+Vector2.DOWN)
			panes += 1
		else:
			batch.quad(a,b,d,c,face)

	# Side stops, guide and shutter housing reside in the existing wall,
	# beacon and header prisms. The open bay itself has no cross members.
	func portal(key: String, south: bool) -> bool:
		if not key.begins_with("east-workshop-"):
			return false
		if "-beacon-" in key:
			# Original full-height luminous blocks become protected tracks.
			if south:
				tray(0,width,0,0.56,0.045,0.051,amber,steel)
				tray(0,width,0.56,height-0.43,0.074,0.093,shadow,steel)
				tray(0,width,height-0.43,height,0.062,0.071,steel,steel)
				for i in 3:
					var y := 1.0+i*1.39
					var l := width*0.5-0.062
					var r := width*0.5+0.062
					batch.quad(at(l,y,0.058),at(r,y,0.058),at(l,y+1.08,0.058),at(r,y+1.08,0.058),guide)
			else:
				tray(0,width,0,height,0.032,0.041,steel,steel)
			return true
		if not south:
			return false
		if "-side-" in key:
			# Two battered uprights wrap the inset guide. The diagonal
			# foot folds and bolted splice seat stay behind the apron's edge.
			tray(0,width,0,0.59,0.074,0.097,base,steel)
			tray(0,width,0.59,0.81,0.042,0.055,steel,amber)
			var crown := height-1.38
			tray(0,width,0.81,crown,0.31,0.19,shadow,steel)
			for dir:float in [-1.0,1.0]:
				var a := width*0.5 + dir*0.734
				var profile := [[1.01,0.163,0.04],[1.34,0.126,0.081],
					[1.45,0.126,0.126],[crown-0.74,0.126,0.126],
					[crown-0.53,0.15,0.06],[crown-0.21,0.15,0.06]]
				var previous := PackedVector3Array()
				for section: Array in profile:
					var y:float = section[0]
					var w:float = section[1]
					var d:float = section[2]
					var row := PackedVector3Array([at(a-w,y,0.31),at(a-w,y,d+0.079),
						at(a-w*0.53,y,d),at(a+w*0.53,y,d),at(a+w,y,d+0.079),at(a+w,y,0.31)])
					if not previous.is_empty():
						for j in range(1,row.size()):
							batch.quad(previous[j-1],previous[j],row[j-1],row[j],satin if j in [2,4] else steel)
					previous = row
			tray(0,width,crown,height,0.155,0.16,steel,steel)
			return true
		if key.ends_with("-header"):
			var n := maxi(1,roundi(width/4.0))
			for i in n:
				var l := width*i/n
				var r := width*(i+1)/n
				tray(l,r,0,height,0.235,0.136,shadow,steel)
				for j in 5:
					var y := 0.18+0.197*j
					batch.quad(at(l+0.16,y,0.163),at(r-0.16,y,0.163),
						at(l+0.16,y+0.153,0.224),at(r-0.16,y+0.153,0.224),inner)
			return true
		return false

	func wall(key: String) -> void:
		var cab := key=="east-control-box"
		var podium := key=="east-control-podium"
		var locker := "-locker-" in key
		var hall := "-side-" in key or key.ends_with("-rear")
		var apron := key.ends_with("-header") or key.ends_with("-bench")
		var south := inward.z < -0.99
		if portal(key,south):
			return
		if locker and south:
			# The original locker colours belonged to solid emissive boxes.
			# Give the indicator just the visible lock slot on each leaf.
			for i in 4:
				var l := width*i/4.0
				var r := width*(i+1)/4.0
				tray(l,r,0.0,0.30,0.047,0.067,shadow,steel)
				tray(l,r,0.30,height-0.48,0.093,0.082,steel,steel)
				tray(l,r,height-0.48,height-0.24,0.056,0.052,shadow,steel)
				tray(l,r,height-0.24,height,0.036,0.047,steel,steel)
				batch.quad(at(r-0.31,height-0.39,0.038),at(r-0.14,height-0.39,0.038),
					at(r-0.31,height-0.33,0.038),at(r-0.14,height-0.33,0.038),lock)
			return
		if cab or hall or podium:
			var n := maxi(1,roundi(width/(3.25 if cab else 4.85)))
			var ankle := 0.78
			var sill := 1.10 if cab else 1.46
			var soffit := height-0.84
			for i in n:
				var l := width*i/n
				var r := width*(i+1)/n
				tray(l,r,0.0,ankle,0.057,0.089,base,steel)
				tray(l,r,ankle,sill,0.064,0.082,steel,amber if i%5==0 else steel)
				if cab:
					for j in 2:
						var floor_y := lerpf(sill,soffit,j*0.5)
						var head_y := lerpf(sill,soffit,(j+1)*0.5)
						tray(l,r,floor_y,head_y,0.315,0.146,glass,steel,i+31*j)
				else:
					tray(l,r,sill,soffit,0.215,0.233,base if podium else steel,steel)
					# Recessed intake slats follow the actual batter on the
					# podium and fit behind the lips of the workshop wall.
					if podium or key.ends_with("-rear") or (i%3==1 and hall):
						var from := soffit-2.09 if not podium else sill+0.47
						for k in 9:
							var y := from+0.148*k
							batch.quad(at(l+0.35,y,0.083),at(r-0.35,y,0.083),
								at(l+0.35,y+0.085,0.201),at(r-0.35,y+0.085,0.201),satin)
				tray(l,r,soffit,height,0.11,0.126,shadow if podium else steel,steel)
			return
		if apron or locker:
			var count := maxi(1,roundi(width/2.42))
			for j in count:
				tray(width*j/count,width*(j+1)/count,0.0,height,0.094,0.106,steel,
					amber if apron and j%5==0 and south else steel)
			return
		# Terrace and timing shelter piers seat into a cast shoe. The
		# upper recess and cap stay below the original soffit.
		tray(0,width,0.0,0.56,0.06,0.088,base,steel)
		tray(0,width,0.56,height-0.60,0.124,0.14,steel,steel)
		tray(0,width,height-0.60,height,0.076,0.11,shadow,amber)

	func build(target: Frames.Batch,key: String,v: PackedVector3Array,faces: Array) -> bool:
		if v.size()!=8:
			return false
		var workshop := key.begins_with("east-workshop-") and ("-locker-" in key or "-beacon-" in key
			or "-side-" in key or key.ends_with("-rear") or key.ends_with("-bench") or key.ends_with("-header"))
		var pier := (key.begins_with("east-terrace-pillar-") and not "-light-" in key) \
			or (key.begins_with("yard-shelter-") and key.ends_with("-post"))
		if not workshop and not pier and key not in ["east-control-podium","east-control-box"]:
			return false
		var bounds := AABB(v[0],Vector3.ZERO)
		for p in v:
			bounds = bounds.expand(p)
		var low: Array[Vector3] = []
		var high: Array[Vector3] = []
		for p in v:
			if p.y==bounds.position.y:
				low.append(p)
			elif p.y==bounds.end.y:
				high.append(p)
		if low.size()!=4 or high.size()!=4:
			return false
		var center := bounds.get_center()
		var order := func(a: Vector3,b: Vector3) -> bool:
			return atan2(a.z-center.z,a.x-center.x)<atan2(b.z-center.z,b.x-center.x)
		low.sort_custom(order)
		high.sort_custom(order)
		height = bounds.size.y
		batch = target
		for f: Array in faces:
			if v[f[0]].y==v[f[1]].y and v[f[0]].y==v[f[2]].y:
				batch.face(v[f[0]],v[f[1]],v[f[2]],steel)
		for i in 4:
			foot_l = low[i]
			foot_r = low[(i+1)%4]
			head_l = high[i]
			head_r = high[(i+1)%4]
			width = minf(foot_l.distance_to(foot_r),head_l.distance_to(head_r))
			inward = (foot_r-foot_l).cross(Vector3.UP).normalized()
			wall(key)
		batch = null
		return true


func _hull(batch: Frames.Batch, solid: Dictionary, district: String, sources: Dictionary) -> void:
	var key := str(solid.id)
	var skin := str(solid.get("skin", ""))
	var tone: Color
	if skin == "lamplens":
		tone = _lamp("velocityViolet" if key.ends_with("--1") else "velocityCyan")
		stats.velocity_lenses += 1
	elif LAMPS.has(skin):
		tone = _lamp(skin)
	elif SURFACES.has(skin):
		tone = _ink(SURFACES[skin][0], SURFACES[skin][1])
	else:
		return
	var centre := _scene(solid.center)
	var half := _scene(solid.half).abs()
	var vertices := PackedVector3Array()
	for pt: Array in solid.vertices:
		vertices.append(centre + _scene(pt))
	if _bays.build(batch,key,vertices,solid.faces):
		owned_ids[key] = true
		stats[district] += 1
		stats["formed_hulls"] = stats.get("formed_hulls",0)+1
		stats["control_panes"] = _bays.panes
		return
	var lamp: Dictionary = sources.get(key.trim_suffix("-slab") + "-lamp", {})
	var floor_y := centre.y + half.y
	for face: Array in solid.faces:
		var a := vertices[int(face[0])]
		var b := vertices[int(face[1])]
		var c := vertices[int(face[2])]
		if key.ends_with("-slab") and not lamp.is_empty() and minf(a.y,minf(b.y,c.y)) > floor_y - 0.01:
			var drop := Vector2(lamp.center[0], -lamp.center[1])
			batch.face(a,b,c,_ink(Coat.BAY,"#60616a"),Vector2(a.x,a.z)-drop,
				Vector2(b.x,b.z)-drop,Vector2(c.x,c.z)-drop)
		else:
			batch.face(a,b,c,tone)
	owned_ids[key] = true
	stats[district] += 1
	if key.begins_with("east-workshop-") and key.ends_with("-slab"):
		var paint := _ink(Coat.PAINT, "#d4a66c")
		var deck := centre + Y*(half.y+0.008)
		for offset in [-10,-5,0,5,10]:
			_plate(batch,deck+X*offset+Z*0.25,X*0.055,Z*7.8,paint)
		_plate(batch,deck+Z*8.0,X*10.0,Z*0.057,paint)
		stats.workshops += 1
	elif key == "east-control-roof" or key == "east-terrace-shroud" \
			or key.begins_with("east-workshop-") and key.ends_with("-roof"):
		_canopy(batch,centre,half,vertices)
	elif key.begins_with("east-terrace-tier-"):
		# A slim anti-slip contrast nosing on the visible edge of every tier.
		_plate(batch,centre+Z*(half.z-0.11)+Y*(half.y+0.009),X*(half.x-0.2),Z*0.095,
			_ink(Coat.ALLOY,"#d1b282"))
	elif key == "yard-shelter-roof":
		for j in range(-3,4):
			_plate(batch,centre + X*j*2.0 - Y*(half.y+0.01), X*0.092, Z*3.85,_lamp("yardAmber"))


static func _plate(batch: Frames.Batch, p: Vector3, a: Vector3, b: Vector3, color: Color) -> void:
	batch.quad(p-a-b,p+a-b,p-a+b,p+a+b,color)


static func _canopy(batch: Frames.Batch, p: Vector3, half: Vector3, v: PackedVector3Array) -> void:
	# The surveyed soffit rises towards the north. Project battens and trim
	# along the underside between its two actual leading/trailing edges.
	var depth := (v[0]-v[1])*0.5
	var middle := (v[0]+v[1])*0.5 + X*half.x
	var count := floori(half.x/2.0)
	var alloy := _ink(Coat.ALLOY,"#949ea5")
	for i in range(-count,count+1):
		var at := middle + X*(float(i)*half.x/(count+0.5)) - Y*0.012
		_plate(batch,at,X*0.095,depth*0.99,alloy)
	for side: float in [-1.0,1.0]:
		var y := (middle.y-p.y) + depth.y*side + 0.30
		_plate(batch,p+Y*y+Z*side*(half.z+0.013),X*(half.x-0.28),Y*0.072,alloy)


func _sign(batch: Frames.Batch, p: Vector3, direction: String, title: String, w: float, h: float) -> void:
	# Use the supplied survey's lettering, centre, size and outward face.
	var yaw := -PI*0.5 if direction == "west" else PI if direction == "north" else 0.0
	var across := X.rotated(Y,yaw)
	var normal := Z.rotated(Y,yaw)
	var trim := _lamp("eastViolet" if direction == "west" else "eastGold")
	# The Road workshop texture hangs 17 cm below the contact header and
	# clips the sloping fascia. Fit its lower edge 1 cm above the header.
	if title.begins_with("WORKSHOP "):
		p += Y*0.18 + normal*0.09
	var steel := _ink(Coat.STEEL,"#151722")
	batch.box(p-normal*0.05,across*w*0.5,Y*h*0.5,normal*0.05,steel)
	var reach := 2.40 if direction == "south" and title == "LANTERN QUARRY" else 0.26
	for x: float in [-0.44,-0.22,0.0,0.22,0.44]:
		batch.box(p+across*w*x-normal*reach*0.52,across*0.087,Y*0.15,normal*reach*0.50,steel)
	for side: float in [-1.0,1.0]:
		_plate(batch,p+normal*0.008+Y*side*h*0.446,across*w*0.484,Y*h*0.013,trim)
		_plate(batch,p+normal*0.008+across*side*w*0.484,across*h*0.013,Y*h*0.456,trim)
	var lettering := Label3D.new()
	lettering.name = title
	lettering.text = title
	lettering.font = Frames.TYPEFACE
	lettering.font_size = 108
	lettering.outline_size = 3
	lettering.modulate = Color("#ffdfb7")
	lettering.outline_modulate = Color("#151722")
	lettering.double_sided = false
	var size := Frames.TYPEFACE.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,108)
	lettering.pixel_size = minf(0.88*w/size.x,0.91*h/size.y)
	lettering.position = p+normal*0.028
	lettering.rotation.y = yaw
	add_child(lettering)
	stats.signs += 1


static func _section(route: Dictionary, station: Array, normal: Vector2, side: float) -> PackedVector3Array:
	var top := Vector3(station[0],route.deck_z_m,-station[1])
	var right := Vector3(normal.x,0,-normal.y) * side
	var edge := top + right*float(route.width_m)*0.5
	# A cast edge beam, a recessed light race and two inclined webs. The
	# bottom and caps fit inside the 2.8 m deep chain of survey cylinders.
	return PackedVector3Array([
		edge, edge-Y*0.27, edge-Y*0.36-right*0.09,
		edge-Y*0.54-right*0.09, edge-Y*0.64, edge-Y*0.86,
		edge-Y*0.86-right*1.45, edge-Y*2.46-right*2.95,
		edge-Y*2.77-right*2.95,
	])


func _span(route: Dictionary, span: Dictionary, sources: Dictionary, mitres: Callable) -> void:
	var points := PackedVector2Array()
	for p: Array in route.points:
		points.append(Vector2(p[0],p[1]))
	var joins: PackedVector2Array = mitres.call(points)
	var batch := Frames.Batch.new()
	var concrete := _ink(Coat.STONE,"#aaa6a0")
	var steel := _ink(Coat.STEEL,"#394351")
	var trim := _ink(Coat.ALLOY,"#b0b3ba")
	var cue := _lamp("eastGold" if route.name == SPANS[0] else "velocityCyan")
	var edge := [concrete,steel,steel,steel,trim,steel,concrete,steel]
	var a := _section(route,route.points[0],joins[0],-1.0)
	var b := _section(route,route.points[0],joins[0],1.0)
	for i in range(1,points.size()):
		var c := _section(route,route.points[i],joins[i],-1.0)
		var d := _section(route,route.points[i],joins[i],1.0)
		for j in edge.size():
			var ink: Color = cue if j == 2 and i % 5 == 0 else edge[j]
			batch.quad(a[j],a[j+1],c[j],c[j+1],ink)
			batch.quad(b[j],b[j+1],d[j],d[j+1],ink)
		batch.quad(a[-1],b[-1],c[-1],d[-1],concrete)
		a = c
		b = d
	var count := 0
	var index := 0
	for key: String in span.piers:
		if not sources.has(key):
			continue
		var solid: Dictionary = sources[key]
		var centre := _scene(solid.center)
		var pos := Vector2(centre.x,-centre.z)
		while index+1 < points.size() and pos.distance_squared_to(points[index+1]) < pos.distance_squared_to(points[index]):
			index += 1
		var across := Vector3(joins[index].x,0,-joins[index].y).normalized()
		var dir := across.cross(Y)
		var crown := Vector3(centre.x,route.deck_z_m-2.55,centre.z)
		# Crossbeam is entirely between the road top and its underside.
		batch.box(crown+Y*0.34,across*(float(route.width_m)*0.5-1.67),Y*0.56,dir*2.70,steel)
		for signum: float in [-1.0,1.0]:
			var end := crown + across*signum*(float(route.width_m)*0.5-1.66)
			_plate(batch,end+Y*0.32,dir*2.51,Y*0.23,trim)
			_plate(batch,end+Y*0.32+across*signum*0.012,dir*1.65,Y*0.068,cue)
		var pier_half := _scene(solid.half).abs()
		_shaft(batch,centre,pier_half,_ink(Coat.SHAFT,"#99989a"))
		_capital(batch,centre,pier_half,across,dir,route.width_m)
		owned_ids[key] = true
		count += 1
	stats.spans[route.name] = {"shafts":count,"segments":points.size()-1,
		"deck_z":route.deck_z_m,"soffit_z":route.deck_z_m-2.77}
	batch.attach(self,route.name+" shafts and soffit",_finish,true)


static func _shaft(batch: Frames.Batch, p: Vector3, half: Vector3, concrete: Color, sides := 24, taper := 1.0) -> void:
	var top := p+Y*half.y
	var bottom := p-Y*half.y
	var a := X*half.x
	for i in range(1,sides+1):
		var theta := TAU*float(i)/sides
		var b := X*cos(theta)*half.x+Z*sin(theta)*half.z
		batch.quad(bottom+a,top+a*taper,bottom+b,top+b*taper,concrete)
		batch.face(top,top+a*taper,top+b*taper,concrete)
		batch.face(bottom,bottom+b,bottom+a,concrete)
		a = b


func _bearing(batch: Frames.Batch, pier: Dictionary) -> void:
	var half := _scene(pier.half).abs()
	var top := _scene(pier.center)+Y*half.y
	for side: float in [-1.0,1.0]:
		var p := top+X*side*(half.x+0.009)-Y*0.25
		_plate(batch,p,Z*(half.z-0.46),Y*0.20,_ink(Coat.STEEL,"#2a3038"))
		_plate(batch,p+X*side*0.009,Z*(half.z-0.79),Y*0.082,_ink(Coat.ALLOY,"#bfc6cb"))
	stats.approach_seats += 1


func _speedway(batch: Frames.Batch, survey: Dictionary) -> void:
	# Only cover the exposed fascia and retaining wall faces, never the
	# asphalt or overhead clear opening. Heights follow each surveyed grade.
	for panel: Dictionary in survey.get("meshes", []):
		var key := str(panel.id)
		if not key.begins_with("cathedral-speedway-bridge-"):
			continue
		var v := PackedVector3Array()
		for point: Array in panel.vertices:
			v.append(_scene(point))
		if key.contains("-wall-"):
			var west := key.ends_with("-west")
			var normal := X if west else -X
			var a := (v[1] if west else v[0]) + normal*0.009
			var b := (v[2] if west else v[3]) + normal*0.009
			var cue := _lamp("velocityCyan" if west else "eastViolet")
			for i in 9:
				var left := a.lerp(b,(i+0.045)/9.0)
				var right := a.lerp(b,(i+0.955)/9.0)
				var steel := _ink(Coat.STEEL,"#2b3949")
				batch.quad(left-Y*0.19,right-Y*0.19,left-Y*5.74,right-Y*5.74,steel)
				var shift := normal*0.009
				for y: float in [0.73,4.64]:
					batch.quad(left+shift-Y*y,right+shift-Y*y,
						left+shift-Y*(y+0.10),right+shift-Y*(y+0.10),cue)
		else:
			var south := key.ends_with("-south")
			var normal := Z if south else -Z
			var a := (v[0] if south else v[3]) + normal*0.009
			var b := (v[1] if south else v[2]) + normal*0.009
			batch.quad(a-Y*0.08,b-Y*0.08,a-Y*0.89,b-Y*0.89,_ink(Coat.ALLOY,"#555d68"))
			for side in 2:
				var from := a.lerp(b,0.16+0.52*side)+normal*0.009
				var to := from+(b-a)*0.16
				batch.quad(from-Y*0.25,to-Y*0.25,from-Y*0.42,to-Y*0.42,_lamp("eastGold"))
		stats.speedway_panels += 1


# The Ward and Lantern hull points are already on the solver's current
# grade. Avoid respawning the original flat-map geometry at the new grade.
func _race_hull(batch: Frames.Batch, solid: Dictionary) -> void:
	var key := str(solid.id)
	var skin := str(solid.get("skin", ""))
	var origin := _scene(solid.center)
	var heading := float(solid.get("ramp", {}).get("heading",0.0))
	var along := Vector3(cos(heading),0,-sin(heading))
	var across := Vector3(-sin(heading),0,-cos(heading))
	var ink := Frames.tint(RACE_COATS[skin])
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	for pt: Array in solid.vertices:
		var local := _scene(pt)
		vertices.append(origin+local)
		uv.append(Vector2(local.dot(along),local.dot(across)))
	for face: Array in solid.faces:
		var a := int(face[0])
		var b := int(face[1])
		var c := int(face[2])
		batch.face(vertices[a],vertices[b],vertices[c],ink,uv[a],uv[b],uv[c])
	stats.race_hulls[skin] = int(stats.race_hulls.get(skin,0))+1
	owned_ids[key] = true


func _race_post(batch: Frames.Batch, flags: Frames.Batch, solid: Dictionary, course: Dictionary) -> void:
	var origin := _scene(solid.center)
	var half := _scene(solid.half).abs()
	_shaft(batch,origin,half,_ink(Coat.STEEL,"#24262c"))
	var key := str(solid.id)
	if key.begins_with("lr-banner-pole-") and course.has("overlook"):
		var heading := float(course.overlook.heading)+PI*0.5
		var side := Vector3(cos(heading),0,-sin(heading))
		var top := origin+Y*(half.y-0.25)+side*0.15
		var ink := Color(0.62,0.30,0.07) if key.to_int()%2 == 0 else Color(0.30,0.16,0.46)
		ink.a = 6.0/16.0
		var bottom := top-Y*3.1
		flags.face(bottom,bottom+side*0.95,top+side*0.95,ink,Vector2.ZERO,Vector2.RIGHT,Vector2.ONE)
		flags.face(bottom,top+side*0.95,top,ink,Vector2.ZERO,Vector2.ONE,Vector2.DOWN)
		stats.banners += 1
	owned_ids[key] = true
	stats.race_posts += 1


func _capital(batch: Frames.Batch, p: Vector3, half: Vector3, across: Vector3, dir: Vector3, width: float) -> void:
	# Split bearing seats below the edge beams. Keep all additions local to
	# the existing supports. Never change the road or underlying pier contacts.
	var top := p+Y*half.y
	var foot := p-Y*half.y
	var steel := _ink(Coat.STEEL,"#36414d")
	var stone := _ink(Coat.STONE,"#b4ae9e")
	var trim := _ink(Coat.ALLOY,"#918573")
	var shoulder := clampf(half.y*0.79,3.2,7.9)
	var depth := minf(width*0.5-3.5,7.2)
	var fork := top-Y*shoulder
	for side: float in [-1.0,1.0]:
		var out := side*across
		var a := fork+out*2.48
		var b := top+out*depth-Y*1.02
		# A gently curved, tapered concrete haunch flares to the bearing.
		# The dark rebate continues through all four sections on both cheeks.
		var previous := PackedVector3Array()
		for f: float in [0.0,0.22,0.50,0.79,1.0]:
			var c := a.lerp(b,f)-out*sin(PI*f)*0.47
			var w := 0.89+0.54*f*f
			var d := 1.79+0.69*f
			var ring := PackedVector3Array()
			for signum: float in [-1.0,1.0]:
				var half_axis := signum*out*w
				var normal := signum*dir*d
				ring.append(c-half_axis+normal*0.87)
				ring.append(c-half_axis*0.79+normal)
				ring.append(c-half_axis*0.33+normal)
				ring.append(c-half_axis*0.26+normal*0.94)
				ring.append(c+half_axis*0.26+normal*0.94)
				ring.append(c+half_axis*0.33+normal)
				ring.append(c+half_axis*0.79+normal)
				ring.append(c+half_axis+normal*0.87)
			if not previous.is_empty():
				for k in ring.size():
					var next := (k+1)%ring.size()
					var ink := steel if k%8==3 else trim if k%8 in [2,4] else stone
					batch.quad(previous[k],previous[next],ring[k],ring[next],ink)
			previous = ring
		batch.box(b,out*1.52,Y*0.46,dir*2.61,stone)
		batch.box(b+Y*0.478,out*1.29,Y*0.126,dir*2.39,trim)
		batch.box(b+Y*0.696,out*1.15,Y*0.16,dir*2.22,steel)
		batch.box(top+out*depth-Y*0.205,out*1.28,Y*0.077,dir*2.45,trim)
	# A cast foundation shoe and a battered cap at each hillside footing.
	_shaft(batch,foot+Y*1.84,Vector3(4.80,1.95,4.80),stone,16,0.88)
	_shaft(batch,foot+Y*3.94,Vector3(4.23,0.28,4.23),trim,16)
	_shaft(batch,foot+Y*4.30,Vector3(3.82,0.23,3.82),steel,16)
	_shaft(batch,fork+Y*0.21,Vector3(3.79,0.36,3.79),stone,16)
	_shaft(batch,fork-Y*0.21,Vector3(3.61,0.125,3.61),steel,16)
	var height := fork.y-foot.y-5.6
	var count := maxi(1,ceili(height/19.0))
	for i in range(1,count):
		var datum := foot+Y*(4.8+height*i/count)
		_shaft(batch,datum,Vector3(3.53,0.205,3.53),trim,16)
