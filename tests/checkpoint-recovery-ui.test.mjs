import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {setImmediate as tick} from 'node:timers/promises';
import {test} from 'node:test';
import vm from 'node:vm';

const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const html=await readFile(new URL('../public/index.html',import.meta.url),'utf8');
const block=source.slice(source.indexOf("const checkpointDialog=$('fork-checkpoint-dialog');"),source.indexOf('function selectedFuel()'));
const info={available:true,fresh_start_available:true,recovery_token:'checked-version',run_id:'retained-flight',
 checkpoint_time_s:60.9275,checkpoint_sha256:'retained-sha',reason:'Flight evidence extends beyond the checkpoint.'};
const freshView={active:false,inspection_selection_known:false,run_id:null,
 environment:{default_departure:[-3885,0],default_destination:[300,0]}};

function fixture(reply){
 const ids=['fork-checkpoint','fork-checkpoint-dialog','fork-checkpoint-detail','fork-checkpoint-status',
  'fork-checkpoint-help','fork-checkpoint-confirm','fork-checkpoint-close','fork-checkpoint-retry',
  'checkpoint-start-fresh','checkpoint-start-fresh-help','sortie-loading','view-sync','dep','dest','start-preset'];
 const els=Object.fromEntries(ids.map(id=>[id,{hidden:true,disabled:false,textContent:'',value:'',open:false,
  showModal(){this.open=true;},close(){this.open=false;},addEventListener(type,callback){this[type]=callback;}}]));
 const calls=[], views=[], notices=[];
 const context={
  $:id=>els[id],api:async(path,body)=>{calls.push({path,body});return reply(path,body);},
  toast:message=>notices.push(message),updateView:view=>views.push(view),clearAircraftInput(){},stopReplay(){},
  selectDeparturePreset(){},updateMarkers(){},departure:[],destination:[],manualRunId:'previous-flight',
  missionTransition:{},departureExplicit:true,inspectionDepartureSynced:true,selectedPlaygroundStart:'old-course',
 };
 vm.createContext(context);
 vm.runInContext(block,context);
 return {els,calls,views,notices,context,update:view=>context.updateCheckpointOffer(view)};
}

test('fresh start is reachable without a scene snapshot or a fork and uses the accepted ready view',async()=>{
 assert.equal((html.match(/id="checkpoint-start-fresh"/g)||[]).length,1);
 assert.match(html,/>Keep previous flight and start fresh<\/button>/);
 let accept;
 const result=fixture(path=>path==='/api/checkpoint-recovery'?{...info,fork_available:false}:
  new Promise(resolve=>{accept=resolve;}));
 const {els,calls,context,views,notices}=result;
 await tick();
 assert.equal(els['fork-checkpoint'].hidden,false);
 els['fork-checkpoint'].onclick();
 assert.equal(els['fork-checkpoint-dialog'].open,true);
 assert.equal(els['fork-checkpoint-confirm'].hidden,true);
 assert.equal(els['checkpoint-start-fresh'].hidden,false);
 assert.match(els['fork-checkpoint-detail'].textContent,/retained-flight at 60.93 s/);
 const action=els['checkpoint-start-fresh'].onclick();
 assert.equal(els['checkpoint-start-fresh'].disabled,true);
 assert.equal(els['fork-checkpoint-close'].disabled,true);
 assert.match(els['fork-checkpoint-status'].textContent,/Preserving the previous flight/);
 for(const key of ['checkpoint-start-fresh','fork-checkpoint-confirm'])await els[key].onclick();
 assert.deepEqual(JSON.parse(JSON.stringify(calls.at(-1))),{path:'/api/checkpoint-start-fresh',body:{recovery_token:'checked-version'}});
 assert.equal(calls.filter(call=>call.body).length,1);
 accept(freshView);
 await action;
 assert.deepEqual(views,[freshView]);
 assert.equal(els['fork-checkpoint-dialog'].open,false);
 assert.equal(els['fork-checkpoint'].hidden,true);
 assert.equal(els.dep.value,'-3885, 0');
 assert.equal(els.dest.value,'300, 0');
 assert.equal(context.selectedPlaygroundStart,null);
 assert.equal(context.departureExplicit,false);
 assert.match(notices.at(-1),/Choose a vehicle for a fresh mission/);
});

test('a refused continuation leaves fresh and continue available with the server error visible',async()=>{
 let refreshed=false;
 const {els,calls}=fixture(path=>{
  if(path==='/api/checkpoint-recovery')return {...info,fork_available:true,recovery_token:refreshed?'new-check':'checked-version'};
  if(path==='/api/fork-checkpoint')throw Error('Checkpoint frontend differs.');
  if(path==='/api/checkpoint-start-fresh')return freshView;
 });
 await tick();
 els['fork-checkpoint'].onclick();
 await els['fork-checkpoint-confirm'].onclick();
 assert.deepEqual(JSON.parse(JSON.stringify(calls.at(-1))),{path:'/api/fork-checkpoint',body:{run_id:'retained-flight',checkpoint_sha256:'retained-sha'}});
 assert.equal(els['fork-checkpoint-dialog'].open,true);
 assert.equal(els['checkpoint-start-fresh'].hidden,false);
 assert.equal(els['fork-checkpoint-confirm'].hidden,false);
 assert.match(els['fork-checkpoint-status'].textContent,/Checkpoint frontend differs/);
 assert.equal(els['fork-checkpoint-retry'].hidden,false);
 refreshed=true;
 els['fork-checkpoint-retry'].onclick();
 await tick();
 await els['checkpoint-start-fresh'].onclick();
 assert.equal(calls.at(-1).body.recovery_token,'new-check');
});

test('a failed recovery lookup leaves a retry choice and identical telemetry does not loop',async()=>{
 let available=false;
 const {els,calls,update}=fixture(()=>{
  if(!available)throw Error('Temporary read failure.');
  return info;
 });
 await tick();
 const blocked={active:false,error:info.reason,recovery_blocked:true};
 update(blocked);
 await tick();
 for(let i=0;i<8;i++)update(blocked);
 assert.equal(calls.length,2);
 assert.equal(els['fork-checkpoint'].hidden,false);
 assert.equal(els['fork-checkpoint-retry'].hidden,false);
 available=true;
 els['fork-checkpoint'].onclick();
 await tick();
 assert.equal(els['checkpoint-start-fresh'].hidden,false);
 assert.equal(calls.length,3);
 update({active:true});
 assert.equal(els['fork-checkpoint-dialog'].open,false);
 assert.equal(els['fork-checkpoint'].hidden,true);
});
