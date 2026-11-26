import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

function element(value = '') {
  const handlers = {};
  return {value, disabled: false, textContent: '', firstChild: {textContent: ''}, handlers,
    children: [], append(...nodes) {this.children.push(...nodes);}, replaceChildren(...nodes) {this.children=nodes;},
    addEventListener(name, fn) { handlers[name] = fn; }, focus() {}, scrollIntoView() {}};
}
const airframe = element('r6');
airframe.options = [{value:'r6', textContent:'R6 · Argon'}, {value:'phantom-a10d', textContent:'Phantom A10-D · test aircraft'},
  {value:'phantom-a10b', textContent:'Phantom A10-B · pinned reference'}].map(item=>({...item,cloneNode(){return {...item};}}));
Object.defineProperty(airframe, 'selectedOptions', {get() { return airframe.options.filter(item => item.value === airframe.value); }});
const items = {airframe, 'phantom-start': element('road'), validation: element(), start: element(),
  models: element(), 'historical-vehicles':element(), 'main-aircraft': element(), dep: element('0,0'), 'aircraft-evidence': element(),
  'r6-pilot-record': element(), 'environment-select': element('vaderland-33-playgrounds')};
items['main-aircraft'].options = ['phantom-a10d','r6','ricochet','harpie'].map(value=>({value,cloneNode(){return {value};}}));
const listeners = {};
const dialogItems = Object.fromEntries(['data-vehicle-close', 'data-vehicle-choice', 'data-vehicle-status', 'data-vehicle-select',
  'data-ricochet-fields', 'data-ricochet-berth', 'data-ricochet-profile'].map(key => [key, element()]));
const dialog = {querySelector(selector) {return dialogItems[selector.slice(1,-1)];},
  showModal() {}, close() {}};
globalThis.document = {documentElement: {dataset:{}}, getElementById: id => items[id],
  body: {append() {}},
  createElement(tag) {return tag === 'dialog' ? dialog : element();},
  addEventListener(name, fn) { listeners[name] = fn; },
  dispatchEvent(event) {listeners[event.type]?.(event); return true;}};
globalThis.Option = function(text, value){return {textContent:text,value};};
let appliedView;
document.addEventListener('vtx-aircraft-departure-request', event => {
  event.detail.original = [...event.detail.departure];
  event.detail.departure = [-3885, 0];
});
document.addEventListener('vtx-aircraft-selected', event => {appliedView = event.detail;});
let actual = 'r6', active = false;
let releasePreview;
let environment = 'vaderland-33-playgrounds';
const viewOf = () => ({active, environment:{key:environment}, observation:{configuration:{airframe_variant:actual}}});
const calls = [];
globalThis.fetch = async (url, options) => {
  calls.push({url, options});
  if (url === '/api/view') return {ok:true, json:async()=>viewOf()};
  if (url === '/api/model-preview') {
    await new Promise(resolve => {releasePreview=resolve;});
    actual = JSON.parse(options.body).airframe_variant;
    return {ok:true, json:async()=>viewOf()};
  }
  throw Error('Unexpected endpoint ' + url);
};
const selectionUrl = new URL('../public/aircraft-selection.js', import.meta.url).href;
const sceneryUrl = new URL('../public/scenery-view.js', import.meta.url).href;
const source=(await readFile(new URL('../public/model-selector.js',import.meta.url),'utf8'))
  .replace("from './aircraft-selection.js?v=1'", `from '${selectionUrl}'`)
  .replace(/from '\.\/scenery-view\.js\?v=[^']*'/, `from '${sceneryUrl}'`);
await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
await new Promise(resolve => setTimeout(resolve,0));
assert.equal(airframe.value, 'r6');
assert.equal(items['main-aircraft'].value,'r6');
assert.equal(calls.filter(call => call.url === '/api/model-preview').length, 0, 'startup must not switch aircraft');
airframe.value = 'phantom-a10b';
airframe.handlers.change();
assert.equal(document.documentElement.dataset.vtxPreviewPending,'1');
assert.equal(airframe.disabled,true);
assert.equal(items.start.disabled,true);
assert.equal(JSON.parse(calls.at(-1).options.body).airframe_variant,'phantom-a10b');
assert.equal(JSON.parse(calls.at(-1).options.body).environment,'vaderland-33-playgrounds');
assert.deepEqual(JSON.parse(calls.at(-1).options.body).departure,[-3885,0]);
releasePreview();
await new Promise(resolve => setTimeout(resolve,0));
assert.equal(document.documentElement.dataset.vtxPreviewPending,'0');
assert.equal(airframe.value,'phantom-a10b');
assert.equal(airframe.disabled,false);
assert.match(items.validation.textContent,/no flight started/);
assert.equal(appliedView.observation.configuration.airframe_variant,'phantom-a10b');
items.models.handlers.click();
const groups=dialogItems['data-vehicle-choice'].children;
assert.equal(groups[1].label,'Main vehicles');
assert.deepEqual(groups[1].children.map(option=>option.value),['phantom-a10d','r6','ricochet','harpie']);
assert.equal(groups[3].label,'Ride as passenger');
assert.equal(groups[3].children.length,10);
assert.equal(groups[2].label,'Historical and experimental aircraft');
assert.deepEqual(groups[2].children.map(option=>option.value),['phantom-a10b']);
for(const option of groups[3].children){
 let boarded;
 document.addEventListener('vtx-ride-scenery',event=>{event.preventDefault();boarded=event.detail.vehicleId;event.detail.resolve();});
 dialogItems['data-vehicle-choice'].value=option.value;
 await dialogItems['data-vehicle-select'].handlers.click();
 assert.equal(boarded,option.value.slice('scenery:'.length));
}
assert.equal(calls.filter(call => call.url === '/api/model-preview').length,1,'boarding must not switch the physical aircraft');
console.log('Model selector keeps the server aircraft at startup and applies explicit preview safely');

// The prominent main menu must load the actual R6, without silently starting it.
items['main-aircraft'].value='r6'; items['main-aircraft'].handlers.change();
assert.equal(JSON.parse(calls.at(-1).options.body).airframe_variant,'r6');
releasePreview(); await new Promise(resolve=>setTimeout(resolve,0));
assert.equal(actual,'r6'); assert.equal(items['main-aircraft'].value,'r6');
// An active flight permits an explicit switch bound to the run the operator saw.
active=true; listeners['vtx-aircraft-state']({detail:{active:true,run_id:'old',observation:{configuration:{airframe_variant:'r6'}}}});
assert.equal(items['main-aircraft'].disabled,false);
airframe.value='phantom-a10b'; airframe.handlers.change();
assert.equal(JSON.parse(calls.at(-1).options.body).save_run_id,'old');
releasePreview(); await new Promise(resolve=>setTimeout(resolve,0));
assert.equal(airframe.value,'phantom-a10b');

// A named boat does not silently become the fallback Concept A. Require an explicit profile and read it back.
items['main-aircraft'].value='ricochet'; items['main-aircraft'].handlers.change();
assert.equal(dialogItems['data-vehicle-choice'].value,'ricochet');
assert.equal(dialogItems['data-ricochet-fields'].hidden,false);
let chosenBoat;
let returnedProfile;
document.addEventListener('vtx-choose-boat',event=>{
  event.preventDefault();
  const {boatId,profile,environment,resolve}=event.detail;
  assert.equal(environment,'vaderland-33-playgrounds');
  chosenBoat = {boatId,profile};
  resolve({id:boatId,profile_id:returnedProfile});
});
await dialogItems['data-vehicle-select'].handlers.click();
assert.equal(chosenBoat,undefined);
assert.match(dialogItems['data-vehicle-status'].textContent,/Choose a nine-surface/);
dialogItems['data-ricochet-berth'].value='ricochet-airport';
dialogItems['data-ricochet-profile'].value='rc01-planing-3pt-v1';
returnedProfile=null;
await dialogItems['data-vehicle-select'].handlers.click();
assert.match(dialogItems['data-vehicle-status'].textContent,/did not confirm/);
assert.notEqual(items['main-aircraft'].value,'ricochet');
for (const [boatId,profile] of [['ricochet-airport','rc01-planing-3pt-v1'],['ricochet-marina','rc01-hydrofoil-ski-v1']]) {
  dialogItems['data-ricochet-berth'].value=boatId;
  dialogItems['data-ricochet-profile'].value=returnedProfile=profile;
  await dialogItems['data-vehicle-select'].handlers.click();
  assert.deepEqual(chosenBoat,{boatId,profile});
  assert.equal(items['main-aircraft'].value,'ricochet');
  assert.equal(items.start.disabled,true);
}

const previewCount = () => calls.filter(call => call.url === '/api/model-preview').length;
const previousPreviewCount=previewCount();
let harpieOpened=false;
document.addEventListener('vtx:select-harpie',event=>{
  assert.equal(event.detail.environment,'vaderland-33-playgrounds');
  event.preventDefault(); harpieOpened=true; event.detail.resolve();
});
items['main-aircraft'].value='harpie'; items['main-aircraft'].handlers.change();
await new Promise(resolve=>setTimeout(resolve,0));
assert.equal(harpieOpened,true);
assert.equal(items['main-aircraft'].value,'harpie');
assert.equal(items.start.disabled,true);
assert.equal(previewCount(),previousPreviewCount,'Harpie must use its own game path');

// Reject an attempted new legacy-world staging and let the stock chooser safely leave Harpie.
await assert.rejects(new Promise((resolve,reject)=>{
  listeners['vtx-preview-start']({detail:{position:[0,0],environment:'airport',resolve,reject}});
}),/stages departures in Vaderland Playgrounds/);
assert.equal(previewCount(),previousPreviewCount);
let finishHarpie;
document.addEventListener('vtx:before-vehicle-change',event=>{
  assert.equal(event.detail.value,'phantom-a10d');
  event.preventDefault();
  finishHarpie=event.detail.resolve;
});
items['main-aircraft'].value='phantom-a10d'; items['main-aircraft'].handlers.change();
assert.equal(previewCount(),previousPreviewCount,'The new vehicle must wait for Harpie to release');
finishHarpie();
await Promise.resolve();
assert.equal(JSON.parse(calls.at(-1).options.body).environment,'vaderland-33-playgrounds');
assert.equal(JSON.parse(calls.at(-1).options.body).airframe_variant,'phantom-a10d');
releasePreview(); await new Promise(resolve=>setTimeout(resolve,0));
assert.equal(items['main-aircraft'].value,'phantom-a10d');
