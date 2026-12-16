"""Offline coverage for packaged pilot discovery and native command receipts."""
from io import BytesIO
import json

import pytest

from tools import vtx_pilot_mcp as pilot


PROFILE = 'VTX Road Native abcdef123456'
TOKEN = 'test-only_' * 4


@pytest.fixture(autouse=True)
def package(tmp_path, monkeypatch):
    monkeypatch.delenv('VTX_NATIVE_DATA_ROOT', raising=False)
    root = tmp_path / 'package'
    root.mkdir()
    (root / 'override.cfg').write_text(
        f'[application]\nconfig/custom_user_dir_name="{PROFILE}"\n', encoding='utf-8-sig')
    monkeypatch.setenv('APPDATA', str(tmp_path / 'profiles'))
    monkeypatch.setattr(pilot, '__file__', str(root / 'game' / 'tools' / 'vtx_pilot_mcp.py'))
    monkeypatch.setattr(pilot, 'URL', 'http://unused.invalid')
    monkeypatch.setattr(pilot, 'TOKEN', 'unused')
    monkeypatch.setattr(pilot, 'native_build', True)
    monkeypatch.setattr(pilot, 'native_session', None)
    monkeypatch.setattr(pilot, 'seat', dict(run_id=None, epoch=None))
    monkeypatch.setattr(pilot, 'last_instruments', None)
    monkeypatch.setattr(pilot, 'reviewed_status', None)
    monkeypatch.setattr(pilot, 'PILOT_ID', 'offline-pilot')
    monkeypatch.setattr(pilot, 'urlopen', lambda *a, **kw: pytest.fail('Unexpected transport'))
    return root


def ready(tmp_path, name='a' * 32, profile=PROFILE, **overrides):
    folder = tmp_path / 'profiles' / profile / 'sessions' / name
    folder.mkdir(parents=True)
    record = dict(port=32109, token=TOKEN)
    record.update(overrides)
    (folder / 'ready.json').write_text(json.dumps(record), encoding='utf-8')
    return folder


@pytest.mark.parametrize('end', ['stop', 'remove'])
def test_native_build_binds_once_and_never_follows_replacement(tmp_path, monkeypatch, end):
    ready(tmp_path, profile='VTX Road Native 111111111111')
    ready(tmp_path, name='not-a-session')
    (ready(tmp_path, name='b' * 32) / 'stop-server.flag').touch()
    selected = ready(tmp_path)
    calls = []

    def transport(request, timeout):
        calls.append(request.full_url)
        assert request.get_header('Authorization') == f'Bearer {TOKEN}'
        return BytesIO(b'{"run_id":"selected"}')

    monkeypatch.setattr(pilot, 'urlopen', transport)
    assert pilot.call('/api/pilot/status') == {'run_id': 'selected'}
    assert pilot.native_session == selected
    if end == 'stop':
        (selected / 'stop-server.flag').touch()
    else:
        (selected / 'ready.json').unlink()
    ready(tmp_path, name='c' * 32, port=32110)
    with pytest.raises(RuntimeError):
        pilot.call('/api/pilot/status')
    assert calls == ['http://127.0.0.1:32109/api/pilot/status']


@pytest.mark.parametrize('scenario', ['other_build', 'ambiguous', 'stopped', 'bad_profile', 'custom_root', 'missing_appdata'])
def test_build_discovery_fails_closed(package, tmp_path, monkeypatch, scenario):
    ready(tmp_path, profile='VTX Road Native 111111111111')
    if scenario != 'other_build':
        selected = ready(tmp_path)
        if scenario == 'ambiguous':
            ready(tmp_path, name='b' * 32)
        elif scenario == 'stopped':
            (selected / 'stop-server.flag').touch()
        elif scenario == 'custom_root':
            monkeypatch.setenv('VTX_NATIVE_DATA_ROOT', str(tmp_path / 'custom'))
        elif scenario == 'bad_profile':
            (package / 'override.cfg').write_text('config/custom_user_dir_name="VTX Road Native"\n')
        else:
            monkeypatch.delenv('APPDATA')
    with pytest.raises(RuntimeError):
        pilot.call('/api/pilot/status')
    assert pilot.native_session is None


@pytest.mark.parametrize('bad', [
    {'port': True}, {'port': '32109'}, {'port': 0}, {'port': 65536},
    {'token': 'short'}, {'token': None}, {'token': TOKEN + '\n'},
])
def test_bad_readiness_cannot_bind_or_expose_token(tmp_path, bad):
    folder = ready(tmp_path, **bad)
    with pytest.raises(RuntimeError) as failure:
        pilot.connect_native(folder)
    assert TOKEN not in str(failure.value)
    assert pilot.native_session is None
    assert (pilot.URL, pilot.TOKEN) == ('http://unused.invalid', 'unused')


def test_explicit_session_resolves_ambiguity_but_rejects_closed_session(tmp_path, package):
    first = ready(tmp_path)
    second = ready(tmp_path, name='b' * 32, port=32110)
    with pytest.raises(RuntimeError):
        pilot.session_for_build(package)
    (first / 'stop-server.flag').touch()
    with pytest.raises(RuntimeError):
        pilot.connect_native(first)
    pilot.connect_native(second)
    assert pilot.native_session == second
    assert pilot.URL == 'http://127.0.0.1:32110'


def test_native_seat_cannot_override_manual_authority(tmp_path, monkeypatch):
    pilot.connect_native(ready(tmp_path))

    def call(path, payload=None):
        assert path in ('/api/pilot/status', '/api/observe') and payload is None
        return dict(active=True, authority='manual', run_id='one', vehicle_family='r6', pilot_epoch=0)

    monkeypatch.setattr(pilot, 'call', call)
    pilot.status({})
    with pytest.raises(RuntimeError, match='Manual control'):
        pilot.take_seat({'request_authority': True})
    assert pilot.seat['run_id'] is None


@pytest.mark.parametrize('scenario, expected', [
    ('observed', 'input_observed'),
    ('previous_sequence', 'pending_or_superseded'),
    ('before_apply', 'pending_or_superseded'),
    ('superseded', 'pending_or_superseded'),
    ('lost_readback', 'unavailable'),
    ('other_run', 'mission_changed'),
    ('new_owner', 'pilot_or_mission_changed'),
    ('manual_then_back', 'pilot_or_mission_changed'),
    ('lost_ack', None),
    ('invalid_ack', None),
    ('already_replaced', None),
])
def test_native_command_requires_matching_receipt_and_never_resends(tmp_path, monkeypatch, scenario, expected):
    pilot.connect_native(ready(tmp_path))
    monkeypatch.setattr(pilot.time, 'sleep', lambda _: None)
    pilot.seat.update(run_id='one', epoch=3)
    state = dict(run_id='one', active=True, paused=False, authority='colin', authority_revision=9,
                 pilot_owner=pilot.PILOT_ID, pilot_epoch=3, vehicle_family='harpie')
    before = dict(state, observation_id=14, t_s=4.0, control_sequence=6)
    after = dict(before, observation_id=15, t_s=4.5, control_sequence=7)
    after.update({
        'previous_sequence': dict(control_sequence=6),
        'before_apply': dict(t_s=4.1),
        'superseded': dict(control_sequence=8),
        'other_run': dict(run_id='two'),
        'new_owner': dict(pilot_epoch=4, pilot_owner='other'),
        'manual_then_back': dict(authority_revision=11),
    }.get(scenario, {}))
    actions = []

    def call(path, payload=None):
        if path == '/api/pilot/status':
            return dict(state)
        if path == '/api/observe':
            if actions and scenario == 'lost_readback':
                raise RuntimeError('Readback unavailable')
            return after if actions else before
        assert path == '/api/action'
        assert pilot.last_instruments is None
        actions.append(payload)
        if scenario == 'lost_ack':
            raise RuntimeError('Dispatch interrupted')
        return dict(accepted=True, sequence=True if scenario == 'invalid_ack' else 7, apply_t_s=4.25)

    monkeypatch.setattr(pilot, 'call', call)
    sample = pilot.observe({})
    request = dict(run_id=sample['run_id'], observation_id=sample['observation_id'],
                   controls={'aileron_trim_deg': [0.0, 0.0]}, reason='Check current roll feedback')
    if scenario == 'already_replaced':
        state.update(pilot_owner='other')
        with pytest.raises(RuntimeError):
            pilot.command(request)
        assert not actions
        return
    if expected is None:
        with pytest.raises(RuntimeError):
            pilot.command(request)
    else:
        result = pilot.command(request)
        assert result['accepted'] is True
        assert result['readback'] == expected
        assert result['input_observed'] is (expected == 'input_observed')
    if expected not in ('input_observed', 'pending_or_superseded'):
        assert pilot.last_instruments is None
    with pytest.raises(ValueError):
        pilot.command(request)
    assert len(actions) == 1
    assert actions[0]['observation_id'] == 14
    assert actions[0]['schema'] == 'harpie-1'
    assert actions[0]['pilot_epoch'] == 3

def test_local_rtx_profile_never_claims_standard_build(package, tmp_path):
    ready(tmp_path)
    rtx = PROFILE + ' RTX Test'
    config = package / 'override.cfg'
    config.write_text(config.read_text(encoding='utf-8-sig').replace(PROFILE, rtx))
    with pytest.raises(RuntimeError, match='No unique'):
        pilot.session_for_build(package)
    selected = ready(tmp_path, profile=rtx)
    assert pilot.session_for_build(package) == selected


@pytest.mark.parametrize('lengths,state', [
    ([0.] * 4, 'retracted'), ([.52] * 4, 'extended'),
    ([.52, .52, .52, .45], 'partial'), ([.52] * 3, 'unknown'),
    ([.52] * 3 + [True], 'unknown'), (None, 'unknown'),
])
def test_phantom_landing_legs_use_measured_positions_only(lengths, state):
    raw = dict(configuration={'airframe_variant': 'phantom-a10d'}, leg_extension_m=lengths,
               rendering_truth={'command': {'leg_extension_m': [.52] * 4}}, weight_on_wheels=False)
    packet = pilot.telemetry(raw)
    assert packet['vtol_legs'] == state
    assert not packet['weight_on_wheels'] and 'rendering_truth' not in packet
    assert 'vtol_legs' not in raw
    raw['configuration']['airframe_variant'] = 'r6'
    assert 'vtol_legs' not in pilot.telemetry(raw)
    schema = pilot.CONTROLS['properties']['leg_extension_m']
    assert schema['items']['minimum'] == 0 and schema['items']['maximum'] == .52


@pytest.fixture
def mission(monkeypatch):
    state = dict(run_id='one', active=True, paused=False, authority='colin', pilot_epoch=3,
                 pilot_owner='first', pending_pilot=None, airframe_variant='phantom-a10d')
    posts = []

    def transport(path, payload=None):
        if path == '/api/pilot/status':
            return dict(state)
        if path == '/api/observe':
            return dict(state, observation_id=13)
        posts.append((path, payload))
        if path == '/api/operator':
            state.update(authority=payload['authority'])
            return {}
        if path == '/api/objective':
            return payload
        assert path == '/api/pilot/handover'
        assert payload == dict(run_id=state['run_id'], expected_epoch=state['pilot_epoch'], pilot_id=pilot.PILOT_ID)
        pending = state['pilot_owner'] == 'r6-deterministic-hold'
        state['pilot_epoch'] += 1
        state['pending_pilot' if pending else 'pilot_owner'] = pilot.PILOT_ID
        return dict(run_id=state['run_id'], pilot_id=pilot.PILOT_ID, pilot_epoch=state['pilot_epoch'], pending=pending)

    monkeypatch.setattr(pilot, 'call', transport)
    return state, posts


@pytest.mark.parametrize('call, args', [(pilot.take_seat, {}), (pilot.objective, {'text': 'Goal for flight one'})])
@pytest.mark.parametrize('change', [
    dict(run_id='two'), dict(pilot_epoch=4), dict(pilot_owner='other'), dict(authority='manual'),
    dict(airframe_variant='r6'), dict(active=False), dict(pending_pilot='replacement'),
])
def test_review_required_and_never_redirected(mission, call, args, change):
    state, posts = mission
    with pytest.raises(RuntimeError, match='vtx_status'):
        call(args)
    pilot.status({})
    state.update(change)
    with pytest.raises(RuntimeError, match='vtx_status'):
        call(args)
    assert not posts and pilot.last_instruments is None


@pytest.mark.parametrize('args', [dict(run_id='old'), dict(pilot_epoch=2), dict(pilot_epoch=True)])
def test_explicit_assignment_must_match_review(mission, args):
    pilot.status({})
    with pytest.raises(RuntimeError, match='vtx_status'):
        pilot.take_seat(args)
    assert not mission[1]


@pytest.mark.parametrize('change', [dict(pilot_epoch=4), dict(authority='manual'), dict(paused=True)])
def test_status_rejects_assignment_change_between_reads(mission, monkeypatch, change):
    state, posts = mission
    pilot.status({})
    call = pilot.call

    def switch(path, payload=None):
        if path == '/api/observe':
            state.update(change)
        return call(path, payload)

    monkeypatch.setattr(pilot, 'call', switch)
    with pytest.raises(RuntimeError, match='vtx_status'):
        pilot.status({})
    with pytest.raises(RuntimeError, match='vtx_status'):
        pilot.take_seat({})
    assert not posts and pilot.last_instruments is None


def test_disagreeing_sample_cannot_confirm_or_command(mission, monkeypatch):
    state, posts = mission
    pilot.status({})
    pilot.take_seat({})
    call = pilot.call

    def stale(path, payload=None):
        data = call(path, payload)
        if path == '/api/observe':
            data['pilot_epoch'] -= 1
        return data

    monkeypatch.setattr(pilot, 'call', stale)
    with pytest.raises(RuntimeError):
        pilot.status({})
    sample = pilot.observe({})
    with pytest.raises(ValueError):
        pilot.command(dict(run_id='one', observation_id=sample['observation_id'],
                           reason='Check measured feedback', controls={'yaw': 0.}))
    assert [path for path, _ in posts] == ['/api/pilot/handover']


@pytest.mark.parametrize('pending', [False, True])
def test_confirm_current_or_pending_seat_and_refresh_instruments(mission, pending):
    state, posts = mission
    if pending:
        state.update(airframe_variant='r6', pilot_owner='r6-deterministic-hold')
    before = pilot.status({})
    claim = pilot.take_seat(dict(run_id=before['run_id'], pilot_epoch=before['pilot_epoch']))
    assert claim['seat'] == ('pending' if pending else 'held')
    assert claim['pilot_epoch'] == 4 and pilot.last_instruments is None
    current = pilot.status({})
    assert current['this_pilot_holds_seat'] is not pending
    assert current['this_pilot_pending'] is pending
    assert pilot.objective(dict(text='Ground checks', run_id='one', pilot_epoch=4))['run_id'] == 'one'


@pytest.mark.parametrize('issue', ['owner', 'epoch', 'wrong_receipt', 'lost_receipt', 'manual'])
def test_claim_requires_receipt_and_confirmed_owner(mission, monkeypatch, issue):
    state, posts = mission
    call = pilot.call

    def changed(path, payload=None):
        receipt = call(path, payload)
        if path == '/api/pilot/handover':
            if issue == 'owner':
                state.update(pilot_owner='other')
            elif issue == 'epoch':
                state['pilot_epoch'] += 1
            elif issue == 'manual':
                state.update(authority='manual')
            elif issue == 'wrong_receipt':
                receipt.update(run_id='other')
            else:
                raise RuntimeError('No response')
        return receipt

    monkeypatch.setattr(pilot, 'call', changed)
    pilot.status({})
    with pytest.raises(RuntimeError):
        pilot.take_seat({})
    with pytest.raises(RuntimeError, match='vtx_status'):
        pilot.take_seat({})
    assert len(posts) == 1 and pilot.last_instruments is None and pilot.seat['epoch'] is None


@pytest.mark.parametrize('native, race', [(True, False), (False, False), (False, True)])
def test_manual_transfer_requires_review_and_unchanged_legacy_owner(mission, monkeypatch, native, race):
    state, posts = mission
    state.update(authority='manual', pilot_owner=None)
    monkeypatch.setattr(pilot, 'native_build', native)
    call = pilot.call

    def transfer(path, payload=None):
        response = call(path, payload)
        if race and path == '/api/operator':
            state.update(pilot_owner='other', pilot_epoch=4)
        return response

    monkeypatch.setattr(pilot, 'call', transfer)
    assert not pilot.status({})['this_pilot_holds_seat']
    with pytest.raises(RuntimeError):
        pilot.take_seat({})
    if native or race:
        with pytest.raises(RuntimeError):
            pilot.take_seat(dict(request_authority=True))
        assert len(posts) == int(race)
    else:
        assert pilot.take_seat(dict(request_authority=True))['seat'] == 'held'
        assert [path for path, _ in posts] == ['/api/operator', '/api/pilot/handover']


def test_harpie_requires_explicit_pilot_input(monkeypatch):
    monkeypatch.setattr(pilot, 'last_instruments', dict(launch_assist=True))
    assert pilot.CONTROLS['minProperties'] == 1
    with pytest.raises(ValueError, match='controls'):
        pilot.command(dict(run_id='harpie', observation_id=5, controls={}, reason='No input'))

@pytest.fixture
def meridian(tmp_path, package, monkeypatch):
    build = 'abcdef123456'
    revision = build + '1' * 28
    local = tmp_path / 'Local'
    monkeypatch.setenv('LOCALAPPDATA', str(local))
    monkeypatch.setattr(pilot, 'backend_matches', lambda pid, path: pid == 123 and path == package)
    monkeypatch.setattr(pilot, 'native_package', None)
    monkeypatch.setattr(pilot, 'native_ready', None)
    (package / 'override.cfg').write_text(f'config/custom_user_dir_name="VTX Meridian {build}"\n')
    (package / 'game').mkdir()
    (package / 'game/BUILD_COMMIT').write_text(revision + '\n')
    scenario = dict(world_hash='7'*64, environment='vaderland-33-meridian', version='33.1-meridian-r9')
    manifest = dict(meridian_only_launcher=True, source_git_commit=revision, scenarios=dict(meridian=scenario))
    (package / 'BUILD_MANIFEST.json').write_text(json.dumps(manifest))

    def make(home=tmp_path, mode='Player', **overrides):
        folder = home / (mode + ' Data') / 'sessions' / ('c'*32)
        folder.mkdir(parents=True)
        record = dict(pid=123, port=32001, token=TOKEN, scenario='meridian', world_hash=scenario['world_hash'])
        record.update(overrides)
        (folder / 'ready.json').write_text(json.dumps(record))
        (folder / 'native-scenario.json').write_text(json.dumps(
            dict(scenario='meridian', established=True, diagnostic=False, **scenario)))
        return folder
    return make


@pytest.mark.parametrize('installed', [True, False])
@pytest.mark.parametrize('mode', ['Player', 'Engineering'])
def test_meridian_launcher_root(tmp_path, package, meridian, monkeypatch, installed, mode):
    home = tmp_path
    if installed:
        local = tmp_path / 'Local' / 'VTX'
        dest = local / 'Applications' / 'Meridian-abcdef123456'
        dest.parent.mkdir(parents=True)
        package.rename(dest)
        package = dest
        (dest / 'Uninstall.exe').touch()
        monkeypatch.setattr(pilot, '__file__', str(package / 'game/tools/vtx_pilot_mcp.py'))
        monkeypatch.setattr(pilot, 'backend_matches', lambda pid, path: pid == 123 and path == dest)
        home = local / 'Meridian' / 'abcdef123456'
        meridian()  # A portable copy must never win.
    folder = meridian(home, mode)
    assert pilot.session_for_build(package) == folder
    monkeypatch.setattr(pilot, 'urlopen', lambda *a, **k: BytesIO(b'{"active": true}'))
    assert pilot.call('/api/pilot/status') == {'active': True}
    assert pilot.native_session == folder
    monkeypatch.setattr(pilot, 'urlopen', lambda *a, **k: pytest.fail('Changed session reached transport'))
    (folder / 'ready.json').write_text('{}')
    with pytest.raises(RuntimeError):
        pilot.call('/api/observe')


def test_meridian_ambiguity_and_explicit_session(package, meridian):
    meridian()
    chosen = meridian(mode='Engineering')
    with pytest.raises(RuntimeError):
        pilot.session_for_build(package)
    pilot.connect_native(chosen)
    assert pilot.native_session == chosen


@pytest.mark.parametrize('issue', ['wrong_process', 'wrong_commit', 'survey', 'diagnostic', 'pending',
                                   'changed_backend', 'moved_install', 'scenario', 'closed', 'missing_marker'])
def test_meridian_refuses_unverified_session(package, meridian, issue, monkeypatch):
    folder = meridian()
    marker = folder / 'native-scenario.json'
    if issue == 'wrong_process':
        monkeypatch.setattr(pilot, 'backend_matches', lambda *a: False)
    elif issue == 'wrong_commit':
        (package / 'game/BUILD_COMMIT').write_text('0'*40)
    elif issue == 'changed_backend':
        pilot.connect_native(folder)
        monkeypatch.setattr(pilot, 'backend_matches', lambda *a: False)
    elif issue == 'moved_install':
        (package / 'Uninstall.exe').touch()
    elif issue == 'closed':
        (folder / 'stop-server.flag').touch()
    elif issue == 'missing_marker':
        marker.unlink()
    else:
        field, value = {'survey': ('world_hash', '8'*64), 'diagnostic': ('diagnostic', True),
                        'pending': ('established', False), 'scenario': ('scenario', 'standard')}[issue]
        record = json.loads(marker.read_bytes())
        record[field] = value
        marker.write_text(json.dumps(record))
    with pytest.raises(RuntimeError) as failure:
        pilot.call('/api/pilot/status')
    assert TOKEN not in str(failure.value)



def test_meridian_explicit_selection_requires_profile(package, meridian):
    folder = meridian()
    (package / 'override.cfg').unlink()
    with pytest.raises(RuntimeError):
        pilot.connect_native(folder)


@pytest.mark.parametrize('family', ['r6', 'phantom-a10d', 'harpie', 'ricochet'])
def test_meridian_active_instruments_only(meridian, monkeypatch, family):
    pilot.connect_native(meridian())
    state = dict(active=True, run_id='current', authority='manual', pilot_epoch=1, airframe_variant=family)
    sample = dict(state, observation_id=7, t_s=15., renderer_pose='not an instrument')

    def read(path):
        if path == '/api/pilot/status':
            return state.copy()
        assert path == '/api/observe'
        return sample.copy()

    monkeypatch.setattr(pilot, 'call', read)
    assert pilot.observe({})['observation_id'] == 7
    assert 'renderer_pose' not in pilot.last_instruments
    state.update(pilot_epoch=2)
    with pytest.raises(RuntimeError):
        pilot.observe({})
    assert pilot.last_instruments is None
    state.update(active=False, pilot_epoch=1)
    assert pilot.status({})['telemetry'] is None
    with pytest.raises(RuntimeError):
        pilot.observe({})
    assert pilot.last_instruments is None
