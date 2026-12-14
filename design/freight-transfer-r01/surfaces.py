"""Extract the evaluated meshes once. Godot consumes this same triangle buffer
for both visual and contact surfaces. Blender Z up maps to Godot Y up."""
import bpy,sys,json,struct
from pathlib import Path
from mathutils import Vector
import numpy as np
dst=Path(sys.argv[-1])
dg=bpy.context.evaluated_depsgraph_get()
pieces=[]
with (dst/'surfaces.bin').open('wb') as stream:
 for ob in bpy.context.scene.objects:
  if ob.type!='MESH' or ob.users_collection[0].name[:2] not in ('01','02','03','04','05','06','07','08','09'):continue
  o=ob.evaluated_get(dg);m=o.to_mesh();m.calc_loop_triangles()
  vs=np.zeros(len(m.vertices)*3,np.float32);m.vertices.foreach_get('co',vs)
  vs=vs.reshape((-1,3))[:,[0,2,1]].copy();vs[:,2]*=-1
  ix=np.zeros(len(m.loop_triangles)*3,np.int32);m.loop_triangles.foreach_get('vertices',ix)
  ix=ix.reshape((-1,3))[:,[0,2,1]]
  ids=np.zeros(len(ix),np.int32);m.loop_triangles.foreach_get('material_index',ids)
  parts=[]
  for i,mat in enumerate(m.materials):
   a=vs[ix[ids==i]]
   if not len(a):continue
   normal=np.cross(a[:,2]-a[:,0],a[:,1]-a[:,0]);length=np.linalg.norm(normal,axis=1)
   good=length>1e-8
   arr=a[good].copy()
   parts.append(dict(material=mat.name,albedo=list(mat.diffuse_color),triangles=len(arr)))
   stream.write(arr.tobytes())
   stream.write(np.repeat((normal[good]/length[good,None]),3,axis=0).tobytes())
  pieces.append(dict(label=ob.name,group=ob.users_collection[0].name,contact=bool(ob.get('depot_static',False)) and not ob.name.startswith('Bridge |'),parts=parts))
  o.to_mesh_clear()
(dst/'surfaces.json').write_text(json.dumps(pieces,indent=2))
print(sum(p['triangles'] for o in pieces for p in o['parts']),'evaluated visible triangles')
