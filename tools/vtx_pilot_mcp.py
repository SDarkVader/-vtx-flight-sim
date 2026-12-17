"""VTX pilot connection for any AI assistant (Model Context Protocol, stdio).

This is a thin door onto the simulator's existing pilot interface, the same one Colin's sessions used:
GET /api/pilot/status, GET /api/observe, POST /api/action, POST /api/pilot/handover, POST /api/objective.
It holds no aircraft state and runs no physics. Every command goes through the server's own authority,
run and schema checks, and is reported as applied only after the plant's telemetry is read back.

  set VTX_LAB_URL=http://127.0.0.1:8765          (default)
  set VTX_CLOUD_ACCESS_TOKEN=...                 (only if the simulator requires it)
  python tools/vtx_pilot_mcp.py                  (the AI client starts this; it speaks JSON-RPC on stdin/stdout)

Standard library only, so it can ship inside a packaged Windows build."""
from __future__ import annotations
import argparse
import json, os, sys, time, uuid
from pathlib import Path
import re
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

URL = os.environ.get('VTX_LAB_URL', 'http://127.0.0.1:8765').rstrip('/')
TOKEN = os.environ.get('VTX_CLOUD_ACCESS_TOKEN', '')
PILOT_ID = os.environ.get('VTX_PILOT_ID') or 'ai-pilot-' + uuid.uuid4().hex[:6]
CLIENT = uuid.uuid4().hex + uuid.uuid4().hex
seat = dict(run_id=None, epoch=None)          # this process's ownership of the Colin seat, per flight
last_instruments = None
reviewed_status = None  # Only a coherent vtx_status or its confirmed handover can set this.
native_session = None
native_ready = None
native_package = None
native_build = False

KEYS = ('vehicle_sensors', 't_s', 'gnss_xy_m', 'baro_m', 'radar_altimeter_m', 'airspeed_m_s', 'velocity_world_m_s', 'velocity_body_m_s', 'attitude_deg',
        'body_rates_deg_s', 'weight_on_wheels', 'fan_rpm', 'pod_tilt_deg', 'leg_extension_m', 'wing_state', 'flap_deg', 'canard_pitch_deg',
        'generator_kw', 'buffer_soc', 'fuel_kg', 'stability_mode', 'warning_lamps', 'faults', 'observation_id', 'run_id',
        'vehicle_family', 'launch_assist', 'launch_phase', 'airspeed_mps', 'roll_pitch_heading_deg', 'heading_deg',
        'speed_mps', 'command', 'control_sequence', 'surface_limits',
        'attitude_xyz_deg', 'gyro_body_deg_s', 'gnss_velocity_mps', 'radar_clearance_m', 'rotor_rpm', 'collective_feedback_deg',
        'tilt_feedback_deg', 'gear_compression_m', 'cabin_feedback_deg', 'cabin_heading_body_deg', 'cabin_level_enabled',
        'cabin_level_powered', 'cabin_level_limited', 'engine_shaft_kw', 'velocity_body_mps', 'shaft_torque_nm',
        'frame_labels', 'time_scale', 'active', 'paused', 'authority', 'authority_revision', 'pilot_epoch',
        'tyre_contact', 'radar_altimeter_ground_reference_m', 'leg_compression_m', 'aileron_deg', 'canard_fold_deg',
        'power_unmet_kw', 'actuator_feedback_deg', 'saturated_surfaces', 'ecu_mode', 'command_lease_s',
        'command_lease_remaining_s', 'command_mode')


def backend_matches(pid, package):
    """Windows native backend must be running from this package, not another build."""
    if os.name != 'nt' or type(pid) is not int or not 0 < pid <= 0xffffffff:
        return False
    import ctypes as c
    kernel = c.WinDLL('kernel32')
    kernel.OpenProcess.restype = c.c_void_p
    handle = c.c_void_p(kernel.OpenProcess(0x1000, False, pid))  # QUERY_LIMITED_INFORMATION
    if not handle:
        return False
    try:
        size = c.c_ulong(32768)
        path = c.create_unicode_buffer(size.value)
        if not kernel.QueryFullProcessImageNameW(handle, 0, path, c.byref(size)):
            return False
        exe = Path(path.value).resolve()
        return exe.parent == (package / 'runtime').resolve() and exe.name.lower() in ('pythonw.exe', 'python.exe')
    finally:
        kernel.CloseHandle(handle)


def meridian_build(config):
    match = re.search(r'^config/custom_user_dir_name="VTX Meridian (R10|[a-f0-9]{12})(?: RTX Test)?"$', config, re.MULTILINE)
    return match[1] if match else None


def meridian_roots(package, build):
    # Match Play Meridian.cmd exactly. Never fall through to another copy's profile.
    local = os.environ.get('LOCALAPPDATA')
    if local and package == Path(local) / 'VTX' / 'Applications' / ('Meridian-' + build):
        home = Path(local) / 'VTX' / 'Meridian' / build
    elif (package / 'Uninstall.exe').exists():
        raise RuntimeError('Cannot verify the installed Meridian location.')
    else:
        home = package.parent
    return [home / (name + ' Data') / 'sessions' for name in ('Player', 'Engineering')]


def session_for_build(package):
    """Require one unambiguous, unstopped readiness record. Never select by age."""
    if os.environ.get('VTX_NATIVE_DATA_ROOT'):
        raise RuntimeError('Custom session root. Specify --native-session explicitly.')
    config = (package / 'override.cfg').read_text(encoding='utf-8-sig')
    build = meridian_build(config)
    if build:
        roots = meridian_roots(package, build)
    else:
        profile = re.search(r'^config/custom_user_dir_name="(VTX Road Native [a-f0-9]{12}(?: RTX Test)?)"$', config, re.MULTILINE)
        if not profile or not os.environ.get('APPDATA'):
            raise RuntimeError('No dedicated Windows profile. Specify --native-session explicitly.')
        roots = [Path(os.environ['APPDATA']) / profile[1] / 'sessions']
    found = [f.parent for root in roots for f in root.glob('*/ready.json')
             if re.fullmatch('[a-f0-9]{32}', f.parent.name) and not (f.parent / 'stop-server.flag').exists()]
    if len(found) != 1:
        raise RuntimeError('No unique ready session for this build. Check VTX or specify --native-session explicitly.')
    return found[0]


def verify_meridian(package, folder, ready, build):
    manifest = json.loads((package / 'BUILD_MANIFEST.json').read_bytes())
    revision = (package / 'game' / 'BUILD_COMMIT').read_text(encoding='ascii').strip()
    scenario = manifest['scenarios']['meridian']
    session = json.loads((folder / 'native-scenario.json').read_bytes())
    if (not re.fullmatch('[0-9a-f]{40}', revision) or (build != "R10" and revision[:12] != build)
            or (build == "R10" and ready.get("pilot_scoped") is not True)
            or manifest['source_git_commit'] != revision or manifest['meridian_only_launcher'] is not True
            or scenario['environment'] != 'vaderland-33-meridian'
            or ready['scenario'] != 'meridian' or ready['world_hash'] != scenario['world_hash']
            or session['scenario'] != 'meridian' or session['established'] is not True
            or session['diagnostic'] is not False
            or any(session[k] != scenario[k] for k in ('world_hash', 'environment', 'version'))
            or not backend_matches(ready['pid'], package)):
        raise RuntimeError('Meridian requires an established live session from this build and survey.')


def connect_native(folder):
    global URL, TOKEN, native_session, native_ready, native_package
    try:
        if (folder / 'stop-server.flag').exists():
            raise ValueError('Closed session')
        ready = json.loads((folder / 'ready.json').read_bytes())
        port, token = ready['port'], ready['token']
        if (type(port) is not int or not 1 <= port <= 65535 or
                not isinstance(token, str) or not re.fullmatch(r'[A-Za-z0-9_-]{32,128}', token)):
            raise ValueError('Invalid native session')
        package = Path(__file__).resolve().parents[2]
        config = package / 'override.cfg'
        build = meridian_build(config.read_text(encoding='utf-8-sig')) if config.is_file() else None
        if not build and (package / 'BUILD_MANIFEST.json').is_file():
            manifest = json.loads((package / 'BUILD_MANIFEST.json').read_bytes())
            if isinstance(manifest, dict) and manifest.get('meridian_only_launcher') is True:
                raise RuntimeError('The Meridian profile is missing or invalid.')
        if build:
            verify_meridian(package, folder, ready, build)
    except (OSError, KeyError, TypeError, ValueError):
        raise RuntimeError('The selected native session is closed or has no valid readiness record.') from None
    URL, TOKEN, native_session = f'http://127.0.0.1:{port}', token, folder
    native_ready = ready
    native_package = package if build else None


def require_same_session():
    try:
        if (not (native_session / 'stop-server.flag').exists()
                and json.loads((native_session / 'ready.json').read_bytes()) == native_ready
                and (native_package is None or backend_matches(native_ready['pid'], native_package))):
            return
    except (OSError, ValueError):
        pass
    raise RuntimeError('VTX session ended or changed. Reconnect explicitly to the next session.')



def call(path, payload=None):
    if native_build and native_session is None:
        connect_native(session_for_build(Path(__file__).resolve().parents[2]))
    if native_session:
        require_same_session()
        if native_ready.get('pilot_scoped') and (path, payload is None) not in {
                ('/api/pilot/status', True), ('/api/observe', True),
                ('/api/action', False), ('/api/pilot/handover', False)}:
            raise RuntimeError('Pilot access is limited to instruments, the seat and controls.')
    headers = {'Content-Type': 'application/json', 'X-VTX-Pilot-Client': CLIENT}
    if TOKEN:
        headers['Authorization'] = 'Bearer ' + TOKEN
    req = Request(URL + path, data=None if payload is None else json.dumps(payload).encode(), headers=headers)
    try:
        with urlopen(req, timeout=20) as r:
            return json.load(r)
    except HTTPError as e:
        body = e.read().decode(errors='replace')
        try:
            detail = json.loads(body).get('detail', body)
        except ValueError:
            detail = body
        raise RuntimeError(f'Simulator refused ({e.code}): {detail}')
    except (URLError, OSError) as e:
        raise RuntimeError(f'Simulator not reachable at {URL}: {e}')


def telemetry(o):
    packet = {k: o[k] for k in KEYS if k in o}
    if o.get("engineering_only") is True:
        packet["engineering_only"] = True
    if (o.get('configuration') or {}).get('airframe_variant') == 'phantom-a10d':
        # Derived solely from the pilot's four measured extension transducers.
        # Contact and load are separate from travel. Never infer a landing here.
        legs = packet.get('leg_extension_m')
        state = 'unknown'
        if isinstance(legs, list) and len(legs) == 4 and all(
                type(x) in (int, float) and -.01 <= x <= .53 for x in legs):
            state = 'extended' if min(legs) >= .519 else 'retracted' if max(legs) <= .001 else 'partial'
        packet['vtol_legs'] = state
    return packet


# A status and its instruments are separate requests. A handover changes
# pilot_epoch even if it returns to the same pilot on the same run.
IDENTITY = ('run_id', 'active', 'airframe_variant', 'vehicle_family', 'authority',
            'pilot_epoch', 'pilot_owner', 'pending_pilot')


def epoch_matches(sample, expected):
    if 'pilot_epoch' not in sample:
        return not (native_session or native_build)  # Legacy standalone observations.
    return type(sample['pilot_epoch']) is int and sample['pilot_epoch'] == expected


def identity(v):
    if v.get('active') and (not v.get('run_id') or type(v.get('pilot_epoch')) is not int
                            or v['pilot_epoch'] < 0 or v.get('authority') not in ('manual', 'colin')):
        raise RuntimeError('Missing active flight or pilot identity. Check the simulator.')
    return {k: v.get(k) for k in IDENTITY}


def status(_):
    global reviewed_status, last_instruments
    reviewed_status = last_instruments = None
    before = call('/api/pilot/status')
    if native_ready and native_ready.get("pilot_scoped") and before.get("authority") != "colin":
        return dict(active=before.get("active", False), authority=before.get("authority"),
                    run_id=before.get("run_id"), this_pilot=PILOT_ID,
                    this_pilot_holds_seat=False, this_pilot_pending=False, telemetry=None,
                    engineering_only=before.get('engineering_only') is True)
    if native_package and not before.get('active'):
        # The inspection model and the ended run can retain old sensor data.
        return dict(active=False, run_id=before.get('run_id'), this_pilot=PILOT_ID,
                    this_pilot_holds_seat=False, this_pilot_pending=False, telemetry=None,
                    engineering_only=before.get('engineering_only') is True)
    o = call('/api/observe')
    # The legacy observation omits the epoch, so also check the seat after the sample.
    v = call('/api/pilot/status')
    if (identity(before) != identity(v) or before.get('paused') != v.get('paused')
            or o.get('run_id') != v.get('run_id')
            or (v.get('active') and not epoch_matches(o, v.get('pilot_epoch')))
            or any(o[k] != v.get(k) for k in ('active', 'paused', 'authority', 'vehicle_family') if k in o)
            or (o.get('configuration') or {}).get('airframe_variant', v.get('airframe_variant')) != v.get('airframe_variant')):
        raise RuntimeError('Mission or pilot changed while reading status. Call vtx_status again.')
    if v.get('active'):
        reviewed_status = identity(v)
    current = (v.get('active') and v.get('authority') == 'colin'
               and v.get('pilot_epoch') == seat['epoch'] and v.get('run_id') == seat['run_id'])
    instrument_packet = remember(o)
    config = o.get('configuration') or {}
    ident = config.get('identity') or {}
    return dict(simulator=URL, engineering_only=v.get("engineering_only") is True, run_id=v.get('run_id'), active=v.get('active'), paused=v.get('paused'), authority=v.get('authority'),
                pilot_owner=v.get('pilot_owner'), pilot_epoch=v.get('pilot_epoch'), this_pilot=PILOT_ID,
                this_pilot_holds_seat=bool(current and v.get('pilot_owner') == PILOT_ID),
                pending_pilot=v.get('pending_pilot'),
                this_pilot_pending=bool(current and v.get('pending_pilot') == PILOT_ID),
                objective=v.get('objective'), mission=o.get('mission'),
                aircraft=dict(variant=config.get('airframe_variant') or v.get('airframe_variant'), config_sha256=config.get('config_sha256'),
                              **{k: ident[k] for k in ('name', 'git_commit', 'verified', 'status') if k in ident}),
                telemetry=instrument_packet)


def remember(observation):
    global observed_at
    observed_at = time.perf_counter()
    global last_instruments
    last_instruments = telemetry(observation)
    return last_instruments


def observe(_):
    global last_instruments
    last_instruments = None
    sample = call('/api/observe')
    if native_package:
        current = identity(call('/api/pilot/status'))
        if (not current['active'] or sample.get('active') is not True
                or sample.get('run_id') != current['run_id']
                or not epoch_matches(sample, current['pilot_epoch'])
                or sample.get('authority') != current['authority']):
            raise RuntimeError('No matching active Meridian flight. Review vtx_status.')
    return remember(sample)


def reviewed(a):
    """Never silently refresh a claim onto another flight or incumbent."""
    global reviewed_status, last_instruments
    if not reviewed_status:
        raise RuntimeError('Call vtx_status and review the active flight and pilot before proceeding.')
    epoch = a.get('pilot_epoch', reviewed_status['pilot_epoch'])
    if (a.get('run_id', reviewed_status['run_id']) != reviewed_status['run_id']
            or type(epoch) is not int or epoch != reviewed_status['pilot_epoch']
            or identity(call('/api/pilot/status')) != reviewed_status):
        reviewed_status = last_instruments = None
        raise RuntimeError('Mission or pilot changed. Call vtx_status and review the new assignment.')
    return reviewed_status


def take_seat(a):
    global reviewed_status, last_instruments
    v = reviewed(a)
    if v['authority'] == 'manual':
        if native_session or native_build or v['vehicle_family'] in ('harpie', 'ricochet'):
            raise RuntimeError('Manual control is active. The operator must hand this mission to Colin in VTX.')
        if a.get('request_authority') is not True:
            raise RuntimeError("The manual operator holds authority. Ask the user and call again with request_authority=true only if they agree.")
        reviewed_status = last_instruments = None
        call('/api/operator', dict(authority='colin', run_id=v['run_id']))
        v = dict(v, authority='colin')
        if identity(call('/api/pilot/status')) != v:
            raise RuntimeError('Operator or pilot changed. Call vtx_status before taking the seat.')
    # Invalidate before sending so a lost reply cannot be retried without review.
    reviewed_status = last_instruments = None
    seat.update(run_id=None, epoch=None)
    r = call('/api/pilot/handover', dict(run_id=v['run_id'], pilot_id=PILOT_ID, expected_epoch=v['pilot_epoch']))
    epoch = r.get('pilot_epoch', r.get('epoch'))
    pending = bool(r.get('pending'))
    expected = dict(v, pilot_epoch=v['pilot_epoch'] + 1,
                    pilot_owner=v['pilot_owner'] if pending else PILOT_ID,
                    pending_pilot=PILOT_ID if pending else None)
    if (r.get('run_id') != v['run_id'] or r.get('pilot_id') != PILOT_ID
            or type(epoch) is not int or epoch != expected['pilot_epoch']
            or identity(call('/api/pilot/status')) != expected):
        raise RuntimeError('Pilot handover could not be confirmed. Check vtx_status before proceeding.')
    reviewed_status = expected
    seat.update(run_id=v['run_id'], epoch=epoch)
    return dict(seat='pending' if pending else 'held', pilot_id=PILOT_ID, run_id=v['run_id'],
                pilot_epoch=epoch, objective=r.get('objective'), engineering_only=r.get('engineering_only') is True)


def measured_changes(before, after):
    import math

    paths = {
        "": (
            "rotor_rpm", "fan_rpm", "pod_tilt_deg", "collective_feedback_deg",
            "tilt_feedback_deg", "cabin_feedback_deg", "leg_extension_m",
            "flap_deg", "aileron_deg", "canard_pitch_deg", "canard_fold_deg",
        ),
        "actuator_feedback_deg": (
            "rudder", "aileron", "elevator", "port_ski", "stbd_ski", "aft_ski",
        ),
        "vehicle_sensors": (
            "rotor_rpm", "steer_deg", "wing_sweep_deg",
            "rear_drive_torque_nm", "front_brake_torque_nm",
        ),
    }
    changes = {}
    if not isinstance(before, dict) or not isinstance(after, dict):
        return changes

    def finite(value):
        return type(value) is int or (type(value) is float and math.isfinite(value))

    def compare(path, old, new, ancestors):
        if type(old) is list and type(new) is list:
            pair = (id(old), id(new))
            if pair in ancestors:
                return
            for i, (a, b) in enumerate(zip(old, new)):
                compare(f"{path}[{i}]", a, b, ancestors | {pair})
        elif finite(old) and finite(new):
            try:
                delta = new - old
                if finite(delta) and delta != 0:
                    changes[path] = delta
            except OverflowError:
                pass

    for group, keys in paths.items():
        a = before.get(group) if group else before
        b = after.get(group) if group else after
        if isinstance(a, dict) and isinstance(b, dict):
            for key in keys:
                try:
                    compare(f"{group}.{key}" if group else key, a.get(key), b.get(key), set())
                except RecursionError:
                    continue
    return changes


def command(a):
    """One current-vehicle action through /api/action, then telemetry read back after it is applied."""
    global last_instruments
    if not isinstance(a.get('controls'), dict) or type(a.get('observation_id')) is not int:
        raise ValueError('Supply a control object and the integer observation ID.')
    if not isinstance(a.get('reason'), str) or not 3 <= len(a['reason'].strip()) <= 2000:
        raise ValueError('Explain the decision from the instruments in 3 to 2000 characters.')
    wait = a.get('observe_after_s', 1.0)
    if type(wait) not in (float, int) or not 0.1 <= wait <= 10.0:
        raise ValueError('Readback delay must be between 0.1 and 10 seconds.')
    fields = dict(a['controls'])
    if not fields or fields.keys() - CONTROLS['properties'].keys():
        raise ValueError('Supply named aircraft controls for one command.')
    obs = last_instruments
    v = call('/api/pilot/status')
    if (not v.get('active') or v.get('paused') or v.get('authority') != 'colin' or
            not seat['run_id'] or type(seat['epoch']) is not int or type(v.get('pilot_epoch')) is not int or
            seat['run_id'] != v['run_id'] or seat['epoch'] != v.get('pilot_epoch') or
            PILOT_ID not in (v.get('pilot_owner'), v.get('pending_pilot'))):
        raise RuntimeError('An active flight and the current pilot seat are required.')
    if (not obs or a.get('run_id') != v['run_id'] or obs.get('run_id') != v['run_id'] or
            not epoch_matches(obs, seat['epoch']) or obs.get('authority', 'colin') != 'colin' or
            obs.get('paused') or not obs.get('active', True) or a.get('observation_id') != obs['observation_id']):
        raise ValueError('Read current instruments and supply their run_id and observation_id.')
    family = v.get('vehicle_family') or v.get('airframe_variant')
    schema = {'r6': None, 'r6-argon-20261103': None, 'ricochet': 'ricochet-1',
              'harpie': 'harpie-1', 'habilis': 'habilis-1', 'nevaldi-nv001': 'nevaldi-nv001-1'}.get(family, 'phantom-fbw-1')
    if schema is None and not {'engine','tilt_deg','collective_deg'} <= fields.keys():
        raise ValueError('R6 requires engine, four collective_deg and four X/Y tilt_deg pairs.')
    act = dict(authority='colin', expected_run_id=v['run_id'],
               observation_id=obs['observation_id'], reason=a['reason'][:2000], pilot_id=PILOT_ID,
               pilot_epoch=seat['epoch'], pilot_run_id=v['run_id'], **fields)
    if schema is not None:
        act['schema'] = schema
    # A network failure after dispatch must not allow a blind resend.
    last_instruments = None
    t0 = time.perf_counter()
    decision_ms = round((t0 - globals().get('observed_at', t0)) * 1000, 1)
    ack = call('/api/action', act)
    seq = ack.get('sequence')
    if ack.get('accepted', True) is not True or type(seq) is not int:
        raise RuntimeError('No valid acknowledgement. Inspect the mission before sending another command.')
    result = dict(accepted=True, sequence=seq, decision_ms=decision_ms, apply_t_s=ack.get('apply_t_s'),
                  accept_latency_ms=round((time.perf_counter() - t0) * 1000, 1),
                  telemetry_before=obs, input_observed=False, telemetry_after=None)
    if ack.get("engineering_only") is True or obs.get("engineering_only") is True:
        result["engineering_only"] = True
    time.sleep(wait)
    try:
        read_start = time.perf_counter()
        after = observe({})
        result['observation_latency_ms'] = round((time.perf_counter()-read_start)*1000,1)
    except (RuntimeError, ValueError) as error:
        return dict(result, readback='unavailable', detail=str(error))
    if after.get('run_id') != obs['run_id']:
        last_instruments = None
        return dict(result, readback='mission_changed')
    result['telemetry_after'] = after
    if (after.get('authority', 'colin') != 'colin' or not epoch_matches(after, seat['epoch'])
            or after.get('authority_revision') != obs.get('authority_revision') or not after.get('active', True)):
        last_instruments = None
        return dict(result, readback='pilot_or_mission_changed')
    if after.get('observation_id') == obs.get('observation_id'):
        last_instruments = None
    if 'control_sequence' not in after or 't_s' not in after:
        return dict(result, readback='unconfirmed')
    if after['control_sequence'] == seq and after['t_s'] > obs['t_s'] and after['t_s'] >= (ack.get('apply_t_s') or 0):
        return dict(result, readback='input_observed', input_observed=True,
                    actuator_changes=measured_changes(obs, after),
                    sample_window_ms=round((after["t_s"] - obs["t_s"]) * 1000, 1),
                    measured_readback_ms=round((after['t_s']-ack['apply_t_s'])*1000,1) if ack.get('apply_t_s') is not None else None)
    return dict(result, readback='pending_or_superseded')


def objective(a):
    v = reviewed(a)
    return call('/api/objective', dict(text=a['text'], run_id=v['run_id']))


CONTROLS = dict(type='object', minProperties=1, additionalProperties=False, description='Use the active vehicle controls. R6 requires engine, collective_deg and tilt_deg together. Read surface_limits for Ricochet. Colin must command Harpie departure from the skids. Launch assistance is manual only.', properties=dict(
    engine=dict(type='number', minimum=0, maximum=1), collective=dict(type='number', minimum=0, maximum=1),
    vertical_speed_m_s=dict(type='number', minimum=-3, maximum=3, description='used in stability_mode attitude_vs'),
    pitch=dict(type='number', minimum=-1, maximum=1), roll=dict(type='number', minimum=-1, maximum=1), yaw=dict(type='number', minimum=-1, maximum=1, description='+1 = nose right; steers the front wheels on the road'),
    stability_mode=dict(type='string', enum=['off', 'rate_damping', 'attitude', 'attitude_vs']),
    pod_tilt_deg=dict(type='array', items=dict(type='number'), minItems=4, maxItems=4, description='0 = road, 90 = fans facing down'),
    leg_extension_m=dict(type='array', items=dict(type='number', minimum=0, maximum=.52), minItems=4, maxItems=4,
        description='Phantom FL, FR, RL, RR in metres. Road 0, VTOL .52 on all four. Airbrake does not extend the legs. Verify the measured extensions before vertical touchdown.'), wheel_drive=dict(type='array', items=dict(type='number'), minItems=4, maxItems=4),
    brake=dict(type='array', items=dict(type='number'), minItems=4, maxItems=4), booster_throttle=dict(type='array', items=dict(type='number'), minItems=2, maxItems=2),
    flap_deg=dict(type='array', items=dict(type='number'), minItems=2, maxItems=2), canard_pitch_deg=dict(type='array', items=dict(type='number'), minItems=2, maxItems=2),
    canard_fold=dict(type='string', enum=['deployed', 'folded']), wing=dict(type='string', enum=['hold', 'deploy', 'stow'])))
CONTROLS['properties'].update(
    collective_deg=dict(type='array', minItems=4, maxItems=4, items=dict(type='number',minimum=0,maximum=30)),
    tilt_deg=dict(type='array', minItems=4, maxItems=4, items=dict(type='array',minItems=2,maxItems=2,
                  items=dict(type='number',minimum=-20,maximum=20)),description='R6 X/Y pairs, max combined 20 degrees'),
    cabin_deg=dict(type='array',minItems=2,maxItems=3,items=dict(type='number')),
    cabin_level=dict(type='boolean'), posture=dict(type='string', enum=['standing', 'swan_dive', 'horizontal_prone']),
    airbrake=dict(type='string', enum=['on', 'off']),
    aileron_trim_deg=dict(type='array', minItems=2, maxItems=2, items=dict(type='number', minimum=-20, maximum=20)),
    throttle=dict(type='number',minimum=0,maximum=1))
for field in ('differential_thrust','rudder_deg','elevator_deg','aileron_deg','reverse_bucket',
              'ski_incidence_deg','ski_differential_deg','aft_ski_incidence_deg','ecu_assist'):
    CONTROLS['properties'][field] = dict(type='number',description='Ricochet helm, see current surface_limits')

# Keep Phantom's independent brake array and Nevaldi's scalar brake distinct.
properties = CONTROLS["properties"]
properties["brake"] = dict(anyOf=[properties["brake"], dict(type="number", minimum=0, maximum=1)])
for axis in ("pitch","roll"):
    properties[axis] = dict(type="number", minimum=-6.28318530718, maximum=6.28318530718,
                            description="Normalized -1..1 except Habilis extended attitude editor.")
properties.update(power=dict(type="number", minimum=-1, maximum=1, description="NV 0..1, Habilis -1..1"),
                  stand_deployed=dict(type="boolean", description="NV-001 kickstand. True deploys, false releases."),
                  lift=dict(type="number", minimum=0, maximum=1),
                  roll_rate_deg_s=dict(type="number", minimum=-360, maximum=360),
                  trim_ballast_l=dict(type="number", minimum=0, maximum=90),
                  wing_sweep_mode=dict(enum=["AUTO","DEPLOY","SWEEP"]),
                  cmg_mode=dict(enum=["LOCK","SPORT","FREE-ROLL","OFF"]),
                  cradle_mode=dict(enum=["HORIZON-LOCK","SPORT-BANK","HULL-LOCK"]),
                  depth_hold_m=dict(type=["number","null"], minimum=0))
for field in ("mode","overboost","desaturate_cmg","zero_power"):
    properties[field] = dict(type="boolean")
for field in ("wing_collective_deg","wing_diff_deg","xtail_pitch_deg","xtail_yaw_deg","xtail_roll_deg"):
    limit = 18 if field.startswith("wing") else 25
    properties[field] = dict(type=["number","null"], minimum=-limit, maximum=limit)

REVIEW = dict(run_id=dict(type='string', description='Run ID from the reviewed vtx_status'),
              pilot_epoch=dict(type='integer', minimum=0, description='Pilot epoch from that same vtx_status'))

TOOLS = {
    'vtx_status': (status, 'Flight status: run ID, authority, who holds the pilot seat, aircraft identity and pinned physics configuration, and current telemetry. Call this first.', dict(type='object', properties={})),
    'vtx_observe': (observe, 'Fresh pilot-visible telemetry from the running physics (position, altitude, speed, attitude, fans, wings, power, warnings). Use it before and after every command; never report an outcome you have not observed.', dict(type='object', properties={})),
    'vtx_take_seat': (take_seat, 'Claim only the seat reviewed in vtx_status. This replaces the incumbent. Native operators transfer Manual to Colin in VTX. Legacy request_authority=true requires explicit permission.',
                      dict(type='object', additionalProperties=False, properties=dict(**REVIEW, request_authority=dict(type='boolean')))),
    'vtx_command': (command, 'Send one flight-control action to the aircraft and request instrument readback. Check input_observed, then compare the actuator feedback and motion. Never retry a pending input blindly.', dict(type='object', required=['run_id', 'observation_id', 'controls', 'reason'], properties=dict(run_id=dict(type='string'), observation_id=dict(type='integer'), controls=CONTROLS, reason=dict(type='string', description='why, from the telemetry you observed'), observe_after_s=dict(type='number', minimum=0.1, maximum=10)))),
    'vtx_set_objective': (objective, "Record the user's goal on the reviewed run. Call vtx_status first.",
                          dict(type='object', additionalProperties=False, required=['text'], properties=dict(**REVIEW, text=dict(type='string')))),
}
INSTRUCTIONS = (
    "Use only the owner's objective and the pilot instruments. "
    "Review the vehicle, run_id, authority and pilot_epoch in vtx_status before taking a seat or setting the owner's goal. "
    "Pass that run_id and pilot_epoch to bind your decision. Recheck vtx_status after a change or refusal. "
    "Observe after taking the seat, decide and issue one action, then check its readback and achieved motion. "
    "R6 collective feathers after five simulated seconds without a new command. Phantom holds its last settings. "
    "Phantom A10-D vertical landing requires the separate landing legs. Check vtol_legs and individual "
    "extensions before descent. Radar ground reference is calibrated at spawn. A tilted pod can lift "
    "the tyre clear. Confirm support and settling independently of leg position. "
    "Colin must command Harpie departure directly from the skids. Harpie and Ricochet hold controls. Never claim a physical result from acceptance alone."
)


def handle(msg):
    m = msg.get('method'); p = msg.get('params') or {}
    if m == 'initialize':
        return dict(protocolVersion=p.get('protocolVersion', '2025-03-26'), capabilities=dict(tools={}), serverInfo=dict(name='vtx-pilot', version='1.0'), instructions=INSTRUCTIONS)
    if m == 'ping':
        return {}
    available = TOOLS
    if native_ready and native_ready.get("pilot_scoped"):
        available = {name: tool for name, tool in TOOLS.items() if name != "vtx_set_objective"}
    if m == 'tools/list':
        return dict(tools=[dict(name=n, description=d, inputSchema=s) for n, (_, d, s) in available.items()])
    if m == 'tools/call':
        fn = available.get(p.get('name'))
        if not fn:
            raise KeyError(p.get('name'))
        try:
            return dict(content=[dict(type='text', text=json.dumps(fn[0](p.get('arguments') or {})))], isError=False)
        except Exception as e:   # the model sees the simulator's own refusal text
            return dict(content=[dict(type='text', text=str(e))], isError=True)
    raise KeyError(m)


def main():
    global native_build
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--native-session', type=Path, metavar='DIRECTORY', help='Bind to this native game session')
    group.add_argument('--native-build', action='store_true', help='Bind only to this release and its single ready session')
    args = parser.parse_args()
    native_build = args.native_build
    if args.native_session is not None:
        try:
            connect_native(args.native_session)
        except RuntimeError as error:
            parser.error(str(error))
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        msg = json.loads(line)
        if 'id' not in msg:
            continue   # notification
        try:
            out = dict(jsonrpc='2.0', id=msg['id'], result=handle(msg))
        except KeyError as e:
            out = dict(jsonrpc='2.0', id=msg['id'], error=dict(code=-32601, message=f'Unknown method or tool: {e}'))
        sys.stdout.write(json.dumps(out) + '\n'); sys.stdout.flush()


if __name__ == '__main__':
    main()
