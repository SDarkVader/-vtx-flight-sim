extends MultiMeshInstance3D
## World-anchored vegetation on the simulator's height field. Grass roots use
## the same diagonal as terrain_height_at(). No collision or solver geometry.

const PLAN := preload("res://world/vaderland_airfield_data.gd").PLAN
const SIZE := 4096
const PATCH_M := 186.0
const CELL := 0.23
# The outer mesh groups shoots at metre spacing with the same instance budget.
const FAR_CELL := 0.96
# Each pair is the number of rows in the close and middle distance grids.
const GRID := {"medium": Vector2i(80, 48), "high": Vector2i(112, 80), "ultra": Vector2i(144, 112)}
const GRASS := preload("res://world/ground_cover.gdshader")
var _mat := ShaderMaterial.new()
var _mask := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_R8)
var _soil: Image
var _apron_regions := []
var _paved := false
var _sealed: ImageTexture
var _half := 0.0
var _pixels := 0.0
var _water := PackedVector2Array()
var _influence := PackedVector4Array()
var _active := false


func _exclude(lo: Vector2, hi: Vector2, pad := 0.0) -> void:
	var start := Vector2i(((lo + Vector2.ONE * (_half - pad)) * _pixels).floor())
	var end := Vector2i(((hi + Vector2.ONE * (_half + pad)) * _pixels).ceil())
	var rect := Rect2i(start, end - start).intersection(Rect2i(0, 0, SIZE, SIZE))
	if rect.has_area():
		_mask.fill_rect(rect, Color.WHITE)


func _block_routes(routes: Array, sidewalk := false) -> void:
	for road in routes:
		var pts: Array = road.get("points", [])
		var radius := float(road.get("width_m", 0.0)) * 0.5 + 1.35
		if sidewalk:
			radius += preload("res://world/meridian_sidewalk.gd").width(road)
		for j in range(1, pts.size()):
			var a := Vector2(pts[j-1][0], pts[j-1][1])
			var b := Vector2(pts[j][0], pts[j][1])
			var steps := maxi(1, ceili(a.distance_to(b) / maxf(6.0, radius)))
			var last := a
			for step in range(1, steps + 1):
				var p := a.lerp(b, float(step) / steps)
				_exclude(last.min(p), last.max(p), radius)
				last = p


func _exclude_courts() -> void:
	# Match the terrain's 8 m building aprons (R) and footways (B). Fill
	# each contiguous span once when building the world, never in flight.
	const COLUMNS := 825
	const ROWS := 450
	const ORIGIN := Vector2(-3300, 1400)
	const CELL_M := 8.0
	const TWO_ROWS := COLUMNS * 4 * 2
	var field := FileAccess.get_file_as_bytes("res://world/meridian-courts.bin")
	if field.size() != COLUMNS * ROWS * 4:
		return
	for y in ROWS:
		var north := ORIGIN.y + CELL_M * y
		var market := absf(north + 4.0 - 1632.0) < 34.0
		var start := -1
		for x in COLUMNS:
			var index := (y * COLUMNS + x) * 4
			# Midpoint of court_coverage's transition, including the 0.86
			# road shoulder weight and 0.68 join between facing aprons.
			# Alpha stores squared-distance falloff to worn paths. Protect
			# both rows of shoots along a path that straddles the 8 m cells.
			var paved := field[index] >= 50 or field[index+2] >= 58 or field[index+3] >= 184
			if not paved:
				paved = (x >= 2 and x < COLUMNS-2 and mini(field[index-8], field[index+8]) >= 73) \
					or (y >= 2 and y < ROWS-2 and mini(field[index-TWO_ROWS], field[index+TWO_ROWS]) >= 73)
			if paved and market and absf(ORIGIN.x + CELL_M*x + 4.0 + 1254.0) < 42.0:
				# Preserve the Lower Market meadow between path and walls.
				paved = maxi(field[index+1], field[index+2]) >= 64
			if paved and start < 0:
				start = x
			if start >= 0 and (not paved or x == COLUMNS-1):
				var end := x + 1 if paved else x
				_exclude(Vector2(ORIGIN.x + start*CELL_M, north), Vector2(ORIGIN.x + end*CELL_M, north + CELL_M))
				start = -1


func _exclude_paving(world: Dictionary) -> void:
	var survey: Dictionary = world.vaderland
	var plaza: Array = survey.get("civic_district", {}).get("plaza", [])
	if plaza.size() >= 2:
		var centre := Vector2(plaza[0], plaza[1])
		var extent := preload("res://world/vaderland_civic_plaza.gd").PAVING_SIZE * .5
		_exclude(centre - extent, centre + extent)
	_block_routes(survey.get("routes", []))
	_block_routes(survey.get("streams", []))
	if world.id == "vaderland-33-meridian" and world.get("displayed_world_sha256") == Links.PINS[world.id]:
		_block_routes(Streets.ROUTES)
		_block_routes(Links.for_survey(world.id,world.displayed_world_sha256),true)
		var paths := preload("res://world/meridian_walks.gd").FACES + preload("res://world/meridian_hill_walks.gd").FACES
		for face: Array in paths:
			var a := Vector2(face[0][0],face[0][1])
			var b := Vector2(face[1][0],face[1][1])
			var c := Vector2(face[2][0],face[2][1])
			_exclude(a.min(b).min(c),a.max(b).max(c),.16)
	const Quay := preload("res://world/vaderland_waterfront.gd")
	if survey.has("landing"):
		for area: Rect2 in Quay.LANDING_WALKS:
			_exclude(Vector2(area.position.x,-area.end.y),Vector2(area.end.x,-area.position.y))
	if survey.has("lantern_marina"):
		var area: Rect2 = Quay.MARINA_WALK
		_exclude(Vector2(area.position.x,-area.end.y),Vector2(area.end.x,-area.position.y))
	# Read the same triangles used by the runway, shoulder, taxiway,
	# exits, stands and forecourt. A conservative one-cell margin stays bare.
	for surface in [PLAN.runway, PLAN.hardstanding, PLAN.pads]:
		var xyz := Marshalls.base64_to_raw(surface.vertices).to_float32_array()
		for i in range(0, xyz.size(), 9):
			var a := Vector2(xyz[i], -xyz[i+2])
			var b := Vector2(xyz[i+3], -xyz[i+5])
			var c := Vector2(xyz[i+6], -xyz[i+8])
			_exclude(a.min(b).min(c), a.max(b).max(c), 0.25)
	for o: Dictionary in world.obstacles:
		if o.get("role") == "conifer" or o.get("kind") == "cylinder" and not o.has("role"):
			continue
		var c: Array = o.get("center", [])
		var h: Array = o.get("half", [])
		if c.size() == 3 and h.size() == 3:
			var center := Vector2(c[0], c[1])
			var span := Vector2(h[0], h[1])
			_exclude(center - span, center + span, 0.5)
	var speedway: Dictionary = survey.get("cathedral_speedway", {}).get("terrain_grid", {})
	if not speedway.is_empty():
		var origin := Vector2(speedway.origin[0], speedway.origin[1])
		_exclude(origin, origin + Vector2(speedway.columns, speedway.rows) * float(speedway.step_m))
	# Rasterise the chart once. Water inside the polygon is excluded even
	# where the physical bed has been lowered for navigation.
	var harbour: Dictionary = world.get("harbour", {})
	if harbour.has("origin"):
		for chart in harbour.get("layout", {}).get("outer", []):
			_water.append(Vector2(harbour.origin[0] + chart[0], harbour.origin[1] - chart[1]))
	if _water.size() >= 3:
		var rows := {}
		var a := (_water[-1] + Vector2.ONE * _half) * _pixels
		for point in _water:
			var b := (point + Vector2.ONE * _half) * _pixels
			for y in range(maxi(0, ceili(minf(a.y, b.y) - 0.5)), mini(SIZE, ceili(maxf(a.y, b.y) - 0.5))):
				if not rows.has(y):
					rows[y] = []
				rows[y].append(lerpf(a.x, b.x, (y + 0.5 - a.y) / (b.y - a.y)))
			a = b
		for y: int in rows:
			var xs: Array = rows[y]
			xs.sort()
			for i in range(1, xs.size(), 2):
				var left := maxi(0, floori(xs[i-1]) - 1)
				var width := mini(SIZE, ceili(xs[i]) + 1) - left
				if width > 0:
					# The polygon was sampled through pixel centres. Cover both
					# adjacent rows as well as the left and right edge pixels.
					var first := maxi(0, y - 1)
					_mask.fill_rect(Rect2i(left, first, width, mini(SIZE, y + 2) - first), Color.WHITE)


# The existing RG8 field holds a signed distance to the closest at-grade
# road edge in R (24 - 32 * R metres), and the leeward wind shadow in G.
# Linear filtering preserves a straight shoulder even between distant samples.
const VERGE_SIDE := 2048
const Streets := preload("res://world/meridian_streets.gd")
const Links := preload("res://world/meridian_links.gd")
const VERGE_KINDS := ["arterial", "express", "quarry", "marina-link", "road", "track",
		"street", "local", "boulevard", "lane"]


static func _verge_segment(data: PackedByteArray, a: Vector2, b: Vector2,
		start_m: float, end_m: float, scale: float) -> void:
	var delta := b - a
	var axis := delta / maxf(delta.length_squared(), 0.0001)
	var first := (24.0 + start_m) * (255.0 / 32.0)
	var taper := (end_m - start_m) * (255.0 / 32.0)
	var units := (255.0 / 32.0) / scale
	var band := (maxf(start_m, end_m) + 24.0) * scale
	var low := a.min(b) - Vector2.ONE * band
	var high := a.max(b) + Vector2.ONE * band
	# Clip each scanline on long diagonals instead of walking the entire box.
	var clip := absf(delta.y) > band and absf(delta.x) > band
	var reach := band / absf(delta.y) if clip else 0.0
	for y in range(maxi(0, ceili(low.y - 0.5)), mini(VERGE_SIDE, ceili(high.y - 0.5))):
		var left := low.x
		var right := high.x
		if clip:
			var mid := (y + 0.5 - a.y) / delta.y
			var x0 := a.x + delta.x * clampf(mid - reach, 0.0, 1.0)
			var x1 := a.x + delta.x * clampf(mid + reach, 0.0, 1.0)
			left = minf(x0, x1) - band
			right = maxf(x0, x1) + band
		for x in range(maxi(0, ceili(left - 0.5)), mini(VERGE_SIDE, ceili(right - 0.5))):
			var k := (y * VERGE_SIDE + x) * 2
			if data[k] == 255:
				continue
			var d := Vector2(x + 0.5, y + 0.5) - a
			var along := clampf(d.dot(axis), 0.0, 1.0)
			var value := roundi(first + taper * along - (d - delta * along).length() * units)
			if value > data[k]:
				data[k] = mini(255, value)


func _verge_field(world: Dictionary, feathers: Array = []) -> Image:
	const SIDE := VERGE_SIDE
	const WIND := Vector2(0.92848,0.37139) # Survey east/north, as in cloud drift.
	var scale := SIDE/(2.0*_half)
	var origin := Vector2.ONE*(SIDE*0.5)
	var data := PackedByteArray()
	data.resize(2*SIDE*SIDE)
	# Use the visible streets rather than the superseded grid. Retain the
	# separate, conservative exclusion mask used for natural/loose-soil tests.
	var routes: Array = world.vaderland.get("routes", []).duplicate()
	routes.append_array(Streets.ROUTES)
	if Links.supports(world.get("id", ""), world.get("displayed_world_sha256", "")):
		routes.append_array(Links.for_survey(world.id, world.displayed_world_sha256))
	for road: Dictionary in routes:
		if road.has("deck_z_m") or road.get("kind", "") not in VERGE_KINDS:
			continue
		var title := str(road.get("name", ""))
		if (title.begins_with("North street ") and title.trim_prefix("North street ").is_valid_int()) \
				or (title.begins_with("Terrace ") and title.trim_prefix("Terrace ").is_valid_int()):
			continue
		var radius := 0.5 * float(road.width_m)
		var path: Array = road.points
		for j in range(1, path.size()):
			var a := Vector2(path[j-1][0], path[j-1][1]) * scale + origin
			var b := Vector2(path[j][0], path[j][1]) * scale + origin
			_verge_segment(data, a, b, radius, radius, scale)
	for taper: Dictionary in feathers:
		var path: PackedVector2Array = taper.points
		var widths: PackedFloat32Array = taper.widths
		for j in range(1, mini(path.size(), widths.size())):
			_verge_segment(data, path[j-1] * scale + origin, path[j] * scale + origin,
					0.5 * widths[j-1], 0.5 * widths[j], scale)
	for item: Dictionary in world.obstacles:
		var tree: bool = item.get("role","") == "conifer" or item.get("kind") == "cylinder" and not item.has("role")
		if not tree and item.get("role","") not in ["architecture","rock","wall"]:
			continue
		var bounds: Array = item.half
		var height := 2.0*float(bounds[2])
		var radius := float(item.get("crown_radius_m",maxf(bounds[0],bounds[1])))
		if height < 2.4 or radius < 0.85:
			continue
		# A broad wind shadow behind real obstacles, with a soft recovery.
		# Overlapping trees shade the same patch once, without summing gusts.
		var length := clampf(height*1.6,7.0,32.0)*scale
		var width := clampf(radius+3.6,6.5,19.0)*scale
		var centre := Vector2(item.center[0],item.center[1])*scale + origin + WIND*length*0.56
		var extent := Vector2(length+width*0.4,width+length*0.4)
		var lo := centre-extent
		var hi := centre+extent
		for y in range(maxi(0,floori(lo.y)),mini(SIDE,ceili(hi.y))):
			for x in range(maxi(0,floori(lo.x)),mini(SIDE,ceili(hi.x))):
				var k := (y*SIDE+x)*2+1
				var d := Vector2(x+0.5,y+0.5)-centre
				var u := d.dot(WIND)/length
				var v := d.cross(WIND)/width
				var weight := 1.0-smoothstep(0.08,1.0,u*u+v*v)
				data[k] = maxi(data[k],roundi(255.0*weight))
	return Image.create_from_data(SIDE,SIDE,false,Image.FORMAT_RG8,data)


# The same 16 triangles describe either eight shoots or one embedded
# flake of scree. Encode a second set of local coordinates in vertex colour.
# A long blade supplies a bevel and cap, a short one closes the corner.
static func _flake_ring(i: int, upper: bool) -> Color:
	var angle := TAU*(i+0.5)/8.0 if upper else TAU*i/8.0
	var radius := 0.312 if upper else 0.486
	return Color(0.5+radius*cos(angle),0.5+radius*sin(angle),0.54 if upper else 0.0)


# Preserve only small patches of the Original grass mask. The two modes
# share one texture. Switching appearance is the only time we upload it again.
func set_ward_paving(active: bool) -> void:
	if active == _paved or _apron_regions.is_empty():
		return
	for entry: Array in _apron_regions:
		var rect: Rect2i = entry[0]
		if active:
			_mask.fill_rect(rect,Color.WHITE)
		else:
			_mask.blit_rect(entry[1],Rect2i(Vector2i.ZERO,rect.size),rect.position)
	_paved = active
	_sealed.update(_mask)


func build(world: Dictionary, materials: Array[ShaderMaterial], night: float, feathers: Array = []) -> void:
	name = "Survey grass and exposed soil"
	_half = world.half_m
	_pixels = SIZE / (2.0 * _half)
	_exclude_paving(world)
	if not materials.is_empty() and materials[0].get_shader_parameter("use_courts") == true:
		_exclude_courts()
	var noise := FastNoiseLite.new()
	noise.seed = int(world.seed)
	noise.frequency = 0.021
	noise.fractal_octaves = 4
	_soil = noise.get_seamless_image(512, 512)
	_soil.generate_mipmaps()
	var field := ImageTexture.create_from_image(_soil)
	if world.id == "vaderland-33-meridian" and world.get("displayed_world_sha256") == Links.PINS[world.id]:
		for entry: Array in preload("res://world/meridian_aprons.gd").footprints(world.obstacles):
			var face: PackedVector2Array = entry[0]
			var bounds := Rect2(face[0],Vector2.ZERO)
			for corner in face:
				bounds=bounds.expand(corner)
			var lo := Vector2i(((bounds.position+Vector2.ONE*(_half-.14))*_pixels).floor())
			var hi := Vector2i(((bounds.end+Vector2.ONE*(_half+.14))*_pixels).ceil())
			var rect := Rect2i(lo,hi-lo).intersection(Rect2i(0,0,SIZE,SIZE))
			if rect.has_area():
				_apron_regions.append([rect,_mask.get_region(rect)])
	var hard := ImageTexture.create_from_image(_mask)
	_sealed = hard
	var verge := ImageTexture.create_from_image(_verge_field(world, feathers))
	_mat.shader = GRASS
	_mat.set_shader_parameter("verge_field", verge)
	for surface in materials:
		surface.set_shader_parameter("soil_field", field)
		surface.set_shader_parameter("soil_pitch", PATCH_M)
		surface.set_shader_parameter("sealed", hard)
		surface.set_shader_parameter("verge_field", verge)
	var heights := PackedFloat32Array()
	for row: Array in world.heights_m:
		heights.append_array(PackedFloat32Array(row))
	var n: int = world.heights_m.size()
	var grid := Image.create_from_data(n, n, false, Image.FORMAT_RF, heights.to_byte_array())
	_mat.set_shader_parameter("bed", ImageTexture.create_from_image(grid))
	_mat.set_shader_parameter("sealed", hard)
	_mat.set_shader_parameter("soil_field", field)
	_mat.set_shader_parameter("soil_pitch", PATCH_M)
	_mat.set_shader_parameter("night_amount", night)
	_mat.set_shader_parameter("map_span", _half * 2.0)
	_mat.set_shader_parameter("cell_m", CELL)
	_mat.set_shader_parameter("far_cell_m", FAR_CELL)
	_influence.resize(8)
	_mat.set_shader_parameter("force_count", 0)
	_mat.set_shader_parameter("pressure", _influence)
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	custom_aabb = AABB(Vector3(-_half, -500, -_half), Vector3(_half*2, 4000, _half*2))
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	# A single indexed tuft. Taller leaves have a second joint for blade
	# curvature and flex. The interleaved short shoots fill out the roots.
	for i in 8:
		var axis := Vector3(cos(i * 2.4), 0.0, sin(i * 2.4))
		var toe := axis * (0.014 + 0.009 * i)
		var width := axis.cross(Vector3.UP) * (0.008 + 0.002 * (i % 3))
		var tall := i % 2 == 0
		var reach := 0.044 + 0.011 * (i % 4)
		var height := (0.162 if tall else 0.095) + 0.014 * ((i * 3) % 5)
		var tip := toe + axis * reach + Vector3.UP * height
		var left := toe - width
		var right := toe + width
		var leaf := float((i * 5) % 8) / 7.0
		var rock_left := _flake_ring(i,false)
		var rock_right := _flake_ring((i+1)%8,false)
		var rock_tip := _flake_ring(i,true)
		if tall:
			var joint := toe + Vector3.UP * (height * 0.58) + axis * (reach * 0.24)
			var a := joint - width * 0.68
			var b := joint + width * 0.68
			var rock_a := _flake_ring((i+7)%8,true)
			var rock_b := _flake_ring(i+1,true)
			var quad := [left,right,a,b]
			var stone := [rock_left,rock_right,rock_a,rock_b]
			for k in [0,1,2,2,1,3]:
				surface.set_color(stone[k])
				surface.set_uv(Vector2(leaf, quad[k].y / height))
				surface.add_vertex(quad[k])
			left = a
			right = b
			rock_left = rock_a
			rock_right = rock_b
			rock_tip = Color(0.43,0.56,1.0)
		var tri := [left,right,tip]
		var cap := [rock_left,rock_right,rock_tip]
		for k in 3:
			surface.set_color(cap[k])
			surface.set_uv(Vector2(leaf, tri[k].y / height))
			surface.add_vertex(tri[k])
	surface.index()
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = surface.commit()
	multimesh.instance_count = GRID.ultra.length_squared()
	for i in multimesh.instance_count:
		multimesh.set_instance_transform(i, Transform3D.IDENTITY)
	set_graphics_quality("ultra")
	add_to_group("vtx_world_graphics_quality")


func set_graphics_quality(quality: String) -> void:
	var grid: Vector2i = GRID.get(quality, GRID.medium)
	visible = quality != "low"
	_mat.set_shader_parameter("cells", grid.x)
	_mat.set_shader_parameter("far_cells", grid.y)
	multimesh.visible_instance_count = grid.length_squared()


func natural(position: Vector3) -> bool:
	var p := Vector2(position.x, -position.z)
	if maxf(absf(p.x), absf(p.y)) >= _half or not p.is_finite():
		return false
	var xy := Vector2i((p + Vector2.ONE * _half) * _pixels)
	return _mask.get_pixelv(xy).r < 0.5


func loose_soil(position: Vector3) -> bool:
	if not natural(position) or position.y >= 720.0:
		return false
	var uv := Vector2(position.x, -position.z) / PATCH_M
	return _soil.get_pixelv(Vector2i((uv - uv.floor()) * 512.0)).r > 0.60


func set_simulation_time(seconds: float) -> void:
	_mat.set_shader_parameter("scenery_clock", fposmod(seconds, 4096.0))


func apply_forces(view: Dictionary, actor: Node3D) -> void:
	if not visible:
		return
	var truth: Variant = view.get("rendering_truth")
	var valid := bool(view.get("active", false)) and truth is Dictionary and actor != null and actor.visible
	if not valid and not _active:
		return
	_active = valid
	_influence.fill(Vector4.ZERO)
	var count := 0
	if valid:
		var contact_data: Variant = truth.get("contact")
		var supports: Array = contact_data.samples if contact_data is Dictionary and contact_data.get("samples") is Array else []
		var bodies: Variant = truth.get("body_poses")
		var measured: Variant = preload("res://world/ground_disturbance.gd")._pose(bodies.get("airframe")) if bodies is Dictionary else null
		var i := 0
		for contact in supports:
			if measured == null or i >= 4 or not contact is Dictionary or contact.get("other_geom") != "terrain" \
					or not str(contact.get("vehicle_geom", "")).begins_with("tyre_"):
				continue
			var reading := preload("res://world/ground_disturbance.gd")._vector(contact.get("position_world_m"))
			if not reading.is_finite():
				continue
			var point: Vector3 = actor.global_transform * (measured.affine_inverse() * reading)
			if absf(point.y - get_parent().terrain_height_at(point)) > 0.18:
				continue
			var load_n := clampf(float(contact.get("normal_force_n", 0)) / 4300.0, 0.0, 1.0)
			_influence[i] = Vector4(point.x, -point.z, 0.55, load_n)
			i += 1
			count = i
		if actor.get("_wheel_wash") != null:
			i = 4
			for nozzle in actor._wheel_wash.stations.values():
				if i >= _influence.size():
					break
				if nozzle.measured_fraction == null or nozzle.measured_fraction < 0.01:
					continue
				var p: Vector3 = nozzle.global_position
				var down: Vector3 = nozzle.global_basis.y.normalized()
				var height: float = p.y - get_parent().terrain_height_at(p)
				if height < -0.1 or height > 7.0 or down.y > -0.35:
					continue
				var hit := p + down * maxf(0.0, height) / -down.y
				var strength := sqrt(float(nozzle.measured_fraction)) * (1.0 - smoothstep(0.4, 7.0, height))
				_influence[i] = Vector4(hit.x, -hit.z, 1.75 + height * 0.52, strength)
				i += 1
				count = i
	_mat.set_shader_parameter("force_count", count)
	_mat.set_shader_parameter("pressure", _influence)
