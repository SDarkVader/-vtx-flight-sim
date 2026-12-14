from vtx import live_server as server, harpie_live as harpie
from vtx.harbour_fleet import HarbourFleet
from pathlib import Path
import json,os
import sys
out=Path(sys.argv[1])
out.mkdir(parents=True,exist_ok=True)
def write(name,d):
    (out/(name+'.json')).write_text(json.dumps(d))
w=server.make_world('vaderland-33-playgrounds')
sha=server.world_fingerprint(w)
print(sha,flush=True)
write("terrain",w.public())
req=server.Mission(airframe_variant='phantom-a10d',authority='manual',environment='vaderland-33-playgrounds',departure=w.default_departure,destination=w.default_destination,phantom={'start_configuration':'road'})
a=server.phantom_live.make_aircraft(w,req)
poses=[]
for x,y,heading in [(*w.default_departure,0),(12,720,90),(20,1280,90),(22,1680,90),(-2,2240,90),(-34,2560,90),(-218,2268,90),(223.78535,-490.87951,90),(1018,-1204,90)]:
    try:
        a.spawn_on_surface(x,y,w.surface_z(x,y),heading)
        poses.append(dict(world_sha256=sha,rendering_truth=a.physical_snapshot(),xy=[x,y]))
    except ValueError as exc: print(x,y,exc)
write('positions',poses)
write('phantom',poses[0])
print(len(poses),'poses',flush=True)
defs=HarbourFleet(w).definitions
for boat in defs:
    if boat["id"] in ("ricochet-airport","ricochet-marina"):
        boat["profile"]="rc01-planing-3pt-v1" if boat["id"]=="ricochet-airport" else "rc01-hydrofoil-ski-v1"
fleet=HarbourFleet(w,vessels=defs)
for boat in fleet.public()['boats']:
    if boat['id'].startswith('ricochet-'):
        write(boat['id'],dict(world_fingerprint=sha,boat=boat,boat_model=fleet.visual_geometry(boat['id'])))
print("boats",flush=True)
r6=server.Aircraft(w,gear_variant='critical-damping-proposal',rpm=1200.,fuel_kg=10.,airframe_variant='r6',engine_power_limit_kw=300.)
r6.spawn(0,0,w.surface_z(0,0))
sys.path.insert(0, str(Path(__file__).resolve().parents[2]/'native'/'runtime'))
import harpie_visual
from harpie_mission import SurveySession, prepare_grounded
harpie_visual.install()
h=SurveySession(data_root=out/'harpie')
h.select(w,'calm',*prepare_grounded(w,'calm'))
write('actors',dict(harpie=h.view(),r6=dict(rendering_truth=r6.physical_snapshot())))
print('actors')
