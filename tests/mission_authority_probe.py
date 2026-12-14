"""In-process Missions protocol check. No sockets, active cockpit or user data."""
from pathlib import Path
from contextlib import nullcontext
import os,sys,tempfile,secrets
from fastapi.testclient import TestClient
rt=Path(__file__).resolve().parents[1]/'native'/'runtime'
root=Path(sys.argv[1]).resolve()
sys.path[:0]=[str(rt),str(root),str(root/'src'),str(Path(__file__).resolve().parents[1]/'tools')]
import proving_access,meridian_grade,boat_mission,harpie_visual
proving_access.register()
meridian_grade.register_pin()
boat_mission.install_worker()
harpie_visual.install()

def run():
    from vtx import live_server as s
    import harpie_mission,mission_authority,r6_placement,mission_tours
    import vtx_pilot_mcp as mcp
    s._UNIFIED_WORLD=meridian_grade.ENVIRONMENT
    r6_placement.install(s)
    harpie_mission.install(s)
    boat_mission.install(s)
    mission_authority.install(s,out)
    lab=s.get_lab()
    assert lab.data_root==out and not lab.active and s.world_fingerprint(lab.world)==meridian_grade.PIN
    client=TestClient(s.app)
    assert client.get('/api/pilot/status').status_code==401
    client.headers["Authorization"]="Bearer "+os.environ['VTX_CLOUD_ACCESS_TOKEN']
    def call(path,body=None,expect=200):
        response=client.get(path) if body is None else client.post(path,json=body)
        assert response.status_code==expect,(path,response.status_code,response.text[:300])
        return response.json()
    mcp.call=call
    def stock_transfer(family, uid, controls, previous, issued):
        epoch=mcp.seat['epoch']
        expected=previous['sequence']
        sample=mcp.observe({})
        assert sample['control_sequence']==expected and sample['pilot_epoch']==epoch
        assert sample['t_s']>=previous['apply_t_s']
        if family=='r6':
            assert sample['command_mode']=='feather_collective_on_expiry'
            assert sample['command_lease_s']==5 and 0<sample['command_lease_remaining_s']<5
        # Reject a nonexistent observation, wrong pilot, run and epoch even
        # when all other control fields and the bearer token are correct.
        pending=dict(issued[-1],observation_id=sample['observation_id'])
        for change in (dict(observation_id=2**30),dict(expected_run_id='other'),
                       dict(pilot_run_id='other'),dict(pilot_epoch=epoch-1),dict(pilot_id='other')):
            call('/api/action',dict(pending,**change),409)
        handover=dict(run_id=uid,pilot_id='isolated-replacement',expected_epoch=epoch)
        call('/api/pilot/handover',dict(handover,run_id='other'),409)
        call('/api/pilot/handover',dict(handover,expected_epoch=epoch-1),409)
        call('/api/operator',dict(run_id='other',paused=True,authority='manual'),409)
        assert mcp.status({})['this_pilot_holds_seat'] and not lab.paused
        # The operator can pause between a successful pilot status check
        # and the action POST. A pause alone preserves the current seat.
        operator=lambda **changes: call('/api/operator',dict(run_id=uid,**changes))
        before=(lab.action_sequence,len(lab.action_log),lab.next_pending_action,lab.last_command_time)
        assert operator(paused=True)['paused']
        call('/api/action',pending,409)
        assert (lab.action_sequence,len(lab.action_log),lab.next_pending_action,lab.last_command_time)==before
        paused=mcp.status({})
        assert paused['paused'] and paused['this_pilot_holds_seat'] and paused['pilot_epoch']==epoch
        assert not operator(paused=False)['paused']
        for _ in range(48):
            lab.integrate()
        resumed=mcp.observe({})
        assert resumed['t_s']>sample['t_s']+.02 and resumed['control_sequence']==expected
        assert resumed['pilot_epoch']==epoch
        print('PASS',family,'paused dispatch refused, no new action after resume',flush=True)
        pending.update(observation_id=resumed['observation_id'])
        # A legitimate second action is pending when the operator pauses.
        queued=call('/api/action',pending)
        assert queued['sequence']==expected+1 and not lab.action_log[-1].get('applied')
        assert mcp.observe({})['control_sequence']==expected
        paused_at=float(lab.aircraft.data.time)
        assert operator(paused=True)['paused']
        assert not lab.action_log[-1].get('cancelled') and not lab.action_log[-1].get('applied')
        assert operator(paused=True,authority='manual')['paused']
        manual=mcp.status({})
        assert manual['paused'] and manual['authority']=='manual' and not manual['this_pilot_holds_seat']
        assert lab.action_log[-1].get('cancelled') and not lab.action_log[-1].get('applied')
        call('/api/action',pending,409)
        assert operator(authority='colin')['paused']
        assert not operator(paused=False)['paused']
        assert lab.run_id==uid and float(lab.aircraft.data.time)==paused_at
        for _ in range(48):
            lab.integrate()
        # Cancelled input never becomes the reported sequence, even after its deadline.
        resumed=mcp.observe({})
        assert resumed['t_s']>queued['apply_t_s'] and resumed['control_sequence']==expected
        assert resumed['pilot_epoch']>epoch
        call('/api/action',dict(pending,observation_id=resumed['observation_id']),409)
        assert not mcp.status({})['this_pilot_holds_seat']
        mcp.take_seat({})
        assert mcp.seat['epoch']>resumed['pilot_epoch'] and mcp.status({})['this_pilot_holds_seat']
        fresh=mcp.observe({})
        # Advance the offline physics clock only between acceptance and the
        # connector's own readback. TestClient has no background solver loop.
        def advance_and_read(path,body=None):
            ack=call(path,body)
            if path=='/api/action':
                assert ack['sequence']==queued['sequence']+1
                for _ in range(48):
                    lab.integrate()
            return ack
        mcp.call=advance_and_read
        try:
            result=mcp.command(dict(run_id=uid,observation_id=fresh['observation_id'],controls=controls,
                               reason='Verify post-transfer actuator readback in isolated fixture',observe_after_s=.1))
        finally:
            mcp.call=call
        assert result['input_observed'] and result['readback']=='input_observed',result['readback']
        readback=result['telemetry_after']
        assert readback['control_sequence']==result['sequence']==queued['sequence']+1
        assert readback['t_s']>=result['apply_t_s'] and lab.action_log[-1].get('applied')
        print('PASS',family,'applied, cancelled, reacquired',expected,queued['sequence'],result['sequence'],flush=True)

    def test(family,patch):
        v=mcp.status({})
        uid=v['run_id']
        assert v['active'] and v['authority']=='colin' and uid
        mcp.take_seat({})
        obs=mcp.observe({})
        assert 'rendering_truth' not in obs and 'qpos' not in obs
        bad=dict(schema='harpie-1',authority='colin',expected_run_id=uid,pilot_run_id=uid,pilot_id=mcp.PILOT_ID,
                 pilot_epoch=mcp.seat['epoch']-1,observation_id=obs['observation_id'],reason='Offline stale seat test',roll=.01)
        if family in ('harpie','ricochet'):
            call('/api/action',bad,409)
            call('/api/mission',{},409)
        issued=[]
        def capture(path,body=None):
            if path=='/api/action': issued.append(body)
            return call(path,body)
        mcp.call=capture
        result=mcp.command(dict(run_id=uid,observation_id=obs['observation_id'],reason='Observe initial actuator response on isolated ground trial',controls=patch,observe_after_s=.1))
        assert result['accepted']
        if family in ('r6','phantom'):
            assert not result['input_observed'] and result['readback']=='pending_or_superseded',result['readback']
            assert result['telemetry_after']['control_sequence'] is None
            row=lab.action_log[-1]
            assert result['sequence']==row['sequence'] and not row.get('applied')
            assert abs(result['apply_t_s']-float(lab.aircraft.data.time)-.02)<1.e-9
            for _ in range(48):
                before=float(lab.aircraft.data.time)
                lab.integrate()
                if before<result['apply_t_s']:
                    assert not row.get('applied')
                else:
                    assert row.get('applied')
            assert row.get('applied') and not row.get('cancelled')
        elif family=='harpie':
            s.harpie_session.last_command_time -= 2.
            s.harpie_session.advance_wall(.04)
            assert not s.harpie_session.paused
        else:
            import time
            time.sleep(.15)
        check=mcp.observe({})
        print(family,'accepted',result['sequence'],'elapsed',obs['t_s'],check['t_s'],'active owner',mcp.status({})['this_pilot_holds_seat'],flush=True)
        assert check['t_s']>obs['t_s']
        call('/api/action',issued[-1],409)
        mcp.call=call
        if family in ('r6','phantom'):
            stock_transfer(family,uid,patch,result,issued)
        elif family=='harpie':
            pause=dict(run_id=uid,authority_revision=check['authority_revision'])
            assert call('/api/harpie/pause',dict(pause,paused=True))['paused']
            call('/api/action',dict(issued[-1],observation_id=check['observation_id']),409)
            assert mcp.status({})['this_pilot_holds_seat']
            assert not call('/api/harpie/pause',dict(pause,paused=False))['paused']
            assert mcp.observe({})['control_sequence']==result['sequence']
            print('PASS harpie paused dispatch refused, seat retained',flush=True)
        return uid
    try:
        families=sys.argv[2:]
        for family in ('r6','phantom'):
            if families and family not in families:continue
            variant='r6' if family=='r6' else 'phantom-a10d'
            call('/api/mission',dict(airframe_variant=variant,authority='colin',departure=[-2400.,0.],destination=[300.,0.],
                  environment=meridian_grade.ENVIRONMENT,departure_heading_deg=90.))
            uid=test(family,dict(engine=.1,collective_deg=[1.]*4,tilt_deg=[[0.,0.]]*4) if family=='r6' else dict(yaw=.05))
            call('/api/stop',dict(reason='offline interface regression'))
        if not families or 'harpie' in families:
            prepared=call('/api/harpie/select',{})
            assert prepared['rendering_truth']['provenance']['render_asset_sha256']==harpie_visual.SHA256
            assert len(prepared['release_sites'])==5
            call('/api/harpie/start',dict(authority='colin'))
            uid=test('harpie',dict(roll=.01))
            call('/api/harpie/pause',dict(run_id=uid,authority='manual',paused=True))
            assert call('/api/pilot/status')['authority']=='manual'
            call('/api/harpie/end',dict(run_id=uid))
            call('/api/harpie/leave',dict(run_id=uid))
        if not families or 'ricochet' in families:
            api='/api/native/harbour/action'
            state=call(api,dict(action="activate"))
            lab.harbour_session.set_rate(1.)
            boat=state['boats'][0]
            b=dict(boatId=boat['id'],generation=state['generation'],profile=boat_mission.PROFILES[0])
            state=call(api,dict(b,action='select'))
            b.update(generation=state['generation'])
            if boat_mission._selected(state)['profile_id']!=b['profile']:
                state=call(api,dict(b,action='set_profile'))
            state=call(api,dict(b,action='start',authority='colin'))
            uid=test('ricochet',dict(throttle=.05))
            call(api,dict(b,action='authority',authority='manual',run_id=uid))
            assert call('/api/pilot/status')['authority']=='manual'
            call(api,dict(b,action='end',run_id=uid))
        print("Pilot protocol PASS",flush=True)
    finally:
        for harbour in lab._harbours.values():harbour.close()
        if lab.audit_file:lab.audit_file.close()
        s.close_recorders()
        client.close()

if __name__=='__main__':
    if output:=os.getenv('VTX_QA_OUTPUT'):
        profile=Path(output).resolve()/('mission-'+secrets.token_hex(5))
        profile.mkdir(parents=True)
        context=nullcontext(profile)
    else:
        context=tempfile.TemporaryDirectory(prefix="vtx-pilot-")
    with context as tmp:
        out=Path(tmp).resolve()
        print('Offline profile',out,flush=True)
        os.environ.update(VTX_DATA_ROOT=str(out),VTX_UNIFIED_VADERLAND='1',
                          VTX_CLOUD_ACCESS_TOKEN=secrets.token_hex(24),VTX_DEFAULT_ENVIRONMENT=meridian_grade.ENVIRONMENT,
                          VTX_ENFORCE_RELEASE='0')
        run()
