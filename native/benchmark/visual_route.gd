extends "res://main.gd"
## Opt-in replay through the exported game. No listener, physics session or save files.
## VTX_RENDER_AUDIT must name a separate run directory with production.json and view.json.

const ROUTE := [
	["CityWide", Vector3(0,108.7,-1610), Vector3(0,-0.16,-1), "dusk"],
	["CityNight", Vector3(0,108.7,-1610), Vector3(0,-0.16,-1), "night"],
	["LeftLane", Vector3(-21,26.45,-1685), Vector3(0,-0.046,-1), "dusk"],
	["Junction", Vector3(-27,38.65,-1710), Vector3(-0.42,-0.47,-1), "day"],
	["Runway", Vector3(-2351,3,0), Vector3(1,0,0), "day"],
	["Marina", Vector3(825,26,1325), Vector3(0,-0.16,-1), "dusk"],
	["Highlands", Vector3(0,570,-2780), Vector3(-0.78,-0.105,-1), "day"],
	["Harbour", Vector3(-3190,28,640), Vector3(0,-0.18,-1), "day"],
	["Falls", Vector3(-4320,320,-2700), Vector3(-630,-160,-880), "day"],
	["Gate", Vector3(712,10,1066), Vector3(-46,-1.8,17), "night"],
	["Shore", Vector3(901,10,1204), Vector3(21,-3,1), "day"],
	["Exterior", Vector3.ZERO, Vector3.ZERO, "day"],
	["Cockpit", Vector3.ZERO, Vector3.ZERO, "dusk"],
	["Reed", Vector3(-2110,42,1460), Vector3(31,-29,103), "day"],
	["Sound", Vector3(-1930,11,1060), Vector3(-20,-4,-70), "day"],
	["Skerry", Vector3(-5510,13,3620), Vector3(40,-6,0), "dusk"],
	["Breakers", Vector3(-754,9,2023), Vector3(14,-2,-20), "day"],
	["FallsLip", Vector3(-4755,272,-4310), Vector3(-44,-20,-43), "day"],
	["Plunge", Vector3(-4781,212,-4248), Vector3(-14,15,-100), "day"],
	["Cascades", Vector3(-5100,102,-2850), Vector3(-45,-6,-76), "day"],
	["Proving", Vector3(3625,386,5170), Vector3(505,-70,-264), "day"],
	["ProvingNight", Vector3(3625,386,5170), Vector3(505,-70,-264), "night"],
	["Entry", Vector3(3580,168,4922), Vector3(1,0.29,0), "dusk"],
	["Grand", Vector3(4002,203,4300), Vector3(116,-18,-119.5), "dusk"],
	["Compact", Vector3(4044,173,4067), Vector3(54,-9,-55), "night"],
	["Climb", Vector3(-1260,34,0), Vector3(1,0.055,0.09), "day"],
	["Tower", Vector3(-75,48,70), Vector3(83,-36,225), "dusk"],
	["Hangars", Vector3(-18,6,-45), Vector3(103,0,0), "day"],
	["NightATC", Vector3(-75,48,70), Vector3(83,-36,225), "night"],
	["Approach", Vector3(-3860,2.1,0), Vector3(1,0.015,0), "dusk"],
	["Skyline", Vector3(-340,80,-1510), Vector3(0.1,0.13,-1), "day"],
	["CloudLight", Vector3(-340,80,-1510), Vector3(0.1,0.13,-1), "dusk"],
	["ClearSky", Vector3(-340,80,-1510), Vector3(0.1,0.13,-1), "day", "Clear"],
	["MistSky", Vector3(-340,80,-1510), Vector3(0.1,0.13,-1), "day", "Mist"],
	["GreySky", Vector3(-340,80,-1510), Vector3(0.1,0.13,-1), "day", "Overcast"],
	["DistrictNight", Vector3(-340,80,-1510), Vector3(0.1,0.13,-1), "night"],
	["Raymond", Vector3(116.78,91.67,231.08), Vector3(-0.78,-0.30,1.55), "day"],
	["Iris", Vector3(923,18,325), Vector3(127,0,0), "dusk"],
	["Arthur", Vector3(1018.25,4.70,326.2), Vector3(-1.83,-0.638,-2.39), "day"],
	["Tumble", Vector3(993.4,6.385,319.4333), Vector3(-3.9,-0.61,-0.29), "day"],
	["Reciprocal", Vector3(3860,2.1,0), Vector3(-1,0.015,0), "day"],
	["Above", Vector3(-660,2440,180), Vector3(0.65,-0.7,-0.6), "day"],
	["Grass", Vector3(-2050,0.67,-63), Vector3(0.89,-0.19,-0.36), "day"],
	["Verge", Vector3(-3150,1.03,-20.8), Vector3(1,-0.08,0.05), "day"],
	["GrassWide", Vector3(-1950,33,-155), Vector3(1,-0.35,0.08), "day"],
	["Operations", Vector3(-14,32,96), Vector3(64,-23,49), "dusk"],
	["ServicesWest", Vector3(-255,51,35), Vector3(106,-34,68), "day"],
	["ServicesEast", Vector3(240,47,29), Vector3(-110,-31,60), "dusk"],
	["ServiceTower", Vector3(172,49,-35), Vector3(-70,-18,-76), "day"],
	["ApronNorth", Vector3(-207,92,-5), Vector3(152,-79,-96), "night"],
	["Perimeter", Vector3(-1542,70,-592), Vector3(-24,-45,-171), "day"],
	["HangarPass", Vector3(8,9,-31), Vector3(87,-2,-20), "dusk"],
	["Arrivals", Vector3(-22,17,483), Vector3(22,-6,-178), "day"],
	["Airside", Vector3(-540,147,-230), Vector3(535,-120,335), "day"],
]

class Playback extends "res://runtime/bridge.gd":
	func accepts_controls() -> bool:
		return false

	func has_fresh_snapshot() -> bool:
		return true

const GRADED := "99188c1472f474e035d9fd827375f0aece8afb07d9e60ba1fb30184de93bd491"
const ORIGINAL_Z := {"CityWide": 23.70, "CityNight": 23.70, "LeftLane": 24.45, "Junction": 24.65}
var _directory: String
var _receipt: FileAccess
var _surface: Viewport


func _ready() -> void:
	set_process(false)
	set_process_input(false)
	set_process_unhandled_input(false)
	_directory = OS.get_environment("VTX_RENDER_AUDIT")
	if not _directory.is_absolute_path() or not FileAccess.file_exists(_directory.path_join("view.json")):
		get_tree().quit(2)
		return
	_receipt = FileAccess.open(_directory.path_join("graphics.jsonl"), FileAccess.WRITE)
	world_data = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("production.json")))
	latest = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("view.json")))
	if world_data.get("displayed_world_sha256") not in [GRADED, "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c"]:
		get_tree().quit(3)
		return
	bridge.free()
	bridge = Playback.new()
	bridge.select_scenario("meridian" if world_data.displayed_world_sha256 == GRADED else "standard")
	bridge.last_view = latest
	add_child(bridge)
	bridge.set_process(false)
	add_child(world)
	var saved := GraphicsSettings.load_settings()
	if OS.get_environment("VTX_AUDIT_OUTPUT") == "profile":
		GraphicsSettings.DisplayOutput.startup(get_window(), saved.output)
	world.detailed_city = saved.detailed_city
	expanded_cockpit = saved.expanded_cockpit
	scene_quality = saved.quality
	world.view_camera = camera
	world_ready = world.build(world_data, true, &"day")
	add_child(camera)
	camera.fov = 48.0
	camera.far = WORLD_CAMERA_FAR
	camera.near = 0.15
	camera.current = true
	add_child(aircraft)
	aircraft.update_from_view(latest, 0.0)
	flight_ready = aircraft.pose_ready and aircraft.articulation_ready
	if not world_ready or not flight_ready:
		push_error("Invalid world or recorded airframe")
		get_tree().quit(4)
		return
	create_hud()
	_surface = flight_render_viewport()
	_surface.disable_3d = false
	cockpit_workspace.configure(world_data, bridge.scenario)
	on_graphics_appearance_applied(saved.detailed_city, saved.expanded_cockpit)
	apply_scene_quality(scene_quality)
	update_road_hud()
	refresh_flight_controls()
	status.text = "Flight replay · graphics check"
	graphics_panel._probe.enabled = true
	RenderingServer.viewport_set_measure_render_time(_surface.get_viewport_rid(), true)
	_run_route.call_deferred()


func _record(values: Dictionary) -> void:
	_receipt.store_line(JSON.stringify(values))
	_receipt.flush()


func _inventory(label: String) -> void:
	var env: Environment = _surface.find_world_3d().environment
	var sun: DirectionalLight3D = world._visual_environment._sun
	var settings := graphics_panel.effective_settings()
	settings.merge({
		"exe": OS.get_executable_path(), "engine": Engine.get_version_info().string,
		"phase": label, "scene": world.get_lighting_state(), "camera": camera.global_position,
		"env_path": str(world._visual_environment.get_path()), "tone": env.tonemap_mode,
		"sky": env.sky.sky_material.shader.resource_path, "radiance": env.sky.radiance_size,
		"sun_energy": sun.light_energy, "ambient": env.ambient_light_energy, "fog": env.fog_density,
		"shadow": sun.shadow_enabled, "shadow_m": sun.directional_shadow_max_distance,
		"ssao": env.ssao_enabled, "ssil": env.ssil_enabled, "ssr": env.ssr_enabled,
		"lod_threshold": _surface.mesh_lod_threshold, "taa": _surface.use_taa,
		"light_count": world.find_children("*","OmniLight3D",true,false).size(),
		"probe_count": world.find_children("*","ReflectionProbe",true,false).size(),
		"driver_info": RenderingServer.get_video_adapter_api_version(),
		"surface": str(_surface.get_path()), "settings": GraphicsSettings.load_settings(),
		"declared": ProjectSettings.get_setting("rendering/rendering_device/driver.windows"),
		"measured": graphics_panel._probe.snapshot(), "stats": world.stats if label == "startup" else {},
		"ambient_sky":env.ambient_light_sky_contribution, "ambient_color":str(env.ambient_light_color),
		"sun_color":str(sun.light_color),"key_axis":str(sun.global_basis.z),
		"sky_angle":rad_to_deg(acos(clampf(sun.global_basis.z.dot(camera.global_basis.z),-1.,1.))),
		"ssao_radius":env.ssao_radius, "ssao_intensity":env.ssao_intensity,"ssil_intensity":env.ssil_intensity,
		"volume":env.volumetric_fog_enabled,"volume_density":env.volumetric_fog_density,
		"anisotropy_fog":env.volumetric_fog_anisotropy,"volume_tint":str(env.volumetric_fog_albedo),
		"lut_enabled":env.adjustment_enabled and env.adjustment_color_correction!=null,
		"glow_threshold": env.glow_hdr_threshold, "ssr_steps": env.ssr_max_steps,
		"sun_shadow_splits": sun.directional_shadow_mode, "vsync_setting": DisplayServer.window_get_vsync_mode(),
		"camera_fov": camera.fov, "viewport_size": _surface.size
	})
	_record(settings)


func _graded_camera(point: Vector3, label: String) -> Vector3:
	if world_data.displayed_world_sha256 == GRADED and ORIGINAL_Z.has(label):
		point.y += world.terrain_height_at(point) - float(ORIGINAL_Z[label])
	return point


func _pose(item: Array, t: float) -> void:
	var label: String = item[0]
	aircraft.set_cockpit_cutaway(label == "Cockpit")
	if label == "Cockpit":
		aircraft.aim_cockpit(camera, t * 0.35, 0.0)
	elif label == "Exterior":
		var target: Vector3 = aircraft.camera_tracking_point()
		camera.position = target + Vector3(-17.0, 3.2, -5.0).rotated(Vector3.UP, t * TAU)
		camera.look_at(target)
	else:
		var start: Vector3 = _graded_camera(item[1], label)
		var aim: Vector3 = item[2]
		var path := Vector3(0,0,-110) if label.begins_with("City") else Vector3(0,0,-15)
		if label == "Climb":
			path = Vector3(300, 28, 0)
		elif label == "Approach":
			path = Vector3(190, 1, 0)
		elif label in ["Skyline", "DistrictNight", "Tower", "NightATC"]:
			path = Vector3(38, 6, -35)
		elif label == "Iris":
			path = Vector3(40, 0, 0)
		elif label.begins_with("Proving"):
			path = Vector3(90,12,62)
		elif label == "Entry":
			path = Vector3(315,0,0)
		elif label == "Breakers":
			path = Vector3(-6,0,-8)
		elif label in ["Highlands","Falls"]:
			path = Vector3(240,0,-350)
		camera.position = start + path * t
		camera.look_at(camera.position + aim)
	var seconds := (3.5 if label == "Arthur" else 20.0) + t * 3.0
	world.set_simulation_time(4.5 + t * 4.0 if label == "Tumble" else seconds)
	if label in ["Arthur", "Tumble"]:
		world.set_arthur_tumbling(label == "Tumble")
		var office: Dictionary = world.arthur_view()
		if not office.is_empty():
			camera.position = office.eye
			camera.look_at(office.aim, Vector3.UP)


func _propulsion_pass(film: bool) -> void:
	var original := latest
	var shots := ["idle", "vector", "liftoff", "pitchup", "cruise", "transition", "hover", "descent"]
	if film:
		shots = ["sequence_vector", "sequence_boost", "sequence_transition", "sequence_hover"]
		DirAccess.make_dir_recursive_absolute(_directory.path_join("effects"))
	var number := 0
	for clip: String in shots:
		var file := _directory.path_join(clip + ".json")
		if not FileAccess.file_exists(file):
			push_error("Missing recorded flight segment " + clip)
			get_tree().quit(5)
			return
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(file))
		var frames: Array = data if film else [data]
		world.set_lighting_mode(&"dusk" if clip in ["sequence_vector","descent","vector","sequence_hover"] else &"day")
		aircraft.set_cockpit_cutaway(false)
		aircraft.pose_ready = false
		aircraft._trails.clear()
		world.clear_ground_forces()
		if nvidia:
			nvidia.api.reset_dlss_history()
		for index in frames.size():
			latest = frames[index].duplicate()
			# Replay in simulated seconds irrespective of the live pilot's chosen clock.
			latest.time_scale = 1.0
			var steps := 3 if film else 22
			var dt := 0.0175 if film else 0.0
			for subframe in steps:
				aircraft.update_from_view(latest, dt)
				var offset := Vector3(-5.3,1.63,5.5)
				if "hover" in clip or clip == "descent":
					offset = Vector3(-3.7,0.48,5.8)
				elif "boost" in clip or clip == "cruise":
					offset = Vector3(-9,3.1,4.2)
				elif "vector" in clip:
					offset = Vector3(-5.6,1.35,4.6)
				elif "transition" in clip:
					offset = Vector3(-5.9,2.1,-8.3)
				var origin: Vector3 = aircraft.global_position
				camera.global_position = origin + offset
				camera.look_at(origin + Vector3(-0.8,0.5,0))
				world.set_simulation_time(20.0 + float(number) * dt)
				world.apply_ground_forces(latest, aircraft, dt)
				update_road_hud()
				if index == 0 and subframe == 0:
					for warm in 16:
						await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				if film:
					_surface.get_texture().get_image().save_jpg(_directory.path_join("effects/%04d.jpg" % number), 0.96)
					number += 1
		_inventory(clip)
		_surface.get_texture().get_image().save_png(_directory.path_join(clip + ".png"))
	latest = original
	aircraft.pose_ready = false
	aircraft._trails.clear()
	aircraft.update_from_view(latest, 0.0)
	world.clear_ground_forces()
	update_road_hud()


func _harpie_pass(film: bool) -> void:
	# Real native-session packets exported by the direct pilot test. This
	# benchmark owns only a display actor and never issues a flight command.
	var path := _directory.path_join("harpie_views.json")
	var frames: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not frames is Array or frames.size() != 250:
		push_error("Missing 25 Hz Harpie recording")
		get_tree().quit(9)
		return
	var actor := RoadAirVehicle.new()
	if not actor.setup("harpie", road_asset_root()):
		actor.free()
		get_tree().quit(9)
		return
	var motion := preload("res://flight/pose_playback.gd").new()
	var original := latest
	var previous_family := live_vehicle_family
	var previous_actor: Node3D = aircraft
	var previous_departure := cockpit_workspace.mission_panel.departure_draft()
	var was_visible: bool = aircraft.visible
	aircraft.hide()
	aircraft.get_parent().add_child(actor)
	aircraft = actor
	live_vehicle_family = "harpie"
	pilot.set_vehicle_family(live_vehicle_family)
	var panel := cockpit_workspace.mission_panel
	panel.set_family(live_vehicle_family)
	panel.set_release_sites(frames[0].release_sites)
	panel.restore_departure(frames[0].departure, frames[0].departure_heading_deg)
	var shots := {0: "Skids", 45: "Release", 110: "Dive", 200: "Bank"}
	if film:
		DirAccess.make_dir_recursive_absolute(_directory.path_join("harpie_frames"))
	for index: int in frames.size():
		if not film and not shots.has(index):
			continue
		latest = frames[index]
		var stamp := float(latest.rendering_truth.t_s)
		var expected := 20.0 + index * 0.04 if index < 175 else 54.0 + (index - 175) * 0.04
		if absf(stamp - expected) > 0.00001 or latest.get("vehicle_family") != "harpie":
			push_error("Invalid Harpie frame")
			get_tree().quit(9)
			return
		var cut: bool = index in [0, 175] or not film
		if cut:
			world.set_lighting_mode(&"day" if index < 175 else &"dusk")
			motion.reset()
			if nvidia:
				nvidia.api.reset_dlss_history()
		bridge.last_view = latest
		for sub in (2 if film else 1):
			var dt := 0.0 if cut and sub == 0 else 0.02
			actor.update_from_view(latest, dt)
			if not actor.pose_ready:
				push_error("Unverified Harpie frame")
				get_tree().quit(9)
				return
			motion.present(actor, latest, dt)
			if sub == 0:
				update_confirmed_vehicle_banner(live_vehicle_family, latest)
				refresh_flight_controls()
				update_road_hud()
				if road_vehicle_identity.text != RoadVehicleSelector.VEHICLES.harpie \
						or road_vehicle_selector._current.get_selected_metadata() != live_vehicle_family \
						or panel.departure_draft().start != latest.departure:
					push_error("Replay HUD disagrees with the recorded flight")
					get_tree().quit(9)
					return
			var centre := actor.global_position + actor.global_basis.z * 0.84
			var offset := Vector3(1.95, 1.45, 4.25).lerp(Vector3(-4.05, 1.95, 2.55), smoothstep(22.6, 24.9, stamp))
			if index >= 175:
				offset = Vector3(-4.6, 1.0, -0.45)
			camera.global_position = centre + offset
			camera.look_at(centre)
			world.set_simulation_time(stamp + sub * 0.02)
			if cut and sub == 0:
				for warm in 22:
					await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			if film:
				_surface.get_texture().get_image().save_jpg(_directory.path_join("harpie_frames/%04d.jpg" % (index * 2 + sub)), 0.96)
		if shots.has(index):
			_inventory(shots[index])
			_surface.get_texture().get_image().save_png(_directory.path_join(shots[index] + ".png"))
	aircraft = previous_actor
	actor.free()
	aircraft.visible = was_visible
	live_vehicle_family = previous_family
	pilot.set_vehicle_family(previous_family)
	panel.set_family(previous_family)
	panel.restore_departure(previous_departure.start, previous_departure.heading_deg)
	latest = original
	bridge.last_view = original
	update_confirmed_vehicle_banner(previous_family, latest)
	refresh_flight_controls()
	update_road_hud()


# Auditable camera pairs, using the release survey and production lighting.
const DISTRICTS := {
	"HighDescent": [Vector3(80,422,304), Vector3(-74,-376,-105)],
	"Waterline": [Vector3(865,4.4,1234), Vector3(111,10,-74)],
	"Perimeter": [Vector3(178,26,-75), Vector3(-98,-9,40)],
	"SoundDivide": [Vector3(-2520,318,5160),Vector3(2400,-195,9100)],
	"SoundVista": [Vector3(-1000,4500,0),Vector3(1200,-3460,13800)],
	"WorkshopWest": [Vector3(3906,141,3926),Vector3(0,0,-35)],
	"WorkshopEast": [Vector3(4162,151,3953),Vector3(0,-1,-56)],
	"HighHorizon": [Vector3(-1400,4500,5860), Vector3(1190,-3400,-7670)],
	"MergeGallery": [Vector3(3502,147.8,4350), Vector3(82,-3,0)],
	"MergeWest": [Vector3(2753,151.8,4368), Vector3(115,-6,-17)],
	"MergeNorth": [Vector3(0,65,-350), Vector3(0,-64.61,-177)],
	"Kiln": [Vector3(2480,81.4,-996), Vector3(50,-64.85,26)],
	"NorthernGate": [Vector3(-336,118.64,-4459), Vector3(-95,-50.17,-22)],
	"LowerGarden": [Vector3(-1190,87,-580), Vector3(20,-82.9,-61)],
	"Aggregate": [Vector3(-21,0,-1685), Vector3(0,-1.65,-4)],
	"WestArch": [Vector3(936,3,346), Vector3(39,12,-11)],
	"WestDrive": [Vector3(956,31,334), Vector3(10,1,-5)],
	"WestHead": [Vector3(925,16,325), Vector3(68,0,0)],
	"EastArch": [Vector3(1072,18,325), Vector3(-41,0,0)],
	"EastVerge": [Vector3(2225,102.06,2411.31), Vector3(-9.4,-1.49,6.72)],
	"CutScree": [Vector3(-6926.33, 498.99, -4365.58), Vector3(9.59, 6.77, -16.4)],
	"CutCanyon": [Vector3(-4284.68, 133.2, -3380.63), Vector3(3.7, 3.34, 18.64)],
	"CutWest": [Vector3(-4613.58, 46.97, -1052.44), Vector3(-18.52, 3.94, -4.24)],
	"CutGallery": [Vector3(4174.79, 149.13, 4317.96), Vector3(16.12, -0.22, 10.05)],
	"BayDrift": [Vector3(-1328, 102, 2096), Vector3(768, -95, -576)],
	"HighDrift": [Vector3(-3200, 852, -6400), Vector3(-960, -158, 0)],
	"LowerDrift": [Vector3(-5360, 445, -1600), Vector3(960, -281, 0)],
	"Sheltered": [Vector3(5472, 725, -3584), Vector3(768, -180, -576)],
	"Scree": [Vector3(-6948.34, 495.47, -4327.97), Vector3(31.6, 10.29, -54.01)],
	"Canyon": [Vector3(-4294.33, 131.31, -3429.19), Vector3(13.35, 5.23, 67.2)],
	"EastRise": [Vector3(4419.29, 176.44, -3077.34), Vector3(-45.94, 7.31, 64.24)],
	"LampBank": [Vector3(4139.21, 149.4, 4295.78), Vector3(51.7, -0.49, 32.23)],
	"CoastCut": [Vector3(-4552.68, 48.77, -1038.51), Vector3(-79.42, 2.14, -18.17)],
	"ShoreGrit": [Vector3(213.867, 1.94, 505.36), Vector3(-4.4, -0.25, 6.72)],
	"Still": [Vector3(-349.227, 0.86, 328.626), Vector3(10, -0.6, 8)],
	"Exposure": [Vector3(1020.315, 28.59, 983.387), Vector3(-10, -0.5, 9)],
	"SouthWind": [Vector3(-1262.226, 42.91, 3278.811), Vector3(12, -0.34, 3)],
	"RidgeCloud": [Vector3(-6560, 2171, -6320), Vector3(110, -22, 268)],
	"RidgeLee": [Vector3(-6640, 2024, -6560), Vector3(155, 20, 211)],
	"LiftClose": [Vector3(4610, 313, -1902), Vector3(-10, -3, -31)],
	"BaseLodge": [Vector3(3931, 85, -782), Vector3(-15, 0, -26)],
	"UpperLodge": [Vector3(6233, 494, -3650), Vector3(7, -2, -31)],
	"GalleryCover": [Vector3(3538, 157, 4315), Vector3(-90, -7, 21)],
	"WardKick": [Vector3(-1063, 49.05, -4251), Vector3(19, -2, -1)],
	"WaterRamp": [Vector3(-405, 10.9, 1814), Vector3(1, -3, -26)],
	"Overlook": [Vector3(-289, 28.7, 1858), Vector3(-11, -5, 34)],
	"BeaconCliff": [Vector3(-443, 14.2, 1815), Vector3(26, -1, 34)],
	"TrailJump": [Vector3(-260, 13.35, 2090), Vector3(-8, -1, 24)],
	"Room": [Vector3(68.5, 41.9, -2379.39), Vector3(10, 0.21, -1.4)],
	"Orrery": [Vector3(73.2, 42.25, -2378.5), Vector3(4.5, 0.5, 2.45)],
	"Inbound": [Vector3(4112, 146, 4034), Vector3(-1, 1, -63)],
	"RacePole": [Vector3(37, 25.3, -1570), Vector3(7, 1, -33)],
	"Vesper": [Vector3(-87.6, 163.4, -2055.8), Vector3(-18.96, -4.9, -23.28)],
	"Benches": [Vector3(-246.3, 40.48, -2349.6), Vector3(-9.3, 1.27, -16.7)],
	"Bore": [Vector3(2930, 145.5, 4352.75), Vector3(200, 0, 0)],
	"BoreEntry": [Vector3(2851, 145.75, 4353), Vector3(100, 1, -3)],
	"EastVault": [Vector3(3540, 152, 4390), Vector3(-66, -3, -44)],
	"Hall": [Vector3(6, 2.5, 377), Vector3(-14, 2, -64)],
	"Pickup": [Vector3(28, 2.5, 412), Vector3(-42, 3, -24)],
	"Control": [Vector3(116.78, 91.67, 231.08), Vector3(-0.78, -0.3, 1.55)],
	"WorkBay": [Vector3(99, 2, -39), Vector3(-32, 1.5, 9)],
	"IrisExterior": [Vector3(946, 15, 380), Vector3(39, -2, -40)],
	"Records": [Vector3(1001, 12, 341), Vector3(3, -0.2, 4)],
	"Market": [Vector3(22.1, 38.65, -2219), Vector3(12.033, 1.53, -11.118)],
	"Foundry": [Vector3(8.944, 41.975, -2373.326), Vector3(10.943, 0.724, -1.12)],
	"Parallax": [Vector3(59.3, 41.8, -2363.7), Vector3(12.699, 1.55, -16.081)],
	"Crest": [Vector3(-182, 41.6, -2287), Vector3(-28, 4, -55)],
	"Garden": [Vector3(-200, 37.7, -2195), Vector3(3, 2, -20)],
	"WestWard": [Vector3(-1090, 151, -3990), Vector3(85, -23, -296)],
	"Crown": [Vector3(-965, 163, -4576), Vector3(112, -39, -90)],
	"HarbourSteps": [Vector3(924, 12.5, 1143), Vector3(24, 1.5, 12)],
	"MarinaHall": [Vector3(985, 24, 1160), Vector3(32, 2.4, 11.5)],
	"MarinaLounge": [Vector3(1008, 23.9, 1171.5), Vector3(14, 1.6, 2.5)],
	"Landing": [Vector3(162, 12, 558), Vector3(-32, 0, -21)],
	"Fingers": [Vector3(154, 9.1, 681), Vector3(21, -1.3, -38)],
	"Launch": [Vector3(838, 9.1, 1215), Vector3(-19, -1.2, 18)],
	"Facade": [Vector3(-75, 48, 70), Vector3(83, -36, 225)],
	"HangarGround": [Vector3(24, 1.8, -42), Vector3(61, 3.5, -3)],
	"Entrance": [Vector3(-22, 5, 433), Vector3(22, 5, -100)],
	"Apron": [Vector3(-259, 2, 69), Vector3(53, 6, 18)],
	"Concourse": [Vector3(31, 3.2, 402), Vector3(-30, 2, -45)],
	"Atc": [Vector3(7, 66, 121), Vector3(109, 9, 114)],
	"IrisDoor": [Vector3(923, 6, 325), Vector3(127, 4, 0)],
	"Meridian": [Vector3(0, 108.7, -1610), Vector3(0, -0.16, -1)],
	"Street": [Vector3(-21, 26.45, -1685), Vector3(0, -0.046, -1)],
	"Cathedral": [Vector3(4002, 203, 4300), Vector3(116, -18, -119.5)],
	"Mountain": [Vector3(0, 570, -2780), Vector3(-0.78, -0.105, -1)],
	"IrisWide": [Vector3(913, 48, 403), Vector3(127, -27, -80)],
	"Bayfront": [Vector3(825, 26, 1325), Vector3(0, -0.16, -1)],
	"Islands": [Vector3(-5510, 13, 3620), Vector3(40, -6, 0)],
	"Turbine": [Vector3(-4781, 212, -4248), Vector3(-14, 15, -100)],
	"CourtStreet": [Vector3(32, 41, -2354), Vector3(24, 3, -12)],
	"AirsideWide": [Vector3(-540, 147, -230), Vector3(535, -120, 335)],
	"GateEntry": [Vector3(3580, 168, 4922), Vector3(1, 0.29, 0)],
	"Trial": [Vector3(3625, 386, 5170), Vector3(505, -70, -264)],
	"Services": [Vector3(-255, 51, 35), Vector3(106, -34, 68)],
	"Landside": [Vector3(-14, 32, 96), Vector3(64, -23, 49)],
	"Dispatch": [Vector3(172, 49, -35), Vector3(-70, -18, -76)],
	"RidgeLodge": [Vector3(3920, 88, -762), Vector3(0, -1, -48)],
	"RidgeLift": [Vector3(4585, 320, -1895), Vector3(15, -9, -38)],
	"Workshop": [Vector3(3940, 141, 3934), Vector3(2, 0.7, -40)],
	"LanternControl": [Vector3(4116, 147, 3940), Vector3(46, 1, -43)],
	"Terrace": [Vector3(4120, 145, 3938), Vector3(-9, 2, 33)],
	"SoundBridge": [Vector3(-2150, 32, 2018), Vector3(-61, -12, 22)],
	"CrownBridge": [Vector3(6008, 191, -1529), Vector3(-15, -14, -70)],
	"Speedway": [Vector3(5315.56, 139, 3720), Vector3(0, 0, 50)],
	"FallsBridge": [Vector3(-5180, 189, -3120), Vector3(16, -9, -80)],
	"Yard": [Vector3(1045, 33, -2548), Vector3(22, 0, 0)],
	"Velocity": [Vector3(27, 27, -1534), Vector3(20, 1, -63)],
}


func _district_pass() -> void:
	var requested := OS.get_environment("VTX_AUDIT_DISTRICTS").split(",", false)
	for site in requested:
		if not DISTRICTS.has(site):
			push_error("Unknown district " + site)
			get_tree().quit(10)
			return
		var coords: Array = DISTRICTS[site]
		for mode: String in ["day", "dusk"]:
			var label := site + "-" + mode
			var point: Vector3 = coords[0]
			if site == "Aggregate":
				point.y = world.terrain_height_at(point) + 1.5
			elif site == "Street":
				point = _graded_camera(point, "LeftLane")
			elif site == "Meridian":
				point = _graded_camera(point, "CityWide")
			world.set_lighting_mode(mode)
			_pose([label, point, coords[1], mode], 0.0)
			if nvidia:
				nvidia.api.reset_dlss_history()
			for settle in 22:
				await RenderingServer.frame_post_draw
			_inventory(label)
			_record({"district":label,"axis":str(camera.global_basis),"stamp":Time.get_unix_time_from_system()})
			if _surface.get_texture().get_image().save_png(_directory.path_join(label + ".png")) != OK:
				get_tree().quit(10)
				return


# The recording is made by stepping the packaged A10-D solver at 400 Hz and
# sampling every eighth tick. Stills and timed segments use identical poses.
func _recorded_pose(frame: Dictionary, dt: float) -> void:
	latest = frame
	bridge.last_view = latest
	aircraft.update_from_view(latest, dt)
	aircraft.aim_cockpit(camera, 0.0, 0.0)
	world.set_simulation_time(latest.scenery_time_s,latest.get("iris",{}))
	world.apply_ground_forces(latest, aircraft, dt)
	update_road_hud()


func _travel_pass(pictures: bool) -> void:
	var original := latest
	var frames = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("track.json")))
	if not frames is Array or frames.size() != 1251:
		get_tree().quit(11)
		return
	for i in frames.size():
		if frames[i].get("vehicle_family") != "phantom" or absf(frames[i].scenery_time_s - (20.0 + 0.02 * i)) > 0.0001:
			get_tree().quit(11)
			return
	aircraft.set_cockpit_cutaway(true)
	for mode: String in ["day", "dusk"]:
		world.set_lighting_mode(mode)
		for segment in [["Drive", 150, 600, 548], ["Flight", 850, 400, 1020]]:
			var label: String = segment[0] + "-" + mode
			var first: int = segment[3] if pictures else segment[1]
			var duration: int = segment[2] * 20000
			aircraft.pose_ready = false
			aircraft._trails.clear()
			world.clear_ground_forces()
			if nvidia:
				nvidia.api.reset_dlss_history()
			_recorded_pose(frames[first], 0.0)
			if not aircraft.pose_ready:
				get_tree().quit(12)
				return
			for settle in 32:
				await RenderingServer.frame_post_draw
			_inventory(label)
			if pictures:
				if _surface.get_texture().get_image().save_png(_directory.path_join(label + ".png")) != OK:
					get_tree().quit(10)
					return
				continue
			var samples := []
			var rid := _surface.get_viewport_rid()
			var clock_start := Time.get_unix_time_from_system()
			var start := Time.get_ticks_usec()
			var previous := start
			var last_index := first
			while previous - start < duration:
				var index := first + floori(float(previous - start) / 20000.0)
				_recorded_pose(frames[index], (index - last_index) * 0.02)
				last_index = index
				await RenderingServer.frame_post_draw
				var now := Time.get_ticks_usec()
				samples.append([(now-previous)*0.001, RenderingServer.viewport_get_measured_render_time_cpu(rid),
					RenderingServer.viewport_get_measured_render_time_gpu(rid),
					_surface.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)])
				previous = now
			_record({"clock_start": clock_start, "clock_end": Time.get_unix_time_from_system(),
				"pass": "travel", "view": label, "draw_cpu_gpu_calls": samples,
				"first": first, "last": last_index, "end_pose": camera.global_position})
	latest = original
	bridge.last_view = latest
	aircraft.pose_ready = false
	aircraft.set_cockpit_cutaway(false)
	aircraft.update_from_view(latest, 0.0)
	update_road_hud()


# Compare the reviewed and formed meshes with an identical seat, field of
# view, terrain, production lighting, and exposure. No simulator writes.
# Read exactly one scene-linear frame on demand. Attachment is restricted
# to the isolated route. Synchronisation and file IO stay outside timing.
class SceneMeter extends CompositorEffect:
	var guard := Mutex.new()
	var armed := false
	var raw := PackedByteArray()
	var fmt := -1
	var size := Vector2i.ZERO

	func _init() -> void:
		effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
		access_resolved_color = true

	func _render_callback(_stage: int, data: RenderData) -> void:
		guard.lock()
		if armed:
			var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
			var rd := RenderingServer.get_rendering_device()
			var color := buffers.get_color_layer(0)
			var info := rd.texture_get_format(color)
			fmt = info.format
			size = Vector2i(info.width,info.height)
			raw = _read_scene(rd,color)
			armed = false
		guard.unlock()

	# The main color target cannot be transfer-read directly on Forward+.
	# Sample it into our own buffer without binding the target for writes.
	func _read_scene(rd: RenderingDevice,color: RID) -> PackedByteArray:
		var code := RDShaderSource.new()
		code.source_compute = """#version 450
layout(local_size_x=16,local_size_y=16) in;
layout(set=0,binding=0) uniform sampler2D src;
layout(std430,set=0,binding=1) writeonly buffer Copy { uvec2 pixels[]; };
void main() {
	ivec2 sz = textureSize(src,0);
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(p,sz))) return;
	vec4 c = texelFetch(src,p,0);
	pixels[p.x+p.y*sz.x] = uvec2(packHalf2x16(c.rg),packHalf2x16(c.ba));
}"""
		var spirv := rd.shader_compile_spirv_from_source(code)
		if not spirv.compile_error_compute.is_empty():
			push_error(spirv.compile_error_compute)
			return PackedByteArray()
		var shader := rd.shader_create_from_spirv(spirv)
		var pipeline := rd.compute_pipeline_create(shader)
		var storage := rd.storage_buffer_create(size.x*size.y*8)
		var sampler := rd.sampler_create(RDSamplerState.new())
		var src := RDUniform.new()
		src.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		src.binding = 0
		src.add_id(sampler)
		src.add_id(color)
		var dst := RDUniform.new()
		dst.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		dst.binding = 1
		dst.add_id(storage)
		var bindings := rd.uniform_set_create([src,dst],shader,0)
		var bytes := PackedByteArray()
		if bindings.is_valid():
			var list := rd.compute_list_begin()
			rd.compute_list_bind_compute_pipeline(list,pipeline)
			rd.compute_list_bind_uniform_set(list,bindings,0)
			rd.compute_list_dispatch(list,ceili(size.x/16.),ceili(size.y/16.),1)
			rd.compute_list_end()
			bytes = rd.buffer_get_data(storage)
			rd.free_rid(bindings)
		for handle: RID in [sampler,storage,pipeline,shader]:
			rd.free_rid(handle)
		return bytes

	func request() -> void:
		guard.lock()
		raw = PackedByteArray()
		armed = true
		guard.unlock()

	func ready() -> bool:
		guard.lock()
		var done := not armed
		guard.unlock()
		return done

var _meter: SceneMeter

func _meter_site(label: String) -> void:
	var env: Environment = _surface.find_world_3d().environment
	var rid := _surface.get_viewport_rid()
	var ssr := env.ssr_enabled
	var fog := env.volumetric_fog_enabled
	var lamps := {}
	for lamp: Light3D in world.find_children("*","Light3D",true,false):
		if lamp is SpotLight3D:
			lamps[lamp] = lamp.light_volumetric_fog_energy
	for test: String in ["lit","repeat","no-ssr","no-cones","no-volume"]:
		if (not fog and test in ["no-cones","no-volume"]) or (not ssr and test=="no-ssr"):
			continue
		env.ssr_enabled = ssr and test!="no-ssr"
		env.volumetric_fog_enabled = fog and test!="no-volume"
		for lamp: Light3D in lamps:
			lamp.light_volumetric_fog_energy = 0.0 if test=="no-cones" else lamps[lamp]
		if nvidia:
			nvidia.api.reset_dlss_history()
		for i in 48:
			await RenderingServer.frame_post_draw
		var times := []
		for i in (128 if test=="lit" else 16):
			await RenderingServer.frame_post_draw
			times.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		var key := label+"-"+test
		if test != "lit":
			_surface.get_texture().get_image().save_png(_directory.path_join(key+".png"))
		_meter.request()
		for retry in 12:
			await RenderingServer.frame_post_draw
			if _meter.ready():
				break
		var linear := _meter.ready() and _meter.fmt == RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT and _meter.raw.size()==3840*2160*8
		if linear:
			var file := FileAccess.open(_directory.path_join(key+".rgba16f"), FileAccess.WRITE)
			file.store_buffer(_meter.raw)
			file.close()
		_record({"pass":"photometry","label":key,"linear":linear,"format":_meter.fmt,
			"size":str(_meter.size),"bytes":_meter.raw.size(),"gpu_ms":times,"ssr":env.ssr_enabled,
			"volumetric":env.volumetric_fog_enabled, "spot_count":lamps.size()})
	env.ssr_enabled = ssr
	env.volumetric_fog_enabled = fog
	for lamp: Light3D in lamps:
		lamp.light_volumetric_fog_energy = lamps[lamp]

# The district is the surveyed Meridian world. Check the actual props in situ
# without loading the detached skyline study or creating parallel architecture.
func _asset_review(sites: bool) -> bool:
	if world_data.displayed_world_sha256 != GRADED:
		return false
	var was_visible: bool = aircraft.visible
	var overlay: bool = nvidia.visible if nvidia else false
	if nvidia:
		nvidia.visible = false
	aircraft.visible = false
	var success := false
	if sites:
		success = await _dispatch_pass()
	else:
		const CargoInventory := preload("res://benchmark/cargo_inventory.gd")
		success = await CargoInventory.run(world,camera,_surface,_directory)
	aircraft.visible = was_visible
	if nvidia:
		nvidia.visible = overlay
	return success


func _dispatch_pass() -> bool:
	const FRAMES := {
		"Pier":[Vector3(785.7,9.45,1243.9),Vector3(783.17,8.44,1241.5),43.],
		"Tower":[Vector3(102.,1.55,252.5),Vector3(104.2,.27,249.71),44.],
		"Quarry":[Vector3(4150.,138.45,3875.8),Vector3(4152.32,137.37,3878.71),46.],
		"Freight":[Vector3(-116.5,1.6,-75.5),Vector3(-113.84,.28,-77.2),47.],
		"Dispatch":[Vector3(35.,25.8,-99.),Vector3(38.,24.3,-101.),42.],
		"Step":[Vector3(-97.,9.5,-98.),Vector3(-99.,8.35,-100.),40.],
		"North":[Vector3(111.,1.2,-79.),Vector3(109.,.32,-82.),42.],
		"Boulevard":[Vector3(-21.,26.45,-1685.),Vector3(-17.,30.,-1735.),50.],
		"Market":[Vector3(0.,108.7,-1610.),Vector3(0.,80.,-1790.),43.],
	}
	var survey: Dictionary = world.stats.get("ovb_dispatch",{})
	_record({"loaded_freight":survey})
	if survey.get("count")!=27 or survey.get("parts")!=342:
		return false
	var lens := camera.fov
	var prior_camera := camera.global_transform
	var clip := camera.near
	var lighting := world.get_lighting_state()
	camera.near = .075
	for mode: String in ["day","dusk"]:
		world.set_lighting_mode(mode)
		world.set_simulation_time(20.)
		for site: String in FRAMES:
			var pose: Array = FRAMES[site]
			var label := "site-"+site+"-"+mode
			camera.fov = pose[2]
			var eye: Vector3 = pose[0]
			match site:
				"Boulevard": eye = _graded_camera(eye,"LeftLane")
				"Market": eye = _graded_camera(eye,"CityWide")
			camera.global_position = eye
			camera.look_at(eye + (pose[1] as Vector3) - (pose[0] as Vector3))
			if nvidia:
				nvidia.api.reset_dlss_history()
			for settle in 44:
				await RenderingServer.frame_post_draw
			_inventory(label)
			var frame := _surface.get_texture().get_image()
			if frame.get_size()!=Vector2i(3840,2160) or frame.save_png(_directory.path_join(label+".png"))!=OK:
				return false
			_record({"shot":label,"basis":str(camera.global_basis),"seat":false,
				"pixel_size":str(frame.get_size()),"eye":str(camera.global_position)})
	camera.global_transform = prior_camera
	camera.near = clip
	camera.fov = lens
	world.set_lighting_mode(StringName(lighting.lighting_mode))
	return true


func _freight_pass() -> bool:
	const Freight := preload("res://benchmark/freight_review.gd")
	if world_data.displayed_world_sha256 != GRADED:
		return false
	var original_pose: Transform3D = aircraft.global_transform
	var original_lens := camera.fov
	var original_camera := camera.global_transform
	var original_clip := camera.near
	var original_state := world.get_lighting_state()
	# The comparison meshes temporarily own the same 72 terrain triangles.
	if is_instance_valid(_freight):
		_freight.restore()
		_freight.hide()
	var revision := OS.get_environment("VTX_R01_REVISION")
	if "meter" in OS.get_environment("VTX_AUDIT_PASSES").split(","):
		_meter = SceneMeter.new()
		preload("res://graphics/render_size_probe.gd").attach(camera,_meter)
	camera.near = .075
	if nvidia:
		nvidia.visible = false
	aircraft._update_booster_exhausts({})
	aircraft._wheel_wash.clear()
	aircraft._trails.clear()
	for key in ["prior","formed"]:
		if not revision.is_empty() and revision != key:
			continue
		var model := Freight.new()
		var source := _directory.path_join(key)
		if not model.read_model(source,key == "formed" or OS.get_environment("VTX_R01_EARTH") == "yes"):
			model.free()
			return false
		world.add_child(model)
		if not model.seat(world._terrain):
			model.restore()
			model.free()
			return false
		world.set_simulation_time(20.0)
		_record({"area": "R01","revision":key,"triangles":model.triangles,
			"sha256":FileAccess.get_sha256(source.path_join("surfaces.bin")),
			"placement":str(Freight.FRAME),"original_state":original_state})
		if "audit" in OS.get_environment("VTX_AUDIT_PASSES"):
			var inventory := preload("res://benchmark/world_inventory.gd").new()
			if not inventory.snapshot(model,_directory.path_join("inventory-"+key+".json")):
				return false
		for mode: String in ["day","dusk"]:
			world.set_lighting_mode(mode)
			model.light(mode == "dusk")
			for site: String in Freight.SITES:
				if _meter and site not in ["Approach","Underpass"]:
					continue
				var label: String = key + "-" + site + "-" + mode
				var cockpit := site in ["Cabin","Driver"]
				aircraft.set_cockpit_cutaway(cockpit)
				# Poses belong to the scale study, never to a running mission.
				var position_m := Vector3(0.,10.1255,12.)
				var turn := PI*.5
				var eye := Vector3(31.,1.8,-1.9)
				var look := Vector3(13.,5.02,-7.42)
				camera.fov = 42.
				match site:
					"Approach":
						eye = Vector3(27.,23.6,54.)
						look = Vector3(0.,8.3,3.6)
						camera.fov = 31.5
					"Cargo":
						eye = Vector3(1.55,8.74,13.38)
						look = Vector3(0.,7.86,12.)
						camera.fov = 32.
					"GalleryLeft","GalleryRight":
						eye = Vector3(-20.,10.25,4.0 if site=="GalleryLeft" else 2.6)
						look = Vector3(-14.10,10.25,-4.5)
						camera.fov = 31.
					"Toe":
						eye = Vector3(-39.,2.07,-7.58)
						look = Vector3(-21.,3.44,-13.72)
						camera.fov = 49.
					"Join":
						eye = Vector3(29.85,3.49,-4.61)
						look = Vector3(19.14,4.45,-13.)
						camera.fov = 47.
					"Underpass":
						eye = Vector3(19.,1.53,-6.88)
						look = Vector3(5.,2.18,-8.45)
						camera.fov = 51.
					"Cabin":
						position_m = Vector3(1.6,12.65,36.)
						camera.fov = 51.
					"Driver":
						position_m = Vector3(-28.,.26,-7.5)
						turn = 0.
						camera.fov = 53.
				aircraft.global_transform = Freight.FRAME * Transform3D(
					Basis(Vector3.UP,turn) * Basis(Vector3.RIGHT,Vector3.FORWARD,Vector3.UP),position_m)
				if cockpit:
					if not aircraft.aim_cockpit(camera,0.,-.083 if site == "Cabin" else .052):
						return false
				else:
					camera.position = Freight.FRAME * eye
					camera.look_at(Freight.FRAME * look)
				if nvidia:
					nvidia.api.reset_dlss_history()
				for settle in 44:
					await RenderingServer.frame_post_draw
				_inventory(label)
				var picture := _surface.get_texture().get_image()
				if picture.get_size() != Vector2i(3840,2160) or picture.save_png(_directory.path_join(label+".png")) != OK:
					return false
				_record({"shot":label,"basis":str(camera.global_basis),"seat":cockpit,
					"pixel_size":str(picture.get_size()),"local_eye":str(Freight.FRAME.affine_inverse()*camera.global_position)})
				if _meter:
					await _meter_site(label)
		if key=="formed" and OS.get_environment("VTX_R01_STUDY")=="yes":
			if not await _crossing_study(model,Freight.FRAME):
				return false
		model.restore()
		model.free()
	aircraft.set_cockpit_cutaway(false)
	aircraft.global_transform = original_pose
	if nvidia:
		nvidia.visible = true
	aircraft.update_from_view(latest,0.)
	camera.global_transform = original_camera
	camera.near = original_clip
	camera.fov = original_lens
	world.set_lighting_mode(&"day")
	if is_instance_valid(_freight):
		if not _freight.seat(world._terrain):
			return false
		_freight.show()
	return revision in ["","prior","formed"]


# Visual coordinates only. The axes are independent charts of the two sides,
# so no arbitrary distance between layers has to be baked into the study.
func _crossing_study(model: Node3D, frame: Transform3D) -> bool:
	if not nvidia or not aircraft.pose_ready:
		return false
	var veil := CanvasLayer.new()
	veil.layer = 3
	add_child(veil)
	var lens := ColorRect.new()
	veil.add_child(lens)
	lens.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	lens.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var optics := ShaderMaterial.new()
	optics.shader = preload("res://benchmark/crossing_study.gdshader")
	lens.material = optics
	var label := Label.new()
	veil.add_child(label)
	label.position = Vector2(74,63)
	label.add_theme_font_size_override("font_size",31)
	label.add_theme_color_override("font_color",Color("#f2f4fb"))
	label.add_theme_color_override("font_shadow_color", Color.BLACK)
	label.add_theme_constant_override("shadow_offset_x",2)
	label.add_theme_constant_override("shadow_offset_y",2)
	world.set_lighting_mode(&"dusk")
	model.light(true)
	aircraft.set_cockpit_cutaway(true)
	camera.fov = 56.
	var trace: ImageTexture
	var fixed := Basis(Vector3.UP,PI*.5)*Basis(Vector3.RIGHT,Vector3.FORWARD,Vector3.UP)
	var travel := Vector3(0.,0.,1.)
	var span := model.get_node("Segmented edge slabs") as MeshInstance3D
	if not span:
		veil.free()
		return false
	var pad := span.get_aabb()
	var eye := Vector3(0.,pad.end.y+5.6,pad.end.z+15.2)
	for k in ["Surface","Deflection","Echo","Underside"]:
		var lower: bool = k in ["Echo","Underside"]
		# Transform observer and airframe together into the local rendering
		# chart. Rotate neither in the observer frame. This is a view cut.
		var layer_to_observer := Basis(travel,PI if lower else 0.)
		var in_chart := layer_to_observer.inverse()*fixed
		aircraft.global_transform = frame * Transform3D(in_chart,eye)
		if not aircraft.aim_cockpit(camera,0.,0.):
			veil.free()
			return false
		var centre3 := frame*(eye+Vector3(0.,1.,-15.))
		var screen_centre := camera.unproject_position(centre3)/Vector2(_surface.size)
		optics.set_shader_parameter("centre",screen_centre)
		optics.set_shader_parameter("radius",.117 if k=="Deflection" else .0)
		optics.set_shader_parameter("echo",1. if k=="Echo" else 0.)
		lens.visible = k in ["Deflection","Echo"]
		label.text = "VTX    /    VISUAL STUDY        •        "+k.to_upper()+"        /        LOCAL DOWN   "+("↑" if lower else "↓")
		nvidia.api.reset_dlss_history()
		for j in 28:
			await RenderingServer.frame_post_draw
		var image := _surface.get_texture().get_image()
		if k == "Surface":
			trace = ImageTexture.create_from_image(image)
			optics.set_shader_parameter("previous_view",trace)
		var shot: String = "study-"+k
		_inventory(shot)
		_record({"study":k,"solver_transition":false,"vehicle_in_observer_frame":str(layer_to_observer*in_chart),
			"local_down":str(layer_to_observer*Vector3.DOWN)})
		if image.save_png(_directory.path_join(shot+".png")) != OK:
			veil.free()
			return false
		if k == "Echo":
			# A presentation fade only, measured in frames, never simulation time.
			for j in 24:
				optics.set_shader_parameter("echo",1.-smoothstep(0.,23.,float(j)))
				await RenderingServer.frame_post_draw
	veil.free()
	return true


# Exactly 25 seconds, every other 50 Hz solver observation. Image readback
# stalls the renderer. Use the separate travel pass for pacing measurements.
# The landscape reel is a survey camera, separate from the physics replay.
# Follow actual route samples end to end, with the supported deck over the gorge.
func _canyon_curve() -> Curve3D:
	var streets: Dictionary = world_data.vaderland
	var path := Curve3D.new()
	path.bake_interval = 1.
	var bridge := -INF
	for span in streets.spans:
		if span.name=="Falls bridge":
			bridge = span.top_m
	if not is_finite(bridge):
		return null
	for road_name in ["Canyon climb","Falls bridge","Scree pass"]:
		var points := []
		for road in streets.routes:
			if road.name==road_name:
				points = road.points.duplicate()
				break
		if points.is_empty():
			return null
		if road_name=="Falls bridge":
			points.reverse()
		for pair in points:
			var p := Vector3(pair[0],0.,-pair[1])
			p.y = bridge if road_name=="Falls bridge" else world.terrain_height_at(p)
			if path.point_count > 0:
				var gap := p.distance_to(path.get_point_position(path.point_count-1))
				if gap < .1:
					continue
				if gap > 16.:
					return null
			path.add_point(p)
	return path


class FrameWriter:
	var pending: Array[int] = []
	var failed := false

	func save(image: Image, path: String) -> void:
		if image.save_jpg(path,.94)!=OK:
			failed = true

	func frame(image: Image, path: String) -> void:
		if image.get_size()!=Vector2i(3840,2160):
			failed = true
			return
		if pending.size()>=4:
			WorkerThreadPool.wait_for_task_completion(pending.pop_front())
		pending.append(WorkerThreadPool.add_task(save.bind(image,path)))

	func finish() -> bool:
		for task in pending:
			WorkerThreadPool.wait_for_task_completion(task)
		pending.clear()
		return not failed


func _canyon_reel() -> bool:
	var path := _canyon_curve()
	if not path or path.get_baked_length()<3350. or not nvidia:
		return false
	var saved := camera.global_transform
	var writer := FrameWriter.new()
	nvidia.visible = false
	aircraft.visible = false
	camera.fov = 57.
	for mode: String in ["day","dusk"]:
		var folder := _directory.path_join("canyon-"+mode)
		if DirAccess.make_dir_recursive_absolute(folder)!=OK:
			return false
		world.set_lighting_mode(mode)
		nvidia.api.reset_dlss_history()
		for i in 525:
			var t := float(i)/25.
			var station := 1265.+t*91.5
			var level := smoothstep(1750.,2060.,station)*(1.-smoothstep(2300.,2680.,station))
			var eye := path.sample_baked(station,true)
			var ahead := path.sample_baked(station+43.,true)
			var mid := path.sample_baked(station+17.,true)
			# Smooth the eye over adjacent samples. Keep the horizon level.
			var mean := .25*(path.sample_baked(station-13.) + path.sample_baked(station+13.))+.5*eye
			eye.y = maxf(eye.y,mean.y)
			camera.position = eye+Vector3.UP*(4.85+14.*level)
			camera.look_at(mid.lerp(ahead,.75)+Vector3.UP*(3.+7.*level))
			world.set_simulation_time(18.+t)
			if i == 0:
				for warm in 35:
					await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			if i%50==0 or i==524:
				_inventory("Canyon-"+mode+"-"+str(i))
			writer.frame(_surface.get_texture().get_image(),folder.path_join("%04d.jpg"%i))
		if not writer.finish():
			return false
	camera.global_transform = saved
	camera.fov = 48.
	nvidia.visible = true
	aircraft.visible = true
	return true


func _journey(mode: String) -> bool:
	var frames = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("track.json")))
	if not frames is Array or frames.size() != 1251 or not nvidia:
		return false
	var folder := _directory.path_join("journey-"+mode)
	var writer := FrameWriter.new()
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	var original := latest
	nvidia.visible = false
	world.set_lighting_mode(mode)
	aircraft.set_cockpit_cutaway(true)
	aircraft.pose_ready = false
	aircraft._trails.clear()
	world.clear_ground_forces()
	camera.fov = 53.
	_recorded_pose(frames[0],0.)
	nvidia.api.reset_dlss_history()
	for j in 28:
		await RenderingServer.frame_post_draw
	for i in range(0,1250,2):
		for j in range(maxi(0,i-1),i+1):
			if frames[j].get("vehicle_family") != "phantom" or absf(frames[j].scenery_time_s-(20.+.02*j))>.0001:
				return false
			_recorded_pose(frames[j],.02)
		await RenderingServer.frame_post_draw
		if i%100==0 or i==1248:
			_inventory("journey-"+str(i))
		var image := _surface.get_texture().get_image()
		writer.frame(image,folder.path_join("%04d.jpg" % (i/2)))
	if not writer.finish():
		return false
	latest = original
	bridge.last_view = latest
	nvidia.visible = true
	aircraft.pose_ready = false
	aircraft.set_cockpit_cutaway(false)
	aircraft.update_from_view(latest,0.)
	camera.fov = 48.
	update_road_hud()
	return true


# Read the solver stream without changing its rate or replacing its aircraft.
# A test plan selects the excerpt, AA mode and light exposure. All settings
# remain inside this disposable opt-in process. Never write a user profile.
func _crossings() -> bool:
	var cases = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("crossings.json")))
	if not cases is Array or cases.is_empty() or not nvidia:
		return false
	var original := latest
	var previous := camera.global_transform
	var near_before := camera.near
	var previous_fov := camera.fov
	var saved := GraphicsSettings.load_settings()
	aircraft.set_cockpit_cutaway(true)
	camera.near = .1
	camera.fov = 48.
	for test: Dictionary in cases:
		var label := str(test.name)
		var source := str(test.source)
		if not label.is_valid_identifier() or not source.is_valid_identifier():
			return false
		var frames = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join(source+".json")))
		if not frames is Array or frames.is_empty() or frames.size()>2500:
			return false
		var start := int(test.start)
		var end := int(test.end)
		if start < 0 or end >= frames.size() or end <= start:
			return false
		var inspection := bool(test.get("inspection",false))
		aircraft.set_cockpit_cutaway(not inspection)
		var cfg := saved.duplicate()
		cfg.dlss = int(test.aa)
		cfg.frame_generation = false
		cfg.light_motion_percent = int(test.blur)
		graphics_panel._apply_runtime(cfg)
		world.set_lighting_mode(StringName(test.light))
		aircraft.pose_ready = false
		aircraft._trails.clear()
		world.clear_ground_forces()
		var folder := _directory.path_join(label)
		if DirAccess.make_dir_recursive_absolute(folder) != OK:
			return false
		var writer := FrameWriter.new()
		var first := maxi(0,start-20)
		for i in range(first,end+1):
			var frame: Dictionary = frames[i]
			if frame.vehicle_family != "phantom" or absf(frame.scenery_time_s-frames[0].scenery_time_s-.02*i)>.0001:
				return false
			_recorded_pose(frame,0. if i==first else .02)
			if not aircraft.pose_ready or not aircraft.aim_cockpit(camera,0.,0.):
				return false
			if inspection:
				# Fixed optical inspection of the actual door and aircraft recording.
				camera.position = Vector3(914,16,330)
				camera.look_at(Vector3(968.45,18,325))
			if i == first:
				nvidia.api.reset_dlss_history()
				for j in 96:
					await RenderingServer.frame_post_draw
				_inventory(label+"-ready")
			if (i-start)%2 != 0:
				continue
			await RenderingServer.frame_post_draw
			if i < start:
				continue
			var number := (i-start)/2
			if number%30==0 or i>=end-1:
				_record({"crossing":label,"index":i,"image":number,"camera":camera.position,"basis":camera.basis,
					"iris":frame.get("iris",{}),"time_s":frame.scenery_time_s,"blur":camera.get_meta("vtx_light_motion",-1.),
					"light_pass":world._light_motion.visible,"dlss":nvidia.api.get_dlss_status()})
			if test.get("movie",false):
				writer.frame(_surface.get_texture().get_image(),folder.path_join("%04d.jpg"%number))
			if float(i) in test.markers:
				if _surface.get_texture().get_image().save_png(folder.path_join("still-%04d.png"%i))!=OK:
					return false
		if not writer.finish():
			return false
		_inventory(label+"-done")
	graphics_panel._apply_runtime(saved)
	aircraft.set_cockpit_cutaway(false)
	aircraft.pose_ready = false
	camera.near = near_before
	camera.fov = previous_fov
	camera.global_transform = previous
	latest = original
	bridge.last_view = latest
	aircraft.update_from_view(latest,0.)
	world.clear_ground_forces()
	world.set_simulation_time(latest.scenery_time_s,latest.get("iris",{}))
	update_road_hud()
	return true


# The renderer batches coastal water and foam with transparent geometry.
# Alternate on/off windows in the isolated viewer to measure the incremental
# cost. This is a paired estimate, never an exclusive pass timestamp.
func _coast_cost() -> bool:
	var sea := world.get_node_or_null("Surveyed coastal water") as MeshInstance3D
	var foam := world.get_node_or_null("Tidal wash") as MeshInstance3D
	if sea == null or foam == null or not sea.visible or not foam.visible:
		return false
	var site := "Landing"
	var point: Array = DISTRICTS[site]
	var rid := _surface.get_viewport_rid()
	for mode: String in ["day","dusk"]:
		world.set_lighting_mode(mode)
		_pose([site,point[0],point[1],mode],0.0)
		for enabled: bool in [true,false,false,true,false,true,true,false]:
			sea.visible = enabled
			foam.visible = enabled
			if nvidia:
				nvidia.api.reset_dlss_history()
			for settle in 36:
				await RenderingServer.frame_post_draw
			var samples := []
			for i in 96:
				await RenderingServer.frame_post_draw
				samples.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
			_record({"pass":"sea-ab","view":site+"-"+mode,"water":enabled,"gpu_ms":samples})
	sea.visible = true
	foam.visible = true
	return true


func _run_route() -> void:
	var tasks := OS.get_environment("VTX_AUDIT_PASSES").split(",", false)
	for i in 48:
		await RenderingServer.frame_post_draw
	_inventory("startup")
	for pass_name in tasks:
		world.set_conditions(&"Scattered")
		if pass_name == "audit":
			for mode in ["day","dusk"]:
				world.set_lighting_mode(mode)
				await RenderingServer.frame_post_draw
				var inventory := preload("res://benchmark/world_inventory.gd").new()
				if not inventory.snapshot(self,_directory.path_join("inventory-"+mode+".json")):
					get_tree().quit(16)
					return
		elif pass_name == "meter":
			continue
		elif pass_name == "coast_cost":
			if not await _coast_cost():
				get_tree().quit(17)
				return
		elif pass_name == "crossings":
			if not await _crossings():
				get_tree().quit(15)
				return
		elif pass_name == "journey":
			if not await _journey("day") or not await _journey("dusk"):
				get_tree().quit(14)
				return
		elif pass_name == "canyon":
			if not await _canyon_reel():
				get_tree().quit(14)
				return
		elif pass_name in ["dispatch","cargokit"]:
			if not await _asset_review(pass_name == "dispatch"):
				push_error("Asset review requires pinned sources, graded terrain and 4K output.")
				get_tree().quit(16)
				return
		elif pass_name == "freight":
			if not await _freight_pass():
				push_error("R01 requires the paired geometry, graded terrain and native 4K output.")
				get_tree().quit(13)
				return
		elif pass_name == "districts":
			await _district_pass()
		elif pass_name in ["travel", "cabin"]:
			await _travel_pass(pass_name == "cabin")
		elif pass_name == "outer_sites":
			var original := latest
			var previous_mode := camera_mode
			latest = latest.duplicate(true)
			latest.active = false
			latest.paused = false
			update_road_hud()
			for side: String in ["west", "east"]:
				var index := 7 if side == "west" else 8
				if not is_instance_valid(_district_views) or _district_views.item_count < 9 or _district_views.is_item_disabled(index):
					get_tree().quit(8)
					return
				_district_views.item_selected.emit(index)
				if not _bases.has(side) or camera_mode != FREE_CAMERA:
					get_tree().quit(8)
					return
				var centre: Vector3 = _bases[side]
				for i in 28:
					await RenderingServer.frame_post_draw
				_surface.get_texture().get_image().save_png(_directory.path_join(side + "_mission.png"))
				for local in [false,true]:
					var label := side + ("_fort" if local else "_location")
					camera.global_position = centre + (Vector3(66,52,87) if local else Vector3(145,365,584))
					camera.look_at(centre + Vector3.UP * (6.0 if local else 0.0))
					world.set_lighting_mode(&"day")
					world.set_simulation_time(20.0)
					for i in 28:
						await RenderingServer.frame_post_draw
					_inventory(label)
					_surface.get_texture().get_image().save_png(_directory.path_join(label + ".png"))
			set_camera_mode(previous_mode)
			latest = original
			update_road_hud()
			if not world.has_node("Outer_west") or not world.has_node("Outer_east"):
				get_tree().quit(8)
				return
		elif pass_name in ["harpie", "harpie_motion"]:
			await _harpie_pass(pass_name == "harpie_motion")
		elif pass_name in ["propulsion", "propulsion_motion"]:
			await _propulsion_pass(pass_name == "propulsion_motion")
		elif pass_name == "lights":
			var lights := world.find_child("Meridian street irradiance", true, false) as Node3D
			if not lights:
				get_tree().quit(6)
				return
			world.set_lighting_mode(&"night")
			var spot: Vector3 = _graded_camera(Vector3(-21,26.45,-1685), "LeftLane")
			camera.position = spot + Vector3(0,6,0)
			camera.look_at(camera.position + Vector3(-0.55,-0.56,-1.0))
			var previous := lights.visible
			for active in [false, true]:
				lights.visible = active
				for i in 36:
					await RenderingServer.frame_post_draw
				var label := "LampsOn" if active else "LampsOff"
				_inventory(label)
				_surface.get_texture().get_image().save_png(_directory.path_join(label + ".png"))
			lights.visible = previous
		elif pass_name in ["stills", "coast", "density", "airport", "atmosphere", "people", "flightcheck", "airfield_check"]:
			var first := {"coast": 13, "airport": 25, "atmosphere": 30, "people": 36, "flightcheck": 40, "airfield_check": 42}
			var last := {"airport": 30, "atmosphere": 36, "people": 40, "flightcheck": 42, "airfield_check": ROUTE.size()}
			for item in ROUTE.slice(first.get(pass_name, 0), last.get(pass_name, 25)):
				if pass_name == "density" and item[0] not in ["CityWide", "LeftLane", "Cockpit", "Shore", "Exterior", "Highlands"]:
					continue
				world.set_conditions(item[4] if item.size() > 4 else &"Scattered")
				world.set_lighting_mode(item[3])
				_pose(item, 0.0)
				for i in 24:
					await RenderingServer.frame_post_draw
				_inventory(item[0])
				_surface.get_texture().get_image().save_png(_directory.path_join(item[0] + ".png"))
				if item[0] in ["Exterior", "Cockpit", "CityWide"]:
					get_viewport().get_texture().get_image().save_png(_directory.path_join(item[0] + "-HUD.png"))
		elif pass_name in ["motion", "coastal_motion", "departure_motion"]:
			var subdir := "frames" if pass_name == "motion" else "coast_frames"
			DirAccess.make_dir_recursive_absolute(_directory.path_join(subdir))
			var number := 0
			var indices := [0,2,5,6,11,12] if pass_name == "motion" else [13,14,16,17,20,21,22,23,24]
			if pass_name == "departure_motion":
				indices = [29,25,26,28,30,35,37,38,39]
			for index in indices:
				var item: Array = ROUTE[index]
				world.set_lighting_mode(item[3])
				_pose(item, 0.0)
				for i in 14:
					await RenderingServer.frame_post_draw
				for i in 48:
					_pose(item, float(i)/48.0)
					await RenderingServer.frame_post_draw
					_surface.get_texture().get_image().save_jpg(_directory.path_join(subdir + "/%04d.jpg" % number), 0.94)
					number += 1
		elif pass_name == "departure":
			for index in [29,25,26,28,30,35]:
				await _sample(ROUTE[index], pass_name)
		elif pass_name in ["dlaa", "quality_dlss", "fg_check", "fg_native"] and nvidia:
			var rtx := GraphicsSettings.load_settings()
			rtx.dlss = 1 if pass_name in ["dlaa", "fg_native"] else 2
			rtx.frame_generation = pass_name in ["fg_check", "fg_native"]
			graphics_panel._apply_runtime(rtx)
			for i in 140:
				await RenderingServer.frame_post_draw
			_inventory(pass_name)
			await _sample(ROUTE[2], pass_name)
		elif GraphicsSettings.QUALITY_PRESETS.has(pass_name) or pass_name == "saved":
			var settings := GraphicsSettings.load_settings()
			if pass_name != "saved":
				settings.merge(GraphicsSettings.QUALITY_PRESETS[pass_name], true)
				settings.quality = pass_name
				settings.dlss = 0
				settings.frame_generation = false
				settings.scale_method = "bilinear"
			graphics_panel._apply_runtime(settings)
			for index in [0,2,5,6,11,12]:
				await _sample(ROUTE[index], pass_name)
	_inventory("end")
	_receipt.close()
	print("VTX visual route complete")
	get_tree().quit(0)


func _sample(item: Array, preset: String) -> void:
	world.set_lighting_mode(item[3])
	_pose(item, 0.0)
	for i in 40:
		await RenderingServer.frame_post_draw
	_inventory(preset + "-" + str(item[0]))
	var samples := []
	var clock_start := Time.get_unix_time_from_system()
	var rid := _surface.get_viewport_rid()
	var start := Time.get_ticks_usec()
	var previous := start
	var duration := 3000000
	while previous - start < duration:
		_pose(item, float(previous - start) / duration)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		samples.append([(now-previous)*0.001, RenderingServer.viewport_get_measured_render_time_cpu(rid),
			RenderingServer.viewport_get_measured_render_time_gpu(rid),
			_surface.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)])
		previous = now
	_record({"clock_start": clock_start, "clock_end": Time.get_unix_time_from_system(), "pass": preset, "view": item[0], "draw_cpu_gpu_calls": samples})
