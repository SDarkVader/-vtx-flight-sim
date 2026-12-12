// Inside the published Studio's scope. Use its inspector, geometry handles,
// canvas, project format, undo history and search for measured Godot layers.
const nativeCanvas = document.createElement('div');
nativeCanvas.id = 'nativeCanvas';
nativeCanvas.hidden = true;
stage.append(nativeCanvas);
let nativePage = '', measured, loadedProfile, requested = false, firstCatalog = true;
const pagePicker = $('stPage');
const originalPages = pages, originalScan = scan, originalChange = pagePicker.onchange;
const originalInspector = drawInspector, originalDrag = dragStart;
const originalApply = applyAll;
const areas = {Game:'Game interface', Controls:'Controls', Graphics:'Advanced graphics'};
const activeDesign = document.createElement('button');
activeDesign.id = 'vtx-load';
activeDesign.textContent = 'Load active design';
activeDesign.title = 'Refresh the game layout and open the current profile. Undo returns to your draft.';
$('vtx-send').before(activeDesign);
const showLayers = document.createElement('button');
showLayers.textContent = 'Show inactive';
showLayers.hidden = true;
showLayers.title = 'Reveal items on other panels and inactive controls';
showLayers.onclick = () => showLayers.classList.toggle('is-on',nativeCanvas.classList.toggle('show-all'));
pagePicker.after(showLayers);
function requestCatalog() {
  requested = true;
  chrome.webview.postMessage('catalog');
}
activeDesign.onclick = requestCatalog;
props.font[2].push('Segoe UI Variable','Bahnschrift','Cascadia Mono');
pages = function() {
  originalPages();
  if (!measured) return;
  const group = document.createElement('optgroup');
  group.label = 'Current game';
  for (const [key,title] of Object.entries(areas)) {
    if (measured.items.some(i => i.page === key))
      group.append(new Option(title, 'native:' + key));
  }
  if (group.children.length) pagePicker.prepend(group);
  if (nativePage) pagePicker.value = 'native:' + nativePage;
};
function activatePage(page) {
  nativePage = page;
  showLayers.hidden = !page;
  $('stVehicle').disabled = !!page;
  $('stInteract').disabled = !!page;
  nativeCanvas.hidden = !page;
  selected = null;
  inspectorGroup = 'theme';
  if (page) {
    switchMode('edit');
    stage.dataset.nativePage = page;
    message('Game layout · select a layer, then drag its handles or edit the properties.');
  } else {
    delete stage.dataset.nativePage;
    nativeCanvas.replaceChildren();
  }
}
pagePicker.onchange = function(event) {
  const page = this.value;
  activatePage(page.startsWith('native:') ? page.slice(7) : '');
  if (nativePage) {scan();fitStudio();}
  else originalChange.call(this,event);
};
function inspectionTheme() {
  const css = getComputedStyle(document.documentElement);
  const color = name => css.getPropertyValue('--'+name).trim();
  return {accent:color('accent'),feedback:color('blue'),bg:color('bg'),panel:color('surface'),
    panel2:color('up'),line:color('border'),text:color('txt'),muted:color('muted'),radius:0};
}
function baseGeometry(n) {
  const a = n.source;
  const parent = nodes.get(n.parent)?.source;
  const sx = design.canvas.w / measured.w, sy = design.canvas.h / measured.h;
  const css = n.el.style;
  css.left = (a.x - (parent?.x || 0)) * sx + 'px';
  css.top = (a.y - (parent?.y || 0)) * sy + 'px';
  css.width = Math.max(2, a.w * sx) + 'px';
  css.height = Math.max(2, a.h * sy) + 'px';
  if (a.fontSize) css.fontSize = Math.max(8, a.fontSize * sy) + 'px';
  if (a.background) css.backgroundColor = a.background;
  if (a.color) css.color = a.color;
  if (a.borderColor) css.borderColor = a.borderColor;
  if (a.borderWidth) { css.borderWidth = a.borderWidth + 'px'; css.borderStyle = 'solid'; }
  if (a.radius) css.borderRadius = a.radius + 'px';
}
applyAll = function() {
  if (!nativePage) { originalApply(); return; }
  applyTheme();
  // The native renderer treats untouched Road defaults as inheritance. Keep
  // that distinction in the preview, without rewriting the saved design.
  const palette = inspectionTheme();
  for (const [prop,key] of Object.entries({bg:'bg',panel:'panel',panel2:'panel2',line:'line',
    text:'text',muted:'muted',yellow:'accent',cyan:'feedback'})) {
    const value = design.theme[key];
    nativeCanvas.style.setProperty('--'+prop, value === BASE.theme[key] ? palette[key] : value);
  }
  for (const n of nodes.values()) {
    resetStyles(n.el);
    baseGeometry(n);
    if (n.source.alias && design.layers[n.source.alias]) applyNode({...n,id:n.source.alias});
    applyNode(n);
  }
  updateBox();
};
scan = function() {
  if (!nativePage) {originalScan();return;}
  nativeCanvas.replaceChildren();
  nodes = new Map();
  for (const a of measured.items) {
    if (a.page !== nativePage) continue;
    const el = document.createElement('span');
    el.dataset.studioKey = a.id;
    el.dataset.studioEditable = '1';
    el.dataset.kind = a.kind;
    el.className = 'game-layer';
    el.title = a.name;
    if (a.visible === false && nativePage === 'Game') el.dataset.offstage = '';
    const parent = nodes.get(a.parent);
    const n = {id:a.id, el, ctx:areas[nativePage], parent:parent?.id || null, source:a,
      depth:parent ? parent.depth+1 : 0, name:a.name, kind:a.kind, children:[]};
    nodes.set(n.id,n);
    if (parent) parent.children.push(n.id);
    (parent?.el || nativeCanvas).append(el);
  }
  for (const n of nodes.values()) {
    if (!n.children.length) {
      n.el.dataset.leaf = '';
      n.el.textContent = n.name;
    }
    if(n.depth===2 && n.children.length>8) collapsed.add(n.id);
  }
  if (!nodes.has(selected)) selected = null;
  applyAll();
  drawTree();
  drawInspector();
  $('stContext').textContent = areas[nativePage] + ' · ' + nodes.size + ' layers';
};
drawInspector = function() {
  originalInspector();
  if (!nativePage) return;
  const previewOnly = ['flow','cols','items','justify','margin','readback','range','order','slider','dock','hudDock','panelWidth','headerHeight','footerHeight'];
  for (const field of inspector.querySelectorAll('[data-prop]')) {
    if (previewOnly.includes(field.dataset.prop)) {
      field.disabled = true;
      field.title = 'Available in the Site design workspaces';
    }
  }
  if (inspectorGroup !== 'layer') return;
  const source = nodes.get(selected)?.source;
  if (!source) return;
  const limit = source.styleOnly ? ['x','y','w','h','opacity','order','z','hidden'] : [];
  for (const field of inspector.querySelectorAll('[data-prop]')) {
    if (limit.includes(field.dataset.prop)) {
      field.disabled = true;
      field.title = 'The return controls in this group must stay accessible.';
    }
  }
};
dragStart = function(e,type) {
  if (nativePage && nodes.get(selected)?.source?.styleOnly) {
    message('Select a child layer to move it. This group contains the return controls.');
    return;
  }
  originalDrag(e,type);
};
chrome.webview.addEventListener('message', ({data}) => {
  if (!data.catalog || !data.design) return;
  const shouldLoad = requested || (firstCatalog && !undo.length && !Object.keys(design.layers).length);
  firstCatalog = false;
  requested = false;
  if (data.catalog.items?.length) measured = data.catalog;
  loadedProfile = data.design;
  if (shouldLoad) {
    const before = snapshot();
    design = validate(loadedProfile);
    $('stWidth').value = design.canvas.w;
    $('stHeight').value = design.canvas.h;
    if (before !== snapshot()) record(before);
    if (measured) activatePage(nativePage || 'Game');
    pages();scan();fitStudio();
    message('Active design · ' + design.name + ' · edit a layer or choose another workspace.');
  } else pages();
});
chrome.webview.postMessage('catalog');
