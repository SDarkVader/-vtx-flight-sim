"""Append-only indexed player recordings, paired with the existing solver checkpoint.

One compressed block per checkpoint. The only commit point is atomic publication
of the checkpoint (or terminal summary), which names a SHA-256 linked chain.
A killed writer can leave unreachable bytes. Never truncate or resume from them.
The engineering recorder is independent and retains its original file formats.
"""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
import json
import math
import os
from pathlib import Path
import zlib

NAME = 'player.vtx'
PROFILE = 'vtx-player-1'
COMPACT = 'vtx-player-2'
PROFILES = (PROFILE, COMPACT)
PHANTOM_BODIES = ('airframe', 'cabin', 'pod_FL', 'pod_FR', 'pod_RL', 'pod_RR',
                  'pod_FL_wheel', 'pod_FR_wheel', 'pod_RL_wheel', 'pod_RR_wheel')
LIMIT = 32 * 1024 * 1024
TIMELINE = frozenset(('objective_changed', 'objective_completed', 'pilot_decision', 'pilot_handover',
                      'pilot_takeover_pending', 'pilot_takeover_applied', 'pilot_provider_failed',
                      'pending_pilot_failed', 'authority_change', 'supported_landing_observed', 'sortie_end'))
POOL = ThreadPoolExecutor(max_workers=1, thread_name_prefix='player-journal')


def encode(obj):
    return json.dumps(obj, separators=(',', ':'), allow_nan=False, default=float).encode()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def selected(authority):
    profile = os.environ.get('VTX_RECORDING_PROFILE', 'engineering')
    if profile not in ('engineering', 'player', 'compact'):
        raise ValueError('Unknown VTX recording profile')
    return profile in ('player', 'compact') and authority == 'manual'


def compact_selected():
    return os.environ.get('VTX_RECORDING_PROFILE') == 'compact'


def _keep(mapping, keys):
    return {key: mapping[key] for key in keys if key in mapping}


def replay_pose(snapshot):
    """Native replay_identity.gd and the recorded R6/Phantom visual inputs only."""
    view = _keep(snapshot, ('t_s', 'variant', 'config_sha256', 'fuel_kg', 'pitch_deg',
                            'rotor_spin_rad_s', 'airflow_body_m_s'))
    view['provenance'] = _keep(snapshot['provenance'], (
        'airframe_variant', 'model_xml_sha256', 'config_sha256', 'ledger_sha256', 'render_asset'))
    bodies = snapshot['body_poses']
    if 'phantom' in snapshot:
        bodies = _keep(bodies, PHANTOM_BODIES)
        view['mass'] = _keep(snapshot.get('mass', {}), ('cg_world_m',))
        view['phantom'] = _keep(snapshot['phantom'], (
            'joints', 'drs_deg', 'fan_rpm', 'fan_rpm_max', 'fan_thrust_max_n', 'wheel_collision_geometry',
            'booster_thrust_max_n', 'booster_vector_deg', 'booster_vector_yaw_deg'))
        for key, tag in (('propulsors', 'pod'), ('boosters', 'side')):
            view[key] = [_keep(item, (tag, 'thrust_n')) for item in snapshot.get(key, ())]
    view['body_poses'] = bodies
    return view


def compact_event(kind, payload):
    """Retain ordered application and authority receipts without copying sensor packets."""
    if kind == 'pilot_decision':
        return dict(sequence=payload['sequence'], apply_t_s=payload['apply_t_s'],
                    issued=_keep(payload['issued'], ('authority', 'pilot_id', 'pilot_epoch')))
    if kind == 'control_applied':
        return dict(_keep(payload, ('sequence', 'applied_sim_t_s')),
                    requested={k: v for k, v in payload['requested'].items() if k not in
                               ('reason', 'expected_run_id', 'pilot_run_id', 'observation_id')})
    if kind == 'mission_start':
        return _keep(payload, ('run_id', 'operator', 'recording_profile'))
    if kind == 'sortie_end':
        return _keep(payload, ('outcome', 'reason', 'landing_assessment'))
    if kind in ('observation', 'aircraft_identity', 'phantom_run_keys', 'rejected_pilot_action'):
        return None
    return payload


def _write_atomic(target, body):
    temporary = target.with_suffix('.tmp')
    with temporary.open('wb') as stream:
        stream.write(body)
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temporary, target)


def _append(path, previous, data, info, document, target):
    packed = zlib.compress(data, 2)
    header = encode(dict(info, previous=previous, payload=digest(packed), size=len(packed),
                         run_id=path.parent.name, document=digest(document)))
    with path.open('ab') as stream:
        offset = stream.tell()
        stream.write(header)
        stream.write(packed)
        stream.flush()
        os.fsync(stream.fileno())
    head = dict(profile=info.get('profile', PROFILE), offset=offset, length=len(header), sha256=digest(header))
    if target is not None:
        # Same serialized checkpoint bytes are used for the commitment and disk.
        _write_atomic(target, document[:-1] + b',"recording":' + encode(head) + b'}')
    return head


class Journal:
    """At most one sealed block in flight and one bounded accumulating block."""
    def __init__(self, directory, head=None, *, time_s=0, compact=False):
        self.path = directory / NAME
        if head is None:
            self.path.open('xb').close()
        self.profile = head['profile'] if head else (COMPACT if compact else PROFILE)
        self.compact = self.profile == COMPACT
        self.last_pose = None
        self.head = head
        self.pending = None
        self.steps = io.StringIO()
        self.last = time_s
        self._clear()

    def _clear(self):
        self.rows = []
        self.size = self.audits = self.significant = 0
        self.start = self.last
        self.steps.seek(0)
        self.steps.truncate()

    def pose_due(self, time_s, final=False):
        if not self.compact or self.last_pose is None:
            return True
        return time_s > self.last_pose + 1e-8 if final else time_s >= self.last_pose + 0.5 - 1e-8

    def record(self, row):
        t = row['t_s']
        if not math.isfinite(t) or t < self.last - 1e-8:
            raise ValueError('Player event clock regressed')
        if self.compact:
            kind = row['kind']
            if kind in ('physics_audit', 'replay_pose'):
                if not self.pose_due(t, final=kind == 'replay_pose'):
                    return
                row = dict(kind='replay_pose', t_s=t, payload=replay_pose(row['payload']))
            else:
                payload = compact_event(kind, row['payload'])
                if payload is None:
                    return
                row = dict(kind=kind, t_s=t, payload=payload)
        raw = encode(row) + b'\n'
        if self.size + self.steps.tell() + len(raw) > LIMIT:
            raise OSError('Player recording buffer full. Pause and save before continuing.')
        self.last = t
        self.rows.append(raw)
        self.size += len(raw)
        if row['kind'] == 'replay_pose':
            self.last_pose = t
        self.audits += row['kind'] in ('physics_audit', 'replay_pose')
        self.significant += row['kind'] in TIMELINE

    def drain(self):
        if self.pending is not None:
            self.head = self.pending.result()
            self.pending = None

    def seal(self, document, time_s, target=None, *, force=True):
        self.drain()
        if not math.isfinite(time_s) or time_s + 1e-8 < self.last:
            raise ValueError('Player checkpoint clock regressed')
        steps = self.steps.getvalue().encode()
        data = b''.join(self.rows) + steps
        if len(data) > LIMIT:
            raise OSError('Player checkpoint block exceeds storage limit')
        info = dict(start=self.start, end=time_s, audits=self.audits, timeline=self.significant,
                    split=self.size, raw=len(data))
        if self.compact:
            if steps:
                raise ValueError('Unexpected compact step telemetry')
            info['profile'] = COMPACT
        self.pending = POOL.submit(_append, self.path, self.head, data, info, document, target)
        self.last = time_s
        self._clear()
        if force:
            self.drain()
        return self.head

    def close(self):
        self.drain()
        self.steps.close()


def _blocks(stream, head, document):
    """Read only the authenticated index. Payloads are validated when fetched."""
    bound = os.fstat(stream.fileno()).st_size
    run_id = Path(stream.name).parent.name
    expected_end = None
    first = True
    profile = head.get('profile') if isinstance(head, dict) else None
    while True:
        if not isinstance(head, dict) or profile not in PROFILES or head.get('profile') != profile:
            raise ValueError('Unknown player journal schema')
        offset, length = head['offset'], head['length']
        if type(offset) is not int or type(length) is not int or not (
                0 <= offset < bound and 0 < length <= 4096 and offset + length <= bound):
            raise ValueError('Invalid player journal offset')
        stream.seek(offset)
        raw = stream.read(length)
        if digest(raw) != head['sha256']:
            raise ValueError('Corrupt player index')
        block = json.loads(raw)
        size = block['size']
        if (block.get('profile', PROFILE) != profile
                or not isinstance(size, int) or not 0 < size <= LIMIT * 2 or offset + length + size > bound
                or not 0 <= block['split'] <= block['raw'] <= LIMIT
                or block['run_id'] != run_id or not math.isfinite(block['end'])
                or not 0 <= block['start'] <= block['end'] + 1e-8
                or (expected_end is not None and expected_end != block['end'])
                or (first and digest(document) != block['document'])):
            raise ValueError('Invalid player evidence boundary or checkpoint identity')
        first = False
        bound, expected_end = offset, block['start']
        yield offset + length, block
        head = block['previous']
        if head is None:
            if offset != 0 or expected_end != 0:
                raise ValueError('Missing start of player journal')
            return


def _read(stream, offset, block):
    stream.seek(offset)
    packed = stream.read(block['size'])
    if digest(packed) != block['payload']:
        raise ValueError('Corrupt player data')
    try:
        decoder = zlib.decompressobj()
        raw = decoder.decompress(packed, LIMIT + 1)
    except zlib.error as exc:
        raise ValueError('Unreadable player data') from exc
    if len(raw) != block['raw'] or not decoder.eof or decoder.unused_data:
        raise ValueError('Incomplete player data')
    split = block['split']
    return raw[:split].splitlines(), raw[split:].splitlines()


def _index(stream, state):
    return list(reversed(list(_blocks(stream, state['recording'],
                                      encode({k: v for k, v in state.items() if k != 'recording'})))))


def verify(directory, state, phantom):
    """Validate the entire committed chain before restoring any live state."""
    clock = state['plant' if phantom else 'physics']['time']
    path = directory / NAME
    if directory.name != state['run_id'] or path.resolve(strict=True) != path.absolute():
        raise ValueError('Invalid player journal path')
    compact = state['recording']['profile'] == COMPACT
    columns = None
    last_step = last_event = -1.
    counts = 0
    with path.open('rb') as stream:
        blocks = _index(stream, state)
        if clock != blocks[-1][1]['end']:
            raise ValueError('Player journal does not match checkpoint time')
        for offset, block in blocks:
            rows, steps = _read(stream, offset, block)
            audits = significant = 0
            for raw in rows:
                row = json.loads(raw)
                t = row['t_s']
                if not last_event <= t <= block['end'] + 1e-8:
                    raise ValueError('Invalid player evidence clock')
                last_event = t
                if compact and row['kind'] in ('physics_audit', 'observation'):
                    raise ValueError('Unexpected compact event')
                audits += row['kind'] == ('replay_pose' if compact else 'physics_audit')
                significant += row['kind'] in TIMELINE
            if audits != block['audits'] or significant != block['timeline']:
                raise ValueError('Player event index differs from recording')
            for line in steps:
                values = line.decode().split(',')
                if not phantom or compact:
                    raise ValueError('Unexpected player step telemetry')
                if columns is None:
                    if values[0] != 't':
                        raise ValueError('Missing step telemetry header')
                    columns = values
                    continue
                t = float(values[0])
                if len(values) != len(columns) or not last_step < t <= block['end'] + 1e-6:
                    raise ValueError('Invalid player step evidence clock')
                last_step = t
                counts += 1
    if phantom and not compact and counts != state['plant']['step_count'] // 4:
        raise ValueError('Missing player step telemetry')
    return columns


def _document(path):
    run = path.parent
    pilot = run.parents[2] / 'pilot'
    for candidate in (run / 'summary.json', pilot / 'saved-flights' / (run.name + '.json'),
                      pilot / 'live-flight-checkpoint.json'):
        if candidate.is_file() and candidate.resolve(strict=True) == candidate.absolute():
            state = json.loads(candidate.read_bytes())
            if state['run_id'] == run.name:
                return state
    raise ValueError('No committed player evidence for this flight')


def history(path, limit, *, timeline=False, start=0., end=math.inf):
    """Seek selected blocks by audit ordinal or timestamp, or tail the timeline."""
    if type(limit) is not int or not (1 if timeline else 2) <= limit <= 10000 or not 0 <= start <= end:
        raise ValueError('Invalid player history request')
    if path.resolve(strict=True) != path.absolute():
        raise ValueError('Invalid player history path')
    with path.open('rb') as stream:
        blocks = [(offset, b) for offset, b in _index(stream, _document(path))
                  if b['start'] <= end and b['end'] >= start]
        key = 'timeline' if timeline else 'audits'
        total = sum(b[key] for _, b in blocks)
        stride = 1
        if timeline:
            indices = range(max(0, total - limit), total)
        else:
            while (total + stride - 1) // stride > limit:
                stride *= 2
            indices = list(range(0, total, stride))
            if total and indices[-1] != total - 1:
                if len(indices) >= limit:
                    indices.pop()
                indices.append(total - 1)
        result = []
        i = ordinal = 0
        for offset, block in blocks:
            if i < len(indices) and indices[i] < ordinal + block[key]:
                rows, _ = _read(stream, offset, block)
                for raw in rows:
                    # Laboratory writes kind first. Avoid decoding unselected large
                    # engineering records; alternate JSON key orders remain valid.
                    if raw.startswith(b'{"kind":"'):
                        kind = raw[9:raw.index(b'"', 9)].decode()
                    else:
                        kind = json.loads(raw)['kind']
                    if (kind in TIMELINE if timeline else kind in ('physics_audit', 'replay_pose')):
                        if i < len(indices) and ordinal == indices[i]:
                            row = json.loads(raw)
                            if start <= row['t_s'] <= end:
                                result.append(row)
                            i += 1
                        ordinal += 1
            else:
                ordinal += block[key]
        if i != len(indices):
            raise ValueError('Incomplete player index')
        return result, total, stride
