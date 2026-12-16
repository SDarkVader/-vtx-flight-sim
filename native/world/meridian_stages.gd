extends RefCounted
## A shared east/north survey for the departure picker, road paint and clock.
## Neither the survey nor the clock changes a vehicle or issues commands.

const PASS := "Scree Pass"
const FALLS := "Twin Falls"
const STATIONS := ["F01 Cargo Bay", "F01 · 01 North Shelf", "F01 · 02 East Crest", "F01 · 03 East Return", "F01 · 04 West Return"]


static func cargo_bay(gate: Dictionary) -> Vector2:
	return _xy(gate.center) + Vector2(sin(gate.yaw_rad), -cos(gate.yaw_rad)) * 12.5


# The short bike approach reaches narrow slabs and the station envelope.
# Find the tested aircraft slab by measured chainage, including the wrap at Cargo Bay.
static func aircraft_approach(alpine: Dictionary, gate: Dictionary, road: Dictionary) -> Dictionary:
	var chain: Array = alpine.get("stations_m", [])
	var line: Array = alpine.get("points", [])
	if chain.size() < 2 or line.size() != chain.size() or not gate.has("station_m"):
		return road
	var best := INF
	var first := 0
	for i in range(line.size() - 1):
		var gap := fposmod(gate.station_m - (chain[i] + chain[i+1]) * 0.5, alpine.length_m)
		var difference := absf(gap - 108.0)
		if difference < best:
			best = difference
			first = i
	var a := _xy(line[first])
	var b := _xy(line[first+1])
	var center := (a + b) * 0.5
	var air := road.duplicate()
	air.start = [center.x, center.y]
	air.heading_deg = fposmod(rad_to_deg(atan2(b.x - a.x, b.y - a.y)), 360.0)
	return air


static func _xy(point: Array) -> Vector2:
	return Vector2(point[0], point[1])


static func _length(points: Array) -> float:
	var metres := 0.0
	for i in range(1, points.size()):
		metres += _xy(points[i - 1]).distance_to(_xy(points[i]))
	return metres


static func _gate(road: Dictionary, index: int, label: String, reverse := false) -> Dictionary:
	var points: Array = road.points
	var along := _xy(points[maxi(index - 1, 0)]).direction_to(_xy(points[mini(index + 1, points.size() - 1)]))
	return {"center": _xy(points[index]), "forward": -along if reverse else along,
		"half_width": float(road.width_m) * 0.5, "deck": road.get("deck_z_m"), "label": label}


static func courses(survey: Dictionary) -> Array[Dictionary]:
	var roads := {}
	for road: Dictionary in survey.get("routes", []):
		if road.get("name") in ["Scree pass", "Falls bridge", "Canyon climb", "Twin Falls descent"] \
				and road.get("points", []).size() >= 3 and float(road.get("width_m", 0)) > 0.0:
			roads[road.name] = road
	var stages: Array[Dictionary] = []
	var summit: Dictionary = survey.get("meridian_summit", {})
	if summit.has_all(["spawn", "line", "heading_deg"]) and roads.has_all(["Scree pass", "Falls bridge", "Canyon climb"]):
		var pass_road: Dictionary = roads["Scree pass"]
		var bridge: Dictionary = roads["Falls bridge"]
		var canyon: Dictionary = roads["Canyon climb"]
		# Scree and Canyon were surveyed uphill. The bridge runs west to east.
		if pass_road.points[0] == bridge.points[0] and bridge.points[-1] == canyon.points[-1]:
			var start := _gate(pass_road, pass_road.points.size() - 1, "Start", true)
			start.center = _xy(summit.line)
			start.forward = _xy(summit.spawn).direction_to(start.center)
			var gates := [start, _gate(pass_road, pass_road.points.size() / 2, "Scree", true),
				_gate(bridge, bridge.points.size() / 2, "Falls Bridge"),
				_gate(canyon, canyon.points.size() / 2, "Canyon", true), _gate(canyon, 0, "Finish", true)]
			var length := _length(pass_road.points) + _length(bridge.points) + _length(canyon.points)
			length -= start.center.distance_to(_xy(pass_road.points[-1]))
			stages.append({"name": PASS, "start": summit.spawn, "heading_deg": summit.heading_deg,
				"destination": canyon.points[0], "length_m": length, "gates": gates})
	if roads.has("Twin Falls descent"):
		var bank: Dictionary = roads["Twin Falls descent"]
		var points: Array = bank.points
		if points.size() >= 6:
			var gates := [_gate(bank, 1, "Start"), _gate(bank, points.size() / 3, "Upper bank"),
				_gate(bank, 2 * points.size() / 3, "Lower bank"), _gate(bank, points.size() - 1, "Finish")]
			var down := _xy(points[1]) - _xy(points[0])
			stages.append({"name": FALLS, "start": points[0], "heading_deg": fposmod(rad_to_deg(atan2(down.x, down.y)), 360.0),
				"destination": points[-1], "length_m": _length(points) - down.length(), "gates": gates})
	for stage in stages:
		# Allow leaving an unfinished stage and taking another course in the
		# same session. This envelope contains both sides of every bend.
		var area := Rect2(stage.gates[0].center, Vector2.ZERO)
		for gate: Dictionary in stage.gates:
			area = area.expand(gate.center)
		stage.bounds = area.grow(250.0)
	return stages


static func paint(parent: Node3D, survey: Dictionary, draper: Callable) -> int:
	# The surveyed street surface and paint are 4 and 7 mm above terrain.
	var sheet: Object = draper.call(0.012)
	var count := 0
	for stage in courses(survey):
		for i in stage.gates.size():
			if i == 0 and stage.name == PASS:
				continue # The summit apron already carries its own start line.
			var gate: Dictionary = stage.gates[i]
			var finish: bool = i == stage.gates.size() - 1
			var across := Vector2(-gate.forward.y, gate.forward.x)
			var width: float = gate.half_width * 2.0
			var columns := maxi(4, roundi(width / 0.5))
			var step := width / columns
			# Only the bridge gate lives on a raised deck. All remaining
			# paint follows the same clipped heightfield facets as the road.
			if gate.deck != null:
				sheet.surface_offset = func(_point: Vector4, ground: float) -> float:
					return float(gate.deck) + 0.012 - ground
			for row in (2 if finish else 1):
				for col in columns:
					var tint := Color("#fff6de")
					if finish:
						if (row + col) % 2 == 0:
							tint = Color("#101c24")
					elif i > 0:
						if col % 2 != 0:
							continue
						tint = Color("#5de7eb")
					elif col == 0 or col == columns - 1:
						tint = Color("#ffb342")
					var depth := step if finish else 0.36
					var p: Vector2 = gate.center + across * (col * step - gate.half_width)
					p += gate.forward * ((row - 1.0 if finish else -0.5) * depth)
					var q: Vector2 = p + gate.forward * depth
					sheet.drape_polygon(PackedVector2Array([p, q, q + across * step, p + across * step]), tint)
			sheet.surface_offset = Callable()
			count += 1
	if count:
		var material := StandardMaterial3D.new()
		material.vertex_color_use_as_albedo = true
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		var marks := MeshInstance3D.new()
		marks.name = "Downhill timing lines"
		marks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		marks.mesh = sheet.make_mesh(material)
		parent.add_child(marks)
	return count
