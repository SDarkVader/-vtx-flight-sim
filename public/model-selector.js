import {knownAircraft, flownEvidence} from './aircraft-selection.js?v=1';
import {SCENERY_VEHICLES} from './scenery-view.js?v=20261117-traffic-10';

const byId = id => document.getElementById(id);
const airframe = byId('airframe'), main = byId('main-aircraft'), start = byId('start');
const startConfiguration = byId('phantom-start'), status = byId('validation');
const startHeading = byId('departure-heading');
const mainAircraft = ['phantom-a10d', 'r6'];
const worldKey = 'vaderland-33-playgrounds';
const ricochetProfiles = ['rc01-planing-3pt-v1', 'rc01-hydrofoil-ski-v1'];
let view, pending = false, boatId = null, harpieSelected = false;

function showHeading() {
  const degrees = startHeading.value;
  byId('departure-heading-value').value = degrees + '°';
  startHeading.setAttribute('aria-valuetext', degrees + ' degrees');
}

function showActual(next) {
  view = next;
  if (pending) return;
  const known = knownAircraft(airframe, view);
  const actual = known ? view.observation.configuration.airframe_variant : '';
  const specialVehicle = boatId || harpieSelected;
  airframe.value = actual;
  main.value = harpieSelected ? 'harpie' : boatId ? 'ricochet' : mainAircraft.includes(actual) ? actual : '';
  main.disabled = airframe.disabled = false;
  startConfiguration.disabled = !!view.active || !!specialVehicle;
  if (view.start_configuration) startConfiguration.value = view.start_configuration;
  if (startHeading) {
    const phantom = actual.startsWith('phantom');
    byId('departure-heading-label').hidden = !phantom || !!specialVehicle;
    startHeading.disabled = !!view.active || !phantom || !!specialVehicle;
    if (document.activeElement !== startHeading && phantom) startHeading.value = view.departure_heading_deg ?? 90;
    showHeading();
  }
  start.disabled = !!view.active || !known || !!specialVehicle || document.documentElement.dataset.vtxWorldUnavailable === '1';
  byId('aircraft-evidence').textContent = flownEvidence(view);
  byId('aircraft-evidence').hidden = !byId('aircraft-evidence').textContent;
  byId('r6-pilot-record').hidden = actual !== 'r6-argon-20261103';
  if (known && !specialVehicle) start.firstChild.textContent = 'New ' + airframe.selectedOptions[0].textContent.split(' · ')[0] + ' mission ';
  else if (!specialVehicle) status.textContent = 'Choose a vehicle to begin.';
}

async function request(path, body) {
  const options = body === undefined ? {cache:'no-store'} :
    {method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify(body)};
  const response = await fetch(path, options);
  const result = await response.json();
  if (!response.ok) throw Error(result.detail || 'HTTP ' + response.status);
  return result;
}

async function preview(variant, selecting, position, targetEnvironment, configuration, heading) {
  const previous = view;
  if (targetEnvironment && targetEnvironment !== worldKey) throw Error('This game stages departures in Vaderland Playgrounds.');
  const current = previous?.environment?.key || byId('environment-select')?.value;
  const same = previous?.observation?.configuration?.airframe_variant === variant;
  if (selecting && same && previous.active && current === worldKey) {
    document.dispatchEvent(new CustomEvent('vtx-aircraft-selected', {detail:previous}));
    return;
  }
  const choice = {variant, departure:position || byId('dep').value.split(',').map(Number)};
  if (selecting && worldKey === current)
    document.dispatchEvent(new CustomEvent('vtx-aircraft-departure-request', {detail:choice}));
  const payload = {airframe_variant:variant, start_configuration:configuration ?? startConfiguration.value, environment:worldKey};
  if (worldKey === current) payload.departure = choice.departure;
  if (variant.startsWith('phantom') && (heading != null || startHeading?.value))
    payload.departure_heading_deg = heading ?? Number(startHeading.value);
  if (previous?.active) payload.save_run_id = previous.run_id;
  const result = await request('/api/model-preview', payload);
  if (result.observation?.configuration?.airframe_variant !== variant ||
      result.environment?.key !== worldKey) throw Error('Server returned a different aircraft or environment.');
  view = result;
  document.dispatchEvent(new CustomEvent('vtx-aircraft-selected', {detail:result}));
  status.textContent = previous?.active ? 'Previous flight saved. Ready at the selected departure.' :
    'Selected ' + variant + '; no flight started.';
}

function requestVehicle(eventName, detail, optional = false) {
  let resolve, reject;
  const result = new Promise((accept, refuse) => {resolve = accept; reject = refuse;});
  const event = new CustomEvent(eventName, {cancelable:true, detail:{...detail, resolve, reject}});
  document.dispatchEvent(event);
  if (event.defaultPrevented) return result;
  return optional ? null : Promise.reject(Error('Cockpit is still loading.'));
}

async function choose(value, {selecting=true, position, environment, configuration, heading, profile, berth} = {}) {
  if (pending || !value) throw Error('Wait for a vehicle selection.');
  if (value === 'ricochet') {
    if (!ricochetProfiles.includes(profile)) throw Error('Choose a nine-surface Ricochet profile.');
    if (!['ricochet-airport', 'ricochet-marina'].includes(berth)) throw Error('Choose a Ricochet berth.');
  }
  pending = true;
  let failure;
  document.documentElement.dataset.vtxPreviewPending = '1';
  main.disabled = airframe.disabled = startConfiguration.disabled = start.disabled = true;
  if (startHeading) startHeading.disabled = true;
  try {
    if (selecting) {
      const release = requestVehicle('vtx:before-vehicle-change', {value}, true);
      if (release) await release;
    }
    if (value === 'ricochet') {
      const selected = await requestVehicle('vtx-choose-boat', {boatId:berth, profile, environment:worldKey});
      if (selected?.id !== berth || selected?.profile_id !== profile)
        throw Error('The harbour did not confirm the selected Ricochet profile.');
      boatId = berth;
      harpieSelected = false;
      status.textContent = 'Ricochet helm selected.';
    } else if (value === 'harpie') {
      await requestVehicle('vtx:select-harpie', {environment:worldKey});
      boatId = null;
      harpieSelected = true;
    } else if (value.startsWith('scenery:')) {
      await requestVehicle('vtx-ride-scenery', {vehicleId:value.slice(8)});
      harpieSelected = false;
    } else {
      await preview(value, selecting, position, environment, configuration, heading);
      boatId = null;
      harpieSelected = false;
    }
  } catch (error) {
    try {view = await request('/api/view');} catch {view = null;}
    failure = error.message;
    throw error;
  } finally {
    pending = false;
    document.documentElement.dataset.vtxPreviewPending = '0';
    if (view) {
      showActual(view);
      document.dispatchEvent(new CustomEvent('vtx-selection-settled',{detail:view}));
    }
    else main.disabled = airframe.disabled = false;
    if (failure) status.textContent = failure;
  }
}

const dialog = document.createElement('dialog');
dialog.innerHTML = `<div class="dialog-head"><h2>Choose vehicle</h2><button type="button" data-vehicle-close>Close</button></div>
  <label class="control-label">Vehicle<select data-vehicle-choice></select></label>
  <div data-ricochet-fields hidden>
    <label class="control-label">Ricochet berth<select data-ricochet-berth>
      <option value="ricochet-airport">Airport Landing</option><option value="ricochet-marina">Lantern Marina</option>
    </select></label>
    <label class="control-label">Ricochet nine-surface profile<select data-ricochet-profile>
      <option value="" disabled selected>Choose a profile</option>
      <option value="rc01-planing-3pt-v1">RC01-P1-R1 · Planing skis</option>
      <option value="rc01-hydrofoil-ski-v1">RC01-H1-R1 · Hydrofoil skis</option>
    </select></label>
  </div>
  <p data-vehicle-status role="status"></p><button type="button" data-vehicle-select>Load vehicle</button>`;
document.body.append(dialog);
const choice = dialog.querySelector('[data-vehicle-choice]'), message = dialog.querySelector('[data-vehicle-status]');
const load = dialog.querySelector('[data-vehicle-select]');
const ricochetFields = dialog.querySelector('[data-ricochet-fields]');
const ricochetBerth = dialog.querySelector('[data-ricochet-berth]');
const ricochetProfile = dialog.querySelector('[data-ricochet-profile]');
dialog.querySelector('[data-vehicle-close]').addEventListener('click', () => dialog.close());
choice.addEventListener('change', () => {ricochetFields.hidden = choice.value !== 'ricochet';});
function openSelector(historicalOnly, requestedChoice) {
  const group = (label, options) => {
    const node = document.createElement('optgroup'); node.label = label; node.append(...options); return node;
  };
  const placeholder = new Option('Choose a vehicle', ''); placeholder.disabled = true;
  const history = group('Historical and experimental aircraft', Array.from(airframe.options)
    .filter(o=>o.value && !mainAircraft.includes(o.value)).map(o=>o.cloneNode(true)));
  choice.replaceChildren(placeholder, ...(historicalOnly ? [history] : [
    group('Main vehicles', Array.from(main.options).filter(o=>o.value).map(o=>o.cloneNode(true))),
    history, group('Ride as passenger', SCENERY_VEHICLES.map(v=>new Option(v.label, 'scenery:'+v.id)))]));
  choice.value = requestedChoice || (historicalOnly && main.value ? '' : main.value || airframe.value);
  ricochetFields.hidden = choice.value !== 'ricochet';
  ricochetBerth.value = boatId || 'ricochet-airport';
  ricochetProfile.value = '';
  message.textContent = view?.active ? 'Changing aircraft saves the current flight in Flight records.' : '';
  dialog.showModal();
}
byId('models').addEventListener('click', () => openSelector(false));
byId('historical-vehicles').addEventListener('click', () => openSelector(true));
load.addEventListener('click', async () => {
  if (!choice.value) {message.textContent = 'Choose a vehicle.'; return;}
  load.disabled = true; message.textContent = 'Loading vehicle…';
  try {await choose(choice.value, {profile:ricochetProfile.value, berth:ricochetBerth.value}); dialog.close();}
  catch (error) {message.textContent = error.message;}
  finally {load.disabled = false;}
});
for (const menu of [main, airframe]) menu.addEventListener('change', () => {
  if (menu.disabled) return;
  if (menu.value === 'ricochet') {
    if (view) showActual(view);
    openSelector(false, 'ricochet');
  } else {
    void choose(menu.value).catch(()=>{});
  }
});
startConfiguration.addEventListener('change', () => {
  if (!startConfiguration.disabled) void choose(airframe.value, {selecting:false}).catch(()=>{});
});
startHeading?.addEventListener('input', showHeading);
startHeading?.addEventListener('change', () => {
  if (startHeading.disabled || !startHeading.value) return;
  const heading = Number(startHeading.value);
  if (!Number.isFinite(heading)) return;
  startHeading.value = heading;
  showHeading();
  void choose(airframe.value, {selecting:false}).catch(() => {
    startHeading.value = view?.departure_heading_deg ?? 90;
    showHeading();
  });
});
document.addEventListener('vtx-preview-start', e => {
  const {position, environment, configuration, heading, resolve, reject} = e.detail;
  if (harpieSelected && (!environment || environment === worldKey)) {
    reject(Error('Choose an aircraft before changing a flight departure.'));
    return;
  }
  choose(airframe.value, {selecting:false, position, environment, configuration, heading}).then(resolve, reject);
});
document.addEventListener('vtx-vehicle-focus', e => {
  boatId = e.detail.boatId || null;
  if (boatId) harpieSelected = false;
  if (view && !pending) showActual(view);
});
document.addEventListener('vtx:harpie-focus', e => {
  harpieSelected = e.detail === true;
  if (harpieSelected) boatId = null;
  if (view && !pending) showActual(view);
});
document.addEventListener('vtx-aircraft-state', e => {showActual(e.detail);});
request('/api/view').then(next => {if (!view && !pending) showActual(next);}).catch(() => {
  if (!view) status.textContent = 'Aircraft status unavailable.';
});
