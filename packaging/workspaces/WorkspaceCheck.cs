using System;
using System.IO;
using System.Threading.Tasks;
using Microsoft.Web.WebView2.Core;

static class WorkspaceCheck {
    static async Task Require(CoreWebView2 web,string condition) {
        for(int i=0;i<80;i++) {
            if(await web.ExecuteScriptAsync(condition)=="true")return;
            await Task.Delay(150);
        }
        throw new Exception(condition+"  "+await web.ExecuteScriptAsync("document.body.innerText.slice(-900)"));
    }
    public static void Attach(CoreWebView2 web,string name,string folder) {
        web.NavigationCompleted+=async(s,e)=>{
            try {
                await Task.Delay(1600);
                var result=await web.ExecuteScriptAsync(@"JSON.stringify({title:document.title,buttons:document.querySelectorAll('button').length,
                  body:document.body.innerText.slice(0,400),canvas:document.querySelectorAll('canvas').length})");
                using(var stream=File.Create(Path.Combine(folder,name+".png")))
                    await web.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png,stream);
                if(name=="blendstra") {
                    File.WriteAllText(Path.Combine(folder,name+".test"),result);
                    return;
                }
                await web.ExecuteScriptAsync(@"Promise.all([document.fonts.load('500 14px ""DM Sans""'),
                    document.fonts.load('700 16px ""Space Grotesk""')]).then(faces=>{
                        window.vtxFontCheck=faces.every(fonts=>fonts.length>0 && fonts.every(font=>font.status==='loaded'));
                    })");
                await Require(web,"window.vtxFontCheck===true && document.documentElement.dataset.vtx === '"+name+"' && document.fonts.check('500 14px \"DM Sans\"')");
                var appearance = await web.ExecuteScriptAsync(@"(()=>{
                    const buttons=[...document.querySelectorAll('button')].filter(b=>
                        b.getClientRects().length && !b.closest('#stage') && !b.matches('.knob,[role=slider]'));
                    const invalid=buttons.filter(b=>getComputedStyle(b).borderTopLeftRadius!=='0px'
                        || !getComputedStyle(b).fontFamily.includes('DM Sans'));
                    const pages={
                        console:['.st-head','.st-left','.st-right','.st-work'],
                        producer:['.top','.media.panel','.viewer.panel','.project-bar'],
                        workbench:['.topbar','.library.panel','.dock','.view-area'],
                        inspection:['.top','.rail','.metric'],
                        sound:['.top','.card']
                    };
                    const sample=sel=>getComputedStyle(document.querySelector(sel)).backgroundColor;
                    return {title:document.title, body:getComputedStyle(document.body).fontFamily,
                        colors:['body',...pages[document.documentElement.dataset.vtx]].map(sample),
                        studio:/Vaderland Studio/i.test(document.body.innerText), buttons:buttons.length,
                        invalid:invalid.slice(0,5).map(b=>[b.id,b.className,getComputedStyle(b).borderTopLeftRadius,
                        getComputedStyle(b).fontFamily])};
                })()");
                File.WriteAllText(Path.Combine(folder,name+".appearance.json"),appearance);
                var expected="'rgb(10, 17, 27)','rgb(12, 21, 32)',"+(name=="inspection" ?
                    "'rgb(11, 20, 32)','rgb(15, 27, 41)'" : name=="sound" ? "'rgb(16, 28, 42)'" :
                    "'rgb(16, 28, 42)','rgb(16, 28, 42)','rgb(10, 17, 27)'");
                await Require(web,"(s=>s.title.startsWith('VTX') && !s.studio && s.body.includes('DM Sans') && s.buttons>0 && !s.invalid.length && JSON.stringify(s.colors)===JSON.stringify(["+expected+"]))("+appearance+")");
                if(name=="console") {
                    await Require(web,"!!document.querySelector('#stPage option[value=\"native:Graphics\"]')");
                    await Require(web,@"(()=>{
                        const canvas=document.querySelector('#nativeCanvas');
                        if(getComputedStyle(canvas).backgroundColor!=='rgb(10, 17, 27)')return false;
                        const preset=document.querySelector('[data-preset=engineering]');
                        if(!preset)return false;
                        preset.click();
                        const changed=document.querySelector('#stage').style.getPropertyValue('--panel')==='#101c2a';
                        document.querySelector('#stUndo').click();
                        return changed;
                    })()");
                    await web.ExecuteScriptAsync(@"(()=>{
                        const pages=document.querySelector('#stPage');
                        pages.value='native:Graphics';pages.dispatchEvent(new Event('change'));
                        const id='native/graphics/quality-picker';
                        const item=[...document.querySelectorAll('.st-treeitem')].find(b=>b.dataset.stId===id);
                        if(!item)throw Error('missing layer');
                        item.click();
                        for (const [key,value] of [['x','18'],['fontSize','17'],['opacity','86']]) {
                            const field=document.querySelector('#stInspector [data-prop='+key+']');
                            if(!field||field.disabled)throw Error(key);
                            field.value=value;field.dispatchEvent(new Event('change',{bubbles:true}));
                        }
                        document.querySelector('#stUndo').click();
                        document.querySelector('#stRedo').click();
                        window.interfaceEdited=true;
                    })()");
                    await Require(web,"window.interfaceEdited===true");
                    using(var stream=File.Create(Path.Combine(folder,"interface.png")))
                        await web.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png,stream);
                    await web.ExecuteScriptAsync("document.querySelector('#vtx-send').click()");
                }
                if(name=="producer" || name=="sound") {
                    // Deliberately skip the middle block. Never announce a partial render.
                    await web.ExecuteScriptAsync(@"(()=>{
                        const id=crypto.randomUUID(), post=s=>chrome.webview.postMessage(s);
                        chrome.webview.addEventListener('message',function observe({data}){
                            if(data.audioId!==id)return;
                            window.rejectedAudio=data.ok===false;
                            chrome.webview.removeEventListener('message',observe);
                        });
                        post('audio-start:'+id+':9:'+'0'.repeat(64));
                        post('audio-block:'+id+':0:YWJj');
                        post('audio-block:'+id+':6:Z2hp');
                        post('audio-ready:'+id+':incomplete.wav');
                    })()");
                    await Require(web,"window.rejectedAudio===true");
                    if(File.Exists(Path.Combine(folder,"audio")) || File.Exists(Path.Combine(folder,"render.tmp")))
                        throw new Exception("Incomplete audio was retained");
                }
                if(name=="producer") {
                    await web.ExecuteScriptAsync(File.ReadAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"ProducerCheck.js")));
                    for(int poll=0;poll<600;poll++) {
                        if(await web.ExecuteScriptAsync("window.__vtxProducerCheck?.reload===true")=="true"){
                            web.Reload();
                            return;
                        }
                        if(await web.ExecuteScriptAsync("window.__vtxProducerCheck?.done===true")=="true")break;
                        await Task.Delay(150);
                    }
                    File.WriteAllText(Path.Combine(folder,"producer-result.json"),await web.ExecuteScriptAsync("window.__vtxProducerCheck"));
                    await Require(web,"window.__vtxProducerCheck?.ok===true");
                }
                if(name=="sound") {
                    await web.ExecuteScriptAsync(@"(async()=>{
                        const audio=new Uint8Array(441044);
                        const header=atob('UklGRsy6BgBXQVZFZm10IBAAAAABAAEARKwAAIhYAQACABAAZGF0Yai6BgA=');
                        audio.set(Array.from(header,c=>c.charCodeAt(0)));
                        const file=new Blob([audio],{type:'audio/wav'});
                        const list=new DataTransfer();
                        list.items.add(new File([file],'fixture.wav',{type:'audio/wav'}));
                        const picker=document.querySelector('#songFiles');
                        picker.files=list.files;
                        picker.dispatchEvent(new Event('change'));
                        document.querySelector('#list button').click();
                        document.querySelector('#vtx-radio').click();
                    })()");
                    await Task.Delay(500);
                }
                if(name=="workbench") await web.ExecuteScriptAsync("document.querySelector('#vtx-inspect').click()");
                if(name=="inspection") {
                    await Require(web,"!!document.querySelector('[data-assembly]')");
                    await web.ExecuteScriptAsync("document.querySelector('#vtx-snapshot').click()");
                    await Require(web,"document.querySelector('[data-flight]')?.innerText.includes('qa-flight')");
                    await web.ExecuteScriptAsync("document.querySelector('[data-flight] button').click();location.hash='engineering'");
                    await Require(web,"!!document.querySelector('[data-run]:enabled')");
                    await web.ExecuteScriptAsync("document.querySelector('[data-demo]').click();document.querySelector('[data-run]').click()");
                    await Require(web,"!!document.querySelector('[data-download-receipt]')");
                    using(var stream=File.Create(Path.Combine(folder,"receipt.png")))
                        await web.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png,stream);
                }

                await Require(web,"document.querySelectorAll('button').length>0");
                File.WriteAllText(Path.Combine(folder,name+".test"),result+"\n"+await web.ExecuteScriptAsync("document.title+' '+document.body.innerText.slice(0,245)"));
            } catch(Exception ex){File.WriteAllText(Path.Combine(folder,"qa-failure"),ex.ToString());}
        };
    }
}
