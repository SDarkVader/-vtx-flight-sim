"""Adapt the extracted Producer copy without changing the archived original."""


RETURN_CLIP = "Object.assign(clip,settings,{radioClipId:id,radioSignature:signature});"
LINKED_AUDIO = """
        // A returned edit replaces its source in the mix. Keep existing mute choices
        // on repeat transfers and leave the source available for Use source audio.
        if (settings.audioSourceClipId) {
          const paired = next.clips.find(c=>c.audioSourceClipId===settings.audioSourceClipId);
          const source = next.clips.find(c=>c.id===settings.audioSourceClipId);
          const video = next.tracks.find(t=>t.id===source.trackId);
          if (paired) clip.audioMuted = Boolean(paired.audioMuted);
          else {
            clip.audioMuted = Boolean(source.audioMuted || source.muted || video?.audioMuted || video?.muted);
            source.audioMuted = true;
          }
        }"""

MEDIA_STATE = """const missingInProject = () => project.mediaIds.some(id=>!assets.has(id));
const pendingInProject = () => missingInProject() || project.mediaIds.some(id=>pending.has(id));
function mediaStatus() {
  if (missingInProject()) status('error','Relink missing media');
  else if (project.mediaIds.some(id=>pending.get(id)?.error)) status('error','Retry failed media');
  else status('working',pendingInProject()?'Saving media…':'Saving…');
}"""

MISSING_ROWS = """
  // Assets too large for the temporary store can leave a durable draft ID without
  // a file. Never invent media or attach another file with a matching name.
  if (!shared) for (const id of bin) {
    if (assets.has(id)) continue;
    const original=local.get('import:'+id);
    const name=original?.name || project.clips.find(c=>c.assetId===id)?.sourceName || id;
    const item=el('div','asset');
    item.dataset.kind='missing';
    const main=el('div','asset-main');
    main.append(el('strong',null,name),el('small',null,'Missing media'));
    const owner=project.id;
    const relink=button('Relink',()=>{
      const picker=Object.assign(el('input'),{type:'file'});
      picker.onchange=async()=>{
        const file=picker.files[0];
        if (!file || owner!==project.id || !projectBin().has(id) || assets.has(id) || imports) return;
        if (!file.size || file.size>maxMediaUploadSize ||
            (original && (file.size!==original.size || guessType(file)!==original.type))) {
          note('Choose the original file with the same format and size.');return;
        }
        imports=true;
        try {
          const replacement=await stage(file,0,id);
          markDirty();
          if (await upload(replacement) && replacement.kind==='video') void syncProjectVideoAudio([id]);
        } finally {
          imports=false;
          render();
          if (!pendingInProject()) void save();
        }
      };
      picker.click();
    });
    const actions=el('div','asset-actions');
    actions.append(relink,button('Remove',()=>removeBin({id})));
    item.append(el('span','asset-type','!'),main,actions);
    list.append(item);
  }
"""

STREAM_FAILURE = """    source.fail = (error) => {
      if (error?.name === 'AbortError' || sources.get(clip.id) !== source || source.failed) return;
      source.failed = true;
      if (clip.kind === 'audio' || clip.asset?.hasAudio === true || clip.asset?.audioId || clip.asset?.audioUrl) {
        onError?.('Could not stream audio from ' + (clip.asset?.name || 'this file') + '.');
      }
    };
    element.addEventListener('error', source.fail);"""


def patch_producer(folder):
    # Keep internal source tags, storage keys and hosted app assets unchanged.
    updates = {
        "radio-video.mjs": {RETURN_CLIP: RETURN_CLIP + LINKED_AUDIO},
        "media-engine.mjs": {
            """    element.addEventListener('error', () => {
      if (sources.get(clip.id) !== source || source.failed) return;
      source.failed = true;
      if (clip.kind === 'audio' || clip.asset?.hasAudio === true) {
        onError?.('Could not stream audio from ' + (clip.asset?.name || 'this file') + '.');
      }
    });""": STREAM_FAILURE,
            """    }, (error) => {
      if (error?.name !== 'AbortError') source.failed = true;
    }).finally(() => {""": """    }, source.fail).finally(() => {""",
        },
        "editor.mjs": {
            "const pendingInProject = () => project.mediaIds.some(id=>pending.has(id));": MEDIA_STATE,
            "if (!conflict) status('working',pendingInProject()?'Saving media…':'Saving…');":
                "if (!conflict) mediaStatus();",
            """  if (!dirty && (!force || version)) return true;
  if (pendingInProject()) {status('working','Saving media…');if(force) note('Wait for media uploads or retry failed items in the bin.');return false;}""":
                """  if (pendingInProject()) {
    mediaStatus();
    if (force) note('Wait for uploads or retry, relink or remove missing media in the bin.');
    return false;
  }
  if (!dirty && (!force || version)) return true;""",
            "status('saved',version?'Saved to cloud':'New project');":
                "if (pendingInProject()) mediaStatus(); else status('saved',version?'Saved locally':'New project');",
            "async function stage(file,duration) {": "async function stage(file,duration,id=uuid()) {",
            "const item={id:uuid(),name:file.name,kind,type,url,file,size:file.size,group:'studio',source:'local',":
                "const item={id,name:file.name,kind,type,url,file,size:file.size,group:'studio',source:'local',",
            "pending.set(item.id,item);assets.set(item.id,item);":
                "local.set('import:'+item.id,{name:item.name,size:item.size,type:item.type});\n  pending.set(item.id,item);assets.set(item.id,item);",
            "await dropPending(item.id);": "local.remove('import:'+item.id);\n    await dropPending(item.id);",
            "item.error=error.message;note(item.name": "item.error=error.message;mediaStatus();note(item.name",
            "setBusy:busy=>{exportBusy=busy;renderTransport();}":
                "setBusy:busy=>{exportBusy=busy;if (busy) error='';renderTransport();}",
            "modify(data=>{removeFromBin(data,asset.id);},{history:false});":
                "if (modify(data=>{removeFromBin(data,asset.id);},{history:false})) local.remove('import:'+asset.id);",
            "if (!matches.length) list.append": MISSING_ROWS + "  if (!matches.length && !list.childNodes.length) list.append",
            "await Promise.allSettled([refreshAssets().catch(error=>note(error.message)),refreshProjects(),":
                "await refreshAssets().catch(error=>note(error.message));\nawait Promise.allSettled([refreshProjects(),",
            "Saved to cloud": "Saved locally",
            "Open cloud revision": "Open saved revision",
            "Another device saved this project": "A newer revision exists in this profile",
            "That Classic session has no cloud save.": "That Classic session has no local save.",
            "Open the private Studio and sign in to sync.": "Unable to read the local studio profile.",
            "Cloud request failed.": "Local storage request failed.",
        },
        "classic-sync.js": {
            "cloud audio files": "local audio files",
            "'Synced' : 'Sync status'": "'Saved locally' : 'Save status'",
            "Another device saved a newer project": "This profile has a newer revision",
            "Sign in to sync your project": "Cannot access this local project",
            "Project is available on this device while sync reconnects": "Cannot read this local project",
            "Sign in to open your media library": "Cannot access the local media library",
            "Cloud library unavailable.": "Local library unavailable.",
            "saved on this device and waiting for cloud sync": "pending in this profile",
            "open the cloud project": "open the saved project",
        },
        "classic.html": {
            "Checking sync": "Checking storage",
            "Open cloud project": "Open saved project",
            "Save this device's project": "Save current edits",
        },
    }
    for name, labels in updates.items():
        path = folder / name
        source = path.read_bytes().replace(b"\r\n", b"\n")
        for before, after in labels.items():
            if before.encode() not in source:
                raise ValueError(f"Unexpected Producer revision in {name} ({before})")
            source = source.replace(before.encode(), after.encode())
        path.write_bytes(source)
