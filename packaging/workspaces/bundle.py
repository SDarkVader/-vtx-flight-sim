from pathlib import Path
import sys
import zipfile

console, producer, workbench, inspection = map(Path, sys.argv[1:])
dirs = dict(console=console, producer=producer, workbench=workbench,
            inspection=inspection, sound=console / 'sound-radio')
with zipfile.ZipFile(Path(__file__).with_name('workspaces.zip'),'w',zipfile.ZIP_DEFLATED) as z:
    for name,base in dirs.items():
        assert (base/'index.html').exists()
        for f in sorted(base.rglob('*')):
            if not f.is_file() or name=='console' and f.parent!=base:continue
            data=f.read_bytes()
            if name=='console':
                data=data.replace(b"$('stSave').onclick=()=>",b"""const cockpitSend=document.createElement('button');cockpitSend.id='vtx-send';cockpitSend.textContent='Send to cockpit';$('stSave').before(cockpitSend);cockpitSend.onclick=()=>{chrome.webview.postMessage('layout:'+snapshot());message('Review the layout in Cockpit transfer before applying.')};$('stSave').onclick=()=>""",1)
                assert b'vtx-send' in data
            if name=='producer':
                data=data.replace(b'/classic?',b'/classic.html?').replace(b'const directLimit = 32 *',b'const directLimit = 2048 *')
            if name=='producer' and f.name=='production-export.mjs':
                assert b'row(download, button(' in data
                data=data.replace(b'row(download, button(',b"""row(download, ...(key==='wav'?[button('Send to cockpit radio',()=>window.vtxRadio(blob,name,report))]:[]), button(""")
            if name=='sound' and f.name=='index.html':
                assert b"$('songFiles').onchange" in data
                data=data.replace(b"$('songFiles').onchange",b"""const sendRadio=el('button',{textContent:'Send to cockpit radio'});sendRadio.id='vtx-radio';sendRadio.onclick=()=>{const f=songs[current]?.file;window.vtxRadio(f,f?.name,say)};$('songFiles').parentElement.after(sendRadio);
$('songFiles').onchange""")
            z.writestr(name+'/'+f.relative_to(base).as_posix(),data)
