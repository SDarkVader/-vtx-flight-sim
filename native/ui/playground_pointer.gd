extends RefCounted
## Parked vehicle only. Read the rendered camera and the same ENU solids as
## inspection. Never send controls, teleport a live body or write a save.
const PATH := "user://playground-pointer.cfg"
var enabled := true
var _press := Vector2.INF
var _family := ""


func _init() -> void:
	var config := ConfigFile.new()
	if config.load(PATH) == OK:
		enabled = config.get_value("pointer", "place_vehicle", true) == true


func option() -> CheckButton:
	var button := CheckButton.new()
	button.name = "PlaygroundPointer"
	button.text = "Right-click to place"
	button.tooltip_text = "Place the parked vehicle in the 3D Playground. Map picks remain independent."
	button.button_pressed = enabled
	button.focus_mode = Control.FOCUS_NONE
	button.toggled.connect(_toggle.bind(button))
	return button


func _toggle(value: bool, button: CheckButton) -> void:
	cancel()
	var config := ConfigFile.new()
	config.set_value("pointer", "place_vehicle", value)
	if config.save(PATH) == OK:
		enabled = value
	else:
		button.set_pressed_no_signal(enabled)
		button.tooltip_text = "Could not save this setting in the current profile."
		push_warning(button.tooltip_text)


func cancel() -> void:
	_press = Vector2.INF
	_family = ""


func click(event: InputEventMouse, allowed: bool, family: String) -> bool:
	if not enabled or not allowed or not event.position.is_finite():
		cancel()
	elif event is InputEventMouseMotion:
		if event.position.distance_to(_press) > 5.:
			cancel()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed and not event.double_click:
			_press = event.position
			_family = family
		else:
			var accepted: bool = not event.pressed and family == _family and event.position.distance_to(_press) <= 5.
			cancel()
			return accepted
	return false


static func _enu(p: Vector3) -> Vector3:
	return Vector3(p.x, -p.z, p.y)


# Intersect a convex body in its own frame, retaining the near face normal.
static func _solid(o: Dictionary, ray: Vector3, direction: Vector3, limit: float) -> Vector4:
	var c: Array = o.center
	var h: Array = o.half
	var p := ray - Vector3(c[0],c[1],c[2])
	var half := Vector3(h[0],h[1],h[2])
	var miss := Vector4(0,0,0,INF)
	if AABB(-half,half*2.).intersects_ray(p,direction) == null:
		return miss
	var near := -INF
	var far := limit
	var face := Vector3.ZERO
	if o.kind == "mesh":
		for plane: Array in o.planes:
			var n := Vector3(plane[0],plane[1],plane[2])
			var gap := -n.dot(p)-float(plane[3])
			var speed := n.dot(direction)
			if absf(speed)<.0000001:
				if gap < 0.:
					return miss
			elif speed < 0.:
				if gap/speed > near:
					near = gap/speed
					face = n
			else:
				far = minf(far,gap/speed)
			if near > far:
				return miss
	else:
		var cylinder: bool = o.kind == "cylinder"
		if cylinder:
			var a := direction.x*direction.x+direction.y*direction.y
			var b := p.x*direction.x+p.y*direction.y
			var k := p.x*p.x+p.y*p.y-half.x*half.x
			var disc := b*b-a*k
			if disc < 0. or (a < 1.0e-10 and k > 0.):
				return miss
			if a >= 1.0e-10:
				near = (-b-sqrt(disc))/a
				far = minf(far,(-b+sqrt(disc))/a)
		for axis in range(2 if cylinder else 0,3):
			var speed := direction[axis]
			if absf(speed)<.0000001:
				if absf(p[axis]) > half[axis]:
					return miss
				continue
			var depth := (-signf(speed)*half[axis]-p[axis])/speed
			if depth > near:
				near = depth
				face = Vector3.ZERO
				face[axis] = -signf(speed)
			far = minf(far,depth+2.*half[axis]/absf(speed))
	if near < 0. or near > far:
		return miss
	return Vector4(face.x,face.y,face.z,near)


static func _ground(world: Node3D, p: Vector3) -> float:
	var height: float = world.terrain_height_at(p)
	if world._water_tide != null and not world._water_rings.is_empty():
		var xy := Vector2(p.x,-p.z)
		var tide: float = world._water_tide.surface_at(xy)
		if world._is_in_water(xy,height+.001,tide):
			height = tide
	return height


static func hit_3d(world: Node3D, data: Dictionary, origin: Vector3, ray: Vector3, limit: float) -> Vector3:
	var half := float(data.half_m)
	var distance := INF
	var valid := false
	var d := ray.normalized()
	var step := minf(5.,float(world._step)*.25)
	if step <= 0. or d.is_zero_approx() or not origin.is_finite() or not ray.is_finite():
		return Vector3.INF
	var t := 0.
	while t <= limit:
		var p := origin + t*d
		if absf(p.x)<=half and absf(p.z)<=half and p.y <= _ground(world,p):
			var low := maxf(0.,t-step)
			for i in 15:
				var mid := (low+t)*.5
				var sample := origin+mid*d
				if sample.y <= _ground(world,sample):
					t = mid
				else:
					low = mid
			distance = t
			valid = low > 0.
			break
		t += step
	var eye := _enu(origin)
	var direction := _enu(d)
	for item: Dictionary in data.get("obstacles", []):
		var face := _solid(item,eye,direction,minf(limit,distance))
		if face.w < distance:
			distance = face.w
			valid = true
	if not valid:
		return Vector3.INF
	var point := eye+direction*distance
	if absf(point.x)>half or absf(point.y)>half:
		return Vector3.INF
	return point


static func hit(world: Node3D, data: Dictionary, origin: Vector3, ray: Vector3, limit: float) -> Vector2:
	var point := hit_3d(world,data,origin,ray,limit)
	return Vector2(point.x,point.y)
