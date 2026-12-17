"""Offline only. Run with the staged runtime/python.exe -I -B and a JSON output path."""
import json
import math
import sys
from pathlib import Path

pkg = Path(sys.executable).resolve().parents[1] / "game"
sys.path[:0] = [str(pkg), str(pkg / "src")]
import numpy as np
from meridian_grade import make_meridian_world
from vtx.harbour_fleet import HarbourFleet

PROFILES = {"ricochet-airport": "rc01-planing-3pt-v1", "ricochet-marina": "rc01-hydrofoil-ski-v1"}


def rpm(craft, side):
    return abs(craft.joint(f"fan_rotor_{side}_hinge")[1]) * 30 / math.pi


def feedback(craft, boat, force_rpm):
    measured = boat["control_surfaces"]
    fields = {"rudder": ("rudder", ""), "elevator": ("elevator", ""), "ski_aft": ("aft_ski", "")}
    for side in ("port", "stbd"):
        for part, group in (("ski", "skis"), ("aileron", "aileron"), ("reverse_bucket", "reverse_bucket")):
            fields[f"{part}_{side}"] = (group, side + "_")
        fields[f"sponson_{side}"] = ("sponson_flex", side + "_")
        # Propulsion samples shaft speed before integration, for this step's thrust.
        actual = measured["fan_rotors"][side + "_rpm"]
        assert actual == round(force_rpm[side], 1), (side, actual, force_rpm[side])
    for name, (group, prefix) in fields.items():
        joint = craft.model.body(craft.bids[name]).jntadr[0]
        assert joint >= 0
        q = float(craft.data.qpos[craft.model.jnt_qposadr[joint]])
        stroke = group == "sponson_flex"
        expected = round(q, 5) if stroke else round(math.degrees(q), 3)
        actual = measured[group][prefix + ("stroke_m" if stroke else "achieved_deg")]
        assert expected == actual, (name, expected, actual)


def relative(fleet, key):
    ids = fleet.mappings[key]["bodies"]
    bodies = fleet.crafts[key].bids
    base = ids[bodies["airframe"]]
    data = fleet.data
    rot = data.xmat[base].reshape(3, 3).T
    result = {}
    for name, index in bodies.items():
        j = ids[index]
        matrix = np.column_stack((rot @ data.xmat[j].reshape(3, 3), rot @ (data.xpos[j] - data.xpos[base])))
        result[name] = matrix.ravel().tolist()
    return result


def main(output):
    world = make_meridian_world()
    vessels = HarbourFleet(world).definitions
    for vessel in vessels:
        vessel["profile"] = PROFILES[vessel["id"]]
    fleet = HarbourFleet(world, vessels=vessels)
    assert set(fleet.crafts) == set(PROFILES)
    cases = {}
    for key in fleet.crafts:
        fleet.release(key)
        cases[key] = dict(boat_model=fleet.visual_geometry(key), samples=[])
    last = 0
    for step in (0, 6, 32, 80, 160):
        if step:
            sign = 1 if step < 80 else -1
            for key in fleet.crafts:
                fleet.action(key, dict(
                    throttle=.23, differential_thrust=.09 * sign, rudder_deg=8 * sign,
                    elevator_deg=-4 * sign, aileron_deg=3 * sign, reverse_bucket=.21 if sign > 0 else .04,
                    ski_incidence_deg=2 * sign, ski_differential_deg=.7 * sign, aft_ski_incidence_deg=sign,
                ))
            for _ in range(step - last - 1):
                fleet.step()
        before = {key: {side: rpm(c, side) for side in ("port", "stbd")} for key, c in fleet.crafts.items()}
        if step:
            fleet.step()
        last = step
        for boat in fleet.public()["boats"]:
            key = boat["id"]
            assert boat["profile_id"] == PROFILES[key]
            feedback(fleet.crafts[key], boat, before[key])
            cases[key]["samples"].append(dict(boat=boat, relative=relative(fleet, key)))
    output.write_text(json.dumps(cases, allow_nan=False), encoding="utf-8")
    print("Verified 13 feedback channels on each hull at five solver samples")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
