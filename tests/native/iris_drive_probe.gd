extends SceneTree
## Run with the Vulkan renderer to exercise MultiMesh transform readback. Use a packaged survey path after --.
const Drive = preload("res://world/vaderland_iris_drive.gd")
const Office = preload("res://world/vaderland_iris_office.gd")
const Exterior = preload("res://world/vaderland_iris_exterior.gd")
var failures := 0

func check(value: bool, label: String) -> void:
	if not value:
		failures += 1
		if failures < 5:
			push_error(label)

func _initialize() -> void:
	var world: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	var drive := Drive.new()
	var annex: Dictionary = world.vaderland.operations.annex
	if not drive.build(annex, ShaderMaterial.new()):
		drive.free()
		quit(1)
		return
	check(drive._rests.size() == 16 and drive._drums.instance_count == 16, "two pairs at each shoulder")
	check(drive.position.is_equal_approx(Exterior._to_scene(annex.center)), "survey datum")
	var fixed := drive.get_child(0) as MeshInstance3D
	var panel := fixed.mesh.surface_get_arrays(0)
	var min_r := INF
	var max_r := 0.0
	for p: Vector3 in panel[Mesh.ARRAY_VERTEX]:
		var radius := Vector2(p.y,p.z).length()
		min_r = minf(min_r,radius)
		max_r = maxf(max_r,radius)
		var heading := fposmod(rad_to_deg(atan2(p.y,-p.z)),360.0)
		check((heading>=65 and heading<=115) or (heading>=225 and heading<=315),"surveyed bearing seat")
	check(min_r>Drive.TRACK and max_r<16.68,"outside moving ring, clear of roof")
	var wheel := drive._drums.mesh.surface_get_arrays(0)
	for rest in drive._rests:
		var distance := INF
		for p: Vector3 in wheel[Mesh.ARRAY_VERTEX]:
			var point: Vector3 = rest*p
			var r := Vector2(point.z,point.y).length()
			distance = minf(distance,r)
			if r < Drive.TRACK+.001:
				check(absf(point.x)>32.725 and absf(point.x)<32.92,"tread on rail")
		check(absf(distance-Drive.TRACK)<.001,"working contact")
	if DisplayServer.get_name() == "headless":
		print("Geometry only. MultiMesh clock check requires the rendering server.")
		drive.free()
		quit(1 if failures else 0)
		return
	for i in 721:
		var t := float(i)/60.0
		var angle := Office.office_angle(t)
		drive.set_axle(angle)
		for j in drive._rests.size():
			var actual := drive._drums.get_instance_transform(j)
			var rest: Transform3D = drive._rests[j]
			check(actual.origin.distance_to(rest.origin)<.0001,"pin stays fixed")
			var expected := rest.basis.y.rotated(Vector3.RIGHT, -TAU*t*Drive.RATIO/Office.PERIOD)
			check(expected.distance_to(actual.basis.y)<.0001,"opposite tangential speed across clock wrap")
	print("Rollers ",drive._rests.size()," / 721 steps. Fixed radii ",min_r," to ",max_r,". Failures ",failures)
	drive.free()
	quit(1 if failures else 0)
