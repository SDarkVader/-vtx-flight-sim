"""Windows native storage and solver comparison, never connects to an interactive session."""
import ctypes, os, time, sys, json, hashlib, multiprocessing as mp
from pathlib import Path

def counters():
    v = (ctypes.c_uint64 * 6)()
    if not ctypes.windll.kernel32.GetProcessIoCounters(ctypes.c_void_p(-1), ctypes.byref(v)):
        raise ctypes.WinError()
    return int(v[1]),int(v[4])

def working_set():
    # Windows PROCESS_MEMORY_COUNTERS on the packaged x64 target.
    class Memory(ctypes.Structure):
        _fields_ = [("cb", ctypes.c_uint32), ("faults", ctypes.c_uint32),
                    ("peak", ctypes.c_size_t), ("rss", ctypes.c_size_t),
                    ("quota_and_pages", ctypes.c_size_t * 6)]
    info = Memory()
    info.cb = ctypes.sizeof(info)
    if not ctypes.windll.psapi.GetProcessMemoryInfo(ctypes.c_void_p(-1),ctypes.byref(info),info.cb):
        raise ctypes.WinError()
    return info.rss

def bench(job):
    out,engineering = job
    mode = "engineering" if engineering else "compact"
    path=Path(out)/mode
    os.environ.update(VTX_DATA_ROOT=str(path),VTX_DEFAULT_ENVIRONMENT="vaderland-33-meridian",VTX_UNIFIED_VADERLAND="1",VTX_RECORDING_PROFILE="compact")
    import proving_access
    proving_access.register()
    from vtx import live_server as s,player_storage
    import meridian_grade
    meridian_grade.register_pin()
    s._UNIFIED_WORLD=meridian_grade.ENVIRONMENT
    from vtx.phantom.controls import PhantomAction
    lab=s.Laboratory(data_root=path)
    mission=s.Mission(airframe_variant="phantom-a10d",departure=[-3885.,0.],destination=[300.,0.],environment=meridian_grade.ENVIRONMENT,departure_heading_deg=90.,phantom={"start_configuration":"road"},engineering_recording=engineering)
    start=time.perf_counter()
    a0,b0=counters()
    lab.start(mission)
    init=time.perf_counter()-start
    h=hashlib.sha256()
    print(mode,"start",init,lab.run_id,lab.view()["recording_mode"],flush=True)
    memory = [working_set()]
    for i in range(144000):
        if not i%800:
            lab.accept_action(PhantomAction.model_validate(dict(schema="phantom-fbw-1", authority="manual",reason="Matched ground fixture",wing="deploy" if i%1600 else "stow")))
        lab.integrate()
        if (i+1)%24000 == 0:
            memory.append(working_set())
        h.update(lab.aircraft.data.qpos.tobytes())
        h.update(lab.aircraft.data.qvel.tobytes())
        if not i%24000:print(mode,i,round(time.perf_counter()-start,2),flush=True)
        assert lab.active
    lab.checkpoint(force=True)
    cp=lab.checkpoint_path.stat().st_size
    lab.stop("End matched replay test")
    elapsed=time.perf_counter()-start
    a,b=counters()
    size=player_storage._bytes(path)
    rec=lab.log_path
    replay=time.perf_counter()
    frames=s.read_replay_frames(rec/("events.jsonl" if engineering else "player.vtx"))
    query=time.perf_counter()-replay
    assert frames["recorded_context"].get('visual',{}).get("status")=="server-asset-matches-record"
    retry_start=time.perf_counter()
    lab.retry(dict(expected_previous_run_id=rec.name,engineering_recording=engineering))
    assert lab.view()["recording_mode"] == mode
    retry=time.perf_counter()-retry_start
    for i in range(40): lab.integrate()
    lab.stop("Short retry")
    result=dict(mode=mode,working_set_bytes_per_minute=memory,runtime=s.RUNTIME_SOURCE_SHA256,first_s=init,elapsed_s=elapsed,sim_s=360,physics=h.hexdigest(),run_id=rec.name,write_ops=a-a0,write_bytes=b-b0,checkpoint_bytes=cp,session_bytes=size,files={f.name:f.stat().st_size for f in rec.iterdir() if f.is_file()},replay_s=query,frames=len(frames['frames']),retry_s=retry,retry_growth_bytes=player_storage._bytes(path)-size)
    print(json.dumps(result),flush=True)
    return result
if __name__=='__main__':
    with mp.get_context('spawn').Pool(2) as pool:
        results=pool.map(bench,[(sys.argv[1],False),(sys.argv[1],True)])
    assert results[0]['physics']==results[1]['physics']
    Path(sys.argv[1],"comparison.json").write_text(json.dumps(results,indent=2))
