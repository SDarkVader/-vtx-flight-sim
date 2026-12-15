"""Compare the exact first six minutes of an existing Phantom flight, read-only.

Run with PYTHONPATH=src. This measures recording I/O and history, not a new
flight, a solver state, or the cost of creating checkpoints.
"""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import statistics
import time

from vtx import player_journal as pj


def hash_file(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def benchmark(source, output):
    if output.resolve().is_relative_to(source.resolve()):
        raise ValueError('Use isolated output outside the flight directory')
    output.mkdir(parents=True, exist_ok=False)
    files = [source / name for name in ('events.jsonl', 'phantom_steps.csv.gz', 'metadata.json')]
    before = [hash_file(f) for f in files]
    run = output / 'evidence/flights' / source.name
    run.mkdir(parents=True)
    player = pj.Journal(run)
    start = time.perf_counter()
    timing = []
    events = audits = n = 0
    check = hashlib.sha256()
    with files[0].open('rb') as original, gzip.open(files[1], 'rb') as telemetry, (
        output / 'events.jsonl').open('xb') as engineering, gzip.open(
            output / 'phantom_steps.csv.gz', 'xb') as csv:
        raw = original.readline()
        row = json.loads(raw)
        line = telemetry.readline()
        for i in range(1, 721):
            t = i / 2
            while row['t_s'] <= t:
                engineering.write(raw)
                player.record(row)
                check.update(pj.encode(row))
                events += 1
                audits += row['kind'] == 'physics_audit'
                raw = original.readline()
                row = json.loads(raw)
            if i == 1:
                player.steps.write(line.decode().replace('\r\n', '\n'))
                csv.write(line)
                line = telemetry.readline()
            while float(line.split(b',')[0]) <= t:
                csv.write(line)
                player.steps.write(line.decode().replace('\r\n', '\n'))
                n += 1
                line = telemetry.readline()
            # The benchmark document is deliberately not a solver state.
            receipt = dict(run_id=source.name, benchmark_only=True, plant=dict(time=t, step_count=n * 4))
            timer = time.perf_counter()
            receipt['recording'] = player.seal(pj.encode(receipt), t, run / 'summary.json')
            timing.append((time.perf_counter() - timer) * 1e3)
    player.close()
    elapsed = time.perf_counter() - start
    assert n == 36000
    pj.verify(run, receipt, True)
    actual = hashlib.sha256()
    with player.path.open('rb') as stream, gzip.open(output / 'phantom_steps.csv.gz', 'rb') as csv:
        for offset, block in pj._index(stream, receipt):
            rows, steps = pj._read(stream, offset, block)
            for raw in rows:
                actual.update(raw)
            for line in steps:
                assert csv.readline().rstrip() == line
        assert not csv.readline()
    assert actual.digest() == check.digest()
    query = {}
    for label, params in [('timeline', dict(limit=200, timeline=True)),
                          ('replay', dict(limit=1200)), ('window', dict(limit=1200, start=175, end=185))]:
        runs = []
        for _ in range(3):
            timer = time.perf_counter()
            values, count, stride = pj.history(player.path, **params)
            runs.append(1e3 * (time.perf_counter() - timer))
        query[label] = dict(median_ms=statistics.median(runs), values=len(values), stride=stride)
    assert before == [hash_file(f) for f in files]
    full = sum((output / f.name).stat().st_size for f in files[:2])
    lightweight = player.path.stat().st_size + len(pj.encode(receipt['recording']))
    return dict(source=source.name, source_sha256=before, nominal_s=360, engineering_bytes=full,
                player_bytes=lightweight, reduction=1-lightweight/full,
                ratio_to_unverified_1_4GB=lightweight/1_400_000_000, events=events, audits=audits,
                verified_equal_steps=n, verified_equal_events=check.hexdigest(), wall_seconds=elapsed,
                seal_p50_ms=statistics.median(timing), seal_p95_ms=sorted(timing)[683], query=query)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('flight', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    print(json.dumps(benchmark(args.flight, args.output), indent=2))
