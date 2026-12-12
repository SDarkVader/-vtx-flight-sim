"""VTX / freight transfer pilot. Blender 5.3, metre scale Z-up. Never writes to a VTX profile."""
import bpy,bmesh,math,random,sys,json,os,hashlib
from pathlib import Path
from math import sin,cos,pi,radians,sqrt
from mathutils import Vector as V,Matrix
from bpy_extras.object_utils import world_to_camera_view
from collections import defaultdict
src=Path(__file__).resolve().parent
dest=Path(sys.argv[sys.argv.index('--')+1])
repo=src.parents[1]
earthworks='--earthworks' in sys.argv[sys.argv.index('--')+2:]
refined='--formed' in sys.argv[sys.argv.index('--')+2:]
def profile(file):
 path=src/file
 exec(compile(path.read_text(encoding='utf-8-sig'),str(path),'exec'),globals())
bpy.ops.wm.read_factory_settings(use_empty=True)
S=bpy.context.scene
S.unit_settings.system='METRIC'
S.name='VTX • Freight transfer | unplaced'
S.render.engine='CYCLES'
S.render.resolution_x=2240; S.render.resolution_y=1400
S.render.resolution_percentage=100
S.cycles.samples=24;S.cycles.use_denoising=True;S.cycles.max_bounces=4
S.cycles.use_adaptive_sampling=True
S.view_settings.view_transform='AgX'
S.view_settings.look='AgX - Medium High Contrast'
S.render.image_settings.file_format='PNG'
S.world=bpy.data.worlds.new('Scale model studio')
S.world.use_nodes=True
S.world.node_tree.nodes.get('Background').inputs[0].default_value=(.67,.73,.82,1)
S.world.node_tree.nodes.get('Background').inputs[1].default_value=.78
rng=random.Random(74)
def material(key,col):
 m=bpy.data.materials.new(key)
 m.use_nodes=True
 m.diffuse_color=(*col,1)
 bs=m.node_tree.nodes.get('Principled BSDF')
 bs.inputs['Base Color'].default_value=m.diffuse_color;bs.inputs['Roughness'].default_value=.69
 return m
C=material('01 Limestone concrete',(.55,.53,.49))
P=material('02 Enamel',(.72,.73,.71))
A=material('03 Alloy',(.32,.36,.39))
B=material('04 Web steel',(.115,.138,.16))
G=material('05 Recess',(.043,.063,.081))
T=material('06 Terrain',(.36,.355,.34))
Q=material('07 Basalt',(.26,.26,.26))
D=material('08 Wearing course',(.23,.247,.252))
W=material('09 Sight line',(.87,.87,.84))
H=material('10 Crane',(.37,.35,.31))
F=material('11 Aircraft',(.14,.16,.18))
K=material('12 Vehicle glass',(.024,.034,.04))
L=material('13 Soffit',(.62,.61,.59))
E=material('14 Deck edge',(.74,.74,.74))
R=material('15 Stop',(.22,.22,.22))
Z=material('16 Section',(.05,.064,.078))
U=material('17 Transfer floor',(.41,.42,.42))
Y=material('18 Spandrel',(.31,.30,.29))
O=material('19 Retaining',(.47,.465,.452))
collections={}
def coll(title):
 if title not in collections:
  collections[title]=bpy.data.collections.new(title);S.collection.children.link(collections[title])
 return collections[title]
def addobj(name,data,group):
 o=bpy.data.objects.new(name,data);coll(group).objects.link(o);return o
def batch(g,n,bevel=.025,solid=True):
 global tag
 tag=(g,n,bevel,solid)
store=defaultdict(lambda:[[],[],[]])
def mesh(v,f,m):
 a,b,c=store[tag];k=len(a)
 a.extend([tuple(p) for p in v])
 b.extend([tuple(k+i for i in face) for face in f]);c.extend([m]*len(f))
def prism(poly,delta,m):
 v=[V(p) for p in poly];d=V(delta);n=len(v)
 if (v[1]-v[0]).cross(v[2]-v[0]).dot(d)<0:v.reverse()
 mesh(v+[p+d for p in v],[tuple(reversed(range(n))),tuple(range(n,2*n))]+[(i,(i+1)%n,(i+1)%n+n,i+n) for i in range(n)],m)
def slab(poly,z,h,m):prism([(x,y,z) for x,y in poly],(0,0,h),m)
def yz(x,w,poly,m):prism([(x,y,z) for y,z in poly],(w,0,0),m)
def xz(y,t,poly,m):prism([(x,y,z) for x,z in poly],(0,t,0),m)
def box(x,y,z,w,d,h,m):
 slab([(x-w/2,y-d/2),(x+w/2,y-d/2),(x+w/2,y+d/2),(x-w/2,y+d/2)],z-h/2,h,m)
def basis(a,b):
 p=V(a);v=V(b)-p;u=v.normalized().cross(V((0,0,1)) if abs(v.normalized().z)<.96 else V((0,1,0))).normalized()
 return p,v,u,v.normalized().cross(u)
def beam(a,b,w,h,m):
 p,v,u,q=basis(a,b)
 prism([p+u*(s*w*.5)+q*(t*h*.5) for s,t in [(-1,-1),(1,-1),(1,1),(-1,1)]],v,m)
def rod(a,b,r,m,n=10):
 p,v,u,q=basis(a,b)
 prism([p+r*(cos(i*2*pi/n)*u+sin(i*2*pi/n)*q) for i in range(n)],v,m)
def rail(a,b):
 v=V(b)-V(a);steps=math.ceil(v.length/1.7)
 for i in range(steps+1):
  p=V(a)+v*i/steps
  rod(p,p+V((0,0,1.05)),.036,B,8)
 for z in [.52,1.05]:
  h=V((0,0,z));rod(V(a)+h,V(b)+h,.038 if z>1 else .021,A)
def ibeam(a,b,w,h,m):
 p,v,u,q=basis(a,b)
 beam(a,b,w*.24,h,m)
 for sign in [-1,1]:
  k=q*(sign*(h*.45));beam(p+k,p+v+k,w,h*.105,m)
def dash(a,b):
 v=V(b)-V(a)
 for i in range(int(v.length/1.25)):
  p=V(a)+v.normalized()*1.25*i;beam(p,p+v.normalized()*.68,.13,.009,W)
def bolt(a,b,r=.07):rod(a,b,r,A,6)
def linearc(x,y,z,r,a,b,t,m):
 steps=math.ceil(abs(b-a)/4)
 for i in range(steps):
  alpha=radians(a+(b-a)*i/steps);beta=radians(a+(b-a)*(i+1)/steps)
  slab([(x+rad*cos(an),y+rad*sin(an)) for rad,an in [(r,alpha),(r,beta),(r+t,beta),(r+t,alpha)]],z,.006,m)

# The natural slope is kept under the projecting deck. Only the through lane
# is benched. The upper deck aligns with the contour at the back of the hall.
hill=json.loads((src/'hill.json').read_text())
def natural(x,y):
 u=(x-hill['x0'])/2.5;v=(y-hill['y0'])/2.5;i=int(u);j=int(v)
 return sum(hill['z'][(j+b)*89+i+a]*abs(1-a-u+i)*abs(1-b-v+j) for a in (0,1) for b in (0,1))-hill['z'][49*89+44]
def roadpath(s):
 if s<20:return s,7.5,0
 a=min((s-20)/12,pi/6);t=max(0,s-20-2*pi)
 return (20+12*sin(a)+t*cos(a),7.5-12*(1-cos(a))-t*sin(a),-a)
def path(s,l=0,z=0):
 x,y,a=roadpath(s);return (x-l*sin(a),y+l*cos(a),z)
def lane(x):
 if x<20:return 7.5
 if x<26:return -4.5+sqrt(144-(x-20)**2)
 return roadpath(20+2*pi)[1]-(x-26)/sqrt(3)
def terrain(x,y):
 z=natural(x,y)
 # Excavate the bank behind the loading vault. The road widens in the turn.
 delta=y-lane(x)
 back=11.85 if abs(x)<16.3 else lane(x)+4.85
 if y<=back:
  dist=max(0,-delta-4.25,abs(x)-51)
  return z if dist>4 else min(z,-.24+(max(0,dist-1.25)*1.45))
 if y<=back+1.85 and abs(x)<51:return min(z,-.12+(y-back)*2.2)
 return z
batch('01   Terrain','Meridian | original grid and local road cut',0)
vs=[];fs=[]
for j in range(225):
 y=j*.75-82.5
 for i in range(241):
  x=i*.75-90
  vs.append((x,y,terrain(x,y)))
  if i and j:
   k=len(vs)-1;fs.extend([(k-242,k-241,k),(k-242,k,k-1)])
mesh(vs,fs,T)
# Irregular erosion follows one stratification direction. Larger outcrops
# shed smaller overlapping fragments down the bank. No working floor changes.
from mathutils import noise
batch('01   Terrain','Bedded outcrops and scree',0)
def outcrop(x,y,r,w):
 if abs(y-lane(x))<7+r*1.45 or (abs(x)<18+r*1.7 and y<22+r*1.25):return
 z=natural(x,y)-r*.12
 v=[];fs=[];n=12
 tilt=rng.uniform(-.38,.29)
 for j,(level,rad) in enumerate([(-.62,.78),(-.13,1.05),(.22,1.0),(.35,.96),(.43,.84),(.58,.81),(.76,.55),(.82,.25)]):
  for k in range(n):
   a=(k+.05*j)*2*pi/n
   b=cos(a);c=sin(a)
   dx=rad*math.copysign(abs(b)**.63,b)
   dy=rad*math.copysign(abs(c)**.7,c)
   q=V((dx,dy,level))
   f=noise.noise_vector(q*2.22+V((x,y,0)))*.154+noise.noise_vector(q*5.03)*.05
   a1=w*(dx+tilt*level+f.x);b1=dy*.8-.16*dx+f.y*.62
   v.append((x+a1*r,y+b1*r,z+r*(level+.44*b1-.19*a1+f.z*.66)))
   if j:
    u=(j-1)*n+k;t=(j-1)*n+(k+1)%n
    fs.extend([(u,t,t+n),(t+n,u+n,u)])
 fs.append(tuple(range(n*7,n*8)))
 mesh(v,fs,rng.choice([Q,T,Q,T]))
for i in range(0 if earthworks else 138):
 x=rng.uniform(-55,46);y=rng.uniform(-24,48);r=rng.uniform(1,4.8)
 outcrop(x,y,r,1.22)
 for j in range(6):
  outcrop(x+r*rng.uniform(-1.52,1.31),y+r*rng.uniform(-1.9,.78),r*rng.uniform(.095,.47),rng.uniform(.68,1.39))
for i in range(0 if earthworks else 210):
 x=rng.uniform(-44,44);y=rng.uniform(-17,39);outcrop(x,y,rng.uniform(.17,.59),1.16)
if earthworks:profile('excavation.py')
batch('02   Lower road','One-way loading lane',0)
for i in range(-68,68):
 a=i*.75;b=a+.75
 for l,r in [(-4,0),(0,4)]:
  prism([path(a,l),path(b,l),path(b,r),path(a,r)],(0,0,-.34),D)
for s in [-1,1]:
 batch('02   Lower road','Parapet and drainage',.014)
 for i in range(-34,34):
  a=i*1.5;b=a+1.5
  beam(path(a,4.13*s,.15),path(b,4.13*s,.15),.25,.55,C)
  if abs(a)>16:
   beam(path(a,4.14*s,.85),path(b,4.14*s,.85),.18,.18,A)
   rod(path(a,4.13*s,.37),path(a,4.13*s,.85),.058,B)
   if s<0 and a<40:
    prism([path(a,-4.2),path(b,-4.2),path(b,-3.86),path(a,-3.86)],(0,0,-max(3.,-natural(*path(a,-4)[:2])+1)),O)
  batch('02   Lower road','Directional markings',0,False)
  beam(path(a,3.5*s,.007),path(b,3.5*s,.007),.12,.01,W)
  beam(path(a,2.36*s,.008),path(a+.68,2.36*s,.008),.12,.01,E)
  batch('02   Lower road','Parapet and drainage',.014)
batch('02   Lower road','Directional markings',0,False)
for s in [-32,-24,-12,10,17,24,32]:
 slab([path(s+x,y)[:2] for x,y in [(-1,-.2),(.28,-.2),(.05,-.69),(1.57,0),(.05,.69),(.28,.2),(-1,.2)]],.012,.006,W)

# Upper loading table and the drop slot. All bearings avoid the low level.
deck=7.6
batch('03   Landing table','Segmented edge slabs',.04)
if refined:profile('nose.py')
else:nose=[(-10.6,-5),(-10.6,-14.4),(-8.3,-19.0),(-4.7,-21.4),(4.7,-21.4),(8.3,-19),(10.6,-14.4),(10.6,-5)]
slab(nose,6.92,.68,U)
slab([(-10.6,-5),(10.6,-5),(14.8,.8),(14.8,5.5),(-14.8,5.5),(-14.8,.8)],6.92,.68,U)
for s in [-1,1]:
 box(s*8.4,7.5,7.26,12.8,4,.68,U)
box(0,14.75,7.26,29.6,10.5,.68,U)
for i,(a,b) in enumerate(zip(nose,nose[1:])) if not refined else ():
 batch('03   Landing table','Nose cassettes and drains',.014)
 for z,t,m in [(7.46,.155,B),(7.32,.078,E),(7.03,.13,A),(6.84,.13,B)]:
  beam((*a,z),(*b,z),.22,t,m)
 n=math.ceil(math.dist(a,b)/1.44)
 for j in range(n):
  x,y=V(a).lerp(V(b),(j+.25)/n)
  box(x,y,7.155,.18,.18,.61,A)
  box(x,y,7.55,.22,.22,.09,L)
batch('03   Landing table','Flush deck joints and fasteners',0,False)
for j in range(-10,3):
 y=j*2;w=4.9 if y<-18 else (8.1 if y<-15 else 10.4)
 box(0,y,7.602,2*w,.024,.004,B)
 for i in range(-3,4):
  if abs(i*3)>w or y<-19: continue
  box(i*3,y-.99,7.602,.023,1.97,.004,B)
  for a in [-1,1]:bolt((i*3+.085*a,y-.105,7.603),(i*3+.085*a,y-.105,7.61),.042)
for i in range(4):
 for r,t,m in [(6.09,.22,W),(6.54,.065,W),(5.92,.065,B)]:
  linearc(0,-12,7.613,r,90*i+3,90*i+87,t,m)
 for j in range(4):linearc(0,-12,7.613,6.73,90*i+j*4+5,90*i+j*4+7,.36,E)
for s in [-1,1]:
 box(5.45*s,-12,7.613,2.42,.18,.01,W)
 box(1.4*s,-12,7.615,.12,3.45,.012,W)
 box(s*7.63,-10,7.615,.105,10,.01,E)
 dash((s*2.08,5.25,7.615),(s*2.08,-9,7.615))
 for j in range(2):
  beam((0,-19.35-j*.82,7.62),(1.66*s,-20-j*.82,7.62),.24,.009,E)
for yy in [-17.5,-6.5]:box(0,yy,7.617,.18,2.02,.01,W)
box(0,-12,7.616,2.9,.12,.01,W)
for s in [-1,1]:
 batch('04   Landing structure','Rock sockets and shear blades',.055)
 x=6.4*s
 # Two diverging compression legs carry the lip back to the buried footing.
 yz(x-.78,1.56,[(-12.4,-11.4),(-8.25,-11.4),(-6.2,4.8),(-11.5,4.8)],C)
 box(x,-10.15,-8.55,3.1,5.5,2.2,O)
 yz(x-.64,1.28,[(-17.9,6.23),(-11,-5.75),(-10.38,-2.1),(-15.1,6.23)],C)
 yz(x-.58,1.16,[(-8.7,-4.3),(-7.4,-5.9),(-1,6.4),(-3,6.4)],C)
 batch('04   Landing structure','Landing truss and sole plates',.018)
 for y in [-18,-14,-10,-6,-2,2]:
  ibeam((0,y,6.45),(s*(7.35 if y==-18 else 10),y,6.45),.43,.89,B)
 ibeam((x,-19,6.39),(x,3.35,6.39),.68,1.04,A)
 for y in [-17,-8.86,-2.8]:
  box(x,y,5.85,1.67,2,.22,B)
  for a in [-.55,.55]:
   for b in [-.66,.66]:bolt((x+a,y+b,5.71),(x+a,y+b,6.09),.12)
 for j in range(5):
  y=-17+j*3.83
  beam((x,y,5.93),(s*9.95,y+3.7,6.68),.27,.37,A)
batch('05   Loading vault','Retained uphill face',.055)
for j in range(-7,7):
 x=2.24*j+1.12
 box(x,12.08,3.26,2.22,1.16,7.15,O)
 for shift in [-.68,.68]:
  for z in [.86,2.87,4.88]:rod((x+shift,11.46,z),(x+shift,11.56,z),.084,A)
for s in [-1,1]:
 batch('05   Loading vault','Portal frames and bearing walls',.046)
 box(8.31*s,2.85,3.1,13.25,1.3,7.58,C)
 # 8.00 x 5.60 opening through the bridge. Projecting portal reveals.
 x=14.8*s
 for k,m in () if refined else [(0,C),(.52,A),(.79,B)]:
  u=x+k*s
  for y in [2.83,12.17]:
   box(u,y,2.75,.58,1.34,5.72,m)
  box(u,7.5,6.2,.58,10.68,1.2,m)
  if k==.79:
   for y in [3.03,11.97]:box(u+s*.33,y,2.95,.12,.14,5.7,E)
   box(u+s*.33,7.5,5.89,.12,9.02,.13,E)
 for i in range(4):
  ibeam((s*(2.45+i*3.6),3.45,6.24),(s*(2.45+i*3.6),11.55,6.24),.45,1.19,A)
  for y in [4.32,10.68]:
   box(s*(3.8+i*3.6),y,6.73,2.26,.43,.29,B)
   box(s*(3.8+i*3.6),y,6.57,2.12,.32,.05,L)
 for i in range(8):
  x=s*(17.95+i*3.6)
  if s>0 and x>20:continue
  yz(x-1.78,3.56,[(11.91,-.32),(13.6,-.32),(13.52,3.6),(12,3.6)],O)
  yz(x-1.7,.36,[(11.60,.1),(12.20,.1),(12.18,3.43),(11.87,3.43)],A)
 for x in [4.3,8.75,13.2]:
  box(x*s,3.57,2.73,.56,.14,5.46,A)
  box(x*s,3.66,2,.15,.08,3.87,L)
 for j in range(3):
  rod((s*2,3.93,4.6+j*.24),(s*14.6,3.93,4.6+j*.24),.09,Y)
  for x in [2.45,6,10,14]:rod((s*x,3.93,4.6+j*.24),(s*(x+.07),3.93,4.6+j*.24),.13,B)
 for x in [16.85,19.2]:
  for y in [3.8,11.2]:
   rod((s*x,y,0),(s*x,y,1.05),.145,B)
   rod((s*x,y,.68),(s*x,y,.92),.156,E)
batch('05   Loading vault','Shaft coping',.02)
for s in [-1,1]:
 box(2.12*s,7.5,7.76,.24,4.4,.32,H)
 box(0,7.5+s*2.12,7.76,4,.24,.32,H)
 rail((2.13*s,5.39,7.91),(2.13*s,9.6,7.91))
 rail((-2.1,7.5+s*2.12,7.91),(2.1,7.5+s*2.12,7.91))
# Full height only where the bridge and maintenance access travel.
for s in [-1,1]:
 batch('06   Travelling crane','Running beams and end stops',.022)
 x=8.5*s
 ibeam((x,-13.8,14.62),(x,16.1,14.62),.68,1.1,B)
 box(x,1.15,15.235,.18,29.9,.13,A)
 box(x,-13.75,15.29,.54,.26,.68,R)
 box(x,-13.90,14.68,.54,.11,1.31,E)
 for j in range(20):
  box(x,.0-13.42+j*1.5,14.65,.66,.083,1.04,A)
 # Deep triangular backstay carries the crane reaction to a rock anchor.
 batch('07   Cable bents','Tapered shear legs',.035)
 yz(x-.59,1.18,[(-4.55,7.6),(-2.4,7.6),(-.20,13.96),(-1.25,13.96)],P)
 ax=s*9.47
 yz(ax-.44,.88,[(-1.9,15.24),(-.76,15.24),(1.28,21.95),(.54,21.95)],P)
 yz(ax-.45,.90,[(.68,15.22),(1.9,15.22),(1.28,21.95),(.54,21.95)],A)
 for j in [-1,1]:
  x1=ax+j*.205
  for i,y in enumerate([-13.06,-8.65]):
   rod((x1,y,15.14),(x1,.91,21.03+i*.54),.065,B)
   a=V((x1,y,15.14));v=(V((x1,.91,21.03+i*.54))-a).normalized()
   rod(a,a+1.03*v,.134,A)
  rod((x1,1.,21.72),(s*9.86,5.82,16.62),.085,B)
 box(ax,.91,21.81,1.25,1.06,.48,B)
 rod((ax,.91,22.04),(ax,.91,22.36),.16,R)
 for y,z in [(-3.48,7.79),(-.67,13.95),(1.,15.36)]:
  if z>15:
   for y1 in [-1.26,1.24]:
    box(s*9.39,y1,15.1,.92,1.56,.29,B)
    box(s*9.09,y1,14.77,1.33,1.3,.41,A)
    for shift in [-.5,.5]:bolt((s*9.68,y1+shift,15.23),(s*9.68,y1+shift,15.41))
   continue
  else:box(x,y,z,1.58,2.2 if z<8 else 1.45,.27,B)
  for a in [-.66,.66]:
   for b in [-.48,.48]:bolt((x+a,y+b,z+.11),(x+a,y+b,z+.24),.085)
 # Wind bracing below rail, additional open-web outriggers.
 for i in range(4):
  y=-13.15+i*2.65
  beam((x,y,14.18),(x,y+2.65,13.90-(i+1)*.46),.23,.23,A)
  beam((x,y+2.65,13.90-(i+1)*.46),(x,y+2.65,14.18),.14,.16,A)
  if i:beam((x,y,13.90-i*.46),(x,y+2.65,13.90-(i+1)*.46),.24,.24,A)
 for j in range(5):
  y=1.32+j*3.66
  box(x,y,10.86,.56,.64,6.52,B)
  beam((x,y,12.96),(x,y+.86,14.1),.28,.26,A)
  box(x,y,7.83,.94,1,.46,C)
batch('06   Travelling crane','Bridge | local Y 7.50 • pickup after aircraft exit',.019)
for s in [-1,1]:
 y=7.5+s*.75
 ibeam((-8.76,y,15.98),(8.76,y,15.98),.47,.92,H)
 box(8.5*s,7.5,15.51,.7,2.43,.4,B)
 for k in range(-8,9):
  box(k,y,15.98,.084,.45,.83,H)
 for j in [-1,1]:
  rod((s*8.16,7.5+j*.79,15.57),(s*8.83,7.5+j*.79,15.57),.27,A,18)
box(0,7.5,16.6,2.42,2.18,.29,B)
rod((-1,7.5,16.97),(1,7.5,16.97),.34,H,24)
for x in [-.84,.84]:
 rod((x,7.5,16.96),(x+.07,7.5,16.96),.44,A,24)
for x in [-.19,.19]:
 rod((x,7.5,3.01),(x,7.5,16.62),.028,B)
box(0,7.5,2.81,.55,.33,.44,H)
rod((0,7.5,1.72),(0,7.5,2.6),.065,B)
rod((0,7.5,1.67),(0,7.5,1.91),.18,H,20)
# Deep clear span monitor over the bridge; shed roofs terminate below the rails.
for s in [-1,1]:
 batch('08   High bay','Battered abutments',.05)
 x=s*9.84
 yz(x-.48,.96,[(-1.55,7.58),(18.8,7.58),(18.8,12.68),(.18,12.68)],C)
 for j in range(4):
  y=1.67+4.15*j
  box(x,y+2.05,14.5,.16,4.09,3.67,G)
  box(x,y+2.05,17.66,.26,4.08,2.52,A)
  for k in range(4):
   box(x,y+k*1.02,14.45,.39,.082,3.91,P)
 batch('08   High bay','Crane clearance ribs',.024)
 for i in range(5):
  y=1.76+4.06*i
  rib=[(s*10.07,7.61),(s*10.07,15.87),(s*7.09,18.57),(0,19.33)]
  for j in range(3):
   beam((rib[j][0],y,rib[j][1]),(rib[j+1][0],y,rib[j+1][1]),.58,.48,P)
  box(s*10.07,y,7.87,1.38,1.09,.49,B)
  for j in range(5):bolt((s*9.99,y-.355,13.06+j*.56),(s*9.99,y-.274,13.06+j*.56))
 # Stepped clerestory follows the outline of the crane headroom.
 batch('08   High bay','Folded seam roof',.02)
 for a,b,za,zb in () if refined else [(0,7.25,19.73,18.95),(7.25,10.32,18.95,16.1)]:
  xz(1.42,17.14,[(s*a,za),(s*b,zb),(s*b,zb-.33),(s*a,za-.33)],A)
  for k in range(12):
   t=k/12
   x=s*(a+t*(b-a));z=za+t*(zb-za)
   box(x,10,z,.072,17.2,.16,P)
 for a,b,za,zb in () if refined else [(0,6.96,19.31,18.56),(6.96,9.98,18.56,15.86)]:
  beam((s*a,1.34,za),(s*b,1.34,zb),.55,.59,P)
  beam((s*a,1.035,za-.24),(s*b,1.035,zb-.24),.075,.09,L)
 for i in range(3):
  rod((8.94*s,2,16.73+i*.18),(8.94*s,17.5,16.73+i*.18),.066,Y)
 batch('08   High bay','Undercroft and return wall',.025)
 box(s*4.95,17.88,11.3,9.9,.55,7.5,O)
 for j in range(10):
  box(s*(.5+j),17.49,16.48,.946,.21,2.88,G)
  box(s*(.5+j),17.32,16.52,.096,.19,3.04,P)
  box(s*(.5+j),17.49,12.02,.95,.06,5.15,A)
 for z in [9.45,14.6,15.06]:box(s*4.9,17.24,z,9.8,.28,.18,B)
 # Exposed diagonal stair and inspection gallery, opposite weighed dispatch booth.
 batch('09   Side galleries','Gallery knees and shed',.03)
 for j in range(4):
  y=1.58+4.32*j
  beam((s*14.42,y,7.6),(s*13.62,y,11.97),.26,.33,P)
  beam((s*13.62,y,11.97),(s*10.14,y,13.18),.26,.39,A)
  box(s*14.54,y,7.79,.85,.78,.34,B)
  if j<3:beam((s*14.3,y,8.13),(s*13.63,y+4.27,11.97),.18,.22,A)
 xz(1.1,14.83,[(s*9.9,13.69),(s*14.59,12.18),(s*14.59,11.85),(s*9.9,13.31)],A)
 for k in range(9):
  box(s*(10+k*.55),8.5,13.66-k*.177,.067,14.8,.14,P)
 rail((s*14.7,1.12,7.61),(s*14.7,18.6,7.61))
 rail((s*14.7,1.12,7.61),(s*10.47,-4.7,7.61))
batch('09   Side galleries','Dispatch | cantilever and mullions',.018)
# Control room overlooks aircraft from a splayed corner.
foot=[(-14.32,11),(-14.32,.56),(-12.07,-2.55),(-10.14,-2.55),(-10.14,11)]
slab(foot,7.6,1.33,A);slab(foot,8.93,2.43,G);slab(foot,11.36,.41,P)
for a,b in zip(foot,foot[1:]):
 for z,r,m in [(8.96,.17,P),(9.14,.068,L),(10.9,.094,A),(11.33,.13,B)]:
  beam((*a,z),(*b,z),r,r,m)
 for i in range(math.ceil(math.dist(a,b)/1.26)):
  x,y=V(a).lerp(V(b),i/math.ceil(math.dist(a,b)/1.26))
  box(x,y,10.16,.094,.094,2.38,P)
batch('09   Side galleries','Maintenance access',.02)
rail((10.64,2,7.61),(10.64,18.56,7.61))
for i in range(17):
 y=4.8+i*.31
 box(12.19,y,7.6+i*.166,1.81,.306,.11,P)
for x in [11.31,13.08]:
 beam((x,4.6,7.39),(x,9.82,10.22),.15,.22,A)
 rail((x,4.83,7.61),(x,9.83,10.27))
box(12.2,10.97,10.17,2.1,2.24,.23,B)


# Road bowser-sized flatbed gauge. This is a diagram of occupied space.
batch('10   Study | truck','Flatbed envelope • 8.06 x 3.40 x 2.92',.035,False)
tx=1.25;ty=7.5
box(tx,ty,.8,8.06,2.9,.46,B)
box(tx-1.25,ty,1.09,5.56,3.18,.12,A)
yz(tx+1.44,2.45,[(ty-1.49,.88),(ty+1.49,.88),(ty+1.49,2.48),(ty+1.15,2.92),(ty-1.15,2.92),(ty-1.49,2.48)],P)
for s in [-1,1]:
 box(tx+2.7,ty+s*1.49,2.04,1.9,.051,.78,G)
 box(tx+2.63,ty+s*1.513,2.04,.095,.045,.79,B)
 box(tx+3.95,ty+s*1.02,1.11,.16,.57,.19,L)
 for i in [-3.18,-1.85,2.6]:
  rod((tx+i,ty+s*1.06,.52),(tx+i,ty+s*1.70,.52),.52,K,24)
  rod((tx+i,ty+s*1.66,.52),(tx+i,ty+s*1.7,.52),.298,P,16)
box(tx+3.89,ty,2.095,.075,2.62,.84,G)
box(tx+3.96,ty,.95,.14,3.12,.29,A)
box(tx+3.92,ty,1.36,.099,1.76,.36,B)
# Rock seats behind the through road. The centreline section exposes this
# wedge and the direct load path into the slope under the back of the shed.
batch('05   Loading vault','Stepped backfill bearing',.03)
yz(-14.7,29.4,[(11.65,-.55),(13.6,-.55),(20.,5.53),(20.,6.93),(11.65,6.93)],O)
for s in [-1,1]:
 batch('05   Loading vault','Wing walls and expansion shoes',.018)
 yz(s*14.77-.35,.7,[(.1,-4.85),(3.5,-4.85),(3.5,6.98),(.34,6.96)],O)
 yz(s*14.77-.35,.7,[(11.5,-.17),(17.6,3.24),(20,5.58),(20,6.94),(11.5,6.94)],O)
 for x in [s*(2.68+i*2.95) for i in range(5)]:
  yz(x-.37,.74,[(-1.45,-5.45),(2.86,-5.45),(2.86,6.92),(-.16,6.92)],O)
  if abs(x)>13:continue
  x=x if abs(x)<11 else s*9.86
  yz(x-.29,.58,[(-4.51,6.16),(-1.06,-1.13),(-.55,.26),(-2.85,6.16)],A)
 for i in range(6):
  box(s*8.4,2.15,.17+i*1.09,12.8,.089,.038,B)
 for i in range(7):
  x=2.32+1.92*i
  box(x*s,2.08,1,.068,.094,10.73,A)
 for y in [1.28,2.19,12.35,13.5,14.65,15.8]:
  h=3.56 if y<3 else 1.93
  box(s*15.14,y,6.76-h,.08,.08,2*h,B)
 for j in range(6):
  box(s*15.132,13.85,3.21+j*.61,.067,4.7,.039,A)
 for x in [-1,1]:
  y=7.5+x*3.99
  for j in range(5):
   box(s*15.976,y+.61*x,1+j*.95,.084,.36,.51,A)
   for k in [-.15,.15]:bolt((s*16.0,y+.61*x,1+j*.95+k),(s*16.075,y+.61*x,1+j*.95+k))
  for j in range(4):
   box(s*16.04,y+.31*x,.47+j*.39,.06,.18,.13,H)
 for y in [4.1,10.9]:
  for x in [2.6,7.6,12.26]:
   box(s*x,y,6.128,.27,.24,.55,A)
 for x in [2.72,6.32,9.92,13.52]:
  for z in [2.39,5.12]:
   box(s*x,11.37,z,3.49,.18,.067,A)
  beam((s*x,11.35,.32),(s*x,11.35,5.13),.148,.2,A)
  box(s*x,11.24,3.2,.11,.16,2.6,L)
 for j in range(4):
  x=s*(17.64+j*3.18)
  y=lane(x)+4.68
  h=max(1.3,natural(x,y)+.62)
  if s<0 or j==0:continue
  box(x,y,h*.45,3.19,.42,h+1.18,O)
  box(x,y,h*.95+.57,3.19,.55,.22,A)
 batch('04   Landing structure','Deck edge and load spreaders',.019)
 ibeam((s*1.98,-3.71,6.56),(s*10.91,-3.71,6.56),1.75,.75,A)
 for j in range(5):
  x=s*(2.68+j*2.95) if j<3 else s*9.86
  if j==4:continue
  box(x,-3.662,6.18,.82,1.78,.16,B)
  box(x,-3.662,6.55,.68,1.54,.64,A)
  box(x,-3.662,6.88,.91,1.74,.12,B)
  for dv in [-.31,.31]:
   bolt((x+dv,-4.27,6.01),(x+dv,-4.27,6.24))
 batch('04   Landing structure','Socket covers and flitch plates',.016)
 for z in [-5.4,-1.18,2.93]:
  x=s*6.4
  box(x,-9.53+z*.102,z,1.84,3.55,.23,A)
 for x in [s*5.48,s*7.3]:
  beam((x,-10.48,-6.48),(x,-9.2,4.82),.19,.2,B)
 for j in range(7):
  y=-17.0+j*2.89
  beam((s*6.41,y,5.8),(s*6.41,y,6.88),.156,.28,B)
 box(s*6.4,-8.94,5.32,2.29,5.26,1.12,A)
 # Inspection wall, cable tray and access doors inside the monitor.
 batch('08   High bay','Runway maintenance',.017)
 x=s*9.27
 for j in range(4):
  y=3.51+j*3.66
  box(x,y,9.69,.17,3.23,3.56,A)
  box(s*9.166,y,9.51,.072,2.93,3.11,B)
  for k in range(15):
   box(s*9.117,y,8.22+.172*k,.055,2.84,.081,Y if k!=10 else L)
  box(s*9.097,y,11.19,.065,2.74,.146,L)
 for z in [11.7,11.97,12.33]:
  rod((s*9.17,.42,z),(s*9.17,17.46,z),.091,Y)
  for j in range(10):rod((s*9.17,.6+j*1.73,z),(s*9.17,.74+j*1.73,z),.14,B)
 batch('07   Cable bents','Gussets and stay forks',.012)
 for j in [-1,1]:
  for y,z in [(-2.52,9.03),(-1.64,11.87),(-.65,13.31)]:
   x=s*8.5+j*.614
   yz(x-.05,.1,[(y-.62,z-.44),(y+.31,z-.44),(y+.61,z+.54),(y-.36,z+.54)],A)
   for dy in [-.28,.24]:
    for dz in [-.21,.21]:bolt((x,y+dy,z+dz),(x+j*.11,y+dy,z+dz))
  x=s*9.47+j*.205
  for y in [-13.06,-8.65]:
   box(s*9.23,y+.05,14.97,1.32,1.19,.29,A)
   yz(x-.115,.23,[(y-.52,15.1),(y+.73,15.1),(y+.68,15.63),(y+.14,15.63)],H)
   rod((x-.24,y+.31,15.4),(x+.24,y+.31,15.4),.099,B)
  box(x,1.03,21.37,.19,1.34,.78,A)
 for i in range(6):
  # Folded profiles on the outside of each shed abutment.
  y=2.6+2.28*i
  box(s*10.37,y,9.79,.16,2.14,4.1,A)
  box(s*10.52,y,8.29,.14,2.15,.204,B)
  box(s*10.49,y,11.49,.08,2.06,.42,G)
 for j in range(3):
  box(s*11.12,15.49,9.18,1.65,.32,3.10,B)
 # Eaves, edge lighting channels (solid white during the proof).
 for y,z,x in [(-4.16,7.2,11.),(2.3,7.2,14.8),(13.9,7.2,14.8)]:
  box(s*x,y,z,.17,1.59,.16,E)
 for j in range(7):
  y=2.49+j*1.29
  box(s*13.98,y,12.01,.29,1.17,.09,L)
 for i in range(3):
  box(s*10.87,6.1,12.7+i*.11,.19,9.38,.078,Y)
# Ladder access lands at a service door on the right bank.
batch('09   Side galleries','Upper service hatch',.014)
box(11.16,11.16,11.20,1.47,1.88,2.1,B)
box(11.92,11.16,11.29,.12,1.58,1.88,G)
box(12,11.16,11.42,.14,1.23,.32,L)
rail((13.16,9.83,10.28),(13.16,12.11,10.28))
rail((13.16,12.11,10.28),(11.15,12.11,10.28))
# Industrial detail on the service gauge keeps the driver's eye height legible.
batch('10   Study | truck','Flatbed envelope • 8.06 x 3.40 x 2.92',.035,False)
for j in range(5):
 box(tx+3.979,ty,1.22+j*.075,.047,1.63,.034,P)
for s in [-1,1]:
 box(tx+4.006,ty+s*1.11,1.27,.034,.472,.303,K)
 for j in range(2):box(tx+4.02,ty+s*1.1,1.21+j*.139,.012,.401,.081,L)
 beam((tx+3.94,ty+s*1.1,1.72),(tx+3.94,ty+s*.40,1.94),.035,.04,B)
 box(tx+3.97,ty+s*1.34,2.13,.118,.082,.95,A)
 box(tx+3.58,ty+s*1.59,1.94,.18,.21,.45,B)
 box(tx+3.5,ty+s*1.55,2.18,.083,.212,.102,B)
 box(tx+2.48,ty+s*1.52,1.22,1.98,.094,.55,A)
 box(tx+2.05,ty+s*1.58,1.4,.26,.071,.08,B)
 for i in [-3.18,-1.85,2.6]:
  rod((tx+i,ty+s*1.694,.52),(tx+i,ty+s*1.7,.52),.155,B,14)
 for i in range(7):
  box(tx-3.62+.68*i,ty+1.606*s,1.03,.26,.042,.082,L)
box(tx+3.84,ty,2.6,.36,2.84,.085,B)
box(tx+3.95,ty,2.05,.068,.073,.88,B)
box(tx+2.34,ty,2.86,1.74,2.13,.12,A)

if refined:
 profile('portal.py')
 profile('mantle.py')
def flush():
 for (group,name,bevel,solid),(v,f,m) in store.items():
  data=bpy.data.meshes.new(name)
  data.from_pydata(v,[],f);data.update()
  mats=list(dict.fromkeys(m))
  for mat in mats:data.materials.append(mat)
  data.polygons.foreach_set('material_index',[mats.index(mat) for mat in m])
  ob=addobj(name,data,group)
  ob['depot_static']=solid
  if bevel:
   mod=ob.modifiers.new('Edge break','BEVEL');mod.width=bevel;mod.segments=2;mod.limit_method='ANGLE'
 store.clear()
flush()
def txt(msg,origin,angle,size,mat,group='09   Side galleries'):
 d=bpy.data.curves.new(msg,'FONT');d.body=msg;d.align_x='CENTER';d.align_y='CENTER';d.size=size;d.extrude=.009;d.bevel_depth=.003
 d.materials.append(mat);ob=addobj(msg,d,group);ob.rotation_euler=angle;ob.location=origin
for sg in [-1,1]:
 txt('F  0  1',(sg*15.99,7.5,6.68),(pi/2,0,sg*pi/2),.83,W)
txt('V T X',(-11.12,-2.586,8.34),(pi/2,0,0),.53,W)
txt('01',(0,-15.34,7.626),(0,0,0),1.31,W,'03   Landing table')
txt('F R E I G H T     /     0 1',(0,-21.55,7.157),(pi/2,0,0),.264,W,'03   Landing table')
# Retain original vertices and hierarchy for the parked reference. The inputs
# are embedded. No material, vehicle or world file is written back.
with bpy.data.libraries.load(str(dest/'Phantom.blend'),link=False) as (a,b):b.collections=['Phantom']
c=b.collections[0];S.collection.children.link(c);c.name='11   Study | Phantom A10-D'
air=c.all_objects.get('Phantom')
assert air and air.type=='EMPTY'
air.rotation_euler.z=pi/2;air.location=(0,-12,10.1255)
for o in c.all_objects:
 if o.type=='MESH':
  o['source_finishes']=json.dumps([slot.name for slot in o.material_slots])
  for slot in o.material_slots:slot.material=K if any(k in slot.name.lower() for k in ('tyre','glass','tire','rubber','canopy','tint','windscreen','black')) else F
  if not len(o.material_slots):o.data.materials.append(F)
bpy.ops.object.select_all(action='DESELECT')
glb=repo/'assets/vtx_ovb/cargo/C06_200kg_bulk_crate.glb'
assert hashlib.sha256(glb.read_bytes()).hexdigest()=='97dc494a85dece7519f88121e778718db346a1ce103f1da0ae0d1175fb0e6dd1'
before=set(bpy.data.objects)
bpy.ops.import_scene.gltf(filepath=str(glb))
parts=set(bpy.data.objects)-before
cargo=addobj('C06 | 200 kg • pose guide',None,'12   Study | single load')
for o in parts:
 if not o.parent:o.parent=cargo
 for a in list(o.users_collection):a.objects.unlink(o)
 coll('12   Study | single load').objects.link(o)
cargo.location=(0,7.5,1.15)
batch('13   Study | arrival cable','Handoff guide only',0,False)
rod((0,-12,8.1132),(0,-12,9.6955),.024,B)
rod((0,-12,8.1132),(0,-12,8.23),.14,A)
flush()
def lamp(name,position,target,kind,power,radius):
 d=bpy.data.lights.new(name,kind);d.energy=power
 if kind=='SUN':d.angle=radius
 if kind=='AREA':d.shape='DISK';d.size=radius
 o=addobj(name,d,'14   Studio');o.location=position
 o.rotation_euler=(V(target)-o.location).to_track_quat('-Z','Y').to_euler()
 return o
lamp('Key',(22,-35,44),(0,0,0),'SUN',3.0,.144)
lamp('Road bounce',(18,4,4.73),(0,8,1.8),'AREA',570,4)
lamp('Well skylight',(0,7.5,13.25),(0,7.5,0),'AREA',980,3.8)
lamp('Reverse side softbox',(-31,2,34),(0,0,8),'AREA',6700,23)
def cam(key,loc,focus,focal=44,ortho=None):
 data=bpy.data.cameras.new(key);ob=addobj(key,data,'15   Views')
 ob.location=loc;ob.rotation_euler=(V(focus)-V(loc)).to_track_quat('-Z','Y').to_euler()
 data.lens=focal;data.clip_end=500
 if ortho:data.type='ORTHO';data.ortho_scale=ortho
 return ob
S.camera=cam('Approach',(26,-51,22.4),(0,-3.6,8.3),40)
cam('Ground',(31,1.9,1.8),(13,7.42,5.02),27)
cam('Section',(-76,-12,19),(0,-1,7.5),44,56)
cam('Plan',(0,-2,91),(0,-2,0),44,99)
S['Scale']='Metres, +Y uphill, +X departure road'
S['Handoff']='Design poses only. C06 moves once. -60 approach, 1 deposit, 40 clear, 80 pickup, 140 cross, 185 load, 202 depart, 295 exit.'
def key(o,frame,p):
 o.location=p;o.keyframe_insert(data_path='location',frame=frame)
for f,p in [(-60,(0,-38,14.1255)),(-15,(0,-15,11.6255)),(1,(0,-12,10.1255)),(12,(0,-12,10.1255)),(32,(0,-26,13)),(50,(0,-48,18)),(250,(0,-48,18))]:key(air,f,p)
for f,p in [(-60,(0,-38,11.6)),(-15,(0,-15,9.1)),(1,(0,-12,7.6)),(80,(0,-12,7.6)),(100,(0,-12,10.0)),(140,(0,7.5,10.0)),(185,(0,7.5,1.15)),(202,(0,7.5,1.15)),(238,(15,7.5,1.15))]:key(cargo,f,p)
crane=bpy.data.objects['Bridge | local Y 7.50 • pickup after aircraft exit']
# Split the hanging line off the bridge to avoid a rigid hoist.
bm=bmesh.new();bm.from_mesh(crane.data);bmesh.ops.delete(bm,geom=[v for v in bm.verts if v.co.z<14],context='VERTS');bm.to_mesh(crane.data);bm.free()
batch('06   Travelling crane','Reeving',0,False)
for x in [-.148,.148]:rod((x,0,0),(x,0,1),.031,B)
batch('06   Travelling crane','Pickup shoe',.015,False)
rod((0,0,0),(0,0,.16),.16,H,24);box(0,0,.35,.53,.37,.41,H)
flush()
shoe=bpy.data.objects['Pickup shoe'];lines=bpy.data.objects['Reeving']
for f,y,z in [(1,7.5,14.3),(40,7.5,14.3),(65,-12,14.3),(80,-12,8.1132),(100,-12,10.5132),(140,7.5,10.5132),(185,7.5,1.6632),(191,7.5,1.6632),(201,7.5,9.6),(240,7.5,9.6)]:
 key(crane,f,(0,y-7.5,0));key(shoe,f,(0,y,z));key(lines,f,(0,y,z+.52));lines.scale=(1,1,16.55-z-.52);lines.keyframe_insert(data_path='scale',frame=f)
truck=next(iter(coll('10   Study | truck').objects))
for f in [-60,202,238]:
 key(truck,f,(0 if f<=202 else 15,0,0))
for f in range(238,296):
 station=16.25+(f-238)*.41
 x,y,a=roadpath(station)
 pose=V((x,y,0));rot=Matrix.Rotation(a,3,'Z')
 key(truck,f,pose-rot@V((tx,ty,0)))
 key(cargo,f,pose+rot@V((-tx,0,1.15)))
 for moving in [truck,cargo]:
  moving.rotation_euler.z=a;moving.keyframe_insert(data_path='rotation_euler',frame=f)
for o in coll('13   Study | arrival cable').objects:
 for f,offset in [(-60,(0,-26,4)),(-15,(0,-3,1.5)),(1,(0,0,0))]:key(o,f,offset)
 for f in [1,12,13,240]:
  o.hide_render=f>=13;o.keyframe_insert(data_path='hide_render',frame=f)
  o.scale=(1,1,1) if f<13 else (0,0,0);o.keyframe_insert(data_path='scale',frame=f)
for o in [crane,shoe,lines,cargo,truck,air,*list(coll('13   Study | arrival cable').objects)]:
 act=o.animation_data.action
 for layer in act.layers:
  for strip in layer.strips:
   for channel in strip.channelbags:
    for curve in channel.fcurves:
     for k in curve.keyframe_points:k.interpolation='LINEAR'
for f,t in [(-60,'Approach'),(1,'Deposit'),(40,'Aircraft clear'),(80,'Hook'),(100,'Traverse'),(140,'Lower'),(185,'Load'),(238,'Exit portal'),(265,'Bend'),(295,'Clear')]:S.timeline_markers.new(t,frame=f)
S.frame_start=-60;S.frame_end=295;S.frame_set(1)
bpy.ops.object.select_all(action='DESELECT')
bpy.ops.outliner.orphans_purge(do_recursive=True)
for screen in bpy.data.screens:
 for area in screen.areas:
  if area.type=='VIEW_3D':
   space=area.spaces.active;space.overlay.show_overlays=False;space.region_3d.view_perspective='CAMERA'
   space.region_3d.view_camera_zoom=7;space.shading.color_type='MATERIAL';space.shading.show_cavity=True
S.render.filepath='//view.png'
bpy.context.preferences.filepaths.save_version=0
bpy.ops.wm.save_as_mainfile(filepath=str(dest/'VTX-Freight.blend'),compress=True)
