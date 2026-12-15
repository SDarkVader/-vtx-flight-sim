"""Feed one measured chassis slide to a headless renderer. No active flight."""
import argparse
import json
from pathlib import Path
import sys
import mujoco as mj

root = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(root / "src"), str(root / "native/runtime")]
from meridian_grade import make_meridian_world
from meridian_vehicles import Vehicle

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path)
args = parser.parse_args()
vehicle = Vehicle(root / "native/runtime", make_meridian_world(), "nevaldi-nv001")
vehicle.place([-3885., 0.], 90.)
vehicle.run_id = "offline-scrape-test"
vehicle.advance(120)
assert not vehicle.report.hull_contacts and vehicle._road_scrape() is None
# Deliberately tip the actual plant onto its side, first stationary then sliding.
vehicle.data.qpos[3:7] = [2**-.5, 2**-.5, 0., 0.]
vehicle.data.qvel[:] = 0.
mj.mj_forward(vehicle.model, vehicle.data)
assert vehicle._road_scrape() is None
vehicle.data.qvel[0] = 12.
mj.mj_forward(vehicle.model, vehicle.data)
vehicle.scrape = vehicle._road_scrape()
assert vehicle.scrape
with args.output.open("x", encoding="utf-8") as stream:
    json.dump(vehicle.snapshot(), stream)
assert "scrape" not in vehicle.snapshot()["meridian_vehicle"]
