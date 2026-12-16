extends RefCounted
## A continuous walk along the district streets, broken at intersecting roads.
## Draw below the existing parcel aprons and pedestrian approaches.

static func width(road: Dictionary) -> float:
	return clampf(float(road.width_m)*.27,1.8,4.4)


static func pave(sheet: RefCounted, ownership: RefCounted, roads: Array, merges: RefCounted,
		first: int) -> int:
	var faces := 0
	for i in range(first,roads.size()):
		if not ownership.has(i):
			continue
		var road: Dictionary = roads[i]
		var points: PackedVector2Array = merges.points[i]
		var joins: PackedVector2Array = merges.joins[i]
		var half := float(road.width_m)*.5
		var span := width(road)
		var start := 0.
		var tint := Color(span/10.,float(str(road.name).hash()%3)*.5,0.)
		for j in range(1,points.size()):
			var a := points[j-1]
			var b := points[j]
			var length := a.distance_to(b)
			if length < .1:
				continue
			for sign_side: float in [-1.,1.]:
				var u := sign_side*joins[j-1]
				var v := sign_side*joins[j]
				var inner := a+u*half
				var tangent := b+v*half-inner
				if tangent.length_squared() < .01 or tangent.dot(b-a) <= 0.:
					continue
				var outer := a+u*(half+span)
				var far := b+v*(half+span)
				if (far-outer).dot(tangent)<=0.:
					continue
				var face := PackedVector2Array([inner,inner+tangent,far,outer])
				var axis := tangent.normalized()
				var across := axis.orthogonal()*(-sign_side)
				# Exclude the parent strip from clipping. Both use the same mitres.
				for piece in ownership.clip(i,face,false):
					var begin: int = sheet.points.size()
					sheet.drape_polygon(piece,tint)
					for k in range(begin,sheet.points.size()):
						var point: Vector3 = sheet.points[k]
						var diff := Vector2(point.x,-point.z)-inner
						var y := diff.dot(across)
						var run := tangent + (v-u)*y
						var t := (diff-u*y).dot(axis)/maxf(.01,run.dot(axis))
						sheet.alignment[k] = Vector2(start+t*length,y)
					faces += 1
			start += length
	return faces
