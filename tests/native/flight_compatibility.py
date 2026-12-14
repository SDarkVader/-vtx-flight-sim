"""Check native checkpoint visibility across both worlds using synthetic evidence."""

import argparse
import asyncio
import json
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
from unittest.mock import AsyncMock

from fastapi import FastAPI, HTTPException


async def read_archive(app):
    """Exercise the registered HTTP route in process, without sockets or a server."""
    events = []

    async def receive():
        return {"type": "http.request", "body": b""}

    async def send(message):
        events.append(message)

    await app({"type": "http", "method": "GET", "path": "/api/native/flight-records",
               "headers": [], "query_string": b"", "scheme": "http", "http_version": "1.1"}, receive, send)
    assert events[0]["status"] == 200
    return json.loads(b"".join(message["body"] for message in events if message["type"] == "http.response.body"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", required=True, type=Path, help="Native runtime folder")
    parser.add_argument("--output", required=True, type=Path, help="Parent for a new isolated test profile")
    args = parser.parse_args()
    sys.path.insert(0, str(args.runtime.resolve(strict=True)))
    import flight_archive as archive

    registry = json.loads((args.runtime / "scenarios.json").read_text(encoding="utf-8"))
    args.output.mkdir(parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(dir=args.output.resolve(), prefix="archive-"))
    session = folder / ("f" * 32)
    session.mkdir()
    lab = SimpleNamespace(active=False, recovery_blocked=False, checkpoint_path=session / "checkpoint.json",
                          saved_flights_path=session / "saved", aircraft=SimpleNamespace(provenance={"airframe_variant": "phantom-a10d"}))
    simulator = SimpleNamespace(get_lab=lambda: lab, app=FastAPI(), RUNTIME_SOURCE_SHA256="1" * 64,
                                runs=AsyncMock(return_value=[]), saved_flights=AsyncMock(return_value=[]),
                                archive_runs=AsyncMock(return_value={"records": []}))
    fixtures = {}
    for index, name in enumerate(("playgrounds", "loop-approaches", "other-runtime", "other-hash",
                                  "other-seed", "bad-metadata", "bad-checkpoint")):
        key = name if index < 2 else "loop-approaches"
        spec = registry[key]
        mission = {"environment": spec["environment"], "environment_key": spec["environment"],
                   "environment_version": spec["version"],
                   "environment_identity": {"seed": 41031, "displayed_world_sha256": spec["world_hash"]}}
        shared = {"run_id": name, "runtime_source_sha256": simulator.RUNTIME_SOURCE_SHA256, "mission": mission}
        state = dict(shared, schema="phantom-2", plant={"time": 3.75})
        metadata = dict(shared, request={"airframe_variant": "phantom-a10d"}, airframe={"airframe_variant": "phantom-a10d"})
        if name == "other-runtime":
            state["runtime_source_sha256"] = metadata["runtime_source_sha256"] = "2" * 64
        elif name == "other-hash":
            mission["environment_identity"]["displayed_world_sha256"] = registry["playgrounds"]["world_hash"]
        elif name == "other-seed":
            mission["environment_identity"]["seed"] = 123
        elif name == "bad-metadata":
            metadata["mission"] = dict(mission, environment_version="different")
        elif name == "bad-checkpoint":
            state["mission"] = dict(mission, environment_identity=None)
        prior = folder / ("%032x" % index)
        run = prior / "evidence" / "flights" / name
        saved = prior / "pilot" / "saved-flights"
        run.mkdir(parents=True)
        saved.mkdir(parents=True)
        (run / "metadata.json").write_text(json.dumps(metadata), encoding="utf-8")
        (run / "events.jsonl").write_text("{}\n", encoding="utf-8")
        (saved / (name + ".json")).write_text(json.dumps(state), encoding="utf-8")
        fixtures[name] = (state, metadata)
        if index < 2:
            marker = dict(schema=1, scenario=key, environment=spec["environment"],
                          version=spec["version"], world_hash=spec["world_hash"])
            (prior / "native-scenario.json").write_text(json.dumps(marker), encoding="utf-8")
            (prior / "pilot" / "live-flight-checkpoint.json").write_text(json.dumps(state), encoding="utf-8")

    records = archive.previous_native_records(session)
    assert len(records) == len(fixtures) and all(row["replay_available"] for row in records)
    assert all(row["available"] for row in archive.previous_saved(session, records))
    archive.install_flight_archive(simulator, session)
    original = {f: f.read_bytes() for f in folder.rglob("*") if f.is_file()}
    for index, name in enumerate(("playgrounds", "loop-approaches")):
        spec = registry[name]
        lab.world = SimpleNamespace(id=spec["environment"], environment_key=spec["environment"],
                                    version=spec["version"], seed=41031)
        lab._displayed_world_sha256 = spec["world_hash"]
        result = asyncio.run(read_archive(simulator.app))
        assert len(result["records"]) == len(result["saved"]) == len(fixtures)
        assert all(row["replay_available"] for row in result["records"])
        assert [row["run_id"] for row in result["saved"] if row["available"]] == [name]
        prior = archive.check_prior_session(session, spec)
        assert prior == {"status": "recovery", "source": "%032x" % index}
        for run_id, (state, metadata) in fixtures.items():
            try:
                archive.check_import_destination(simulator, lab, session, run_id, state, metadata)
            except HTTPException as exc:
                assert exc.status_code == 409 and run_id != name
            else:
                assert run_id == name
    assert all(path.read_bytes() == contents for path, contents in original.items())
    print("PASS two native scenarios, seven retained records, matching restore and recovery only", folder)


if __name__ == "__main__":
    main()
