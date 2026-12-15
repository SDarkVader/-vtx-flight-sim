"""Player mode keeps solver state, controls, observations and all 100 Hz rows."""
import json
from pathlib import Path
import subprocess
import sys

import numpy as np
import pytest
from vtx import live_server as server, player_journal as pj
from vtx.phantom.controls import PhantomAction


@pytest.mark.parametrize('variant', ['r6', 'phantom-a10c'])
def test_player_park_resume_and_exact_evidence(tmp_path, monkeypatch, variant):
    monkeypatch.setenv('VTX_RECORDING_PROFILE', 'player')
    lab = server.Laboratory(data_root=tmp_path)
    lab.start(server.Mission(airframe_variant=variant))
    run = lab.run_id
    path = lab.log_path / pj.NAME
    for _ in range(241):
        lab.integrate()
    if variant == 'r6':
        lab.accept_action(server.Action(authority='manual', reason='Pending', engine=.5,
                                        collective_deg=[2]*4, tilt_deg=[[0,0]]*4))
    else:
        lab.accept_action(PhantomAction.model_validate(dict(schema='phantom-fbw-1', authority='manual',
                                                             reason='Pending', wing='deploy')))
    position = lab.aircraft.data.qpos.copy()
    lab.save_flight_for_switching(run)
    assert not (lab.log_path / 'events.jsonl').exists()
    assert server.read_replay_frames(path)['frames']
    monkeypatch.setenv('VTX_RECORDING_PROFILE', 'engineering')
    lab.restore_saved_flight(run)
    assert lab.active and lab.paused
    np.testing.assert_array_equal(position, lab.aircraft.data.qpos)
    assert lab.next_pending_action == 0
    lab.paused = False
    for _ in range(210):
        lab.integrate()
    assert lab.next_pending_action == 1
    lab.checkpoint(force=True)
    last = lab.checkpoint_path.read_bytes()
    lab.audit_file.close()
    restored = server.Laboratory(data_root=tmp_path)
    assert restored.active and restored.paused, restored.error
    assert restored.checkpoint_path.read_bytes() == last
    restored.stop('fixture')
    summary = json.loads((path.parent/'summary.json').read_bytes())
    legacy = tmp_path / 'old.jsonl'
    csv = []
    with legacy.open('wb') as file, path.open('rb') as stream:
        for offset, block in pj._index(stream, summary):
            rows, steps = pj._read(stream, offset, block)
            for row in rows:
                file.write(row+b'\n')
            csv.extend(steps)
    events = [json.loads(row) for row in legacy.read_bytes().splitlines()]
    assert [r['kind'] for r in events if r['kind'] in ('control_applied', 'pilot_decision')] == [
        'pilot_decision', 'control_applied']
    if variant != 'r6':
        assert len(csv) == 451 // 4 + 1
        assert sum(row.startswith(b't,x,y') for row in csv) == 1
    for limit in (2, 3, 7, 1200):
        a = server.read_replay_frames(path, limit)
        b = server.read_replay_frames(legacy, limit)
        for key in ('frames', 'sampling_stride', 'total_frames', 'downsampled'):
            assert a[key] == b[key]
        assert server.read_decision_timeline(path, limit) == server.read_decision_timeline(legacy, limit)


def test_power_loss_after_journal_fsync(tmp_path):
    # Exit without Python shutdown after the second block flush and before publication.
    code = """
import os, sys
from pathlib import Path
from vtx import player_journal as p
run = Path(sys.argv[1])
writer = p.Journal(run)
writer.record(dict(kind='mission_start', t_s=0.))
writer.seal(p.encode(dict(run_id=run.name, physics=dict(time=0))), 0., run/'cp.json')
writer.record(dict(kind='authority_change', t_s=1.))
p._write_atomic=lambda *_: os._exit(19)
writer.seal(p.encode(dict(run_id=run.name, physics=dict(time=1))), 1., run/'cp.json')
"""
    root = Path(__file__).resolve().parents[1]
    import os
    proc = subprocess.run([sys.executable, '-c', code, str(tmp_path)],
                          env={**os.environ, 'PYTHONPATH': str(root/'src')}, timeout=30)
    assert proc.returncode == 19
    path = tmp_path/pj.NAME
    before = path.read_bytes()
    cp = json.loads((tmp_path/'cp.json').read_bytes())
    pj.verify(tmp_path, cp, False)
    writer = pj.Journal(tmp_path, cp['recording'])
    writer.record(dict(kind='flight_checkpoint_restored', t_s=0.))
    writer.seal(pj.encode(dict(run_id=tmp_path.name, physics=dict(time=0))), 0., tmp_path/'summary.json')
    assert path.read_bytes().startswith(before)
    new = json.loads((tmp_path/'summary.json').read_bytes())
    pj.verify(tmp_path, new, False)
    assert not pj.history(path, 10, timeline=True)[0]


@pytest.mark.parametrize('fault', ['fsync', 'replace', 'disk'])
def test_failed_publication_leaves_previous_commit(tmp_path, monkeypatch, fault):
    doc = dict(run_id=tmp_path.name, physics=dict(time=0))
    writer = pj.Journal(tmp_path)
    cp = tmp_path/'cp.json'
    writer.seal(pj.encode(doc), 0., cp)
    before = cp.read_bytes()
    writer.record(dict(kind='authority_change', t_s=0.))
    def fail(*args):
        raise OSError(28, 'fault injection')
    with monkeypatch.context() as m:
        if fault == 'disk':
            m.setattr(pj, '_append', fail)
        else:
            m.setattr(pj.os, fault, fail)
        with pytest.raises(OSError):
            writer.seal(pj.encode(doc), 0., cp)
    assert cp.read_bytes() == before
    pj.verify(tmp_path, json.loads(before), False)


def test_corruption_and_stale_checkpoint_refused(tmp_path):
    writer = pj.Journal(tmp_path)
    writer.record(dict(kind='mission_start', t_s=0.))
    with pytest.raises(ValueError):
        writer.record(dict(kind='observation', t_s=-1.))
    doc = dict(run_id=tmp_path.name, physics=dict(time=0))
    doc['recording'] = writer.seal(pj.encode(doc), 0.)
    pj.verify(tmp_path, doc, False)
    with pytest.raises(ValueError):
        pj.verify(tmp_path, {**doc, 'different':True}, False)
    blob = writer.path.read_bytes()
    writer.path.write_bytes(blob[:-1] + bytes([blob[-1] ^ 1]))
    with pytest.raises(ValueError):
        pj.verify(tmp_path, doc, False)
    assert pj.selected('colin') is False
