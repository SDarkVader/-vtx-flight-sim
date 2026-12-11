extends Node3D
## Render the canonical world snapshot. Collision and flight remain in the solver.

const MeridianStreets = preload("res://world/meridian_streets.gd")
const MeridianFootways = preload("res://world/meridian_footways.gd")
const RoadOwnership = preload("res://world/meridian_road_ownership.gd")
const PublicRealm = preload("res://world/meridian_public_realm.gd")
const IrisOffice = preload("res://world/vaderland_iris_office.gd")
const IrisExterior = preload("res://world/vaderland_iris_exterior.gd")
const CivicPlaza = preload("res://world/vaderland_civic_plaza.gd")
const SurveyedAirfield = preload("res://world/vaderland_airfield.gd")
const AirfieldServices = preload("res://world/vaderland_airfield_services.gd")
const TerminalConcourse = preload("res://world/vaderland_terminal_concourse.gd")
const VaderlandEnvironment = preload("res://world/vaderland_environment.gd")
const VaderlandTerminal = preload("res://world/vaderland_terminal.gd")
const SurveyedSurfaces = preload("res://world/vaderland_surfaces.gd")
const VaderlandWater = preload("res://world/vaderland_water.gd")
const VaderlandTwinFalls = preload("res://world/vaderland_twin_falls.gd")
const FallsBridge = preload("res://world/vaderland_falls_bridge.gd")
const ProvingLoop = preload("res://world/proving_loop.gd")
const CIRQUE_ROCK_SHADER = preload("res://world/northwest_cirque_rock.gdshader")
const ALPINE_RESORT = preload("res://world/alpine_assets/east-ridge-survey.glb")
const EastRidgeStationMaterials = preload("res://world/east_ridge_station_materials.gd")
const LanternMarkers = preload("res://world/vaderland_lantern_markers.gd")
const VaderlandPlanting = preload("res://world/vaderland_planting.gd")
const CathedralSpeedway = preload("res://world/cathedral_speedway.gd")
const BUILDING_SHADER = preload("res://world/building_windows.gdshader")
const DETAILED_BUILDING_SHADER = preload("res://world/building_windows_detail.gdshader")
const FacadeGeometry = preload("res://world/meridian_facade_geometry.gd")
const FACADE_SHADER = preload("res://world/meridian_facades.gdshader")
const FACADE_TEXTURES := {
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
const STREET_LAMP_SHADER = preload("res://world/meridian_street_lamp.gdshader")
const LAMP_POOL_SHADER = preload("res://world/lamp_pool.gdshader")
const TRAFFIC_LIGHT_SHADER = preload("res://world/vaderland_traffic.gdshader")
const TrafficVehicle = preload("res://world/vaderland_traffic_mesh.gd")
const Entrances = preload("res://world/vaderland_entrances.gd")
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
}
const ROAD_STEP := 12.0
const CITY_ROAD_OFFSET := 0.17
const CITY_PAINT_OFFSET := 0.183
const AIRPORT_LANDING_ROADS := ["Airport landing road", "Airport Landing lay-by"]
const AIRPORT_LANDING_JUNCTION := Rect2(120.0, -607.0, 200.0, 161.0)
const STREET_POLE_CLEARANCE := 0.22
const TRAFFIC_EXCLUDED_KINDS := ["arrivals", "local", "track", "lane", "cycleway", "viaduct"]
const TRAFFIC_LIMIT := 814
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
var _iris_office: IrisOffice
var _iris_exterior: IrisExterior
var _civic_plaza: CivicPlaza
var _airfield_services: AirfieldServices
var _authored_owned: Dictionary = {}
var _authored_routes: Dictionary = {}
var _water_material: ShaderMaterial
var _finished_piers := {}
var _twin_falls: VaderlandTwinFalls
var _terrain: Node3D
var _speedway: CathedralSpeedway
var _traffic_lights: ShaderMaterial
var _facade_material: ShaderMaterial
var _roof_lighting: RoofLighting
var _market_life: MarketLife
var view_camera: Camera3D
var _scenery_tick := -1
var _heights: Array = []
var _grid := 0
var _half := 0.0
var _step := 0.0
var _terrain_cutout := Rect2()
var _lamps := PackedVector3Array()
var _street_lamps: Dictionary = {}
var _traffic: Array[Dictionary] = []
var _vehicles: MultiMesh
var _last_traffic_tick := -1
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
	var steps := _terrain_steps(world.get("runway", {}), cutout)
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
		_build_lantern_course.bind(world),
	])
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
	_build_city_traffic()
	stats["build_ms"] = Time.get_ticks_msec() - started
	for appearance_stats: Dictionary in _city_stats.values():
		for field in ["market_lots", "market_footway_faces", "public_realm", "roof_pad_count",
				"roof_lighting", "traffic_count", "build_ms"]:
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
	_build_streets(streets.get("routes", []), layer, build_shared)
	var replaced := {}
	if detailed_city:
		var cathedral := Cathedral.new()
		if not cathedral.build(world):
			cathedral.free()
			return false
		stats["cathedral"] = cathedral.stats
		layer.add_child(cathedral)
		replaced = _build_surveyed_facades(world, layer)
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
	var facades := FacadeGeometry.build(world, BUILDING_TILE_METRES, _height_at, excluded)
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
		_attach_facade_mesh(mesh, layer)
	var signs: ArrayMesh = facades["signs"]
	if signs != null:
		_attach_facade_mesh(signs, layer)
	var entrances := Entrances.build(world.get("vaderland", {}).get("quarter", {}))
	var entry_mesh: ArrayMesh = entrances["mesh"]
	if entry_mesh != null:
		_attach_facade_mesh(entry_mesh, layer)
		stats["surveyed_entrances"] = entrances["count"]
	stats["architecture_batches"] += meshes.size()
	stats["surveyed_facades"] = facades["stats"]
	return facades["ids"]


func _attach_facade_mesh(mesh: ArrayMesh, layer: Node3D) -> void:
	var instance := MeshInstance3D.new()
	instance.name = mesh.resource_name
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	layer.add_child(instance)


func set_replay_mode(enabled: bool) -> void:
	if is_instance_valid(_vehicles):
		_vehicles.visible_instance_count = 0 if enabled else -1


func set_simulation_time(sim_seconds: float, iris: Variant = null) -> void:
	if _iris_exterior != null and iris is Dictionary and not iris.is_empty():
		_iris_exterior.set_door_state(iris)
	if not is_finite(sim_seconds):
		return
	var scenery_tick := floori(sim_seconds * 60.0)
	if scenery_tick != _scenery_tick:
		if _water_material != null:
			_water_material.set_shader_parameter("scenery_time", sim_seconds)
		if _traffic_lights != null:
			_traffic_lights.set_shader_parameter("scenery_time", sim_seconds)
		if _facade_material != null:
			_facade_material.set_shader_parameter("scenery_clock", sim_seconds)
		if _roof_lighting != null:
			_roof_lighting.set_simulation_time(sim_seconds)
		if _market_life != null:
			_market_life.set_simulation_time(sim_seconds)
		if _twin_falls != null:
			_twin_falls.set_simulation_time(sim_seconds)
		if _iris_office != null:
			_iris_office.set_simulation_time(sim_seconds)
		if _civic_plaza != null:
			_civic_plaza.set_simulation_time(sim_seconds)
		if _airfield_services != null:
			_airfield_services.set_simulation_time(sim_seconds)
		_scenery_tick = scenery_tick
	if _vehicles == null:
		return
	var tick := int(floor(sim_seconds * 15.0))
	if tick == _last_traffic_tick:
		return
	_last_traffic_tick = tick
	for index in range(_traffic.size()):
		var vehicle: Dictionary = _traffic[index]
		var a: Vector2 = vehicle["a"]
		var b: Vector2 = vehicle["b"]
		var progress := fposmod(float(vehicle["phase"]) + sim_seconds * float(vehicle["rate"]), 1.0)
		var xy := a.lerp(b, progress)
		var direction := (b - a).normalized()
		var forward := Vector3(direction.x, 0.0, -direction.y)
		var up := Vector3.UP
		var elevation := 0.0
		if vehicle.has("deck"):
			elevation = float(vehicle["deck"]) + 0.24
		else:
			var side := Vector2(-direction.y, direction.x)
			var front := _height_at(xy + direction * 1.35)
			var rear := _height_at(xy - direction * 1.35)
			var left := _height_at(xy + side * 0.79)
			var right := _height_at(xy - side * 0.79)
			forward.y = (front - rear) / 2.7
			up = forward.cross(Vector3(side.x, (left - right) / 1.58, -side.y)).normalized()
			elevation = _height_at(xy) + CITY_ROAD_OFFSET
		var pose := Transform3D(Basis.looking_at(forward, up),
			Vector3(xy.x, elevation, -xy.y) + up * TrafficVehicle.VEHICLE_ORIGIN_ABOVE_PAVEMENT)
		_vehicles.set_instance_transform(index, pose)


func set_lighting_mode(mode: StringName) -> void:
	if _visual_environment == null:
		return
	_visual_environment.set_lighting_mode(mode)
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
	for material: ShaderMaterial in materials:
		if material.get_shader_parameter("night_amount") != null:
			material.set_shader_parameter("night_amount", night)
		if material.get_shader_parameter("blue_hour") != null:
			material.set_shader_parameter("blue_hour", _visual_environment.is_blue_hour())
		if material.get_shader_parameter("sun_direction") != null:
			material.set_shader_parameter("sun_direction", sunlight)


func get_lighting_state() -> Dictionary:
	return _visual_environment.get_graphics_quality_state() if is_instance_valid(_visual_environment) else {}


func _add_environment(lighting_mode: StringName) -> void:
	_visual_environment = VaderlandEnvironment.new()
	_visual_environment.set_lighting_mode(lighting_mode)
	add_child(_visual_environment)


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
	add_child(concourse)
	stats["terminal_concourse"] = concourse.stats


func _build_iris(world: Dictionary) -> void:
	var exterior := IrisExterior.new()
	if exterior.build(world, _visual_environment.get_night_amount()):
		_iris_exterior = exterior
		add_child(exterior)
		_authored_owned.merge(exterior.owned_ids)
		stats["iris_exterior"] = exterior.stats
	else:
		exterior.free()
	var office := IrisOffice.new()
	office.view_camera = view_camera
	add_child(office)
	if office.build(world):
		_iris_office = office
	else:
		office.free()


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
	var resort_meshes := resort.find_children("*", "MeshInstance3D", true, false)
	for instance: MeshInstance3D in resort_meshes:
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		EastRidgeStationMaterials.apply(instance.mesh)
	stats["alpine_resort_batches"] = resort_meshes.size()
	add_child(resort)
	_twin_falls = VaderlandTwinFalls.new()
	_twin_falls.name = "Surveyed Twin Falls"
	add_child(_twin_falls)
	var draper := func(offset: float) -> CourseRibbon:
		return CourseRibbon.new(_half, _step, _grid - 1, _height_at, offset)
	stats.merge(_twin_falls.build(world, _height_at, draper, _visual_environment.get_night_amount()))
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
		if id != ledge_id and id != access.rock_step_id:
			continue
		# Use the same centre and half extents as the solver's two box contacts.
		var centre := to_scene(obstacle.center)
		var half := Vector3(float(obstacle.half[0]), float(obstacle.half[2]), float(obstacle.half[1]))
		var mesh := Triangles.new()
		_box(mesh, centre, half, Color.from_string(obstacle.color, Color.SLATE_GRAY))
		_attach(mesh, id, rock)
		get_node(id).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_authored_owned[id] = true
		rendered[id] = {"center": obstacle.center, "half": obstacle.half}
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


func _terrain_steps(runway: Dictionary, course_cutout: Rect2) -> Array[Callable]:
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
	return steps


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


func _add_water(world: Dictionary) -> void:
	var harbour: Dictionary = world.get("harbour", {})
	_finished_piers = VaderlandWater.finished_piers(harbour, world.get("vaderland", {}))
	if not harbour.has("origin") or not harbour.has("layout"):
		return
	var origin: Array = harbour["origin"]
	var boundary := PackedVector2Array()
	for chart in harbour["layout"].get("outer", []):
		boundary.append(Vector2(float(origin[0]) + float(chart[0]), float(origin[1]) - float(chart[1])))
	var indices := Geometry2D.triangulate_polygon(boundary)
	if indices.is_empty():
		return
	var water := Triangles.new()
	var height := float(harbour["waterLevelM"])
	for index in range(0, indices.size(), 3):
		var a := boundary[indices[index]]
		var b := boundary[indices[index + 1]]
		var c := boundary[indices[index + 2]]
		if (b - a).cross(c - a) < 0.0:
			var swap := b
			b = c
			c = swap
		water.add(_road_point(a, height, 0.0), _road_point(b, height, 0.0),
			_road_point(c, height, 0.0), Color(0.085, 0.18, 0.24))
	_water_material = VaderlandWater.material(harbour, boundary, _heights, _half,
		_visual_environment.get_night_amount(), _finished_piers)
	_attach(water, "Surveyed coastal water", _water_material)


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
	var height := float(runway["elevation_m"]) + 0.009
	var slab := Triangles.new()
	_add_strip(slab, Vector2(start, centre), Vector2(end, centre), (half_width + shoulder) * 2.0, Color(0.24, 0.26, 0.27), height)
	_add_strip(slab, Vector2(start, centre), Vector2(end, centre), half_width * 2.0, Color(0.16, 0.18, 0.20), height + 0.013)
	var markings := Color(0.87, 0.89, 0.85, 0.0)
	for x in range(int(start + 35.0), int(end - 75.0), 60):
		_add_strip(slab, Vector2(float(x), centre), Vector2(float(x) + 31.0, centre), 0.62, markings, height + 0.026)
	for side in [-1.0, 1.0]:
		var edge := centre + float(side) * (half_width - 0.6)
		_add_strip(slab, Vector2(start + 2.0, edge), Vector2(end - 2.0, edge), 0.30, markings, height + 0.024)
		for x in range(int(start + 10.0), int(end - 5.0), 36):
			_lamps.append(Vector3(float(x), height + 0.18, -(centre + float(side) * (half_width + 0.6))))
	_attach(slab, "Runway 08-26", _surveyed_paving(SurveyedSurfaces.Paving.RUNWAY))


func _street_points(route: Dictionary) -> PackedVector2Array:
	var points := PackedVector2Array()
	for item in route.get("points", []):
		points.append(Vector2(float(item[0]), float(item[1])))
	return points


func _build_streets(routes: Array, layer: Node3D, collect_traffic: bool) -> void:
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
	var ownership := RoadOwnership.new()
	var airport_ownership := RoadOwnership.new(AIRPORT_LANDING_JUNCTION)
	var alignments: Array[PackedVector2Array] = []
	var mitres: Array[PackedVector2Array] = []
	for road_index in surveyed.size():
		var road: Dictionary = surveyed[road_index]
		var points := _street_points(road)
		var joins := _miter_vectors(points) if points.size() >= 2 else PackedVector2Array()
		if road.get("name") in AIRPORT_LANDING_ROADS:
			airport_ownership.add(road_index, road, points, joins, ROAD_STEP)
		else:
			ownership.add(road_index, road, points, joins, ROAD_STEP)
		alignments.append(points)
		mitres.append(joins)
	var roads := Triangles.new()
	var city := CourseRibbon.new(_half, _step, _grid - 1, _height_at, CITY_ROAD_OFFSET)
	var city_paint := CourseRibbon.new(_half, _step, _grid - 1, _height_at, CITY_PAINT_OFFSET)
	var race := CourseRibbon.new(_half, _step, _grid - 1, _height_at, 0.186)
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
		var points := alignments[road_index]
		if points.size() < 2:
			continue
		var default_tint: Color = ROAD_COLORS.get(kind, Color(0.16, 0.18, 0.20))
		var tint := Color.from_string(str(road.get("surface_color", "")), default_tint) if detailed_city else default_tint
		if road.get("name") == "Proving apron" and _authored_routes.has(PROVING_LOOP_ROUTES.approach):
			for index in range(points.size() - 1):
				_add_strip(proving_apron, points[index], points[index + 1], width, tint, INF)
			stats["road_count"] += 1
			continue
		var elevated := road.has("deck_z_m")
		var level := float(road.get("deck_z_m", 0.0)) + 0.24 if elevated else INF
		var urban := kind in STREET_KINDS
		var speedway := kind == "speedway" and detailed_city
		var at_avenue: bool = detailed_city and not elevated and road.get("name") == "Meridian Avenue"
		var draped_landing_access: bool = not elevated and road.get("name") in AIRPORT_LANDING_ROADS
		var bridge_approach := Vector2.INF
		var bridge_tangent := Vector2.ZERO
		if _authored_routes.has(FallsBridge.ROAD):
			if road.get("name") == "Scree pass":
				bridge_approach = points[0]
				bridge_tangent = (points[1] - points[0]).normalized()
			elif road.get("name") == "Canyon climb":
				bridge_approach = points[-1]
				bridge_tangent = (points[-2] - points[-1]).normalized()
		var junction := airport_ownership if draped_landing_access else ownership
		var marks := _road_markings(road, kind, width, urban) if detailed_city else []
		var joins := mitres[road_index] if detailed_city or draped_landing_access else PackedVector2Array()
		var phase := 0.0
		var next_lamp := 8.0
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
				if not detailed_city and not draped_landing_access and not bridge_tie:
					_add_strip(roads, start, end, width, tint, level)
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
				if bridge_tie:
					for corner in corners.size():
						var point := corners[corner]
						var survey := Vector2(point.x, -point.z)
						var distance := absf((survey - bridge_approach).dot(bridge_tangent))
						point.y -= 0.166 * (1.0 - smoothstep(0.0, 18.0, distance))
						corners[corner] = point
				var footprint := _ground_polygon(corners)
				var owned_surface := junction.has(road_index) and junction.covers_footprint(footprint)
				if owned_surface:
					var sheet := avenue if at_avenue else city
					_drape_owned(sheet, junction, road_index, footprint, tint, true)
				else:
					var sheet: Triangles = avenue if at_avenue else (city if draped_landing_access else roads)
					sheet.quad(corners[0], corners[1], corners[2], corners[3], tint)
				var paint: Triangles = avenue_paint if at_avenue else (city_paint if owned_surface or draped_landing_access else roads)
				stats["road_paint_strips"] += _paint_road_piece(paint, corners, marks, width, station, piece_length,
					junction if owned_surface else null, road_index, 0.014 if bridge_tie else 0.055)
			if urban and width >= 12.0:
				while not detailed_city and next_mark <= phase + length:
					var mark_start := a.lerp(b, (next_mark - phase) / length)
					var mark_end := a.lerp(b, minf(1.0, (next_mark - phase + 4.0) / length))
					if draped_landing_access:
						_add_strip(city_paint, mark_start, mark_end, 0.23, median_tint, level, 0.0, airport_ownership, road_index)
					elif not bridge_approach.is_finite() or mark_end.distance_squared_to(bridge_approach) >= 484.0:
						_add_strip(roads, mark_start, mark_end, 0.23, median_tint, level, 0.19)
					next_mark += 11.0
				while next_lamp <= phase + length:
					var pole := a.lerp(b, (next_lamp - phase) / length)
					if absf(pole.x) < 3600.0 and pole.y > 570.0 and pole.y < 4830.0 and _lamps.size() < LAMP_LIMIT:
						var original_floor := float(road.get("deck_z_m", 0.0)) if elevated else _height_at(pole)
						pole += ortho * (width * 0.52)
						if not elevated and ownership.contains_pole(pole, STREET_POLE_CLEARANCE):
							omitted_poles += 1
							next_lamp += 42.0
							continue
						var floor_height := original_floor
						if detailed_city:
							floor_height = level if elevated else _height_at(pole)
							_street_lamps[_lamps.size()] = {
								"base": Vector3(pole.x, floor_height, -pole.y),
								"inward": Vector3(-ortho.x, 0.0, ortho.y),
								"yaw": atan2(b.x - a.x, a.y - b.y),
								"level": level,
								"cool": width >= 40.0 or kind == "boulevard",
								"width": width,
							}
						_lamps.append(Vector3(pole.x, floor_height + 5.4, -pole.y))
					next_lamp += 42.0
				if (collect_traffic and kind not in TRAFFIC_EXCLUDED_KINDS and length >= 28.0
						and absf(a.x) < 3400.0 and a.y > 650.0 and a.y < 4770.0):
					var tangent := (b - a) / length
					_add_traffic(a + tangent * 2.7, b - tangent * 2.7, ortho * (width * 0.24),
						elevated, float(road.get("deck_z_m", 0.0)))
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
	_attach(race, "Night Velocity surveyed running surface", _surveyed_paving(SurveyedSurfaces.Paving.SPEEDWAY), layer)
	stats["speedway_triangles"] = floori(race.points.size() / 3.0)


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
	var elevation := _height_at(xy) + 0.17 if is_inf(level) else level
	return Vector3(xy.x, elevation + extra, -xy.y)


func _add_traffic(a: Vector2, b: Vector2, side: Vector2, elevated: bool, deck: float) -> void:
	for direction in [-1.0, 1.0]:
		if _traffic.size() >= TRAFFIC_LIMIT:
			return
		var offset := side * float(direction)
		var start := a + offset if direction > 0.0 else b + offset
		var end := b + offset if direction > 0.0 else a + offset
		var speed := 8.5 + float(_traffic.size() % 9) * 0.45
		var car: Dictionary = {"a": start, "b": end, "phase": fposmod(float(_traffic.size()) * 0.371, 1.0),
			"rate": speed / start.distance_to(end)}
		if elevated:
			car["deck"] = deck
		_traffic.append(car)


func _build_structures(obstacles: Array, layer: Node3D, build_trees: bool, replaced: Dictionary) -> void:
	var batches: Dictionary = {}
	var pier_finishes := Triangles.new()
	var trees := PackedVector3Array()
	for obstacle in obstacles:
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


func _build_market(market: Dictionary, world_id: String, world_pin: String) -> void:
	var source: Array = market.get("paving", [])
	if not source.is_empty() and MeridianFootways.WORLD_PINS.get(world_id) == world_pin:
		var pavements := CourseRibbon.new(_half, _step, _grid - 1, _height_at, 0.033)
		for index: int in MeridianFootways.RETAINED:
			pavements.drape_triangle(source[index])
		for face: Array in MeridianFootways.CLIPPED:
			pavements.drape_triangle([MeridianFootways.POINTS[face[0]], MeridianFootways.POINTS[face[1]],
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
			var stem := CylinderMesh.new()
			stem.top_radius = 0.065
			stem.bottom_radius = 0.115
			stem.height = 5.2
			stem.radial_segments = 5
			stem.rings = 0
			var metal := StandardMaterial3D.new()
			metal.albedo_color = Color(0.18, 0.21, 0.22)
			metal.roughness = 0.75
			stem.material = metal
			poles = _new_instances(stem, _street_lamps.size(), "Street lighting poles", false, layer)
		var pole_slot := 0
		for index in range(_lamps.size()):
			var p := _lamps[index]
			bulbs.set_instance_transform(index, Transform3D(Basis.IDENTITY, p))
			var centre := p
			var basis := Basis.IDENTITY
			var level := INF
			var cool := false
			var width := 13.0
			if _street_lamps.has(index):
				var fixture: Dictionary = _street_lamps[index]
				var base: Vector3 = fixture["base"]
				width = float(fixture["width"])
				cool = fixture["cool"]
				centre += Vector3(fixture["inward"]) * maxf(2.2, width * 0.22)
				basis = Basis(Vector3.UP, float(fixture["yaw"]))
				level = float(fixture["level"])
				poles.set_instance_transform(pole_slot, Transform3D(Basis.IDENTITY, base + Vector3.UP * 2.6))
				pole_slot += 1
			var pool_size := Vector3(clampf(width * 1.24, 10.0, 24.0), 1.0, 42.0)
			centre.y = _height_at(Vector2(centre.x, -centre.z)) + 0.27 if is_inf(level) else level + 0.35
			bulbs.set_instance_color(index, Color(0.76, 0.85, 1.0) if cool else Color(1.0, 0.56, 0.21))
			pools.set_instance_transform(index, Transform3D(basis * Basis.from_scale(pool_size), centre))
			pools.set_instance_color(index, Color(0.44, 0.50, 0.56) if cool else Color(0.74, 0.38, 0.12))
		stats["lamp_count"] = _lamps.size()
		stats["street_pole_count"] = pole_slot


func _street_light_material(shader: Shader) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("city_light_density", FACADE_TEXTURES.city_light_density)
	material.set_shader_parameter("night_amount", _visual_environment.get_night_amount())
	material.set_shader_parameter("blue_hour", _visual_environment.is_blue_hour())
	return material


func _build_city_traffic() -> void:
	if not _traffic.is_empty():
		var body := TrafficVehicle.build()
		_vehicles = _new_instances(body, _traffic.size(), "Moving visual street traffic", true)
		for index in range(_traffic.size()):
			var hue := fposmod(float(index) * 0.269, 1.0)
			var saturation := 0.23 + float(index % 4) * 0.05
			var value := 0.25 + fposmod(float(index) * 0.739, 0.45)
			_vehicles.set_instance_color(index, Color.from_hsv(hue, saturation, value))
		stats["traffic_count"] = _traffic.size()
		_build_traffic_lights()
		set_simulation_time(0.0)


func _build_traffic_lights() -> void:
	_traffic_lights = ShaderMaterial.new()
	_traffic_lights.shader = TRAFFIC_LIGHT_SHADER
	_traffic_lights.set_shader_parameter("night_amount", _visual_environment.get_night_amount())
	var plane := PlaneMesh.new()
	plane.size = Vector2(2.0, 2.0)
	plane.material = _traffic_lights
	var instances := MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_custom_data = true
	instances.mesh = plane
	instances.instance_count = _traffic.size()
	for index in range(_traffic.size()):
		var route := _traffic[index]
		var a: Vector2 = route["a"]
		var b: Vector2 = route["b"]
		var deck := float(route["deck"]) if route.has("deck") else INF
		var start := _road_point(a, deck, 0.52)
		var finish := _road_point(b, deck, 0.52)
		var span := finish - start
		var basis := Basis(Vector3.UP.cross(span).normalized(), Vector3.UP, span)
		instances.set_instance_transform(index, Transform3D(basis, start))
		instances.set_instance_custom_data(index, Color(float(route["phase"]), float(route["rate"]), 0.0, 0.0))
	var streams := MultiMeshInstance3D.new()
	streams.name = "Meridian headlights and tail lights"
	streams.multimesh = instances
	streams.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(streams)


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
	return SurveyedSurfaces.paving(kind, _storefront_lights, _visual_environment.get_night_amount(), _iris_bollards)


func _attach(batch: Triangles, label: String, material: Material, layer: Node3D = null) -> void:
	if batch.points.is_empty():
		return
	var instance := MeshInstance3D.new()
	instance.name = label
	instance.mesh = batch.make_mesh(material)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(layer if layer != null else self).add_child(instance)
