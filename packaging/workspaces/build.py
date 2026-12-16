"""Package the original workspaces plus the Windows child controller."""
from pathlib import Path
from producer_patch import patch_producer
import hashlib, re, shutil, subprocess, sys, zipfile

HERE=Path(__file__).resolve().parent
SDK_SHA="70bd381c5d67f97a6a80294001cde125ab5b24b6d36098ad901d8e15efd752d0"

def integrate(apps):
    """Keep the source archive intact. Apply the desktop shell only to its local copy."""
    inspection = (apps / "inspection/style.css").read_text("utf8")
    root = re.search(r":root\s*\{([^}]+)\}", inspection)
    if not root:
        raise ValueError("Missing Engineering Inspection palette")
    palette = dict(re.findall(r"--([a-z-]+):\s*(#[a-fA-F0-9]{6})\b", root[1]))
    required = "bg rail surface up border line txt muted dim accent accent-dark gold blue".split()
    declarations = "\n  ".join(f"--{key}:{palette[key]};" for key in required)
    css = (HERE / "vaderland.css").read_text("utf8").replace("/* inspection-palette */", declarations)
    extension = (HERE / "interface.js").read_text("utf8")
    for app in ("console", "workbench", "inspection", "producer", "sound"):
        folder = apps / app
        for page in folder.glob("*.html"):
            source = page.read_text("utf8")
            source = source.replace("<html", f'<html data-vtx="{app}"', 1)
            source = source.replace("</head>", "<style>" + css + "</style></head>", 1)
            if app == "console":
                # Permit bundled fonts from the offline Studio origin.
                source = source.replace("font-src 'none';", "font-src 'self';", 1)
                marker = "mount.insertBefore(stage,box);"
                if source.count(marker) != 1:
                    raise ValueError("Unexpected Studio editor revision")
                source = source.replace(marker, extension + "\n" + marker)
                # Rename only application text. Preserve map names, saved keys and project data.
                for before, after in (
                    ("Vaderland Console Studio Dev", "VTX Studio"),
                    ("Vaderland cockpit design studio", "VTX interface design studio"),
                    ("VADERLAND STUDIO<small>COCKPIT DESIGN", "VTX STUDIO<small>INTERFACE DESIGN"),
                    ("VADERLAND<small>FLIGHT &amp; PLAYGROUNDS", "VTX<small>FLIGHT &amp; PLAYGROUNDS"),
                    ("VADERLAND / ", "VTX / "),
                    ("Vaderland Studio version", "VTX Studio version"),
                    ("Vaderland Concept 03", "VTX Concept 03"),
                    ("Vaderland_Design.json", "VTX_Design.json"),
                    ("Vaderland_Cockpit_Custom.html", "VTX_Cockpit_Custom.html"),
                ):
                    if before not in source:
                        raise ValueError(f"Unexpected VTX Studio source for {before}")
                    source = source.replace(before, after)
                source = source.replace("Global cockpit theme", "Interface theme")
                source = source.replace('<button data-preset="original">Original yellow</button>',
                                        '<button data-preset="engineering">Engineering</button>'
                                        '<button data-preset="original">Road original</button>')
                source = source.replace("Object.assign(t,b.dataset.preset==='original'?",
                                        "Object.assign(t,b.dataset.preset==='engineering'?inspectionTheme():b.dataset.preset==='original'?")
                source = source.replace("Send to cockpit'", "Review in game'")
                source = source.replace("Review the layout in Cockpit transfer", "Review the layout in Design profiles")
                source = source.replace("if(el=== $('overlay')&&!state.modal)return;", "if(el.id==='nativeCanvas'||(el=== $('overlay')&&!state.modal))return;")
                source = source.replace("if(Object.keys(p).length)d.layers[id]=p", """
                    for(const [key,value] of Object.entries(obj2)){
                      if(!Object.hasOwn(props,key)&&!['__proto__','constructor','prototype'].includes(key))p[key]=value;
                    }
                    if(typeof obj2.font==='string' && obj2.font.trim() && obj2.font.length<=100)p.font=obj2.font;
                    if(Number.isFinite(obj2.native_scale_percent))p.native_scale_percent=cap(obj2.native_scale_percent,50,150);
                    if(typeof obj2.native_forward_anchor==='boolean')p.native_forward_anchor=obj2.native_forward_anchor;
                    if(typeof obj2.native_bottom_anchor==='boolean')p.native_bottom_anchor=obj2.native_bottom_anchor;
                    if(Object.keys(p).length)d.layers[id]=p""")
            elif app == "workbench":
                # Match the visible scene only. The black picking buffer encodes IDs.
                rgb = ",".join(str(c) + "/255" for c in bytes.fromhex(palette["bg"][1:]))
                source = source.replace("gl.clearColor(.055,.075,.098,1)", f"gl.clearColor({rgb},1)")
            elif app == "producer":
                source = source.replace(">VTX PRODUCER<", ">Producer Studio<")
            elif app == "sound":
                source = source.replace(">VTX Producer<", ">VTX Sound &amp; radio<")
            elif app == "inspection":
                source = source.replace(">VTX ENGINEERING<", ">Engineering<")
            if "data-vtx=" not in source or css not in source:
                raise ValueError(f"Missing desktop styles in {page.name}")
            page.write_text(source, encoding="utf8", newline="\n")

    # The vehicle-specific tab pre-fills its baseline ID. Never silently attach
    # another model's manifest to that baseline in local inspection storage.
    inspector = apps / "inspection/inspector.js"
    source = inspector.read_text("utf8")
    marker = "const vehicleId=field('vehicleId')||manifest.vehicleId||run?.identity.id;"
    if source.count(marker) != 1:
        raise ValueError("Unexpected Engineering Inspection revision form")
    guarded = """const formId = field('vehicleId');
      if (formId && manifest.vehicleId && formId !== manifest.vehicleId) {
        throw new Error('Vehicle ID differs from the manifest. For a new vehicle, use Import revision at the top of Engineering Inspection.');
      }
      const vehicleId = formId || manifest.vehicleId || run?.identity.id;"""
    inspector.write_text(source.replace(marker, guarded), encoding="utf8", newline="\n")


def build(dest, sdk, qa=False, runner=()):
    dest.mkdir(parents=True,exist_ok=True)
    if hashlib.sha256(sdk.read_bytes()).hexdigest()!=SDK_SHA:
        raise ValueError("Expected Microsoft.Web.WebView2 1.0.3179.45 nupkg")
    with zipfile.ZipFile(sdk) as z:
        for src in ("lib/net462/Microsoft.Web.WebView2.Core.dll","build/native/x64/WebView2Loader.dll","LICENSE.txt","NOTICE.txt"):
            (dest/Path(src).name).write_bytes(z.read(src))
    shutil.copyfile(HERE/"bridge.js",dest/"bridge.js")
    with zipfile.ZipFile(HERE/"workspaces.zip") as z:
        z.extractall(dest/"apps")
    integrate(dest/"apps")
    patch_producer(dest/"apps/producer")
    if qa:
        shutil.copyfile(HERE / "ProducerCheck.js", dest / "ProducerCheck.js")
    compiler=Path("C:/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe")
    def winpath(path):
        if not runner:
            return str(path)
        return "Z:" + str(path.resolve()).replace("/", "\\")
    subprocess.run([*runner,str(compiler).replace("/", "\\"),"/nologo","/target:winexe","/platform:x64","/optimize+",
                    "/r:"+winpath(dest/"Microsoft.Web.WebView2.Core.dll"),"/out:"+winpath(dest/"WorkspaceHost.exe"),
                    winpath(HERE/"WorkspaceHost.cs")]+(["/define:QA",winpath(HERE/"WorkspaceCheck.cs")] if qa else []),check=True)

if __name__=="__main__":
    build(Path(sys.argv[1]).resolve(), Path(sys.argv[2]), "--qa" in sys.argv, [v for v in sys.argv[3:] if v!="--qa"])
