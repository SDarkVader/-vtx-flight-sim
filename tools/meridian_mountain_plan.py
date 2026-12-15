"""Build a self-contained F01 mountain circuit survey from two exported worlds.

python tools/meridian_mountain_plan.py r4/world.json r5b/world.json mountain.html
The static file requires only a browser. No game import, process or write to saves.
"""
import argparse
import json
from pathlib import Path

import numpy as np


def sample(field, xy, half):
    """Piecewise planar interpolation of MuJoCo's ascending grid diagonal."""
    grid = (xy + half) * ((len(field)-1)/(2.*half))
    if np.any(grid < 0.) or np.any(grid >= len(field)-1):
        raise ValueError("Survey leaves the heightfield")
    i, j = grid.astype(int).T
    a, b = (grid-grid.astype(int)).T
    return ((1-np.maximum(a,b))*field[j,i] + np.minimum(a,b)*field[j+1,i+1]
            + np.maximum(a-b,0)*field[j,i+1] + np.maximum(b-a,0)*field[j+1,i])


def prepare(original, current):
    a, b = (np.asarray(world["heights_m"]) for world in (original,current))
    half = current["half_m"]
    if a.shape != b.shape or original["half_m"] != half or original["id"] != current["id"]:
        raise ValueError("Expected matching heightfield coordinates")
    course = current["vaderland"]["meridian_alpine"]
    points = np.array(course["points"])
    joints = np.array(course["stations_m"])
    stops = course["checkpoints"]
    length = course["length_m"]
    start = stops[0]["center"]
    lane = np.array(course["original"])
    # Measure every chord of the F01 bend and the complete exit tangent.
    # Compare the chart against the physical route before labelling any leg.
    turns = lane[1:-1,:2]
    chords = np.diff(turns,axis=0)
    angles = np.unwrap(np.arctan2(chords[:,1],chords[:,0]))
    sweep = np.mean(np.diff(angles))
    radius = np.mean(np.linalg.norm(chords,axis=1))/(2*np.sin(abs(sweep)*.5))
    if abs(radius-12.) > 1e-3 or not np.allclose(lane[[0,-1]],points[[-1,0]],rtol=0.,atol=1e-5):
        raise ValueError("F01 centreline or original radius mismatch")
    xyz = np.vstack([start,lane[1:-1],points,start])
    step = np.diff(xyz,axis=0)
    delta = np.linalg.norm(step[:,:2],axis=1)
    stations = np.r_[0.,np.cumsum(delta)]
    error = np.max(np.abs(stations[len(lane)-1:]-np.r_[joints,length]))
    if np.any(delta<=0.) or error>1.e-4:
        raise ValueError(f"Road distance differs from the survey by {error:.6f} m")
    # Retain exact chart stations after checking against independent geometry.
    stations[len(lane)-1:] = np.r_[joints,length]
    delta = np.diff(stations)
    grade = step[:,2]/delta*100.
    compass = np.degrees(np.arctan2(step[:,0],step[:,1])) % 360.
    measured = [stop["station_m"] for stop in stops]
    span = np.diff(np.r_[measured,length])
    actual = np.column_stack([np.interp(measured,stations,x) for x in xyz.T])
    if (len(stops)!=5 or np.ptp(span)>1.e-4 or
            np.max(np.abs(actual-[stop["center"] for stop in stops]))>.001):
        raise ValueError("Freight endpoints deviate from the route")

    # Check actual top faces and both panel edges. The plan is never inferred
    # from a geometric sketch of the intended road.
    solids = current["obstacles"]
    decks = sorted((o for o in solids if o.get("role")=="meridian-alpine"
                    and o["part"]=="deck"), key=lambda o:o["section"])
    if len(decks)!=len(points)-1:
        raise ValueError("Incomplete road survey")
    tops = np.array([np.asarray(o["vertices"])[4:]+o["center"] for o in decks])
    seam = np.max(np.linalg.norm(tops[:-1,[3,2]]-tops[1:,[0,1]],axis=2))
    middle = np.vstack([tops[:,[0,1]].mean(1),tops[-1,[3,2]].mean(0)])
    if seam>.001 or np.max(np.abs(middle-points))>.001:
        raise ValueError("Discontinuous physical road joints")

    source = {o["id"]:o for o in solids}
    lane_tiles = []
    for idx in range(len(lane)-1):
        o = source[f"f01-lane-{idx}"]
        top = np.asarray(o["vertices"])[[3,1,7,5]]+o["center"]
        if np.max(np.abs(top.reshape(2,2,3).mean(1)-lane[idx:idx+2])) > .001:
            raise ValueError("F01 approach alignment mismatch")
        lane_tiles.append(top)
    lane_width = np.linalg.norm(np.asarray(lane_tiles)[:,0]-np.asarray(lane_tiles)[:,1],axis=1)
    if np.ptp(lane_width)>.001 or abs(lane_width[0]-course["widths_m"][0])>.001:
        raise ValueError("Discontinuous F01 deck width")
    width = np.r_[lane_width,course["widths_m"],lane_width[0]]
    tiles = np.concatenate([tops,lane_tiles])
    seam = np.max(np.linalg.norm(tiles[:,[3,2]]-np.roll(tiles[:,[0,1]],-1,axis=0),axis=2))
    if seam>.001:
        raise ValueError(f"Open physical lap seam {seam}")

    # Root the measured abutments in the terrain and confirm that their
    # upper faces overlap the local deck bottom over the full 10 m length.
    embed = []
    for o in solids:
        if o.get("role")!="meridian-rib" or o["part"]!="abutment":
            continue
        v = np.asarray(o["vertices"])+o["center"]
        feet,heads = v[[0,1,4,5]],v[[2,3,6,7]]
        i = np.argmin(np.linalg.norm(points[:,:2]-v.mean(0)[:2],axis=1))
        direction = points[i+1,:2]-points[i-1,:2]
        direction /= np.linalg.norm(direction)
        along = joints[i] + (heads[:,:2]-points[i,:2]) @ direction
        embed.append([min(sample(b,feet[:,:2],half)-feet[:,2]),
                      min(heads[:,2]-np.interp(along,joints,points[:,2])+.80)])
    if len(embed)!=2*len(course["gaps"]) or np.min(embed)<=0.:
        raise ValueError("Unsupported valley abutment")

    # Include all original vertices and densify profile readings to at most
    # four metres. Check the road edges as well as the centre at every sample.
    j = np.repeat(np.arange(len(delta)),np.ceil(delta/4.).astype(int))
    ss = np.concatenate([np.linspace(x,y,int(np.ceil((y-x)/4.)),endpoint=False)
                         for x,y in zip(stations,stations[1:])])
    pos = xyz[j] + step[j]*((ss-stations[j])/delta[j])[:,None]
    wide = np.interp(ss,stations,width)
    up = np.radians(compass[j])
    cross = np.c_[-np.cos(up),np.sin(up)]*wide[:,None]/2
    rock = sample(a,pos[:,:2],half)
    bed = sample(b,pos[:,:2],half)
    gap = min(np.min(pos[:,2]-sample(b,pos[:,:2]+cross*v,half)) for v in (-1.,0.,1.))
    if gap<0:
        raise ValueError(f"Terrain rises {-gap:.3f} m through the road")
    roads = np.column_stack([ss,pos,wide,rock,bed,grade[j],compass[j]])
    roads = np.vstack((roads,np.r_[length,roads[0,1:]]))
    features = []
    for key,tag in (("gaps","Span"),("galleries","Gallery"),("tunnels","Bore")):
        for n,f in enumerate(course[key],1):
            x,y = f["start_m"], f["end_m"]
            if not np.allclose([x,y],joints[[f["first"],f["last"]]],rtol=0.,atol=.001):
                raise ValueError("Feature misses a deck joint")
            pick = (ss>=x)&(ss<=y)
            before = rock[pick]-pos[pick,2]
            if key=="tunnels":
                if before.min()<15.:
                    raise ValueError("Insufficient original cover")
                shape = "Round" if f["rise_m"]==f["radius_m"] else "Elliptical"
                detail = (f"{shape} · {len(f['ring_sections'])} steel rings · {f['rise_m']:.1f} m rise"
                          f" · {before.max():.0f} m peak original cover")
            elif key=="gaps":
                fall = max(pos[pick,2]-bed[pick])
                detail = f"{f['spans']} spans · {fall:.0f} m maximum drop"
            else:
                detail = ("Left" if f["side"]>0 else "Right")+" side of road"
            features.append(dict(name=f"{tag} {n}",kind=key,a=x,b=y,detail=detail))
    features.sort(key=lambda f:f["a"])

    # Preserve the native 20 m grid, with a border beyond the plotted course.
    axis = np.linspace(-half,half,len(a))
    ix,iy = [np.flatnonzero((axis>=lo-pad)&(axis<=hi+pad))
             for lo,hi,pad in zip(xyz.min(0),xyz.max(0),(760.,1400.))]
    area = np.ix_(iy,ix)
    profiles = [np.rint(field[area]*10).astype(int).tolist() for field in (a,b)]
    # Local view uses plan projections of actual contact triangles. Draw the
    # deck over them so the through-route remains legible under each roof.
    contours = []
    for o in solids:
        station = o.get("role")=="freight-copy" or o["id"].startswith("f01-")
        shelter = o.get("role")=="meridian-rib" and o["part"] in {
            "abutment","foot","post","retaining","arch","bearing","sill"}
        tunnel = o.get("role")=="meridian-alpine" and o["part"]=="wall"
        if (station or shelter or tunnel) and not o["id"].startswith("f01-lane-"):
            v = (np.asarray(o["vertices"])+o["center"])[:,:2]
            # Boundary of the projected convex solid.
            points2 = sorted(set(map(tuple,v)))
            def edge(seq):
                e=[]
                for x,y in seq:
                    while len(e)>=2:
                        (x0,y0),(x1,y1)=e[-2:]
                        if (x1-x0)*(y-y0)>(x-x0)*(y1-y0):
                            break
                        e.pop()
                    e.append((x,y))
                return e[:-1]
            outline = edge(points2)+edge(reversed(points2))
            contours.append([int(station),np.round(outline,3).tolist()])
    summary = dict(length_m=length, spacing_m=float(span.mean()), grade_percent=[grade.min(),grade.max()],
                   edge_clearance_m=gap, joint_error_m=seam, deck_count=len(decks),
                   minimum_footing_embed_m=np.min(embed,axis=0).tolist(),abutments=len(embed),
                   peak_delta_m=[(b-a).min(),(b-a).max()], terrain_nodes=int(np.count_nonzero(a!=b)),
                   profile_samples=len(roads), turn_radius_m=radius, max_station_error_m=error,
                   inbound_m=length-joints[-1],outbound_m=joints[0],
                   turn_start_m=stations[1],turn_end_m=stations[len(lane)-2],
                   turn_degrees=float((compass[len(lane)-2]-compass[0])%360))
    print(json.dumps(summary,indent=2))
    return dict(summary=summary,road=roads.round(4).tolist(),stops=stops,features=features,
                edges=tiles[:,[0,1],:2].round(4).tolist(),contours=contours,
                grid=profiles,x0=axis[ix[0]],y0=axis[iy[0]],cell=axis[1]-axis[0],
                sources=[[w["version"],w["displayed_world_sha256"]] for w in (original,current)])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("previous","revised","output"):
        parser.add_argument(name,type=Path)
    args = parser.parse_args()
    if args.output.suffix.lower()!=".html":
        parser.error("Supply an .html output")
    values = prepare(*(json.loads(x.read_bytes()) for x in (args.previous,args.revised)))
    data = json.dumps(values,allow_nan=False,separators=(",",":")).replace("<",r"\u003c")
    args.output.parent.mkdir(parents=True,exist_ok=True)
    args.output.write_text(HTML.replace("__DATA__",data),encoding="utf-8")


HTML = r'''<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Meridian • F01 mountain circuit</title>
<style>
:root{color-scheme:dark;--bg:#09141e;--panel:#0e202c;--line:#28404e;--ink:#eff7f8;--mute:#abc0cb;--cold:#61eddf;--gold:#ffd386;--blue:#8ccfff;--violet:#c7a7ff}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:14px/1.4 "Segoe UI",system-ui,sans-serif;font-variant-numeric:tabular-nums}
main{margin:auto;max-width:1640px;padding:0 4vw 28px}
header,.row,nav,.legend,footer,.measure,.key{display:flex;align-items:center;gap:14px;flex-wrap:wrap}
header{padding:20px 0 16px}.brand{transform:skew(-22deg);display:flex;gap:4px}.brand i{width:7px;height:32px;background:var(--gold)}.brand i:last-child{background:var(--cold)}
h1,h2,p,dl,dd{margin:0}h1{font-size:24px;line-height:1.2;letter-spacing:-.7px}h2{font-size:17px;letter-spacing:-.2px}
strong{font-weight:600}small,dt,.mono,.num,.badge{font:12px/1.5 Consolas,monospace;letter-spacing:.03em;color:var(--mute)}
dt,.badge{font-size:11px;letter-spacing:.11em;text-transform:uppercase}.badge{font-weight:bold;color:var(--cold)}
.measure{margin-left:auto;gap:32px}.measure strong{display:block;font-size:19px}button,select,input{font:inherit;accent-color:var(--cold)}
button,select{border:1px solid var(--line);background:#112635;color:var(--ink);border-radius:5px;padding:6px 11px;cursor:pointer}
button:hover,select:hover{border-color:var(--cold)}button:focus-visible,select:focus-visible,input:focus-visible{outline:2px solid var(--gold)}
button[aria-pressed=true]{background:#18464d;border-color:var(--cold);color:var(--ink)}
.row{justify-content:space-between}.legend{gap:16px;font-size:12px;color:#c5d7df}.legend span{display:flex;align-items:center;gap:6px}
.legend i{width:19px;border-top:3px solid var(--cold)}.legend .b{border-color:var(--violet);border-top-style:dashed}.legend .g{border-color:var(--gold)}.legend .s{border-color:var(--blue)}
.map,.plot{position:relative;overflow:hidden;border:1px solid var(--line);background:var(--panel)}
.map{border-radius:8px 8px 0 0}.map .row{padding:9px 13px;border-bottom:1px solid var(--line)}
#map{height:clamp(254px,22vw,365px)}canvas{display:block;width:100%;cursor:crosshair;touch-action:pan-y}
#surface{margin-left:auto}#caption{position:absolute;bottom:8px;left:12px;background:#081420cc;padding:3px 8px;font:11px Consolas,monospace;pointer-events:none}
nav{gap:0;border:1px solid var(--line);border-top:0;display:grid;grid-template-columns:repeat(5,1fr)}
nav button{border:0;border-right:1px solid var(--line);border-radius:0;text-align:left;padding:10px 15px}nav .mono{display:block}
nav button[aria-pressed=true]{box-shadow:inset 0 2px var(--cold)}
.readout{display:grid;grid-template-columns:1.6fr repeat(5,1fr);padding:15px 12px;gap:12px;align-items:center}
dd{font-size:18px;white-space:nowrap}#section{color:var(--cold)}.readout div:first-child dd{font-weight:600}
.plot{border-radius:8px}.plot .row{padding:10px 14px}.plot .legend{gap:14px}.plot .legend .old{border-color:#96a9ba}.plot .legend .bed{border-color:#6f99b1;border-top-style:dashed}
#profile{height:227px}#distance{width:100%;margin:0}#chain{min-width:90px;color:var(--ink)}
.scrub{display:flex;align-items:center;gap:16px;padding:9px 16px;background:#132b39}.scrub select{max-width:42%}
#info{color:var(--mute);padding:10px 0;font-size:13px;min-height:38px}
.note{display:grid;grid-template-columns:1fr 1fr;gap:28px;border-top:1px solid var(--line);padding:14px 0}
.note p,footer{font-size:13px;color:var(--mute)}.note strong{display:block;margin-bottom:4px;color:var(--ink)}
.note .warn{color:var(--gold)}footer{border-top:1px solid var(--line);padding-top:12px;overflow-wrap:anywhere}
summary{cursor:pointer}details{min-width:0;width:100%}#hash{white-space:pre-wrap;overflow-wrap:anywhere;font:12px/1.8 Consolas,monospace}
@media(max-width:860px){.measure{width:100%;margin:0;gap:18px}.measure strong{font-size:16px}.readout{grid-template-columns:repeat(3,1fr)}.note{grid-template-columns:1fr;gap:15px}#surface{margin:0}.map .row{gap:9px}.legend{gap:8px}nav button{padding:9px 5px;text-align:center}nav .mono{font-size:10px}.scrub{flex-wrap:wrap;gap:8px}.scrub select{max-width:none;width:100%}.scrub input{order:3}.plot .row{gap:6px}.readout dd{font-size:16px}.readout{padding:12px 3px}#map{height:220px}}
@media(max-width:480px){main{padding:0 12px 15px}.measure{display:grid;grid-template-columns:1fr 1fr;gap:7px}.legend{font-size:11px}dt{font-size:10px}.readout{grid-template-columns:1.25fr 1fr 1fr}.readout dd{font-size:14px}h1{font-size:21px}.map .row{padding:8px}#caption{font-size:10px}nav .mono{font-size:9px}}
</style></head>
<body><main>
<header><span class="brand" aria-hidden="true"><i></i><i></i></span>
<div><div class="badge">VTX &nbsp; / &nbsp; Vaderland · Meridian</div><h1>F01 mountain circuit</h1></div>
<div class="measure" id="metrics"></div></header>
<section class="map" aria-label="Overhead plan">
<div class="row"><div class="legend"><span><i></i>Open road</span><span><i class="b"></i>Bore</span><span><i class="g"></i>Valley span</span><span><i class="s"></i>Gallery</span></div>
<select id="surface" aria-label="Terrain layer"><option value="1">Graded terrain</option><option value="0">Original mountainside</option><option value="2">Cut and fill</option></select>
<button id="zoom" aria-pressed="false">Local view</button></div>
<canvas id="map" aria-label="North-up plan of the clockwise circuit. Select the nearest road by clicking, or use the distance control."></canvas>
<div id="caption"></div></section>
<nav id="stops" aria-label="Go to checkpoint"></nav>
<dl class="readout">
<div><dt>Section</dt><dd id="section"></dd></div><div><dt>Bearing</dt><dd id="bearing"></dd></div>
<div><dt>Road level</dt><dd id="level"></dd></div><div><dt>Grade</dt><dd id="grade"></dd></div>
<div><dt>Deck width</dt><dd id="width"></dd></div><div><dt>Ground below</dt><dd id="drop"></dd></div>
</dl>
<section class="plot"><div class="row"><h2>Longitudinal profile</h2>
<div class="legend"><span><i></i>Road</span><span><i class="old"></i>Original ground</span><span><i class="bed"></i>Graded ground</span></div></div>
<canvas id="profile" aria-label="Road and ground heights in metres with signed grade along the full lap."></canvas>
<div class="scrub"><label class="mono" for="distance" id="chain"></label><input type="range" step=".1" min="0" id="distance" aria-label="Distance from F01 in metres">
<select id="jump" aria-label="Inspect a feature"><option value="">Inspect a feature…</option></select></div></section>
<div class="row" id="info"><span id="detail"></span><span id="coords" class="mono"></span></div>
<div class="note"><p><strong class="warn">Brake before F01</strong><span id="turnNote"></span> Slow on the return straight before entering the hall.</p>
<p><strong>Reading the survey</strong>The lap runs clockwise. Select a point and use Local view to inspect the actual deck edges. Bearings run clockwise from north. Heightfields exclude steelwork, tunnel roofs and the suspended deck. Grade follows horizontal distance.</p></div>
<footer><details><summary>Survey sources and geometry checks</summary><div id="hash"></div></details></footer>
</main><script>
"use strict";
const D=__DATA__, R=D.road, S=D.summary, L=S.length_m, $=id=>document.getElementById(id);
const colors={road:"#61eddf",tunnels:"#c7a7ff",galleries:"#8ccfff",gaps:"#ffd386"};
const km=m=>(m/1000).toFixed(3), bearing=a=>a.toFixed(1).padStart(5,"0")+"°", signed=n=>(n>0?"+":"")+n.toFixed(2)+"%";
const tag=i=>i?"CP "+String(i).padStart(2,"0"):"F01";
let station=0, local=false, mapSize, profileSize, mapFrame, surfaces={};
const selects=D.stops.map((x,i)=>{
 const b=document.createElement("button"); b.append(tag(i)); const k=document.createElement("span");
 k.className="mono";k.textContent=km(x.station_m)+" km";b.append(k);b.onclick=()=>seek(x.station_m);$("stops").append(b);return b;
});
const bore=D.features.filter(f=>f.kind==="tunnels").reduce((v,f)=>v+f.b-f.a,0);
for(const [name,value] of [["Lap",km(L)+" km"],["Checkpoint interval",km(S.spacing_m)+" km"],["In tunnel",km(bore)+" km"],["Steepest grades",S.grade_percent.slice().reverse().map(signed).join(" / ")]]){
 const part=document.createElement("div"), label=document.createElement("small"), number=document.createElement("strong");
 label.textContent=name;number.textContent=value;part.append(label,number);$("metrics").append(part);
}
const corner=(S.turn_start_m+S.turn_end_m)/2;
const radius=S.turn_radius_m.toFixed(0)+" m";
$("turnNote").textContent="The "+R[0][4]+" m underpass leads into a "+S.turn_degrees.toFixed(0)+"° right turn with a "+radius+" radius, just "+S.turn_start_m.toFixed(0)+" m beyond the checkpoint centre.";
const events=[["F01 · right turn",corner],...D.features.map(f=>[f.name+" · "+Math.round(f.b-f.a)+" m",(f.a+f.b)/2]),["F01 · final approach",L-120]];
for(const [name,at] of events)$("jump").add(new Option(name,String(at)));
$("hash").textContent=D.sources.map(x=>x.join("   ")).join("\n")+"\n"+S.deck_count+" new deck sections · "+S.terrain_nodes+" altered terrain nodes · "+S.profile_samples+" profile stations\nMinimum sampled road height above the terrain at centre and edges "+S.edge_clearance_m.toFixed(2)+" m. Maximum joint mismatch below 1 mm.\n"+S.abutments+" abutments · minimum footing embedment "+S.minimum_footing_embed_m[0].toFixed(2)+" m · minimum deck overlap "+S.minimum_footing_embed_m[1].toFixed(2)+" m.";
$("distance").max=L;
function at(s){
 let lo=0, hi=R.length-1;
 while(hi-lo>1){const mid=(lo+hi)>>1;if(R[mid][0]>s)hi=mid;else lo=mid}
 const a=R[lo],b=R[hi],f=(s-a[0])/(b[0]-a[0]);
 return a.map((v,i)=>i>=7?v:v+f*(b[i]-v));
}
function feature(s){return D.features.find(f=>f.a<=s&&s<f.b)}
function fit(id){
 const c=$(id),w=c.clientWidth,h=c.clientHeight,d=Math.min(devicePixelRatio||1,2);
 c.width=w*d;c.height=h*d;const g=c.getContext("2d");g.scale(d,d);g.font="12px Consolas, monospace";g.lineJoin="round";g.lineCap="round";
 return {g,w,h};
}
function path(g,p,stroke,width=1,dash=[]){
 g.beginPath();p.forEach(([x,y],i)=>i?g.lineTo(x,y):g.moveTo(x,y));
 g.strokeStyle=stroke;g.lineWidth=width;g.setLineDash(dash);g.stroke();g.setLineDash([]);
}
function label(g,text,x,y,color="#e6f5fa",align="center"){
 g.textAlign=align;g.fillStyle=color;g.lineWidth=4;g.strokeStyle="#081720";g.strokeText(text,x,y);g.fillText(text,x,y);
}
// Terrain normals and contour intervals come from the source grids. The map
// keeps equal horizontal scales. Only the elevation profile exaggerates relief.
function relief(layer){
 if(surfaces[layer])return surfaces[layer];
 const tile=document.createElement("canvas"), grid=D.grid[+layer===0?0:1], k=4;
 const H=tile.height=(grid.length-1)*k,W=tile.width=(grid[0].length-1)*k;
 const ctx=tile.getContext("2d"),image=ctx.createImageData(W,H),data=image.data;
 for(let y=0;y<H;y++){
   const u=(H-y-.5)/k,j=Math.floor(u),b=u-j;
   for(let x=0;x<W;x++){
     const v=(x+.5)/k,i=Math.floor(v),a=v-i;
     const A=grid[j][i],B=grid[j][i+1],C=grid[j+1][i],E=grid[j+1][i+1];
     const dx=(a>b?B-A:E-C)/(D.cell*10),dy=(a>b?E-B:C-A)/(D.cell*10);
     const z=A/10+D.cell*(a*dx+b*dy);
     const sun=(dx*.61-dy*.47+.64)/Math.sqrt(1+dx*dx+dy*dy);
     const light=Math.max(.30,.73+.51*sun);
     const h=Math.max(0,Math.min(1,(z-100)/820));
     let red=13+62*h,green=34+67*h,blue=46+66*h;
     if(+layer===2){
       const old=D.grid[0], A0=old[j][i],E0=old[j+1][i+1];
       const original=((1-Math.max(a,b))*A0+Math.min(a,b)*E0+Math.max(a-b,0)*old[j][i+1]+Math.max(b-a,0)*old[j+1][i])/10;
       const delta=z-original,alpha=Math.min(1,Math.abs(delta)/110);
       red+=alpha*(delta<0?120:25);green+=alpha*(delta<0?34:105);blue+=alpha*(delta<0?30:106);
     }
     const c=Math.abs((z+25)%50-25)<Math.min(2,.5+Math.hypot(dx,dy))?10:0,p=(y*W+x)*4;
     data[p]=red*light+c;data[p+1]=green*light+c;data[p+2]=blue*light+c;data[p+3]=255;
   }
 }
 ctx.putImageData(image,0,0);surfaces[layer]=tile;return tile;
}
function circle(g,x,y,r,fill,stroke,line=2){
 g.beginPath();g.arc(x,y,r,0,2*Math.PI);g.fillStyle=fill;g.fill();
 if(stroke){g.lineWidth=line;g.strokeStyle=stroke;g.stroke()}
}
function drawMap(){
 const {w,h,g}=mapSize,row=at(station);
 const k=local?Math.min(w/225,h/165):Math.min(w/8000,(h-88)/990);
 const cx=local?row[1]:215,cy=local?row[2]:5960;
 const X=x=>w*.5+(x-cx)*k,Y=y=>h*.5+(cy-y)*k,xy=r=>[X(r[1]),Y(r[2])];
 const layer=$("surface").value, img=relief(layer), m=k*D.cell/4;
 g.fillStyle="#0e202c";g.fillRect(0,0,w,h);
 g.drawImage(img,X(D.x0),Y(D.y0)-img.height*m,img.width*m,img.height*m);
 const tick=local?50:1000;
 for(let x=Math.ceil((cx-w/2/k)/tick)*tick;x<cx+w/2/k;x+=tick)
   path(g,[[X(x),0],[X(x),h]],"#d9f8ff18");
 for(let y=Math.ceil((cy-h/2/k)/tick)*tick;y<cy+h/2/k;y+=tick)
   path(g,[[0,Y(y)],[w,Y(y)]],"#d9f8ff18");
 const sky=R.map(xy), back=local?row[4]*k:3;
 mapFrame={sky,k};
 if(!local){
 path(g,sky,"#041018",back+5);
 path(g,sky,colors.road,back);
 for(const f of D.features){
    const line=R.filter(r=>r[0]>=f.a-.0001&&r[0]<=f.b+.0001).map(xy);
    path(g,line,"#0d1724",back+3);
    path(g,line,colors[f.kind],back+1,f.kind==="tunnels"?[7,4]:[]);
    if(w>900){
      const [x,y]=xy(at((f.a+f.b)/2));
      label(g,f.name,x+(f.name==="Gallery 1"?24:0),y+(y<h/2?-18:27),colors[f.kind]);
    }
 }
 }else{
    function fill(vertices,colour,outline){
       g.beginPath();vertices.forEach(([a,b],i)=>i?g.lineTo(X(a),Y(b)):g.moveTo(X(a),Y(b)));
       g.closePath();g.fillStyle=colour;g.fill();g.strokeStyle=outline;g.lineWidth=1;g.stroke();
    }
    for(const [station,v] of D.contours){
       const [x,y]=v[0];
       if(Math.abs(cx-x)<w/k/2+70&&Math.abs(cy-y)<h/k/2+70)
          fill(v,station?"#afcbe223":"#83b1cd42",station?"#d1ebff8c":"#a3d6e783");
    }
    for(let i=0;i<D.edges.length;i++){
       const [a,b]=D.edges[i],[d,c]=D.edges[(i+1)%D.edges.length];
       if(Math.abs(cx-a[0])>w/k/2+90||Math.abs(cy-a[1])>h/k/2+90)continue;
       fill([a,b,c,d],"#0e2833","#0e2833");
    }
    const colour=colors[feature(station)?.kind]||colors.road;
    for(let i=0;i<2;i++){
       const line=D.edges.map(v=>[X(v[i][0]),Y(v[i][1])]);
       path(g,[...line,line[0]],colour,1.6);
    }
    path(g,sky,"#abc0cb",1,[5,6]);
    if(station<100||station>L-110){
      const bend=R.filter(r=>r[0]>=S.turn_start_m-.001&&r[0]<=S.turn_end_m+.001).map(xy);
      path(g,bend,colors.gaps,3);const [x,y]=xy(at(corner));
      label(g,"R "+radius,x+17,y,colors.gaps,"left");
    }
 }
 for(let s=local?0:430;s<L;s+=local?39:920){
   const r=at(s),[x,y]=xy(r);
   if(x<0||x>w||y<0||y>h)continue;
   g.save();g.translate(x,y);g.rotate(r[8]*Math.PI/180);
   path(g,[[-4,3],[0,-3],[4,3]],"#04121d",5);path(g,[[-4,3],[0,-3],[4,3]],"#fff",2);g.restore();
 }
 for(const [i,stop] of D.stops.entries()){
   const [x,y]=xy(at(stop.station_m)),off=i===1||i===2?-1:1;
   if(x<0||x>w||y<0||y>h)continue;
   const col=i===0?colors.gaps:"#e7f4f7";
   circle(g,x,y,w<560?4:6,"#081924",col,2.5);
   const dy=local?34:Math.min(38,Math.max(19,off===1?h-y-29:y-18));
   const tx=local?x+37:i===0&&w>610?x-21:x,ty=y+dy*off;
   path(g,[[x,y+8*off],[tx,ty-8*off]],col,1);
   g.font="bold 12px Consolas, monospace";label(g,tag(i),tx,ty+4,col);g.font="12px Consolas, monospace";
 }
 const [x,y]=xy(row);
 circle(g,x,y,10,"#ffce6e2b","#ffcf80",1.5);circle(g,x,y,4,"#ffd386","#03111a",1.5);
 label(g,"N",w-26,21);
 path(g,[[w-31,39],[w-26,27],[w-21,39],[w-26,36],[w-31,39]],"#eff7fa",1.5);
 const scale=local?25:w<600?1000:500;
 const x2=w-16,x1=x2-scale*k;
 path(g,[[x1,h-18],[x1,h-13],[x2,h-13],[x2,h-18]],"#bdd0d9",1.5);
 label(g,scale+" m",(x1+x2)/2,h-22);
 $("caption").textContent=layer==="2"?"Coral cut   /   Teal fill":local?"Deck edges   /   Structural footprints":"Contours 50 m   /   North up";
}
function drawProfile(){
 const {w,h,g}=profileSize,margin=48,end=w-40,low=h-91,mid=h-54;
 const x=s=>margin+s/L*(end-margin),y=z=>low-(z-100)/600*(low-17);
 profileSize.seek=xp=>L*(xp-margin)/(end-margin);
 g.clearRect(0,0,w,h);
 for(const f of D.features){
   const a=x(f.a),span=x(f.b)-a;
   g.fillStyle=colors[f.kind]+"12";g.fillRect(a,9,span,mid+22);
   g.fillStyle=colors[f.kind];g.fillRect(a,8,span,3);
 }
 for(const z of [200,400,600]){
   path(g,[[margin,y(z)],[end,y(z)]],"#3a5260");label(g,z+" m",margin-6,y(z)+4,"#b5c9d1","right");
 }
 const line=i=>R.map(r=>[x(r[0]),y(r[i])]);
 const terrain=line(5);
 g.beginPath();g.moveTo(margin,low);terrain.forEach(([xx,yy])=>g.lineTo(xx,yy));g.lineTo(end,low);
 g.fillStyle="#88acbd19";g.fill();path(g,terrain,"#96a9ba",1.8);
 path(g,line(6),"#6f99b1",1.5,[4,4]);
 path(g,line(3),"#071a23",4);path(g,line(3),colors.road,2);
 for(const q of [0,-8,8]){
   path(g,[[margin,mid-2.4*q],[end,mid-2.4*q]],q?"#314753":"#64808c");
   label(g,(q>0?"+":"")+q+"%",margin-6,mid-2.4*q+4,"#b5c9d1","right");
 }
 path(g,R.map(r=>[x(r[0]),mid-2.4*r[7]]),"#ffd386",1.8);
 for(const [i,s] of [...D.stops.map(t=>t.station_m),L].entries()){
   const xx=x(s);path(g,[[xx,15],[xx,h-25]],"#a6bdcc64",1,[2,4]);
   label(g,w>570?km(s)+" km":tag(i%5),xx,h-8,"#d4e1e7");
   circle(g,xx,y(at(s)[3]),3,"#e1fbf7","#122634");
 }
 const mark=x(station),v=at(station);
 path(g,[[mark,4],[mark,h-26]],"#ffdd96",1.4);
 circle(g,mark,y(v[3]),4.5,"#ffcf80","#07151f");
 circle(g,mark,mid-2.4*v[7],3.5,"#ffcf80","#07151f");
}
function seek(s){
 station=Math.max(0,Math.min(L,s)); const r=at(station), f=feature(station);
 const near=station>=L-S.inbound_m||station<S.outbound_m;
 let name=near?"F01":f?f.name:r[5]>r[3]+.5?"Open cut":"Open road";
 const index=D.stops.findIndex(t=>Math.abs(t.station_m-station)<19);
 if(index>=0)name=tag(index);
 $("section").textContent=name;
 $("bearing").textContent=bearing(r[8]);$("grade").textContent=signed(r[7]);
 $("level").textContent=r[3].toFixed(1)+" m";$("width").textContent=r[4].toFixed(1)+" m";
 $("drop").textContent=(r[3]-r[6]).toFixed(2)+" m";
 $("chain").textContent=km(station)+" km"; $("distance").value=station;
 $("coords").textContent="E "+r[1].toFixed(1)+"   N "+r[2].toFixed(1)+" m";
 const delta=r[6]-r[5],change=Math.abs(delta)<.01?"Unchanged heightfield":(delta<0?"Cut ":"Fill ")+Math.abs(delta).toFixed(1)+" m at centre";
 $("detail").textContent=near||station>L-190?"Brake for F01 · right turn · "+radius+" radius":f?f.name+" · "+Math.round(f.b-f.a)+" m · "+f.detail+" · "+Math.round(f.b-station)+" m to exit":change+" · "+Math.round((D.stops.find(t=>t.station_m>station+.05)?.station_m??L)-station)+" m to next checkpoint";
 selects.forEach((b,i)=>b.setAttribute("aria-pressed",index===i||(i===0&&near)));
 const choice=events.find(e=>Math.abs(e[1]-station)<.05);
 $("jump").value=choice?String(choice[1]):"";
 drawMap();drawProfile();
}
$("surface").onchange=drawMap;
$("zoom").onclick=()=>{local=!local;$("zoom").setAttribute("aria-pressed",local);$("zoom").textContent=local?"Full lap":"Local view";drawMap()};
$("distance").oninput=e=>seek(+e.target.value);
$("jump").onchange=e=>{if(e.target.value!=="")seek(+e.target.value)};
$("map").onclick=e=>{
 const x=e.offsetX,y=e.offsetY;let best=Infinity,nearest=0;
 mapFrame.sky.forEach(([u,v],i)=>{const d=(x-u)**2+(y-v)**2;if(d<best){best=d;nearest=R[i][0]}});
 for(const t of D.stops)if(Math.abs(t.station_m-nearest)*mapFrame.k<7)nearest=t.station_m;
 seek(nearest);
};
$("profile").onpointerdown=e=>seek(profileSize.seek(e.offsetX));
$("profile").onpointermove=e=>{if(e.buttons&1)seek(profileSize.seek(e.offsetX))};
function resize(){mapSize=fit("map");profileSize=fit("profile");seek(station)}
window.addEventListener("resize",resize);resize();
</script></body></html>'''

if __name__ == "__main__":
    main()
