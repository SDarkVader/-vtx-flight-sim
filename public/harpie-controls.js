import * as THREE from 'three';
import {GLTFLoader} from './vendor/GLTFLoader.js';
import {loadPinnedGltf} from './visual-identity.js';

export const HARPIE_WORLD = 'vaderland-33-playgrounds';
const ASSET = '/assets/harpie-zipline-physics.glb';
const ASSET_PIN = '43760d2c3f1005493dfe916133f1a0fd86b065c35a0f90060487e0cee65bb5d0';
const AXES = {pitch:'Pitch',roll:'Roll',yaw:'Yaw',throttle:'Throttle'};

function panelMarkup() {
  const controls = Object.entries(AXES).map(([axis,label]) =>
    `<label class="control-label">${label}<input data-harpie-axis="${axis}" type="range" min="${axis==='throttle'?0:-1}" max="1" value="0" step="0.01"><output>0%</output></label>`).join('');
  return `<h3>Harpie</h3>
    <p class="muted">Northwest Cirque. Deployed wings, 4 m/s free-air release just beyond the ledge. Manual controls.</p>
    <label class="control-label">Conditions<select data-harpie-condition>
      <option value="calm">Calm</option><option value="headwind">10 m/s headwind</option>
      <option value="crosswind-gust">8 m/s crosswind and gust</option>
    </select></label>
    <label class="control-label">Body posture<select data-harpie-posture>
      <option value="standing">Standing</option><option value="swan_dive">Swan dive</option>
      <option value="horizontal_prone">Prone glide</option>
    </select></label>
    <div class="map-tools">
      <button type="button" data-harpie-start>Free release</button>
      <button type="button" data-harpie-pause>Pause</button>
      <button type="button" data-harpie-end>End attempt</button>
      <button type="button" data-harpie-neutral>Centre axes</button>
    </div>
    <p data-harpie-status role="status">Preparing Harpie</p>
    ${controls}`;
}

export function createHarpieControls({scene, api, onStatus}) {
  const panel = document.createElement('section');
  panel.id = 'harpie-panel';
  panel.innerHTML = panelMarkup();
  const condition=panel.querySelector('[data-harpie-condition]');
  const posture=panel.querySelector('[data-harpie-posture]');
  const status=panel.querySelector('[data-harpie-status]');
  const start=panel.querySelector('[data-harpie-start]');
  const pause=panel.querySelector('[data-harpie-pause]');
  const end=panel.querySelector('[data-harpie-end]');
  const neutral=panel.querySelector('[data-harpie-neutral]');
  const inputs=Array.from(panel.querySelectorAll('[data-harpie-axis]'));
  const root=new THREE.Group();
  root.name='Harpie physical pose';
  root.visible=false;
  scene.add(root);
  const eye=new THREE.Object3D();
  eye.name='Harpie visor viewpoint';
  const hingeNodes=new Map();
  let loading, selected=false, view=null, sequence=0, pending=false, polling=false, dirty=false;
  let generation=0,lastCommandAt=0;
  const defaults={pitch:0,roll:0,yaw:0,throttle:.18,posture:'standing'};
  const command={...defaults};

  function refreshButtons() {
    start.disabled=pending||!selected||!['ready','ended'].includes(view?.stage);
    start.textContent=view?.stage==='ended'?'Prepare another release':'Free release';
    condition.disabled=pending||!selected||!!view?.active;
    pause.disabled=pending||!view?.active;
    pause.textContent=view?.paused?'Resume':'Pause';
    end.disabled=pending||!view?.active;
    neutral.disabled=!selected;
    inputs.forEach(input=>{input.disabled=!selected;});
  }
  function report(value) {
    const truth=value?.rendering_truth;
    if (truth?.position_enu_m?.length===3&&truth?.quaternion_wxyz?.length===4) {
      root.position.fromArray(truth.position_enu_m);
      const [w,x,y,z]=truth.quaternion_wxyz;
      root.quaternion.set(x,y,z,w).normalize();
      for (const [name,{node,axis,rest}] of hingeNodes) {
        const angle=truth.joint_rad?.[name];
        if(Number.isFinite(angle))node.quaternion.copy(rest).multiply(rotation.setFromAxisAngle(axis,angle));
      }
      root.visible=selected;
    }
    if (view?.run_id!==value?.run_id) sequence=Number(value?.harpie?.control_sequence)||0;
    view=value;
    const obs=value?.observation;
    const time=Number(obs?.t_s??truth?.t_s??0);
    const speed=Math.hypot(...(obs?.gnss_velocity_mps??[0,0,0]));
    const outcomes={terrain_contact:'Terrain contact',left_verified_collision_area:'Left the surveyed Cirque area',ended_by_pilot:'Ended by pilot',solver_error:'Solver stopped'};
    const ended=outcomes[value?.harpie?.outcome]||value?.harpie?.outcome||(truth?.crashed?'Terrain contact':
      value?.active?(value.paused?'Paused':'Manual flight'):'Prepared for free release');
    status.textContent=value?.error||`${ended} · ${time.toFixed(2)} s · ${speed.toFixed(1)} m/s`;
    onStatus?.(status.textContent,value);
    refreshButtons();
  }

  const rotation=new THREE.Quaternion();
  function loadModel() {
    loading??=loadPinnedGltf(new GLTFLoader(),ASSET,ASSET_PIN).then(({scene:asset})=>{
      const basis=new THREE.Group();
      basis.rotation.x=Math.PI/2;
      let visor;
      asset.traverse(node=>{
        const {source_kind,source_name,source_axis}=node.userData;
        if(source_kind==='collision_geom'||source_kind==='site'||source_kind==='actuator'||source_kind==='sensor')node.visible=false;
        if(source_kind==='visual_geom'&&source_name==='helmet_visor_vis')visor=node;
        if(source_kind==='hinge'&&source_axis?.length===3) {
          const [x,y,z]=source_axis;
          hingeNodes.set(source_name,{node,axis:new THREE.Vector3(x,z,-y).normalize(),rest:node.quaternion.clone()});
        }
      });
      if(hingeNodes.size!==19||!visor?.parent)throw Error('The pinned Harpie rig is incomplete');
      // The visor mesh uses the source body's anterior axis and records its depth.
      eye.position.copy(visor.position);
      eye.position.x+=visor.userData.source_size_m[0]+.02;
      visor.parent.add(eye);
      basis.add(asset);
      root.add(basis);
    }).catch(error=>{loading=null;throw error;});
    return loading;
  }
  function readInputs() {
    for(const input of inputs) {
      const name=input.dataset.harpieAxis;
      command[name]=Number(input.value);
      input.nextElementSibling.value=Math.round(command[name]*100)+'%';
    }
    command.posture=posture.value;
    dirty=true;
  }
  function syncInputs(controls=defaults) {
    for(const input of inputs)input.value=controls[input.dataset.harpieAxis];
    posture.value=controls.posture;
    readInputs();
    lastCommandAt=0;
    dirty=false;
  }
  async function prepare() {
    if(view?.engaged)await api('/api/harpie/leave',{run_id:view.run_id});
    view=null;root.visible=false;
    sequence=-1;
    const state=await api('/api/harpie/select',{weather:condition.value});
    syncInputs();
    return state;
  }
  async function action(operation) {
    if(pending||!selected)return;
    const token=generation;
    pending=true;
    refreshButtons();
    try { await operation(v=>{if(selected&&token===generation)report(v);}); }
    catch(error){if(selected&&token===generation)status.textContent=error.message;}
    finally{pending=false;refreshButtons();}
  }

  condition.addEventListener('change',()=>void action(async accept=>{
    accept(await prepare());
  }));
  start.addEventListener('click',()=>void action(async accept=>{
    if(view.stage==='ended'){accept(await prepare());return;}
    accept(await api('/api/harpie/start',{}));
    dirty=true;
  }));
  pause.addEventListener('click',()=>void action(async accept=>{
    accept(await api('/api/harpie/pause',{run_id:view.run_id,paused:!view.paused}));
  }));
  end.addEventListener('click',()=>void action(async accept=>{
    accept(await api('/api/harpie/end',{run_id:view.run_id}));
  }));
  neutral.addEventListener('click',()=>{
    for(const input of inputs)if(input.dataset.harpieAxis!=='throttle')input.value=0;
    readInputs();
  });
  inputs.forEach(input=>input.addEventListener('input',readInputs));
  posture.addEventListener('change',readInputs);

  setInterval(async()=>{
    if(!selected||pending||polling)return;
    polling=true;
    const token=generation;
    try {
      if(view?.active&&(dirty||performance.now()-lastCommandAt>=250)) {
        dirty=false;
        try {
          const reply=await api('/api/harpie/command',{run_id:view.run_id,sequence:++sequence,...command});
          lastCommandAt=performance.now();
          if (selected&&!pending&&generation===token)report(reply);
          return;
        } catch(error) {dirty=true;throw error;}
      }
      const state=await api('/api/harpie');
      if (selected&&!pending&&generation===token&&state.engaged)report(state);
    } catch(error) {
      if(selected&&generation===token&&!pending) {
        try {
          const state=await api('/api/harpie');
          if(selected&&generation===token&&!pending)report(state);
        } catch {status.textContent=error.message;}
      }
    } finally {polling=false;}
  },60);

  refreshButtons();
  return {
    panel, root, eye, get selected(){return selected;}, get view(){return view;},
    async select() {
      if(selected)return view;
      await loadModel();
      const result=await prepare();
      ++generation; selected=true;
      report(result);
      return result;
    },
    async recover() {
      const result=await api('/api/harpie');
      if (!result?.engaged||!result.rendering_truth||selected)return null;
      await loadModel();
      condition.value=result.harpie.weather;
      syncInputs(result.harpie.controls??defaults);
      sequence=result.harpie.control_sequence;
      ++generation;selected=true;view=result;
      report(result);
      return result;
    },
    async leave() {
      if(!selected)return;
      if(pending)throw Error('Wait for the current Harpie action to finish.');
      pending=true;
      ++generation;
      try {
        const state=await api('/api/harpie');
        if(state.active)throw Error('End the Harpie attempt before leaving it.');
        await api('/api/harpie/leave',{run_id:state.run_id});
        selected=false;root.visible=false;view=null;
      } finally{pending=false;refreshButtons();}
    },
  };
}
