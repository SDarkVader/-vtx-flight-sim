import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2]/'tools'))
import pytest

from vtx_pilot_mcp import measured_changes


@pytest.mark.parametrize("before,after,expected", [
    ({"tilt_feedback_deg": [[1, 2], [3, 4]], "rotor_rpm": [100, 200]},
     {"tilt_feedback_deg": [[1, 5], [2, 4]], "rotor_rpm": [110, 200]},
     {"tilt_feedback_deg[0][1]": 3, "tilt_feedback_deg[1][0]": -1, "rotor_rpm[0]": 10}),
    ({"leg_extension_m": 1.0, "pod_tilt_deg": 10},
     {"leg_extension_m": 1.5, "pod_tilt_deg": 8},
     {"leg_extension_m": 0.5, "pod_tilt_deg": -2}),
    ({"actuator_feedback_deg": {"rudder": 2, "elevator": 5}},
     {"actuator_feedback_deg": {"rudder": 4, "elevator": 1}},
     {"actuator_feedback_deg.rudder": 2, "actuator_feedback_deg.elevator": -4}),
    ({"vehicle_sensors": {"steer_deg": 1, "wing_sweep_deg": 5, "rotor_rpm": 100}},
     {"vehicle_sensors": {"steer_deg": 3, "wing_sweep_deg": 4, "rotor_rpm": 120}},
     {"vehicle_sensors.steer_deg": 2, "vehicle_sensors.wing_sweep_deg": -1,
      "vehicle_sensors.rotor_rpm": 20}),
])
def test_measured_changes(before, after, expected):
    assert measured_changes(before, after) == expected


def test_disabled_command_echo_and_truth_ignored():
    before = {"enabled": False, "command": {"steer_deg": 0}, "truth": {"rotor_rpm": 0}}
    after = {"enabled": False, "command": {"steer_deg": 5}, "truth": {"rotor_rpm": 100}}
    assert measured_changes(before, after) == {}


def test_unchanged_nested_mission_and_invalid_measurements():
    mission = {"phase": 2, "waypoint": {"index": 3}}
    before = {"mission": mission, "rotor_rpm": [1, float("nan"), True, 4, 5], "pod_tilt_deg": 2}
    after = {"mission": mission, "rotor_rpm": [float("inf"), 2, 3, False, 5], "leg_extension_m": 1}
    assert measured_changes(before, after) == {}
