"""Inspect retained native flights and restore explicitly selected parked sorties."""

from __future__ import annotations

import asyncio
from contextlib import contextmanager
import hashlib
import math
import json
import os
from pathlib import Path
import re
import shutil
import stat
from tempfile import NamedTemporaryFile, TemporaryDirectory
from typing import NamedTuple

from fastapi import APIRouter, HTTPException
from starlette.routing import Mount


SESSION_ID = re.compile(r"[0-9a-f]{32}")
RUN_ID = re.compile(r"[A-Za-z0-9-]{1,96}")
CONTEXT_FILES = ("metadata.json", "model.xml", "model.xml.gz", "aircraft_identity.json")
MAX_INDEX_DOCUMENT = 2 * 1024 * 1024


def closed_session(path: Path) -> bool:
    # Normal shutdown removes both markers only after closing Road's recorders.
    if not any(os.path.lexists(path / name) for name in ("ready.json", "initial-world.json")):
        return True
    # A hard crash can leave both markers. Only an unequivocally dead backend
    # permits recovery. An inaccessible or reused PID stays busy.
    ready = child(path, "ready.json")
    if ready is None:
        return False
    try:
        with ready.open("rb") as stream:
            pid = json.loads(stream.read(65536))["pid"]
        if type(pid) is not int or not 0 < pid <= 0xffffffff:
            return False
        if os.name != "nt":
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return True
            return False
        import ctypes
        from ctypes import wintypes
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
        kernel.OpenProcess.restype = wintypes.HANDLE
        handle = kernel.OpenProcess(0x00100000, False, pid)  # SYNCHRONIZE
        if not handle:
            return ctypes.get_last_error() == 87  # ERROR_INVALID_PARAMETER: PID does not exist.
        kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
        kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
        try:
            return kernel.WaitForSingleObject(handle, 0) == 0
        finally:
            kernel.CloseHandle(handle)
    except (OSError, OverflowError, TypeError, KeyError, ValueError):
        return False


def saved_directory(session: Path) -> Path | None:
    pilot = child(session, "pilot")
    return child(pilot, "saved-flights") if pilot is not None else None


def check_prior_session(session: Path, scenario: dict) -> dict:
    """Register interrupted flights for recovery without restoring a parked selection."""
    empty = {"status": "empty"}
    if not scenario.get("multi_vehicle"):
        return empty
    expected = {"schema": 1, "scenario": scenario.get("archive_scenario", "playgrounds"),
                "environment": scenario["environment"],
                "version": scenario["version"], "world_hash": scenario["world_hash"]}
    sources = []
    for root in session.parent.iterdir():
        if root == session or not SESSION_ID.fullmatch(root.name) or child(session.parent, root.name) is None:
            continue
        marker = child(root, "native-scenario.json")
        if marker is None:
            continue
        try:
            manifest = json.loads(marker.read_bytes())
            if (isinstance(manifest, dict) and manifest.get("established", True)
                    and not manifest.get("diagnostic", False)
                    and all(manifest.get(key) == value for key, value in expected.items())):
                sources.append((marker.stat().st_mtime_ns, root.name, root))
        except (ValueError, OSError):
            continue
    if not sources:
        return empty
    prior = max(sources)[2]
    origin = {"source": prior.name}
    if not closed_session(prior):
        return {"status": "busy", **origin}
    pilot = child(prior, "pilot")
    if pilot is None:
        return empty
    # The recovery path verifies any interrupted checkpoint before a new run.
    # Parked selections and completed flight records stay in their source sessions.
    if os.path.lexists(pilot / "live-flight-checkpoint.json"):
        write_claim(session / "native-prior-recovery.json", origin)
        return {"status": "recovery", **origin}
    return empty


def claim_directory(session: Path) -> Path:
    return session.parent / ".native-flight-ownership"


def read_claim(session: Path, run_id: str) -> dict | None:
    path = claim_directory(session) / (run_id + ".json")
    try:
        if path.resolve(strict=True) != path:
            raise ValueError("Redirected restore receipt.")
        receipt = json.loads(path.read_bytes())
        if receipt["run_id"] != run_id or not all(SESSION_ID.fullmatch(receipt[key]) for key in ("source", "owner")):
            raise ValueError("Invalid restore receipt.")
        return receipt
    except FileNotFoundError:
        return None


def claim_owner(session: Path, run_id: str, receipt: dict | None) -> str | None:
    if receipt is None:
        return None
    owner = session.parent / receipt["owner"]
    # The OS releases the lock after a crash. A closed importer that never
    # published the run left the original owner as the last restorable copy.
    if receipt.get("phase") == "importing" and closed_session(owner) and not os.path.lexists(owner / "evidence/flights" / run_id):
        return receipt["source"]
    return receipt["owner"]


def write_claim(path: Path, receipt: dict) -> None:
    with NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as out:
        temporary = Path(out.name)
        try:
            json.dump(receipt, out)
            out.flush()
            os.fsync(out.fileno())
        except BaseException:
            out.close()
            temporary.unlink(missing_ok=True)
            raise
    try:
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


@contextmanager
def claim_restore(session: Path, source: str, run_id: str):
    """Serialize imports of one run across independent native game processes."""
    directory = claim_directory(session)
    directory.mkdir(exist_ok=True)
    if directory.resolve(strict=True) != directory:
        raise ValueError("Redirected restore receipts directory.")
    lock_path = directory / (run_id + ".lock")
    if os.path.lexists(lock_path) and child(directory, lock_path.name) is None:
        raise ValueError("Redirected restore lock.")
    with lock_path.open("a+b") as lock:
        lock.seek(0)
        try:
            if os.name == "nt":
                import msvcrt
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as exc:
            raise HTTPException(409, "Another native session is already restoring this flight.") from exc
        # Closing the handle releases the OS lock, including on process exit.
        receipt = read_claim(session, run_id)
        if claim_owner(session, run_id, receipt) not in (None, source):
            raise HTTPException(409, "Another session has already restored this parked flight.")
        path = directory / (run_id + ".json")
        next_owner = {"run_id": run_id, "source": source, "owner": session.name, "phase": "importing"}
        write_claim(path, next_owner)
        try:
            yield
        except BaseException:
            if not os.path.lexists(session / "evidence/flights" / run_id):
                if receipt is None:
                    path.unlink(missing_ok=True)
                else:
                    write_claim(path, receipt)
            raise
        else:
            try:
                write_claim(path, {**next_owner, "phase": "restored"})
            except OSError:
                # The initial receipt and published evidence already establish ownership.
                pass


class ImportIdentity(NamedTuple):
    """Snapshot the current runtime and survey before reading history on a worker."""

    runtime: str
    key: str
    world_id: str
    version: str
    seed: int
    displayed_world: str

    @classmethod
    def current(cls, simulator, lab):
        world = lab.world
        return cls(simulator.RUNTIME_SOURCE_SHA256, world.environment_key, world.id,
                   world.version, world.seed, lab._displayed_world_sha256)

    def matches(self, record: dict) -> bool:
        try:
            mission = record["mission"]
            fingerprint = mission["environment_identity"]
            return (record["runtime_source_sha256"] == self.runtime
                    and mission["environment_key"] == self.key
                    and mission["environment"] == self.world_id
                    and mission["environment_version"] == self.version
                    and fingerprint["seed"] == self.seed
                    and fingerprint["displayed_world_sha256"] == self.displayed_world)
        except (KeyError, TypeError):
            return False


def previous_saved(session: Path, records: list[dict], destination: ImportIdentity | None = None) -> list[dict]:
    rows = []
    ended = {
        row["run_id"] for row in records
        if os.path.lexists(session.parent / row["source"] / "evidence/flights" / row["run_id"] / "summary.json")
    }
    for record in records:
        run_id = record["run_id"]
        if run_id in ended:
            continue
        source = session.parent / record["source"]
        directory = saved_directory(source)
        if directory is None or not closed_session(source):
            continue
        checkpoint = child(directory, run_id + ".json")
        if checkpoint is None or not checkpoint.is_file():
            continue
        flights = flight_directory(source)
        run = child(flights, run_id) if flights is not None else None
        if run is None or os.path.lexists(run / "summary.json"):
            continue
        metadata = load_record(run, "metadata.json")
        request = metadata.get("request")
        mission = metadata.get("mission")
        try:
            owner = claim_owner(session, run_id, read_claim(session, run_id))
            if owner not in (None, source.name):
                continue
            with checkpoint.open("rb") as stream:
                state = json.load(stream)
            if state["run_id"] != run_id or state["schema"] not in (2, "phantom-2"):
                raise ValueError("Mismatched checkpoint identity.")
            physics = state["plant"] if state["schema"] == "phantom-2" else state["physics"]
            time_s = physics["time"]
            valid = isinstance(request, dict) and isinstance(mission, dict)
            if destination is not None:
                valid = valid and destination.matches(state) and destination.matches(metadata)
        except (OSError, ValueError, TypeError, KeyError):
            time_s, valid = None, False
        rows.append({
            "run_id": run_id, "source": source.name, "source_label": "Previous native checkpoint",
            "variant": request.get("airframe_variant") if isinstance(request, dict) else None,
            "environment": mission.get("environment_key") if isinstance(mission, dict) else None,
            "t_s": time_s, "available": valid and not os.path.lexists(session / "evidence/flights" / run_id),
        })
    return rows


def import_source(session: Path, source: str, run_id: str) -> tuple[Path, Path]:
    archive = child(session.parent, source) if SESSION_ID.fullmatch(source) else None
    if archive is None or archive == session or not closed_session(archive):
        raise HTTPException(409, "Select a checkpoint from a closed native session.")
    flights = flight_directory(archive)
    saved = saved_directory(archive)
    run = child(flights, run_id) if flights is not None else None
    checkpoint = child(saved, run_id + ".json") if saved is not None else None
    if run is None or not run.is_dir() or checkpoint is None or not checkpoint.is_file():
        raise HTTPException(404, "The selected parked flight is unavailable.")
    if os.path.lexists(run / "summary.json"):
        raise HTTPException(409, "The selected flight has already ended.")
    if any(os.path.lexists(sibling / "evidence/flights" / run_id / "summary.json")
           for sibling in session.parent.iterdir() if SESSION_ID.fullmatch(sibling.name)):
        raise HTTPException(409, "A retained session records that this flight has already ended.")
    return run, checkpoint


def copy_evidence(source: str, destination: str) -> str:
    # An evidence directory may also contain nested pilot-exchanges. Never
    # dereference a link or copy a session's readiness file or credentials.
    path = Path(source)
    if path.resolve(strict=True) != path or not path.is_file():
        raise ValueError("Flight evidence contains an external or irregular file.")
    with path.open("rb") as original, open(destination, "xb") as copied:
        shutil.copyfileobj(original, copied)
    return destination


def copy_retained_run(run: Path, destination: Path) -> None:
    """Verify each closed source entry is still the one copied into staging."""
    stamps = {}

    def inspect_directory(directory, names):
        for name in names:
            path = child(Path(directory), name)
            if path is None:
                raise ValueError("Flight evidence contains a link.")
            stat = path.stat()
            stamps[path] = (stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns)
        return []

    shutil.copytree(run, destination, copy_function=copy_evidence, ignore=inspect_directory)
    if set(run.rglob("*")) != set(stamps):
        raise ValueError("The retained evidence changed during validation.")
    for path, recorded in stamps.items():
        stat = path.stat()
        if recorded != (stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns):
            raise ValueError("The retained evidence changed during validation.")


def check_import_destination(simulator, lab, session: Path, run_id: str, state: dict, metadata: dict,
                             *, recovery: bool = False) -> None:
    if lab.active or (lab.recovery_blocked and not recovery) or os.path.lexists(lab.checkpoint_path):
        raise HTTPException(409, "End or park the active flight and resolve any current checkpoint first.")
    if os.path.lexists(session / "evidence/flights" / run_id) or os.path.lexists(lab.saved_flights_path / (run_id + ".json")):
        raise HTTPException(409, "This session already has evidence or a checkpoint for that run.")
    destination = ImportIdentity.current(simulator, lab)
    if (not destination.matches(state) or not destination.matches(metadata)
            or (not recovery and metadata["airframe"]["airframe_variant"] != lab.aircraft.provenance.get("airframe_variant"))):
        raise HTTPException(409, "Select the matching aircraft, terrain and runtime before restoring this flight.")


def stage_portable_flight(simulator, stage: Path, run: Path, checkpoint: Path) -> tuple[dict, dict]:
    exact = stage / "exact" / run.name
    copy_retained_run(run, exact)
    payload = checkpoint.read_bytes()
    state = json.loads(payload)
    metadata = load_record(exact, "metadata.json")
    schema = state["schema"]
    mission = metadata["mission"]
    if (state["run_id"] != run.name or schema not in (2, "phantom-2")
            or state["runtime_source_sha256"] != simulator.RUNTIME_SOURCE_SHA256
            or metadata["runtime_source_sha256"] != state["runtime_source_sha256"]
            or any(mission.get(key) != state["mission"].get(key) for key in
                   ("environment", "environment_key", "environment_version", "environment_identity"))
            or os.path.lexists(exact / "summary.json")):
        raise ValueError("Parked checkpoint and flight evidence have different identities.")
    from vtx.player_storage import read_model
    if hashlib.sha256(read_model(exact)).hexdigest() != state["model_xml_sha256"]:
        raise ValueError("The retained model differs from the checkpoint.")
    visual = simulator.recorded_replay_context(exact).get("visual") or {}
    if (visual.get("status") != "server-asset-matches-record"
            or visual["model_xml_sha256"] != state["model_xml_sha256"]
            or visual.get("config_sha256") != state.get("config_sha256")
            or visual["variant"] != metadata["airframe"]["airframe_variant"]
            or {"uri": visual["render_asset"], "sha256": visual["render_asset_sha256"]} != state["visual_identity"]):
        raise ValueError("The retained aircraft visual or configuration differs from the checkpoint.")
    # Road's own restorer checks the solver, terrain, frontend and retained
    # event tail and opens its logs for append. Validate on disposable copies.
    validation = stage / "validation"
    flight = validation / "evidence/flights" / run.name
    flight.mkdir(parents=True)
    player = "recording" in state
    model_file = "model.xml.gz" if (exact / "model.xml.gz").is_file() else "model.xml"
    required = ["metadata.json", "player.vtx" if player else "events.jsonl", model_file]
    if schema == "phantom-2":
        required += ["aircraft_identity.json", "phantom_parameters.json", "phantom_ledger.json"]
        if not player:
            required.append("phantom_steps.csv.gz")
    for name in required:
        shutil.copyfile(exact / name, flight / name)
    (validation / "pilot").mkdir()
    (validation / "pilot/live-flight-checkpoint.json").write_bytes(payload)
    candidate = simulator.Laboratory(data_root=validation)
    try:
        if not candidate.active or not candidate.paused or candidate.run_id != run.name:
            raise ValueError("The Road runtime could not verify this paused checkpoint.")
    finally:
        if getattr(candidate.aircraft, "step_log", None):
            candidate.aircraft.step_log.close()
        if candidate.audit_file:
            candidate.audit_file.close()
        for harbour in candidate._harbours.values():
            harbour.close()
    if not closed_session(run.parents[2]) or os.path.lexists(run / "summary.json") or checkpoint.read_bytes() != payload:
        raise ValueError("The source session or parked checkpoint changed during validation.")
    (stage / "checkpoint.json").write_bytes(payload)
    return state, metadata


def attach_portable_flight(lab, session: Path, stage: Path, run_id: str) -> dict:
    target = session / "evidence/flights" / run_id
    saved = lab.saved_flights_path / (run_id + ".json")
    target.parent.mkdir(parents=True, exist_ok=True)
    saved.parent.mkdir(parents=True, exist_ok=True)
    if target.parent.resolve(strict=True) != target.parent or saved.parent.resolve(strict=True) != saved.parent:
        raise ValueError("The native session contains a redirected storage directory.")
    # No await between publication and Road's restore. Never replace an
    # existing record; only roll back objects created by this request.
    made_saved = False
    published = False
    try:
        with (stage / "checkpoint.json").open("rb") as source, saved.open("xb") as destination:
            made_saved = True
            shutil.copyfileobj(source, destination)
            destination.flush()
            os.fsync(destination.fileno())
        if os.path.lexists(target):
            raise FileExistsError("The target evidence already exists.")
        (stage / "exact" / run_id).rename(target)
        published = True
        return lab.restore_saved_flight(run_id)
    except Exception:
        if not (lab.active and lab.run_id == run_id):
            if published:
                target.rename(stage / "exact" / run_id)
            if made_saved:
                saved.unlink(missing_ok=True)
        raise


def child(parent: Path, name: str) -> Path | None:
    """A native history entry must remain directly inside the chosen directory."""
    path = parent / name
    try:
        return path if path.resolve(strict=True) == path else None
    except (OSError, RuntimeError):
        return None


def flight_directory(session: Path) -> Path | None:
    evidence = child(session, "evidence")
    return child(evidence, "flights") if evidence is not None else None


def load_record(run: Path, name: str) -> dict:
    path = child(run, name)
    try:
        if path is not None and path.is_file():
            with path.open("rb") as stream:
                raw = stream.read(MAX_INDEX_DOCUMENT + 1)
            if len(raw) <= MAX_INDEX_DOCUMENT:
                value = json.loads(raw)
                if isinstance(value, dict) and value.get("run_id") == run.name:
                    return value
    except (OSError, UnicodeError, ValueError):
        pass
    return {}


def replay_path(flight: Path) -> Path | None:
    for name in CONTEXT_FILES:
        if (flight / name).exists() and child(flight, name) is None:
            return None
    for name in ("events.jsonl", "events.jsonl.gz", "player.vtx"):
        path = child(flight, name)
        if path is not None and path.is_file():
            return path
    return None


def previous_native_records(session: Path) -> list[dict]:
    result = []
    for entry in session.parent.iterdir():
        if entry == session or not SESSION_ID.fullmatch(entry.name):
            continue
        previous = child(session.parent, entry.name)
        flights = flight_directory(previous) if previous is not None else None
        if flights is None or not flights.is_dir():
            continue
        closed = closed_session(previous)
        for entry in flights.iterdir():
            if not RUN_ID.fullmatch(entry.name):
                continue
            run = child(flights, entry.name)
            if run is None or not run.is_dir():
                continue
            metadata = load_record(run, "metadata.json")
            summary = load_record(run, "summary.json")
            if not metadata and not summary:
                continue
            mission = summary.get("mission") or metadata.get("mission") or {}
            if not isinstance(mission, dict):
                mission = {}
            result.append({
                "run_id": run.name,
                "source": previous.name,
                "source_label": "Previous native session",
                "outcome": summary.get("outcome", "unfinished; evidence retained"),
                "simulated_seconds": summary.get("simulated_seconds"),
                "environment": mission.get("environment_label") or mission.get("environment"),
                "continuation": summary.get("continuation") or metadata.get("continuation"),
                "replay_available": (closed or bool(summary)) and replay_path(run) is not None,
            })
    return result


_ADAPTERS = {"nevaldi-nv001": "Nevaldi NV-001", "habilis": "Habilis",
             "harpie": "Harpie", "ricochet": "Ricochet"}


def _adapter_logs(root):
    """Only named directories and direct regular files. No restored solver or surrogate aircraft."""
    for relative, family in (("evidence/meridian-flights", None), ("evidence/harpie-flights", "harpie"),
                             ("worlds/vaderland-33-meridian/pilot/harbour-journal", "ricochet")):
        folder = child(root, relative)
        if not folder or not folder.is_dir():
            continue
        for item in folder.iterdir():
            if family == "ricochet":
                if item.suffix != ".jsonl" or not SESSION_ID.fullmatch(item.stem):
                    continue
                uid, kind, log = "ricochet-" + item.stem, family, child(folder, item.name)
            else:
                uid = item.name
                if not RUN_ID.fullmatch(uid) or not item.is_dir() or not child(folder, uid):
                    continue
                if family == "harpie":
                    if not uid.startswith("harpie-"):
                        continue
                    kind, log = family, child(item, "events.jsonl")
                else:
                    kind, log = load_record(item, "metadata.json").get("family"), child(item, "frames.jsonl")
                    if kind not in ("nevaldi-nv001", "habilis"):
                        continue
            if log and log.is_file() and log.stat().st_nlink == 1 and log.stat().st_size:
                yield uid, kind, log


def adapter_records(session):
    result = []
    for folder in [session, *(entry for entry in session.parent.iterdir()
                               if entry != session and SESSION_ID.fullmatch(entry.name))]:
        try:
            if folder != session and (not child(session.parent, folder.name) or not closed_session(folder)):
                continue
            for uid, kind, _ in _adapter_logs(folder):
                result.append(dict(run_id=uid, source="current" if folder == session else folder.name,
                                   source_label="Recorded telemetry", environment=_ADAPTERS[kind],
                                   outcome="Read-only instrument timeline", replay_available=True))
        except OSError:
            continue
    return result


def _channels(values):
    # Never return the entire physics record, paths, metadata or embedded text.
    return {key: value for key, value in values.items()
            if len(key) < 52 and type(value) in (float, int, bool) and math.isfinite(value)}


def adapter_timeline(source, run_id, family, path):
    samples, total, stride, last = [], 0, 1, None
    expected = run_id.removeprefix("ricochet-")
    with path.open("rb") as stream:
        while raw := stream.readline(MAX_INDEX_DOCUMENT + 1):
            if len(raw) > MAX_INDEX_DOCUMENT:
                raise ValueError("Oversize sample")
            row = json.loads(raw)
            if row["run_id"] != expected:
                raise ValueError("Mismatched recording")
            if family == "ricochet":
                if row["kind"] != "sample":
                    continue
                vessel = next((b for b in row["boats"] if b["id"] == row["selected_id"]), None)
                if not vessel:
                    continue
                metrics = {k: vessel.get(k) for k in ("speed_mps", "fuel_kg", "heading_rad", "capsized", "crashed")}
                metrics.update(vessel.get("actuator_feedback_deg", {}))
                controls = vessel.get("command", {})
            else:
                if family == "harpie" and row.get("event") not in ("manual_frame", "colin_frame", "launch_frame"):
                    continue
                obs = row.get("observation", {})
                metrics = _channels(row["telemetry"])
                metrics.update(_channels(obs))
                xyz = obs.get("gnss_xy_m")
                if xyz:
                    metrics.update(east_m=xyz[0], north_m=xyz[1])
                velocity = obs.get("velocity_world_m_s", obs.get("gnss_velocity_mps"))
                if velocity:
                    metrics["speed_mps"] = math.hypot(*velocity)
                if obs.get("roll_pitch_heading_deg"):
                    metrics["heading_deg"] = obs["roll_pitch_heading_deg"][2]
                controls = row.get("controls", row.get("command", {}))
            t = row["t_s"]
            if type(t) not in (int, float) or not math.isfinite(t) or (last and t < last["t_s"]):
                raise ValueError("Invalid telemetry clock")
            last = dict(t_s=t, instruments=_channels(metrics), controls=_channels(controls))
            if total % stride == 0:
                samples.append(last)
                if len(samples) == 1200:
                    samples = samples[::2]
                    stride *= 2
            total += 1
    if not samples:
        raise ValueError("No measured samples")
    if samples[-1] is not last:
        samples.append(last)
    return dict(run_id=run_id, source=source, frames=samples, total_frames=total,
                downsampled=total > len(samples), mode="POST_FLIGHT_AUDIT_ONLY",
                recorded_context=dict(telemetry_only=True, family=_ADAPTERS[family]))


def _adapter_live(simulator):
    return bool(getattr(getattr(simulator, "harpie_session", None), "active", False)
                or getattr(getattr(simulator, "meridian_session", None), "active", False)
                or getattr(getattr(simulator, "native_helm", None), "run", None))


def review_marker(session: Path, run_id: str) -> Path:
    # Single direct child of the trusted session. Never interpolate a supplied path.
    return session / ("engineering-" + hashlib.sha256(run_id.encode()).hexdigest() + ".flag")


def mark_reviewed(session: Path, run_id: str, recording: bool) -> None:
    if not recording:
        return
    marker = review_marker(session, run_id)
    try:
        marker.touch(exist_ok=False)
    except FileExistsError:
        # Python 3.11 lacks Path.is_junction. Reject all Windows reparse points.
        info = marker.lstat()
        if (not stat.S_ISREG(info.st_mode) or
                getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT):
            raise OSError("Invalid engineering marker")


def reviewed(session: Path, run_id: str) -> bool:
    try:
        review_marker(session, run_id).lstat()
    except FileNotFoundError:
        return False
    except OSError:
        return True
    return True


def classify_records(session, rows):
    for row in rows:
        source, uid = row.get("source"), row.get("run_id")
        folder = session if source == "current" else (
            child(session.parent, source) if isinstance(source, str) and SESSION_ID.fullmatch(source) else None)
        if folder and isinstance(uid, str) and reviewed(folder, uid):
            row["engineering_only"] = True


def install_flight_archive(simulator, session: Path) -> None:
    from checkpoint_recovery import install_recovery
    simulator.reviewed_runs = set()
    router = APIRouter(prefix="/api/native")
    install_recovery(router, simulator, session)

    @router.get("/flight-records")
    async def flight_records():
        current, saved, historical, previous = await asyncio.gather(
            simulator.runs(), simulator.saved_flights(), simulator.archive_runs(),
            asyncio.to_thread(previous_native_records, session),
        )
        flights = flight_directory(session)
        saved = [dict(row, source="current") for row in saved]
        destination = ImportIdentity.current(simulator, simulator.get_lab())
        saved.extend(await asyncio.to_thread(previous_saved, session, previous, destination))
        records = previous
        if not _adapter_live(simulator):
            records.extend(await asyncio.to_thread(adapter_records, session))
        for row in current:
            run_id = row.get("run_id")
            if not isinstance(run_id, str) or not RUN_ID.fullmatch(run_id):
                continue
            run = child(flights, run_id) if flights is not None else None
            records.append({
                "run_id": run_id,
                "source": "current",
                "source_label": "Current native session",
                "outcome": row.get("outcome"),
                "simulated_seconds": row.get("simulated_seconds"),
                "environment": row.get("environment_label") or row.get("environment"),
                "continuation": row.get("continuation"),
                "active": row.get("active", False),
                "replay_available": not row.get("active") and run is not None and replay_path(run) is not None,
            })
        await asyncio.to_thread(classify_records, session, records + saved)
        records.sort(key=lambda row: (row.get("active", False), row["run_id"]), reverse=True)
        return {"records": records, "saved": saved, "historical_summaries": historical.get("records", [])}

    @router.post("/flight-records/{source}/{run_id}/restore")
    async def restore_previous(source: str, run_id: str):
        if not RUN_ID.fullmatch(run_id):
            raise HTTPException(422, "Invalid saved flight ID.")
        lab = simulator.get_lab()
        run, checkpoint = import_source(session, source, run_id)
        try:
            if lab.active or lab.recovery_blocked or os.path.lexists(lab.checkpoint_path):
                raise HTTPException(409, "End or park the active flight and resolve any current checkpoint first.")
            if (claim_owner(session, run_id, read_claim(session, run_id)) not in (None, source)
                    or os.path.lexists(session / "evidence/flights" / run_id)):
                raise HTTPException(409, "This parked flight already has a continuation.")
            with TemporaryDirectory(prefix="flight-import-", dir=session) as temporary:
                stage = Path(temporary)
                staging = asyncio.create_task(asyncio.to_thread(stage_portable_flight, simulator, stage, run, checkpoint))
                try:
                    state, metadata = await asyncio.shield(staging)
                except asyncio.CancelledError:
                    await staging
                    raise
                check_import_destination(simulator, lab, session, run_id, state, metadata)
                with claim_restore(session, source, run_id):
                    if reviewed(session.parent / source, run_id):
                        mark_reviewed(session, run_id, True)
                        simulator.reviewed_runs.add(run_id)
                    return attach_portable_flight(lab, session, stage, run_id)
        except (OSError, ValueError, TypeError, KeyError, AttributeError, EOFError) as error:
            raise HTTPException(409, "The parked flight could not be verified or restored. Its original evidence was retained.") from error

    @router.get("/flight-records/{source}/{run_id}/replay")
    async def recorded_states(source: str, run_id: str):
        if simulator.get_lab().active or _adapter_live(simulator):
            raise HTTPException(409, "End the active flight before opening recorded states.")
        if not RUN_ID.fullmatch(run_id):
            raise HTTPException(422, "Invalid recorded flight ID.")
        if source == "current":
            archive = session
        elif SESSION_ID.fullmatch(source):
            archive = child(session.parent, source)
        else:
            raise HTTPException(404, "Native flight archive unavailable.")
        if archive is not None and (archive == session or closed_session(archive)):
            try:
                found = await asyncio.to_thread(lambda: next(((kind, log) for uid, kind, log in _adapter_logs(archive)
                                                             if uid == run_id), None))
                if found:
                    timeline = await asyncio.to_thread(adapter_timeline, source, run_id, *found)
                    return {**timeline, "engineering_only": reviewed(archive, run_id)}
            except (OSError, KeyError, IndexError, AttributeError, TypeError, ValueError, OverflowError, RecursionError) as exc:
                raise HTTPException(409, "The recorded telemetry is incomplete or invalid.") from exc
        flights = flight_directory(archive) if archive is not None else None
        run = child(flights, run_id) if flights is not None else None
        log = replay_path(run) if run is not None else None
        if log is None:
            raise HTTPException(404, "No recorded physical states are available.")
        if source != "current" and not closed_session(archive) and not load_record(run, "summary.json"):
            raise HTTPException(409, "This native session is still recording the selected flight.")
        try:
            result = await asyncio.to_thread(simulator.read_replay_frames, log)
        except (OSError, UnicodeError, ValueError, EOFError, TypeError, KeyError, AttributeError) as error:
            raise HTTPException(422, "The retained replay log cannot be read.") from error
        if simulator.get_lab().active:
            raise HTTPException(409, "A live flight has started. Recorded states were not opened.")
        return {**result, "run_id": run_id, "source": source, "engineering_only": reviewed(archive, run_id)}

    routes = simulator.app.router.routes
    offset = next((index for index, route in enumerate(routes)
                   if isinstance(route, Mount) and route.path == ""), len(routes))
    count = len(routes)
    simulator.app.include_router(router)
    routes[offset:] = routes[count:] + routes[offset:count]
