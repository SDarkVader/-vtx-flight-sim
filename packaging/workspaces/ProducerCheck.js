// QA host only. Keep the application's import, editor, renderer and radio transfer paths intact.
(() => {
  const resumeKey = 'vtx-producer-check';
  const saved = JSON.parse(sessionStorage.getItem(resumeKey) || 'null');
  const check = window.__vtxProducerCheck = {done:false, ok:false, phase:'initializing', ...saved};
  const find = (selector, root=document) => root.querySelector(selector);
  const all = (selector, root=document) => Array.from(root.querySelectorAll(selector));
  const button = (name, root=document) => all('button', root).find(b => b.textContent === name);
  const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
  function expect(ok, message) { if (!ok) throw new Error(message); }
  async function until(read, message, timeout=10000) {
    const end = performance.now()+timeout;
    while (performance.now() < end) {
      const result = await read();
      if (result) return result;
      await delay(60);
    }
    throw new Error(message);
  }
  function change(node, value) {
    node.value = value;
    node.dispatchEvent(new Event('change', {bubbles:true}));
  }
  function field(label, scope) {
    const group = all(scope+' label.field').find(node => node.firstChild.textContent === label);
    expect(group, 'Missing field '+label);
    const details = group.closest('details');
    if (details) details.open = true;
    return find('input,select', group);
  }
  async function json(url) {
    const response = await fetch(url);
    expect(response.ok, url+' HTTP '+response.status);
    return response.json();
  }
  async function sha256(blob) {
    const digest = await crypto.subtle.digest('SHA-256', await blob.arrayBuffer());
    return Array.from(new Uint8Array(digest), b=>b.toString(16).padStart(2, '0')).join('');
  }

  // Red/blue becomes green/amber at the same time that the tone moves up one octave.
  async function fixture() {
    const canvas = Object.assign(document.createElement('canvas'), {width:480, height:270});
    const ctx = canvas.getContext('2d');
    const audio = new AudioContext({sampleRate:48000});
    const stream = canvas.captureStream(24);
    let painting;
    try {
      const mix = audio.createMediaStreamDestination();
      const tone = audio.createOscillator(), gain = audio.createGain();
      gain.gain.value = 0.16;
      tone.connect(gain).connect(mix);
      stream.addTrack(mix.stream.getAudioTracks()[0]);
      const recorder = new MediaRecorder(stream, {mimeType:'video/webm;codecs=vp8,opus'});
      const parts = [];
      const finished = new Promise((resolve, reject)=>{
        recorder.ondataavailable = event => parts.push(event.data);
        recorder.onstop = resolve;
        recorder.onerror = event => reject(event.error);
      });
      await audio.resume();
      const start = audio.currentTime;
      tone.frequency.setValueAtTime(440, start);
      tone.frequency.setValueAtTime(880, start+1.45);
      tone.start();
      function paint() {
        const t = audio.currentTime-start;
        ctx.fillStyle = t<1.45 ? '#dc2438' : '#13c467';
        ctx.fillRect(0,0,240,270);
        ctx.fillStyle = t<1.45 ? '#2359eb' : '#f6b51d';
        ctx.fillRect(240,0,240,270);
        ctx.fillStyle = 'white';
        ctx.fillRect(Math.floor(t*140),220,32,25);
        ctx.font = 'bold 24px sans-serif';
        ctx.fillText('VTX  '+t.toFixed(2), 20, 43);
      }
      recorder.start();
      paint();
      painting = setInterval(paint, 35);
      await until(()=>audio.currentTime-start>=3.15, 'Source clock stalled');
      recorder.stop();
      await finished;
      return new File(parts, 'West approach QA.webm', {type:'video/webm'});
    } finally {
      clearInterval(painting);
      stream.getTracks().forEach(track=>track.stop());
      await audio.close();
    }
  }

  async function edit() {
    check.phase = 'recording';
    const file = await fixture();
    check.source = {bytes:file.size, sha256:await sha256(file)};
    check.phase = 'importing';
    change(find('#project-name'), 'Producer QA');
    const picker = find('#media-file'), files = new DataTransfer();
    files.items.add(file);
    picker.files = files.files;
    picker.dispatchEvent(new Event('change', {bubbles:true}));
    const place = await until(()=>!find('#import').disabled && find('#bin-items .asset[data-kind=video] button[title^="Place "]'), 'Video not imported');
    const library = (await json('/api/assets')).assets;
    const asset = library.find(a => a.name === file.name && a.kind === 'video');
    expect(asset, 'Missing imported video');
    check.source.duration = asset.duration;
    check.source.id = asset.id;
    expect(asset.duration>2.7, 'No usable video duration after import');
    check.phase = 'editing';
    place.click();
    await until(()=>find('#timeline-grid .clip'), 'Could not place video');
    const inspector = label => field(label, '#inspector-body');
    change(inspector('Source in (s)'), 0.7);
    change(inspector('Duration (s)'), 1.8);
    inspector('Flip horizontally').click();
    change(find('#time'), 0.9);
    find('#split').click();
    change(inspector('Gain'), 0.25);
    const clips = () => all('#timeline-grid .clip');
    expect(clips().length===2, 'Split did not create two timeline clips');
    find('#undo').click();
    expect(Number(inspector('Gain').value)===1, 'Undo did not restore the gain');
    find('#redo').click();
    expect(Number(inspector('Gain').value)===0.25, 'Redo did not reapply the gain');
    check.phase = 'sending cuts to audio editor';
    change(find('#audio-source'), find('#audio-source option[value^="track:"]').value);
    find('#audio-open-source').click();
    await until(()=>find('#toast').textContent==='Audio ready to edit in Tracks.', 'Timeline audio transfer failed');
    check.phase = 'saving';
    find('#save').click();
    await until(()=>find('#save-status').dataset.state==='saved' && !find('#audio-link-state').textContent.includes('Preparing'), 'Project not saved');
    check.project = find('#projects').value;
    const {project} = await json('/api/projects/'+check.project);
    check.version = project.version;
    expect(project.data.clips.length===2, 'Missing persisted clips');
    expect(find('#save-status').textContent==='Saved locally', 'Local save mislabelled');
    expect(!localStorage.getItem('vtx-production:draft:'+check.project), 'Project still in draft storage');
    await interruptedImport();
    check.phase = 'ready to reload';
    sessionStorage.setItem(resumeKey, JSON.stringify(check));
    check.reload = true;
  }

  async function interruptedImport() {
    check.phase = 'interrupting a large import';
    const name = 'Missing QA.pdf';
    const realFetch = window.fetch;
    const list = new DataTransfer();
    list.items.add(new File(['tiny synthetic payload'],name,{type:'application/pdf'}));
    const picker = find('#media-file');
    picker.files = list.files;
    // Exercise the no-backup branch without allocating a quarter of a gigabyte.
    const size = Object.getOwnPropertyDescriptor(Blob.prototype,'size').get;
    Object.defineProperty(File.prototype,'size',{configurable:true,get(){
      return this.name===name ? 257*1024*1024 : size.call(this);
    }});
    window.fetch = (url,opts) => {
      if (opts?.method==='PUT' && opts.body?.name===name && opts.body.size>256*1024*1024) {
        check.missingId = url.split('/').pop();
        return Promise.resolve(Response.json({error:'Synthetic interruption'},{status:422}));
      }
      return realFetch(url,opts);
    };
    try {
      picker.dispatchEvent(new Event('change',{bubbles:true}));
      await until(()=>check.missingId && !find('#import').disabled && button('Retry',find('#bin-items')), 'Import fault not reached');
      const draft = JSON.parse(localStorage.getItem('vtx-production:draft:'+check.project));
      expect(draft.project.mediaIds.includes(check.missingId), 'Missing draft reference');
    } finally {
      delete File.prototype.size;
      window.fetch = realFetch;
    }
  }

  async function recoverImport() {
    check.phase = 'checking incomplete draft';
    const row = await until(()=>find('#bin-items [data-kind=missing]'), 'Lost missing-media indicator');
    expect(row.innerText.includes('Missing QA.pdf') && button('Relink',row), 'Missing import not recoverable');
    find('#save').click();
    await delay(850);
    const url = '/api/projects/'+check.project;
    const prior = (await json(url)).project;
    const draft = JSON.parse(localStorage.getItem('vtx-production:draft:'+check.project));
    check.blockedVersion = prior.version;
    expect(prior.version===check.version && !prior.data.mediaIds.includes(check.missingId) &&
      draft?.project.mediaIds.includes(check.missingId) && find('#save-status').dataset.state==='error',
      'Incomplete draft was saved or lost');
    const invalid = await fetch(url,{method:'PUT',body:JSON.stringify({version:prior.version,data:draft.project})});
    check.incompleteStatus = invalid.status;
    expect(invalid.status===422, 'Storage accepted missing media');
    button('Remove',row).click();
    find('#save').click();
    await until(()=>find('#save-status').dataset.state==='saved','Could not save after removing missing media');
    const recovered = (await json(url)).project;
    expect(recovered.version>prior.version && !recovered.data.mediaIds.includes(check.missingId), 'Missing import not removed');
    check.version = recovered.version;
  }

  async function reopen() {
    check.phase = 'reopening';
    sessionStorage.removeItem(resumeKey);
    await until(()=>find('#projects').value===check.project && all('#timeline-grid .clip').length===2, 'No reopened edit');
    await recoverImport();
    const {project} = await json('/api/projects/'+check.project);
    expect(project.version===check.version && project.data.name==='Producer QA', 'Wrong project revision');
    check.clips = project.data.clips.map(c=>({in:c.in, start:c.start, duration:c.duration, flip:c.flip, gain:c.gain}));
    expect(project.data.clips.every(c=>c.assetId===check.source.id && c.flip && c.duration===0.9) &&
      check.clips[0].in===0.7 && check.clips[1].in===1.6 && check.clips[0].start===0 && check.clips[1].start===0.9 &&
      check.clips[0].gain===1 && check.clips[1].gain===0.25, 'Trim, picture or gain changed on disk');
    const {assets} = await json('/api/assets');
    const original = assets.find(a=>a.id===check.source.id);
    const audio = assets.find(a=>a.group==='video-audio-'+check.source.id);
    expect(audio && project.data.mediaIds.includes(audio.id), 'Missing extracted sound in project');
    const file = await (await fetch('/api/assets/'+check.source.id)).blob();
    expect(await sha256(file)===check.source.sha256 && await sha256(await (await fetch(original.url)).blob())===check.source.sha256,
      'Asset did not survive refresh');
    check.source.sound = await sound(file, false);
    check.source.picture = await picture(file, false);
    check.extracted = await sound(await (await fetch(audio.url)).blob(), false);
    const sidecar = (await json('/api/projects/classic_'+check.project)).project;
    const cuts = sidecar.data.studio.arr.tracks.flatMap(t=>t.clips).filter(c=>c.sourceClipId);
    check.audioClips = cuts.map(c=>({start:c.start,offset:c.offset,duration:c.dur,gainDb:c.gain}));
    expect(cuts.length===2 && cuts.every((c,i)=>c.sourceClipId===project.data.clips[i].id &&
      c.start===check.clips[i].start && c.offset===check.clips[i].in && c.dur===check.clips[i].duration &&
      Math.abs(c.gain-20*Math.log10(check.clips[i].gain))<0.05), 'Audio edit handoff lost a cut');
    expect(!all('#projects option').some(o=>o.value===sidecar.id), 'Audio sidecar exposed in video project picker');
    const stale = await fetch('/api/projects/'+check.project, {
      method:'PUT',body:JSON.stringify({version:check.version-1,data:project.data})
    });
    check.staleSaveStatus = stale.status;
    expect(stale.status===409 && (await stale.json()).project.version===check.version, 'A stale save was accepted');
    check.phase = 'checking reopened program monitor';
    check.monitor = [];
    for (const time of [0.3, 1.3]) {
      change(find('#time'), time);
      check.monitor.push(await until(()=>{
        const pair = pixels(find('#canvas'));
        return correct(pair, time>1, true) && pair;
      }, 'Reopened program monitor does not show flipped picture'));
    }
    // Before switching to the extracted WAVs, both cuts stream from the source video.
    await render('video', true);
    button('Close',find('#dialog-body')).click();
    check.phase = 'returning audio edits to timeline';
    const send = await until(()=>find('#audio-frame').contentDocument?.getElementById('classicSendTracks')?.onclick &&
      find('#audio-frame').contentDocument.getElementById('classicSendTracks'), 'Audio editor did not reopen');
    const mixer = send.ownerDocument;
    check.mixerColors = ['body','.top','.tabs'].map(selector =>
      mixer.defaultView.getComputedStyle(mixer.querySelector(selector)).backgroundColor);
    expect(check.mixerColors.join('|')==='rgb(10, 17, 27)|rgb(12, 21, 32)|rgb(16, 28, 42)',
      'Reloaded audio suite no longer matches Engineering Inspection');
    send.click();
    await until(()=>all('#timeline-grid .clip[data-kind=audio]').length===2, 'Audio editor did not return both cuts');
    find('#save').click();
    await until(()=>find('#save-status').dataset.state==='saved', 'Returned audio not saved');
    const returned = (await json('/api/projects/'+check.project)).project;
    const singleMix = clips => clips.length===4 && clips.every(c=>
      c.assetId===audio.id ? c.audioSourceClipId && !c.audioMuted : c.audioMuted);
    check.singleMix = singleMix(returned.data.clips);
    expect(check.singleMix, 'Returned audio and source would play together');
    for (const id of project.data.clips.map(c=>c.id)) {
      find('#timeline-grid .clip[data-clip="'+id+'"]').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));
      button('Use source audio',find('#inspector-body')).click();
      expect(!field('Mute source audio','#inspector-body').checked, 'Source was not restored');
      button('Use edited audio',find('#inspector-body')).click();
      expect(field('Mute source audio','#inspector-body').checked, 'Source still active after selecting edited audio');
    }
    find('#save').click();
    await until(()=>find('#save-status').dataset.state==='saved', 'Revised mix not saved');
    const mix = (await json('/api/projects/'+check.project)).project;
    check.mixVersion = mix.version;
    expect(mix.version>returned.version && singleMix(mix.data.clips), 'Source and returned audio are both active');
  }

  function pixels(canvas) {
    const ctx = canvas.getContext('2d');
    return [0.25,0.75].map(x=>Array.from(ctx.getImageData(canvas.width*x,canvas.height/2,1,1).data.slice(0,3)));
  }
  function correct(pair, late, flipped) {
    const colors = late ? [[19,196,103],[246,181,29]] : [[220,36,56],[35,89,235]];
    if (flipped) colors.reverse();
    return pair.every((pixel,i)=>pixel.every((v,j)=>Math.abs(v-colors[i][j])<45));
  }
  async function picture(blob, edited) {
    const video = Object.assign(document.createElement('video'), {preload:'auto',muted:true,playsInline:true});
    const url = URL.createObjectURL(blob);
    try {
      video.src = url;
      await until(()=>video.readyState>=2, 'No decoded video');
      const canvas = Object.assign(document.createElement('canvas'), {width:video.videoWidth, height:video.videoHeight});
      const frames = [];
      for (const time of [0.3, edited ? 1.3 : 2.1]) {
        video.currentTime = time;
        await until(()=>!video.seeking && video.readyState>=2, 'Video seek failed');
        canvas.getContext('2d').drawImage(video,0,0);
        const pair = pixels(canvas);
        expect(correct(pair,time>1,edited), 'Wrong picture at '+time+' s '+JSON.stringify(pair));
        frames.push(pair);
      }
      expect(Number.isFinite(video.duration) && (!edited || Math.abs(video.duration-1.8)<0.25), 'Wrong video duration '+video.duration);
      return {duration:video.duration,width:canvas.width,height:canvas.height,frames};
    } finally {
      video.removeAttribute('src');
      video.load();
      URL.revokeObjectURL(url);
    }
  }

  async function sound(blob, edited) {
    const decoder = new OfflineAudioContext(2,1,48000);
    const buffer = await decoder.decodeAudioData(await blob.arrayBuffer());
    const samples = buffer.getChannelData(0);
    const tone = (at, expected) => {
      let squares=0, crossings=0;
      const count=buffer.sampleRate/5, start=Math.round(buffer.sampleRate*at);
      for (let i=start;i<start+count;i++) {
        squares+=samples[i]*samples[i];
        if (samples[i]<0 && samples[i+1]>=0) crossings++;
      }
      const hz=crossings*5, rms=Math.sqrt(squares/count);
      expect(Math.abs(hz-expected)<15 && rms>0.007, 'Wrong sound at '+at+' s, '+hz+' Hz, RMS '+rms);
      return {hz,rms};
    };
    const first = tone(0.25,440), second = tone(edited ? 1.18 : 2.1,880);
    const ratio = second.rms/first.rms;
    expect(first.rms>0.08 && first.rms<0.16, 'Unexpected first tone level '+first.rms);
    expect(Math.abs(ratio-(edited ? 0.25 : 1))<0.12, 'Unexpected gain ratio '+ratio);
    expect(Math.abs(buffer.duration-(edited ? 1.8 : check.source.duration))<0.25, 'Wrong audio duration '+buffer.duration);
    return {duration:buffer.duration,channels:buffer.numberOfChannels,first,second,ratio};
  }

  async function render(kind, rejectStream=false) {
    check.phase = 'rendering '+kind;
    const dialog = find('#dialog-body');
    const setting = (name,value)=>change(field(name,'#dialog-body'),value);
    if (kind==='video') find('#export').click();
    else button('Back to options', dialog).click();
    setting('Output',kind);
    if (kind==='video') {
      setting('Format','webm');
      setting('Resolution','540');
      setting('Frame rate','24');
    } else setting('Audio source','');
    if (rejectStream) {
      check.phase = 'rejecting streamed playback';
      check.streamRejections = 0;
      Object.defineProperty(HTMLAudioElement.prototype,'play',{configurable:true,value(){
        check.streamRejections++;
        return Promise.reject(new DOMException('Synthetic playback failure','NotAllowedError'));
      }});
      try {
        button('Render',dialog).click();
        await until(()=>button('Render',dialog) || button('Download file',dialog),'Audio rejection stalled');
        expect(check.streamRejections===1 && !button('Download file',dialog) && dialog.innerText.includes('Could not stream audio'),
          'Rejected stream produced a silent file or was retried');
      } finally {
        delete HTMLAudioElement.prototype.play;
      }
      check.phase = 'retrying streamed playback';
    }
    const action = button('Render', dialog);
    expect(!action.disabled, 'Render unavailable');
    action.click();
    const download = await until(()=>{
      if (button('Render', dialog)) throw new Error('Renderer failed '+dialog.innerText);
      return button('Download file', dialog);
    }, 'Render timed out', 22000);
    if (rejectStream) expect(!find('#playback-status').value.includes('Could not stream audio'), 'Stale render warning');
    // Read the actual download bytes without opening a Windows file picker.
    let link;
    const intercept = event => {
      if (event.target.matches('a[download][href^="blob:"]')) {
        event.preventDefault();
        link = event.target;
      }
    };
    document.addEventListener('click',intercept,true);
    try {download.click();} finally {document.removeEventListener('click',intercept,true);}
    expect(link, 'No downloadable file');
    check.phase = 'decoding '+kind;
    const file = await (await fetch(link.href)).blob();
    const output = check[rejectStream ? 'streamRetry' : kind] = {name:link.download,bytes:file.size,sha256:await sha256(file),type:file.type};
    output.sound = await sound(file,true);
    if (kind==='video') {
      output.picture = await picture(file,true);
      expect(output.picture.width===854 && output.picture.height===480, 'Wrong render dimensions');
    } else {
      expect(output.sound.duration===1.8 && output.sound.channels===2 && output.name.endsWith('.wav'), 'Wrong WAV mix');
      check.phase = 'sending WAV to cockpit';
      button('Send to cockpit radio',dialog).click();
      await until(()=>/review this track/i.test(dialog.innerText), 'Radio send failed');
    }
  }

  (async()=>{
    try {
      await until(()=>find('#save-status')?.dataset.state==='saved' || (saved && find('#save-status')?.dataset.state==='error'), 'Studio not ready');
      if (!saved) return await edit();
      await reopen();
      await render('video');
      await render('wav');
      check.phase = 'complete';
      check.ok = check.done = true;
    } catch(error) {
      check.error = String(error.stack || error);
      check.status = ['#save-status','#bin-items','#audio-link-state','#toast','#dialog-body'].map(q=>find(q)?.innerText?.slice(0,230));
      check.done = true;
    }
  })();
})();
