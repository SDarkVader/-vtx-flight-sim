extends SceneTree
## Synthetic inlet exercises reversed islands and grid-diagonal crossings.
## Optionally supply a path to a solver world.json and a binary capture prefix.

const World = preload("res://world/meridian_world.gd")
const Coast = preload("res://world/vaderland_coast.gd")
const Water = preload("res://world/vaderland_water.gd")
var failures := 0


func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1


func _area(triangles) -> float:
	var area := 0.0
	for i in range(0,triangles.points.size(),3):
		var a: Vector3 = triangles.points[i]
		var b: Vector3 = triangles.points[i+1]
		var c: Vector3 = triangles.points[i+2]
		var twice := (c-a).cross(b-a).y
		_check(twice > 0.0,"Surface is inverted")
		area += 0.5 * twice
	return area


func _initialize() -> void:
	var rings: Array[PackedVector2Array] = [
		PackedVector2Array([Vector2(-50,-50),Vector2(-50,50),Vector2(50,50),Vector2(50,-50)]),
		PackedVector2Array([Vector2(-10,-10),Vector2(-10,10),Vector2(10,10),Vector2(10,-10)])]
	for reverse in 2:
		if reverse:
			rings[0].reverse()
			rings[1].reverse()
		for elevation in [0.0,8.0]:
			var sheet := World.Triangles.new()
			var banks := World.Triangles.new()
			var metrics := Coast.build(rings,100.0,20.0,7.0,func(_p):return elevation,sheet,banks)
			var area := _area(sheet)
			if elevation < 7.0:
				_check(area > 4000.0 and area < 9600.0,"A retaining edge must lie inside the chart")
				_check(metrics.exposed_segments == 8 and metrics.bank_triangles == 80,"Missing shoulder")
			else:
				_check(absf(area-9600.0)<0.01 and banks.points.is_empty(),"Changed dry terrain")
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
		var city := World.new()
		city._heights = data.heights_m
		city._grid = city._heights.size()
		city._half = float(data.half_m)
		city._step = 2.0*city._half/(city._grid-1)
		var harbour: Dictionary = data.harbour
		var rim := PackedVector2Array()
		for p: Array in harbour.layout.outer:
			rim.append(Vector2(harbour.origin[0]+p[0],harbour.origin[1]-p[1]))
		var sheet := World.Triangles.new()
		var banks := World.Triangles.new()
		var metrics := Coast.build(Water.contours(harbour,rim),city._half,city._step,
			harbour.waterLevelM,city._height_at,sheet,banks)
		metrics.area = _area(sheet)
		_check(metrics.islands == harbour.layout.islands.size(),"Survey islands lost")
		print(JSON.stringify(metrics))
		if args.size() == 2:
			for pair in [["water",sheet],["bank",banks]]:
				var stream := FileAccess.open(args[1]+pair[0]+".bin",FileAccess.WRITE)
				stream.store_buffer(pair[1].points.to_byte_array())
				stream.close()
		city.free()
	print("Coast failures: ",failures)
	quit(1 if failures else 0)
