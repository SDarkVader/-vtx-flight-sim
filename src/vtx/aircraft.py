"""Mass-bearing P0-V4 experimental multibody plant with a shadow damping study.

MuJoCo integrates the free airframe, two-axis nacelles, spinning rotors/shafts,
occupied cabin gimbal and six sliding gear bodies. Motor/constraint reactions
are internal. Aerodynamic loads and ground/obstacle contact are external.
"""
from __future__ import annotations
import hashlib
import copy
import json
import math
from pathlib import Path
import xml.etree.ElementTree as ET
import mujoco as mj
import numpy as np
from ._rotation import Rotation
from .aero import BladeElementModel, ideal_hover
from .atmosphere import standard_air_density
from .world import TestWorld
from .r6_historical_valley import R6_HISTORICAL_VARIANT, R6_HISTORICAL_ENVIRONMENT
from .governor import ShaftGovernor
from .training_assist import assisted_collective

ROOT=Path(__file__).resolve().parents[2]
LEDGER_PATH=ROOT/'evidence/source/airframe_ledger.json'
LEDGER_R4_PATH=ROOT/'evidence/source/airframe_ledger_r4.json'
LEDGER_R6_PATH=ROOT/'evidence/source/airframe_ledger_r6.json'
DT=.0025
G=9.80665
CABIN_PASSIVE_DAMPING=80.  # Nm/(rad/s), proposed joint damper; not measured hardware.
CABIN_LEVEL_RATE_GAIN=1600.  # Nm/(rad/s), proposed inertial-rate feedback.
CABIN_TARGET_RATE_DEG_S=45.  # commanded joint target slew; motor limits still apply.

# Preserve the original historical XML's shaft axes and cone coefficients.
# LAPACK/libm can differ in their last bits; current aircraft retain their recipe.
_RECORDED_SHAFT_AXES = {
    'shaft1': '1 6.00096648316e-16 0',
    'shaft2': '-2.66709591794e-16 1 0',
    'shaft3': '-1 -7.3345141839e-16 -0',
    'shaft4': '3.4256045266e-15 -1 -0',
}
_RECORDED_CONE_COEFFICIENTS = (
    ('1.0', '0.0'),
    ('0.9807852804032304', '0.19509032201612825'),
    ('0.9238795325112867', '0.3826834323650898'),
    ('0.8314696123025452', '0.5555702330196022'),
    ('0.7071067811865476', '0.7071067811865476'),
    ('0.5555702330196023', '0.8314696123025452'),
    ('0.38268343236508984', '0.9238795325112867'),
    ('0.19509032201612833', '0.9807852804032304'),
    ('6.123233995736766e-17', '1.0'),
    ('-0.1950903220161282', '0.9807852804032304'),
    ('-0.3826834323650897', '0.9238795325112867'),
    ('-0.555570233019602', '0.8314696123025453'),
    ('-0.7071067811865475', '0.7071067811865476'),
    ('-0.8314696123025453', '0.5555702330196022'),
    ('-0.9238795325112867', '0.3826834323650899'),
    ('-0.9807852804032304', '0.1950903220161286'),
)


def _cylinder_inertia(mass,r,h):
    ixx=mass*(3*r*r+h*h)/12.
    izz=.5*mass*r*r
    return [[ixx,0.,0.],[0.,ixx,0.],[0.,0.,izz]]


def _box_inertia(mass,lx,ly,lz):
    return [
        [mass*(ly*ly+lz*lz)/12.,0.,0.],
        [0.,mass*(lx*lx+lz*lz)/12.,0.],
        [0.,0.,mass*(lx*lx+ly*ly)/12.],
    ]


def proposed_variator_components():
    """Candidate variable-ratio drive hardware envelope & mass/inertia ledger (Task 01).

    Status: PROPOSED_VARIATOR_ARCHITECTURE_CANDIDATE (not in source CAD).
    Places coaxial 20:60 4-planet epicyclic variator (Ø220x120mm, 8.5kg) +
    EMRAX 268 axial-flux motor-generator (Ø268x91mm, 20.5kg) at the base of
    each vertical column F1..F4 (r=2.600m, z=0.660..0.881m), plus twin dual-channel
    SiC inverters (2x9.5kg) and twin DC-bus/cooling/lube modules (2x7.0kg) in
    the lower truss bay at (±0.650, ±0.650, 0.300m). Total net delta: +149.0 kg.
    """
    items=[]
    cols=[(1,2.6,0.),(2,0.,2.6),(3,-2.6,0.),(4,0.,-2.6)]
    for i,px,py in cols:
        items.append(dict(
            id=f'proposed-variator-diff-f{i}',
            name=f'PROPOSED P03 | F{i} 20:60 4-planet epicyclic variator',
            body='airframe',
            kind='cylinder',
            centroid_m=[px,py,0.720],
            radius_m=0.110,
            length_m=0.120,
            bounds_m=[[px-0.110,py-0.110,0.660],[px+0.110,py+0.110,0.780]],
            mass_kg=8.50,
            uncertainty_kg=1.50,
            inertia_centroid_kg_m2=_cylinder_inertia(8.50,0.110,0.120),
            status='PROPOSED_CANDIDATE_ENVELOPE_UNQUALIFIED',
        ))
        items.append(dict(
            id=f'proposed-variator-mg-f{i}',
            name=f'PROPOSED P03 | F{i} EMRAX 268 motor-generator',
            body='airframe',
            kind='cylinder',
            centroid_m=[px,py,0.8355],
            radius_m=0.134,
            length_m=0.091,
            bounds_m=[[px-0.134,py-0.134,0.790],[px+0.134,py+0.134,0.881]],
            mass_kg=20.50,
            uncertainty_kg=1.00,
            inertia_centroid_kg_m2=_cylinder_inertia(20.50,0.134,0.091),
            status='PROPOSED_CANDIDATE_DATASHEET_EMRAX268',
        ))
    bay_boxes=[
        ('proposed-variator-inv-1','PROPOSED P11 | Dual SiC trim inverter F1/F4',[+0.820,-0.380,0.380],[0.300,0.220,0.120],9.50,1.50),
        ('proposed-variator-inv-2','PROPOSED P11 | Dual SiC trim inverter F2/F3',[-0.820,+0.380,0.380],[0.300,0.220,0.120],9.50,1.50),
        ('proposed-variator-aux-1','PROPOSED P03 | Regenerative DC link & oil/coolant pump A',[-0.820,-0.380,0.380],[0.260,0.200,0.140],7.00,1.50),
        ('proposed-variator-aux-2','PROPOSED P03 | Regenerative DC link & oil/coolant pump B',[+0.820,+0.380,0.380],[0.260,0.200,0.140],7.00,1.50),
    ]
    for cid,cname,center,dims,mass,unc in bay_boxes:
        lx,ly,lz=dims
        cx,cy,cz=center
        items.append(dict(
            id=cid,
            name=cname,
            body='airframe',
            kind='box',
            centroid_m=center,
            dimensions_m=dims,
            bounds_m=[[cx-lx/2,cy-ly/2,cz-lz/2],[cx+lx/2,cy+ly/2,cz+lz/2]],
            mass_kg=mass,
            uncertainty_kg=unc,
            inertia_centroid_kg_m2=_box_inertia(mass,lx,ly,lz),
            status='PROPOSED_CANDIDATE_ENVELOPE_UNQUALIFIED',
        ))
    return items


def fmt(v):return ' '.join(f'{float(x):.12g}' for x in np.asarray(v).ravel())

def cabin_level_target(air_rotation,yaw):
    """Joint angles for an upright cabin at the requested relative heading."""
    heading=air_rotation.as_euler('xyz')[2]+yaw
    relative=(air_rotation.inv()*Rotation.from_euler('z',heading)).as_euler('XYZ')
    return np.clip(relative,[-math.radians(15),-math.radians(15),-math.pi],
                   [math.radians(15),math.radians(15),math.pi])


def inertial(parent,info,pivot):
    j=np.array(info['inertia_centroid_kg_m2'])
    ET.SubElement(parent,'inertial',mass=str(info['mass_kg']),
                  pos=fmt(np.array(info['centroid_m'])-pivot),
                  fullinertia=fmt([j[0,0],j[1,1],j[2,2],j[0,1],j[0,2],j[1,2]]))


def build_model(ledger,world,gear_variant='baseline',fuel_kg=60.,rpm=800.,tank_fuel_kg=None,variator_package=False,boundary_floor=True,historical_xml=False):
    xml=ET.Element('mujoco',model='VTX-P0-V4A-experimental')
    ET.SubElement(xml,'compiler',angle='radian',autolimits='true',inertiafromgeom='false',fusestatic='false')
    ET.SubElement(xml,'option',timestep=str(DT),gravity=f'0 0 {-G}',integrator='implicit',
                  solver='Newton',iterations='50',tolerance='1e-10',cone='elliptic',jacobian='dense')
    size=ET.SubElement(xml,'size',njmax='4000',nconmax='2000')
    default=ET.SubElement(xml,'default')
    ET.SubElement(default,'geom',friction='.75 .005 .0001',condim='4',solref='.008 1',solimp='.98 .999 .001',density='0',margin='.001')
    ET.SubElement(default,'joint',damping='0',armature='0')
    asset=ET.SubElement(xml,'asset')
    terrain_scale = getattr(world, 'height_scale_m', 70)
    ET.SubElement(asset,'hfield',name='terrain',nrow=str(world.n),ncol=str(world.n),size=f'{world.half} {world.half} {terrain_scale} 2')
    wb=ET.SubElement(xml,'worldbody')
    ET.SubElement(wb,'geom',name='terrain',type='hfield',hfield='terrain',contype='1',conaffinity='2')
    if hasattr(world, 'add_contact_geometry'):
        world.add_contact_geometry(asset, wb)
    # Current variants retain the later floor; the named historical candidate
    # deliberately reproduces the earlier no-floor collision geometry.
    if boundary_floor:
        ET.SubElement(wb, 'geom', name='boundary_floor', type='plane', pos='0 0 -0.2', size='0 0 0.1', contype='1', conaffinity='2')
    for o in world.obstacles:
        if o['kind']=='mesh':
            from .scenery_mesh import add_static_mesh
            add_static_mesh(asset,wb,o,name=o['id'],contype='1',conaffinity='2')
            continue
        args=dict(name=o['id'],type=o['kind'],pos=fmt(o['center']),contype='1',conaffinity='2')
        args['size']=fmt(o['half']) if o['kind']=='box' else fmt([o['half'][0],o['half'][2]])
        ET.SubElement(wb,'geom',**args)
    air=ET.SubElement(wb,'body',name='airframe',pos='0 0 0')
    ET.SubElement(air,'freejoint',name='free')
    inertial(air,ledger['bodies']['airframe'],np.zeros(3))
    bodies={'airframe':air};pivots={k:np.array(v['pivot_m']) for k,v in ledger['bodies'].items()}
    for name,info in ledger['bodies'].items():
        if name=='airframe':continue
        parent=air;relative=pivots[name]
        if name.startswith('rotor'):
            parent=bodies['nacelle'+name[-1]];relative=pivots[name]-pivots['nacelle'+name[-1]]
        b=ET.SubElement(parent,'body',name=name,pos=fmt(relative))
        bodies[name]=b
        inertial(b,info,pivots[name])
        if name.startswith('nacelle') or name=='cabin':
            # Two serial hinge coordinates at the measured common pivot.
            # No massive outer bearing ring is invented where the source rig is empty.
            limit=math.radians(20 if name!='cabin' else 15)
            for axis in ('xyz' if name=='cabin' else 'xy'):
                bound=math.pi if axis=='z' else limit
                args=dict(name=name+'_'+axis,type='hinge',axis={'x':'1 0 0','y':'0 1 0','z':'0 0 1'}[axis],range=fmt([-bound,bound]))
                if name=='cabin':args['damping']=str(CABIN_PASSIVE_DAMPING)
                ET.SubElement(b,'joint',**args)
        elif name.startswith('rotor'):
            ET.SubElement(b,'joint',name=name+'_spin',type='hinge',axis='0 0 1',limited='false')
        elif name.startswith('shaft'):
            if historical_xml:
                axis = _RECORDED_SHAFT_AXES[name]
            else:
                j_mat=np.array(info['inertia_centroid_kg_m2'])
                _,vecs=np.linalg.eigh(j_mat)
                a=vecs[:,0].copy();a[2]=0;a/=np.linalg.norm(a)
                if np.dot(a[:2],info['centroid_m'][:2])<0:a=-a
                axis = fmt(a)
            ET.SubElement(b,'joint',name=name+'_spin',type='hinge',axis=axis,limited='false')
        elif name.startswith('gear'):
            # Same physical gear hardware across loading/lightening studies.
            effective_mass=ledger.get('gear_design_reference_mass_kg',ledger['empty']['mass_kg']+170+60)/6
            stiffness=effective_mass*G/(.25/4)
            ratio=.55 if gear_variant=='baseline' else 1.
            damping=2*ratio*math.sqrt(stiffness*effective_mass)
            ET.SubElement(b,'joint',name=name+'_stroke',type='slide',axis='0 0 1',range='0 .25',stiffness=str(stiffness),damping=str(damping),springref='0')
    # Explicit crew ballast model tied to the source seat geometry. No human
    # anthropometric measurement is claimed: ellipsoid distribution is provisional.
    for i,x in enumerate([-.3,.3]):
        b=ET.SubElement(bodies['cabin'],'body',name=f'occupant{i+1}',pos=fmt(np.array([x,.02,1.445])-pivots['cabin']))
        radii=np.array([.2,.16,.45]);j=85/5*(np.sum(radii*radii)-radii*radii)
        ET.SubElement(b,'inertial',mass='85',pos='0 0 0',diaginertia=fmt(j))
    tank_masses=[fuel_kg/4.]*4 if tank_fuel_kg is None else [float(x) for x in tank_fuel_kg]
    for i,t in enumerate(ledger['tanks']):
        pos=np.array(t['centroid_m']);axis=np.array(t['axis']);mass=max(tank_masses[i],1e-9)
        r,L=.18,.48
        jp=.5*mass*r*r; jt=mass*(3*r*r+L*L)/12
        tensor=jt*np.eye(3)+(jp-jt)*np.outer(axis,axis)
        info=dict(mass_kg=mass,centroid_m=pos.tolist(),inertia_centroid_kg_m2=tensor.tolist())
        b=ET.SubElement(air,'body',name=f'fuel{i+1}',pos=fmt(pos))
        inertial(b,info,pos)
    if variator_package:
        for comp in proposed_variator_components():
            pos=np.array(comp['centroid_m'])
            b=ET.SubElement(air,'body',name=comp['id'],pos=fmt(pos))
            inertial(b,comp,pos)
    # Colliders are traceable, disclosed OBB/capsule/swept-envelope derivatives.
    # Aircraft self-contact is screened separately; assembly interfaces overlap
    # intentionally in concept geometry, so blanket convex self-contact is invalid.
    for i,p in enumerate(ledger['parts']):
        name=p['body'];b=bodies[name];pivot=pivots[name]
        if name in ['cabin'] or name.startswith('rotor'):continue
        if name.startswith('gear') and 'contact foot' not in p['name']:continue
        if 'blade' in p['name'] or 'stator' in p['name']:continue
        lo,hi=np.array(p['bounds_m']);half=np.array(p['obb_half_m'])
        if max(half)<.025:continue
        center=np.array(p['obb_center_m'])-pivot
        rot=np.array(p['obb_rotation']);q=np.zeros(4);mj.mju_mat2Quat(q,rot.ravel())
        args=dict(name=f'part_{i}',contype='2',conaffinity='1',group='1',rgba='.35 .4 .45 1')
        # Annular ducts and load rings remain open collision shapes.
        annular=('duct' in p['name'] or 'ring' in p['name'].lower()) and (hi[0]-lo[0]>.5) and abs((hi[0]-lo[0])-(hi[1]-lo[1]))<.15
        if annular:
            radius=((hi[0]-lo[0])+(hi[1]-lo[1]))/4
            thickness=max(.018,min((hi[2]-lo[2])/2,.065))
            radius=max(.1,radius-thickness)
            z=(hi[2]+lo[2])/2
            for seg in range(20):
                a=2*math.pi*seg/20;c=2*math.pi*(seg+1)/20
                pts=np.array([[radius*math.cos(a),radius*math.sin(a),z],[radius*math.cos(c),radius*math.sin(c),z]])
                pts[:,:2]+=(lo[:2]+hi[:2])/2
                pts-=pivot
                ET.SubElement(b,'geom',**{**args,'name':f'part_{i}_{seg}'},type='capsule',fromto=fmt(pts),size=str(thickness))
        else:
            ET.SubElement(b,'geom',**args,type='box',pos=fmt(center),quat=fmt(q),size=fmt(np.maximum(half,.003)))
    ET.SubElement(bodies['cabin'],'geom',name='cabin_shell',type='sphere',pos='0 0 0',size='.95',contype='2',conaffinity='1',group='1')
    for i in range(1,5):
        ET.SubElement(bodies[f'rotor{i}'],'geom',name=f'rotor_disk{i}',type='cylinder',size=fmt([ledger['blade']['radius_m'],.044]),contype='2',conaffinity='1',group='1',friction='.8 .04 .001')
    tendons=ET.SubElement(xml,'tendon')
    for i in range(1,5):
        pivot=pivots[f'nacelle{i}']
        for index in range(2):
            mount=ledger['mechanism']['nacelle_actuators'][index]
            tip=np.array(mount['tip_m']);base=np.array(mount['root_m'])
            root_site=f'ema{i}_{index}_root';tip_site=f'ema{i}_{index}_tip'
            ET.SubElement(air,'site',name=root_site,pos=fmt(pivot+base),size='.01')
            ET.SubElement(bodies[f'nacelle{i}'],'site',name=tip_site,pos=fmt(tip),size='.01')
            tendon=ET.SubElement(tendons,'spatial',name=f'ema{i}_{index}',width='.01')
            ET.SubElement(tendon,'site',site=root_site);ET.SubElement(tendon,'site',site=tip_site)
    # Keep actuator tendons first; the stops couple the two tilt joints.
    cone_limit=math.radians(20)*math.cos(math.pi/32)
    for i in range(1,5):
        for k in range(16):
            a=k*math.pi/16
            stop=ET.SubElement(tendons,'fixed',name=f'nacelle{i}_cone{k}',limited='true',
                               range=fmt([-cone_limit,cone_limit]),solreflimit='.005 1',solimplimit='.99 .999 .001')
            coefficients = _RECORDED_CONE_COEFFICIENTS[k] if historical_xml else (str(math.cos(a)), str(math.sin(a)))
            ET.SubElement(stop,'joint',joint=f'nacelle{i}_x',coef=coefficients[0])
            ET.SubElement(stop,'joint',joint=f'nacelle{i}_y',coef=coefficients[1])
    eq=ET.SubElement(xml,'equality')
    senses=[1,-1,1,-1]
    for i in range(2,5):
        ET.SubElement(eq,'joint',name=f'branch{i}',joint1=f'rotor{i}_spin',joint2='rotor1_spin',polycoef=fmt([0,senses[i-1],0,0,0]),solref='.003 1')
    for i in range(1,5):
        ET.SubElement(eq,'joint',name=f'highspeed_branch{i}',joint1=f'shaft{i}_spin',joint2='rotor1_spin',polycoef=fmt([0,6016/rpm*senses[i-1],0,0,0]),solref='.003 1')
    sensor=ET.SubElement(xml,'sensor')
    ET.SubElement(sensor,'subtreeangmom',name='total_H',body='airframe')
    ET.SubElement(sensor,'subtreelinvel',name='total_v',body='airframe')
    ET.SubElement(sensor,'subtreecom',name='total_cg',body='airframe')
    if getattr(world,'moving_scenery',False):
        from .scenery_mesh import finish_scenery
        finish_scenery(xml,wb)
    text=ET.tostring(xml,encoding='unicode')
    model=mj.MjModel.from_xml_string(text)
    if hasattr(world, 'load_contact_geometry'):
        world.load_contact_geometry(model)
    else:
        model.hfield_data[:]=(world.heights/terrain_scale).ravel()
    return model,text


class Aircraft:
    def __init__(self,world=None,gear_variant='baseline',rpm=800.,fuel_kg=60.,airframe_variant='light',governor_mode='pi',engine_power_limit_kw=469.8,tank_fuel_kg=None,atmosphere_model='constant',wind_world_mps=(0.,0.,0.)):
        if tank_fuel_kg is not None:
            if len(tank_fuel_kg)!=4 or any((not math.isfinite(x) or x<0 or x>27.5) for x in tank_fuel_kg):
                raise ValueError('Each tank fuel load must be finite and between 0 and 27.5 kg')
            fuel_kg=float(sum(tank_fuel_kg))
        if not math.isfinite(fuel_kg) or not 0<fuel_kg<=110:raise ValueError('Initial fuel must be positive and at most110kg')
        if not math.isfinite(engine_power_limit_kw) or not 10<=engine_power_limit_kw<=469.8:raise ValueError('Engine power limit must be10–469.8kW')
        self.engine_power_limit_w=engine_power_limit_kw*1000
        if airframe_variant=='baseline':
            ledger_path=LEDGER_R4_PATH
            render_asset='/assets/airframe-r4.glb'
        elif airframe_variant in ('r6','r6_variator',R6_HISTORICAL_VARIANT):
            ledger_path=LEDGER_R6_PATH
            render_asset='/assets/airframe-r6.glb'
        else:
            ledger_path=LEDGER_PATH
            render_asset='/assets/airframe-live.glb'
        self.variator_package=(airframe_variant=='r6_variator')
        self.ledger=json.loads(ledger_path.read_text())
        self.airframe_variant=airframe_variant
        self.world=world or TestWorld()
        historical=(airframe_variant==R6_HISTORICAL_VARIANT)
        if historical and getattr(self.world,'environment_key',None)!=R6_HISTORICAL_ENVIRONMENT:
            raise ValueError('Historical R6 candidate requires its explicitly identified 3 November valley')
        self.gear_variant=gear_variant;self.reference_rpm=float(rpm)
        self.model,self.xml=build_model(self.ledger,self.world,gear_variant,fuel_kg,rpm,tank_fuel_kg=tank_fuel_kg,variator_package=self.variator_package,boundary_floor=not historical,historical_xml=historical)
        self.data=mj.MjData(self.model)
        from .scenery_mesh import native_scenery
        self.scenery=native_scenery(self.model,self.data,self.world)
        self.contact_step = getattr(self.world, 'contact_step', mj.mj_step)
        self.bids={name:mj.mj_name2id(self.model,mj.mjtObj.mjOBJ_BODY,name) for name in self.ledger['bodies']}
        self.foot_geoms=[i for i in range(self.model.ngeom) if (mj.mj_id2name(self.model,mj.mjtObj.mjOBJ_BODY,int(self.model.geom_bodyid[i])) or '').startswith('gear')]
        self.jids={mj.mj_id2name(self.model,mj.mjtObj.mjOBJ_JOINT,i):i for i in range(self.model.njnt)}
        self.qadr={n:int(self.model.jnt_qposadr[i]) for n,i in self.jids.items()}
        self.vadr={n:int(self.model.jnt_dofadr[i]) for n,i in self.jids.items()}
        self.aero=BladeElementModel(self.ledger['blade'])
        self.command=dict(engine=0.,collective_deg=[0.]*4,tilt_deg=[[0.,0.] for _ in range(4)],cabin_deg=[0.,0.,0.],cabin_level=True)
        self.stability_assist=0.;self.assisted_collective_deg=[0.]*4
        # Experimental live test wire, disabled by default. Operator opt-in only.
        self._bench_apply_experimental_assist=False
        self.pitch=np.zeros(4);self.target_angles=np.zeros((4,2));self.cabin_target=np.zeros(3)
        self.cabin_level_limited=False
        self.actuator_telemetry={'nacelle':[[{},{}] for _ in range(4)],'cabin':{}}
        self.engine_spool=0.
        self.fuel=np.full(4,fuel_kg/4) if tank_fuel_kg is None else np.array([float(x) for x in tank_fuel_kg],dtype=float)
        self.governor=ShaftGovernor(governor_mode)
        self.fuel_initial=np.maximum(self.fuel.copy(),1e-9);self.fuel_bids=[mj.mj_name2id(self.model,mj.mjtObj.mjOBJ_BODY,f'fuel{i}') for i in range(1,5)]
        self.initial_fuel_inertia=self.model.body_inertia[self.fuel_bids].copy()
        if atmosphere_model not in ('constant','isa'):raise ValueError('Unknown atmosphere model')
        self.atmosphere_model=atmosphere_model
        self.set_wind(wind_world_mps)
        self.rotors=[dict(thrust_n=0.,torque_nm=0.,induced_mps=0.,max_alpha_deg=0.) for _ in range(4)]
        self.integrity=np.ones(4)
        self.power=dict(engine_w=0.,rotor_aero_w=0.,servo_w=0.,gear_loss_w=0.,fuel_chemical_w=0.)
        self.energy=dict(engine_j=0.,rotor_aero_j=0.,gear_loss_j=0.,servo_j=0.,fuel_chemical_j=0.)
        self.events=[];self.flags=set();self.crashed=False;self.max_alt=0.;self.max_impact_n=0.
        self.max_gear_load_n=0.;self.max_nongear_impact_n=0.
        self.step_count=0;self.last_mass_update=0.;self.last_collision=None
        self.provenance={
            'revision':self.ledger['revision']+('+variator-candidate' if self.variator_package else ''),
            'ledger_sha256':hashlib.sha256(ledger_path.read_bytes()).hexdigest(),
            'airframe_variant':airframe_variant,'render_asset':render_asset,
            'variator_package':self.variator_package,
            'initial_fuel_kg':float(fuel_kg),
            'initial_tank_fuel_kg':self.fuel.tolist(),
            'cabin_gimbal':'Proposed yaw ±180°, roll/pitch ±15°, passive joint dampers and powered level assistance using cabin inertial-rate feedback; travel, torque, target-rate and power limits prevent guaranteed leveling',
            'engine_power_limit_kw':float(engine_power_limit_kw),'propulsion_revision':'P0-V4A-power-r1',
            'exhaust_lift':dict(status='CALIBRATION_BLOCKED',applied_force_n=0.,
                reason='Installed exhaust airflow/state, duct mass and shaft backpressure penalty unknown'),
            'shaft_governor':dict(mode=governor_mode,kp_nm_per_rad_s=180.,integral_time_s=2.,
                status='Proposed local RPM regulation; no attitude/height/navigation feedback'),
            'physics':'MuJoCo '+mj.__version__,'dt_s':DT,'aero_rate_hz':100,
            'physics_revision':'audit-fixes-20261103-r3',
            'physics_revision_changes':['body-axis assist rates','conserving multi-tank fuel draw',
                                        'fuel-limited final step','implicit integrator','overspeed integral hold',
                                        'optional ISA density and steady wind','gimbal passive damping and powered inertial-rate leveling'],
            'atmosphere_model':atmosphere_model,'wind_world_mps':self.wind.tolist(),
            'gear_variant':gear_variant,'reference_rpm':rpm,'model_xml_sha256':hashlib.sha256(self.xml.encode()).hexdigest(),
            'status':'CALIBRATION_BLOCKED — conditional engineering experiment',
            'hypotheses':dict(mass_distribution=self.ledger['allocation_method'],
                polar='2pi slope; CLmax1.2; stall16deg; CD0.012+0.02CL^2',
                nacelle_torque_limit_nm=1100.,
                pitch_rate_deg_s=4.,pitch_lag_s=.15,nacelle_target_rate_deg_s=5.,engine_spool_s=2.,
                cabin_passive_damping_nm_s_rad=CABIN_PASSIVE_DAMPING,cabin_level_rate_gain_nm_s_rad=CABIN_LEVEL_RATE_GAIN,
                cabin_target_rate_deg_s=CABIN_TARGET_RATE_DEG_S,
                engine_continuous_w=469800.,transmission_efficiency=.95,
                overall_ratio=6016/rpm,rotor_spin_senses=[1,-1,1,-1],
                highspeed_shaft_topology='ideal equivalent ratio; CV/tooth compliance unmodeled',
                installed_torque_limit_nm=484700/(6016*2*math.pi/60),
                sfc_kg_kwh=.4,fuel_density_kg_l=.8,body_CdA_m2=1.65,
                gear='linear spring: static compression quarter stroke; damping ratio '+str(.55 if gear_variant=='baseline' else 1.),
                self_contact='CAD clearance audit; no all-part multibody self-contact',
                structural_failure='rigid load paths; no laminate failure allowables or FEA',
                rotor_map='axial BEMT; duct gain=1; no CFD/interference/edgewise qualification')}
        if historical:
            self.provenance['flight_revision']=dict(
                status='Unpromoted integrated experiment derived from the recorded R6 flight',
                parent_runtime_sha256='951ef3f83e193513e89ba8abc6d1ac34210f9e826620cc6e7d649b8675bb8219',
                evidence=[dict(run_id='20261103T125202-92636c',environment=R6_HISTORICAL_ENVIRONMENT,
                    summary='Recorded hover and transit; supported ending 2.58 m from destination')],
                limitations='Historical world has no boundary floor; original control event log is unavailable and this integrated runtime is not the historical runtime.')
        mj.mj_forward(self.model,self.data)

    def spawn(self,x,y,z):
        """Operator mission setup ONLY, never exposed in the pilot action API."""
        mj.mj_resetData(self.model,self.data)
        lowest=min(p['bounds_m'][0][2] for p in self.ledger['parts'] if 'replaceable contact foot' in p['name'])
        self.data.qpos[:3]=[x,y,z-lowest+.01]
        self.data.qpos[3:7]=[1,0,0,0]
        mj.mj_forward(self.model,self.data)

    def set_command(self,cmd):
        self.command={k:cmd.get(k,self.command[k]) for k in self.command}
        if len(self.command['cabin_deg'])==2:self.command['cabin_deg']=[*self.command['cabin_deg'],0.]

    def joint(self,name):return self.data.qpos[self.qadr[name]],self.data.qvel[self.vadr[name]]

    def set_wind(self,wind_world_mps):
        wind=np.asarray(wind_world_mps,dtype=float)
        if wind.shape!=(3,) or not np.all(np.isfinite(wind)):raise ValueError('Wind must be three finite world-axis m/s components')
        self.wind=wind.copy()
        if hasattr(self,'provenance'):self.provenance['wind_world_mps']=self.wind.tolist()

    def air_density(self,altitude_m):
        if self.atmosphere_model=='constant':return 1.225
        h=float(altitude_m)
        if h < -1000 or h > 20000:self.flags.add('ATMOSPHERE_OUTSIDE_VALID_RANGE')
        return standard_air_density(max(-1000.,min(20000.,h)))

    def ground_clearance(self):
        """Approximate lowest gear clearance using world-only downward rays.

        Gear collision shapes are boxes. Rays from each foot and the airframe
        centre include terrain and obstacles, but do not measure the entire footprint.
        """
        m,d=self.model,self.data
        bottoms=[]
        for geom in self.foot_geoms:
            rotation=d.geom_xmat[geom].reshape(3,3)
            height=float(np.abs(rotation[2,:])@m.geom_size[geom])
            bottoms.append((d.geom_xpos[geom].copy(),height))
        if not bottoms:return None
        lowest=min(float(pos[2]-height) for pos,height in bottoms)
        points=[(pos[0],pos[1],pos[2]-height) for pos,height in bottoms]
        center=d.xpos[self.bids['airframe']]
        points.append((center[0],center[1],lowest))
        group=np.array([1,0,0,0,0,0],dtype=np.uint8)
        distances=[]
        for x,y,z in points:
            gid=np.array([-1],dtype=np.int32)
            distance=mj.mj_ray(m,d,np.array([x,y,z+.1]),np.array([0.,0.,-1.]),group,1,-1,gid)
            if distance>=0:distances.append(max(0.,float(distance)-.1))
        return min(distances) if distances else None

    def servo(self,name,target,limit=1100.):
        q,v=self.joint(name)
        # Local position servo only: no airframe attitude/altitude feedback.
        # Ten local servos share a provisional 5 kW engine-driven supply. With
        # no running engine there is no invented battery/actuator energy.
        supply=self.engine_spool if self.fuel.sum()>1e-12 else 0.
        cap=min(limit*supply,500*supply/max(abs(v),.1))
        damping_rate=v
        if self.command['cabin_level'] and name in ('cabin_x','cabin_y'):
            velocity=np.zeros(6)
            mj.mj_objectVelocity(self.model,self.data,mj.mjtObj.mjOBJ_XBODY,self.bids['cabin'],velocity,0)
            damping_rate=float(velocity[:3]@self.data.xaxis[self.jids[name]])
        gain=CABIN_LEVEL_RATE_GAIN if self.command['cabin_level'] and name in ('cabin_x','cabin_y') else 260.
        requested=float(4200*(target-q)-gain*damping_rate)
        torque=float(np.clip(requested,-cap,cap))
        self.actuator_telemetry['cabin'][name]=dict(request_nm=requested,applied_nm=torque,limit_nm=float(cap),saturated=bool(abs(requested)>cap),damping_rate_rad_s=float(damping_rate))
        self.data.qfrc_applied[self.vadr[name]]+=torque
        return abs(torque*v)

    def refresh_aero(self):
        for i in range(4):
            bid=self.bids[f'rotor{i+1}'];axis=self.data.xmat[bid].reshape(3,3)[:,2]
            self.aero.rho=self.air_density(self.data.xpos[bid,2])
            velocity=np.zeros(6);mj.mj_objectVelocity(self.model,self.data,mj.mjtObj.mjOBJ_BODY,bid,velocity,0)
            relative=velocity[3:]-self.wind
            axial=float(relative@axis)
            rpm=self.joint(f'rotor{i+1}_spin')[1]
            value=self.aero.evaluate(rpm,self.pitch[i],axial)
            if np.linalg.norm(relative-axis*axial)>5:self.flags.add('EDGEWISE_FLOW_UNCALIBRATED')
            if axial<-.5*max(value['induced_mps'],1):self.flags.add('DESCENDING_WAKE_UNCALIBRATED')
            self.rotors[i]={k:v*self.integrity[i] if k in ['thrust_n','torque_nm'] else v for k,v in value.items()}

    def linear_actuator(self,i,index,angles):
        """Local EMA position servo applies equal/opposite forces at real anchors.

        Spatial-tendon Jacobians distribute the physical force through both
        bodies. These are not direct body torques or a flight attitude loop.
        """
        ax,ay=angles
        rx=np.array([[1,0,0],[0,math.cos(ax),-math.sin(ax)],[0,math.sin(ax),math.cos(ax)]])
        ry=np.array([[math.cos(ay),0,math.sin(ay)],[0,1,0],[-math.sin(ay),0,math.cos(ay)]])
        mount=self.ledger['mechanism']['nacelle_actuators'][index]
        tip=np.array(mount['tip_m']);base=np.array(mount['root_m'])
        wanted=np.linalg.norm(rx@ry@tip-base)
        tid=mj.mj_name2id(self.model,mj.mjtObj.mjOBJ_TENDON,f'ema{i}_{index}')
        speed=self.data.ten_velocity[tid]
        supply=self.engine_spool if self.fuel.sum()>1e-12 else 0.
        cap=min(4622*supply,500*supply/max(abs(speed),.01))
        requested=float(67200*(wanted-self.data.ten_length[tid])-4160*speed)
        force=float(np.clip(requested,-cap,cap))
        self.actuator_telemetry['nacelle'][i-1][index]=dict(request_n=requested,applied_n=force,limit_n=float(cap),saturated=bool(abs(requested)>cap))
        # MuJoCo 3.17 stores tendon Jacobians in CSR even when the constraint
        # solver uses dense Jacobians; structure belongs to the model.
        start=int(self.model.ten_J_rowadr[tid]);count=int(self.model.ten_J_rownnz[tid])
        cols=self.model.ten_J_colind[start:start+count]
        self.data.qfrc_applied[cols]+=self.data.ten_J[start:start+count]*force
        return abs(force*speed)

    def step(self):
        m,d=self.model,self.data
        d.qfrc_applied[:]=0.;d.xfrc_applied[:]=0.
        self.engine_spool+=np.clip(self.command['engine']-self.engine_spool,-DT/2,DT/2)
        if self.fuel.sum()<=1e-12:self.engine_spool=0.
        # The first live lift-off showed that the original command rates could
        # build a large roll moment before a counter-command reached the
        # actuators. Keep the same physical ranges, but slew operator inputs
        # slowly enough to observe and counter the response.
        if self.stability_assist and self.step_count%20==0:
            # Body-axis rates: XBODY uses xmat (body frame). mjOBJ_BODY with
            # flg_local rotates into the principal-inertia frame (audit F1).
            body_velocity=np.zeros(6)
            mj.mj_objectVelocity(m,d,mj.mjtObj.mjOBJ_XBODY,self.bids['airframe'],body_velocity,1)
            self.assisted_collective_deg=assisted_collective(self.command['collective_deg'],np.degrees(body_velocity[:3]),self.stability_assist)
        elif not self.stability_assist:self.assisted_collective_deg=list(self.command['collective_deg'])
        pitch_target=self.assisted_collective_deg if self._bench_apply_experimental_assist else self.command['collective_deg']
        self.pitch+=np.clip((np.array(pitch_target)-self.pitch)*DT/.15,-4*DT,4*DT)
        requested=np.radians(self.command['tilt_deg'])
        # Leave a small margin to the polygonal physical stop. This is an
        # actuator target limit, not a direct change to the simulated pose.
        max_target=math.radians(20)*math.cos(math.pi/32)
        lengths=np.linalg.norm(requested,axis=1)
        requested*=np.minimum(1.,max_target/np.maximum(lengths,1e-12))[:,None]
        self.target_angles+=np.clip(requested-self.target_angles,-math.radians(5)*DT,math.radians(5)*DT)
        cabin_requested=np.radians(self.command['cabin_deg']).copy()
        if self.command['cabin_level']:
            air_rotation=Rotation.from_matrix(d.xmat[self.bids['airframe']].reshape(3,3))
            cabin_requested=cabin_level_target(air_rotation,cabin_requested[2])
        self.cabin_level_limited=bool(self.command['cabin_level'] and np.any(np.abs(cabin_requested[:2])>=math.radians(14.99)))
        self.cabin_target+=np.clip(cabin_requested-self.cabin_target,-math.radians(CABIN_TARGET_RATE_DEG_S)*DT,math.radians(CABIN_TARGET_RATE_DEG_S)*DT)
        servo_power=0.
        for i in range(4):
            for index in range(2):servo_power+=self.linear_actuator(i+1,index,self.target_angles[i])
        for j,a in enumerate('xyz'):servo_power+=self.servo(f'cabin_{a}',self.cabin_target[j],600.)
        if self.step_count%4==0:self.refresh_aero()
        aero_power=0.
        for i in range(4):
            bid=self.bids[f'rotor{i+1}'];axis=d.xmat[bid].reshape(3,3)[:,2]
            omega=self.joint(f'rotor{i+1}_spin')[1]
            spin_sign=1 if omega>=0 else -1
            r=self.rotors[i]
            d.xfrc_applied[bid,:3]+=r['thrust_n']*axis
            d.xfrc_applied[bid,3:]+=-spin_sign*r['torque_nm']*axis
            aero_power+=r['torque_nm']*abs(omega)
        # Airframe drag is external atmospheric force, no synthetic rate damping.
        vel=np.zeros(6);mj.mj_objectVelocity(m,d,mj.mjtObj.mjOBJ_BODY,self.bids['airframe'],vel,0)
        v=vel[3:]-self.wind
        density=self.air_density(d.xpos[self.bids['airframe'],2])
        d.xfrc_applied[self.bids['airframe'],:3]+=-.5*density*1.65*np.linalg.norm(v)*v
        omega=self.joint('rotor1_spin')[1]
        target=self.engine_spool*self.reference_rpm*2*math.pi/60
        # A mechanical speed governor is disclosed; it cannot command aircraft pose.
        ratio=6016/self.reference_rpm
        torque_cap=484700/(6016*2*math.pi/60)*ratio*.95*self.engine_spool
        power_cap=max(0.,self.engine_power_limit_w*self.engine_spool-servo_power)
        torque_cap=min(torque_cap,power_cap*.95/max(abs(omega),1.))
        torque=self.governor.update(target,omega,torque_cap,DT,
            powered=self.fuel.sum()>1e-12 and self.command['engine']>0)
        # Nonregenerative servo supply is charged to the prime mover too.
        engine_power=torque*max(omega,0)/.95+servo_power
        burn=engine_power/3.6e6*.4*DT
        available=float(self.fuel.sum())
        if burn>available and burn>0:
            fraction=available/burn
            d.qfrc_applied[:]*=fraction
            torque*=fraction;servo_power*=fraction;engine_power*=fraction;burn=available
            for axes in self.actuator_telemetry['nacelle']:
                for info in axes:info['applied_n']*=fraction;info['fuel_limited']=True
            for info in self.actuator_telemetry['cabin'].values():info['applied_nm']*=fraction;info['fuel_limited']=True
        d.qfrc_applied[self.vadr['rotor1_spin']]+=torque
        if burn>0:self.draw_fuel(burn)
        if self.fuel.sum()<=1e-12:self.flags.add('FUEL_EXHAUSTED')
        chemical=burn/DT*43e6
        self.power=dict(engine_w=engine_power,rotor_aero_w=aero_power,servo_w=servo_power,
                        gear_loss_w=torque*max(omega,0)*(1/.95-1),fuel_chemical_w=chemical)
        for k,vv in self.power.items():self.energy[k.replace('_w','_j')]+=vv*DT
        if self.scenery:self.scenery.apply(d)
        self.contact_step(m,d)
        if d.time-self.last_mass_update>=.1:
            for i,bid in enumerate(self.fuel_bids):
                m.body_mass[bid]=max(float(self.fuel[i]),1e-9)
                m.body_inertia[bid]=self.initial_fuel_inertia[i]*max(self.fuel[i]/self.fuel_initial[i],1e-9)
            # Recalculate model constants using a scratch data object; never reset
            # the live state while fuel changes. Exhaust carries outgoing mass.
            scratch=mj.MjData(m);mj.mj_setConst(m,scratch)
            self.last_mass_update=d.time
        self.step_count+=1
        self.check_contacts()
        altitude=float(d.xpos[self.bids['airframe'],2]-self.world.surface_z(*d.xpos[self.bids['airframe'],:2]))
        self.max_alt=max(self.max_alt,altitude)
        if not np.all(np.isfinite(d.qpos)) or not np.all(np.isfinite(d.qvel)):raise RuntimeError('Nonfinite physical state')

    def draw_fuel(self,burn):
        """Draw burn mass from the tanks that still hold fuel, conserving the total.

        The former equal quarter split discarded an empty tank's share (audit F3)."""
        remaining=float(burn)
        while remaining>1e-15 and (self.fuel>0).any():
            live=self.fuel>0;share=remaining/live.sum()
            take=np.minimum(self.fuel[live],share);self.fuel[live]-=take;remaining-=float(take.sum())
        if not (self.fuel>0).any():self.flags.add('FUEL_EXHAUSTED')
        return float(burn)-remaining

    def check_contacts(self):
        loads={}
        for idx,c in enumerate(self.data.contact[:self.data.ncon]):
            if c.dist>.002:continue
            g1,g2=int(c.geom1),int(c.geom2)
            b1,b2=int(self.model.geom_bodyid[g1]),int(self.model.geom_bodyid[g2])
            if self.scenery:
                if self.model.body_mocapid[b1]>=0:b1=0
                if self.model.body_mocapid[b2]>=0:b2=0
            if b1 and b2:continue
            geom=g2 if b1==0 else g1;body=int(self.model.geom_bodyid[geom])
            name=mj.mj_id2name(self.model,mj.mjtObj.mjOBJ_BODY,body)
            force=np.zeros(6)
            mj.mj_contactForce(self.model,self.data,idx,force)
            self.max_impact_n=max(self.max_impact_n,float(np.linalg.norm(force[:3])))
            loads[body]=loads.get(body,0.)+float(np.linalg.norm(force[:3]))
            if name and not name.startswith('gear'):
                if not self.crashed:
                    self.events.append(dict(type='collision',t_s=float(self.data.time),body=name,
                                            force_n=float(np.linalg.norm(force[:3])),position_m=c.pos.tolist()))
                self.crashed=True
                self.last_collision=name
                # Rigid impacts continue; a rotor contact invalidates the intact
                # aero model. No invented material strength threshold is used.
                if name.startswith('rotor'):self.integrity[int(name[-1])-1]=0.
        for body,load in loads.items():
            name=mj.mj_id2name(self.model,mj.mjtObj.mjOBJ_BODY,body) or ''
            if name.startswith('gear'):self.max_gear_load_n=max(self.max_gear_load_n,load)
            else:self.max_nongear_impact_n=max(self.max_nongear_impact_n,load)

    def mass_properties(self):
        m,d=self.model,self.data
        mass=float(m.body_mass.sum())
        center=np.sum(m.body_mass[:,None]*d.xipos,axis=0)/mass
        inertia=np.zeros((3,3))
        for i in range(1,m.nbody):
            rot=d.ximat[i].reshape(3,3);offset=d.xipos[i]-center
            inertia+=rot@np.diag(m.body_inertia[i])@rot.T+m.body_mass[i]*(np.eye(3)*(offset@offset)-np.outer(offset,offset))
        return dict(mass_kg=mass,cg_world_m=center.tolist(),inertia_world_kg_m2=inertia.tolist())

    def physical_snapshot(self):
        return dict(t_s=float(self.data.time),qpos=self.data.qpos.tolist(),qvel=self.data.qvel.tolist(),
                    body_poses={n:dict(position=self.data.xpos[b].tolist(),quaternion_wxyz=self.data.xquat[b].tolist()) for n,b in self.bids.items()},
                    pitch_deg=self.pitch.tolist(),
                    command=copy.deepcopy(self.command),target_angles_rad=self.target_angles.tolist(),
                    cabin_target_rad=self.cabin_target.tolist(),
                    actuators=copy.deepcopy(self.actuator_telemetry),
                    environment=dict(atmosphere_model=self.atmosphere_model,wind_world_mps=self.wind.tolist(),
                                     density_kg_m3=self.air_density(self.data.xpos[self.bids['airframe'],2])),
                    max_gear_load_n=self.max_gear_load_n,max_nongear_impact_n=self.max_nongear_impact_n,
                    # Rendering-only angular speed. The rotor pose remains MuJoCo-authoritative;
                    # this enables visual sub-frame motion without changing the physical plant.
                    rotor_spin_rad_s=[float(self.joint(f'rotor{i}_spin')[1]) for i in range(1,5)],
                    assisted_collective_deg=self.assisted_collective_deg,
                    stability_assist=self.stability_assist,assistance_applied=self._bench_apply_experimental_assist,
                    fuel_kg=self.fuel.tolist(),rotors=self.rotors,
                    integrity=self.integrity.tolist(),power=self.power,energy=self.energy,
                    events=self.events,flags=sorted(self.flags),mass=self.mass_properties(),
                    governor=self.governor.telemetry,
                    ncon=int(self.data.ncon),crashed=self.crashed,provenance=self.provenance)
