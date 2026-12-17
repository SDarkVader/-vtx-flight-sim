"""R10 parked poses. No simulation step, control or ongoing correction."""
import math
import mujoco as mj
import numpy as np

FIELDS = ("placement_id", "placement_world", "surface_z_m", "height_offset_m")
MERIDIAN = "vaderland-33-meridian"


def finite(value):
    return type(value) in (int, float) and math.isfinite(value)


def resolve(world, xy, heading, request):
    """Resolve a map top or keep a lower ray hit (e.g. under a bridge)."""
    if (world.id != MERIDIAN or request.get("placement_world") != world.id
            or not isinstance(request.get("placement_id"), str)
            or not 0 < len(request["placement_id"]) <= 128):
        raise ValueError("Placement identity or world changed")
    if (not isinstance(xy, (list, tuple)) or len(xy) != 2
            or not all(finite(v) and abs(v) <= world.half for v in xy)
            or not finite(heading)):
        raise ValueError("Invalid world position or bearing")
    z, offset = request.get("surface_z_m"), request.get("height_offset_m", 0.)
    if z is None:
        z = float(world.surface_z(*xy))
        if world.harbour_overlaps(*xy, 0.):
            z = max(z, float(world.harbour["waterLevelM"]))
    if not finite(z) or not finite(offset) or not math.isfinite(z + offset):
        raise ValueError("Invalid height")
    return dict(placement_id=request["placement_id"], placement_world=world.id,
                departure=list(xy), departure_heading_deg=heading % 360.,
                surface_z_m=z, height_offset_m=offset)


def air_surface(world, request):
    heading = request.departure_heading_deg
    if heading is None:
        heading = 180. if request.airframe_variant == "r6" else 90.
    return resolve(world, request.departure, heading, request.model_dump())


def finish_pose(model, data, receipt):
    """Clear the selected support vertically before release without moving XY.

    Only upward contact normals count as support. Overhangs, edges, side
    contacts and impossible fits remain physical interactions at Go.
    """
    data.qvel[:] = 0.
    data.qacc_warmstart[:] = 0.
    mj.mj_forward(model, data)
    for _ in range(6):
        lift = 0.
        for c in data.contact:
            if c.dist >= 0. or c.efc_address < 0:
                continue
            a, b = model.geom_bodyid[c.geom]
            if (a == 0) == (b == 0):
                continue
            vertical = c.frame[2] if a == 0 else -c.frame[2]
            if vertical > .2:
                lift = max(lift, -c.dist / vertical)
        if not lift:
            break
        data.qpos[2] += min(1., lift + .002)
        mj.mj_forward(model, data)
    data.qacc_warmstart[:] = 0.
    receipt["position"] = data.qpos[:3].tolist()
    return receipt


def place_aircraft(aircraft, request):
    receipt = air_surface(aircraft.world, request)
    heading = receipt["departure_heading_deg"]
    r6 = request.airframe_variant == "r6"
    aircraft.spawn(*request.departure, receipt["surface_z_m"] + receipt["height_offset_m"])
    yaw = .5 * math.radians((180. if r6 else 90.) - heading)
    aircraft.data.qpos[3:7] = [math.cos(yaw), 0., 0., math.sin(yaw)]
    aircraft.departure_heading_deg = heading
    aircraft.placement_receipt = finish_pose(aircraft.model, aircraft.data, receipt)
    if not r6:
        aircraft._set_spawn_reference()
