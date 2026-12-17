import sys
from pathlib import Path
game=Path(sys.argv[1])/"game"
sys.path[:0]=[str(Path.cwd()/"native/runtime"),str(game),str(game/"src")]
from meridian_grade import make_meridian_world
from meridian_vehicles import Vehicle,SPAWNS
world=make_meridian_world()
k="nevaldi-nv001"
v=Vehicle(game,world,k)
from meridian_vehicles import _command
import json
views=[]
def put(**patch):
    v.held=_command(v,{"command":patch})
def fold():
    return v.snapshot()["meridian_vehicle"]["telemetry"]["stand_rad"]
def start():
    v.place(*SPAWNS[k])
    v.run_id="offline"
    v.data.qvel[3]=.02
    for _ in range(8): v.advance(100)
    assert abs(fold())<.04 and v.held["stand_deployed"]
start()
views.append(v.snapshot())
put(power=.001, yaw=.1)
v.advance(100)
assert abs(fold())<.04
put(stand_deployed=False)
v.advance(120)
assert fold()>1.5
views.append(v.snapshot())
Path(sys.argv[2]).write_text(json.dumps(views,allow_nan=False))
put(power=0,brake=1,yaw=0)
v.advance(50)
assert fold()>1.5
put(stand_deployed=True)
v.advance(140)
for _ in range(12): v.advance(100)
print("deploy",fold(),v.data.body("chassis").xmat[8],flush=True)
assert v.data.body("chassis").xmat[8]>.99
feet={v.model.geom("stand_foot_1").id,v.model.geom("stand_foot_-1").id}
assert any(feet.intersection(c.geom) for c in v.data.contact)
put(stand_deployed=False,brake=0,power=.001)
for _ in range(20):v.advance(100)
print("low drive chassis up",v.data.body("chassis").xmat[8],flush=True)
assert v.data.body("chassis").xmat[8]<.5 and not v.held["stand_deployed"]
start()
put(mode=True,lift=1)
v.advance(120)
assert abs(fold())<.04
put(stand_deployed=False)
v.advance(120)
assert fold()>1.5
print("PASS manual parking, release, unsupported fall and lift")
