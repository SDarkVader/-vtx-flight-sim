"""Bookmark storage and fallback checks. All files are isolated per test."""

import errno
from types import SimpleNamespace

import numpy as np
import pytest

from vtx import player_position as position


def session(tmp_path, variant="r6"):
    aircraft = SimpleNamespace(
        airframe_variant=variant, variant=variant, is_phantom=variant != "r6",
        data=SimpleNamespace(qpos=np.zeros(7), qvel=np.ones(6)), crashed=False,
        start_configuration="road", departure_heading_deg=112.123456789,
    )
    return SimpleNamespace(
        aircraft=aircraft, world=SimpleNamespace(environment_key=position.WORLD, seed=17, half=5000),
        _displayed_world_sha256="a" * 64, positions=position.Positions(tmp_path / "positions"),
    )


def save(lab, *, expected=None, x=1.123456789012345):
    config = "road" if lab.aircraft.is_phantom else ""
    return lab.positions.put(lab, [x, 2.0], 359.999999997, config, expected=expected)


@pytest.mark.parametrize("variant", ["phantom-a10d", "r6"])
def test_position_separate_aircraft_and_exact_round_trip(tmp_path, variant):
    lab = session(tmp_path, variant)
    saved = save(lab)
    assert saved == session(tmp_path, variant).positions.get(lab)
    other = session(tmp_path, "r6" if variant != "r6" else "phantom-a10d")
    assert other.positions.get(other) is None
    save(other, x=-45.)
    assert sorted(p.name for p in lab.positions.directory.iterdir()) == ["phantom-a10d.json", "r6.json"]
    assert lab.positions.get(lab, refresh=True) == saved
    assert set(saved) == {"schema", "variant", "world", "world_sha256", "seed", "xy_m", "heading_deg", "configuration"}


def test_position_conflicting_sessions_and_world_change(tmp_path):
    first, second = session(tmp_path), session(tmp_path)
    old = save(first)
    assert second.positions.get(second) == old
    fresh = save(first, x=4., expected=position.digest(old))
    with pytest.raises(ValueError, match="Another session"):
        save(second, x=9., expected=position.digest(old))
    assert second.positions.get(second, refresh=True) == fresh
    second._displayed_world_sha256 = "b" * 64
    assert second.positions.get(second) is None and second.positions.warning
    with pytest.raises(ValueError, match="Different aircraft or survey"):
        save(second)
    assert first.positions.get(first, refresh=True) == fresh


@pytest.mark.parametrize("payload", [b"{}", b"{", b"x" * 2048, b'{"position":{},"sha256":"99"}'])
def test_unreadable_position_retained(tmp_path, payload):
    lab = session(tmp_path)
    lab.positions.directory.mkdir()
    path = lab.positions.directory / "r6.json"
    path.write_bytes(payload)
    assert lab.positions.get(lab) is None and lab.positions.warning
    with pytest.raises(ValueError):
        save(lab)
    assert path.read_bytes() == payload


@pytest.mark.parametrize("operation", ["replace", "fsync"])
def test_interrupted_save_preserves_previous_and_can_retry(tmp_path, monkeypatch, operation):
    lab = session(tmp_path)
    old = save(lab)
    token = position.digest(old)

    def fail(*args):
        raise OSError(errno.ENOSPC, "disk full")

    with monkeypatch.context() as m:
        m.setattr(position.os, operation, fail)
        with pytest.raises(OSError, match="disk full"):
            save(lab, expected=token, x=14.)
    assert lab.positions.get(lab, refresh=True) == old
    assert [p.name for p in lab.positions.directory.iterdir()] == ["r6.json"]
    assert save(lab, expected=token, x=14.)["xy_m"] == [14., 2.]


@pytest.mark.parametrize("bad", [True, float("nan"), float("inf"), -4999.])
def test_invalid_position_never_replaces_a_good_one(tmp_path, bad):
    lab = session(tmp_path)
    old = save(lab)
    with pytest.raises(ValueError):
        save(lab, expected=position.digest(old), x=bad)
    assert lab.positions.get(lab, refresh=True) == old


@pytest.mark.parametrize("crashed", [True, False])
def test_crash_and_airborne_end_skip_invalid_ground_and_never_save_current_pose(tmp_path, crashed):
    lab = session(tmp_path)
    lab.aircraft.crashed = crashed
    run = position.PositionRun(dict(airframe_variant="r6", departure=[7., 8.]), lab)
    run.settled = ([12., 54.], 44.)
    probes = []
    with pytest.raises(ValueError, match="No supported restart"):
        run.save(lab, lambda *args: probes.append(args) or False)
    assert probes == [([12., 54.], 44.), ([7., 8.], lab.aircraft.departure_heading_deg)]
    assert not lab.positions.directory.exists()
    point = run.save(lab, lambda xy, heading: xy == [7., 8.])
    assert point["xy_m"] == [7., 8.] and point["heading_deg"] == lab.aircraft.departure_heading_deg
    run = position.PositionRun(dict(airframe_variant="r6", departure=[7., 8.]), lab)
    run.settled = ([12., 54.], 44.)
    assert run.save(lab, lambda *_: True)["xy_m"] == [12., 54.]


def test_unchanged_retry_skips_replacement_and_still_detects_a_concurrent_change(tmp_path, monkeypatch):
    lab = session(tmp_path)
    old = save(lab)
    expected = position.digest(old)

    def unexpected(*args, **kwargs):
        pytest.fail("No temporary bookmark should be written for an unchanged retry")

    with monkeypatch.context() as m:
        m.setattr(position.tempfile, "NamedTemporaryFile", unexpected)
        assert save(lab, expected=expected) == old
    newer = save(session(tmp_path), expected=expected, x=9.)
    with pytest.raises(ValueError, match="Another session"):
        save(lab, expected=expected)
    assert lab.positions.get(lab, refresh=True) == newer


@pytest.mark.parametrize("variant", ["phantom-a10d", "r6"])
@pytest.mark.parametrize("endpoint", ["mission", "retry", "restart_flight", "model_preview"])
def test_changed_bookmark_rejected_at_inspection_commit(tmp_path, monkeypatch, variant, endpoint):
    """Simulate a separate session saving during the final fingerprint, after placement."""
    import asyncio
    from vtx import live_server as server
    from vtx.phantom import identity

    lab = server.Laboratory.__new__(server.Laboratory)
    initial = session(tmp_path, variant)
    lab._world = initial.world
    lab._world.id, lab._world.version = "test", 1
    lab._world.surface_z = lambda *_: 0.
    lab.aircraft, lab.positions = initial.aircraft, initial.positions
    lab._displayed_world_sha256 = initial._displayed_world_sha256
    lab.inspection_path = tmp_path / "inspection-selection.json"
    previous = b'{"request":{}}'
    lab.inspection_path.write_bytes(previous)
    lab._select_world = lambda *_: pytest.fail("Stale selection reached the world commit")
    lab.inspection_selection_known = True
    lab.active = lab.recovery_blocked = False
    lab.run_id, lab.preview_generation = "previous", 0
    old = save(lab)
    token = position.digest(old)
    request = dict(airframe_variant=variant, position_sha256=token)
    candidate = SimpleNamespace(world=lab.world, is_phantom=variant != "r6", experimental_overrides={},
                                provenance=dict(render_asset="test", model_xml_sha256="test"))
    monkeypatch.setattr(server, "lab", lab)
    monkeypatch.setattr(server, "Aircraft", lambda *a, **kw: candidate)
    monkeypatch.setattr(server.phantom_live, "make_aircraft", lambda *a: candidate)
    monkeypatch.setattr(identity, "verify", lambda *a, **kw: {"pinned": False})
    monkeypatch.setattr(server, "landing_support", lambda *_: SimpleNamespace(valid=True, terrain_z_m=0.))
    monkeypatch.setattr(server, "place_at_departure", lambda *_: None)
    monkeypatch.setattr(server, "asset_sha256", lambda _: "test")
    monkeypatch.setattr(server, "server_frontend_manifest", lambda: {})
    monkeypatch.setattr(server, "_UNIFIED_VADERLAND", False)
    monkeypatch.delenv("VTX_ENFORCE_RELEASE", raising=False)

    def replace_bookmark(*_):
        save(session(tmp_path, variant), expected=token, x=77.)
        return {"displayed_world_sha256": lab._displayed_world_sha256}

    monkeypatch.setattr(server, "environment_identity", replace_bookmark)
    if endpoint == "mission":
        request = server.Mission(**request)
    elif endpoint == "restart_flight":
        lab.active, lab.position_run = True, object()
        lab.time_scale, lab.authority, lab.pilot_epoch = 1., "manual", 0
        lab.mission = dict(destination=[0., 1.])

        def finish():
            lab.active, lab.position_run = False, None
            lab.retry_hint = dict(request=dict(airframe_variant=variant))
            return old

        lab.finish_position = finish
        request = dict(run_id=lab.run_id)
    with pytest.raises(server.HTTPException) as error:
        asyncio.run(getattr(server, endpoint)(request))
    assert error.value.status_code == 409 and "Saved position changed" in error.value.detail
    assert lab.aircraft is initial.aircraft and not lab.active and lab.run_id == "previous"
    assert lab.inspection_path.read_bytes() == previous
    assert not lab.inspection_path.with_suffix(".tmp").exists()
    assert lab.positions.get(lab, refresh=True)["xy_m"] == [77., 2.]


def test_inspection_commit_excludes_writers_and_releases_lock(tmp_path, monkeypatch):
    import json
    from vtx import live_server as server

    lab = session(tmp_path)
    lab.inspection_selection_known = True
    lab.active = lab.recovery_blocked = False
    lab.selected_position = server.Laboratory.selected_position.__get__(lab)
    lab.inspection_path = tmp_path / "inspection-selection.json"
    lab.world.id, lab.world.version = "test", 1
    lab.aircraft.world = lab.world
    lab.aircraft.provenance = dict(render_asset="test", model_xml_sha256="test")
    token = position.digest(save(lab))
    request = server.Mission(airframe_variant="r6", position_sha256=token)
    monkeypatch.setattr(server, "asset_sha256", lambda _: "test")
    monkeypatch.setattr(server, "server_frontend_manifest", lambda: {})
    monkeypatch.setattr(server, "environment_identity", lambda *_: {})
    replace = position.os.replace

    def check_lock(src, dest):
        assert dest == lab.inspection_path
        with pytest.raises(OSError):
            save(session(tmp_path), expected=token)
        replace(src, dest)

    with monkeypatch.context() as m:
        m.setattr(position.os, "replace", check_lock)
        server.Laboratory._remember_inspection_selection(lab, request, lab.aircraft, lab.world)
    assert "position_sha256" not in json.loads(lab.inspection_path.read_bytes())["request"]
    assert save(session(tmp_path), expected=token, x=17.)["xy_m"] == [17., 2.]
