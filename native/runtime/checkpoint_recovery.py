"""Expose Road's checkpoint choices for an explicitly selected, closed native source."""

from __future__ import annotations

import asyncio
import hashlib
import json
import math
import os
from pathlib import Path
from tempfile import TemporaryDirectory

from fastapi import HTTPException

from flight_archive import (
    RUN_ID, SESSION_ID, attach_portable_flight, check_import_destination, child, claim_owner,
    claim_restore, closed_session, copy_retained_run, flight_directory, load_record, read_claim,
    stage_portable_flight, write_claim,
)


def prior_source(session: Path, lab):
    pointer = child(session, "native-prior-recovery.json")
    if pointer is None or lab.active or lab.checkpoint_path.exists() or lab.inspection_path.exists():
        return None
    source = json.loads(pointer.read_bytes())["source"]
    previous = child(session.parent, source) if SESSION_ID.fullmatch(source) else None
    if previous is None or previous == session or not closed_session(previous):
        raise HTTPException(409, "The original recovery session is unavailable.")
    return previous


async def current_offer(simulator, lab):
    info = {**await simulator.checkpoint_recovery(), "source": "current"}
    if not info.get("fork_available"):
        return info
    try:
        payload = lab.checkpoint_path.read_bytes()
        checkpoint = json.loads(payload)
        run_id = info["run_id"]
        flights = flight_directory(lab.data_root)
        run = child(flights, run_id) if flights is not None and RUN_ID.fullmatch(run_id) else None
        meta = load_record(run, "metadata.json") if run is not None else {}
        variant = meta["request"]["airframe_variant"]
        if (checkpoint["run_id"] != run_id or hashlib.sha256(payload).hexdigest() != info["checkpoint_sha256"]
                or variant not in ("r6", "phantom-a10d")
                or meta["airframe"]["airframe_variant"] != variant
                or meta["airframe"]["model_xml_sha256"] != checkpoint["model_xml_sha256"]
                or meta["airframe"].get("config_sha256") != checkpoint.get("config_sha256")
                or meta["mission"]["environment_identity"] != checkpoint["mission"]["environment_identity"]):
            raise ValueError("The local checkpoint and aircraft differ.")
        info["variant"] = variant
    except (OSError, ValueError, KeyError, TypeError):
        info["fork_available"] = False
    return info


def read_prior(simulator, session: Path, previous: Path, lab):
    pilot = child(previous, "pilot")
    if pilot is None:
        raise HTTPException(409, "The previous session's checkpoint directory is unavailable.")
    records = {}
    for name in ("live-flight-checkpoint.json", "inspection-selection.json"):
        path = pilot / name
        if os.path.lexists(path):
            if child(pilot, name) is None or not path.is_file():
                raise HTTPException(409, "A recovery record cannot be read safely.")
            records[path] = path.read_bytes()
    token = lab._recovery_token(records)
    info = {"available": bool(records), "source": previous.name, "recovery_token": token,
            "fresh_start_available": bool(records), "fork_available": False, "restore_available": False,
            "reason": "The previous native session retained checkpoint or aircraft selection records."}
    cp = pilot / "live-flight-checkpoint.json"
    run = None
    state = {}
    if cp in records:
        try:
            state = json.loads(records[cp])
            run_id = state["run_id"]
            if not RUN_ID.fullmatch(run_id):
                raise ValueError("Invalid run identity.")
            info["run_id"] = run_id
            info["checkpoint_sha256"] = hashlib.sha256(records[cp]).hexdigest()
            phantom = state["schema"] == "phantom-2"
            clock = float(state["plant" if phantom else "physics"]["time"])
            if not math.isfinite(clock):
                raise ValueError("Invalid checkpoint time.")
            info["checkpoint_time_s"] = clock
            flights = flight_directory(previous)
            run = child(flights, run_id) if flights is not None else None
            meta = load_record(run, "metadata.json") if run is not None else {}
            info["variant"] = meta["request"]["airframe_variant"]
            if (run is None or info["variant"] not in ("r6", "phantom-a10d")
                    or state["schema"] not in (2, "phantom-2")
                    or os.path.lexists(pilot / "fork-transactions" / (info["checkpoint_sha256"] + ".json"))
                    or os.path.lexists(run / "summary.json")):
                raise ValueError("This checkpoint cannot continue.")
            check_import_destination(simulator, lab, session, run_id, state, meta, recovery=True)
            lab._verify_server_frontend(state)
            # Do not follow external event/telemetry files while deciding whether
            # to offer a verified same-run resume or Road's explicit child fork.
            required = (["player.vtx"] if "recording" in state else
                        ["events.jsonl"] + (["phantom_steps.csv.gz"] if phantom else []))
            if any(child(run, name) is None for name in required):
                raise ValueError("Missing or redirected flight evidence.")
            try:
                lab.verify_recording(run, state, meta)
            except (ValueError, EOFError) as exc:
                if "recording" in state:
                    info["reason"] = "The player journal could not be verified. Original records retained."
                else:
                    info["fork_available"] = isinstance(exc, json.JSONDecodeError) or any(
                        term in str(exc) for term in ("extends beyond the checkpoint", "incomplete or unreadable"))
                    info["reason"] = "The recorded evidence and checkpoint require a separate continuation."
            else:
                info["restore_available"] = True
                info["reason"] = "A closed flight can be restored at its saved time, paused."
        except (HTTPException, ValueError, TypeError, KeyError, IndexError, OSError):
            pass
    claim = info.get("run_id", "recovery-" + token)
    if claim_owner(session, claim, read_claim(session, claim)) not in (None, previous.name):
        info.update(available=False, fresh_start_available=False, fork_available=False, restore_available=False,
                    reason="Another native session has handled these records.")
    if run is not None and any(os.path.lexists(root / "evidence/flights" / run.name / "summary.json")
                               for root in session.parent.iterdir() if SESSION_ID.fullmatch(root.name)):
        info.update(fork_available=False, restore_available=False, reason="This flight already ended.")
    return info, records, run


def established_result(session: Path, result: dict) -> dict:
    try:
        marker = child(session, "native-scenario.json")
        if marker is not None:
            manifest = json.loads(marker.read_bytes())
            write_claim(marker, {**manifest, "established": True})
        (session / "native-prior-recovery.json").unlink(missing_ok=True)
    except (OSError, ValueError, TypeError):
        # The underlying mutation already succeeded. Keep its definitive
        # receipt if recording this session's startup authority fails.
        return {**result, "warning": "Recovery succeeded. The next-launch marker could not be updated."}
    return result


def publish_records(lab, records, created):
    lab.checkpoint_path.parent.mkdir(parents=True, exist_ok=True)
    for original, payload in records.items():
        target = lab.checkpoint_path.parent / original.name
        with target.open("xb") as stream:
            created.append(target)
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())


def resolve_prior(simulator, session, lab, previous, action, info, records, run):
    claim = info.get("run_id", "recovery-" + info["recovery_token"])
    checkpoint = previous / "pilot/live-flight-checkpoint.json"
    created = []
    owned_evidence = None
    originally_blocked = lab.recovery_blocked
    with claim_restore(session, previous.name, claim):
        if lab.active or lab.checkpoint_path.exists() or lab.inspection_path.exists():
            raise HTTPException(409, "The current checkpoint changed. Refresh the recovery choices.")
        with TemporaryDirectory(prefix="recovery-", dir=session) as temporary:
            stage = Path(temporary)
            try:
                if action == "resume":
                    state, metadata = stage_portable_flight(simulator, stage, run, checkpoint)
                    check_import_destination(simulator, lab, session, run.name, state, metadata, recovery=True)
                elif action == "fork":
                    # Keep original event and telemetry bytes for Road's lineage
                    # calculation. A staged copy is the only parent it can open.
                    copy_retained_run(run, stage / run.name)
                if not closed_session(previous) or any(path.read_bytes() != data for path, data in records.items()):
                    raise HTTPException(409, "Saved records changed. Refresh the recovery choices.")
                if action == "resume":
                    lab.recovery_blocked = False
                    result = attach_portable_flight(lab, session, stage, run.name)
                else:
                    publish_records(lab, records, created)
                    lab.recovery_blocked = True
                    if action == "fresh":
                        result = lab.start_fresh_after_recovery(info["recovery_token"])
                    else:
                        target = session / "evidence/flights" / run.name
                        target.parent.mkdir(parents=True, exist_ok=True)
                        if os.path.lexists(target) or target.parent.resolve(strict=True) != target.parent:
                            raise ValueError("The destination already contains this run or redirects its evidence.")
                        (stage / run.name).rename(target)
                        owned_evidence = target
                        result = lab.fork_checkpoint_continuation(run.name, info["checkpoint_sha256"])
            except BaseException:
                # Road deliberately retains any prepared/committed transaction
                # and its inputs after a partial publication. Hand it to the
                # canonical local recovery UI instead of retrying the old bytes.
                txn = lab.data_root / "pilot/fork-transactions" / (info.get("checkpoint_sha256", "") + ".json")
                if not lab.active and not txn.exists():
                    for path in created:
                        path.unlink(missing_ok=True)
                    if owned_evidence is not None:
                        owned_evidence.rename(stage / run.name)
                    lab.recovery_blocked = originally_blocked
                raise
        return established_result(session, result)


def install_recovery(router, simulator, session: Path) -> None:
    @router.get("/checkpoint-recovery")
    async def recovery():
        lab = simulator.get_lab()
        previous = prior_source(session, lab)
        if previous is None:
            return await current_offer(simulator, lab)
        info, _, _ = await asyncio.to_thread(read_prior, simulator, session, previous, lab)
        return info

    async def resolve(body: dict, action: str):
        lab = simulator.get_lab()
        previous = prior_source(session, lab)
        if previous is None:
            info = await current_offer(simulator, lab)
        else:
            info, records, run = read_prior(simulator, session, previous, lab)
        offered = {"fresh": "fresh_start_available", "fork": "fork_available", "resume": "restore_available"}
        fields = ["source", "recovery_token"] + ([] if action == "fresh" else ["run_id", "checkpoint_sha256"])
        if not info.get("available") or not info.get(offered[action]) or any(body.get(k) != info.get(k) for k in fields):
            raise HTTPException(409, "The recovery state changed. Refresh the available choices.")
        try:
            if previous is not None:
                return resolve_prior(simulator, session, lab, previous, action, info, records, run)
            result = (await simulator.checkpoint_start_fresh(body) if action == "fresh"
                      else await simulator.fork_checkpoint(body))
            return established_result(session, result)
        except (OSError, KeyError, TypeError, ValueError, EOFError) as exc:
            raise HTTPException(409, "Recovery could not be verified. The original records were retained.") from exc

    @router.post("/resume-checkpoint")
    async def resume(body: dict):
        return await resolve(body, "resume")

    @router.post("/fork-checkpoint")
    async def fork(body: dict):
        return await resolve(body, "fork")

    @router.post("/checkpoint-start-fresh")
    async def fresh(body: dict):
        return await resolve(body, "fresh")
