import hashlib
import json
import numpy as np
import pytest
from vtx import player_storage as storage


def test_model_storage_is_lossless_and_resists_truncation(tmp_path):
    root = tmp_path / 'evidence/flights'
    raw = b'<mujoco/>' * 2500
    sha = hashlib.sha256(raw).hexdigest()
    for name in ('a','b'):
        path = root / name
        path.mkdir(parents=True)
        storage.save_model(path,raw,sha)
        assert storage.read_model(path) == raw
    assert (root/'a/model.xml.gz').stat().st_size < len(raw)
    corrupt = root/'corrupt'
    corrupt.mkdir()
    (corrupt/'model.xml.gz').write_bytes((root/'a/model.xml.gz').read_bytes()[:-4])
    with pytest.raises(ValueError):
        storage.read_model(corrupt)
    assert storage.read_model(root/'a') == raw


def test_mountain_xml_bound_and_identity(tmp_path):
    import gzip
    run = tmp_path / "evidence/flights/mountain"
    run.mkdir(parents=True)
    model = b"<mujoco>" + b" " * (17_072_665 - 17) + b"</mujoco>"
    with pytest.raises(ValueError, match="identity"):
        storage.save_model(run, model, "0"*64)
    storage.save_model(run, model, hashlib.sha256(model).hexdigest())
    assert storage.read_model(run) == model
    assert storage.MAX_MODEL == 24 * 1024 * 1024
    oversize = b"x"*(storage.MAX_MODEL+1)
    with pytest.raises(ValueError, match="recording limit"):
        storage.save_model(run, oversize, hashlib.sha256(oversize).hexdigest())
    for name,raw in (("model.xml",oversize),("model.xml.gz",gzip.compress(oversize))):
        folder = tmp_path / name
        folder.mkdir()
        (folder/name).write_bytes(raw)
        with pytest.raises(ValueError, match="model size"):
            storage.read_model(folder)


def test_compact_geometry_check():
    a = np.arange(45360,dtype=np.float64).reshape(-1,3)
    stored = storage.packed_values(a)
    np.testing.assert_array_equal(a,storage.unpack_values(stored,a))
    with pytest.raises(ValueError):
        storage.unpack_values(stored, a[1:])


def test_recording_reserve_never_removes_history(tmp_path, monkeypatch):
    session = tmp_path / ('b'*32)
    session.mkdir()
    path = session / 'existing'
    path.write_bytes(b'sentinel')
    monkeypatch.setenv('VTX_PLAYER_BUDGET_MIB','256')
    for usage, blocked in ((0, False),(193,True)):
        _,status=storage.measure(session,usage*storage.MIB)
        assert status['blocked'] is blocked
    assert path.read_bytes()==b'sentinel'


def test_recording_switch_is_per_run(tmp_path,monkeypatch):
    from vtx import live_server as s
    monkeypatch.setenv('VTX_RECORDING_PROFILE','compact')
    lab=s.Laboratory(data_root=tmp_path)
    for engineering in (False,True,False):
        lab.start(s.Mission(airframe_variant='r6',engineering_recording=engineering))
        lab.integrate()
        assert lab.view()['recording_mode']==('engineering' if engineering else 'compact')
        run=lab.log_path
        lab.stop('per-run profile test')
        assert (run/'events.jsonl').is_file() is engineering
        assert (run/'model.xml.gz').is_file() is not engineering
        assert (run/'player.vtx').is_file() is not engineering


def test_world_geometry_is_verified_and_moving_rows_are_exact():
    from types import SimpleNamespace
    model = SimpleNamespace(geom_bodyid=np.array([0, 2, 0, 1]))
    values = np.arange(12.,dtype=float).reshape(4,3)
    stored = storage.pack_geometry(values,model)
    target = values.copy()
    target[[1,3]] = -1.
    assert storage.unpack_geometry(stored,target,model).tobytes() == values.tobytes()
    target[0,0] = -0.0
    with pytest.raises(ValueError,match="Fixed checkpoint"):
        storage.unpack_geometry(stored,target,model)


def test_explicit_pause_commits_once_and_retry_releases_recording(tmp_path,monkeypatch):
    import asyncio
    from unittest.mock import Mock
    from vtx import live_server as s
    monkeypatch.setenv("VTX_RECORDING_PROFILE","compact")
    lab=s.Laboratory(data_root=tmp_path)
    monkeypatch.setattr(s,"lab",lab)
    lab.start(s.Mission(airframe_variant="r6",engineering_recording=True))
    lab.stop("explicit")
    lab.retry(dict(expected_previous_run_id=lab.run_id))
    assert lab.audit_file.compact
    spy=Mock(wraps=lab.checkpoint)
    monkeypatch.setattr(lab,"checkpoint",spy)
    asyncio.run(s.operator(dict(paused=True,time_scale=.5)))
    spy.assert_called_once_with(force=True)
    state=json.loads(lab.checkpoint_path.read_bytes())
    assert state["paused"] and state["time_scale"]==.5
    lab.stop("end")


@pytest.mark.parametrize("variant", ["r6", "phantom-a10c"])
@pytest.mark.parametrize("engineering", [False, True])
def test_http_manual_actions_are_recorded_once(tmp_path, monkeypatch, variant, engineering):
    import asyncio
    from starlette.requests import Request
    from vtx import live_server as s, player_journal as journal
    monkeypatch.setenv("VTX_RECORDING_PROFILE", "compact")
    lab = s.Laboratory(data_root=tmp_path)
    monkeypatch.setattr(s, "lab", lab)
    lab.start(s.Mission(airframe_variant=variant, engineering_recording=engineering))
    action = dict(authority="manual", reason="Native control", expected_run_id=lab.run_id)
    if variant == "r6":
        action.update(engine=.75, collective_deg=[2.]*4, tilt_deg=[[0.,0.]]*4)
    else:
        action.update(schema="phantom-fbw-1", collective=.23)

    async def body():
        return dict(type="http.request", body=json.dumps(action).encode())

    reply = asyncio.run(s.action(Request(dict(type="http"), body)))
    assert reply["accepted"]
    for _ in range(20):
        lab.integrate()
    lab.stop("test")
    sidecar = lab.log_path / "pilot-api.jsonl"
    s.get_recorder(tmp_path).drain()
    if engineering:
        row = json.loads(sidecar.read_bytes())
        assert row["kind"] == "pilot_action_accepted" and row["payload"]["action"] == action
        return
    assert not sidecar.exists()
    summary = json.loads((lab.log_path / "summary.json").read_bytes())
    with (lab.log_path / journal.NAME).open("rb") as stream:
        events = [json.loads(row) for offset, block in journal._index(stream, summary)
                  for row in journal._read(stream, offset, block)[0]]
    applied = [e["payload"] for e in events if e["kind"] == "control_applied"]
    assert len(applied) == 1 and applied[0]["sequence"] == reply["sequence"]
