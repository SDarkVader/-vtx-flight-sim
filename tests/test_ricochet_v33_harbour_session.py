"""Profile switches through the Vaderland harbour worker use only test snapshots."""

import hashlib
import json

import numpy as np
import pytest

from vtx.harbour_session import HarbourSession, _decode, _encode, _restart_boat
from vtx.harbour_trial import fleet_type
from vtx.world import make_world


def test_switching_the_first_vessel_preserves_moving_boat_water_and_scenery():
    world = make_world("vaderland-33")
    source = fleet_type(world)(world)
    selected, other = tuple(source.crafts)
    source.release(other)
    source.action(other, {"throttle": 0.4, "rudder_deg": 9.0})
    source.scenery.command(source.data, "west", False, False)
    for _ in range(4):
        source.step()
    source.reset_trial(other, "Course marker contact")
    original = _encode(source)

    result = _restart_boat(world, source, {"boatId": selected, "profile": "RC01-P1-R1"})
    assert _encode(source) == original
    assert result.crafts[selected].model_revision == "RC01-P1-R1"
    assert result.crafts[other].model_revision == "RC01-CA-0"
    assert result.crafts[other].command == source.crafts[other].command
    assert result.step_count == source.step_count
    assert result.data.time == source.data.time
    for name in ("h", "hu", "hv"):
        np.testing.assert_array_equal(getattr(result.water.shallow, name), getattr(source.water.shallow, name))
    for name in ("userdata", "mocap_pos", "mocap_quat"):
        np.testing.assert_array_equal(getattr(result.data, name), getattr(source.data, name))
    np.testing.assert_array_equal(result._pose(other)[0], source._pose(other)[0])
    np.testing.assert_array_equal(result._pose(other)[2], source._pose(other)[2])
    assert result.race_clocks[other].save() == source.race_clocks[other].save()
    assert result.race_fouls[other] == "Course marker contact"
    assert result.race_line_fouls[other] == "Course marker contact"


def test_worker_only_publishes_explicit_successful_profile_switches(tmp_path):
    world = make_world("vaderland-33")
    session = HarbourSession(tmp_path, world.environment_key)
    try:
        initial = session.act(world, "activate", {})
        selected = initial["selectedId"]
        initial_bytes = session.current.read_bytes()
        journal, = (session.directory / "harbour-journal").glob("*.jsonl")
        original_journal = journal.read_bytes()
        command = {"boatId": selected}
        with pytest.raises(ValueError, match="Select a Ricochet profile explicitly"):
            session.act(world, "set_profile", command)
        with pytest.raises(ValueError, match="no substitution"):
            session.act(world, "set_profile", {**command, "profile": "unknown"})
        assert session.current.read_bytes() == initial_bytes
        assert journal.read_bytes() == original_journal

        p1 = session.act(world, "set_profile", {**command, "profile": "RC01-P1-R1"})
        assert p1["boats"][0]["model_revision"] == "RC01-P1-R1"
        assert p1["boats"][1] == initial["boats"][1]
        rows = [json.loads(line) for line in journal.read_bytes().splitlines()]
        assert rows[-2]["kind"] == "sample"
        assert rows[-1]["kind"] == "restart"
        assert rows[-1]["request"]["profile"] == "RC01-P1-R1"
        assert rows[-1]["prior_checkpoint_sha256"] == hashlib.sha256(initial_bytes).hexdigest()
        assert rows[-1]["checkpoint_sha256"] == hashlib.sha256(session.current.read_bytes()).hexdigest()
        session.act(world, "save", {})
        h1 = session.act(world, "restart", {**command, "profile": "RC01-H1-R1"})
        assert h1["boats"][0]["model_revision"] == "RC01-H1-R1"
        restarted = session.act(world, "restart", command)
        assert restarted["boats"][0]["model_revision"] == "RC01-H1-R1"
        restored = session.act(world, "restore", {})
        assert restored["boats"] == p1["boats"]
        assert restored["water_surface"] == p1["water_surface"]
        history = list((session.directory / "harbour-history").glob("*.json.gz"))
        assert len(history) == 3
        assert initial_bytes in [path.read_bytes() for path in history]
        assert _decode(session.saved.read_bytes())["definitions"][0]["profile"] == "rc01-planing-3pt-v1"
    finally:
        session.close()
