extends RefCounted
## ArthurParticle from the owner's RotatingOffice_v1/motion_engine.py.
## This is the visual inertial YZ model only. No gameplay state or contact changes.
## The shipped office has a constant angular speed and a narrower liner than
## the 16 m Blender preview. The clear strip at X = -10.5 avoids its furniture.

const AXIAL_STATION := -10.5
const CENTRE_HEIGHT := 0.63
const ENVELOPE := 0.66 # measured radial extent of the canonical rig is 0.6553 m
const GRAVITY := 9.81
const HZ := 120.0
const DT := 1.0 / HZ
const INERTIA_PER_KG := (1.26 * 1.26 + 0.54 * 0.54) / 12.0

var _radius: float
var _omega: float
var _tick := 0
var _held := true
var _y := 0.0
var _z: float
var _vy := 0.0
var _vz := 0.0
var _roll := 0.0
var _spin := 0.0
var _previous: Vector3
var centre: Vector3
var roll := 0.0


func _init(liner_radius: float, period: float) -> void:
	_radius = liner_radius - ENVELOPE
	_omega = TAU / period
	_reset()


func _reset() -> void:
	_tick = 0
	_held = true
	_y = 0.0
	_z = -_radius
	_vy = _omega * _radius
	_vz = 0.0
	_roll = 0.0
	_spin = 0.0
	_previous = Vector3(_y, _z, _roll)
	centre = Vector3(AXIAL_STATION, _z, -_y)
	roll = 0.0


func sample(seconds: float) -> void:
	var frame := maxf(0.0, seconds) * HZ
	var target := ceili(frame)
	if target < _tick:
		_reset()
	while _tick < target:
		_previous = Vector3(_y, _z, wrapf(_roll, -PI, PI))
		_tick += 1
		_step()
	var weight := 1.0 - (target - frame)
	centre = Vector3(AXIAL_STATION, lerpf(_previous.y, _z, weight), -lerpf(_previous.x, _y, weight))
	roll = lerp_angle(_previous.z, _roll, weight)


func _step() -> void:
	if _held:
		var theta := _tick * DT * _omega
		_y = _radius * sin(theta)
		_z = -_radius * cos(theta)
		_vy = -_omega * _z
		_vz = _omega * _y
		_roll = theta
		# The handhold lets go when the upper wall would need adhesive support.
		if absf(_omega) < TAU / 12.0 or _omega * _omega * _radius >= GRAVITY * _z / _radius:
			return
		_held = false
	_vz -= GRAVITY * DT
	_y += _vy * DT
	_z += _vz * DT
	var radius := sqrt(_y * _y + _z * _z)
	if radius > _radius:
		var ny := _y / radius
		var nz := _z / radius
		_y = ny * _radius
		_z = nz * _radius
		var relative_normal := _vy * ny + _vz * nz
		if relative_normal > 0.0:
			# Normal and friction impulses per unit mass. The moving wall's
			# tangential speed enters here, never as a velocity reset.
			var normal := relative_normal * (1.20 if relative_normal > 0.55 else 1.0)
			_vy -= normal * ny
			_vz -= normal * nz
			var slip := -_vy * nz + _vz * ny - _omega * _radius
			var tangent := clampf(-slip, -0.62 * normal, 0.62 * normal)
			_vy -= tangent * nz
			_vz += tangent * ny
			_spin = clampf(_spin + 0.24 * tangent / INERTIA_PER_KG, -18.0, 18.0)
	_spin *= exp(-0.14 * DT)
	_roll += _spin * DT
