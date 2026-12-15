"""Run from the repo root with src on PYTHONPATH. Synthetic hover cases using the December 6 and 8 input intervals, not whole-flight replays. Output is revision, imposed altitude, prior input, applied collective, vertical speed and crash state one second after zero."""
import subprocess,types,sys,mujoco
from vtx.phantom import plant
from vtx.world import TestWorld
m=types.ModuleType('vtx.phantom.baseline')
m.__package__='vtx.phantom'
sys.modules[m.__name__]=m
exec(subprocess.check_output(['git','show','f1b315236dea1125d3dee55f9a0ab7dc315fb853:src/vtx/phantom/controls.py']),m.__dict__)
out=[]
for name,cls in [('original',m.FlightControl),('candidate',plant.FlightControl)]:
 for z,prev,n in [(750.025,.2,79),(542.164,.63,84)]:
  w=TestWorld()
  a=plant.PhantomAircraft(w,'phantom-a10d',start_configuration='vtol')
  a.fcc=cls(a.P,a.fan,0)
  a.spawn(0,0,w.surface_z(0,0))
  for i in range(400):a.step()
  a.set_command(dict(collective=.84))
  for i in range(1400):a.step()
  a.data.qpos[2]=z
  mujoco.mj_forward(a.model,a.data)
  a.set_command(dict(airbrake='on'))
  for i in range(2100):a.step()
  a.set_command(dict(collective=prev))
  for i in range(n):a.step()
  a.set_command(dict(collective=0.))
  for i in range(400):a.step()
  row=(name,z,prev,a.fcc.last['collective_applied'],float(a.data.qvel[2]),a.crashed)
  print(row,flush=True);out.append(row)
assert all(not crash and (coll == 0 and vz < -7 if name == 'original' else coll > .4 and -2 < vz < 0) for name, _, _, coll, vz, crash in out)
