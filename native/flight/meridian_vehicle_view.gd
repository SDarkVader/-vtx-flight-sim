extends Node3D
## Original Habilis and NV-001 skins. Every moving node uses the same packet
## as the mounted camera. The public actor basis follows Road's +X forward, +Z up.

const ENU := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
# Vehicle-frame metres, +X forward and +Z up. The NV-001 rider looks
# from the inner face of vis_rider_visor (centre x=.380, half-depth=.035).
const RIDER_EYE := Vector3(.345, 0., 1.18)
const CRADLE_EYE := Vector3(.04, 0., .14) # MJCF cockpit_eye_site
const SPECS := {
	"habilis": ["hull_outer", 18, "habilis/assets/vtx_habilis/finish/js_habilis_r01_finish.glb",
		"79cbc508a6991d559a1550399d7327c3cb07b8b901faaa78d9f40b76182948e0",
		"e857c4696e955ce3544649f61e4daf19dbe73d770b09e2ca63223218b8e93f73",
		"f4c7ccc873781e54536fb28e87b45aab12fb9441"],
	"nevaldi-nv001": ["chassis", 6, "nevaldi/public/assets/nevaldi-nv001-visual.glb",
		"c9de779c7b319071bb6561f7874cebe194fd6b09914a3f9eff5e06118a783821",
		"2c69747ac9fee79fe5ce75e7fe2689d718af3900c1629cd6b8075a438d8a6742",
		"76b89aaa7ad2e091c0e5b073141e60af1467e5b3"],
}

var articulation_ready := false
var _stand: Node3D
var pose_ready := false
var asset_sha256 := ""
var family := ""
var _model: Node3D
var _sparks: CPUParticles3D
var _last_scrape := -1
var _bindings: Array[Dictionary] = []
var _eye := Transform3D.IDENTITY
var _cradle: MeshInstance3D
var _cabin: Node3D
var _in_cockpit := false


static func valid_identity(selected: String, rig: Dictionary) -> bool:
	if not SPECS.has(selected):
		return false
	var spec: Array = SPECS[selected]
	return rig.get("root") == spec[0] and rig.get("rest") is Dictionary and rig.rest.size() == spec[1] \
		and rig.get("skin") == spec[2] and rig.get("glb_sha256") == spec[3] \
		and rig.get("model_xml_sha256") == spec[4] and rig.get("commit") == spec[5]


static func _pose(data: Variant) -> Variant:
	if not data is Array or data.size() != 2 or not data[0] is Array or data[0].size() != 3 \
			or not data[1] is Array or data[1].size() != 4:
		return null
	for axis: Array in data:
		for value: Variant in axis:
			if not (value is float or value is int) or not is_finite(value):
				return null
	var p: Array = data[0]
	var q: Array = data[1]
	var rotation := Quaternion(q[1], q[2], q[3], q[0])
	if not rotation.is_normalized():
		return null
	return Transform3D(ENU * Basis(rotation.normalized()), ENU * Vector3(p[0], p[1], p[2]))


func setup(view: Dictionary) -> bool:
	var rig: Dictionary = view.get("meridian_vehicle", {})
	family = view.get("vehicle_family", "")
	if articulation_ready or not valid_identity(family, rig):
		return false
	var base := OS.get_environment("VTX_NATIVE_BUNDLE_ROOT")
	if base.is_empty():
		base = OS.get_executable_path().get_base_dir()
	var path := base.path_join("game/vehicle_packages").path_join(rig.skin)
	if FileAccess.get_sha256(path) != rig.glb_sha256:
		return false
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return false
	_model = doc.generate_scene(state) as Node3D
	if _model == null:
		return false
	add_child(_model)
	# setup runs before the actor enters the tree. Walk local transforms only.
	for key: String in rig.rest:
		var part := _model if _model.name == key else _model.find_child(key, true, false) as Node3D
		var rest: Variant = _pose(rig.rest[key])
		if part == null or rest == null:
			return false
		var node := part
		var bind := Transform3D.IDENTITY
		var depth := 0
		while node != self:
			depth += 1
			bind = node.transform * bind
			node = node.get_parent() as Node3D
		var source: Transform3D = rest
		source.basis = source.basis * ENU.inverse()
		_bindings.append({"key":key, "part":part, "depth":depth, "offset":source.affine_inverse()*bind})
	_bindings.sort_custom(func(a,b): return a.depth < b.depth)
	if family == "habilis" and not _bind_habilis():
		return false
	asset_sha256 = rig.glb_sha256
	articulation_ready = true
	visible = false
	return true


func update_from_view(view: Dictionary, _delta: float) -> void:
	pose_ready = false
	visible = false
	var rig: Dictionary = view.get("meridian_vehicle", {})
	if not articulation_ready or family != view.get("vehicle_family") or not valid_identity(family, rig) \
			or not rig.get("body") is Dictionary:
		return
	var measured: Dictionary = {}
	for bind in _bindings:
		var current: Variant = _pose(rig.body.get(bind.key))
		if current == null:
			return
		measured[bind.key] = current
	if not measured.has(rig.root) or (family == "habilis" and not measured.has("cockpit_cradle")):
		return
	global_transform = measured[rig.root]
	for bind in _bindings:
		var pose: Transform3D = measured[bind.key]
		pose.basis = pose.basis * ENU.inverse()
		bind.part.global_transform = pose * bind.offset
	var mount: Transform3D = measured.cockpit_cradle if family == "habilis" else global_transform
	if _in_cockpit:
		_cabin.global_transform = _cradle.global_transform
	_eye = mount.translated_local(CRADLE_EYE if family == "habilis" else RIDER_EYE)
	pose_ready = true
	visible = true
	if family == "nevaldi-nv001":
		_update_scrape(view, rig)
		_update_stand(rig.get("telemetry", {}))


func _update_stand(metrics: Dictionary) -> void:
	if not metrics.has("stand_rad"):
		if _stand != null:
			_stand.visible = false
		return
	if _stand == null:
		_stand = Node3D.new()
		add_child(_stand)
		_stand.position = Vector3(-0.14, 0, 0.32)
		var steel := StandardMaterial3D.new()
		steel.albedo_color = Color("49606b")
		steel.metallic = 0.8
		steel.roughness = 0.3
		for side in [-1.0, 1.0]:
			var start := Vector3(0, side * 0.15, 0)
			var end := Vector3(0, side * 0.32, -0.30)
			var leg := MeshInstance3D.new()
			var shape := CapsuleMesh.new()
			shape.radius = 0.018
			shape.height = start.distance_to(end) + 2.0 * shape.radius
			shape.radial_segments = 12
			shape.rings = 4
			leg.mesh = shape
			leg.material_override = steel
			leg.position = (start + end) * 0.5
			leg.quaternion = Quaternion(Vector3.UP, (end - start).normalized())
			_stand.add_child(leg)
	_stand.visible = true
	_stand.rotation.y = float(metrics.stand_rad)


func _update_scrape(view: Dictionary, rig: Dictionary) -> void:
	if not view.get("active", false) or view.get("paused", false):
		if is_instance_valid(_sparks):
			_sparks.emitting = false
			_sparks.visible = false
		_last_scrape = -1
		return
	var hit: Variant = rig.get("scrape")
	var tick := int(rig.get("ticks", -1))
	if tick == _last_scrape or not hit is Array or hit.size() != 3:
		return
	_last_scrape = tick
	var axes: Array[Vector3] = []
	for row: Variant in hit:
		if not row is Array or row.size() != 3:
			return
		for n: Variant in row:
			if not (n is float or n is int) or not is_finite(n):
				return
		axes.append(ENU * Vector3(row[0], row[1], row[2]))
	if not axes[1].is_normalized() or axes[2].length() < 3.0:
		return
	if not is_instance_valid(_sparks):
		_sparks = CPUParticles3D.new()
		_sparks.emitting = false
		_sparks.top_level = true
		_sparks.local_coords = false
		_sparks.amount = 16
		_sparks.lifetime = 0.16
		_sparks.one_shot = true
		_sparks.explosiveness = 0.93
		_sparks.spread = 23.0
		_sparks.gravity = Vector3.DOWN * 9.81
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.012, 0.042, 0.012)
		var hot := StandardMaterial3D.new()
		hot.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		hot.albedo_color = Color(2.3, 0.84, 0.18)
		mesh.material = hot
		_sparks.mesh = mesh
		_sparks.particle_flag_align_y = true
		add_child(_sparks)
	if _sparks.emitting:
		return
	_sparks.visible = true
	_sparks.global_position = axes[0] + 0.015 * axes[1]
	_sparks.direction = (axes[1] * 0.62 - axes[2].normalized()).normalized()
	_sparks.initial_velocity_min = 1.5
	_sparks.initial_velocity_max = clampf(axes[2].length() * 0.38, 2.0, 10.0)
	_sparks.restart()
	_sparks.emitting = true


func camera_tracking_point() -> Vector3:
	return global_position + global_basis.z * (.05 if family == "habilis" else .6)


func cockpit_fov() -> float:
	return 57.0 if family == "habilis" else 74.0


func aim_cockpit(camera: Camera3D, yaw: float, pitch: float) -> bool:
	if not pose_ready:
		return false
	# Keep both grips in the rider's lower field of view. Follow the measured
	# chassis bank or independently rolling cradle, including at zero speed.
	var tilt := pitch - .125 if family == "nevaldi-nv001" else pitch
	var direction := Vector3(cos(yaw) * cos(tilt), sin(yaw) * cos(tilt), sin(tilt))
	camera.global_position = _eye.origin
	camera.global_basis = Basis.looking_at(_eye.basis * direction, _eye.basis.z)
	return true


func _bind_habilis() -> bool:
	_cradle = _model.find_child("cockpit_cradle", true, false) as MeshInstance3D
	var hull := _model.find_child("hull_outer", true, false) as MeshInstance3D
	if not hull or not _cradle:
		return false
	hull.add_child(_canopy(hull))
	return true


# The original paint surface has a stair-stepped opening. Use its actual
# station radii to seat a continuous curved lens and rolled gasket over it.
static func _canopy(hull: MeshInstance3D) -> MeshInstance3D:
	var stations := {}
	for surface in hull.mesh.get_surface_count():
		if hull.get_active_material(surface).resource_name == "MAT_Habilis_TealBlue_Hero":
			for p: Vector3 in hull.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
				if p.x > .04 and p.x < 1.64:
					stations[p.x] = maxf(stations.get(p.x, 0.), Vector2(p.y, p.z).length())
	var xs := stations.keys()
	xs.sort()
	var radius := Curve.new()
	radius.min_domain = 0.
	radius.max_domain = 2.
	for i in xs.size():
		var a: float = xs[maxi(0, i - 1)]
		var b: float = xs[mini(xs.size() - 1, i + 1)]
		var slope: float = (stations[b] - stations[a]) / (b - a)
		radius.add_point(Vector2(xs[i], stations[xs[i]]), slope, slope)

	var mesh := ArrayMesh.new()
	var colors := [Color("#102839"), Color("#091621"), Color("#65949e"), Color("#184554")]
	var bands := []
	for i in 32:
		var f := .86 * i / 32.
		bands.append(Vector3(f, .009 + .031 * (1. - f*f), 0))
	bands.append_array([Vector3(.86,.01707,1), Vector3(.874,.015,2),
		Vector3(.884,.017,2), Vector3(.907,.017,3), Vector3(.948,.013,3),
		Vector3(.978,.008,1), Vector3(.99,.005,1), Vector3(1.,-.006,1)])
	const SEGMENTS := 160
	for finish in colors.size():
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for j in bands.size() - 1:
			if int(bands[j].z) != finish:
				continue
			for i in SEGMENTS:
				var a := TAU * i / SEGMENTS
				var b := TAU * ((i+1) % SEGMENTS) / SEGMENTS
				var p := _lens_point(radius, a, bands[j])
				var q := _lens_point(radius, b, bands[j])
				var r := _lens_point(radius, a, bands[j+1])
				var s := _lens_point(radius, b, bands[j+1])
				if j > 0:
					for v: Vector3 in [p, r, q]:
						st.add_vertex(v)
				for v: Vector3 in [q, r, s]:
					st.add_vertex(v)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = colors[finish]
		mat.roughness = .19 if finish == 0 else .39
		mat.metallic = .28 if finish == 0 else .53
		mat.clearcoat_enabled = finish == 0
		mat.clearcoat = .75
		st.set_material(mat)
		st.generate_normals()
		st.index()
		st.commit(mesh)
	var lens := MeshInstance3D.new()
	lens.name = "HabilisCanopy"
	lens.mesh = mesh
	return lens


static func _lens_point(radius: Curve, angle: float, band: Vector3) -> Vector3:
	var x := .83 + .726 * band.x * cos(angle)
	var z := .251 * band.x * sin(angle)
	var r := radius.sample(x) + band.y
	return Vector3(x, sqrt(r*r - z*z), z)


func set_cockpit_cutaway(enabled: bool) -> void:
	if not articulation_ready or family != "habilis" or _in_cockpit == enabled:
		return
	# Keep solving every exterior joint while the seat is active. Only the
	# visible branch changes, including the fins, pilot and old canopy hoops.
	if enabled and not _cabin:
		_cabin = _build_cabin()
		add_child(_cabin)
	_in_cockpit = enabled
	if enabled:
		_cabin.global_transform = _cradle.global_transform
	_cabin.visible = enabled
	_model.visible = not enabled


# GLB cradle axes: X forward, Y up. One continuous open sill sweeps back
# into the side panels. Adjacent finishes share edges without overlapping.
static func _build_cabin() -> Node3D:
	var cabin := Node3D.new()
	cabin.name = "HabilisInterior"
	var mesh := ArrayMesh.new()
	var finishes := [Color("#13202d"), Color("#285365"), Color("#88a4ad"), Color("#43dee6"), Color("#090f18")]
	# Profile points give outward offset, height and finish of the next strip.
	var profile := [
		Vector3(.015,-.023,0), Vector3(.013,-.008,0), Vector3(.008,-.002,1),
		Vector3(.000,.000,1), Vector3(-.018,-.003,1), Vector3(-.024,-.006,2),
		Vector3(-.027,-.010,2), Vector3(-.029,-.015,4), Vector3(-.029,-.022,3),
		Vector3(-.030,-.025,4), Vector3(-.030,-.032,0), Vector3(-.027,-.037,0),
		Vector3(-.019,-.043,0), Vector3(-.016,-.054,0), Vector3(-.016,-.26,4),
		Vector3(-.016,-.38,4)]
	const STEPS := 192
	for finish in finishes.size():
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for j in profile.size() - 1:
			if int(profile[j].z) != finish:
				continue
			for i in STEPS:
				var a := float(i) * 2.0 / STEPS - 1.0
				var b := float(i + 1) * 2.0 / STEPS - 1.0
				var p := _sill(a, profile[j])
				var q := _sill(b, profile[j])
				var r := _sill(a, profile[j+1])
				var s := _sill(b, profile[j+1])
				for v: Vector3 in [p, q, r, q, s, r]:
					st.add_vertex(v)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = finishes[finish]
		mat.metallic = .62 if finish == 2 else .24
		mat.roughness = .48 if finish == 2 else .58
		mat.emission_enabled = true
		mat.emission = finishes[finish]
		mat.emission_energy_multiplier = .85 if finish == 3 else .16
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		st.set_material(mat)
		st.generate_normals()
		st.index()
		st.commit(mesh)
	var lining := MeshInstance3D.new()
	lining.mesh = mesh
	lining.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cabin.add_child(lining)
	# Close the footwell below the side panels without stretching the
	# curved edge profile across the centreline.
	var floor_panel := MeshInstance3D.new()
	var floor_shape := BoxMesh.new()
	floor_shape.size = Vector3(.91, .03, .72)
	floor_panel.mesh = floor_shape
	floor_panel.position = Vector3(.015, -.305, 0.)
	floor_panel.material_override = mesh.surface_get_material(0)
	floor_panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cabin.add_child(floor_panel)
	return cabin


static func _sill(t: float, point: Vector3) -> Vector3:
	var u := t * t
	var side := sin(t * 1.52)
	var path := Vector3(.46 - .86 * u * u, -.047 + .089 * side * side, .355 * side)
	var outward := Vector3(.355 * 1.52 * cos(t * 1.52), 0., 3.44 * t * u).normalized()
	return path + outward * point.x + Vector3.UP * point.y
