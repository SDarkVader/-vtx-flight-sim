"""Cathedral Speedway site geometry shared by course timing, native rendering and contact."""

from copy import deepcopy
from functools import lru_cache
from hashlib import sha256
import math
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np
from scipy.interpolate import CubicHermiteSpline
from scipy.spatial import ConvexHull, cKDTree

from .cathedral_speedway_layout import (
    BEARING_EAST, CROSSING_NORTH, JUMP_EAST, JUMP_LIP, JUMP_PROFILE, JUMP_REJOIN, JUMP_RUNOUT_Z, JUMP_TOUCHDOWN,
    PAD, SUNSET_TIE, PROFILES, dirt_plane, entry_level, oval_plane, routes, smooth,
)
from .mission_timing import MissionTiming
from .rooftop_quarter import RooftopQuarter


BOUNDS = (4760., -4380., 5840., -3640.)
STEP = 2.
ASSET = 'cathedral-speedway-ground'
BASE_Z, Z_RANGE = 105., 60.
BRIDGE_WEST, BRIDGE_EAST = 5294., 5338.
BRIDGE_HALF = 16.
START_ROUTES = ('oval','handling','dirt-west','dirt-east','figure-eight','mixed','paddock','access',
                'bypass','oval-entry','jump-stage')
PALETTE = {
    'earth': ([.37, .42, .30], .74),
    'dirt': ([.59, .36, .24], .66),
    'hardpack': ([.64, .47, .29], .72),
    'gravel': ([.50, .47, .40], .77),
    'concrete': ([.65, .64, .59], .96),
    'asphalt': ([.22, .24, .26], 1.04),
}


def sample_grid(grid, u, v):
    """Interpolate the lower-left to upper-right diagonal used by MuJoCo."""
    u = np.clip(u, 0, grid.shape[1]-1.)
    v = np.clip(v, 0, grid.shape[0]-1.)
    i, j = np.minimum(u.astype(int), grid.shape[1]-2), np.minimum(v.astype(int), grid.shape[0]-2)
    a, b = u-i, v-j
    return grid[j, i]*(1-np.maximum(a,b)) + grid[j+1, i+1]*np.minimum(a,b) + (
        grid[j,i+1]*np.maximum(a-b,0) + grid[j+1,i]*np.maximum(b-a,0)
    )


def station_near(points, query):
    """Project onto the two segments adjacent to the nearest dense centre-line sample."""
    nearest = cKDTree(points).query(query)[1]
    starts = np.column_stack((np.maximum(nearest-1, 0), np.minimum(nearest, len(points)-2)))
    a, b = points[starts], points[starts+1]
    ab = b-a
    offset = query[:, None, :]-a
    t = np.clip(np.sum(ab*offset, axis=-1)/np.sum(ab*ab, axis=-1), 0, 1)
    delta = offset-t[..., None]*ab
    selection = np.argmin(np.sum(delta**2, axis=-1), axis=1)
    row = np.arange(len(query))
    direction = ab[row, selection]
    d = delta[row, selection]
    lateral = (direction[:,0]*d[:,1] - direction[:,1]*d[:,0])/np.linalg.norm(direction,axis=1)
    return starts[row, selection]+t[row, selection], d, lateral


def berm_strength(points):
    tangent = np.diff(points, axis=0)
    direction = np.unwrap(np.arctan2(tangent[:,1], tangent[:,0]))
    ds = np.r_[0., np.cumsum(np.linalg.norm(tangent, axis=1))]
    curvature = np.gradient(np.r_[direction[0], direction], ds)
    # Steer the crossfall gradually and confine strong berm to the outer edge.
    return np.clip(curvature*27., -.18, .18)


def oval_height(x, y, lateral):
    # The bank follows the amount of turn. The fore and back straights retain
    # shallow drainage crowns under the start line and over the tunnel.
    bank = .35*smooth((np.maximum(x-5544., 5106.-x))/102.)
    return oval_plane(x,y) + lateral*bank - .012*np.abs(lateral)*(1.-bank/.35)


def tunnel_height(x, y):
    north = -y
    center = CubicHermiteSpline(
        [3654.89, 3675., 3732., 3770., 3804., 3848., 3875.],
        [136.7778, 136.81, 137.05, 137.42, 138.42, 141.1, 141.75],
        [0., .002, .006, .014, .047, .048, .0],
    )(np.clip(north,3654.89,3875.))
    crown = -.011*np.abs(x-BEARING_EAST)
    return center + crown


def bridge_deck(x, y):
    return oval_plane(x, y) - .012*np.abs(y-CROSSING_NORTH)


def _prism(key, bounds, top, thickness, material, floor=False):
    x0,y0,x1,y1=bounds
    pts = np.array([(x0,y0),(x1,y0),(x1,y1),(x0,y1)])
    upper = np.column_stack((pts, top(pts[:,0],pts[:,1])))
    verts = np.round(np.vstack((upper, upper-[0,0,thickness])), 5)
    center = verts.mean(axis=0)
    local = verts-center
    hull = ConvexHull(local)
    faces = hull.simplices.copy()
    for i,(a,b,c) in enumerate(faces):
        if np.dot(np.cross(local[b]-local[a], local[c]-local[a]), hull.equations[i,:3]) < 0:
            faces[i] = (a,c,b)
    # Sort oriented faces for stable candidate geometry and provenance.
    ordered = sorted(tuple(np.roll(row, -np.argmin(row))) for row in faces)
    planes = np.unique(np.round(hull.equations, 11), axis=0)
    record = dict(id=key, kind='mesh', center=center.tolist(), half=np.max(abs(local),axis=0).tolist(),
                  role='deck' if floor else 'architecture', landable=floor, vertices=local.tolist(),
                  faces=[list(map(int,row)) for row in ordered], planes=planes.tolist(),
                  color='#494b4c' if floor else '#93918c')
    render = dict(id=key, material=material, vertices=verts.tolist(), triangles=record['faces'])
    return record, render


def crossing():
    y = CROSSING_NORTH
    panels = [
        _prism('cathedral-speedway-bridge-south', (BRIDGE_WEST,y-BRIDGE_HALF,BRIDGE_EAST,y), bridge_deck,.95,'asphalt',True),
        _prism('cathedral-speedway-bridge-north', (BRIDGE_WEST,y,BRIDGE_EAST,y+BRIDGE_HALF), bridge_deck,.95,'asphalt',True),
    ]
    for key, x0, x1 in [('west',5301.6,5302.75), ('east',5328.4,5329.55)]:
        panels.append(_prism('cathedral-speedway-bridge-wall-'+key,(x0,y-18.,x1,y+18.),
                             lambda x,y: bridge_deck(x,y)-.72, 7.25,'concrete'))
    return panels


def earth_profile(key, line, index, x, y, lateral):
    height = dirt_plane(x,y)
    if key in ('dirt-west', 'dirt-east', 'figure-eight'):
        station = np.r_[0.,np.cumsum(np.linalg.norm(np.diff(line.points, axis=0),axis=1))]
        s = np.interp(index, np.arange(len(station)), station)
        if key == 'figure-eight':
            # Common elevations where the crossing passes through the two normal loops.
            return height
        # Keep the merges and their full wheel envelopes on the common graded plane.
        fade = smooth((np.hypot(x-5310.,y+4010.)-104.)/83.)
        bank = np.interp(index, np.arange(len(station)), berm_strength(line.points))
        height += -bank*lateral*fade
        height += .25 * np.sin(s*.022) * fade
        features = PROFILES['west-rollers' if key=='dirt-west' else 'east-tables']
        for east,north,length,rise in features:
            i = np.argmin(np.sum((line.points-[east,north])**2,axis=1))
            u = np.abs((s-station[i])/(length/2))
            # Broad tabletops with an eased approach and descending recovery grade.
            height += rise*(1-smooth((u-(.16 if rise>1 else 0.))/(.84 if rise>1 else 1.)))
    return height


def design(base):
    x0,y0,x1,y1 = BOUNDS
    axis_x = np.arange(x0,x1+STEP,STEP)
    axis_y = np.arange(y0,y1+STEP,STEP)
    x,y = np.meshgrid(axis_x,axis_y)
    original = sample_grid(base,(x+8000.)/20.,(y+8000.)/20.)
    z = original.copy()
    colors = np.tile(PALETTE['earth'][0], (*x.shape,1))
    grips = np.full(x.shape,PALETTE['earth'][1])
    lines = routes()

    def apply(bounds, w, color_w, target, material):
        z[bounds] += (target-z[bounds])*w
        rgb, grip = PALETTE[material]
        colors[bounds] += (rgb-colors[bounds])*color_w[:,None]
        grips[bounds] += (grip-grips[bounds])*color_w

    # Dirt crossover branches stamp first. The corresponding outer lobes share
    # geometry with the figure eight, but carry their bank, rollers and tables.
    layer_keys = ('figure-eight','dirt-west','dirt-east','mixed','west-link','east-link',
                  'handling-link','handling-exit','handling','oval','bypass','oval-entry',
                  'paddock','jump-stage','jump','access')
    for key in layer_keys:
        line = lines[key]
        extent = line.width/2+27.
        lo, hi = line.points.min(axis=0)-extent,line.points.max(axis=0)+extent
        at = np.where((x>=lo[0])&(x<=hi[0])&(y>=lo[1])&(y<=hi[1]))
        qx,qy = x[at],y[at]
        xy = np.column_stack((qx,qy))
        index, delta, lateral = station_near(line.points,xy)
        distance = np.linalg.norm(delta,axis=1)
        half = line.width/2
        shoulder = 22. if key in ('oval','access','jump') else 10. if key=='oval-entry' else 12.
        weight = 1-smooth((distance-half)/shoulder)
        surface = 1-smooth((distance-(half-1.))/3.)
        t = earth_profile(key,line,index,qx,qy,lateral)
        if key == 'oval':
            t = oval_height(qx,qy,lateral)
        elif key == 'handling':
            t = dirt_plane(qx,qy)-.010*np.abs(lateral)
        elif key == 'bypass':
            t = original[at]-.015*np.abs(lateral)
            blend = smooth((qx-5240.)/247.)*(qy<-4250.)
            t += blend*(JUMP_RUNOUT_Z-t)
        elif key == 'oval-entry':
            _, oval_offset, _ = station_near(lines['oval'].points,xy)
            oval_clearance=np.linalg.norm(oval_offset,axis=1)
            # Never flatten the outside lane or change its bank at the pit merge.
            weight *= smooth((oval_clearance-14.)/7.)
            t = entry_level(qx,qy,original[at])-.012*np.abs(qy-CROSSING_NORTH)*smooth((qx-5150.)/29.)
        elif key == 'paddock':
            t = dirt_plane(qx,qy)-.010*np.abs(lateral)
        elif key == 'jump-stage':
            s=-qy-4180.
            join=smooth((s+45.)/13.)
            t += (JUMP_PROFILE(np.clip(s,-45.,43.))-.012*np.abs(lateral)-t)*join
        elif key == 'jump':
            s = -qy-4180.
            t = JUMP_PROFILE(np.clip(s,-45.,-JUMP_REJOIN-4180.))-.012*np.abs(qx-JUMP_EAST)
            # Leave the complete live oval between launch and landing. The
            # two reliefs merge into run-off from either side of the asphalt.
            clear = smooth((55.-s)/8.) + smooth((s-86.)/12.)
            opening = smooth((s+42.)/10.)
            weight *= clear*opening
            surface *= clear*opening
        elif key == 'access':
            t = tunnel_height(qx,qy)
            to_paddock = smooth((-qy-3825.)/46.)
            t = (1.-to_paddock)*t + to_paddock*dirt_plane(qx,qy)
            # Preserve Sunset's carriageway and match its exact surveyed grade
            # through the first 15 metres of the turn.
            tie = smooth((-qy+SUNSET_TIE[1]-10.)/24.)
            t = (1.-tie)*original[at] + tie*t
            near_deck = 1-smooth((np.abs(qy-CROSSING_NORTH)-20.)/28.)
            span = 1-smooth((np.abs(qx-BEARING_EAST)-13.)/7.)
            weight = weight*(1-near_deck)+span*near_deck
        # Widen the junctions only along their physical support envelope.
        apply(at,weight,surface,t,line.material)

    # Reserve common blending on the terrain socket, including the unaltered
    # Sunset lane to the north. The underlying legacy heightfield is lowered.
    edge=np.minimum.reduce([x-x0,x1-x,y-y0,y1-y])
    outer=smooth(edge/18.)
    z = original+(z-original)*outer
    grips = PALETTE['earth'][1]+(grips-PALETTE['earth'][1])*outer
    z_cm = np.round(z*100).astype(int)
    mu = np.round(grips*1000).astype('<u2')
    color_bins = np.round(colors*60).astype('uint8')
    palette, ids = np.unique(color_bins.reshape(-1,3), axis=0,return_inverse=True)
    grid = dict(origin=[x0,y0],step_m=STEP,columns=len(axis_x),rows=len(axis_y),
                heights_cm=z_cm.ravel().tolist(), colors=(palette/60.).tolist(), color_ids=ids.tolist(),
                edge_blend_m=18.)
    return grid, mu, lines


@lru_cache(maxsize=2)
def _design_cache(baseline_bytes, size):
    baseline = np.frombuffer(baseline_bytes,dtype='<f8').reshape(size,size)
    return design(baseline)


def _route(line, key, z):
    points = line.points
    if line.closed:
        points = points[:-1]
    exactly_closed = np.vstack((points,points[0])) if line.closed else points
    chain = np.r_[0.,np.cumsum(np.linalg.norm(np.diff(exactly_closed,axis=0),axis=1))]
    options = dict(width_m=line.width,material=line.material,color=line.color,startable=key in START_ROUTES)
    if key == 'jump':
        options['jump_features'] = dict(release_s_m=-JUMP_LIP-4180.,nominal_touchdown_s_m=-JUMP_TOUCHDOWN-4180.,rejoin_s_m=-JUMP_REJOIN-4180.,
                                        staging_route='jump-stage',recovery_route='bypass')
    direction = points[1]-points[0]
    return dict(id=key,name=line.name,closed=line.closed,**options,length_m=round(float(chain[-1]),2),
                points=[[round(float(x),4),round(float(y),4),round(z(x,y,key=='oval'),3)] for x,y in points],
                start=points[0].tolist(), destination=points[-1].tolist(),
                heading_deg=round(math.degrees(math.atan2(direction[0],direction[1]))%360,4))


class CathedralSpeedway(RooftopQuarter):
    id = environment_key = 'vaderland-33-speedway'
    version = '33.1-speedway.1'
    label = 'Vaderland Ã‚Â· Cathedral Speedway'
    contact_hfield = ASSET

    def __init__(self, seed=41031):
        super().__init__(seed)
        base = np.ascontiguousarray(self.heights,dtype='<f8')
        grid, self.speedway_grip, lines = _design_cache(base.tobytes(), self.n)
        grid = deepcopy(grid)
        self.speedway_heights = np.asarray(grid['heights_cm']).reshape(grid['rows'],grid['columns'])/100.
        x0,y0,x1,y1 = BOUNDS
        ix0,iy0,ix1,iy1 = (int((q+8000.)/20.) for q in BOUNDS)
        # Cells outside this rectangle retain their exact original vertices.
        self.heights[iy0+1:iy1,ix0+1:ix1] -= 26.
        panels = crossing()
        self.obstacles.extend(o for o,_ in panels)
        self._shells.extend((o,np.asarray(o['planes'])) for o,_ in panels)
        self.speedway_routes = [_route(line,key,self._route_surface) for key,line in lines.items()]
        by_id = {row['id']:row for row in self.speedway_routes}
        self.vaderland['cathedral_speedway'] = dict(
            id=self.environment_key,name='Cathedral Speedway',base_world='vaderland-33@33.1',
            terrain_grid=grid, meshes=[mesh for _,mesh in panels], routes=self.speedway_routes,
            traction_sha256=sha256(self.speedway_grip.tobytes()).hexdigest(),
            signs=self._signs(),lights=self._lights(),bounds=list(BOUNDS),
            crossing=dict(point=[BEARING_EAST,CROSSING_NORTH],floor_width_m=15.,
                          deck_span_m=BRIDGE_EAST-BRIDGE_WEST,deck_depth_m=.95),
        )
        main_ids = ('oval','handling','dirt-west','dirt-east','figure-eight','mixed')
        self.vaderland['places'].extend({'name':by_id[k]['name'],'point':by_id[k]['start']} for k in main_ids)
        self.vaderland['places'].append({'name':'Cathedral Speedway paddock','point':list(PAD)})
        self.vaderland['departure_presets'].extend(
            {'name':'Cathedral Speedway Ã‚Â· '+by_id[k]['name'],'point':by_id[k]['start']} for k in (*main_ids,'paddock'))
        courses = [self._timed(by_id[k]) for k in main_ids]
        self.timing = MissionTiming(self.timing.courses+courses,self.timing.air,self.timing.missions)
        self.vaderland['time_trials'].extend(
            dict(course=c['name'],zone='Cathedral Speedway',spawn=by_id[k]['start'],length_m=c['length_m'])
            for k,c in zip(main_ids,courses)
        )

    def _route_surface(self,x,y,upper=False):
        if upper and BRIDGE_WEST <= x <= BRIDGE_EAST and abs(y-CROSSING_NORTH) <= BRIDGE_HALF:
            return float(bridge_deck(x,y))
        return self.terrain_z(x,y)

    def terrain_z(self,x,y):
        x0,y0,x1,y1 = BOUNDS
        if not x0<=x<=x1 or not y0<=y<=y1:
            return super().terrain_z(x,y)
        return float(sample_grid(self.speedway_heights,np.float64((x-x0)/STEP),np.float64((y-y0)/STEP)))

    def _signs(self):
        specs = [
            ('CATHEDRAL SPEEDWAY   /   TUNNEL', (5327,-3695), (0,1),'#90efe5'),
            ('INFIELD PADDOCK', (5330,-3834), (0,1),'#f8f2db'),
            ('WEST DIRT   /   FLAT HANDLING', (5260,-3882), (1,0),'#ffc08a'),
            ('EAST DIRT   /   TABLES', (5449,-3879), (0,1),'#ffd998'),
            ('FIGURE EIGHT   /   GIVE WAY', (5311,-4023), (0,1),'#e6a2ff'),
            ('BANKED OVAL   /   PIT ENTRY', (5025,-3724), (-1,0),'#ffd179'),
            ('STAGE   /   SOUTH JUMP', (5484,-4162), (0,1),'#ff9976'),
            ('RECOVERY   /   RETURN WEST', (5507,-4340), (0,1),'#e2efbb'),
        ]
        return [dict(text=text,position=[*xy,round(self.terrain_z(*xy),3)],toward=list(toward),color=color)
                for text,xy,toward,color in specs]

    def _lights(self):
        rows = [(BEARING_EAST+side*11,y) for side in (-1,1)
                for y in (-3717,-3734,-3750,-3790,-3807,-3825)]
        rows += [(e,n) for e in (5340,5365,5390,5415,5440) for n in (-3824,-3879)]
        rows += [(e,-3751) for e in range(5070,5530,40) if not BRIDGE_WEST-3<e<BRIDGE_EAST+3]
        return [[x,y,round(self.terrain_z(x,y),3)] for x,y in rows]

    @staticmethod
    def _timed(row):
        points=row['points']
        cycle=range(0,len(points),max(1,len(points)//8))
        gates=[]
        # Start gate lies beyond spawn. This allows a standing normal road start.
        for k in cycle:
            j=(k+8)%len(points)
            p,q=points[j],points[(j+1)%len(points)]
            d=math.hypot(q[0]-p[0],q[1]-p[1])
            gates.append(dict(center=p,normal=[(q[0]-p[0])/d,(q[1]-p[1])/d],width_m=row['width_m']))
        return dict(name=row['name'],length_m=row['length_m'],gates=gates)

    def add_contact_geometry(self, asset, worldbody):
        x0,y0,x1,y1=BOUNDS
        rows,cols=self.speedway_heights.shape
        ET.SubElement(asset,'hfield',name=ASSET,nrow=str(rows),ncol=str(cols),
                      size=f'{(x1-x0)/2} {(y1-y0)/2} {Z_RANGE} 2')
        ET.SubElement(worldbody,'geom',name=ASSET,type='hfield',hfield=ASSET,
                      pos=f'{(x1+x0)/2} {(y1+y0)/2} {BASE_Z}',
                      contype='1',conaffinity='2',group='0')

    def load_contact_geometry(self, model):
        terrain = model.hfield('terrain').id
        begin = model.hfield_adr[terrain]
        model.hfield_data[begin:begin+self.n*self.n] = (self.heights/model.hfield_size[terrain,2]).ravel()
        field = model.hfield(ASSET).id
        begin = model.hfield_adr[field]
        model.hfield_data[begin:begin+self.speedway_heights.size] = ((self.speedway_heights-BASE_Z)/Z_RANGE).ravel()

    def _grip_at(self, u, v):
        grid = self.speedway_grip
        rows,cols=grid.shape
        u,v=min(max(u,0.),cols-1.),min(max(v,0.),rows-1.)
        i,j=min(int(u),cols-2),min(int(v),rows-2)
        a,b=u-i,v-j
        h=grid[j,i]*(1-max(a,b))+grid[j+1,i+1]*min(a,b)
        h += grid[j,i+1]*(a-b) if a>b else grid[j+1,i]*(b-a)
        return h*.001

    def contact_step(self,model,data):
        x,y,z=data.qpos[:3]
        x0,y0,x1,y1=BOUNDS
        if not (x0-6.<=x<=x1+6. and y0-6.<=y<=y1+6. and z<170.):
            mj.mj_step(model,data)
            return
        mj.mj_step1(model,data)
        geom = model.geom(ASSET).id
        bridge = tuple(mj.mj_name2id(model,mj.mjtObj.mjOBJ_GEOM,'cathedral-speedway-bridge-'+side)
                       for side in ('south','north'))
        changed=False
        for c in data.contact[:data.ncon]:
            if c.efc_address < 0:
                continue
            a,b = c.geom
            if a==geom or b==geom:
                px,py=c.pos[:2]
                mu=self._grip_at((px-x0)/STEP,(py-y0)/STEP)
            elif a in bridge or b in bridge:
                mu=PALETTE['asphalt'][1]
            else:
                continue
            if abs(c.friction[0]-mu)>1e-8:
                c.friction[:2]=mu
                changed=True
        if changed:
            # Rebuild the standard elliptic constraints with the actual
            # material at each contact. The solver integrates ordinary forces.
            mj.mj_makeConstraint(model,data)
            mj.mj_island(model,data)
            mj.mj_projectConstraint(model,data)
            mj.mj_referenceConstraint(model,data)
        mj.mj_step2(model,data)
