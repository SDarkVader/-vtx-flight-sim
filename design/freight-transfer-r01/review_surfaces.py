"""Emit R01's posed, evaluated surface arrays for both Godot probes and native review.
Run with --python after freight.py, with the same output folder. No profile IO.
"""
import sys, json, hashlib
from pathlib import Path
import bpy
import numpy as np
from mathutils import Vector as V

dest = Path(sys.argv[sys.argv.index('--')+1])
S = bpy.context.scene
col = lambda n: next(c for c in bpy.data.collections if c.name.startswith(n+' '))
mode, pct = 'Dusk', 100
finish = Path(__file__).with_name('finish.py')
exec(compile(finish.read_text(encoding='utf-8-sig'), str(finish), 'exec'))
# Fixed design study position. The load, truck and aircraft are not simulator actors.
S.frame_set(1)
dg = bpy.context.evaluated_depsgraph_get()
pieces = []
with (dest/'surfaces.bin').open('wb') as stream:
    for ob in list(S.objects):
        if ob.type not in ('MESH','FONT') or not ob.users_collection:
            continue
        group = ob.users_collection[0].name
        if group[:2] not in ('01','02','03','04','05','06','07','08','09','12'):
            continue
        o = ob.evaluated_get(dg)
        m = o.to_mesh()
        m.transform(o.matrix_world)
        # Split sharp folds but keep a continuous optical normal over rolled sheet.
        if group[:2] in ('03','05','08','09') and '--formed' in sys.argv:
            m.set_sharp_from_angle(angle=0.42)
            for poly in m.polygons:
                poly.use_smooth = True
        m.calc_loop_triangles()
        def array_of(source, prop, dtype, dims):
            data = np.empty(len(source)*dims, dtype=dtype)
            source.foreach_get(prop, data)
            return data.reshape(-1,dims)
        def y_up(a):
            result = a[:,[0,2,1]].copy()
            result[:,2] *= -1
            return result
        vs = y_up(array_of(m.vertices,'co',np.float32,3))
        ns = y_up(array_of(m.corner_normals,'vector',np.float32,3))
        ids = array_of(m.loop_triangles,'material_index',np.int32,1).ravel()
        ix = array_of(m.loop_triangles,'vertices',np.int32,3)[:,[0,2,1]]
        loops = array_of(m.loop_triangles,'loops',np.int32,3)[:,[0,2,1]]
        parts = []
        for i, mat in enumerate(m.materials):
            a = vs[ix[ids==i]]
            if not len(a):
                continue
            normal = np.cross(a[:,2]-a[:,0],a[:,1]-a[:,0])
            good = np.linalg.norm(normal,axis=1)>1e-8
            arr = a[good].copy()
            if not len(arr):
                continue
            n = ns[loops[ids==i][good]]
            assert np.isfinite(arr).all() and np.isfinite(n).all()
            parts.append(dict(material=mat.name,albedo=list(mat.diffuse_color),triangles=len(arr)))
            stream.write(arr.tobytes())
            stream.write(n.tobytes())
        if parts:
            pieces.append(dict(label=ob.name,group=group,contact=bool(ob.get('depot_static',False)) and not ob.name.startswith('Bridge |'),parts=parts))
        o.to_mesh_clear()
(dest/'surfaces.json').write_text(json.dumps(pieces,indent=2),encoding='utf8')
print('R01 evaluated', sum(p['triangles'] for item in pieces for p in item['parts']),hashlib.sha256((dest/'surfaces.bin').read_bytes()).hexdigest())
