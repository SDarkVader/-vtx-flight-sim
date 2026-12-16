extends Node3D
## Render the canonical world snapshot. Collision and flight remain in the solver.

const StreetIrradiance = preload("res://world/meridian_irradiance.gd")
const MeridianLinks = preload("res://world/meridian_links.gd")
const MeridianStreets = preload("res://world/meridian_streets.gd")
const MeridianFootways = preload("res://world/meridian_footways.gd")
const RoadOwnership = preload("res://world/meridian_road_ownership.gd")
const PublicRealm = preload("res://world/meridian_public_realm.gd")
const TowerRaymond = preload("res://world/vaderland_tower_raymond.gd")
const IrisOffice = preload("res://world/vaderland_iris_office.gd")
const IrisDrive = preload("res://world/vaderland_iris_drive.gd")
const IrisExterior = preload("res://world/vaderland_iris_exterior.gd")
const CivicPlaza = preload("res://world/vaderland_civic_plaza.gd")
const SurveyedAirfield = preload("res://world/vaderland_airfield.gd")
const AirfieldServices = preload("res://world/vaderland_airfield_services.gd")
const RoadCuts = preload("res://world/vaderland_cuts.gd")
const RoadMerges = preload("res://world/vaderland_road_merges.gd")
const TerminalConcourse = preload("res://world/vaderland_terminal_concourse.gd")
const VaderlandEnvironment = preload("res://world/vaderland_environment.gd")
const VaderlandTerminal = preload("res://world/vaderland_terminal.gd")
const SurveyedSurfaces = preload("res://world/vaderland_surfaces.gd")
const Coast = preload("res://world/vaderland_coast.gd")
const VaderlandWater = preload("res://world/vaderland_water.gd")
const VaderlandTide = preload("res://world/vaderland_tide.gd")
const UNDERWATER_SHADER := preload("res://world/vaderland_underwater.gdshader")
const VaderlandTwinFalls = preload("res://world/vaderland_twin_falls.gd")
const FallsBridge = preload("res://world/vaderland_falls_bridge.gd")
const VerticalLoops := preload("res://world/vertical_loops.gd")
const ProvingLoop = preload("res://world/proving_loop.gd")
const CIRQUE_ROCK_SHADER = preload("res://world/northwest_cirque_rock.gdshader")
const ALPINE_RESORT = preload("res://world/alpine_assets/east-ridge-survey.glb")
const EastRidgeStationMaterials = preload("res://world/east_ridge_station_materials.gd")
const LanternMarkers = preload("res://world/vaderland_lantern_markers.gd")
const VaderlandPlanting = preload("res://world/vaderland_planting.gd")
const CathedralSpeedway = preload("res://world/cathedral_speedway.gd")
const BUILDING_SHADER = preload("res://world/building_windows.gdshader")
const DETAILED_BUILDING_SHADER = preload("res://world/building_windows_detail.gdshader")
const Displays = preload("res://world/meridian_displays.gd")
const FacadeGeometry = preload("res://world/meridian_facade_geometry.gd")
const FACADE_SHADER = preload("res://world/meridian_facades.gdshader")
# Detailed asphalt uses Road's sRGB binder colours. Vertex alpha selects the surface finish.
const STREET_FINISH := {
	"boulevard": "#36424e", "arterial": "#3e4448", "street": "#41454a",
	"local": "#424952", "lane": "#494b4d", "cycleway": "#685047",
}
const FACADE_TEXTURES := {
	"alloy_normal": preload("res://world/surface_textures/alloy-normal.webp"),
	"alloy_rough": preload("res://world/surface_textures/alloy-rough.webp"),
	"alloy": preload("res://world/facade_textures/airfield-service-alloy-base.webp"),
	"offices": preload("res://world/facade_textures/meridian-offices.webp"),
	"lounge": preload("res://world/facade_textures/meridian-lounge.webp"),
	"shops": preload("res://world/facade_textures/meridian-shops.webp"),
	"street_fronts": preload("res://world/facade_textures/meridian-street-frontages.webp"),
	"court_rooms": preload("res://world/facade_textures/parallax-night-venues.webp"),
	"metal": preload("res://world/facade_textures/meridian-metal.webp"),
	"slate": preload("res://world/facade_textures/slate-base.webp"),
	"ceramic": preload("res://world/facade_textures/facade-base.webp"),
	"survey_sky_day": preload("res://world/facade_textures/sky-day.webp"),
	"survey_sky_night": preload("res://world/environment_textures/sky-night.webp"),
	"reflection_day": preload("res://world/facade_textures/avenue-reflection-day.webp"),
	"reflection_night": preload("res://world/facade_textures/avenue-reflection-night.webp"),
	"city_light_density": preload("res://world/environment_textures/meridian-city-density.png"),
}
const Cathedral = preload("res://world/cathedral.gd")
const HillWalks = preload("res://world/meridian_hill_walks.gd")
const Spar = preload("res://world/meridian_spar.gd")
const STREET_LAMP_SHADER = preload("res://world/meridian_street_lamp.gdshader")
const LAMP_POOL_SHADER = preload("res://world/lamp_pool.gdshader")
const Entrances = preload("res://world/vaderland_entrances.gd")
const Forecourts := preload("res://world/meridian_forecourts.gd")
const RoofLighting = preload("res://world/vaderland_roof_lighting.gd")
const MarketLife = preload("res://world/vaderland_market_life.gd")
const TILE_CELLS := 80
const VADERLAND_33_1_SHA := "3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed"
const PROVING_LOOP_ROUTES := {
	"approach": "Proving Apron Grand Loop access",
	"arc": "Proving Apron Grand Loop deck",
	"runout": "Proving Apron Grand Loop braking straight",
	"return": "Proving Apron Grand Loop return to Gallery east approach",
	"east-link": "Proving Apron eastern link",
	"east-run-up": "Proving Apron eastern run-up",
	"west-link": "Proving Apron western link",
	"west-run-up": "Proving Apron western run-up",
}
const ROAD_STEP := 12.0
# MuJoCo uses the surveyed triangles. Keep the anti-flicker separation below
# the five millimetre spawn clearance and drape paint on the same facets.
const CITY_ROAD_OFFSET := 0.004
const CITY_PAINT_OFFSET := 0.007
const AIRPORT_LANDING_ROADS := ["Airport landing road", "Airport Landing lay-by"]
const AIRPORT_LANDING_JUNCTION := Rect2(120.0, -607.0, 200.0, 161.0)
const STREET_POLE_CLEARANCE := 0.22
const LAMP_LIMIT := 1850
const BUILDING_TILE_METRES := 440.0
const STREET_KINDS := ["street", "arterial", "boulevard", "local", "lane", "express", "viaduct"]
const ROAD_COLORS := {
	"street": Color(0.14, 0.16, 0.18),
	"track": Color(0.27, 0.22, 0.17),
	"lane": Color(0.18, 0.16, 0.14),
	"taxi": Color(0.18, 0.195, 0.205),
	"boardwalk": Color(0.30, 0.235, 0.18),
	"viaduct": Color(0.18, 0.19, 0.20),
}


class Triangles:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()

	func add(a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
		var normal := (b - a).cross(c - a).normalized()
		if normal.length_squared() < 0.01:
			return
		points.append(a)
		points.append(c)
		points.append(b)
		for _corner in range(3):
			normals.append(normal)
			colors.append(tint)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color) -> void:
		add(a, b, c, tint)
		add(a, c, d, tint)

	func make_mesh(material: Material) -> ArrayMesh:
		return make_surface(points, normals, colors, material)

	static func make_surface(
		vertices: PackedVector3Array, directions: PackedVector3Array, tints: PackedColorArray,
		material: Material, indices := PackedInt32Array(), uv := PackedVector2Array()
	) -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = directions
		arrays[Mesh.ARRAY_COLOR] = tints
		if not uv.is_empty():
			arrays[Mesh.ARRAY_TEX_UV] = uv
		if not indices.is_empty():
			arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		return mesh


class CourseRibbon extends Triangles:
	var alignment := PackedVector2Array()
	var grid_half: float
	var grid_step: float
	var grid_cells: int
	var terrain_height: Callable
	var offset: float
	var surface_offset: Callable

	func _init(half: float, step: float, cells: int, height: Callable, height_offset: float) -> void:
		grid_half = half
		grid_step = step
		grid_cells = cells
		terrain_height = height
		offset = height_offset

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color) -> void:
		add_section([a, b, c, d], 0.0, 0.0, 0.0, tint)

	func add_section(corners: Array[Vector3], half_width: float, start: float, end: float, tint: Color) -> void:
		var a := Vector4(corners[0].x, -corners[0].z, -half_width, start)
		var b := Vector4(corners[1].x, -corners[1].z, -half_width, end)
		var c := Vector4(corners[2].x, -corners[2].z, half_width, end)
		var d := Vector4(corners[3].x, -corners[3].z, half_width, start)
		_drape(PackedVector4Array([a, b, c]), tint)
		_drape(PackedVector4Array([a, c, d]), tint)

	func drape_triangle(face: Array) -> void:
		var a := Vector4(float(face[0][0]), float(face[0][1]), 0.0, 0.0)
		var b := Vector4(float(face[1][0]), float(face[1][1]), 0.0, 0.0)
		var c := Vector4(float(face[2][0]), float(face[2][1]), 0.0, 0.0)
		if Vector2(b.x - a.x, b.y - a.y).cross(Vector2(c.x - a.x, c.y - a.y)) < 0.0:
			var swap := b
			b = c
			c = swap
		_drape(PackedVector4Array([a, b, c]), Color(0.28, 0.29, 0.30))

	func drape_polygon(face: PackedVector2Array, tint: Color) -> void:
		if face.size() < 3:
			return
		var a := Vector4(face[0].x, face[0].y, 0.0, 0.0)
		for index in range(1, face.size() - 1):
			var b := Vector4(face[index].x, face[index].y, 0.0, 0.0)
			var c := Vector4(face[index + 1].x, face[index + 1].y, 0.0, 0.0)
			if (face[index] - face[0]).cross(face[index + 1] - face[0]) < 0.0:
				_drape(PackedVector4Array([a, c, b]), tint)
			else:
				_drape(PackedVector4Array([a, b, c]), tint)

	func _drape(face: PackedVector4Array, tint: Color) -> void:
		# Preserve the course's metre UVs while clipping to the same diagonal as terrain.
		var low := Vector2(face[0].x, face[0].y)
		var high := low
		for point in face:
			var xy := Vector2(point.x, point.y)
			low = low.min(xy)
			high = high.max(xy)
		var first := Vector2i((low + Vector2.ONE * grid_half) / grid_step).clamp(Vector2i.ZERO, Vector2i.ONE * (grid_cells - 1))
		var last := Vector2i((high + Vector2.ONE * grid_half) / grid_step).clamp(Vector2i.ZERO, Vector2i.ONE * (grid_cells - 1))
		var across := Vector2(grid_step, 0.0)
		var along := Vector2(0.0, grid_step)
		for row in range(first.y, last.y + 1):
			for column in range(first.x, last.x + 1):
				var a := Vector2(column, row) * grid_step - Vector2.ONE * grid_half
				var b := a + across
				var c := b + along
				var d := a + along
				_project(_clip(_clip(_clip(face, a, b), b, c), c, a), tint)
				_project(_clip(_clip(_clip(face, a, c), c, d), d, a), tint)

	func _clip(polygon: PackedVector4Array, a: Vector2, b: Vector2) -> PackedVector4Array:
		var clipped := PackedVector4Array()
		var edge := b - a
		for index in range(polygon.size()):
			var from := polygon[index]
			var to := polygon[(index + 1) % polygon.size()]
			var side_from := edge.cross(Vector2(from.x, from.y) - a)
			var side_to := edge.cross(Vector2(to.x, to.y) - a)
			if side_from >= 0.0:
				clipped.append(from)
			if (side_from >= 0.0) != (side_to >= 0.0):
				clipped.append(from.lerp(to, side_from / (side_from - side_to)))
		return clipped

	func _project(polygon: PackedVector4Array, tint: Color) -> void:
		if polygon.size() < 3:
			return
		var corners := PackedVector3Array()
		var transition := surface_offset.is_valid()
		for point in polygon:
			var y: float = terrain_height.call(Vector2(point.x, point.y))
			var lift: float = surface_offset.call(point, y) if transition else offset
			corners.append(Vector3(point.x, y + lift, -point.y))
		for index in range(1, polygon.size() - 1):
			var before := points.size()
			add(corners[0], corners[index], corners[index + 1], tint)
			if points.size() > before:
				alignment.append(Vector2(polygon[0].z, polygon[0].w))
				alignment.append(Vector2(polygon[index + 1].z, polygon[index + 1].w))
				alignment.append(Vector2(polygon[index].z, polygon[index].w))

	func make_mesh(material: Material) -> ArrayMesh:
		return make_surface(points, normals, colors, material, PackedInt32Array(), alignment)


var stats: Dictionary = {}
var detailed_city := false
var _visual_environment: VaderlandEnvironment
var _storefront_lights: Array = []
var _iris_bollards := PackedVector3Array()
const InstrumentRoom = preload("res://world/vaderland_instrument_room.gd")
const Records = preload("res://world/vaderland_records.gd")
var _records: Records
var _instruments: InstrumentRoom
var _iris_office: IrisOffice
var _iris_drive: IrisDrive
var _iris_exterior: IrisExterior
var _civic_plaza: CivicPlaza
var _airfield_services: AirfieldServices
var _authored_owned: Dictionary = {}
var _authored_routes: Dictionary = {}
var _water_material: ShaderMaterial
var _breakers: ShaderMaterial
var _water_surface: MeshInstance3D
var _water_wash: MeshInstance3D
var _water_tide: VaderlandTide
var _water_rings: Array[PackedVector2Array] = []
var _underwater: MeshInstance3D
var _underwater_material: ShaderMaterial
const GroundCover := preload("res://world/ground_cover.gd")
const GroundDisturbance := preload("res://world/ground_disturbance.gd")
var _cover: GroundCover
var _disturbance: GroundDisturbance
var _coast_ground: Array[ShaderMaterial] = []
var _finished_piers := {}
var _twin_falls: VaderlandTwinFalls
var _terrain: Node3D
var _speedway: CathedralSpeedway
var _facade_material: ShaderMaterial
var _roof_lighting: RoofLighting
var _market_life: MarketLife
const LightMotion := preload("res://world/light_motion.gd")
var _light_motion: LightMotion
var view_camera: Camera3D
var _cloud_surfaces: Array[ShaderMaterial] = []
var _scenery_tick := -1
var _heights: Array = []
var _grid := 0
var _half := 0.0
var _step := 0.0
var _terrain_cutout := Rect2()
var _lamps := PackedVector3Array()
var _street_lamps: Dictionary = {}
var _signals: Node3D
var _street_irradiance: StreetIrradiance
var _ward_lights: Array[Vector2] = []
var _light_field: Texture2D
var _shop_strip: Texture2D
var _city_clocks: Array[ShaderMaterial] = []
var _city_seconds := 0.
var _merges := RoadMerges.new()
var _city_layers: Dictionary[bool, Node3D] = {}
var _city_stats: Dictionary[bool, Dictionary] = {}


static func to_scene(xyz: Array) -> Vector3:
	return Vector3(float(xyz[0]), float(xyz[2]), -float(xyz[1]))


func build(world: Dictionary, prepare_appearances := false, lighting_mode: StringName = &"dusk") -> bool:
	var steps := _world_build_steps(world, prepare_appearances, lighting_mode)
	for step: Callable in steps:
		if not _run_build_step(step):
			return false
	return not steps.is_empty()


func build_during_startup(world: Dictionary, prepare_appearances: bool, lighting_mode: StringName, cancelled: Callable) -> bool:
	var steps := _world_build_steps(world, prepare_appearances, lighting_mode)
	var next_frame_usec := Time.get_ticks_usec() + 16000
	for step: Callable in steps:
		if cancelled.call() or not _run_build_step(step):
			return false
		if Time.get_ticks_usec() >= next_frame_usec:
			await get_tree().process_frame
			next_frame_usec = Time.get_ticks_usec() + 16000
	return not steps.is_empty() and not cancelled.call()


func _run_build_step(step: Callable) -> bool:
	var result: Variant = step.call()
	return result == null or result == true


func _world_build_steps(world: Dictionary, prepare_appearances: bool, lighting_mode: StringName) -> Array[Callable]:
	if not stats.is_empty():
		return []
	var started := Time.get_ticks_msec()
	_heights = world.get("heights_m", [])
	_grid = _heights.size()
	_half = float(world.get("half_m", 0.0))
	var streets: Dictionary = world.get("vaderland", {})
	var world_sha := str(world.get("displayed_world_sha256", ""))
	if _grid < 2 or _half <= 0.0 or streets.is_empty() or world_sha.length() != 64:
		return []
	for row in _heights:
		if not row is Array or row.size() != _grid:
			return []
	_step = 2.0 * _half / float(_grid - 1)
	_light_motion = LightMotion.new()
	add_child(_light_motion)
	_storefront_lights = streets.get("parallax_court", {}).get("storefronts", [])
	for lamp: Dictionary in streets.get("frontage", {}).get("lights", []):
		var xyz: Array = lamp.get("xyz", [])
		if lamp.get("site") == "frontage" and xyz.size() == 3:
			_iris_bollards.append(to_scene(xyz))
	stats = {
		"world_id": str(world.get("id", "")),
		"world_version": str(world.get("version", "")),
		"world_sha256": world_sha,
		"city_appearance": "detailed" if detailed_city else "original",
		"terrain_samples": _grid * _grid,
		"terrain_tiles": 0,
		"road_count": 0,
		"road_paint_strips": 0,
		"structure_count": 0,
		"architecture_batches": 0,
		"traffic_count": 0,
		"lamp_count": 0,
		"street_pole_count": 0,
		"market_lots": 0,
		"roof_pad_count": 0,
	}
	_add_environment(lighting_mode)
	var speedway: Dictionary = streets.get("cathedral_speedway", {})
	var cutout := CathedralSpeedway.terrain_bounds(speedway.get("terrain_grid", {}))
	var use_courts: bool = world.get("displayed_world_sha256") in [
		"3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c",
		"3246de7571f50e2af2fb7edaf41094db32ff590ca3ff6275e69efde70e85d607",
		"cf2d1224884f4222fb01713d0e73e8cb81709f92f4e4e11555be089bccb2b8bd"]
	var steps := _terrain_steps(world.get("runway", {}), cutout, use_courts)
	steps.append_array([
		_build_cathedral_speedway.bind(speedway),
		_add_water.bind(world),
		_build_alpine_scenery.bind(world),
		_build_falls_bridge.bind(world),
		_build_cirque_stage.bind(world),
		_build_airfield.bind(world),
		_build_terminal.bind(world),
		_build_terminal_concourse.bind(world),
		_build_airfield_services.bind(world),
		_build_iris.bind(world),
		_build_civic_plaza.bind(world),
		_build_mountain.bind(world),
		_build_instruments.bind(world),
		_build_lantern_course.bind(world),
	])
	if not streets.get("vertical_loops", []).is_empty():
		steps.append(_build_vertical_loops.bind(world))
	if streets.has("proving_loop"):
		steps.append(_build_proving_loop.bind(streets, world.get("obstacles", [])))
	steps.append(_build_surveyed_planting.bind(world))
	steps.append(_build_market_life.bind(world))
	if prepare_appearances:
		steps.append(_build_appearance_options.bind(world, streets))
	else:
		steps.append(_build_city_layer.bind(world, streets, self, true))
	steps.append(_build_market.bind(streets.get("quarter", {}), stats["world_id"], world_sha))
	steps.append(_finish_world.bind(world, streets, started))
	return steps


func _finish_world(world: Dictionary, streets: Dictionary, started: int) -> void:
	_visual_environment.set_meridian_detail(stats.has("frontage_displays"))
	var public_realm := PublicRealm.new()
	if public_realm.build(world, _visual_environment.get_night_amount()):
		add_child(public_realm)
		stats["public_realm"] = public_realm.stats
	else:
		public_realm.free()
	_build_roof_pads(streets.get("neighbourhoods", {}).get("pads", []))
	_roof_lighting = RoofLighting.new()
	add_child(_roof_lighting)
	stats["roof_lighting"] = _roof_lighting.build(world, _height_at)
	if streets.has("airfield") and world.has("seed") and not _coast_ground.is_empty():
		var cuts := RoadCuts.new()
		add_child(cuts)
		stats["rock_cuts"] = cuts.build(world,terrain_height_at)
		_cover = GroundCover.new()
		add_child(_cover)
		_cover.build(world, _coast_ground, _visual_environment.get_night_amount(), _merges.feathers)
		_cover.set_ward_paving(detailed_city)
		_disturbance = GroundDisturbance.new()
		add_child(_disturbance)
	if stats.get("world_id") == "vaderland-33-meridian":
		preload("res://world/vaderland_far_shore.gd").new().build(self, world.get("obstacles", []))
	stats["environment_finish"] = preload("res://world/vtx_environment_finish.gd").new().apply(self)
	if world.get("id") == "vaderland-33-meridian":
		stats["ovb_dispatch"] = preload("res://world/ovb_dispatch.gd").build(self,world,_height_at)
	_refresh_atmosphere()
	set_simulation_time(0.0)
	stats["build_ms"] = Time.get_ticks_msec() - started
	for appearance_stats: Dictionary in _city_stats.values():
		for field in ["market_lots", "market_footway_faces", "public_realm", "roof_pad_count",
				"roof_lighting", "traffic_count", "rock_cuts", "build_ms"]:
			if stats.has(field):
				appearance_stats[field] = stats[field]


func set_city_appearance(detail: bool) -> bool:
	if detail == detailed_city:
		return true
	if not _city_layers.has(detail):
		return false
	# Traffic, terrain and the runway stay in the shared scene at their current time.
	_city_layers[detailed_city].hide()
	_city_layers[detail].show()
	detailed_city = detail
	stats = _city_stats[detail]
	if _cover != null:
		_cover.set_ward_paving(detail)
	_visual_environment.set_meridian_detail(stats.has("frontage_displays"))
	_refresh_atmosphere()
	return true


func _build_appearance_options(world: Dictionary, streets: Dictionary) -> bool:
	var initial := detailed_city
	var shared_stats := stats.duplicate()
	var runway_lamps := _lamps.duplicate()
	for detail: bool in [initial, not initial]:
		detailed_city = detail
		stats = shared_stats.duplicate()
		stats["city_appearance"] = "detailed" if detail else "original"
		_lamps = runway_lamps.duplicate()
		_street_lamps.clear()
		var layer := Node3D.new()
		layer.name = "Detailed city" if detail else "Original city"
		layer.visible = detail == initial
		if not _build_city_layer(world, streets, layer, detail == initial):
			layer.free()
			if detail == initial:
				return false
			break
		_city_layers[detail] = layer
		_city_stats[detail] = stats
		add_child(layer)
	detailed_city = initial
	stats = _city_stats[initial]
	return true


func _build_city_layer(world: Dictionary, streets: Dictionary, layer: Node3D, build_shared: bool) -> bool:
	_build_streets(streets.get("routes", []), layer, world.get("obstacles", []))
	var replaced := {}
	if detailed_city:
		var cathedral := Cathedral.new()
		if not cathedral.build(world):
			cathedral.free()
			return false
		stats["cathedral"] = cathedral.stats
		layer.add_child(cathedral)
		replaced = _build_surveyed_facades(world, layer)
		if stats.world_id == "vaderland-33-meridian" and stats.world_sha256 == MeridianLinks.PINS["vaderland-33-meridian"]:
			var field := preload("res://world/meridian_light_field.gd").new()
			_light_field = field.bake(_street_lamps, streets.get("quarter", {}).get("lots", []), world.obstacles, _ward_lights)
			stats["spill"] = field.counts
			preload("res://world/vtx_city_air.gd").add_haze(layer, _heights, _half)
			stats["hill_entrances"] = preload("res://world/meridian_surrounds.gd").new().build(layer,world.obstacles,_height_at)
			stats["high_lanterns"] = Spar.new().build(layer,_street_lamps)
			stats["belt_lanterns"] = Spar.new().build_belt(layer, _street_lamps)
			stats["light_galleries"] = preload("res://world/meridian_arcades.gd").new().build(layer, _street_lamps)
			stats["frontage_displays"] = Displays.new().build(layer, world.obstacles, streets.get("quarter", {}).get("lots", []), replaced)
			stats["flyover_bays"] = Cathedral.flyover(layer, streets.get("cathedral_speedway", {}), _visual_environment.get_night_amount())
	if stats.world_id == "vaderland-33-meridian" and stats.world_sha256 == MeridianLinks.PINS["vaderland-33-meridian"]:
		stats["entry_sections"] = preload("res://world/meridian_entrance.gd").build(layer, world.obstacles, detailed_city)
		stats["crossing_sections"] = preload("res://world/meridian_crossing.gd").build(layer, streets, world.obstacles)
	_build_structures(world.get("obstacles", []), layer, build_shared, replaced)
	_build_city_lighting(layer)
	return true


func _build_surveyed_facades(world: Dictionary, layer: Node3D) -> Dictionary:
	var excluded := _authored_owned.duplicate()
	if _iris_office != null:
		for item: Dictionary in world.get("obstacles", []):
			var id: String = item["id"]
			if _iris_office.clips_structure(id):
				excluded[id] = true
	var relay := {}
	if stats.world_sha256 == MeridianLinks.PINS["vaderland-33-meridian"]:
		relay = preload("res://world/meridian_relay.gd").build(layer, world.obstacles)
		excluded.merge(relay)
		stats["relay_sections"] = relay.size()
	var works: RefCounted
	if world.id == "vaderland-33-meridian" and stats.world_sha256 == MeridianLinks.PINS["vaderland-33-meridian"]:
		works = preload("res://world/meridian_works.gd").new(_height_at)
	var facades := FacadeGeometry.build(world, BUILDING_TILE_METRES, _height_at, excluded, works)
	if works != null:
		stats["ward_kits"] = works.build(layer)
		_ward_lights = works.fixtures
	facades["ids"].merge(relay)
	var meshes: Array[ArrayMesh] = facades["meshes"]
	if meshes.is_empty():
		return facades["ids"]
	var finish := ShaderMaterial.new()
	finish.shader = FACADE_SHADER
	finish.set_shader_parameter("night_amount", _visual_environment.get_night_amount())
	finish.set_shader_parameter("blue_hour", _visual_environment.is_blue_hour())
	finish.set_shader_parameter("sun_direction", _visual_environment.get_sun_direction())
	_facade_material = finish
	for sampler: String in FACADE_TEXTURES:
		finish.set_shader_parameter(sampler, FACADE_TEXTURES[sampler])
	for mesh: ArrayMesh in meshes:
		mesh.surface_set_material(0, finish)
		_attach_facade_mesh(mesh, layer, true)
	var signs: ArrayMesh = facades["signs"]
	if signs != null:
		_attach_facade_mesh(signs, layer)
	if stats.world_id == "vaderland-33-meridian" and stats.world_sha256 == MeridianLinks.PINS["vaderland-33-meridian"]:
		_shop_strip = _frontage_strip(facades["entrances"])
	var entrances := Entrances.build(world.get("vaderland", {}).get("quarter", {}), facades["entrances"])
	var entry_mesh: ArrayMesh = entrances["mesh"]
	if entry_mesh != null:
		_attach_facade_mesh(entry_mesh, layer)
		stats["surveyed_entrances"] = entrances["count"]
		var sheet := CourseRibbon.new(_half, _step, _grid - 1, _height_at, 0.039)
		stats["forecourts"] = Forecourts.build(layer, facades["entrances"],
			world.get("vaderland", {}).get("quarter", {}).get("trees", []), sheet, _street_lamps)
	stats["architecture_batches"] += meshes.size()
	stats["surveyed_facades"] = facades["stats"]
	return facades["ids"]


# One column per metre northing, two rows per side. Blank columns are actual gaps.
# Use the built entrances, which include the grade and parcel seed used by the glass.
func _frontage_strip(entries: Dictionary) -> Texture2D:
	var atlas := Image.create(2048,4,false,Image.FORMAT_RGBAF)
	var count := 0
	for e: Dictionary in entries.values():
		if e.district != 0 or absf(e.front.x)<.8:
			continue
		var row := 0 if e.front.x>0. else 2
		var span: Vector2 = e.span
		var centre: Vector3 = e.origin
		var n0: float = -centre.z-e.axis.z*span.x
		var n1: float = -centre.z-e.axis.z*span.y
		for j in range(maxi(0,floori(minf(n0,n1))-1200),mini(2048,ceili(maxf(n0,n1))-1200)):
			atlas.set_pixel(j,row,Color(centre.x,centre.y,centre.z,e.seed))
			atlas.set_pixel(j,row+1,Color(e.front.x,e.front.z,span.x,span.y))
		count += 1
	stats["avenue_glass"] = count
	return ImageTexture.create_from_image(atlas)


func _attach_facade_mesh(mesh: ArrayMesh, layer: Node3D, solid := false) -> void:
	var instance := MeshInstance3D.new()
	instance.name = mesh.resource_name
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if solid else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	layer.add_child(instance)


func set_simulation_time(sim_seconds: float, iris: Variant = null) -> void:
	if _iris_exterior != null and iris is Dictionary and not iris.is_empty():
		_iris_exterior.set_door_state(iris)
	if not is_finite(sim_seconds):
		return
	# Sample rotor and bearings at presentation cadence. The faster rollers
	# would visibly repeat frames above the background's 60 Hz update rate.
	if _iris_exterior != null:
		var angle := IrisOffice.office_angle(sim_seconds)
		_iris_exterior.set_office_angle(angle)
		if _iris_drive != null:
			_iris_drive.set_axle(angle)
	if _iris_office != null:
		_iris_office.set_simulation_time(sim_seconds)
	var scenery_tick := floori(sim_seconds * 60.0)
	if scenery_tick != _scenery_tick:
		if _visual_environment:
			_visual_environment.set_simulation_time(sim_seconds)
		if _signals != null:
			_signals.set_simulation_time(sim_seconds)
		_city_seconds = sim_seconds
		for material in _city_clocks:
			material.set_shader_parameter("city_seconds",_city_seconds)
		for surface in _cloud_surfaces:
			surface.set_shader_parameter("cloud_drift_m", Vector2(11.0, -4.4) * sim_seconds)
		if _water_material != null:
			_water_material.set_shader_parameter("scenery_time", sim_seconds)
			_breakers.set_shader_parameter("scenery_time", sim_seconds)
		if _facade_material != null:
			_facade_material.set_shader_parameter("scenery_clock", sim_seconds)
		if _roof_lighting != null:
			_roof_lighting.set_simulation_time(sim_seconds)
		if _market_life != null:
			_market_life.set_simulation_time(sim_seconds)
		if _twin_falls != null:
			_twin_falls.set_simulation_time(sim_seconds)
		if _records != null:
			_records.set_simulation_time(sim_seconds)
		if _instruments != null:
			_instruments.set_simulation_time(sim_seconds)
		if _civic_plaza != null:
			_civic_plaza.set_simulation_time(sim_seconds)
		if _cover != null:
			_cover.set_simulation_time(sim_seconds)
		if _airfield_services != null:
			_airfield_services.set_simulation_time(sim_seconds)
		_scenery_tick = scenery_tick


func clear_ground_forces() -> void:
	if _light_motion:
		_light_motion.hide()
	if _cover != null:
		_disturbance.clear()
		_cover.apply_forces({}, null)


func apply_ground_forces(view: Dictionary, actor: Node3D, delta: float) -> void:
	if _light_motion:
		_light_motion.update(view, actor, view_camera, delta)
	if _cover != null:
		_cover.apply_forces(view, actor)
		_disturbance.update(view, actor, delta, _cover.loose_soil, terrain_height_at)


func set_conditions(conditions: StringName) -> void:
	if _visual_environment:
		_visual_environment.set_conditions(conditions)
		_refresh_atmosphere()


func set_lighting_mode(mode: StringName) -> void:
	if _visual_environment == null:
		return
	_visual_environment.set_lighting_mode(mode)
	var night := _visual_environment.get_night_amount()
	for child in get_children():
		if child is TerminalConcourse:
			child.set_night_amount(night)
	if is_instance_valid(_street_irradiance):
		_street_irradiance.set_night(night)
	_refresh_atmosphere()


func _refresh_atmosphere() -> void:
	var night := _visual_environment.get_night_amount()
	var sunlight := _visual_environment.get_sun_direction()
	var materials := {}
	for geometry: GeometryInstance3D in find_children("*", "GeometryInstance3D", true, false):
		if geometry.material_override is ShaderMaterial:
			materials[geometry.material_override] = true
		if geometry is MeshInstance3D and geometry.mesh != null:
			for index in geometry.mesh.get_surface_count():
				var shader := geometry.get_active_material(index) as ShaderMaterial
				if shader != null:
					materials[shader] = true
		elif geometry is MultiMeshInstance3D and geometry.multimesh != null and geometry.multimesh.mesh != null:
			var mesh: Mesh = geometry.multimesh.mesh
			for index in mesh.get_surface_count():
				var shader := mesh.surface_get_material(index) as ShaderMaterial
				if shader != null:
					materials[shader] = true
	_cloud_surfaces.clear()
	_city_clocks.clear()
	# Shader defaults are not reliably returned until a value has been set.
	# Resolve optional channels from the declaration once per shader, even
	# when a newly instanced material has no explicit weather overrides.
	var declarations := {}
	for material: ShaderMaterial in materials:
		if material.shader == null:
			continue
		if not declarations.has(material.shader):
			var names := {}
			for uniform_info: Dictionary in material.shader.get_shader_uniform_list():
				names[String(uniform_info.name)] = true
			declarations[material.shader] = names
		var uniforms: Dictionary = declarations[material.shader]
		if uniforms.has("shop_strip"):
			material.set_shader_parameter("shop_strip",_shop_strip)
		if uniforms.has("city_seconds"):
			_city_clocks.append(material)
			material.set_shader_parameter("city_seconds",_city_seconds)
		if uniforms.has("meridian_detail"):
			material.set_shader_parameter("meridian_detail", detailed_city and _light_field != null)
		if uniforms.has("meridian_spill"):
			material.set_shader_parameter("meridian_spill", _light_field)
			material.set_shader_parameter("meridian_spill_active", detailed_city and _light_field != null)
		if uniforms.has("cloud_fraction"):
			_visual_environment.bind_clouds(material)
			_cloud_surfaces.append(material)
		if uniforms.has("air_density"):
			material.set_shader_parameter("air_density", _visual_environment.air_density())
		if uniforms.has("night_amount"):
			material.set_shader_parameter("night_amount", night)
		if uniforms.has("blue_hour"):
			material.set_shader_parameter("blue_hour", _visual_environment.is_blue_hour())
		if uniforms.has("sun_direction"):
			material.set_shader_parameter("sun_direction", sunlight)
	if _market_life != null:
		_market_life.set_night(night, detailed_city and _light_field != null)


func get_lighting_state() -> Dictionary:
	var state := _visual_environment.get_graphics_quality_state() if is_instance_valid(_visual_environment) else {}
	state["cloud_surfaces"] = _cloud_surfaces.size()
	var receivers := {}
	for material: ShaderMaterial in _cloud_surfaces:
		receivers[material.shader.resource_path.get_file()] = {
			"fraction": material.get_shader_parameter("cloud_fraction"),
			"relief": material.get_shader_parameter("wind_uv_scale"),
			"night": material.get_shader_parameter("night_amount")}
	state["weather_surfaces"] = receivers
	return state


func _add_environment(lighting_mode: StringName) -> void:
	_visual_environment = VaderlandEnvironment.new()
	_visual_environment.set_lighting_mode(lighting_mode)
	add_child(_visual_environment)
	if MeridianLinks.supports(stats["world_id"], stats["world_sha256"]):
		_visual_environment.add_city_air(_heights, _half)


func _build_cathedral_speedway(data: Dictionary) -> bool:
	if data.is_empty():
		return true
	var speedway := CathedralSpeedway.new()
	var sun := _visual_environment.get_sun_direction()
	var night := _visual_environment.get_night_amount()
	var terrain_material := SurveyedSurfaces.terrain(Rect2(), 2.0 * _half, sun, night)
	if not speedway.build(data, night, terrain_material):
		speedway.free()
		return false
	stats["cathedral_speedway"] = speedway.stats
	add_child(speedway)
	_speedway = speedway
	return true


func _build_instruments(world: Dictionary) -> void:
	var exhibit := InstrumentRoom.new()
	if not exhibit.build(world, _visual_environment.get_night_amount()):
		exhibit.free()
		return
	exhibit.name = "Parallax Instrument Room"
	_instruments = exhibit
	_authored_owned.merge(exhibit.owned_ids)
	stats["instrument_room"] = exhibit.stats
	add_child(exhibit)


func _build_terminal(world: Dictionary) -> void:
	var terminal := VaderlandTerminal.new()
	if not terminal.build(world, _visual_environment.get_night_amount()):
		terminal.free()
		return
	_authored_owned.merge(terminal.owned_ids)
	stats["surveyed_terminal"] = terminal.stats
	add_child(terminal)


func _build_terminal_concourse(world: Dictionary) -> void:
	var concourse := TerminalConcourse.new()
	if not concourse.build(world, _visual_environment.get_night_amount()):
		concourse.free()
		return
	_authored_owned.merge(concourse.owned_ids)
	add_child(concourse)
	stats["terminal_concourse"] = concourse.stats


func set_arthur_tumbling(active: bool) -> void:
	if is_instance_valid(_iris_office):
		_iris_office.set_tumbling(active)


func arthur_view() -> Dictionary:
	return _iris_office.arthur_view() if is_instance_valid(_iris_office) else {}


func _build_iris(world: Dictionary) -> void:
	stats["tower_raymond"] = TowerRaymond.mount(self, world)
	var exterior := IrisExterior.new()
	if exterior.build(world, _visual_environment.get_night_amount()):
		_iris_exterior = exterior
		add_child(exterior)
		_authored_owned.merge(exterior.owned_ids)
		stats["iris_exterior"] = exterior.stats
		var drive := IrisDrive.new()
		if drive.build(world.vaderland.operations.annex, exterior.metal_finish):
			_iris_drive = drive
			add_child(drive)
			stats["iris_drive_rollers"] = drive._drums.instance_count
		else:
			drive.free()
	else:
		exterior.free()
	var office := IrisOffice.new()
	office.view_camera = view_camera
	add_child(office)
	if office.build(world):
		_iris_office = office
		var gallery := Records.new()
		if gallery.build(world, office, _visual_environment.get_night_amount()):
			_records = gallery
			add_child(gallery)
			_authored_owned.merge(gallery.owned_ids)
			stats["records_gallery"] = gallery.stats
		else:
			gallery.free()
	else:
		office.free()


func _build_mountain(world: Dictionary) -> void:
	var summit: Dictionary = world.get("vaderland", {}).get("meridian_summit", {})
	if not summit.is_empty():
		var ribbon := CourseRibbon.new(_half, _step, _grid - 1, _height_at, CITY_PAINT_OFFSET + 0.004)
		stats["summit_sections"] = preload("res://world/meridian_summit.gd").build(self, summit, world.obstacles, ribbon)
	var course: Dictionary = world.get("vaderland", {}).get("meridian_alpine", {})
	if not course.is_empty():
		var rock := SurveyedSurfaces.terrain(Rect2(), 2.0*_half, _visual_environment.get_sun_direction(), _visual_environment.get_night_amount())
		stats["mountain_sections"] = preload("res://world/meridian_alpine.gd").build(self, course, world.obstacles, rock)


func _build_civic_plaza(world: Dictionary) -> void:
	var civic := CivicPlaza.new()
	if not civic.build(world, _visual_environment.get_night_amount()):
		civic.free()
		return
	_civic_plaza = civic
	add_child(civic)
	_authored_owned.merge(civic.owned_ids)
	stats["civic_plaza"] = civic.stats
	var apron := CourseRibbon.new(_half, _step, _grid - 1, _height_at, 0.042)
	var a := civic.square.position
	var c := civic.square.end
	var b := Vector2(c.x, a.y)
	var d := Vector2(a.x, c.y)
	apron.drape_triangle([[a.x, a.y], [b.x, b.y], [c.x, c.y]])
	apron.drape_triangle([[a.x, a.y], [c.x, c.y], [d.x, d.y]])
	_attach(apron, "V Crest Plaza surveyed slate and brass", civic.paving, civic)


func _build_lantern_course(world: Dictionary) -> void:
	var markers := LanternMarkers.new()
	if not markers.build(world, _height_at, _visual_environment.get_night_amount()):
		markers.free()
		return
	_authored_owned.merge(markers.owned_ids)
	stats["surveyed_lantern_course"] = markers.stats
	add_child(markers)


func _build_surveyed_planting(world: Dictionary) -> void:
	var planting := VaderlandPlanting.new()
	if not planting.build(world, _visual_environment.get_night_amount()):
		planting.free()
		return
	_authored_owned.merge(planting.owned_ids)
	stats["surveyed_planting"] = planting.stats
	add_child(planting)


func _build_market_life(world: Dictionary) -> void:
	var market := MarketLife.new()
	market.view_camera = view_camera
	if not market.build(world, _height_at):
		market.free()
		return
	_authored_owned.merge(market.owned_ids)
	stats["surveyed_market_life"] = market.stats
	add_child(market)
	_market_life = market


func _build_alpine_scenery(world: Dictionary) -> void:
	var survey: Dictionary = world.get("vaderland", {})
	var base: Dictionary = survey.get("base_environment", {})
	var cirque: Dictionary = survey.get("cirque_stage", {})
	var surveyed_base: bool = base.get("id") == "vaderland-33" and base.get("sha256") == VADERLAND_33_1_SHA
	var surveyed_cirque: bool = cirque.get("source_world") == "vaderland-33" \
		and cirque.get("source_world_sha256") == VADERLAND_33_1_SHA
	var surveyed_speedway: bool = world.get("id") == "vaderland-33-speedway" \
		and survey.get("cathedral_speedway", {}).get("base_world") == "vaderland-33@33.1"
	if world.get("id") != "vaderland-33" and not surveyed_base and not surveyed_cirque and not surveyed_speedway:
		return
	var resort := ALPINE_RESORT.instantiate() as Node3D
	resort.name = "Surveyed East Ridge Ski Resort"
	stats["alpine_resort_batches"] = EastRidgeStationMaterials.prepare(resort)
	add_child(resort)
	var sites := preload("res://world/vaderland_outlying_sites.gd").new()
	sites.build(world, resort, _visual_environment.get_night_amount(), _miter_vectors, _height_at)
	_authored_owned.merge(sites.owned_ids)
	stats["outlying_sites"] = sites.stats
	add_child(sites)
	_twin_falls = VaderlandTwinFalls.new()
	_twin_falls.name = "Surveyed Twin Falls"
	add_child(_twin_falls)
	var draper := func(offset: float) -> CourseRibbon:
		return CourseRibbon.new(_half, _step, _grid - 1, _height_at, offset)
	stats.merge(_twin_falls.build(world, _height_at, draper, _visual_environment.get_night_amount()))
	stats["meridian_timing_lines"] = preload("res://world/meridian_stages.gd").paint(self, world.get("vaderland", {}), draper)
	stats["twin_falls_wet_rock_tiles"] = _wet_fall_rocks(_twin_falls.terrain_wet_segments)


func _wet_fall_rocks(segments: PackedVector4Array) -> int:
	if segments.is_empty():
		return 0
	const MAX_SEGMENTS := 24
	const BANK_REACH_M := 36.0
	var treated := 0
	for tile: MeshInstance3D in _terrain.get_children():
		var aabb: AABB = tile.transform * tile.get_aabb()
		var bounds := Rect2(Vector2(aabb.position.x, -aabb.end.z), Vector2(aabb.size.x, aabb.size.z))
		var local_segments := PackedVector4Array()
		var influence := Rect2()
		for segment: Vector4 in segments:
			var first := Vector2(segment.x, segment.y)
			var second := Vector2(segment.z, segment.w)
			var segment_bounds := Rect2(first, Vector2.ZERO).expand(second).grow(BANK_REACH_M)
			if bounds.intersects(segment_bounds):
				influence = segment_bounds if local_segments.is_empty() else influence.merge(segment_bounds)
				local_segments.append(segment)
		if local_segments.is_empty():
			continue
		var count := mini(local_segments.size(), MAX_SEGMENTS)
		local_segments.resize(MAX_SEGMENTS)
		var finish := tile.mesh.surface_get_material(0).duplicate() as ShaderMaterial
		finish.set_shader_parameter("fall_rock_segments", local_segments)
		finish.set_shader_parameter("fall_rock_count", count)
		finish.set_shader_parameter("fall_bank_reach", BANK_REACH_M)
		finish.set_shader_parameter("fall_rock_bounds", Vector4(influence.position.x, influence.position.y,
			influence.end.x, influence.end.y))
		tile.material_override = finish
		treated += 1
	return treated


func _build_falls_bridge(world: Dictionary) -> void:
	var bridge := FallsBridge.new()
	if not bridge.build(world, _visual_environment.get_night_amount()):
		bridge.free()
		return
	add_child(bridge)
	_authored_owned.merge(bridge.owned_ids)
	_authored_routes[bridge.owned_route_name] = true
	stats["falls_bridge"] = bridge.stats


func _build_vertical_loops(world: Dictionary) -> bool:
	var loops := VerticalLoops.new()
	if not loops.build(world, _visual_environment.get_night_amount()):
		loops.free()
		return false
	_authored_owned.merge(loops.owned_ids)
	stats["vertical_loops"] = loops.stats
	add_child(loops)
	return true


func _build_proving_loop(streets: Dictionary, obstacles: Array) -> bool:
	# The runtime publishes the measured profile in Vaderland and the exact hulls in obstacles.
	var profile: Dictionary = streets["proving_loop"]
	var solids: Array = obstacles.filter(func(solid: Dictionary) -> bool:
		return str(solid.get("id", "")).begins_with(ProvingLoop.COLLISION_ID_PREFIX))
	var loop := ProvingLoop.new()
	var draper := func(offset: float) -> CourseRibbon:
		return CourseRibbon.new(_half, _step, _grid - 1, _height_at, offset)
	if not loop.build(profile, solids, draper, _visual_environment.get_night_amount()):
		loop.free()
		return false
	_authored_owned.merge(loop.owned_ids)
	for route: Dictionary in streets.get("routes", []):
		var name := str(route.get("name", ""))
		var section := str(route.get("section", ""))
		if PROVING_LOOP_ROUTES.has(section) and name == PROVING_LOOP_ROUTES[section]:
			_authored_routes[name] = true
	loop.stats["owned_route_names"] = _authored_routes.keys()
	stats["proving_loop"] = loop.stats
	add_child(loop)
	return true


func _build_cirque_stage(world: Dictionary) -> void:
	var stage: Dictionary = world.get("vaderland", {}).get("cirque_stage", {})
	if stage.is_empty():
		return
	var ledge_id: String = stage.ledge.id
	var access: Dictionary = stage.local_access
	var ledge_marks := Triangles.new()
	var rock := ShaderMaterial.new()
	rock.shader = CIRQUE_ROCK_SHADER
	rock.set_shader_parameter("gneiss", SurveyedSurfaces.TERRAIN_MAPS["gneiss"])
	var rendered := {}
	for obstacle: Dictionary in world.get("obstacles", []):
		var id: String = obstacle.get("id", "")
		var launch_rock := id in ["harpie-north-ledge", "harpie-east-ledge", "harpie-rim-ledge"]
		if id != ledge_id and id != access.rock_step_id and not launch_rock:
			continue
		# Use the same centre and half extents as the solver's rock contacts.
		var centre := to_scene(obstacle.center)
		var half := Vector3(float(obstacle.half[0]), float(obstacle.half[2]), float(obstacle.half[1]))
		var mesh := Triangles.new()
		_box(mesh, centre, half, Color.from_string(obstacle.color, Color.SLATE_GRAY))
		_attach(mesh, id, rock)
		get_node(id).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_authored_owned[id] = true
		rendered[id] = {"center": obstacle.center, "half": obstacle.half}
		if launch_rock:
			for offset in [-0.85, 0.0, 0.85]:
				_cirque_mark(ledge_marks, Rect2(centre.x + offset - 0.25, -centre.z - half.z + 0.14, 0.50, 0.09), centre.y + half.y + 0.009)
		if id == ledge_id:
			var top := centre.y + half.y + 0.025
			var cx := centre.x
			var cy := -centre.z
			# Mark the departure edge without adding a raised obstacle.
			for offset in [-4.0, -2.0, 0.0, 2.0, 4.0]:
				_cirque_mark(ledge_marks, Rect2(cx + offset - 0.5, cy - half.z + 0.8, 1.0, 0.24), top)
			_cirque_mark(ledge_marks, Rect2(cx - 1.4, cy + half.z - 0.7, 0.17, 0.6), top)
			_cirque_mark(ledge_marks, Rect2(cx + 1.23, cy + half.z - 0.7, 0.17, 0.6), top)
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.roughness = 0.97
	paint.emission_enabled = true
	paint.emission = Color(0.48, 0.21, 0.06)
	paint.emission_energy_multiplier = 0.12
	_attach(ledge_marks, "Cirque ledge marks", paint)
	var trail := CourseRibbon.new(_half, _step, _grid - 1, _height_at, 0.045)
	var east := float(stage.dry_finish[0])
	var north := float(stage.dry_finish[1])
	for x in [-3.8, 3.57]:
		for y in [-3.8, 2.1]:
			_cirque_mark(trail, Rect2(east + x, north + y, 0.23, 1.7), 0.0)
	for x in [-3.8, 2.1]:
		for y in [-3.8, 3.57]:
			_cirque_mark(trail, Rect2(east + x, north + y, 1.7, 0.23), 0.0)
	var bench: Dictionary = access.dry_bench
	var half_width := float(bench.width_m) * 0.5
	var end := float(bench.centreline[1][1])
	for station in range(int(north) + 6, int(end) - 2, 6):
		for x in [-half_width, half_width - 0.22]:
			_cirque_mark(trail, Rect2(east + x, float(station), 0.22, 1.8), 0.0)
	_cirque_mark(trail, Rect2(east - half_width, end - 0.25, half_width * 2.0, 0.25), 0.0)
	_attach(trail, "Cirque dry finish and bench marks", paint)
	var planting := VaderlandPlanting.new()
	var tree_count := planting.build_cirque_bench(world.get("obstacles", []), bench.centreline)
	_authored_owned.merge(planting.owned_ids)
	add_child(planting)
	stats["cirque_stage"] = {"collision_boxes": rendered, "dry_finish": stage.dry_finish,
		"dry_finish_ground_m": stage.dry_finish_ground_m, "dry_bench": bench, "dry_bench_trees": tree_count}


func _cirque_mark(batch: Triangles, bounds: Rect2, height: float) -> void:
	batch.quad(Vector3(bounds.position.x, height, -bounds.position.y),
		Vector3(bounds.end.x, height, -bounds.position.y), Vector3(bounds.end.x, height, -bounds.end.y),
		Vector3(bounds.position.x, height, -bounds.end.y), Color(0.69, 0.37, 0.13))


func _terrain_steps(runway: Dictionary, course_cutout: Rect2, use_courts := false) -> Array[Callable]:
	var steps: Array[Callable] = []
	_terrain_cutout = course_cutout
	_terrain = Node3D.new()
	_terrain.name = "Surveyed terrain"
	add_child(_terrain)
	var clip := Rect2()
	if not runway.is_empty():
		var half_width := float(runway["width"]) * 0.5 + float(runway["shoulder_width"])
		clip = Rect2(float(runway["x0"]), float(runway["yc"]) - half_width,
			float(runway["x1"]) - float(runway["x0"]), half_width * 2.0)
	var sun := _visual_environment.get_sun_direction()
	var night := _visual_environment.get_night_amount()
	var material := SurveyedSurfaces.terrain(Rect2(), 2.0 * _half, sun, night)
	var runway_material := SurveyedSurfaces.terrain(clip, 2.0 * _half, sun, night)
	_coast_ground.assign([material, runway_material])
	if use_courts:
		var field := FileAccess.get_file_as_bytes("res://world/meridian-courts.bin")
		if field.size() != 825 * 450 * 4:
			push_error("Missing Meridian court coverage")
		else:
			var coverage := ImageTexture.create_from_image(Image.create_from_data(825, 450, false, Image.FORMAT_RGBA8, field))
			for surface in [material, runway_material]:
				surface.set_shader_parameter("court_field", coverage)
				surface.set_shader_parameter("forecourt_light", SurveyedAirfield.FORECOURT_LIGHT)
				surface.set_shader_parameter("marina_survey", true)
				surface.set_shader_parameter("city_light_density", FACADE_TEXTURES.city_light_density)
				surface.set_shader_parameter("use_courts", true)
	var course_material: ShaderMaterial
	if course_cutout.has_area():
		course_material = SurveyedSurfaces.terrain(Rect2(), 2.0 * _half, sun, night)
		course_material.set_shader_parameter("course_cutout",
			Vector4(course_cutout.position.x, course_cutout.position.y, course_cutout.end.x, course_cutout.end.y))
	for row in range(0, _grid - 1, TILE_CELLS):
		for column in range(0, _grid - 1, TILE_CELLS):
			var bounds := Rect2(float(column) * _step - _half, float(row) * _step - _half,
				float(TILE_CELLS) * _step, float(TILE_CELLS) * _step)
			var chosen: Material = runway_material if bounds.intersects(clip) else material
			if course_material != null and bounds.intersects(course_cutout):
				chosen = course_material
			steps.append(_add_terrain_tile.bind(column, row, chosen))
	# Only the non-playable backdrop extends beyond the measured rim.
	if stats.get("world_id") == "vaderland-33-meridian":
		steps.append(_mountain_backdrop.bind(material))
	return steps


func _mountain_backdrop(material: Material) -> void:
	# Continue the authored relief into the haze. Stitch the first row to
	# every survey vertex. The chart, surface queries and contacts end at
	# the original boundary. Low foreshore falls below the sea horizon.
	var last := _grid - 1
	var offsets := [0, 1, 3, 7, 13, 21, 35, 55, 80, 116, 163, 224, 300]
	for side in 4:
		var vertices := PackedVector3Array()
		var normals := PackedVector3Array()
		var colors := PackedColorArray()
		var indices := PackedInt32Array()
		var width := last + 1
		var origin: Vector2i = [Vector2i(0,last),Vector2i(last,last),Vector2i(last,0),Vector2i.ZERO][side]
		var along: Vector2i = [Vector2i.RIGHT,Vector2i.UP,Vector2i.LEFT,Vector2i.DOWN][side]
		var outward := Vector2i(-along.y, along.x)
		for row in offsets.size():
			var cells: int = offsets[row]
			var weight := smoothstep(0.0, 180.0, float(cells))
			for i in width:
				var edge := origin + along * i
				var outer := (Vector2(edge) - Vector2.ONE * (0.5 * last)) * (_step + 2.0 * _step * cells / last)
				var inner := edge - outward * cells
				var h0 := float(_heights[edge.y][edge.x])
				var h1 := float(_heights[inner.y][inner.x])
				if i == 0 or i == last:
					h1 = h0
				# Only mountains inherit inland relief. Reflecting a high inland
				# sample across a low shoreline produces long parallel spits.
				var relief := smoothstep(128.0, 320.0, h0)
				var mountain := lerpf(h0, h1, smoothstep(0.0, 12.0, float(cells)) * 0.60)
				var shelf_cells := lerpf(10.0, 25.0, smoothstep(0.0, 125.0, h0))
				var headland := h0 * (1.0 - smoothstep(0.0, shelf_cells, float(cells)))
				var h := lerpf(headland, mountain * (1.0 - weight), relief)
				vertices.append(Vector3(outer.x, h, -outer.y))
				colors.append(_ground_color(outer.x, outer.y, h, 0.9))
				if row == 0 or i == 0:
					continue
				var a := row * width + i - width - 1
				indices.append_array(PackedInt32Array([a,a+width+1,a+1,a,a+width,a+width+1]))
		for row in offsets.size():
			for i in width:
				var k := row * width + i
				var tangent := vertices[k+int(i<last)] - vertices[k-int(i>0)]
				var across := vertices[k+width*int(row<offsets.size()-1)] - vertices[k-width*int(row>0)]
				normals.append(tangent.cross(across).normalized())
		if not indices.is_empty():
			var rim := MeshInstance3D.new()
			rim.name = "Distant relief %d" % side
			rim.mesh = Triangles.make_surface(vertices, normals, colors, material, indices)
			rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(rim)


func _add_terrain_tile(column: int, row: int, material: Material) -> void:
	_terrain.add_child(_terrain_tile(column, row, material))
	stats["terrain_tiles"] += 1


func _terrain_tile(first_column: int, first_row: int, material: Material) -> MeshInstance3D:
	var width := mini(TILE_CELLS, _grid - 1 - first_column) + 1
	var depth := mini(TILE_CELLS, _grid - 1 - first_row) + 1
	var origin_x := float(first_column) * _step - _half
	var origin_y := float(first_row) * _step - _half
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	vertices.resize(width * depth)
	normals.resize(vertices.size())
	colors.resize(vertices.size())
	indices.resize((width - 1) * (depth - 1) * 6)
	var course_tile := _terrain_cutout.has_area() and Rect2(origin_x, origin_y, width * _step,
		depth * _step).intersects(_terrain_cutout.grow(_step * 1.01))
	var face := 0
	for local_y in range(depth):
		var row := first_row + local_y
		var y0 := maxi(0, row - 1)
		var y1 := mini(_grid - 1, row + 1)
		var values: Array = _heights[row]
		var before: Array = _heights[y0]
		var after: Array = _heights[y1]
		for local_x in range(width):
			var column := first_column + local_x
			var x0 := maxi(0, column - 1)
			var x1 := mini(_grid - 1, column + 1)
			var idx := local_y * width + local_x
			var height := float(values[column])
			var left := float(values[x0])
			var right := float(values[x1])
			var lower := float(before[column])
			var upper := float(after[column])
			var span_x := float(x1 - x0)
			var span_y := float(y1 - y0)
			if course_tile:
				var east := origin_x + float(local_x) * _step
				var north := origin_y + float(local_y) * _step
				if not _inside_cutout(east, north):
					# The covered physics grid is lowered. Its interior must not
					# influence the lighting normals on the retained survey.
					if _inside_cutout(east + _step, north):
						right = height
						span_x -= 1.0
					if _inside_cutout(east - _step, north):
						left = height
						span_x -= 1.0
					if _inside_cutout(east, north + _step):
						upper = height
						span_y -= 1.0
					if _inside_cutout(east, north - _step):
						lower = height
						span_y -= 1.0
			var dx := (right - left) / (span_x * _step)
			var dy := (upper - lower) / (span_y * _step)
			var normal := Vector3(-dx, 1.0, dy).normalized()
			vertices[idx] = Vector3(float(local_x) * _step, height, -float(local_y) * _step)
			normals[idx] = normal
			colors[idx] = _ground_color(origin_x + vertices[idx].x, origin_y - vertices[idx].z, height, normal.y)
			if local_x == width - 1 or local_y == depth - 1:
				continue
			indices[face] = idx
			indices[face + 1] = idx + width + 1
			indices[face + 2] = idx + 1
			indices[face + 3] = idx
			indices[face + 4] = idx + width
			indices[face + 5] = idx + width + 1
			face += 6
	var tile := MeshInstance3D.new()
	tile.mesh = Triangles.make_surface(vertices, normals, colors, material, indices)
	tile.position = Vector3(origin_x, 0.0, -origin_y)
	tile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return tile


func _inside_cutout(east: float, north: float) -> bool:
	return east > _terrain_cutout.position.x and east < _terrain_cutout.end.x \
		and north > _terrain_cutout.position.y and north < _terrain_cutout.end.y


func _ground_color(x: float, y: float, elevation: float, up: float) -> Color:
	var turf := Color(0.18, 0.26, 0.17)
	var shade := 0.88 + 0.12 * sin(x * 0.006 + cos(y * 0.004)) * cos(y * 0.008)
	var bluff := Color(0.31, 0.32, 0.32)
	if elevation < 1.1:
		return Color(0.17, 0.20, 0.19)
	if absf(x) < 3300.0 and y > 700.0 and y < 4750.0 and elevation < 130.0:
		turf = turf.lerp(Color(0.23, 0.25, 0.21), 0.55)
	var terrain := turf.lerp(bluff, clampf((1.0 - up) * 2.6 + elevation / 1850.0, 0.0, 0.9))
	terrain = terrain.lerp(Color(0.64, 0.67, 0.70), clampf((elevation - 1330.0) / 510.0, 0.0, 0.96))
	return Color(terrain.r * shade, terrain.g * shade, terrain.b * shade)


func terrain_height_at(position: Vector3) -> float:
	return _height_at(Vector2(position.x, -position.z))


func _height_at(p: Vector2) -> float:
	if _speedway != null:
		var local_height := _speedway.terrain_at(p)
		if is_finite(local_height):
			return local_height
	var u := clampf((p.x + _half) / _step, 0.0, float(_grid) - 1.000001)
	var v := clampf((p.y + _half) / _step, 0.0, float(_grid) - 1.000001)
	var col := int(u)
	var row := int(v)
	var a := u - float(col)
	var b := v - float(row)
	var first: Array = _heights[row]
	var second: Array = _heights[row + 1]
	if a > b:
		return (1.0 - a) * float(first[col]) + (a - b) * float(first[col + 1]) + b * float(second[col + 1])
	return (1.0 - b) * float(first[col]) + (b - a) * float(second[col]) + a * float(second[col + 1])


func update_water_surface(harbour: Dictionary) -> void:
	if _water_tide == null:
		return
	var mesh := _water_tide.update(harbour)
	if _water_surface.mesh != mesh:
		_water_surface.mesh = mesh
		_water_wash.mesh = mesh


func _add_underwater_view(night: float) -> void:
	_underwater_material = ShaderMaterial.new()
	_underwater_material.shader = UNDERWATER_SHADER
	_underwater_material.render_priority = 5
	_underwater_material.set_shader_parameter("night_amount", night)
	var screen := QuadMesh.new()
	screen.size = Vector2(2.0, 2.0)
	_underwater = MeshInstance3D.new()
	_underwater.name = "Underwater distance attenuation"
	_underwater.mesh = screen
	_underwater.material_override = _underwater_material
	_underwater.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_underwater.extra_cull_margin = _half * 4.0
	_underwater.hide()
	add_child(_underwater)


func _is_in_water(survey: Vector2, elevation: float, surface: float) -> bool:
	if elevation >= surface or not Geometry2D.is_point_in_polygon(survey, _water_rings[0]):
		return false
	for i in range(1, _water_rings.size()):
		if Geometry2D.is_point_in_polygon(survey, _water_rings[i]):
			return false
	return elevation > _height_at(survey)


func _process(_delta: float) -> void:
	if _underwater == null:
		return
	var camera := view_camera if is_instance_valid(view_camera) else get_viewport().get_camera_3d()
	if camera == null:
		_underwater.hide()
		return
	var eye := camera.global_position
	var survey := Vector2(eye.x, -eye.z)
	var surface := _water_tide.surface_at(survey)
	_underwater.visible = _is_in_water(survey, eye.y, surface)
	if _underwater.visible:
		_underwater_material.set_shader_parameter("surface_m", surface)


func _add_water(world: Dictionary) -> void:
	var harbour: Dictionary = world.get("harbour", {})
	_finished_piers = VaderlandWater.finished_piers(harbour, world.get("vaderland", {}))
	if not harbour.has("origin") or not harbour.has("layout"):
		return
	var origin: Array = harbour["origin"]
	var boundary := PackedVector2Array()
	for chart in harbour["layout"].get("outer", []):
		boundary.append(Vector2(float(origin[0]) + float(chart[0]), float(origin[1]) - float(chart[1])))
	var water := Triangles.new()
	var banks := Triangles.new()
	var height := float(harbour["waterLevelM"])
	var night := _visual_environment.get_night_amount()
	var sun := _visual_environment.get_sun_direction()
	var rings := VaderlandWater.contours(harbour, boundary)
	stats["coast"] = Coast.build(rings, _half, _step, height, _height_at, water, banks)
	if water.points.is_empty():
		return
	var bank_material := Coast.bank_material(height, night, sun)
	bank_material.set_shader_parameter("extend_offshore", stats.get("world_id") == "vaderland-33-meridian")
	_attach(banks, "Intertidal gneiss and shingle", bank_material)
	_water_material = VaderlandWater.material(harbour, rings, _heights, _half,
		night, _finished_piers, world.get("obstacles", []), sun)
	# The western and southern edges open to the sea. Take their ends
	# from the chart, since the dry airfield corridor is also below tide.
	var sea_limit := Vector2(-_half, -_half)
	if stats.get("world_id") == "vaderland-33-meridian":
		for point in boundary:
			if is_equal_approx(point.x, -_half):
				sea_limit.y = maxf(sea_limit.y, point.y)
			if is_equal_approx(point.y, -_half):
				sea_limit.x = maxf(sea_limit.x, point.x)
		_water_material.set_shader_parameter("ocean_span", _half)
		_add_offshore_water(sea_limit, height)
	for terrain in _coast_ground:
		terrain.set_shader_parameter("sea_limit", sea_limit)
		terrain.set_shader_parameter("coast_field", _water_material.get_shader_parameter("bed_elevation"))
		terrain.set_shader_parameter("coast_grid", _water_material.get_shader_parameter("bed_grid"))
		terrain.set_shader_parameter("tide_level", height)
	_breakers = VaderlandWater.breakers(_water_material)
	var surface := MeshInstance3D.new()
	surface.name = "Surveyed coastal water"
	surface.mesh = water.make_mesh(_water_material)
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(surface)
	# Share the surface vertices. Render the foam independently without
	# lifting it off the contact line, even at a grazing angle.
	var wash := MeshInstance3D.new()
	wash.name = "Tidal wash"
	wash.mesh = surface.mesh
	wash.material_override = _breakers
	wash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(wash)
	_water_surface = surface
	_water_wash = wash
	_water_rings = rings
	_water_tide = VaderlandTide.new()
	_water_tide.setup(surface.mesh, height)
	_add_underwater_view(night)
	_authored_owned.merge(VaderlandWater.attach_dock_details(self, harbour, world.get("vaderland", {}),
		_visual_environment.get_night_amount(), world.get("obstacles", [])))


func _add_offshore_water(sea_limit: Vector2, height: float) -> void:
	# The backdrop extends beyond the collision survey. Continue the surface
	# at the two charted mouths with separate render geometry.
	var west := sea_limit.y > -_half
	var south := sea_limit.x > -_half
	var outer := -_half - 6000.0
	var offshore := Triangles.new()
	if west:
		_offshore_quad(offshore, Rect2(outer, -_half, 6000.0, sea_limit.y + _half), height)
	if south:
		_offshore_quad(offshore, Rect2(-_half, outer, sea_limit.x + _half, 6000.0), height)
	if west and south:
		_offshore_quad(offshore, Rect2(outer, outer, 6000.0, 6000.0), height)
	_attach(offshore, "Offshore water backdrop", _water_material)


func _offshore_quad(sheet: Triangles, area: Rect2, height: float) -> void:
	var a := Vector3(area.position.x, height, -area.position.y)
	var b := Vector3(area.end.x, height, -area.position.y)
	var c := Vector3(area.end.x, height, -area.end.y)
	var d := Vector3(area.position.x, height, -area.end.y)
	sheet.quad(a, b, c, d, Color.WHITE)


func _build_airfield(world: Dictionary) -> void:
	var airfield := SurveyedAirfield.new()
	if not airfield.build(world, _visual_environment.get_night_amount()):
		airfield.free()
		_build_runway(world.get("runway", {}))
		return
	add_child(airfield)
	var route_count := 0
	for route: Dictionary in world.get("vaderland", {}).get("routes", []):
		if route.get("kind") in ["arrivals", "taxi"]:
			_authored_routes[route["name"]] = true
			route_count += 1
	airfield.stats["surveyed_route_count"] = route_count
	stats["surveyed_airfield"] = airfield.stats


func _build_airfield_services(world: Dictionary) -> void:
	var services := AirfieldServices.new()
	if not services.build(world, _visual_environment.get_night_amount()):
		services.free()
		return
	_airfield_services = services
	for surface in _coast_ground:
		SurveyedAirfield.bind_airside(world, surface)
	_authored_owned.merge(services.owned_ids)
	stats["surveyed_airport_services"] = services.stats
	add_child(services)


func _build_runway(runway: Dictionary) -> void:
	if runway.is_empty():
		return
	var start := float(runway["x0"])
	var end := float(runway["x1"])
	var centre := float(runway["yc"])
	var half_width := float(runway["width"]) * 0.5
	var shoulder := float(runway["shoulder_width"])
	var height := float(runway["elevation_m"]) + 0.002
	var slab := Triangles.new()
	_add_strip(slab, Vector2(start, centre), Vector2(end, centre), (half_width + shoulder) * 2.0, Color(0.24, 0.26, 0.27), height)
	_add_strip(slab, Vector2(start, centre), Vector2(end, centre), half_width * 2.0, Color(0.16, 0.18, 0.20), height + CITY_ROAD_OFFSET)
	var markings := Color(0.87, 0.89, 0.85, 0.0)
	for x in range(int(start + 35.0), int(end - 75.0), 60):
		_add_strip(slab, Vector2(float(x), centre), Vector2(float(x) + 31.0, centre), 0.62, markings, height + CITY_PAINT_OFFSET)
	for side in [-1.0, 1.0]:
		var edge := centre + float(side) * (half_width - 0.6)
		_add_strip(slab, Vector2(start + 2.0, edge), Vector2(end - 2.0, edge), 0.30, markings, height + CITY_PAINT_OFFSET)
		for x in range(int(start + 10.0), int(end - 5.0), 36):
			_lamps.append(Vector3(float(x), height + 0.18, -(centre + float(side) * (half_width + 0.6))))
	_attach(slab, "Runway 08-26", _surveyed_paving(SurveyedSurfaces.Paving.RUNWAY))


func _street_points(route: Dictionary) -> PackedVector2Array:
	var points := PackedVector2Array()
	for item in route.get("points", []):
		points.append(Vector2(float(item[0]), float(item[1])))
	return points


func _build_streets(routes: Array, layer: Node3D, obstacles: Array = []) -> void:
	var district: bool = detailed_city and stats.world_sha256 == MeridianLinks.PINS["vaderland-33-meridian"]
	var portals: Array[Rect2] = []
	var belt_sites := Spar.new()
	if district:
		for obstacle: Dictionary in obstacles:
			belt_sites.mark_obstacle(obstacle)
			if obstacle.get("role") == "avenue-arch":
				var half := Vector2(obstacle.half[0],obstacle.half[1])
				portals.append(Rect2(Vector2(obstacle.center[0],obstacle.center[1])-half,half*2.).grow(.6))
	var surveyed: Array[Dictionary] = []
	for route in routes:
		var name := str(route.get("name", ""))
		if _authored_routes.has(name):
			continue
		if name.begins_with("North street ") and name.trim_prefix("North street ").is_valid_int():
			continue
		if name.begins_with("Terrace ") and name.trim_prefix("Terrace ").is_valid_int():
			continue
		surveyed.append(route)
	for route in MeridianStreets.ROUTES:
		surveyed.append(route)
	if MeridianLinks.supports(stats["world_id"], stats["world_sha256"]):
		var connected_roads := MeridianLinks.for_survey(stats.world_id, stats.world_sha256)
		for link: Dictionary in connected_roads:
			surveyed.append(link)
		stats["city_links"] = connected_roads.size()
	var ownership := RoadOwnership.new()
	var airport_ownership := RoadOwnership.new(AIRPORT_LANDING_JUNCTION)
	var furniture_mask := RoadOwnership.new()
	if district:
		furniture_mask.add_walks(preload("res://world/meridian_walks.gd").FACES + HillWalks.FACES)
	var merges := _merges
	stats["road_merges"] = merges.plan(surveyed, routes, obstacles, _street_points, _miter_vectors)
	for road_index in surveyed.size():
		var road: Dictionary = surveyed[road_index]
		var points: PackedVector2Array = merges.points[road_index]
		var joins: PackedVector2Array = merges.joins[road_index]
		if road.get("name") in AIRPORT_LANDING_ROADS:
			airport_ownership.add(road_index, road, points, joins, ROAD_STEP)
		else:
			ownership.add(road_index, road, points, joins, ROAD_STEP)
			if district and road.kind == "track" and not road.has("deck_z_m"):
				# Keep ward loops out of the junction paint priority list.
				furniture_mask.add(road_index, {"kind":"street","width_m":road.width_m}, points, joins, ROAD_STEP)
	var roads := Triangles.new()
	var city := CourseRibbon.new(_half, _step, _grid - 1, _height_at, CITY_ROAD_OFFSET)
	var city_paint := CourseRibbon.new(_half, _step, _grid - 1, _height_at, CITY_PAINT_OFFSET)
	# Night Velocity shares four existing streets. Keep the race finish just
	# above their paint while following the solver triangles through every turn.
	var race := CourseRibbon.new(_half, _step, _grid - 1, _height_at, CITY_PAINT_OFFSET + 0.004)
	var avenue := CourseRibbon.new(_half, _step, _grid - 1, _height_at, CITY_ROAD_OFFSET)
	var avenue_paint := CourseRibbon.new(_half, _step, _grid - 1, _height_at, CITY_PAINT_OFFSET)
	var proving_apron := CourseRibbon.new(_half, _step, _grid - 1, _height_at, 0.006)
	var median_tint := Color(0.46, 0.43, 0.35)
	var omitted_poles := 0
	for road_index in surveyed.size():
		var road: Dictionary = surveyed[road_index]
		var kind := str(road.get("kind", ""))
		if kind in ["tunnel", "indoor", "vertical-loop"]:
			continue
		var width := float(road.get("width_m", 0.0))
		if width <= 0.0:
			continue
		var points: PackedVector2Array = merges.points[road_index]
		if points.size() < 2:
			continue
		var default_tint: Color = ROAD_COLORS.get(kind, Color(0.16, 0.18, 0.20))
		var tint := default_tint
		if detailed_city:
			tint = Color.from_string(str(road.get("surface_color", STREET_FINISH.get(kind, ""))), default_tint)
			match kind:
				"lane": tint.a = 0.65
				"track", "cycleway": tint.a = 0.55
				"street", "local", "boulevard": tint.a = 1.0
				"arterial": tint.a = .73 if road.name in RoadCuts.SITES else 1.0
				_: tint.a = 0.8
		if road.get("name") == "Proving apron" and _authored_routes.has(PROVING_LOOP_ROUTES.approach):
			for index in range(points.size() - 1):
				_add_strip(proving_apron, points[index], points[index + 1], width, tint, INF)
			stats["road_count"] += 1
			continue
		var elevated := road.has("deck_z_m")
		# Match the cast viaducts to the support cylinders and to both road ties.
		var viaduct: bool = elevated and road.get("name") in preload("res://world/vaderland_outlying_sites.gd").SPANS
		var lift := CITY_ROAD_OFFSET if viaduct else 0.24
		var level := float(road.get("deck_z_m", 0.0)) + lift if elevated else INF
		var urban := kind in STREET_KINDS
		# Alpha is the existing opaque pavement material ID. Paint stays at zero.
		var belt := district and not elevated and Spar.is_belt(road.name)
		var minor := district and not elevated and kind in ["lane","local","street"] and width < 12.
		if district and not elevated and road.name != "Meridian Avenue":
			match kind:
				"local": tint.a = .925
				"street": tint.a = .953
				"boulevard": tint.a = .98
		var speedway := kind == "speedway" and detailed_city
		var at_avenue: bool = detailed_city and not elevated and road.get("name") == "Meridian Avenue"
		var draped_landing_access: bool = not elevated and road.get("name") in AIRPORT_LANDING_ROADS
		var bridge_approach := Vector2.INF
		if _authored_routes.has(FallsBridge.ROAD):
			if road.get("name") == "Scree pass":
				bridge_approach = points[0]
			elif road.get("name") == "Canyon climb":
				bridge_approach = points[-1]
		var junction := airport_ownership if draped_landing_access else ownership
		if merges.gallery.has(road_index):
			junction = merges.gallery
		var marks := _road_markings(road, kind, width, urban) if detailed_city else []
		var joins: PackedVector2Array = merges.joins[road_index] if detailed_city or draped_landing_access or viaduct or merges.has(road_index) else PackedVector2Array()
		var phase := 0.0
		var next_lamp := 16.0 if belt else 8.0
		var next_mark := 0.0
		for segment in range(points.size() - 1):
			var a := points[segment]
			var b := points[segment + 1]
			var length := a.distance_to(b)
			if length < 0.10:
				continue
			var ortho := Vector2(-(b.y - a.y), b.x - a.x).normalized()
			var before := joins[segment] if not joins.is_empty() else ortho
			var after := joins[segment + 1] if not joins.is_empty() else ortho
			var pieces := 1 if elevated else maxi(1, int(ceilf(length / ROAD_STEP)))
			var piece_length := length / float(pieces)
			for part in range(pieces):
				var start_fraction := float(part) / float(pieces)
				var end_fraction := float(part + 1) / float(pieces)
				var start := a.lerp(b, start_fraction)
				var end := a.lerp(b, end_fraction)
				var bridge_tie := bridge_approach.is_finite() and minf(
					start.distance_squared_to(bridge_approach), end.distance_squared_to(bridge_approach)) < 900.0
				if not detailed_city and not draped_landing_access and not bridge_tie and not viaduct and not merges.has(road_index):
					_add_strip(roads if elevated else city, start, end, width, tint, level)
					continue
				var left := before.lerp(after, start_fraction) * (width * 0.5)
				var right := before.lerp(after, end_fraction) * (width * 0.5)
				var near_left := _road_point(start - left, level, 0.0)
				var far_left := _road_point(end - right, level, 0.0)
				var far_right := _road_point(end + right, level, 0.0)
				var near_right := _road_point(start + left, level, 0.0)
				var station := phase + float(part) * piece_length
				if speedway:
					race.add_section([near_left, far_left, far_right, near_right],
						width * 0.5, station, station + piece_length, tint)
					continue
				var corners: Array[Vector3] = [near_left, far_left, far_right, near_right]
				var footprint := _ground_polygon(corners)
				var owned_surface := junction.has(road_index) and junction.covers_footprint(footprint)
				if owned_surface:
					var sheet := avenue if at_avenue else city
					var first_surface := sheet.points.size()
					_drape_owned(sheet, junction, road_index, footprint, tint, true)
					if detailed_city:
						merges.blend(sheet, first_surface, road_index, station, piece_length, tint)
				else:
					var sheet: Triangles = avenue if at_avenue else (roads if elevated else city)
					var first_surface := sheet.points.size()
					sheet.quad(corners[0], corners[1], corners[2], corners[3], tint)
					if detailed_city:
						merges.blend(sheet, first_surface, road_index, station, piece_length, tint)
				var paint: Triangles = avenue_paint if at_avenue else (city_paint if owned_surface or not elevated else roads)
				if detailed_city and merges.active(road_index, segment):
					stats["road_paint_strips"] += merges.paint(paint, corners, marks, width, station, piece_length,
						junction if owned_surface else null, road_index, segment, start_fraction, end_fraction, _drape_owned)
				else:
					stats["road_paint_strips"] += _paint_road_piece(paint, corners, marks, width, station, piece_length,
						junction if owned_surface else null, road_index, 0.003)
			if urban and (width >= 12.0 or minor):
				while not detailed_city and next_mark <= phase + length:
					var mark_start := a.lerp(b, (next_mark - phase) / length)
					var mark_end := a.lerp(b, minf(1.0, (next_mark - phase + 4.0) / length))
					if draped_landing_access:
						_add_strip(city_paint, mark_start, mark_end, 0.23, median_tint, level, 0.0, airport_ownership, road_index)
					elif not bridge_approach.is_finite() or mark_end.distance_squared_to(bridge_approach) >= 484.0:
						_add_strip(roads if elevated else city_paint, mark_start, mark_end, 0.23, median_tint, level, 0.003)
					next_mark += 11.0
				while next_lamp <= phase + length:
					var station := a.lerp(b, (next_lamp - phase) / length)
					if absf(station.x) < 3600.0 and station.y > 570.0 and station.y < (5700.0 if district else 4830.0):
						# Pair lights on wide avenues. Both kerbs obey the junction exclusion.
						for side in (2 if belt or (detailed_city and width >= 40.0) else 1):
							if not detailed_city and _lamps.size() >= LAMP_LIMIT:
								break
							var normal := ortho if side == 0 else -ortho
							var actual_width := merges.width(road_index, segment, (next_lamp-phase)/length)
							var setback := maxf(.65,actual_width*.02) if minor or belt else actual_width*.02
							var pole := station + normal * (actual_width*.5 + setback)
							if belt and not belt_sites.clear_site(pole, normal, ownership, furniture_mask):
								omitted_poles += 1
								continue
							if not elevated and (ownership.contains_pole(pole, STREET_POLE_CLEARANCE)
									or (district and furniture_mask.contains_pole(pole, STREET_POLE_CLEARANCE))):
								omitted_poles += 1
								continue
							var floor_height := float(road["deck_z_m"]) if elevated else _height_at(station)
							if detailed_city:
								floor_height = level if elevated else _height_at(pole)
								_street_lamps[_lamps.size()] = {
									"base": Vector3(pole.x, floor_height, -pole.y),
									"avenue": at_avenue,
									"inward": Vector3(-normal.x, 0.0, normal.y),
									"yaw": atan2(b.x - a.x, a.y - b.y),
									"level": level,
									"cool": width >= 40.0 or kind == "boulevard",
									"width": width,
								}
							var optic := Vector3(pole.x, floor_height + 5.4, -pole.y)
							if belt:
								var bracket: Dictionary = _street_lamps[_lamps.size()]
								optic = Spar.belt_head(bracket.base, bracket.inward)
								bracket["belt_head"] = optic
								bracket["corridor"] = road.name
								bracket.cool = road.name in ["Northbank Run", "Glassworks Drop"]
							elif district and not elevated and road.get("name") in ["Meridian Avenue", "Exchange Boulevard"]:
								var post: Dictionary = _street_lamps[_lamps.size()]
								var end := pole - normal*8.5
								var clear := true
								for section in portals:
									if section.intersects(Rect2(pole, end-pole).abs().grow(.01)):
										clear = false
										break
								if clear:
									optic = Spar.head(post.base, post.inward)
									post["upper"] = optic
							_lamps.append(optic)
					next_lamp += 30.0 if belt else (54.0 if minor else 42.0)
			phase += length
		stats["road_count"] += 1
	var finish: Material = _surveyed_paving(SurveyedSurfaces.Paving.STREET) if detailed_city else _paint()
	_attach(roads, "Surveyed streets and bridges", finish, layer)
	_attach(city, "Meridian streets draped on surveyed terrain", finish, layer)
	_attach(city_paint, "Meridian junction-clipped markings", finish, layer)
	_attach(proving_apron, "Level Proving Apron pavement", finish, layer)
	stats["meridian_road_triangles"] = floori(city.points.size() / 3.0)
	stats["meridian_poles_clearance_omissions"] = omitted_poles
	_attach(avenue, "Meridian Avenue surveyed pavement", finish, layer)
	_attach(avenue_paint, "Meridian Avenue surveyed markings", finish, layer)
	var race_finish := _surveyed_paving(SurveyedSurfaces.Paving.SPEEDWAY)
	if detailed_city:
		SurveyedSurfaces.bind_lamp_reflections(finish as ShaderMaterial, race_finish, _street_lamps)
	_attach(race, "Night Velocity surveyed running surface", race_finish, layer)
	stats["speedway_triangles"] = floori(race.points.size() / 3.0)
	if district:
		var walk := CourseRibbon.new(_half,_step,_grid-1,_height_at,.013)
		var first_link := surveyed.size()-int(stats.get("city_links",0))
		stats["sidewalk_faces"] = preload("res://world/meridian_sidewalk.gd").pave(walk,ownership,surveyed,merges,first_link)
		var concrete := ShaderMaterial.new()
		concrete.shader = preload("res://world/meridian_sidewalk.gdshader")
		concrete.set_shader_parameter("slab",preload("res://world/surface_textures/meridian-paving.webp"))
		_attach(walk,"Meridian district sidewalks",concrete,layer)
		_build_approaches(layer,ownership)
		var apron := CourseRibbon.new(_half,_step,_grid - 1,_height_at,.019)
		stats["ward_aprons"] = preload("res://world/meridian_aprons.gd").pave(apron,ownership,obstacles)
		var paving_shader := ShaderMaterial.new()
		paving_shader.shader = preload("res://world/meridian_aprons.gdshader")
		paving_shader.set_shader_parameter("slab",preload("res://world/surface_textures/meridian-paving.webp"))
		_attach(apron,"Ward service courts",paving_shader,layer)
		_signals = preload("res://world/meridian_signals.gd").new()
		layer.add_child(_signals)
		stats["traffic_signals"] = _signals.build(surveyed, merges.points, _height_at, obstacles, _street_lamps, ownership)
		var bars := CourseRibbon.new(_half, _step, _grid - 1, _height_at, CITY_ROAD_OFFSET+.005)
		for head: Dictionary in _signals.heads:
			# One transverse stop bar on each incoming half of a signalled arm.
			# Keep the crossing open, and allow for flare and longitudinal markings.
			var arm: Vector2 = head.arm
			var side := arm.orthogonal()
			var near: Vector2 = head.centre + arm * (head.setback + 1.5)
			var far := near + arm * .55
			var inner := side * .53
			var outer: Vector2 = side * (head.half - (2.85 if head.half > 30. else 1.35))
			bars.drape_polygon(PackedVector2Array([near-inner,far-inner,far-outer,near-outer]),Color(.83,.84,.77,0.))
		_attach(bars,"Meridian stop lines",finish,layer)


func _miter_vectors(points: PackedVector2Array) -> PackedVector2Array:
	var normals := PackedVector2Array()
	for index in range(points.size() - 1):
		var delta := points[index + 1] - points[index]
		normals.append(Vector2(-delta.y, delta.x).normalized())
	var joins := PackedVector2Array()
	var closed := points[0].is_equal_approx(points[-1])
	for index in range(points.size()):
		var before := normals[index - 1] if index > 0 else (normals[-1] if closed else normals[0])
		var after := normals[index] if index < normals.size() else (normals[0] if closed else normals[-1])
		if before.is_zero_approx():
			before = after
		if after.is_zero_approx():
			after = before
		var joined := before + after
		# Limit hairpins so acute junctions do not form huge pavement wedges.
		joins.append((joined / maxf(0.5, 1.0 + before.dot(after))).limit_length(1.45)
			if not joined.is_zero_approx() else after)
	return joins


func _road_markings(road: Dictionary, kind: String, width: float, urban: bool) -> Array:
	# Offset, line width, colour, dash repeat and dash length, in surveyed metres.
	var marks: Array = []
	var custom_edge := str(road.get("edge_color", ""))
	var half := width * 0.5
	if width >= 4.0 and kind != "lane" and (urban or kind == "marina-link" or not custom_edge.is_empty()):
		var edge_color := Color(0.65, 0.67, 0.62)
		if kind in ["viaduct", "express"]:
			edge_color = Color(0.90, 0.68, 0.39)
		edge_color = Color.from_string(custom_edge, edge_color)
		var edge_width := 0.72 if kind == "viaduct" else 0.42
		for side in [-1.0, 1.0]:
			marks.append([float(side) * (half - 0.64), edge_width, edge_color, 0.0, 0.0])
	# Paint follows the clipped native ribbon, including its graded joins.
	# Cool paired shoulder cues lead to the warm bridge threshold bands.
	if stats.get("world_id") == "vaderland-33-meridian" and stats.get("world_sha256") == MeridianLinks.PINS["vaderland-33-meridian"]:
		if road.get("name") in ["Scree pass", "Twin Falls descent", "Canyon climb", "Ward 7 Access", "Ward 11 Access"]:
			# Survey-clipped reflectors mark the shoulder without narrowing the
			# four-metre bank trail or adding obstacle-free solid fixtures.
			var bank: bool = road.get("name") == "Twin Falls descent"
			for side: float in [-1.,1.]:
				var ink := Color("#78e2ee") if side < 0.0 else Color("#ffd29c")
				marks.append([side * (half - 0.22), 0.13 if bank else 0.19, ink, 8. if bank else 14., 2. if bank else 3.5])
		elif road.get("name") == "Meridian Avenue" and width >= 60.:
			for side: float in [-1.,1.]:
				marks.append([side*(half-1.54),.32,Color(.17,.81,.88),24.,14.])
				marks.append([side*(half-2.18),.19,Color(.42,.85,.90),24.,4.])
		elif road.get("name") in ["Crown viaduct", "Sound crossing"] and width >= 18.:
			for side: float in [-1.,1.]:
				marks.append([side*(half-1.48),.26,Color(.12,.82,.92),19.,11.])
	var divider := float(road.get("median_m", 0.0)) * 0.5 + float(road.get("lane_width_m", 0.0))
	if road.get("lanes_each_way", 0) == 2 and divider > 0.0 and divider < half - 0.75:
		var median := float(road.get("median_m", 0.0)) * 0.5
		for side in [-1.0, 1.0]:
			marks.append([float(side) * median, 0.19, Color(0.88, 0.68, 0.35), 0.0, 0.0])
			marks.append([float(side) * divider, 0.22, Color(0.81, 0.80, 0.73), 12.0, 4.0])
	elif kind == "boulevard" or (urban and width > 40.0):
		marks.append([0.0, 0.47, Color(0.82, 0.69, 0.44), 0.0, 0.0])
	elif (urban and width >= 12.0) or (kind == "marina-link" and width > 10.0):
		marks.append([0.0, 0.25, Color(0.73, 0.66, 0.49), 14.0, 4.7])
	return marks


static func _ground_polygon(corners: Array[Vector3]) -> PackedVector2Array:
	var polygon := PackedVector2Array()
	for vertex in corners:
		polygon.append(Vector2(vertex.x, -vertex.z))
	return polygon


func _paint_road_piece(
	batch: Triangles, corners: Array[Vector3], marks: Array, width: float, station: float, length: float,
	ownership: RoadOwnership, road_index: int, lift: float
) -> int:
	var strips := 0
	for line in marks:
		var repeat_m: float = line[3]
		var inner := 0.5 + (float(line[0]) - float(line[1]) * 0.5) / width
		var outer := 0.5 + (float(line[0]) + float(line[1]) * 0.5) / width
		var tint: Color = line[2]
		if repeat_m <= 0.0:
			_emit_road_paint(batch, corners, 0.0, 1.0, inner, outer, tint, ownership, road_index, lift)
			strips += 1
			continue
		var dash := floorf(station / repeat_m) * repeat_m
		while dash < station + length:
			var from := maxf(0.0, (dash - station) / length)
			var to := minf(1.0, (dash + float(line[4]) - station) / length)
			if to - from > 0.001:
				_emit_road_paint(batch, corners, from, to, inner, outer, tint, ownership, road_index, lift)
				strips += 1
			dash += repeat_m
	return strips


func _emit_road_paint(
	batch: Triangles, corners: Array[Vector3], from: float, to: float, inner: float, outer: float, tint: Color,
	ownership: RoadOwnership, road_index: int, lift: float
) -> void:
	tint.a = 0.0
	var stripe: Array[Vector3] = [_ribbon_point(corners, from, inner, lift), _ribbon_point(corners, to, inner, lift),
		_ribbon_point(corners, to, outer, lift), _ribbon_point(corners, from, outer, lift)]
	if ownership != null:
		_drape_owned(batch as CourseRibbon, ownership, road_index, _ground_polygon(stripe), tint, false)
	else:
		batch.quad(stripe[0], stripe[1], stripe[2], stripe[3], tint)


static func _drape_owned(batch: CourseRibbon, ownership: RoadOwnership, road_index: int,
		corners: PackedVector2Array, tint: Color, paving: bool) -> void:
	var first := PackedVector2Array([corners[0], corners[1], corners[2]])
	var second := PackedVector2Array([corners[0], corners[2], corners[3]])
	for face: PackedVector2Array in [first, second]:
		for piece in ownership.clip(road_index, face, paving):
			batch.drape_polygon(piece, tint)


func _ribbon_point(corners: Array[Vector3], along: float, across: float, lift: float) -> Vector3:
	# Use the same diagonal as Triangles.quad so narrow paint follows the road plane.
	var point: Vector3
	if across <= along:
		point = corners[0] * (1.0 - along) + corners[1] * (along - across) + corners[2] * across
	else:
		point = corners[0] * (1.0 - across) + corners[2] * along + corners[3] * (across - along)
	return point + Vector3.UP * lift


func _add_strip(
	batch: Triangles, a: Vector2, b: Vector2, width: float, tint: Color, level: float,
	extra := 0.0, ownership: RoadOwnership = null, road_index := -1
) -> void:
	var segment := b - a
	if segment.length_squared() < 0.0001:
		return
	var edge := Vector2(-segment.y, segment.x).normalized() * (width * 0.5)
	var corners: Array[Vector3] = [_road_point(a - edge, level, extra), _road_point(b - edge, level, extra),
		_road_point(b + edge, level, extra), _road_point(a + edge, level, extra)]
	if ownership == null:
		batch.quad(corners[0], corners[1], corners[2], corners[3], tint)
	else:
		_drape_owned(batch as CourseRibbon, ownership, road_index, _ground_polygon(corners), tint, false)


func _road_point(xy: Vector2, level: float, extra: float) -> Vector3:
	var elevation := _height_at(xy) + CITY_ROAD_OFFSET if is_inf(level) else level
	return Vector3(xy.x, elevation + extra, -xy.y)


func _build_structures(obstacles: Array, layer: Node3D, build_trees: bool, replaced: Dictionary) -> void:
	var batches: Dictionary = {}
	var pier_finishes := Triangles.new()
	var trees := PackedVector3Array()
	for obstacle in obstacles:
		if obstacle.get("role") == "meridian-summit" and stats.get("summit_sections", 0) > 0:
			stats["structure_count"] += 1
			continue
		if obstacle.get("role") in ["meridian-alpine","meridian-rib","freight-copy"] and stats.get("mountain_sections",0) > 0:
			stats["structure_count"] += 1
			continue
		if obstacle.get("role") == "meridian-crossing" and stats.get("crossing_sections",0) > 0:
			stats["structure_count"] += 1
			continue
		if obstacle.get("role") == "station" or (obstacle.get("role") == "avenue-arch" and stats.get("entry_sections", 0) > 0):
			stats["structure_count"] += 1
			continue
		if _speedway != null and _speedway.owns_obstacle(str(obstacle.get("id", ""))):
			stats["structure_count"] += 1
			continue
		if _authored_owned.has(obstacle.get("id", "")):
			if str(obstacle.get("role", "")) != "conifer":
				stats["structure_count"] += 1
			continue
		if detailed_city and (Cathedral.owns_obstacle(obstacle) or replaced.has(obstacle.get("id", ""))):
			stats["structure_count"] += 1
			continue
		var role := str(obstacle.get("role", ""))
		var entry: Array = obstacle.get("center", [])
		var limits: Array = obstacle.get("half", [])
		if entry.size() != 3 or limits.size() != 3:
			continue
		var centre := to_scene(entry)
		var half := Vector3(float(limits[0]), float(limits[2]), float(limits[1]))
		var kind := str(obstacle.get("kind", ""))
		if role == "conifer":
			if build_trees and trees.size() < 1800:
				trees.append(Vector3(centre.x, centre.y - half.y, centre.z))
			continue
		if kind == "cylinder" and role == "":
			if build_trees and trees.size() < 1800 and half.y >= 1.1:
				trees.append(Vector3(centre.x, centre.y - half.y, centre.z))
			continue
		if role == "deck" and kind == "cylinder":
			continue
		if role == "dock" and kind == "box" and _finished_piers.has(obstacle.get("id")):
			_box(pier_finishes, centre, half, Color.WHITE)
			stats["structure_count"] += 1
			continue
		var key := Vector2i(floori(centre.x / BUILDING_TILE_METRES), floori(centre.z / BUILDING_TILE_METRES))
		if not batches.has(key):
			batches[key] = Triangles.new()
		var batch: Triangles = batches[key]
		var tint := _structure_color(obstacle, half)
		if kind == "mesh":
			var vertices := PackedVector3Array()
			for vertex in obstacle.get("vertices", []):
				vertices.append(centre + to_scene(vertex))
			var cut_office := _iris_office != null and _iris_office.clips_structure(str(obstacle.get("id", "")))
			for face in obstacle.get("faces", []):
				var a := vertices[int(face[0])]
				var b := vertices[int(face[1])]
				var c := vertices[int(face[2])]
				if cut_office:
					var visible_triangles := _iris_office.clip_triangle(a, b, c)
					for index in range(0, visible_triangles.size(), 3):
						batch.add(visible_triangles[index], visible_triangles[index + 1], visible_triangles[index + 2], tint)
				else:
					batch.add(a, b, c, tint)
		elif kind == "box":
			_box(batch, centre, half, tint)
		elif kind == "cylinder":
			_cylinder(batch, centre, half, tint)
		else:
			continue
		stats["structure_count"] += 1
	var walls := ShaderMaterial.new()
	walls.shader = DETAILED_BUILDING_SHADER if detailed_city else BUILDING_SHADER
	if detailed_city:
		walls.set_shader_parameter("night_amount", _visual_environment.get_night_amount())
	for tile in batches:
		var batch: Triangles = batches[tile]
		_attach(batch, "Surveyed buildings %s" % tile, walls, layer)
		stats["architecture_batches"] += 1
	if not _finished_piers.is_empty():
		_attach(pier_finishes, "Surveyed landing and marina pier finishes",
			VaderlandWater.pier_material(_visual_environment.get_night_amount()), layer)
	_add_trees(trees)


func _structure_color(obstacle: Dictionary, half: Vector3) -> Color:
	var color := Color.from_string(str(obstacle.get("color", "#40505a")), Color(0.25, 0.30, 0.33))
	var skin := str(obstacle.get("skin", ""))
	var normalized_skin := skin.to_lower()
	var structure := str(obstacle.get("role", "")) == "architecture"
	var enough_wall := half.x > 1.4 and half.z > 1.4 and half.y >= 2.9
	var windows := structure and enough_wall and not normalized_skin.contains("roof")
	var profile := 0.34
	if normalized_skin.contains("glass") or normalized_skin.contains("steel") or normalized_skin.begins_with("crest"):
		profile = 0.67
	elif normalized_skin.contains("shopfront") or normalized_skin.begins_with("room") or normalized_skin.contains("galleryhouse"):
		profile = 1.0
	var facade := normalized_skin if detailed_city else skin
	if normalized_skin.contains("steel"):
		color = color.lerp(Color(0.205, 0.23, 0.25), 0.55)
	elif normalized_skin.contains("glass"):
		color = color.lerp(Color(0.25, 0.405, 0.49), 0.64)
	elif facade.begins_with("masonry") or facade.begins_with("apartments"):
		color = color.lerp(Color(0.46, 0.35, 0.27), 0.39)
	color = color.srgb_to_linear()
	color.a = (profile if detailed_city else 1.0) if windows else 0.0
	return color


func _box(batch: Triangles, centre: Vector3, extent: Vector3, tint: Color) -> void:
	var x := Vector3(extent.x, 0.0, 0.0)
	var y := Vector3(0.0, extent.y, 0.0)
	var z := Vector3(0.0, 0.0, extent.z)
	var a := centre - x - y - z
	var b := centre + x - y - z
	var c := centre + x + y - z
	var d := centre - x + y - z
	var e := centre - x - y + z
	var f := centre + x - y + z
	var g := centre + x + y + z
	var h := centre - x + y + z
	batch.quad(b, a, d, c, tint)
	batch.quad(e, f, g, h, tint)
	batch.quad(a, e, h, d, tint)
	batch.quad(f, b, c, g, tint)
	batch.quad(d, h, g, c, tint)
	batch.quad(a, b, f, e, tint)


func _cylinder(batch: Triangles, centre: Vector3, extent: Vector3, tint: Color) -> void:
	var top := centre + Vector3.UP * extent.y
	var bottom := centre - Vector3.UP * extent.y
	for index in range(10):
		var a := float(index) * TAU / 10.0
		var b := float(index + 1) * TAU / 10.0
		var left := Vector3(cos(a) * extent.x, 0.0, sin(a) * extent.z)
		var right := Vector3(cos(b) * extent.x, 0.0, sin(b) * extent.z)
		batch.quad(bottom + left, top + left, top + right, bottom + right, tint)
		batch.add(top, top + right, top + left, tint)


func _drape_footway(sheet: CourseRibbon, links: RoadOwnership, triangle: Array) -> void:
	if links == null:
		sheet.drape_triangle(triangle)
		return
	var footprint := PackedVector2Array()
	for point in triangle:
		footprint.append(Vector2(point[0], point[1]))
	for piece in links.clip_footway(footprint):
		sheet.drape_polygon(piece, Color(0.28, 0.29, 0.30))


func _build_approaches(layer: Node3D, alignments: RoadOwnership) -> void:
	# Triangulated around surveyed buildings, kerbs and the original paving.
	# Follow the same terrain triangles and datum as the existing footways.
	const Walks = preload("res://world/meridian_walks.gd")
	var paving := CourseRibbon.new(_half, _step, _grid - 1, _height_at, .033)
	for face: Array in Walks.FACES + HillWalks.FACES:
		_drape_footway(paving,alignments,face)
	_attach(paving,"Meridian pedestrian approaches",_surveyed_paving(SurveyedSurfaces.Paving.FOOTWAY),layer)
	var lens := CylinderMesh.new()
	lens.radial_segments = 8
	lens.rings = 0
	lens.height = .045
	lens.top_radius = .095
	lens.bottom_radius = .12
	var material := ShaderMaterial.new()
	material.shader = preload("res://world/meridian_path_light.gdshader")
	lens.material = material
	var studs := Walks.LIGHTS + HillWalks.LIGHTS
	var lights := _new_instances(lens,studs.size(),"Meridian footway studs",false,layer)
	for i in studs.size():
		var entry: Array = studs[i]
		var point := Vector2(entry[0],entry[1])
		var position_m := Vector3(point.x,_height_at(point)+.024,-point.y)
		lights.set_instance_transform(i,Transform3D(Basis.IDENTITY,position_m))
	stats["path_lights"] = studs.size()


func _build_market(market: Dictionary, world_id: String, world_pin: String) -> void:
	var source: Array = market.get("paving", [])
	if not source.is_empty() and MeridianFootways.WORLD_PINS.get(world_id) == world_pin:
		var pavements := CourseRibbon.new(_half, _step, _grid - 1, _height_at, 0.033)
		var links: RoadOwnership
		if MeridianLinks.supports(world_id, world_pin):
			links = RoadOwnership.new()
			var connected_roads := MeridianLinks.for_survey(world_id, world_pin)
			for i in connected_roads.size():
				var road: Dictionary = connected_roads[i]
				var alignment := _street_points(road)
				links.add(i, road, alignment, _miter_vectors(alignment), ROAD_STEP)
			_merges.add_footway_exclusions(links)
		for index: int in MeridianFootways.RETAINED:
			_drape_footway(pavements, links, source[index])
		for face: Array in MeridianFootways.CLIPPED:
			_drape_footway(pavements, links, [MeridianFootways.POINTS[face[0]], MeridianFootways.POINTS[face[1]],
				MeridianFootways.POINTS[face[2]]])
		_attach(pavements, "Meridian surveyed footways", _surveyed_paving(SurveyedSurfaces.Paving.FOOTWAY))
		stats["market_footway_faces"] = MeridianFootways.RETAINED.size() + MeridianFootways.CLIPPED.size()
	elif not source.is_empty():
		var pavements := Triangles.new()
		for triangle in source:
			var a := Vector2(float(triangle[0][0]), float(triangle[0][1]))
			var b := Vector2(float(triangle[1][0]), float(triangle[1][1]))
			var c := Vector2(float(triangle[2][0]), float(triangle[2][1]))
			if (b - a).cross(c - a) < 0.0:
				var swap := b
				b = c
				c = swap
			pavements.add(_road_point(a, INF, -0.081), _road_point(b, INF, -0.081),
				_road_point(c, INF, -0.081), Color(0.28, 0.29, 0.30))
		_attach(pavements, "Meridian surveyed footways", _surveyed_paving(SurveyedSurfaces.Paving.FOOTWAY))
	if not Forecourts.planting(self, market.get("trees", [])):
		var trees := PackedVector3Array()
		for entry in market.get("trees", []):
			var xy: Array = entry["xy"]
			trees.append(Vector3(float(xy[0]), float(entry["z"]), -float(xy[1])))
		_add_trees(trees)
	stats["market_lots"] = market.get("lots", []).size()


func _build_roof_pads(pads: Array) -> void:
	var surfaces := Triangles.new()
	for pad in pads:
		var centre: Vector3 = to_scene(pad["center"])
		centre.y += 0.09
		var radius := float(pad["radius_m"])
		var rim := Color.from_string(str(pad.get("colour", "#76daf0")), Color(0.42, 0.64, 0.73))
		for index in range(20):
			var a := float(index) * TAU / 20.0
			var b := float(index + 1) * TAU / 20.0
			var p := Vector3(cos(a), 0.0, sin(a))
			var q := Vector3(cos(b), 0.0, sin(b))
			surfaces.quad(centre + q * radius, centre + p * radius, centre + p * (radius - 0.34),
				centre + q * (radius - 0.34), rim)
		stats["roof_pad_count"] += 1
	_attach(surfaces, "Rooftop landing rings", _paint())


func _add_trees(positions: PackedVector3Array) -> void:
	if positions.is_empty():
		return
	var tree := CylinderMesh.new()
	tree.top_radius = 0.0
	tree.bottom_radius = 1.0
	tree.height = 2.0
	tree.radial_segments = 5
	tree.rings = 0
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.15, 0.23, 0.18)
	material.roughness = 0.96
	tree.material = material
	var batch := _new_instances(tree, positions.size(), "Conifer and canopy silhouettes")
	for i in range(positions.size()):
		var h := 1.7 + float(i % 9) * 0.25
		var pose := Transform3D(Basis.from_scale(Vector3(h * 0.58, h, h * 0.58)),
			positions[i] + Vector3.UP * h)
		batch.set_instance_transform(i, pose)


func _build_city_lighting(layer: Node3D) -> void:
	if not _lamps.is_empty():
		var bulb := QuadMesh.new()
		bulb.size = Vector2(2.0, 2.0)
		var glow := _street_light_material(STREET_LAMP_SHADER)
		bulb.material = glow
		var bulbs := _new_instances(bulb, _lamps.size(), "Street lamp lenses and halos", true, layer)
		var pool := PlaneMesh.new()
		pool.size = Vector2(1.0, 1.0)
		pool.material = _street_light_material(LAMP_POOL_SHADER)
		var pools := _new_instances(pool, _lamps.size(), "Oriented street light pools", true, layer)
		var poles: MultiMesh = null
		if not _street_lamps.is_empty():
			_street_irradiance = StreetIrradiance.new()
			_street_irradiance.build(_street_lamps, _visual_environment.get_night_amount())
			layer.add_child(_street_irradiance)
			poles = _new_instances(Forecourts.street_lantern(), _street_lamps.size(), "Street lighting poles", true, layer)
		var pole_slot := 0
		for index in range(_lamps.size()):
			var p := _lamps[index]
			bulbs.set_instance_transform(index, Transform3D(Basis.IDENTITY, p))
			var centre := p
			var high := false
			var belt := false
			var basis := Basis.IDENTITY
			var level := INF
			var cool := false
			var width := 13.0
			if _street_lamps.has(index):
				var fixture: Dictionary = _street_lamps[index]
				var base: Vector3 = fixture["base"]
				high = fixture.has("upper")
				belt = fixture.has("belt_head")
				width = float(fixture["width"])
				cool = fixture["cool"]
				centre += Vector3(fixture["inward"]) * clampf(width * 0.18, 2.1, 5.2)
				basis = Basis(Vector3.UP, float(fixture["yaw"]))
				level = float(fixture["level"])
				poles.set_instance_transform(pole_slot, Transform3D(Basis.IDENTITY, base + Vector3.UP * 2.6))
				poles.set_instance_color(pole_slot, Forecourts.COOL if cool else Forecourts.WARM)
				pole_slot += 1
			var pool_size := Vector3(clampf(width * 0.94, 9.0, 17.0), 1.0, 36.0)
			if belt:
				pool_size = Vector3(16.,1.,31.)
			elif high:
				pool_size = Vector3(26.,1.,40.)
			if is_inf(level):
				var site := Vector2(centre.x, -centre.z)
				centre.y = _height_at(site) + 0.07
				# Fit the decal to both the crown and the longitudinal grade.
				var across := Vector2(basis.x.x, -basis.x.z) * 4.0
				var along := Vector2(basis.z.x, -basis.z.z) * 8.0
				basis.x.y = (_height_at(site + across) - _height_at(site - across)) / 8.0
				basis.z.y = (_height_at(site + along) - _height_at(site - along)) / 16.0
			else:
				centre.y = level + 0.07
			# The alpha tag separates surveyed kerb fixtures from the runway lights in this batch.
			var lens_color := Color(0.76, 0.85, 1.0) if cool else Color(1.0, 0.56, 0.21)
			lens_color.a = .2 if high or belt else 0.5 if _street_lamps.has(index) else 1.0
			bulbs.set_instance_color(index, lens_color)
			pools.set_instance_transform(index, Transform3D(basis * Basis.from_scale(pool_size), centre))
			var pool_color := Color(0.36, 0.48, 0.62) if cool else Color(0.67, 0.35, 0.16)
			if belt or high:
				pool_color = Color(.47,.73,.98,.25) if cool else Color(.98,.55,.25,.25)
			pools.set_instance_color(index, pool_color)
		stats["lamp_count"] = _lamps.size()
		stats["street_pole_count"] = pole_slot


func _street_light_material(shader: Shader) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("city_light_density", FACADE_TEXTURES.city_light_density)
	material.set_shader_parameter("night_amount", _visual_environment.get_night_amount())
	material.set_shader_parameter("blue_hour", _visual_environment.is_blue_hour())
	return material


func _new_instances(mesh: Mesh, count: int, label: String, colors := false, layer: Node3D = null) -> MultiMesh:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = colors
	multimesh.mesh = mesh
	multimesh.instance_count = count
	var group := MultiMeshInstance3D.new()
	group.name = label
	group.multimesh = multimesh
	group.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(layer if layer != null else self).add_child(group)
	return multimesh


func _paint() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.9
	return material


func _surveyed_paving(kind: SurveyedSurfaces.Paving) -> ShaderMaterial:
	var finish := SurveyedSurfaces.paving(kind, _storefront_lights, _visual_environment.get_night_amount(), _iris_bollards)
	finish.set_shader_parameter("city_light_density", FACADE_TEXTURES.city_light_density)
	return finish


func _attach(batch: Triangles, label: String, material: Material, layer: Node3D = null) -> void:
	if batch.points.is_empty():
		return
	var instance := MeshInstance3D.new()
	instance.name = label
	instance.mesh = batch.make_mesh(material)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(layer if layer != null else self).add_child(instance)
