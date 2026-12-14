import bpy,bmesh,sys,math,json
from pathlib import Path
from mathutils import Vector as V
from bpy_extras.object_utils import world_to_camera_view
args=sys.argv[sys.argv.index('--')+1:]
dest=Path(args[0]);pct=int(args[1])
S=bpy.context.scene
p=bpy.context.preferences.addons['cycles'].preferences
p.compute_device_type='OPTIX';p.refresh_devices()
for d in p.devices:d.use=(d.type=='OPTIX')
S.cycles.device='GPU'
S.render.resolution_percentage=pct
S.cycles.samples=5 if pct<80 else 32
S.cycles.use_denoising=True
S.render.image_settings.color_mode='RGB'
col=lambda n:next(c for c in bpy.data.collections if c.name.startswith(n+' '))
def section():
 if not bpy.data.materials.get('16 Section'):
  mat=bpy.data.materials['05 Recess'].copy();mat.name='16 Section'
 for o in list(S.objects):
  if o.type!='MESH' or not o.users_collection[0].name[:2] in ('01','02','03','04','05','06','07','08','09'):continue
  if o.name in ('Pickup shoe','Reeving'):continue
  b=bmesh.new();b.from_mesh(o.data)
  cut=bmesh.ops.bisect_plane(b,geom=list(b.verts)+list(b.edges)+list(b.faces),dist=.0001,plane_co=(-1.96,0,0),plane_no=(-1,0,0),clear_outer=True)
  if not b.faces:o.hide_render=True;b.free();continue
  edges=[e for e in cut['geom_cut'] if isinstance(e,bmesh.types.BMEdge) and e.is_valid and e.is_boundary]
  if edges and o.users_collection[0]!=col('01'):
   idx=len(o.data.materials);o.data.materials.append(bpy.data.materials['16 Section'])
   for f in bmesh.ops.holes_fill(b,edges=edges,sides=0)['faces']:f.material_index=idx
  b.to_mesh(o.data);b.free()
 for o in S.objects:
  if o.type=='FONT' and o.location.x< -1.96:o.hide_render=True
 # Show both gauges in a section, not two loads in the same frame.
 air=bpy.data.objects['Phantom'];air.animation_data_clear();air.location=(0,-16.85,10.1255)
 S.world.node_tree.nodes.get('Background').inputs[0].default_value=(1.48,1.55,1.63,1)
 S.world.node_tree.nodes.get('Background').inputs[1].default_value=1.
for mode in args[2:]:
 S.frame_set({'Ground':216,'Exit':216,'Section':179,'Plan':185}.get(mode,1))
 S.camera=bpy.data.objects['Approach' if mode=='Dusk' else ('Ground' if mode=='Exit' else mode)]
 if mode=='Section':section()
 if mode=='Section' and pct==100:
  bpy.context.preferences.filepaths.save_version=0
  bpy.ops.wm.save_as_mainfile(filepath=str(dest/'VTX-Freight-Section.blend'),compress=True)
 if mode in ('Dusk','Exit'):exec(Path(__file__).with_name('finish.py').read_text('utf-8-sig'))
 bpy.context.view_layer.update()
 pts={}
 for k,pnt in dict(deck=(0,-12,7.6),left=(-8.16,-12,7.6),right=(8.16,-12,7.6),load=(0,7.5,1.68),portal=(15.9,7.5,3),beam=(15.9,7.5,5.6),sill=(15.9,7.5,0),inner=(15.9,3.5,0),outer=(15.9,11.5,0),bridge=(0,7.5,16.15),hook=(0,-12,15.25),rise=(0,-12,9),turn=(26,5.9,0),handoff=(0,7.5,10),travel=(0,-12,10.14),point=(0,-12,8.16),well=(2,7.5,7.6),rear=(0,19,7.6),grade=(0,7.5,0),edge=(0,-21.4,7.6),front=(0,-12,7.6),stair=(12,8,10),steel=(8.5,-7.7,14.62),vault=(0,7.5,5.6),leg=(6.4,-9,0)).items():
  a=world_to_camera_view(S,S.camera,V(pnt));pts[k]=[round(a.x*2240,2),round((1-a.y)*1400,2)]
 (dest/(mode+'.json')).write_text(json.dumps(pts))
 S.render.filepath=str(dest/(mode+str(pct)+'.png'))
 bpy.ops.render.render(write_still=True)
