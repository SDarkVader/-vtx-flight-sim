"""Bake the R01 contact envelope and the original OVB fixed-pose collision boxes.
Run from the repository root with the pinned simulation Python.
"""
from pathlib import Path
import itertools, math, sys, json
import numpy as np
import mujoco as mj

ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / "native/runtime"
sys.path[:0] = [str(ROOT / "src"), str(RUNTIME)]
from proving_access import _hull

ORIGIN = np.array([-3340., 5760., 224.614691])
ANGLE = 1.40144952123068
c, s = math.cos(ANGLE), math.sin(ANGLE)
ROT = np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])
solids, loads = [], []


def box(name, center, half, deck=False):
    solids.append(dict(id=name, kind="box", center=np.round(center, 8).tolist(),
                       half=np.round(half, 8).tolist(), landable=bool(deck), color="#445566"))


def hull(name, points, deck=False):
    shape = _hull(name, np.asarray(points), deck)
    shape.update(id=name, role="station")
    solids.append(shape)


def local(x,y,z):
    return ORIGIN + ROT @ [x,y,z]


def slab(name, poly, low, high, deck=False):
    hull("f01-"+name, [local(x,y,z) for x,y in poly for z in [low,high]], deck)


def rect(name,x0,x1,y0,y1,low,high,deck=False):
    slab(name, [(x0,y0),(x1,y0),(x1,y1),(x0,y1)], low,high,deck)


def cargo(site, title, support, i, point, yaw):
    code = f"C{i:02}"
    loads.append(dict(id=site+"-"+code, code=code, site=title, support=support,
                      enu_m=np.round(point,7).tolist(), yaw_rad=yaw))


# R01 nose.py circular corners. Keep the transfer shaft open through the table.
nose = [(-10.6,-5), (10.6,-5)]
for side in [1,-1]:
    for a in np.linspace(0,math.pi/2,10)[::side]:
        nose.append((side*(3.6+7*math.cos(a)), -14.4-7*math.sin(a)))
slab("nose", nose,6.92,7.6,True)
slab("throat",[(-10.6,-5),(10.6,-5),(14.8,.8),(14.8,5.5),(-14.8,5.5),(-14.8,.8)],6.92,7.6,True)
rect("back",-14.8,14.8,9.5,20,6.92,7.6,True)
rect("retaining",-15.68,15.68,11.5,12.66,-.315,6.835)
rect("return",-9.9,9.9,17.25,18.16,7.6,18)
rect("dispatch",-14.4,-10.1,-2.6,11.,7.6,11.8)
for side in [-1,1]:
    def span(tag,a,b,*args):
        rect(tag+str(side),a*side,b*side,*args)
    x = side*6.4
    for name,half,profile in [
        ("socket",.78,[(-12.4,-11.4),(-8.25,-11.4),(-6.2,4.8),(-11.5,4.8)]),
        ("brace",.64,[(-17.9,6.23),(-11,-5.75),(-10.38,-2.1),(-15.1,6.23)]),
        ("return",.58,[(-8.7,-4.3),(-7.4,-5.9),(-1,6.4),(-3,6.4)])]:
        hull(f"f01-{name}-{side}", [local(x+dx,y,z) for dx in (-half,half) for y,z in profile])
    for j,(a,b) in enumerate([(-1.9,-.76),(.68,1.9)]):
        hull(f"f01-mast-{side}-{j}", [local(side*9.47+dx,y,z) for dx in (-.44,.44)
                                    for y,z in [(a,15.24),(b,15.24),(1.28,21.95),(.54,21.95)]])
    span("spine",6.06,6.74,-19,3.35,5.87,6.91)
    span("wing",14.42,15.12,.34,3.5,-4.85,6.96)
    span("flank",2,14.8,5.5,9.5,6.92,7.6,True)
    span("pier",1.68,14.94,2.2,3.5,-.69,6.89)
    span("lintel",14.5,15.85,2.2,12.8,5.6,6.94)
    span("beam",8.16,8.84,-13.95,16.1,14.04,15.3)
    span("bay",9.5,10.1,1.5,17.8,7.6,16.5)
    hull("f01-pylon"+str(side),[local(x*side,y,z) for x in (7.91,9.09)
         for y,z in [(-4.55,7.6),(-2.4,7.6),(-.2,13.96),(-1.25,13.96)]])
    for i,(u,v,za,zb) in enumerate([(0,7.25,19.73,18.95),(7.25,10.32,18.95,16.1)]):
        hull(f"f01-roof{side}-{i}",[local(x*side,y,z-h) for x,z in [(u,za),(v,zb)]
                                 for y in [1.42,18.56] for h in (0,.33)])
for j,y in enumerate([-18,-14,-10,-6,-2,2]):
    w=7.35 if j==0 else 10.
    rect(f"truss-{j}",-w,w,y-.215,y+.215,6.005,6.895)
rect("bridge",-8.76,8.76,6.52,8.48,15.52,16.44)
for j,y in enumerate([5.42,9.58]):
    rect(f"lip-{j}",-2.2,2.2,y-.08,y+.08,7.6,7.79)
# Through road follows the authored 12 m radius bend, with independent kerbs.
def lane(t,offset):
    a = min(max((t-20)/12,0),math.pi/6)
    b = max(0,t-20-2*math.pi)
    return (min(t,20)+(12+offset)*math.sin(a)+b*math.cos(a),
            -4.5+(12+offset)*math.cos(a)-b*math.sin(a))
stations = [-51,*np.linspace(20,20+2*math.pi,10),51]
for i,(a,b) in enumerate(zip(stations,stations[1:])):
    for name,l,r,lo,hi in [('lane',-4,4,-.34,0),('left',-4.255,-4.005,-.125,.425),('right',4.005,4.255,-.125,.425)]:
        slab(f"{name}-{i}",[lane(t,w) for t,w in [(a,l),(a,r),(b,r),(b,l)]],lo,hi,hi==0)
for i,(x,y) in enumerate([(-6,-14),(-6,-9),(6,-14),(6,-9),(0,-17),(0,-12)],1):
    cargo("f01","F01 freight deck","f01-nose",i,local(x,y,7.6),ANGLE)

model=mj.MjModel.from_xml_path(str(ROOT/"assets/vtx_ovb/ovb_architecture.xml"))
data=mj.MjData(model)
mj.mj_forward(model,data)
for site,xyz in [("west",[-6700,-1460,110.1]),("east",[4600,-2940,118.6])]:
    origin=np.array(xyz)
    key="outer-"+site+"-"
    box(key+"apron",origin-[0,0,.1],[60,50,.1],True)
    for j in range(model.ngeom):
        kind=model.geom_type[j]
        if kind==mj.mjtGeom.mjGEOM_PLANE:
            continue
        name=key+str(j)
        p=origin+data.geom_xpos[j]
        h=model.geom_size[j]
        mat=data.geom_xmat[j].reshape(3,3)
        if kind==mj.mjtGeom.mjGEOM_SPHERE:
            # Inscribed contact hull of the geodesic dome.
            pts=[p+h[0]*np.array([math.sin(a)*math.cos(b),math.sin(a)*math.sin(b),math.cos(a)])
                 for a in np.linspace(0,math.pi,9) for b in np.arange(16)*math.pi/8]
            hull(name,np.unique(np.round(pts,6),axis=0))
        elif kind==mj.mjtGeom.mjGEOM_BOX:
            if np.allclose(mat,np.eye(3)):
                box(name,p,h,h[0]>2 and h[1]>2)
            else:
                hull(name,[p+mat@(h*v) for v in itertools.product([-1,1],repeat=3)])
        else:
            raise ValueError(name)
    for i,(x,y) in enumerate([(-26,-37),(-21,-41),(-16,-37),(18,-39),(23,-36),(28,-41)],1):
        cargo(site,"Outer "+site+" apron",key+"apron",i,origin+[x,y,0],.13*(i%3-1))
(RUNTIME/"station_contacts.json").write_text(json.dumps(solids,separators=(",",":"))+"\n")
manifest=RUNTIME/"ovb_sites.json"
doc=json.loads(manifest.read_bytes())
doc["sites"]=[s for s in doc["sites"] if s["id"].split("-")[0] not in ("east","west","f01")]+loads
manifest.write_text(json.dumps({k:v for k,v in doc.items() if k!="sites"},indent=2)[:-2]+',\n  "sites": [\n'
                    + ',\n'.join('    '+json.dumps(site) for site in doc["sites"])+'\n  ]\n}\n')
print(len(solids),len(doc["sites"]))
