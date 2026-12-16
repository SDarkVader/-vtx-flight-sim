extends RefCounted
## Physical coordinates of the inset apron lights and drainage channels.
## The grass mask reuses each footprint. Existing roads have priority.
const Works = preload("res://world/meridian_works.gd")


static func footprints(obstacles: Array) -> Array:
	var result := []
	for shell: Dictionary in obstacles:
		var id: String = shell.id
		if not id.begins_with("ward-") or not id.right(1).is_valid_int():
			continue
		var centre := Vector2(shell.center[0],shell.center[1])
		if not Works.peripheral(Vector3(centre.x,0,-centre.y)):
			continue
		var half := Vector2(shell.half[0],shell.half[1])
		var seed := id.hash()
		var round_wall: bool = shell.kind == "cylinder"
		var count := 32 if round_wall else 4
		for i in count:
			var a: Vector2
			var b: Vector2
			var c: Vector2
			var d: Vector2
			var depth := 4.+float((seed/17)%5)
			if round_wall:
				var l := Vector2.from_angle(i*TAU/count)
				var r := Vector2.from_angle((i+1)*TAU/count)
				a = centre + l*(half.x-1.1)
				b = centre + r*(half.x-1.1)
				c = centre + r*(half.x+depth)
				d = centre + l*(half.x+depth)
			else:
				var normal := Vector2.from_angle(i*PI*.5).round()
				var axis := Vector2(-normal.y,normal.x)
				var run := absf(half.dot(axis))
				var midpoint := centre+normal*absf(normal.dot(half))
				# Run below the recessed glass so the service threshold stays paved.
				a = midpoint-axis*run-(normal-axis)*2.2
				b = midpoint+axis*run-(normal+axis)*2.2
				c = midpoint+axis*run+(normal+axis)*depth
				d = midpoint-axis*run+(normal-axis)*depth
			result.append([PackedVector2Array([a,b,c,d]),depth,seed%3,i])
	return result


static func pave(sheet: RefCounted, links: RefCounted, obstacles: Array) -> int:
	var pieces := 0
	for entry: Array in footprints(obstacles):
		var face: PackedVector2Array = entry[0]
		var span := face[1]-face[0]
		var u := span.normalized()
		var v := Vector2(u.y,-u.x)
		var width := v.dot(face[3]-face[0])
		for part in links.clip_footway(face):
			var first: int = sheet.points.size()
			sheet.drape_polygon(part,Color(width/10.,entry[2]*.4,0.))
			for j in range(first,sheet.points.size()):
				var p: Vector3 = sheet.points[j]
				var station := Vector2(p.x,-p.z)-face[0]
				sheet.alignment[j] = Vector2(station.dot(u)-span.length()*.5,station.dot(v))
			pieces+=1
	return pieces

