// Embedded child rendering surface owned by the game HWND. No separate browser windows.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;

sealed class WorkspaceHost : ApplicationContext {
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr mode);
    readonly IntPtr parent;
    readonly uint owner;
    readonly string inbox;
    readonly string root = AppDomain.CurrentDomain.BaseDirectory;
    readonly Dictionary<string,CoreWebView2Controller> tabs = new Dictionary<string,CoreWebView2Controller>();
    readonly Timer timer = new Timer {Interval = 40};
    CoreWebView2Environment env;
    string project;
    string source, transferId, expectedHash;
    long remaining;
    void RejectAudio() {
        if(transferId == null)return;
        string name=source, id=transferId;
        source=transferId=expectedHash=null;
        remaining=0;
        try {File.Delete(FileAt("render.tmp"));} catch(IOException) {}
        if(tabs.ContainsKey(name))
            tabs[name].CoreWebView2.PostWebMessageAsJson("{\"audioId\":\""+id+"\",\"ok\":false}");
    }
    void Audio(string app,string msg) {
        string file=FileAt("render.tmp");
        try {
            var parts=msg.Split(new[]{':'},4);
            Guid guid;
            if(parts.Length<3 || !Guid.TryParseExact(parts[1],"D",out guid))return;
            string id=guid.ToString();
            if(parts[0]=="audio-start") {
                RejectAudio();
                long size;
                if(parts.Length!=4 || !long.TryParse(parts[2],out size) || size<=0 || size>134217728 || parts[3].Length!=64)return;
                using(File.Create(file)){}
                remaining=size;
                source=app;
                expectedHash=parts[3];
                transferId=id;
                return;
            }
            if(source!=app || id!=transferId)return;
            if(parts[0]=="audio-block" && parts.Length==4 && parts[3].Length<=349528) {
                var bytes=Convert.FromBase64String(parts[3]);
                long offset;
                if(!long.TryParse(parts[2],out offset) || offset!=new FileInfo(file).Length || bytes.Length>remaining) {
                    RejectAudio(); return;
                }
                using(var stream=File.Open(file,FileMode.Append))stream.Write(bytes,0,bytes.Length);
                remaining-=bytes.Length;
            } else if(parts[0]=="audio-ready" && remaining==0 && parts[2].Length<=150) {
                var name=Path.GetFileName(parts[2]);
                var ext=Path.GetExtension(name).ToLowerInvariant();
                if(ext!=".wav" && ext!=".ogg" && ext!=".mp3"){RejectAudio();return;}
                using(var hash=System.Security.Cryptography.SHA256.Create())
                using(var stream=File.OpenRead(file)) {
                    string actual=BitConverter.ToString(hash.ComputeHash(stream)).Replace("-","").ToLowerInvariant();
                    if(actual!=expectedHash) throw new InvalidDataException("Audio checksum mismatch");
                }
                File.Move(file,FileAt(id+ext));
                Send("audio",app+"\n"+id+"\n"+name);
                source=transferId=expectedHash=null;
            } else RejectAudio();
        } catch(Exception){RejectAudio();}
    }
    readonly HashSet<string> failed = new HashSet<string>();
    void Fail(string name,string message) {
        if(Array.IndexOf(names,name)<0)return;
        failed.Add(name);
        if(name=="inspection")inspectionReady=false;
        if(tabs.ContainsKey(name)) {
            try { tabs[name].IsVisible=false; } catch(InvalidOperationException) {} catch(COMException) {}
        }
        Send("status-"+name,message+" Select the tab again to retry.");
    }
    void Monitor(CoreWebView2 web,string name) {
        web.ProcessFailed+=(s,e)=>{
            if(e.ProcessFailedKind==CoreWebView2ProcessFailedKind.RenderProcessExited ||
               e.ProcessFailedKind==CoreWebView2ProcessFailedKind.BrowserProcessExited) {
                if(e.ProcessFailedKind==CoreWebView2ProcessFailedKind.BrowserProcessExited && name!="blendstra")env=null;
                Fail(name,name+" stopped responding.");
            }
        };
        web.NavigationCompleted+=(s,e)=>{
            if(!tabs.ContainsKey(name) || tabs[name].CoreWebView2!=web)return;
            if(!e.IsSuccess) {
                if(e.WebErrorStatus!=CoreWebView2WebErrorStatus.OperationCanceled)
                    Fail(name,name+" could not load. "+e.WebErrorStatus);
                return;
            }
            failed.Remove(name);
            Send("status-"+name,"ready");
            if(name=="inspection"){ inspectionReady=true; DeliverProject(); }
        };
    }
    bool inspectionReady;
    void DeliverProject() {
        if(inspectionReady && project!=null && active=="inspection") {
            tabs["inspection"].CoreWebView2.PostWebMessageAsJson("{\"project\":"+project+"}");
            project=null;
        }
    }
    string active = "", state = "";
    bool busy;
    readonly string[] names = {"console","workbench","producer","inspection","sound","blendstra"};
    string FileAt(string name) { return Path.Combine(inbox,name); }
    static string Origin(string name) { return "https://" + name + ".vaderland.invalid/"; }

    [STAThread] static void Main(string[] args) {
        if (args.Length != 3) return;
        SetProcessDpiAwarenessContext(new IntPtr(-4));
        Application.EnableVisualStyles();
        Application.Run(new WorkspaceHost(args));
    }
    WorkspaceHost(string[] args) {
        parent = new IntPtr(long.Parse(args[0]));
        owner = uint.Parse(args[1]);
        inbox = args[2];
        timer.Tick += Tick;
        timer.Start();
    }
    void Send(string name,string value) {
        var file = FileAt(name);
        var temp = file + ".writing";
        File.WriteAllText(temp,value);
        if (File.Exists(file)) File.Replace(temp,file,null);
        else File.Move(temp,file);
    }
    async void Tick(object sender,EventArgs args) {
        if (busy) return;
        uint pid;
        if (GetWindowThreadProcessId(parent,out pid)==0 || pid!=owner || !Directory.Exists(inbox) || File.Exists(FileAt("quit"))) {
            timer.Stop();
            foreach (var tab in tabs.Values) {
                try {tab.Close();} catch(InvalidOperationException) {} catch(COMException) {}
            }
            ExitThread();
            return;
        }
        busy=true;
        string next="";
        try {
            next=File.ReadAllText(FileAt("view"));
            if(File.Exists(FileAt("retry"))) {
                var retry=File.ReadAllText(FileAt("retry"));
                File.Delete(FileAt("retry"));
                if(failed.Contains(retry))state="";
            }
            if(next!=state && next.EndsWith("\n")) {
                var data=next.Trim().Split(' ');
                var name=data[0];
                if(name!=active) {
                    RejectAudio();
                    foreach(var pair in tabs) {
                        if(failed.Contains(pair.Key))continue;
                        try {pair.Value.IsVisible=false;pair.Value.IsMutedSafe(true);}
                        catch(Exception){Fail(pair.Key,pair.Key+" could not be suspended.");}
                    }
                    active=name;
                }
                if(Array.IndexOf(names,name)>=0 && data.Length==5) {
                    if(failed.Remove(name) && tabs.ContainsKey(name)) {
                        var stale=tabs[name];
                        tabs.Remove(name);
                        try {stale.Close();} catch(InvalidOperationException) {} catch(COMException) {}
                    }
                    if(!tabs.ContainsKey(name)) await Open(name);
                    // An async controller may finish after a tab switch or return to flight.
                    if(next!=File.ReadAllText(FileAt("view"))) {state="";return;}
                    var tab=tabs[name];
                    tab.Bounds=new Rectangle(int.Parse(data[1]),int.Parse(data[2]),int.Parse(data[3]),int.Parse(data[4]));
                    tab.ShouldDetectMonitorScaleChanges=false;
                    tab.RasterizationScale=Math.Max(1.0,Math.Min(1.5,tab.Bounds.Width/1350.0));
                    tab.NotifyParentWindowPositionChanged();
                    DeliverProject();
                    tab.IsVisible=true;
                    tab.IsMutedSafe(false);
                }
                state=next;
            }
            if(File.Exists(FileAt("audio-result"))) {
                var ack=File.ReadAllText(FileAt("audio-result")).Split('\n');
                File.Delete(FileAt("audio-result"));
                if(ack.Length==2 && (ack[0]=="producer" || ack[0]=="sound") && tabs.ContainsKey(ack[0]))
                    tabs[ack[0]].CoreWebView2.PostWebMessageAsJson(ack[1]);
            }
            if(File.Exists(FileAt("interface")) && tabs.ContainsKey("console")) {
                var catalog=File.ReadAllText(FileAt("interface"));
                tabs["console"].CoreWebView2.PostWebMessageAsJson(catalog);
                File.Delete(FileAt("interface"));
            }
            if(File.Exists(FileAt("result")) && tabs.ContainsKey("inspection")) {
                var result=File.ReadAllText(FileAt("result"));
                File.Delete(FileAt("result"));
                tabs["inspection"].CoreWebView2.PostWebMessageAsJson(result);
            }
        } catch(IOException) { /* Retry while Godot replaces the state file. */ }
        catch(Exception ex) { Fail(active,ex.Message); state=next; }
        finally { busy=false; }
    }
    // The owner's Engineering project link, opened only on explicit selection.
    // This controller has its own profile and cannot use the local game bridge.
    async Task OpenOnline() {
        var isolated=await CoreWebView2Environment.CreateAsync(null,Path.Combine(Path.GetDirectoryName(inbox),"Blendstra"),null);
        var tab=await isolated.CreateCoreWebView2ControllerAsync(parent);
        tab.IsVisible=false;
        var web=tab.CoreWebView2;
        web.Settings.IsWebMessageEnabled=false;
        web.Settings.AreHostObjectsAllowed=false;
        web.Settings.AreDevToolsEnabled=false;
        web.Settings.AreBrowserAcceleratorKeysEnabled=false;
        web.Settings.IsStatusBarEnabled=false;
        web.NavigationStarting+=(s,e)=>{
            Uri uri;
            if(!Uri.TryCreate(e.Uri,UriKind.Absolute,out uri) || uri.Scheme!="https" ||
                !(uri.Host=="blendstra.com" || uri.Host.EndsWith(".blendstra.com",StringComparison.OrdinalIgnoreCase))) e.Cancel=true;
        };
        web.NewWindowRequested+=(s,e)=>{e.Handled=true;};
        web.PermissionRequested+=(s,e)=>{e.State=CoreWebView2PermissionState.Deny;};
        Monitor(web,"blendstra");
#if QA
        WorkspaceCheck.Attach(web,"blendstra",inbox);
#endif
        tabs.Add("blendstra",tab);
        web.Navigate("https://blendstra.com/studio?workspace=wsp_816786f2f8ced68922a0d7b529616880cf8b6f22&project=5d318cff-e230-4d36-857d-09d135fc901d&version=ef8dca10-fa09-4786-bca8-a58ddd62d764");
    }
    async Task Open(string name) {
        if(name=="blendstra") {await OpenOnline();return;}
#if QA
        // Exercise recovery with a single synthetic failure before loading Sound.
        if(name=="sound" && File.Exists(FileAt("qa-open-fault"))) {
            File.Delete(FileAt("qa-open-fault"));
            throw new InvalidOperationException("Test open interrupted.");
        }
#endif
        var path=Path.Combine(root,"apps",name);
        if(!File.Exists(Path.Combine(path,"index.html"))) throw new InvalidOperationException("Missing workspace: "+name);
        if(env==null) env=await CoreWebView2Environment.CreateAsync(null,Path.Combine(Path.GetDirectoryName(inbox),"WebView"),null);
        var tab=await env.CreateCoreWebView2ControllerAsync(parent);
        tab.DefaultBackgroundColor=Color.FromArgb(10,17,27);
        tab.IsVisible=false;
        var web=tab.CoreWebView2;
        web.Settings.AreDevToolsEnabled=false;
        web.Settings.AreDefaultContextMenusEnabled=false;
        web.Settings.AreBrowserAcceleratorKeysEnabled=false;
        web.Settings.IsStatusBarEnabled=false;
        web.Settings.AreHostObjectsAllowed=false;
        web.SetVirtualHostNameToFolderMapping(new Uri(Origin(name)).Host,path,CoreWebView2HostResourceAccessKind.Deny);
        web.NavigationStarting+=(s,e)=>{ if(!e.Uri.StartsWith(Origin(name),StringComparison.OrdinalIgnoreCase)) e.Cancel=true; };
        web.NewWindowRequested+=(s,e)=>{ e.Handled=true; };
        web.PermissionRequested+=(s,e)=>{
            // A user-initiated recording still needs the runtime's permission prompt.
            if(name!="producer" || !e.IsUserInitiated || e.PermissionKind!=CoreWebView2PermissionKind.Microphone)
                e.State=CoreWebView2PermissionState.Deny;
        };
        web.AddWebResourceRequestedFilter("*",CoreWebView2WebResourceContext.All);
        web.WebResourceRequested+=(s,e)=>{
            var url=new Uri(e.Request.Uri);
            if((url.Scheme=="https" || url.Scheme=="http") && !e.Request.Uri.StartsWith(Origin(name)))
                e.Response=env.CreateWebResourceResponse(null,403,"Offline","");
        };
        web.WebMessageReceived+=(s,e)=>{
            if(!e.Source.StartsWith(Origin(name)) || active!=name) return;
            string msg;
            try{msg=e.TryGetWebMessageAsString();} catch(ArgumentException){return;}
            if(String.IsNullOrEmpty(msg))return;
            if((name=="producer" || name=="sound") && msg.StartsWith("audio-")) Audio(name,msg);
            if(name=="workbench" && msg.StartsWith("project:") && msg.Length<2000008) {
                project=msg.Substring(8);
                Send("switch","inspection");
            }
            if(name=="inspection" && msg=="snapshot") Send("snapshot","read");
            if(name=="console" && msg=="catalog") Send("catalog","read");
            if(name=="console" && msg.StartsWith("layout:") && msg.Length<=2000007) Send("layout",msg.Substring(7));
            if(name=="inspection" && msg.StartsWith("bench:") && msg.Length<=65579) Send("assembly",msg.Substring(6));
            if(msg.StartsWith("switch:") && Array.IndexOf(names,msg.Substring(7))>=0 && (msg!="switch:blendstra" || name=="inspection")) Send("switch",msg.Substring(7));
        };
        Monitor(web,name);
        await web.AddScriptToExecuteOnDocumentCreatedAsync(File.ReadAllText(Path.Combine(root,"bridge.js")));
#if QA
        WorkspaceCheck.Attach(web,name,inbox);
#endif
        tabs.Add(name,tab);
        web.Navigate(Origin(name)+"index.html");
    }
}
static class Volume {
    public static void IsMutedSafe(this CoreWebView2Controller c,bool muted) { c.CoreWebView2.IsMuted=muted; }
}
