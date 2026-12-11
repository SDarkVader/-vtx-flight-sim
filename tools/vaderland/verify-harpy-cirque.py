"""Check Northwest Cirque's staged Harpy and passive MuJoCo dynamics offline."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import sys
from zipfile import ZipFile

import mujoco
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "src"))

from vtx.cirque_stage import ARRIVAL_XY, BASE_FINGERPRINT, BASE_WORLD, STAGE_KEY
from vtx.harpy.plant import GRAVITY, MASS_KG, REFERENCE_SHA256, RIDE_HEIGHT_M, WING_SECTION_AREA_M2, Harpy
from vtx.live_server import world_fingerprint
from vtx.world import make_world


def contact_records(vehicle):
    result = []
    for index, part, target in vehicle.support_contacts():
        wrench = np.zeros(6)
        mujoco.mj_contactForce(vehicle.model, vehicle.data, index, wrench)
        result.append(dict(part=part, collider=target, normal_n=float(wrench[0])))
    return result


def reference_check(path):
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    assert digest == REFERENCE_SHA256
    with ZipFile(path) as archive:
        audit = json.loads(archive.read("Harpy_01_Mass_and_Joint_Audit.json"))
        verification = json.loads(archive.read("Harpy_01_Verification.json"))
        entries = sorted(archive.namelist())
    assert audit["body_mass_kg"] + audit["equipment_allocation_kg"] == MASS_KG
    return dict(archive_sha256=digest, archive_entries=entries, version_id=verification["versionId"],
                standing_assembly=audit["pose_results"]["standing"]["assembly"],
                operator_kg=audit["body_mass_kg"], frame_allocation_kg=audit["equipment_allocation_kg"],
                operator_reference_height_m=audit["reference_height_m"], archive_limitations=audit["limitations"])


def pressure_check(vehicle, world):
    # Initial poses and flows for this instrumented bench are outside player selection.
    d, m = vehicle.data, vehicle.model
    d.qpos[:3] = world.vaderland["cirque_stage"]["airborne_profile"][2]
    d.qpos[3:] = (1.0, 0.0, 0.0, 0.0)
    d.qvel[:] = (28.0, 0.0, -4.0, 0.0, 0.0, 0.0)
    mujoco.mj_forward(m, d)
    vehicle._apply_wing_loads()
    steady = vehicle._wing_forces.copy()
    assert steady[0, 2] > 0.0 and np.array_equal(steady[0], steady[1])
    assert float(steady.sum(axis=0) @ d.qvel[:3]) < 0.0
    assert d.qfrc_applied[4] != 0.0, "Off-centre pressure should produce a solver moment"
    steady_pitch_moment = float(d.qfrc_applied[4])
    d.qvel[:] = (28.0, 0.0, 0.0, 0.5, 0.0, 0.0)
    mujoco.mj_forward(m, d)
    vehicle._apply_wing_loads()
    roll = vehicle._wing_forces.copy()
    assert roll[0, 2] < 0 < roll[1, 2]
    assert d.qfrc_applied[3] < 0.0
    return dict(steady_wing_force_n=steady.tolist(), steady_pitch_moment_nm=steady_pitch_moment,
                roll_wing_force_n=roll.tolist(), opposing_roll_moment_nm=float(d.qfrc_applied[3]))


def drop_check(vehicle, world):
    # Gravity release immediately above the dry finish checks local contact and
    # passive inertia. It creates no player flight or recovery maneuver.
    d, m = vehicle.data, vehicle.model
    d.qpos[:3] = (*ARRIVAL_XY, world.terrain_z(*ARRIVAL_XY) + RIDE_HEIGHT_M + 0.45)
    d.qpos[3:] = (1.0, 0.0, 0.0, 0.0)
    d.qvel[:] = 0.0
    mujoco.mj_forward(m, d)
    initial = vehicle.snapshot()
    assert initial["supported"] is False
    impact = None
    for _ in range(800):
        prior_velocity = d.qvel[:3].copy()
        vehicle.step()
        contacts = contact_records(vehicle)
        if contacts and impact is None:
            impact = dict(snapshot=vehicle.snapshot(), precontact_velocity_enu_m_s=prior_velocity.tolist(),
                          skid_contacts=contacts)

    settled = vehicle.snapshot()
    settled_contacts = contact_records(vehicle)
    assert impact is not None and {item["collider"] for item in impact["skid_contacts"]} == {"terrain"}
    assert impact["precontact_velocity_enu_m_s"][2] < -2.0
    assert settled["speed_m_s"] < 0.005 and len(settled_contacts) >= 3
    assert math.isclose(sum(item["normal_n"] for item in settled_contacts), MASS_KG * GRAVITY, abs_tol=4)
    return dict(initial=initial, first_dry_contact=impact, settled=settled,
                settled_skid_contacts=settled_contacts)


def run(reference):
    base = make_world(BASE_WORLD)
    world = make_world(STAGE_KEY)
    baseline = world_fingerprint(base)
    assert baseline == BASE_FINGERPRINT and np.array_equal(base.heights, world.heights)
    vehicle = Harpy(world)
    assert vehicle.model.body_mass[vehicle.body_id] == MASS_KG
    assert vehicle.model.nu == 0
    initial = vehicle.snapshot()
    assert initial["phase"] == "staged" and initial["launch_available"] is False
    vehicle._apply_wing_loads()
    assert np.count_nonzero(vehicle.data.qfrc_applied) == 0
    for _ in range(400):
        vehicle.step()
    settled = vehicle.snapshot()
    contacts = contact_records(vehicle)
    assert len(contacts) == 4 and {item["collider"] for item in contacts} == {vehicle.ledge_id}
    assert settled["supported"] and settled["speed_m_s"] < 0.005
    assert math.isclose(sum(item["normal_n"] for item in contacts), MASS_KG * GRAVITY, abs_tol=2)
    try:
        Harpy(base)
    except ValueError:
        pass
    else:
        raise AssertionError("The baseline world accepted the Cirque-only Harpy variant")

    return dict(variant=initial["variant"], simulator="MuJoCo " + mujoco.__version__,
                world=world.environment_key, version=world.version, world_sha256=world_fingerprint(world),
                unchanged_baseline_world_sha256=baseline, source_audit=reference_check(reference),
                wing_planform_total_m2=2 * WING_SECTION_AREA_M2,
                powered_flight_available=False, initial_staged=initial,
                stable_ledge_support=dict(snapshot=settled, skid_contacts=contacts),
                prescribed_flow_fixture=pressure_check(vehicle, world),
                zero_thrust_dry_finish_drop_fixture=drop_check(vehicle, world))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reference", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    result = run(args.reference)
    with args.out.open("x", encoding="utf-8") as handle:
        json.dump(result, handle, indent=2, allow_nan=False)
        handle.write("\n")
    print(args.out)


if __name__ == "__main__":
    main()
