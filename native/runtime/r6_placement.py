"""Native map bearing support for new stock R6 placements."""

from functools import wraps
import math

import mujoco as mj


def install(simulator):
    """Use one placement convention for inspection, selection restore and launch."""
    original = simulator.place_at_departure
    if getattr(original, "_native_r6_heading", False):
        return

    @wraps(original)
    def place_at_departure(aircraft, request, terrain_z):
        if request.airframe_variant != "r6" or request.departure_heading_deg is None:
            return original(aircraft, request, terrain_z)
        heading = request.departure_heading_deg
        if not math.isfinite(heading):
            raise ValueError("R6 departure bearing must be finite")
        heading %= 360.
        result = original(aircraft, request, terrain_z)
        # The body nose is local -Y. Map bearings are clockwise from ENU north.
        # Keep the stock foot height and all of spawn's initial actuator state.
        half_angle = .5 * math.radians(180. - heading)
        aircraft.data.qpos[3:7] = [math.cos(half_angle), 0., 0., math.sin(half_angle)]
        mj.mj_forward(aircraft.model, aircraft.data)
        aircraft.departure_heading_deg = heading
        return result

    place_at_departure._native_r6_heading = True
    simulator.place_at_departure = place_at_departure
