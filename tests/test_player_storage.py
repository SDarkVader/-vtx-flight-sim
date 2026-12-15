import hashlib
from pathlib import Path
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
