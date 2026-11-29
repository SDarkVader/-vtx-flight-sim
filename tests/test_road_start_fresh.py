"""Fresh starts preserve blocked flight and selection bytes before unlocking."""
import asyncio
import json

from fastapi import HTTPException
import pytest

from vtx import live_server as server


def offer():
    return asyncio.run(server.checkpoint_recovery())


def start_fresh(token):
    return asyncio.run(server.checkpoint_start_fresh({"recovery_token": token}))


def test_fresh_start_preserves_checkpoint_evidence_and_selected_aircraft(tmp_path, monkeypatch):
    initial = server.Laboratory(data_root=tmp_path)
    selection = server.Mission(airframe_variant="r6", environment="airport")
    initial.start(selection)
    run = initial.run_id
    initial.audit_file.close()
    evidence = initial.log_path
    with (evidence/"events.jsonl").open("a", encoding="utf-8") as events:
        events.write(json.dumps({"t_s": 1.0})+"\n")
    checkpoint = initial.checkpoint_path.read_bytes()
    inspection = initial.inspection_path.read_bytes()
    originals = {path.name: path.read_bytes() for path in evidence.iterdir() if path.is_file()}

    blocked = server.Laboratory(data_root=tmp_path)
    monkeypatch.setattr(server, "lab", blocked)
    current = offer()
    assert current["fork_available"] and current["fresh_start_available"]
    with pytest.raises(HTTPException, match="requires recovery"):
        blocked.start(selection)
    with pytest.raises(HTTPException, match="Saved records changed"):
        start_fresh("stale")
    assert blocked.checkpoint_path.read_bytes() == checkpoint
    token = current["recovery_token"]
    view = start_fresh(token)
    assert not view["active"] and not view["inspection_selection_known"]
    assert view["recovery_notice"] and blocked.view()["recovery_notice"] is None
    assert not blocked.recovery_blocked
    assert offer() == {"available": False}
    archived = tmp_path/"pilot/checkpoint-history"/("start-fresh-"+token)
    assert (archived/blocked.checkpoint_path.name).read_bytes() == checkpoint
    assert (archived/blocked.inspection_path.name).read_bytes() == inspection
    assert not blocked.checkpoint_path.exists()
    assert not blocked.inspection_path.exists()
    with pytest.raises(HTTPException, match="recovery state changed"):
        start_fresh(token)
    new_run = blocked.start(selection)["run_id"]
    assert new_run != run and blocked.active
    assert {path.name: path.read_bytes() for path in evidence.iterdir() if path.is_file()} == originals
    blocked.stop("End isolated recovery check")


def test_fresh_start_handles_an_incompatible_selection_without_checkpoint(tmp_path, monkeypatch):
    initial = server.Laboratory(data_root=tmp_path)
    original = b'{"runtime_source_sha256": "other-build"}'
    initial.inspection_path.write_bytes(original)
    blocked = server.Laboratory(data_root=tmp_path)
    monkeypatch.setattr(server, "lab", blocked)
    current = offer()
    assert current["available"] and current["fresh_start_available"] and not current["fork_available"]
    start_fresh(current["recovery_token"])
    archived = list((tmp_path/"pilot/checkpoint-history").glob("*/inspection-selection.json"))
    assert len(archived) == 1 and archived[0].read_bytes() == original
    assert not blocked.recovery_blocked


def test_consistent_child_does_not_offer_a_second_fork(tmp_path, monkeypatch):
    initial = server.Laboratory(data_root=tmp_path)
    initial.start(server.Mission(airframe_variant="r6", environment="airport"))
    initial.audit_file.close()
    initial.active = False
    initial.recovery_blocked = True
    initial.error = "Flight evidence extends beyond the checkpoint; a separate continuation segment is required"
    monkeypatch.setattr(server, "lab", initial)
    current = offer()
    assert current["fresh_start_available"] and not current["fork_available"]
