# One material study. No geometry is generated here.
from mathutils import Euler
from math import pi
world=Path(__file__).resolve().parents[2]/'native'/'world'
def maps(name,idx=0):
 path=world/('surface_textures' if idx==0 else 'facade_textures')/name
 img=bpy.data.images.load(str(path),check_existing=True)
 img.pack()
 return img
def paint(number,color,metal=.19,rough=.39,emission=None,watts=0,texture='',scale=4):
 m=next(mat for mat in bpy.data.materials if mat.name.startswith('%02d '%number))
 m.diffuse_color=(*color,1)
 nt=m.node_tree;nodes=nt.nodes;links=nt.links
 bs=nodes.get('Principled BSDF')
 bs.inputs['Base Color'].default_value=m.diffuse_color
 bs.inputs['Metallic'].default_value=metal;bs.inputs['Roughness'].default_value=rough
 if emission:
  bs.inputs['Emission Color'].default_value=(*emission,1);bs.inputs['Emission Strength'].default_value=watts
 if not texture:return
 def node(kind,x,y):
  n=nodes.new('ShaderNode'+kind);n.location=(x,y);return n
 tc=node('TexCoord',-1110,100)
 mult=node('VectorMath',-890,100);mult.operation='SCALE';mult.inputs[3].default_value=1/scale
 links.new(tc.outputs['Object'],mult.inputs[0])
 tex=node('TexImage',-670,120)
 tex.image=maps(texture,int(texture in ('airfield-service-alloy-base.webp','slate-base.webp','meridian-lounge.webp','meridian-offices.webp','meridian-metal.webp','meridian-shops.webp')))
 tex.projection='BOX';tex.projection_blend=.25
 links.new(mult.outputs[0],tex.inputs['Vector'])
 mix=node('MixRGB',-330,150);mix.blend_type='MULTIPLY'
 mix.inputs[0].default_value=.79
 mix.inputs[1].default_value=(*[v*2.05 for v in color],1)
 links.new(tex.outputs['Color'],mix.inputs[2]);links.new(mix.outputs[0],bs.inputs['Base Color'])
 bump=node('Bump',-210,-80);bump.inputs['Strength'].default_value=.4
 bump.inputs['Distance'].default_value=.025 if number not in (6,7) else .38
 links.new(tex.outputs['Color'],bump.inputs['Height']);links.new(bump.outputs[0],bs.inputs['Normal'])
 variation=node('MapRange',-430,-250)
 variation.inputs['To Min'].default_value=rough-.085
 variation.inputs['To Max'].default_value=rough+.24
 links.new(tex.outputs['Color'],variation.inputs[0]);links.new(variation.outputs[0],bs.inputs['Roughness'])
 if number==5:
  links.new(tex.outputs['Color'],bs.inputs['Emission Color'])
  bs.inputs['Emission Strength'].default_value=1.65
slate='slate-base.webp';alloy='airfield-service-alloy-base.webp'
paint(1,(.244,.255,.296),.23,.49,texture=slate,scale=3.7)
paint(2,(.49,.529,.585),.58,.33,texture=alloy,scale=2.6)
paint(3,(.31,.36,.45),.61,.33,texture='meridian-metal.webp',scale=2.3)
paint(4,(.056,.072,.109),.58,.32,texture=alloy)
paint(5,(.055,.073,.125),.45,.19,texture='meridian-offices.webp',scale=23)
paint(6,(.155,.145,.144),.08,.68,texture='gneiss.jpg',scale=8.2)
paint(7,(.098,.106,.138),.04,.67,texture='gneiss.jpg',scale=5)
paint(8,(.21,.227,.257),.25,.28,texture='asphalt-base.webp',scale=5.34)
paint(9,(.9,.87,.76),.17,.35,(1,.79,.56),.41)
paint(10,(.86,.318,.041),.48,.34,(.95,.2,.018),.175,alloy,2.3)
paint(12,(.017,.033,.057),.68,.23)
paint(13,(1,.61,.24),.05,.22,(1,.48,.146),7.4)
paint(14,(.95,.29,.042),.09,.3,(1,.265,.033),6.9)
paint(15,(.96,.031,.113),.11,.33,(1,.01,.1),12.8)
paint(17,(.217,.243,.286),.47,.27,texture=alloy,scale=3.43)
paint(18,(.366,.22,.124),.68,.34,texture=alloy,scale=1.66)
paint(19,(.48,.49,.52),.14,.48,texture='meridian-paving.webp',scale=3.26)
# Crop the upper gallery lights out of the original shopfront. Restrict
# the street-scale shot to the glazed dispatch desk facing the apron.
offices=bpy.data.materials['05 Recess']
dispatch=offices.copy();dispatch.name='Meridian • dispatch glazing'
for node in dispatch.node_tree.nodes:
 if node.type=='TEX_IMAGE':node.image=maps('meridian-shops.webp',1)
 if node.type=='VECT_MATH':node.inputs[3].default_value=1/7.4
dispatch.node_tree.nodes['Principled BSDF'].inputs['Emission Strength'].default_value=3.6
for ob in col('09').objects:
 if ob.name.startswith('Dispatch'):
  for slot in ob.material_slots:
   if slot.material==offices:slot.material=dispatch
# Keep the driver's glass dark and the vent slats free from photo spill.
for ob in list(col('10').objects)+list(col('09').objects)+list(col('08').objects):
 if ob.name.startswith(('Flatbed','Runway maintenance','Upper service')):
  for slot in ob.material_slots:
   if slot.material==offices:slot.material=bpy.data.materials['12 Vehicle glass']
with bpy.data.libraries.load(str(dest/'Phantom.blend'),link=False) as (a,b):b.materials=a.materials
native={m.name:m for m in b.materials}
for o in col('11').all_objects:
 if 'source_finishes' in o:
  for s,key in zip(o.material_slots,json.loads(o['source_finishes'])):
   if key in native:s.material=native[key]
for m in native.values():
 bs=m.node_tree.nodes.get('Principled BSDF') if m.use_nodes else None
 if not bs:continue
 name=m.name.lower()
 if any(key in name for key in ['led','accent light','luminescent','core glow','thruster face']):
  bs.inputs['Emission Color'].default_value=(*((1,.024,.008) if 'red' in name or 'thruster' in name else ((.74,.9,1) if 'white' in name else (1,.35,.02))),1)
  bs.inputs['Emission Strength'].default_value=6
# Independent light channels. Only part of the deck perimeter is cool.
def alt(source,name,color,power):
 mat=bpy.data.materials[source].copy();mat.name=name
 bs=mat.node_tree.nodes.get('Principled BSDF')
 bs.inputs['Emission Color'].default_value=(*color,1);bs.inputs['Emission Strength'].default_value=power
 return mat
blue=alt('14 Deck edge','Approach • ice',(.06,.63,1),8.2)
violet=alt('14 Deck edge','Inbound • violet',(.45,.115,1),6.62)
for o in list(S.objects):
 if o.type!='MESH' or o.users_collection[0].name[:2] not in ('02','03','04','05','06','07','08','09'):continue
 if '14 Deck edge' not in o.data.materials and '13 Soffit' not in o.data.materials:continue
 idx=len(o.data.materials);o.data.materials.append(blue);o.data.materials.append(violet)
 for face in o.data.polygons:
  m=o.data.materials[face.material_index];x,y,z=face.center
  if m.name=='14 Deck edge':
   if o.name.startswith('Flush') and (x>0 or y<-17):face.material_index=idx
   if o.name.startswith('Nose') and x>5:face.material_index=idx
   if o.name.startswith('Portal') and y<5:face.material_index=idx+1
   if o.name.startswith('Directional'):face.material_index=idx+int(y<7.5)
  if m.name=='13 Soffit' and o.name.startswith('Wing') and x<0:face.material_index=idx+1
def area(n,loc,look,color,energy,width,height):
 light=bpy.data.lights.new(n,'AREA')
 light.shape='RECTANGLE';light.energy=energy;light.color=color;light.size=width;light.size_y=height
 obj=bpy.data.objects.new(n,light);col('14').objects.link(obj)
 obj.location=loc;obj.rotation_euler=(V(look)-V(loc)).to_track_quat('-Z','Y').to_euler()
amber=(1,.416,.12);ice=(.189,.54,1);orchid=(.51,.18,1);white=(1,.74,.48)
for sg in [-1,1]:
 for j in range(4):
  y=2.23+j*4
  area('Service shutter',(sg*8.65,y,11.45),(sg*6.4,y,7.6),white,125,1,2.85)
  area('Cross beam',(sg*(2.4+j*3.39),7.5,5.59),(sg*(2.4+j*3.39),7.5,0),white,103,3.3,.13)
 for j in range(3):
  area('Cable wash',(sg*(4.9+j*.96),-3.76,7.91),(sg*8.53,-1,14),amber,98,.44,.34)
  area('Overrun',(sg*8.46,-10.73+j*4.16,13.94),(sg*7,-10.73+j*4.16,7.6),white,180,.48,1.65)
  area('Gallery',(sg*12.1,2.44+j*4.64,12.28),(sg*12.1,2.44+j*4.64,7.62),amber,167,1.43,.34)
  area('Deck socket',(sg*6.4,-13.1+j*2.33,-6.5),(sg*6.4,-12+j,4.7),amber,273,.52,.4)
 for k in [-1,1]:
  area('Lane marker',(sg*16.22,7.5+k*3.92,2.4),(sg*18.46,7.5+k*3.33,.05),amber if k>0 else orchid,109,.091,3.66)
 for j in range(6):
  x=sg*(19+3.14*j)
  y=7.5 if sg<0 else 7.5-max(0,x-23)*.55
  area('Exit wash',(x,y+3.62,1.28),(x,y+1.32,0),ice,38,2.5,.1)
 area('Apron blade',(sg*7.35,-11.83,7.74),(sg*5.86,-11.83,7.61),ice if sg>0 else amber,64,.12,4.8)
 area('Bollard',(sg*14.87,.07,1.68),(sg*14.4,1.13,7.1),amber,358,.35,.56)
 area('Mast',(sg*8.48,-2.6,18.95),(sg*8.5,.4,21.47),white,157,1.2,1.2)
for x in [-14.32,-11.35]:
 area('Dispatch reveal',(x,-2.74,10.61),(x,-4.61,7.64),amber,119,1.28,.24)
for s in [-1,1]:
 for j in range(3):
  area('Bracing',(s*(5.33+j*3.61),-3.52,-2.28),(s*(5.46+j*3.61),.42,4.7),(.56,.64,1) if j==0 else amber,110,.34,.23)
area('Apron key',(3.11,-10.7,16.7),(0,-12,7.62),(.85,.88,1),1080,6,2.6)
area('Phantom trim',(2.28,-14.6,11.6),(0,-12,10.1),ice,89,1.48,.19)
area('Cockpit rim',(-5.78,-14.6,12.82),(0,-12,9.6),amber,572,.58,4.3)
area('Standoff',(0,-1.25,17.38),(0,6.51,9.53),ice,1140,10,.49)
area('Sunset',(-23,-6,28),(0,2,10),(1,.384,.165),12500,24,8)
area('Cool bounce',(19,-26,24),(3,3,13),(.23,.49,1),7200,13,17)
S.world.node_tree.nodes.get('Background').inputs[0].default_value=(.109,.148,.384,1)
S.world.node_tree.nodes.get('Background').inputs[1].default_value=.58
bpy.data.lights['Key'].energy=.67;bpy.data.lights['Key'].color=(.89,.66,.59)
bpy.data.lights['Key'].angle=.055
bpy.data.lights['Reverse side softbox'].color=(.36,.49,1)
bpy.data.lights['Road bounce'].energy=287;bpy.data.lights['Road bounce'].color=ice
bpy.data.lights['Well skylight'].energy=710;bpy.data.lights['Well skylight'].color=amber
S.cycles.samples=10 if pct<80 else 64
S.cycles.sample_clamp_indirect=7
S.view_settings.exposure=.1
S.view_settings.look='AgX - Medium High Contrast'
group=bpy.data.node_groups.new('VTX • lens','CompositorNodeTree')
S.compositing_node_group=group
group.interface.new_socket(name='Image',in_out='OUTPUT',socket_type='NodeSocketColor')
inp=group.nodes.new('CompositorNodeRLayers');out=group.nodes.new('NodeGroupOutput')
glow=group.nodes.new('CompositorNodeGlare');glow.inputs['Type'].default_value='Fog Glow';glow.inputs['Quality'].default_value='High'
print([i.name for i in glow.inputs])
for key,v in [('Threshold',1.32),('Strength',.37),('Size',.49)]:
 if key in glow.inputs:glow.inputs[key].default_value=v
glow.location=(340,0);out.location=(690,0)
group.links.new(inp.outputs[0],glow.inputs[0]);group.links.new(glow.outputs[0],out.inputs[0])
S.camera=bpy.data.objects['Approach' if mode=='Dusk' else 'Ground']
if mode=='Dusk':
 S.cycles.samples=64 if pct>=80 else 12
 bpy.context.preferences.filepaths.save_version=0
 S.render.resolution_percentage=100
 S.render.filepath='//Dusk.png'
 bpy.ops.file.pack_all()
 bpy.ops.wm.save_as_mainfile(filepath=str(dest/'VTX-Freight-Dusk.blend'),compress=True)
 S.render.resolution_percentage=pct
