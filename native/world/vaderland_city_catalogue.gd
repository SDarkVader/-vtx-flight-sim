extends Node3D
## Render-only survey kit. Import the authored assembly as a whole so rotations
## and pivots are applied once. Never register its separate reference MJCF.
const Materials := preload("res://world/vaderland_city_materials.gd")
const SLICE := "d23cea73f3f497d25d229bcab801cec30d1fd2b46abdc274b974df759a0b1827"
const PREVIOUS := "08d528efed541394d98b3d7acf67e91291d11db52f397575b875e9f8847704c4"
const BLUEPRINT := "a2ab6ce3b7648cbeea266dde7b7311d61b05878fe752c4cf3820cb23ad518313"
const BOXES := "10abf140342e67b1c922d17c39fcca1610bee6acb1ae4d74d4b114ce57e5e0a3"
var _assembly: Node3D
var _pools: Dictionary = {}
var _probes: Array[ReflectionProbe] = []
var surfaces := 0
var checksum := ""


func assemble(previous_path := "") -> bool:
	var bundle := OS.get_environment("VTX_NATIVE_BUNDLE_ROOT")
	if bundle.is_empty():
		bundle = OS.get_executable_path().get_base_dir()
	var base := bundle.path_join("game/assets/vaderland_city")
	var plan := base.path_join("vaderland_city_manifest.json")
	if FileAccess.get_sha256(plan) != BLUEPRINT or FileAccess.get_sha256(base.path_join("vaderland_city_mujoco.xml")) != BOXES:
		return false
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(plan))
	var current := previous_path.is_empty()
	var path := base.path_join("vaderland_city_slice.glb") if current else previous_path
	checksum = FileAccess.get_sha256(path)
	if checksum != (SLICE if current else PREVIOUS):
		return false
	var reader := GLTFDocument.new()
	var state := GLTFState.new()
	if reader.append_from_buffer(FileAccess.get_file_as_bytes(path),path.get_base_dir(),state) != OK:
		return false
	_assembly = reader.generate_scene(state) as Node3D
	if not _assembly:
		return false
	add_child(_assembly)
	var pieces := _assembly.find_children("*","MeshInstance3D",true,false)
	if pieces.size() != 12 or not _assembly.find_children("*","CollisionObject3D",true,false).is_empty():
		return false
	for item: Dictionary in data.placements:
		var part := _assembly.find_child(item.id,true,false) as MeshInstance3D
		var p: Array = item.pos_zup
		if not part or not part.position.is_equal_approx(Vector3(p[0],p[2],-p[1])):
			return false
		if not part.basis.is_equal_approx(Basis(Vector3.UP,deg_to_rad(item.yaw_deg))):
			return false
	for part: MeshInstance3D in pieces:
		surfaces += part.mesh.get_surface_count()
	if surfaces != (113 if current else 79):
		return false
	# The QA bench keeps the same ground, lens and lighting for the old kit.
	_foundations()
	_illumination()
	return true


func light(dusk: bool) -> bool:
	for lamp: SpotLight3D in _pools:
		lamp.light_energy = _pools[lamp] * (1. if dusk else .29)
	for probe in _probes:
		probe.update_mode = ReflectionProbe.UPDATE_ONCE
	return Materials.upgrade(_assembly,dusk) == surfaces


# Octagonal section, battered from rock to load seat. The front faces wind
# clockwise from outside. Keep the exposed cap below the exported floor.
func _seat(x: float, z: float, w: float, d: float, top: float, cut: float, toe: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corners := PackedVector3Array([
		Vector3(-w+cut,top,-d),Vector3(w-cut,top,-d),Vector3(w,top,-d+cut),
		Vector3(w,top,d-cut),Vector3(w-cut,top,d),Vector3(-w+cut,top,d),
		Vector3(-w,top,d-cut),Vector3(-w,top,-d+cut)])
	for i in 8:
		var a := corners[i]
		var b := corners[(i+1)%8]
		var c := Vector3(a.x+signf(a.x)*toe,-11.,a.z+signf(a.z)*toe)
		var e := Vector3(b.x+signf(b.x)*toe,-11.,b.z+signf(b.z)*toe)
		for v: Vector3 in [Vector3(0.,top,0.),a,b,b,a,c,b,c,e]:
			st.add_vertex(v)
	st.generate_normals()
	var pier := MeshInstance3D.new()
	pier.mesh = st.commit()
	pier.material_override = Materials.material_for("MAT_CONCRETE_DARK",false)
	pier.position = Vector3(x,0.,z)
	add_child(pier)


func _foundations() -> void:
	# Outer shoulders project beyond both kerbs. Use stepped terraces under
	# the shops so the recessed arcade has a pavement facing the carriageway.
	_seat(0.,50.6,21.2,159.4,-.16,.45,2.8)
	_seat(0.,-140.,28.,31.6,-.025,4.2,2.4)
	_seat(-95.,-95.,30.,30.,-.035,4.5,2.5)
	for s: float in [-1.,1.]:
		_seat(s*39.,0.,20.,22.2,-.045,3.15,2.3)
		_seat(s*42.,68.,23.,22.2,-.045,3.15,2.3)
		_seat(s*21.8,38.,1.32,71.,.23,.35,.5)
		_seat(s*21.8,-51.,1.32,37.,.23,.35,.5)


func _pool(at: Vector3, axis: Vector3, energy: float, reach: float, angle: float, cast: bool) -> void:
	var lamp := SpotLight3D.new()
	lamp.light_color = preload("res://world/vtx_environment_finish.gd").WORK.linear_to_srgb()
	lamp.light_size = .16
	lamp.spot_range = reach
	lamp.spot_attenuation = 2.
	lamp.spot_angle = angle
	lamp.spot_angle_attenuation = .81
	lamp.shadow_enabled = cast
	lamp.shadow_bias = .035
	lamp.light_volumetric_fog_energy = 1.8
	lamp.position = at
	lamp.basis = Basis.looking_at(axis.normalized(),Vector3.FORWARD)
	_pools[lamp] = energy
	add_child(lamp)


func _illumination() -> void:
	for s: float in [-1.,1.]:
		for street: float in [0.,68.]:
			for bay: float in [-12.,0.,12.]:
				_pool(Vector3(20.7*s,8.6,street+bay),Vector3(-s*.34,-1.,0.),61.,14.,48.,bay==0.)
			_pool(Vector3(46.*s,1.,street+23.),Vector3(0.,1.,-.36),137.,26.,22.,false)
		_pool(Vector3(46.*s,1.,188.),Vector3(.21*s,1.,0.),210.,32.,22.,true)
		_pool(Vector3(8.*s,6.4,-111.),Vector3(0.,-1.,.38),42.,10.,43.,true)
		_pool(Vector3(42.*s-13.,67.9,69.),Vector3(0.,-.74,1.),28.,10.,42.,false)
	for centre: Vector3 in [Vector3(0.,29.,34.),Vector3(-31.,48.,-133.)]:
		var probe := ReflectionProbe.new()
		probe.position = centre
		probe.size = Vector3(172.,144.,166.)
		probe.max_distance = 305.
		probe.intensity = 1.12
		probe.box_projection = true
		probe.cull_mask = 1
		probe.enable_shadows = true
		add_child(probe)
		_probes.append(probe)
