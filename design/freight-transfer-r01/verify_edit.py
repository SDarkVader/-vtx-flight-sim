"""Re-open saved scenes and check actual travel positions without simulator I/O."""
import bpy, math,sys,json
from mathutils import Vector as V
from pathlib import Path
d=Path(sys.argv[-1])
output={}
for name in ('VTX-Freight','VTX-Freight-Dusk','VTX-Freight-Section'):
 bpy.ops.wm.open_mainfile(filepath=str(d/(name+'.blend')))
 S=bpy.context.scene
 missing=[str(x) for x in bpy.utils.blend_paths(absolute=True,packed=False) if x and not Path(x).exists()]
 assert not missing,missing
 print('PACKED',name,S.camera.name,S.frame_current)
 if name.endswith('Section'):
  assert S.camera.name=='Section'
  continue
 air=bpy.data.objects['Phantom']
 cargo=bpy.data.objects['C06 | 200 kg • pose guide']
 truck=next(o for o in S.objects if o.name.startswith('Flatbed envelope'))
 shoe=bpy.data.objects['Pickup shoe']
 def dims(root):
  corners=[o.matrix_world@v.co for o in [root]+list(root.children_recursive) if o.type=='MESH' for v in o.data.vertices]
  return [max(p[i] for p in corners)-min(p[i] for p in corners) for i in range(3)]
 S.frame_set(1)
 readings={'Phantom':dims(air),'C06':dims(cargo),'flatbed':dims(truck)}
 for n,expected in zip(readings,[(4.858,5.08918,1.6815),(.8,.6,.5132),(8.06,3.4,2.92)]):
  assert math.dist(readings[n],expected)<.002,(n,readings)
 for f in range(-60,296):
  S.frame_set(f)
  p=cargo.matrix_world.translation
  if f<=12:assert (air.matrix_world.translation-p-V((0,0,2.5255))).length<1e-4
  if 80<=f<=191:assert (shoe.matrix_world.translation-p-V((0,0,.5132))).length<1e-4
  if f>=185:assert (truck.matrix_world@V((0,7.5,1.15))-p).length<.002
  if f==295:assert p.x>34
 output[name]=readings
 print('VERIFIED',name,readings)
(d/'timeline.json').write_text(json.dumps(output,indent=2))
