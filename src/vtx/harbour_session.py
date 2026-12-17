"""Run the marine solver outside the aircraft clock and persist complete fleet snapshots."""

from __future__ import annotations

import base64
from concurrent.futures import ThreadPoolExecutor
from copy import copy, deepcopy
from datetime import datetime, timezone
from functools import partial
import gzip
import hashlib
import json
import math
import multiprocessing
import os
from pathlib import Path
import threading
import time
import uuid


PREVIOUS_FLEET_DEPENDENCIES = "beb05b30b34be33f648a80e78fa6de18cf3d415e1cbb52084a85d5eb078beceb"
SINGLE_PASS_FLEET_DEPENDENCIES = "95e8f62086a8333f1b2b96c35fac2d482d78f69a11aaca90f356ca6a1f4084e4"
ARRAY_CAPTURE_FLEET_DEPENDENCIES = "fd3d0ce1a15884be8ac58ef529111a181920cfed95db748aed51a348bb9b39c9"
SAMPLE_REUSE_FLEET_DEPENDENCIES = "775b90acbd6315599e63b176c5de80cc2392cc81875496a258958469cda42ef6"
# Sparse changed-cell SWE kernel: bitwise the stock stencil, same cadence and stored state.
SHARED_WATER_FLEET_DEPENDENCIES = "89f2cb34dcc52c7e41d9ad388fb11dce67d1844fa72f51e4e1b93a0544c0fbb2"
# Adds observational capsize state. The shared force laws and water cadence are unchanged.
CAPSIZE_FLEET_DEPENDENCIES = "737844d9236df07391d4062a375c56c076e2949964fe6b1f325d693768a86015"
WATER_ARRAY_ENCODING = "float64-le-base64"
WATER_ARRAY_KEYS = ("h", "hu", "hv")


def _restore_worker_fleet(world, state):
    from .harbour_fleet import dependency_fingerprint
    from .harbour_trial import fleet_type

    # These pinned changes preserve the force law, step cadence and stored state.
    # Leave the original save and the world, model, and solver cadence checks intact.
    dependencies = dependency_fingerprint()
    known_equivalents = ()
    if dependencies in (SHARED_WATER_FLEET_DEPENDENCIES, CAPSIZE_FLEET_DEPENDENCIES):
        known_equivalents = (
            PREVIOUS_FLEET_DEPENDENCIES, SINGLE_PASS_FLEET_DEPENDENCIES,
            ARRAY_CAPTURE_FLEET_DEPENDENCIES, SAMPLE_REUSE_FLEET_DEPENDENCIES,
            SHARED_WATER_FLEET_DEPENDENCIES,
        )
    if isinstance(state, dict) and state.get("dependencies_sha256") in known_equivalents:
        state = {**state, "dependencies_sha256": dependencies}
    return fleet_type(world).restore(world, state)


def _advance_water_in_strips(advance, field, dt, *, executor=None):
    """Keep the existing local SWE stencil in cache, including true wall faces."""
    import numpy as np

    strip_rows = 64
    rows = field.h.shape[0]
    if rows <= strip_rows:
        advance(field, dt)
        return

    inputs = field.h, field.hu, field.hv, field.bed
    outputs = tuple(np.empty_like(layer) for layer in inputs[:3])
    def advance_strip(start):
        patch = copy(field)
        stop = min(start + strip_rows, rows)
        top, bottom = max(0, start - 1), min(rows, stop + 1)
        patch.h, patch.hu, patch.hv, patch.bed = (layer[top:bottom] for layer in inputs)
        advance(patch, dt)
        core = slice(start - top, stop - top)
        for out, result in zip(outputs, (patch.h, patch.hu, patch.hv)):
            out[start:stop] = result[core]

    dispatch = executor.map if executor else map
    for _ in dispatch(advance_strip, range(0, rows, strip_rows)):
        pass
    field.h, field.hu, field.hv = outputs


def _partition_harbour_water(fleet, executor=None):
    if fleet.water._repeated_basin:
        stencil = fleet.water.shallow._advance_substep
        stencil.stock = partial(_advance_water_in_strips, stencil.stock, executor=executor)


def _encode(fleet):
    import numpy as np

    # Validate each binary matrix before the strict encoder handles the metadata.
    state = fleet.serialize(validate_json=False, water_arrays=True)
    shallow = state["water"]["native"]["shallow"]
    for key in WATER_ARRAY_KEYS:
        array = np.asarray(shallow[key], dtype="<f8")
        if not np.isfinite(array).all():
            raise ValueError(f"Invalid harbour water array {key}")
        shallow[key] = base64.b64encode(array.tobytes()).decode("ascii")
    shallow["array_encoding"] = WATER_ARRAY_ENCODING
    raw = json.dumps(state, allow_nan=False, separators=(",", ":")).encode()
    return gzip.compress(raw, compresslevel=1, mtime=0)


def _decode(payload):
    import numpy as np

    state = json.loads(gzip.decompress(payload))
    if not isinstance(state, dict):
        return state
    water = state.get("water", {}).get("native", {})
    shallow = water.get("shallow", {})
    if "array_encoding" not in shallow:
        return state
    if shallow.pop("array_encoding") != WATER_ARRAY_ENCODING:
        raise ValueError("Unrecognized harbour water array encoding")
    nx, ny = shallow["nx"], shallow["ny"]
    if type(nx) is not int or type(ny) is not int or nx < 1 or ny < 1:
        raise ValueError("Invalid harbour water grid dimensions")
    size = nx * ny * 8
    for key in WATER_ARRAY_KEYS:
        value = shallow[key]
        if not isinstance(value, str) or len(value) != 4 * ((size + 2) // 3):
            raise ValueError(f"Invalid harbour water array length for {key}")
        raw = base64.b64decode(value, validate=True)
        if len(raw) != size:
            raise ValueError(f"Invalid harbour water array bytes for {key}")
        array = np.frombuffer(raw, dtype="<f8").reshape(ny, nx)
        if not np.isfinite(array).all():
            raise ValueError(f"Invalid harbour water array {key}")
        shallow[key] = array.tolist()
    return state


def _public_fleet(fleet):
    """Attach read-only free-surface samples from the same instant as the boat poses."""
    state=fleet.public()
    if getattr(fleet,'scenery',None):state['iris']=fleet.scenery.doors(fleet.data)
    survey=getattr(fleet.world.source,'vaderland',{}).get('harbour_surface')
    if not survey:
        return state
    import numpy as np

    n,spacing,snap=survey['samples'],survey['spacing_m'],survey['snap_m']
    width=(n-1)*spacing
    axis=np.arange(n)*spacing
    gx,gy=np.meshgrid(axis,axis)
    patches=[]
    seen=set()
    for boat in state['boats']:
        x,y=(np.round(np.asarray(boat['position'][:2])/snap)*snap-width/2).tolist()
        if (x,y) in seen:
            continue
        seen.add((x,y))
        sample=fleet.water.evaluate(gx+x,gy+y,t=state['t_s'],eta_only=True)
        # Dry samples have no free surface and must not lift the chart up a
        # steep shore. The chart boundary already excludes land and islands.
        offsets=np.where(sample.depth>0,sample.eta-state['water_level_m'],0).astype('<f4')
        patches.append(dict(origin=[x,y],offset_f32le=base64.b64encode(offsets.tobytes()).decode('ascii')))
    state['water_surface']=dict(samples=n,spacing_m=spacing,patches=patches)
    return state


def _publish(path, payload):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name("." + path.name + "." + uuid.uuid4().hex + ".tmp")
    try:
        with temporary.open("xb") as stream:
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        # Windows can briefly deny replacement while another process has the
        # old checkpoint open. Keep the durable file until the atomic swap works.
        for delay in (0.01, 0.025, 0.05, 0.1, None):
            try:
                os.replace(temporary, path)
                break
            except OSError as exc:
                if delay is None or getattr(exc, "winerror", None) not in (5, 32, 33):
                    raise
                time.sleep(delay)
    finally:
        temporary.unlink(missing_ok=True)


class _MarineJournal:
    """An exclusive file for each worker attachment, with one writer and ordered records."""

    def __init__(self, directory):
        directory.mkdir(parents=True, exist_ok=True)
        self.run_id = uuid.uuid4().hex
        self.stream = (directory / (self.run_id + ".jsonl")).open("xb")
        self.sequence = 0
        self.failed = False

    def append(self, kind, fleet, *, durable=True, **values):
        record = dict(schema="vtx-marine-journal-1", run_id=self.run_id,
                      sequence=self.sequence, kind=kind, step=fleet.step_count,
                      t_s=float(fleet.data.time), utc=datetime.now(timezone.utc).isoformat(),
                      **values)
        try:
            raw = json.dumps(record, allow_nan=False, separators=(",", ":")).encode("utf-8")
            self.stream.write(raw + b"\n")
            self.stream.flush()
            self.sequence += 1
            if durable:
                os.fsync(self.stream.fileno())
        except (ValueError, OSError):
            self.failed = True
            raise

    def sample(self, fleet):
        state = fleet.public()
        self.append("sample", fleet, boats=state["boats"], selected_id=state["selectedId"],
                    water_level_m=state["water_level_m"], events=state["events"])

    def close(self):
        self.stream.close()


def _rebuild_fleet_with_profile(world, fleet, boat_id, profile):
    from .harbour_fleet import _WaterReference

    fleet._validate_clocks()
    definitions = deepcopy(fleet.definitions)
    definition = next(v for v in definitions if v["id"] == boat_id)
    if profile is None:
        definition.pop("profile", None)
    else:
        definition["profile"] = profile
    result = type(fleet)(world, vessels=definitions, water_config=fleet.water.config)
    result.water.restore_state(fleet.water.checkpoint_state())
    result.step_count = fleet.step_count
    result.data.time = fleet.data.time
    result.selectedId = fleet.selectedId
    result.events = deepcopy(fleet.events)
    result.occupancy = deepcopy(fleet.occupancy)
    result.moorings = deepcopy(fleet.moorings)
    # Profile changes can move shared model indices, but scenery keeps its mocap order.
    result.data.mocap_pos[:] = fleet.data.mocap_pos
    result.data.mocap_quat[:] = fleet.data.mocap_quat
    result.data.userdata[:] = fleet.data.userdata

    for other_id, other in fleet.crafts.items():
        if other_id == boat_id:
            continue
        replacement = result.crafts[other_id]
        other.water_field = _WaterReference(fleet.water)
        try:
            saved = other.checkpoint_state()
        finally:
            other.water_field = fleet.water
        replacement.water_field = _WaterReference(result.water)
        try:
            replacement.restore_state(saved)
        finally:
            replacement.water_field = result.water
        replacement.last_hydro = deepcopy(other.last_hydro)
        replacement.last_munk_moment_nm = other.last_munk_moment_nm.copy()
        replacement._mass_version = other._mass_version

        before, after = fleet.mappings[other_id], result.mappings[other_id]
        for old_joint, new_joint in zip(before["joints"], after["joints"], strict=True):
            _, old_q, nq, _, old_v, nv = old_joint
            _, new_q, _, _, new_v, _ = new_joint
            result.data.qpos[new_q:new_q+nq] = fleet.data.qpos[old_q:old_q+nq]
            for name in ("qvel", "qacc_warmstart", "qfrc_applied"):
                getattr(result.data, name)[new_v:new_v+nv] = getattr(fleet.data, name)[old_v:old_v+nv]
        for native_id, old_idx in before["actuators"].items():
            result.data.ctrl[after["actuators"][native_id]] = fleet.data.ctrl[old_idx]
        for native_id, old_idx in before["bodies"].items():
            result.data.xfrc_applied[after["bodies"][native_id]] = fleet.data.xfrc_applied[old_idx]

    if hasattr(result, "race_clocks"):
        for key, clock in result.race_clocks.items():
            clock.restore(deepcopy(fleet.race_clocks[key].save()))
        result.race_fouls.update(fleet.race_fouls)
        if result.races:
            for key, clock in result.race_lines.items():
                clock.restore(deepcopy(fleet.race_lines[key].save()))
            result.race_line_fouls.update(fleet.race_line_fouls)
    return result


def _restart_boat(world, fleet, body, *, free_pose=None):
    """Stage a fresh selected vessel while retaining the fleet and water clock."""
    from .ricochet.plant import RicochetCraft
    from .ricochet.real_components import resolve_profile_id

    boat_id = body["boatId"]
    if boat_id != fleet.selectedId:
        raise ValueError("Boat selection changed; select the boat again")
    definition = next(v for v in fleet.definitions if v["id"] == boat_id)
    old_profile = fleet.crafts[boat_id].profile_id
    profile = resolve_profile_id(body["profile"]) if "profile" in body else old_profile
    berth_id = definition["berth_id"]
    berth = fleet.berths[berth_id]
    stage = body.get('timeTrial', False)
    if type(stage) is not bool:
        raise ValueError('Invalid time trial staging request')
    trial = fleet.world.harbour.get('timeTrial') if stage else None
    if stage and trial is None:
        raise ValueError('This harbour has no time trial')
    race_id = body.get('raceId')
    if race_id is not None:
        if type(race_id) is not str or stage:
            raise ValueError('Invalid race staging request')
        trial = next((race for race in fleet.world.harbour.get('races') or () if race['id'] == race_id), None)
        if trial is None:
            raise ValueError('This harbour has no such race')
    xy = trial['position'] if trial else body.get("position")
    if xy is None:
        if fleet.occupancy.get(berth_id, boat_id) != boat_id:
            raise ValueError("Home berth occupied; choose an open water position")
        xy = fleet.world.to_world([berth["x"], berth["y"]])
        heading = -berth["heading"]
    else:
        if (not isinstance(xy, list) or len(xy) != 2 or
                any(type(n) not in (int, float) or not math.isfinite(n) for n in xy) or
                (free_pose is None and not fleet.world.mask(*xy))):
            raise ValueError("Choose a position in harbour water, in world metres")
        berth_id = None
        heading = trial["heading_rad"] if trial else fleet._pose(boat_id)[1]
        if free_pose is not None:
            heading = math.radians(90. - free_pose["departure_heading_deg"])

    # spawn resets a craft's water field. Spawn on its private field before
    # attaching the existing shared field, so the other vessel keeps its wake.
    if profile != old_profile:
        result = _rebuild_fleet_with_profile(world, fleet, boat_id, profile)
    else:
        result = type(fleet).restore(world, fleet.serialize())
        # Restore recomputes this display channel before reinstating the shared hydro cache.
        for other_id, other in fleet.crafts.items():
            if other_id != boat_id:
                result.crafts[other_id].last_munk_moment_nm = other.last_munk_moment_nm.copy()
    old = result.crafts[boat_id]
    craft = RicochetCraft(result.world, variant=old.variant, hull_variant=old.hull_variant,
                          water_config=result.water.config, load_case="LC-01", hydro_stride=old.hydro_stride,
                          profile=profile)
    result._retime_adapter(craft)
    craft.spawn(*xy, result.water.config.water_level_m, yaw_deg=math.degrees(heading))
    if free_pose is not None:
        from placement import finish_pose
        craft.data.qpos[2] = free_pose["surface_z_m"] + free_pose["height_offset_m"]
        finish_pose(craft.model, craft.data, free_pose)
    craft.water_field = result.water
    craft.step_count = result.step_count
    craft.data.time = result.data.time
    result.crafts[boat_id] = craft
    mapping = result.mappings[boat_id]
    for oq, sq, nq, ov, sv, nv in mapping["joints"]:
        result.data.qpos[sq:sq+nq] = craft.data.qpos[oq:oq+nq]
        result.data.qvel[sv:sv+nv] = 0
        result.data.qacc_warmstart[sv:sv+nv] = 0
        result.data.qfrc_applied[sv:sv+nv] = 0
    for actuator in mapping["actuators"].values():
        result.data.ctrl[actuator] = 0
    for mapped_body in mapping["bodies"].values():
        result.data.xfrc_applied[mapped_body] = 0
    result._copy_masses()
    moving = set(mapping["gids"])
    if free_pose is None and any((c.geom1 in moving) != (c.geom2 in moving) and c.dist < 0 for c in result.data.contact):
        raise ValueError("Boat has insufficient clearance at this position")
    result.release(boat_id)
    if berth_id:
        result.occupancy[berth_id] = boat_id
        result.moorings[boat_id] = dict(berth_id=berth_id, xy=list(xy), heading=heading)
    if hasattr(result,'reset_trial'):
        result.reset_trial(boat_id)
    event = dict(craft_id=boat_id, xy=list(xy), berth_id=berth_id)
    if profile != old_profile or "profile" in body:
        event["profile_id"] = profile
    result._event("restarted", **event)
    return result


def _run(connection, rate, seed, snapshot, environment, periodic):
    with ThreadPoolExecutor(max_workers=2, thread_name_prefix="harbour-water") as water_workers:
        _serve_fleet(connection, rate, seed, snapshot, environment, water_workers, periodic)


def _serve_fleet(connection, rate, seed, snapshot, environment, water_workers, periodic):
    """Only this process mutates the fleet. Commands and snapshots run between solver steps."""
    try:
        import mujoco as mj

        from .world import make_world
        from .harbour_fleet import DT
        from .harbour_trial import fleet_type

        world = make_world(environment, seed=seed)
        fleet_class = fleet_type(world)
        fleet = (
            _restore_worker_fleet(world, _decode(snapshot))
            if snapshot is not None
            else fleet_class(world)
        )
        _partition_harbour_water(fleet, water_workers)
        connection.send((True, None))
    except Exception as exc:
        connection.send((False, str(exc)))
        connection.close()
        return
    current = None
    journal = None
    last_sample_step = fleet.step_count
    sample_steps = round(1.0 / DT)
    fault = None
    last = time.monotonic()
    due = 0.0
    helm_paused = False
    published = last
    try:
        while True:
            # A timed pipe poll on Windows can round 1 ms up to a full 15 ms.
            # Check commands immediately while running and pace only unused time.
            if connection.poll(0.0 if current and rate.value and not fault and not helm_paused else 0.1):
                action, body = connection.recv()
                try:
                    if action == "close":
                        if journal and not journal.failed:
                            journal.sample(fleet)
                            journal.append("end", fleet, fault=fault)
                        connection.send((True, None))
                        return
                    if action in ("attach", "attach_quiet", "recording"):
                        # A live helm can opt in without restarting the water solver.
                        # Recorder lifetime and the durable ownership snapshot are independent.
                        attaching = action != "recording"
                        if attaching and current is not None:
                            raise ValueError("The harbour worker is already attached")
                        if not attaching and (current is None or type(body) is not bool):
                            raise ValueError("Expected an attached worker and a recording choice")
                        path = Path(body) if attaching else current
                        enabled = action == "attach" if attaching else body
                        if enabled and journal is None:
                            payload = _encode(fleet)
                            incoming = _MarineJournal(path.parent / "harbour-journal")
                            try:
                                incoming.append(
                                    "start", fleet, environment=environment, seed=seed,
                                    dependencies_sha256=fleet.dependencies_sha256,
                                    world_sha256=fleet.world_sha256, model_xml_sha256=fleet.model_xml_sha256,
                                    mujoco_version=mj.__version__,
                                    dynamics_id=fleet.dynamics_id, vessels=fleet.definitions,
                                    sample_interval_steps=sample_steps,
                                    checkpoint_sha256=hashlib.sha256(payload).hexdigest(),
                                    restored_from_sha256=hashlib.sha256(snapshot).hexdigest() if attaching and snapshot else None,
                                )
                                incoming.sample(fleet)
                                _publish(path, payload)
                            except BaseException:
                                incoming.close()
                                raise
                            journal = incoming
                            last_sample_step = fleet.step_count
                        elif not enabled and journal is not None:
                            try:
                                if not journal.failed:
                                    journal.sample(fleet)
                                    journal.append("end", fleet, fault=fault)
                            finally:
                                journal.close()
                                journal = None
                        elif attaching:
                            _publish(path, _encode(fleet))
                        if attaching:
                            current = path
                            last = published = time.monotonic()
                        result = journal.run_id if journal else None
                    elif action == "pause_helm":
                        if type(body) is not bool:
                            raise ValueError("Invalid helm pause")
                        helm_paused = body
                        last = time.monotonic()
                        due = 0.0
                        result = None
                    elif action == "iris":
                        fleet.scenery.command(fleet.data,body['door'],body['open'],body['snap'])
                        mj.mj_forward(fleet.model,fleet.data)
                        if current:_publish(current,_encode(fleet))
                        result=fleet.scenery.doors(fleet.data)
                    elif action == "snapshot":
                        result = _encode(fleet)
                    elif action == "publish":
                        _publish(current, _encode(fleet))
                        published = time.monotonic()
                        result = None
                    elif action == "model":
                        result = fleet.visual_geometry(body)
                    elif action == "status":
                        result = _public_fleet(fleet)
                        result["physics"]["scheduler_backlog_s"] = max(0.0, due)
                        if fault:
                            result["error"] = fault
                    elif action in ("restart", "set_profile"):
                        if action == "set_profile" and "profile" not in body:
                            raise ValueError("Select a Ricochet profile explicitly")
                        candidate = _restart_boat(world, fleet, body)
                        _partition_harbour_water(candidate, water_workers)
                        payload = _encode(candidate)
                        if current is not None:
                            if journal:
                                history = current.parent / "harbour-history" / (uuid.uuid4().hex + ".json.gz")
                                prior = _encode(fleet)
                                journal.sample(fleet)
                                _publish(history, prior)
                            _publish(current, payload)
                        fleet = candidate
                        if journal:
                            journal.append("restart", fleet, request=body, vessels=fleet.definitions,
                                           prior_checkpoint_sha256=hashlib.sha256(prior).hexdigest(),
                                           checkpoint_sha256=hashlib.sha256(payload).hexdigest())
                        last = published = time.monotonic()
                        due = 0.
                        result = _public_fleet(fleet)
                    else:
                        if fault:
                            raise ValueError("Harbour simulation stopped: " + fault)
                        boat = body["boatId"]
                        if action == "select":
                            fleet.select(boat)
                        elif action == "command":
                            fleet.action(boat, body["command"])
                        elif action == "dock":
                            fleet.dock(boat, body["berthId"])
                        elif action == "undock":
                            fleet.release(boat)
                        else:
                            raise ValueError("Unknown harbour action")
                        # Ownership changes survive a process exit independently of the flight.
                        if action != "command" and current:
                            _publish(current, _encode(fleet))
                            published = time.monotonic()
                        if journal:
                            journal.append("helm", fleet, durable=action != "command", action=action, request=body)
                        result = _public_fleet(fleet)
                    connection.send((True, result))
                except (ValueError, KeyError, TypeError, IndexError, OSError) as exc:
                    if journal and journal.failed:
                        fault = str(exc)
                    connection.send((False, str(exc)))
            now = time.monotonic()
            speed = rate.value
            if not current or not speed or fault or helm_paused:
                last = now
                due = 0.0
                continue
            due += (now - last) * speed
            last = now
            try:
                # Check the pipe between steps even if the water solver is behind wall time.
                if due >= DT:
                    fleet.step()
                    due -= DT
                    if fleet.step_count - last_sample_step >= sample_steps:
                        if journal and periodic.value:
                            journal.sample(fleet)
                        last_sample_step = fleet.step_count
                else:
                    time.sleep(min((DT - due) / speed, 0.01))
                if now - published >= 2.0:
                    if journal and periodic.value:
                        _publish(current, _encode(fleet))
                    published = now
            except Exception as exc:
                fault = str(exc)
                if journal and not journal.failed:
                    try:
                        journal.append("fault", fleet, error=fault)
                    except (ValueError, OSError):
                        pass  # The worker status still reports the durable-write failure.
    except (EOFError, BrokenPipeError):
        pass
    finally:
        if journal:
            journal.close()
        connection.close()


class FleetWorker:
    def __init__(self, seed, payload, environment="airport"):
        ctx = multiprocessing.get_context("spawn")
        self.generation = uuid.uuid4().hex
        self.rate = ctx.Value("d", 0.0, lock=False)
        self.periodic = ctx.Value("b", True, lock=False)
        self.pipe, child = ctx.Pipe()
        self.process = ctx.Process(target=_run, args=(child, self.rate, seed, payload, environment, self.periodic), daemon=True)
        try:
            self.process.start()
            child.close()
            self._receive()
        except BaseException:
            child.close()
            self.close()
            raise

    def _receive(self):
        if not self.pipe.poll(120):
            self.close(force=True)
            raise ValueError("Harbour worker timed out")
        try:
            ok, value = self.pipe.recv()
        except (OSError, EOFError) as exc:
            raise ValueError("Harbour worker stopped") from exc
        if not ok:
            raise ValueError(value)
        return value

    def request(self, action, body=None):
        if not self.process.is_alive():
            raise ValueError("Harbour worker is unavailable")
        self.pipe.send((action, body))
        return self._receive()

    def close(self, force=False):
        if self.process.pid is not None:
            if self.process.is_alive() and not force:
                try:
                    self.pipe.send(("close", None))
                    self.process.join(2)
                except (EOFError, OSError):
                    pass
            if self.process.is_alive():
                self.process.terminate()
                self.process.join()
        self.pipe.close()


class HarbourSession:
    def __init__(self, data_root, environment="airport"):
        self.directory = Path(data_root) / "pilot"
        self.environment = environment
        self.worker = None
        self.lock = threading.RLock()
        self.rate = 0.0
        self.periodic = True
        self.recording = True
        self.iris_targets={}

    @property
    def current(self):
        return self.directory / "airport-harbour-current.json.gz"

    @property
    def saved(self):
        return self.directory / "airport-harbour-save.json.gz"

    def set_rate(self, rate):
        self.rate = rate
        worker = self.worker
        if worker:
            worker.rate.value = rate

    def set_recording(self, enabled):
        """Change the writer at a solver boundary without changing helm authority."""
        if type(enabled) is not bool:
            raise ValueError("Expected a recording choice")
        with self.lock:
            if self.recording != enabled:
                if self.worker:
                    journal_id = self.worker.request("recording", enabled)
                self.recording = enabled
                return journal_id if self.worker else None

    def set_periodic(self, enabled):
        """Keep water moving during position flights without background recording.

        Ownership changes, explicit saves, errors and shutdown stay durable.
        A previously started publication is allowed to complete atomically.
        """
        with self.lock:
            self.periodic = enabled
            if self.worker:
                self.worker.periodic.value = enabled

    def finish_position(self):
        """Publish the water state at the same orderly boundary as the flight."""
        with self.lock:
            if self.worker and not self.periodic:
                self.worker.request("publish")

    def _replace(self, seed, payload):
        incoming = FleetWorker(seed, payload, self.environment)
        self.install(incoming,fresh=payload is None)

    def install(self, incoming, *, fresh=False):
        """A rejected fleet is never attached. The outgoing fleet remains usable on failure."""
        with self.lock:
            outgoing = self.worker
            if outgoing:
                outgoing.rate.value = 0.0
                outgoing.request("status")  # barrier before replacing the durable current snapshot
            try:
                incoming.request("attach" if self.recording else "attach_quiet", str(self.current))
            except BaseException:
                if outgoing:
                    outgoing.rate.value = self.rate
                incoming.close()
                raise
            if fresh:
                for door,opened in self.iris_targets.items():
                    incoming.request('iris',dict(door=door,open=opened,snap=True))
            self.worker = incoming
            self.worker.periodic.value = self.periodic
            self.worker.rate.value = self.rate
            if outgoing:
                outgoing.close()

    def _recover(self, seed):
        if self.worker is None and self.current.is_file():
            self._replace(seed, self.current.read_bytes())

    def status(self, world, *, resume=True):
        with self.lock:
            available = bool(getattr(world, "harbour", None))
            if available and resume:
                self._recover(world.seed)
            status = (
                self.worker.request("status")
                if available and self.worker
                else dict(boats=[], berths=[], selectedId=None)
            )
            return dict(
                status,
                available=available,
                initialized=bool(available and self.worker),
                generation=self.worker.generation if available and self.worker else None,
                saved=self.saved.is_file(),
            )

    def act(self, world, action, body):
        if not getattr(world, "harbour", None):
            raise ValueError("Harbour controls require Main Airport")
        with self.lock:
            if action == "restore":
                if not self.saved.is_file():
                    raise ValueError("No saved harbour fleet")
                self._replace(world.seed, self.saved.read_bytes())
            else:
                self._recover(world.seed)
                if action == "activate" and not self.worker:
                    self._replace(world.seed, None)
                elif not self.worker:
                    raise ValueError("Activate the harbour fleet first")
                elif action == "save":
                    blob = self.worker.request("snapshot")
                    _publish(self.saved, blob)
                elif action != "activate":
                    self.worker.request(action, body)
            return self.status(world, resume=False)

    def set_iris(self,door,opened,snap):
        with self.lock:
            if self.worker:self.worker.request('iris',dict(door=door,open=opened,snap=snap or not self.rate))
            self.iris_targets[door]=opened

    def model(self, world, boat_id):
        with self.lock:
            if not getattr(world, "harbour", None) or not self.worker:
                raise ValueError("Harbour fleet is unavailable")
            return self.worker.request("model", boat_id)

    def flight_snapshot(self, force=False):
        # Regular aircraft checkpoints read the most recent completed water step snapshot
        # without invoking or waiting on the water solver. Explicit saves capture a fresh barrier.
        if force:
            with self.lock:
                payload = self.worker.request("snapshot") if self.worker else None
        else:
            payload = None
        if payload is None:
            if not self.current.is_file():
                return None
            payload = self.current.read_bytes()
        return dict(
            schema="airport-harbour-gzip-1",
            sha256=hashlib.sha256(payload).hexdigest(),
            data=base64.b64encode(payload).decode("ascii"),
        )

    @staticmethod
    def stage(seed, envelope, environment="airport"):
        if not isinstance(envelope, dict):
            raise ValueError("Invalid harbour checkpoint")
        if envelope.get("schema") != "airport-harbour-gzip-1":
            raise ValueError("Unrecognized harbour checkpoint format")
        payload = base64.b64decode(envelope["data"], validate=True)
        if hashlib.sha256(payload).hexdigest() != envelope.get("sha256"):
            raise ValueError("Harbour checkpoint digest mismatch")
        return FleetWorker(seed, payload, environment)

    def restore_flight(self, state, staged):
        if "harbour_fleet" not in state:
            return
        if staged is not None:
            self.install(staged)
            return
        with self.lock:
            if self.worker:
                self.worker.close()
                self.worker = None
            self.current.unlink(missing_ok=True)

    def take_over(self, staged_session):
        """Adopt a validated checkpoint fork after its evidence has been published."""
        staged = staged_session.worker
        if staged is not None:
            self.install(staged)
            staged_session.worker = None
        else:
            self.restore_flight({"harbour_fleet": None}, None)

    def close(self):
        with self.lock:
            if self.worker:
                try:
                    _publish(self.current, self.worker.request("snapshot"))
                finally:
                    self.worker.close()
                    self.worker = None
