extends Node3D
## Offline R01 comparison in the production Meridian world. Never load executable
## resources from the capture directory. Only the paired triangle arrays are input.
# Freight's Z=0 follows hill.json sample [49,44] on the road, not [46,44].
const ORIGIN := Vector3(-3340.0,220.7+3.914691,-5760.0)
const FRAME := Transform3D(Basis(Vector3.UP,1.40144952123068),ORIGIN)
const Catalogue := preload("res://world/ovb_catalogue.gd")
const C06_GROUP := "12   Study | single load"
const C06_TOLERANCE_M := 0.0001
const FINISH := preload("res://benchmark/freight_finish.gdshader")
const ALLOY := preload("res://world/facade_textures/airfield-service-alloy-base.webp")
const BRUSH := preload("res://world/facade_textures/meridian-metal.webp")
const ASPHALT := preload("res://world/surface_textures/asphalt-base.webp")
const ROCK := preload("res://world/surface_textures/gneiss.jpg")
const STONE := preload("res://world/facade_textures/slate-base.webp")
const SPECIAL := {"Approach • ice":20,"Inbound • violet":21,"Meridian • dispatch glazing":22}
const SITES := ["Street","Driver","Approach","Cabin","Underpass","Toe","Join","GalleryLeft","GalleryRight","Cargo"]
var _finishes := {}
var _lamps := {}
var _tiles := {}
var _probe: ReflectionProbe
var _rock: MeshInstance3D
var _survey: ShaderMaterial
var triangles := 0
var _fittings: Array[MeshInstance3D] = []
var _old_ground: Array[MeshInstance3D] = []
var _bands: Array[StandardMaterial3D] = []
var _straight_shoe: ArrayMesh
var _towers: Array[Node3D] = []
const PALETTE := [Color("dcefff"), Color("ffac50"), Color("80bcf9"), Color("ffd69e")]

func _metal(part: Dictionary, formed: bool, group: String) -> ShaderMaterial:
	var stock := int(SPECIAL.get(part.material,int(part.material.left(2))))
	var key := str(stock)+group if stock==5 else str(stock)
	if _finishes.has(key):
		return _finishes[key]
	var mat := ShaderMaterial.new()
	mat.shader = FINISH
	mat.resource_name = part.material
	# The exported survey has local-space triangles and no authored UV stream.
	# Keep paint, sight lines and embedded wayfinding on their original surfaces.
	if stock in [8,17]:
		mat.shader = preload("res://shaders/vtx_wet_asphalt_deck.gdshader")
		mat.set_shader_parameter("fabricated",true)
		mat.set_shader_parameter("albedo_tex",ASPHALT if stock==8 else ALLOY)
		mat.set_shader_parameter("rain_ripple_strength",0.)
		mat.set_shader_parameter("aggregate_bump",1.55)
		mat.set_shader_parameter("wetness_amount",.72 if stock==8 else .58)
		mat.set_shader_parameter("wheel_track_strength",.45 if stock==8 else 0.)
		mat.set_shader_parameter("wet_roughness",.06 if stock==8 else .07)
		mat.set_shader_parameter("dry_roughness",.82 if stock==8 else .8)
		mat.set_shader_parameter("puddle_scale",.14 if stock==8 else .16)
	elif stock in [5,22]:
		var bay := Vector2(3.46,2.43)
		var origin := Vector2(-11.,8.93)
		if group.begins_with("Undercroft"):
			bay = Vector2(2.,2.88)
			origin = Vector2(-10.,15.04)
		elif group.begins_with("Battered"):
			bay = Vector2(4.15,3.67)
			origin = Vector2(-18.22,12.665)
		elif group.begins_with("Gussets"):
			bay = Vector2(2.28,2.30)
			origin = Vector2(-15.15,10.31)
		mat.shader = preload("res://shaders/vtx_parallax_interior.gdshader")
		mat.set_shader_parameter("fabricated",true)
		mat.set_shader_parameter("room_grid",Vector2.ONE/bay)
		mat.set_shader_parameter("room_offset",-origin/bay)
		mat.set_shader_parameter("seed_offset",origin.y)
		mat.set_shader_parameter("offices",preload("res://world/facade_textures/meridian-offices.webp"))
		mat.set_shader_parameter("mullion_thickness",.022)
		mat.set_shader_parameter("room_depth",1.3)
		mat.set_shader_parameter("flip_y",1.)
	elif stock==7:
		mat.shader = preload("res://shaders/vtx_wet_basalt_terrain.gdshader")
		mat.set_shader_parameter("water_level_y",7.)
		mat.set_shader_parameter("gneiss",ROCK)
	else:
		_stock_finish(mat,part,formed,stock)
	_finishes[key] = mat
	return mat

func _stock_finish(mat: ShaderMaterial,part: Dictionary,formed: bool,stock: int) -> void:
	var sheet: Texture2D = ALLOY
	var relief := preload("res://world/surface_textures/alloy-normal.webp")
	match stock:
		1,19:
			sheet = STONE
			relief = preload("res://world/surface_textures/slate-normal.webp")
		5: sheet = preload("res://world/facade_textures/meridian-offices.webp")
		6,7: sheet = ROCK
		8:
			sheet = ASPHALT
			relief = preload("res://world/surface_textures/asphalt-normal.webp")
		22: sheet = preload("res://world/facade_textures/meridian-shops.webp")
	var c: Array = part.albedo
	mat.set_shader_parameter("stock",stock)
	mat.set_shader_parameter("formed",formed)
	mat.set_shader_parameter("tint",Vector3(c[0],c[1],c[2]))
	mat.set_shader_parameter("sheet",sheet)
	mat.set_shader_parameter("grain",BRUSH)
	mat.set_shader_parameter("aggregate",ASPHALT)
	mat.set_shader_parameter("detail",relief)


# Earlier surveys flattened every C06 material into the crane finish.
# Read their posed vertices only as registration points for the original
# catalogue assembly. All parts must agree on one rigid translation.
func _attach_c06(observed: Dictionary) -> bool:
	var catalogue := Catalogue.new()
	var model := catalogue.preview("C06")
	if model == null:
		push_error(catalogue.last_error)
		return false
	if model.get_child_count() != observed.size():
		model.free()
		return false
	var offset := Vector3.INF
	for child in model.get_children():
		var piece := child as MeshInstance3D
		if piece == null or not observed.has(str(piece.name)):
			model.free()
			return false
		var source := piece.transform * piece.get_aabb()
		var posed: AABB = observed[str(piece.name)]
		if not offset.is_finite():
			offset = posed.position - source.position
		if source.size.distance_to(posed.size) > C06_TOLERANCE_M \
				or (source.position + offset).distance_to(posed.position) > C06_TOLERANCE_M:
			model.free()
			return false
	# Register against the untouched survey first. The finish preserves the
	# original pivots but can reshape individual returns at breakaway seams.
	preload("res://world/ovb_finish.gd").apply(model, "C06")
	model.position = offset
	add_child(model)
	return true


func read_model(folder: String, formed: bool, study_load := true) -> bool:
	var items = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("surfaces.json")))
	var data := FileAccess.open(folder.path_join("surfaces.bin"),FileAccess.READ)
	if not data or not items is Array or items.is_empty() or data.get_length() > 128*1024*1024:
		return false
	transform = FRAME
	var cargo_bounds := {}
	for item in items:
		var cargo: bool = item.get("group", "") == C06_GROUP
		if cargo and (item.get("contact", false) or cargo_bounds.has(item.label) or item.parts.is_empty()):
			return false
		var mesh := ArrayMesh.new()
		for part in item.parts:
			var n := int(part.triangles)
			if n <= 0 or n > 500000 or n*72 > data.get_length()-data.get_position():
				return false
			var vertices := data.get_buffer(n*36).to_vector3_array()
			var normals := data.get_buffer(n*36).to_vector3_array()
			triangles += n
			if cargo:
				var bounds: AABB = cargo_bounds.get(item.label, AABB(vertices[0], Vector3.ZERO))
				for point in vertices:
					if not point.is_finite():
						return false
					bounds = bounds.expand(point)
				cargo_bounds[item.label] = bounds
				continue
			var a := []
			a.resize(Mesh.ARRAY_MAX)
			a[Mesh.ARRAY_VERTEX] = vertices
			a[Mesh.ARRAY_NORMAL] = normals
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,a)
			mesh.surface_set_material(mesh.get_surface_count()-1,_metal(part,formed,item.label))
		if cargo:
			continue
		var part_view := MeshInstance3D.new()
		part_view.name = item.label
		part_view.mesh = mesh
		if item.label.begins_with("Meridian |"):
			_rock = part_view
		if item.group.begins_with("01 "):
			_old_ground.append(part_view)
		elif int(item.group.left(2)) in range(3,10):
			_fittings.append(part_view)
		add_child(part_view)
	if data.get_length() != data.get_position():
		return false
	if study_load and not cargo_bounds.is_empty() and not _attach_c06(cargo_bounds):
		return false
	_work_lights()
	return true


# Replace only visual indices under the sampled patch for the lifetime of the
# review. The four boundaries are genuine 20 m triangle edges. No solver edits.
func seat(tiles: Node3D, alpine := false) -> bool:
	if alpine:
		# The original review cut was baked to a different 120 m square.
		# Keep the current physical grid visible under the joined road.
		if _old_ground.size()!=2 or _rock==null or tiles.get_child_count()==0:
			return false
		for old in _old_ground:
			old.hide()
		return true
	var removed := 0
	for tile: MeshInstance3D in tiles.get_children():
		if not tile.get_aabb().grow(65.).has_point(tile.to_local(ORIGIN)):
			continue
		var old := tile.mesh
		var arrays := old.surface_get_arrays(0)
		var vv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var ii: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var keep := PackedInt32Array()
		for i in range(0,ii.size(),3):
			var p := tile.to_global((vv[ii[i]]+vv[ii[i+1]]+vv[ii[i+2]])/3.) - ORIGIN
			if maxf(absf(p.x),absf(p.z)) < 60.:
				removed += 1
			else:
				keep.append(ii[i])
				keep.append(ii[i+1])
				keep.append(ii[i+2])
		if keep.size() == ii.size():
			continue
		var edit := ArrayMesh.new()
		arrays[Mesh.ARRAY_INDEX] = keep
		edit.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		edit.surface_set_material(0,old.surface_get_material(0))
		_survey = old.surface_get_material(0)
		_tiles[tile] = old
		tile.mesh = edit
	return removed == 72 and _rock != null and _survey != null


func restore() -> void:
	for tile in _tiles:
		tile.mesh = _tiles[tile]
	_tiles.clear()


# The retained wing at the north end of the original site follows the
# 12 m radius road bend. Its two outer pieces would stick out past the
# straight shoulder of the replicas. Lay those outer returns along the
# new tangent. Share this mesh across all four straight openings.
func _straight_return(source: Mesh) -> ArrayMesh:
	if _straight_shoe != null:
		return _straight_shoe
	_straight_shoe = ArrayMesh.new()
	for i in source.get_surface_count():
		var arrays := source.surface_get_arrays(i)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		for k in points.size():
			if points[k].x > 19.20:
				points[k].z -= (points[k].x-19.20)*.30
				var n := normals[k]
				normals[k] = Vector3(n.x+.30*n.z,n.y,n.z).normalized()
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		_straight_shoe.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		_straight_shoe.surface_set_material(i,source.surface_get_material(i))
	return _straight_shoe


func _band(colour: Color) -> StandardMaterial3D:
	var finish := StandardMaterial3D.new()
	finish.albedo_color = colour
	finish.emission_enabled = true
	finish.emission = colour
	finish.emission_energy_multiplier = 3.15
	finish.roughness = .26
	finish.cull_mode = BaseMaterial3D.CULL_DISABLED
	_bands.append(finish)
	return finish


# Each return sits within one half of the surveyed folded roof. The spine
# falls 780 mm across 7.25 m. Keep all ribs within its actual 330 mm skin.
static func _rib_quad(st: SurfaceTool, a: Vector3,b: Vector3,c: Vector3,d: Vector3) -> void:
	var n := (b-a).cross(c-a).normalized()
	st.set_normal(n if n.y<=0. else -n)
	for k in ([0,2,1,0,3,2] if n.y<=0. else [0,1,2,0,2,3]):
		st.add_vertex([a,b,c,d][k])


static func _rib_point(x: float,y: float,drop: float) -> Vector3:
	return Vector3(x,19.73-.78*absf(x)/7.25-drop,-y)


static func _roof(tower: Node3D, variant: int, lens: Material) -> void:
	var alloy := StandardMaterial3D.new()
	alloy.albedo_color = Color("526581")
	alloy.metallic = .81
	alloy.roughness = .28
	alloy.cull_mode = BaseMaterial3D.CULL_DISABLED
	var ribs := SurfaceTool.new()
	var leds := SurfaceTool.new()
	ribs.begin(Mesh.PRIMITIVE_TRIANGLES)
	leds.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Paired, splayed, fan and reverse-swept cooling ribs. These are fixed
	# to the existing roof seats, clear of the well and both crane rails.
	var count := int([3,4,5,3][variant])
	# Face into the bay. Here the underside of the curved survey skin
	# intersects every rib root between the two existing transverse beams.
	var span := float([.17,.46,.19,-.42][variant])
	for side: float in [-1.,1.]:
		for j in count:
			var home := lerpf(14.90,16.51,float(j)/(count-1))
			var last := PackedVector3Array()
			for k in 13:
				var t := k/12.
				var x := side*lerpf(.35,4.70,t)
				var sweep := span*sin(t*1.54) if variant!=2 else (j-2)*span*t*t
				var y := home+sweep
				var w := .162*(1.-.35*t)
				var next := PackedVector3Array([
					_rib_point(x,y-w,.004), _rib_point(x,y-w*.55,.216),
					_rib_point(x,y-w*.21,.306), _rib_point(x,y+w*.21,.306),
					_rib_point(x,y+w*.55,.216), _rib_point(x,y+w,.004)])
				if k:
					for i in 5:
						_rib_quad(leds if i==2 else ribs,last[i],next[i],next[i+1],last[i+1])
				last = next
	for tool in [ribs,leds]:
		tool.index()
		var segment := MeshInstance3D.new()
		segment.name = "Folded cooling fins" if tool == ribs else "Recessed light pipes"
		segment.mesh = tool.commit()
		segment.material_override = alloy if tool == ribs else lens
		segment.visibility_range_end = 850.
		segment.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		tower.add_child(segment)


func mount_copies(checkpoints: Array) -> bool:
	if not _towers.is_empty() or _fittings.size()!=44 or checkpoints.size()!=5:
		return false
	for i in checkpoints.size():
		var site: Dictionary = checkpoints[i]
		if site.get("index")!=i or not site.has_all(["center","yaw_rad"]) or site.center.size()!=3:
			return false
		var lane := Vector3(site.center[0],site.center[2],-float(site.center[1]))
		var orientation := Basis(Vector3.UP,float(site.yaw_rad))
		# +7.50 m ENU left is -7.50 m on the Godot Z axis.
		var datum := Transform3D(orientation,lane+orientation.z*7.50)
		if i==0:
			if datum.origin.distance_to(ORIGIN)>.005 or not datum.basis.is_equal_approx(FRAME.basis):
				return false
			continue
		var tower := Node3D.new()
		tower.name = "F01 • checkpoint %02d" % i
		tower.transform = FRAME.affine_inverse()*datum
		var lens := _band(PALETTE[i-1])
		for source in _fittings:
			var piece := MeshInstance3D.new()
			piece.name = source.name
			piece.mesh = _straight_return(source.mesh) if source.name=="Wing walls and expansion shoes" else source.mesh
			# Vary the existing recessed fittings. Safety markers, structural
			# materials and all original texture references stay shared.
			for j in piece.mesh.get_surface_count():
				var mat := piece.mesh.surface_get_material(j) as ShaderMaterial
				if mat.shader == FINISH and int(mat.get_shader_parameter("stock")) in [13,14,21]:
					piece.set_surface_override_material(j,lens)
			if piece.get_aabb().size.length()<6. or source.name in ["Flush deck joints and fasteners","Recessed louvre pairs and cap seats","Runway maintenance"]:
				piece.visibility_range_end = 720.
				piece.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			tower.add_child(piece)
		_roof(tower,i-1,lens)
		add_child(tower)
		_towers.append(tower)
	return true


func _pool(at: Vector3, energy: float, reach: float, axis: Vector3, angle: float) -> void:
	var lamp := SpotLight3D.new()
	lamp.light_color = preload("res://world/vtx_environment_finish.gd").WORK.linear_to_srgb()
	lamp.light_size = .09
	lamp.light_specular = .72
	lamp.spot_range = reach
	lamp.spot_attenuation = 2.
	lamp.spot_angle = angle
	lamp.spot_angle_attenuation = .75
	lamp.shadow_enabled = true
	lamp.shadow_bias = .036
	lamp.shadow_normal_bias = .35
	lamp.light_volumetric_fog_energy = 3.7 if at.y > 5.0 else 1.8
	lamp.position = at
	lamp.basis = Basis.looking_at(axis.normalized(),Vector3.FORWARD)
	_lamps[lamp] = energy
	add_child(lamp)


func _work_lights() -> void:
	# Downward pools spaced by the beam stations. Leave unlit intervals
	# and rake the inclined shoes from below, away from the driver's eyes.
	for s: float in [-1.,1.]:
		for x in [3.1,9.2,13.7]:
			# Bring the pool under the soffit, not through a ceiling beam.
			_pool(Vector3(x*s,5.83,-7.5),30.,9.8,Vector3(.09*s,-1,0),43.)
			# Wash at the base of the jamb from the recessed vertical strip.
			_pool(Vector3(x*s,3.32,-3.82),3.6,5.,Vector3(.12*s,-1,-.12),51.)
		# Cross-light from the two physical running beam end stops and
		# from the travelling bridge, keeping the centreline clear.
		_pool(Vector3(8.32*s,13.84,13.68),382.,19.,Vector3(-.97*s,-1,-.205),42.)
		_pool(Vector3(5.14*s,15.31,-7.47),138.,15.,Vector3(-.51*s,-1,.43),39.)
		_pool(Vector3(7.24*s,17.87,2.35),132.,17.,Vector3(-.71*s,-.43,-1),45.)
		_pool(Vector3(13.83*s,11.79,-9.16),56.,13.,Vector3(-.34*s,-1,.19),44.)
		for z in [-3.,-10.,8.]:
			_pool(Vector3(7.5*s,11.96,z),48.,10.,Vector3(-.45*s,-1,.21),41.)
		_pool(Vector3(12.64*s,10.75,-4.),13.,7.5,Vector3(-.38*s,-1,0),39.)
		for z in [-3.86,-11.15]:
			_pool(Vector3(16.46*s,3.4,z),9.,6.,Vector3(-.12*s,-1,(-7.5-z)*.12),36.)
		_pool(Vector3(15.75*s,2.2,.44),58.,9.,Vector3(-.27*s,1,-.28),33.)
		_pool(Vector3(7.5*s,10.,3.64),11.,6.,Vector3(-.42*s,-1,.28),34.)
		# The socket leans out over the cut. Light its exposed toe rather
		# than the gap behind it. Centre rays meet the concrete at 5.78 m
		# and the enamel leg at 10.22 m, clear of the diagonals.
		_pool(Vector3(6.4*s,-4.9,13.5),162.,12.,Vector3(0,1,.22),19.)
		_pool(Vector3(8.5*s,13.8,12.8),410.,16.,Vector3(0,-.41,-1),17.)
		_pool(Vector3(8.9*s,18.6,2.),134.,18.,Vector3(-.37*s,-1,.71),34.)
		# Outboard service light from each upper gallery end. Graze the
		# wet retaining cut, pointing away from the travel lanes and pad.
		_pool(Vector3(11.84*s,15.62,-17.71),56.,18.,Vector3(.91*s,-.62,-.81),41.)
	_probe = ReflectionProbe.new()
	_probe.position = Vector3(0.,10.85,0.)
	_probe.size = Vector3(76.,44.,82.)
	# Local, diffuse return from cold open sky through the two ends.
	# The probe footprint is confined to this hillside and its cut.
	_probe.ambient_mode = ReflectionProbe.AMBIENT_COLOR
	_probe.ambient_color = Color("#a1b6d1")
	_probe.intensity = 1.26
	_probe.max_distance = 68.
	_probe.box_projection = true
	_probe.cull_mask = 1
	_probe.enable_shadows = true
	add_child(_probe)


func light(dusk: bool) -> void:
	if _survey != null:
		var local := _survey.duplicate() as ShaderMaterial
		local.set_shader_parameter("review_patch",Vector3(ORIGIN.x,ORIGIN.z,60.))
		_rock.material_override = local
	for band in _bands:
		band.emission_energy_multiplier = 3.15 if dusk else 1.55
	_probe.ambient_color_energy = .267 if dusk else .265
	for lamp in _lamps:
		var level: float = _lamps[lamp]
		lamp.light_energy = level if dusk else level*.74
	for mat in _finishes.values():
		if mat.shader == FINISH:
			mat.set_shader_parameter("evening",1. if dusk else 0.)
		elif mat.shader == preload("res://shaders/vtx_parallax_interior.gdshader"):
			mat.set_shader_parameter("emission_energy",4.3 if dusk else 2.6)
	_probe.update_mode = ReflectionProbe.UPDATE_ONCE
