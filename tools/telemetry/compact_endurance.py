"""Repeat an archived six-minute input twenty times as a recorder load test.

Only the journal is measured. The diagnostic summary is not a flight save.
"""
import json, hashlib, sys, time
from pathlib import Path
from vtx import player_journal as j
def main(source, folder):
    file = source / 'events.jsonl'
    def sha():
        with file.open('rb') as stream:
            return hashlib.file_digest(stream, 'sha256').hexdigest()
    original=sha()
    run=folder/'recorder-load-only'
    run.mkdir(parents=True)
    writer=j.Journal(run,compact=True)
    start=time.perf_counter()
    events=0
    for k in range(20):
        with file.open("rb") as stream:
            row=json.loads(stream.readline())
            for n in range(5,361,5):
                while row["t_s"]<=n:
                    events+=1
                    row['t_s']+=360*k
                    if row['kind']=='physics_audit':
                        row['payload']['t_s']=row['t_s']
                    writer.record(row)
                    row=json.loads(stream.readline())
                doc=dict(benchmark_only=True,run_id=run.name,plant=dict(time=n+360*k))
                doc['recording']=writer.seal(j.encode(doc),n+360*k,run/'summary.json')
        print(k+1,writer.path.stat().st_size,flush=True)
    writer.close()
    writes=time.perf_counter()-start
    tick=time.perf_counter()
    j.verify(run,doc,True)
    verify=time.perf_counter()-tick
    tick=time.perf_counter()
    frames,total,stride=j.history(writer.path,1200)
    lookup=time.perf_counter()-tick
    assert sha()==original and len(frames)<=1200 and frames[-1]['t_s']>=7199.0
    report=dict(archive_sha256=original,repeat=20,seconds=7200,events=events,poses=total,
                sampled=len(frames),stride=stride,journal_bytes=writer.path.stat().st_size,
                wall_s=writes,verify_s=verify,lookup_s=lookup)
    (folder/'load-report.json').write_text(json.dumps(report,indent=2))
    print(report)
if __name__=='__main__':main(Path(sys.argv[1]),Path(sys.argv[2]))
