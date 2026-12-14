// Injected only into the local virtual origins in the game window.
(() => {
  const app = location.hostname.split('.')[0];
  const send = s => chrome.webview.postMessage(s);
  const routes = {'vtx-producer-studio':'producer','vtx-component-workbench':'workbench','vtx-engineering-inspection':'inspection'};
  document.addEventListener('click', event => {
    const a = event.target.closest?.('a[href]');
    if (!a || a.hasAttribute('download')) return;
    const url = new URL(a.href);
    if (app==='inspection' && event.isTrusted && url.hostname==='blendstra.com') {event.preventDefault();send('switch:blendstra');return;}
    const route = routes[url.hostname.split('.')[0]] || (url.pathname === '/sound-radio/' && 'sound');
    if (route) { event.preventDefault(); send('switch:'+route); }
    else if (url.protocol === 'https:' && url.origin !== location.origin) {
      event.preventDefault();
      a.title = 'This link requires the online workspace';
      a.textContent = a.textContent.replace(/ · online only$/, '') + ' · online only';
    }
  }, true);
  function button(label, action) {
    const b=document.createElement('button');
    b.className='button compact';
    b.type='button';
    b.textContent=label;
    b.onclick=action;
    return b;
  }
  if(app==='workbench') document.addEventListener('DOMContentLoaded',()=>{
    const inspect=button('Send to Engineering',()=>{
      const payload=JSON.stringify({catalog:Workbench.getProject(),selection:Workbench.getSelection(),issues:Workbench.getIssues()});
      if(payload.length>=2000000) {inspect.textContent='Project exceeds 2M characters';return;}
      send('project:'+payload);
    });
    inspect.id='vtx-inspect';
    document.querySelector('#exportBtn').before(inspect);
  });
  if(app==='inspection') document.addEventListener('DOMContentLoaded',()=>{
    const actions=document.querySelector('.top-actions');
    const drawer=document.createElement('section');
    drawer.className='panel';
    drawer.hidden=true;
    drawer.style.cssText='position:fixed;right:2vw;top:72px;max-height:72vh;width:min(540px,90vw);padding:20px;overflow:auto;background:var(--v-plate);color:var(--v-ink);z-index:500;box-shadow:0 12px 60px #0009;border:1px solid var(--v-line)';
    document.body.append(drawer);
    function show(title,data){
      const heading=document.createElement('h2');
      heading.textContent=title;
      const pre=document.createElement('pre');
      pre.textContent=JSON.stringify(data,null,2);
      pre.style.cssText='white-space:pre-wrap;overflow-wrap:anywhere';
      drawer.replaceChildren(button('Close',()=>drawer.hidden=true),heading,pre);
      drawer.hidden=false;
    }
    const flight=button('Flight snapshot',()=>send('snapshot'));
    flight.id='vtx-snapshot';
    const project=button('Assembly',()=>{});
    project.hidden=true;
    actions.prepend(flight,project);
    chrome.webview.addEventListener('message',({data})=>{
      if(data.flight) {
        show('Flight snapshot',Object.keys(data.flight).length?data.flight:'No flight data available');
        drawer.dataset.flight='received';
      }
      if(data.project) {
        const {catalog,selection,issues}=data.project;
        const assembly=catalog.assemblies.find(a=>a.id===selection.assemblyId);
        const components=catalog.components.filter(c=>assembly?.instances.some(i=>i.componentId===c.id));
        project.hidden=false;
        project.onclick=()=>{
          show(assembly?.name||'Workbench project',{assembly,components,issues});
          drawer.dataset.assembly='received';
          const note=document.createElement('p');
          note.textContent='Workbench design review only. The tensile bench requires a separate load assembly.';
          drawer.children[1].after(note,button('Return to Workbench',()=>send('switch:workbench')));
        };
        project.click();
      }
    });
  });
  const original = window.fetch.bind(window);
  if (app === 'inspection') {
    window.fetch = async (path, init) => {
      if (path === '/api/engineering/bench') return Response.json({
        sites:['frame_left','frame_right','payload_left','payload_right'],
        maxSteps:2000,maxComponents:8,timestep_s:.0025,
        demo:await (await original('./engineering-bench-demo.json')).json()
      });
      if (path !== '/api/engineering/run') return original(path,init);
      return new Promise(resolve => {
        const ticket=crypto.randomUUID();
        const done = result => {
          clearTimeout(timer);
          chrome.webview.removeEventListener('message',receive);
          resolve(Response.json(result,{status:result.error?422:200}));
        };
        const receive = event => { if (event.data.ticket === ticket) done(event.data.result); };
        const timer = setTimeout(()=>done({error:'The local bench timed out.'}),48000);
        chrome.webview.addEventListener('message',receive);
        send('bench:'+ticket+':'+init.body);
      });
    };
  }
  if (app==='producer'||app==='sound') {
    let busy = false;
    window.vtxRadio = async (file,name,report) => {
      if(busy) return;
      if(!file || !/\.(wav|ogg|mp3)$/i.test(name) || !file.size || file.size>128*1024*1024) {
        report('Select a WAV, MP3 or Ogg track up to 128 MiB.');
        return;
      }
      busy = true;
      const id = crypto.randomUUID();
      let complete, timer;
      const ack = new Promise(resolve => { complete = resolve; });
      const receive = ({data}) => { if(data.audioId === id) complete(data.ok); };
      chrome.webview.addEventListener('message',receive);
      try {
        report('Preparing cockpit transfer…');
        const hash = await crypto.subtle.digest('SHA-256',await file.arrayBuffer());
        const hex = Array.from(new Uint8Array(hash), n=>n.toString(16).padStart(2,'0')).join('');
        send('audio-start:' + id + ':' + file.size + ':' + hex);
        for(let p=0;p<file.size;p+=262144) {
          const chunk=await new Promise((resolve,reject)=>{
            const reader=new FileReader();
            reader.onload=()=>resolve(reader.result.split(',')[1]);
            reader.onerror=()=>reject(reader.error);
            reader.readAsDataURL(file.slice(p,p+262144));
          });
          send('audio-block:' + id + ':' + p + ':' + chunk);
        }
        send('audio-ready:' + id + ':' + name.slice(-150).replace(/[\\/:\r\n]/g,'_'));
        timer=setTimeout(()=>complete(false),20000);
        report(await ack ? 'Review this track in Cockpit transfer.' : 'Transfer interrupted. Return to this tab and retry.');
      } catch(e) { report('Transfer failed. '+e.message); }
      finally {
        clearTimeout(timer);
        chrome.webview.removeEventListener('message',receive);
        busy = false;
      }
    };
  }
  if (app !== 'producer') return;

  // The hosted project and library stores are replaced with versioned, per-profile
  // IndexedDB records. Media bytes stay in the profile, never in a shared server.
  const database = new Promise((resolve,reject)=>{
    const req=indexedDB.open('vaderland-studio',1);
    req.onupgradeneeded=()=>['assets','projects'].forEach(k=>req.result.createObjectStore(k));
    req.onsuccess=()=>resolve(req.result);
    req.onerror=()=>reject(req.error);
  });
  const access = async (store,id,change) => {
    const db=await database;
    return new Promise((resolve,reject)=>{
      const tx=db.transaction(store,change?'readwrite':'readonly');
      const table=tx.objectStore(store);
      const req=id?table.get(id):table.getAll();
      let result;
      req.onsuccess=()=>{
        result=req.result;
        if(change){
          const updated=change(result);
          if(updated){table.put(updated,id);result=updated;}
        }
      };
      tx.oncomplete=()=>resolve(result);
      tx.onabort=()=>reject(tx.error);
    });
  };
  const urls=new Map();
  async function missingAsset(data) {
    const ids=new Set([...(data.mediaIds||[]),...(data.clips||[]).map(c=>c.assetId)]);
    if(!ids.size)return false;
    // The asset store is append-only. Checking keys keeps large media out of JS memory.
    const db=await database;
    const table=db.transaction('assets','readonly').objectStore('assets');
    const present=await Promise.all(Array.from(ids,id=>new Promise((resolve,reject)=>{
      const request=table.getKey(id);
      request.onsuccess=()=>resolve(request.result===id);
      request.onerror=()=>reject(request.error);
    })));
    return present.includes(false);
  }
  function describe({file,...data}){
    if(!urls.has(data.id)) urls.set(data.id,URL.createObjectURL(file));
    return {...data,url:urls.get(data.id)};
  }
  window.fetch=async(path,init={})=>{
    if(typeof path!=='string'||!path.startsWith('/api/')) return original(path,init);
    const [,,kind,key]=path.split('?')[0].split('/');
    const id=key && decodeURIComponent(key);
    try {
      if(kind==='projects'){
        if(!id) {
          // The embedded audio editor owns classic_<id>. Keep it addressable by
          // exact key without exposing it as a second, unnamed video project.
          const projects=(await access(kind))
            .filter(p=>!(p.data?.studio && /^classic(?:_|$)/.test(p.id)))
            .map(p=>({id:p.id,name:p.data.name,updatedAt:p.updatedAt,version:p.version}))
            .sort((a,b)=>b.updatedAt.localeCompare(a.updatedAt));
          return Response.json({projects});
        }
        if(init.method!=='PUT')return Response.json({project:await access(kind,id) || null});
        const {version,data}=JSON.parse(init.body);
        if(await missingAsset(data)) return Response.json({error:'Relink missing media before saving.'},{status:422});
        let conflict=false;
        const project=await access(kind,id,prior=>{
          if((prior?.version||0)!==version){conflict=true;return;}
          return {id,data,version:version+1,updatedAt:new Date().toISOString()};
        });
        return Response.json({project,error:conflict?'A newer revision exists.':undefined},{status:conflict?409:200});
      }
      if(kind==='assets'){
        if(!id)return Response.json({assets:(await access(kind)).map(describe)});
        if(init.method!=='PUT'){
          const item=await access(kind,id);
          return item?new Response(item.file):new Response(null,{status:404});
        }
        const h=new Headers(init.headers);
        const file=init.body, type=h.get('Content-Type')||file.type;
        const item=await access(kind,id,prior=>prior||{id,file,type,size:file.size,
          name:decodeURIComponent(h.get('X-Asset-Name')||id),group:h.get('X-Asset-Group')||'studio',
          kind:type.split('/')[0],duration:Number(h.get('X-Asset-Duration'))||0,createdAt:new Date().toISOString()});
        return Response.json({asset:describe(item)}, {status:201});
      }
    } catch(error) {return Response.json({error:error.message},{status:500});}
    return Response.json({error:'Unavailable offline'},{status:404});
  };
})();
