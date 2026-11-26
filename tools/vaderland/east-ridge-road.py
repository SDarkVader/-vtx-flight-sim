"""Build an offline road and approach apron from the surveyed East Perimeter.

The exported overlay has a separate trial identity. Attaching it is explicit,
in memory, and restricted to fresh worlds with reviewed fingerprints.
"""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import sys

import numpy as np
from scipy.interpolate import make_splprep
from scipy.ndimage import gaussian_filter1d
from scipy.optimize import linprog
from scipy.sparse import coo_matrix

TOOL_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(TOOL_DIR))
sys.path.insert(0, str(TOOL_DIR.parents[1] / 'src'))
from drafting import Masonry
from vtx.world import make_world, world_fingerprint


TRIAL = 'east-ridge-road-daa92fc-r3'
REVIEWED_TRIALS = {'east-ridge-road-daa92fc', 'east-ridge-road-daa92fc-r2', TRIAL}
PREFIX = 'east-ridge-road-'
PINS = {
    'vaderland-33': '3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed',
    'vaderland-33-playgrounds': '3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c',
}
APRON = np.array([3934.0, 846.0])
TIE = np.array([3859.942, 1009.598])
ROAD_WIDTH = 7.0
DECK_THICKNESS = 0.67
MAX_GRADE = .115
MAX_VERTICAL_CURVATURE = .012
MEADOW = np.array([[4170,1100], [4110,1140], [4040,1200], [3975,1230], [3860,1200],
                   [3770,1110], [3770,1000], [3780,905], [3858,850], [3920,810]])
LODGE_ROOFS = np.array([[3920,810,24.15,12.98], [3877,823,9.2,7.08],
                        [3962,827,9.2,7.08], [3909,774,9.2,7.08]])
LIFT = np.array([[3920.,810.], [4170.,1100.]])
GUIDES = np.array([[3859.942,1009.598], [3848,992], [3848,969], [3863,949], [3887,935],
                   [3916,923], [3943,910], [3964,893], [3972,874], [3966,857], [3934,846]])


def sample_grid(world, points):
    """Exact piecewise-planar height shared by the terrain renderer and MuJoCo."""
    xy = np.asarray(points)
    u, v = np.moveaxis((xy + world.half) * (world.n - 1) / (2 * world.half), -1, 0)
    i, j = np.floor(u).astype(int), np.floor(v).astype(int)
    a, b = u-i, v-j
    h = world.heights
    return (
        h[j,i] * (1-np.maximum(a,b)) + h[j+1,i+1] * np.minimum(a,b)
        + h[j,i+1] * np.maximum(a-b,0) + h[j+1,i] * np.maximum(b-a,0)
    )


def stations(points):
    return np.r_[0., np.cumsum(np.linalg.norm(np.diff(points, axis=0), axis=1))]


def smooth(x):
    q = np.clip(x, 0., 1.)
    return q*q*(3.-2.*q)


def project(points, line):
    xy = np.asarray(points)
    offsets = xy[...,None,:] - line[:-1]
    delta = np.diff(line, axis=0)
    u = np.clip(np.sum(offsets*delta, axis=-1)/np.sum(delta*delta, axis=-1), 0., 1.)
    d = np.linalg.norm(offsets-u[...,None]*delta, axis=-1)
    i = np.argmin(d, axis=-1)
    at = np.take_along_axis(u, i[...,None], axis=-1).squeeze(-1)
    return np.min(d, axis=-1), i, at


def plan(world):
    road = next(r for r in world.vaderland['routes'] if r['name'] == 'East perimeter')
    centreline = np.asarray(road['points'])
    _, i, u = project(TIE, centreline)
    tie = centreline[i] + u * (centreline[i+1]-centreline[i])
    guides = GUIDES.copy()
    guides[0] = tie
    spline, _ = make_splprep(guides.T, s=48.)
    t = np.linspace(0., 1., 8001)
    p = spline(t).T
    correction = (1-t[:,None])*(tie-p[0]) + t[:,None]*(APRON-p[-1])
    p += correction
    final_tangent = p[-1] - p[-2]
    final_tangent /= np.linalg.norm(final_tangent)
    near = stations(p)
    # Continue through the apron to a deliberate protected end, with room to stop before it.
    base_s = np.r_[np.linspace(0., near[-1], math.ceil(near[-1]/1.1)+1), near[-1]+np.arange(1.,17.)]
    xy = np.column_stack([np.interp(base_s, near, values) for values in p.T])
    after_arrival = base_s>near[-1]
    xy[after_arrival] += (base_s[after_arrival]-near[-1])[:,None] * final_tangent
    s = stations(xy)
    apron_gate = int(np.where(after_arrival)[0][0]-1)
    d = np.gradient(xy, s, axis=0)
    d /= np.linalg.norm(d, axis=1)[:,None]
    normal = np.column_stack((-d[:,1], d[:,0]))
    course = np.unwrap(np.arctan2(d[:,1],d[:,0]))
    curvature = np.gradient(course,s)
    half_width = ROAD_WIDTH/2 * (.62+.38*smooth(s/21.))
    half_width += 5.8 * smooth((s-s[apron_gate]+17.)/17.)
    edge = xy[:,None,:] + normal[:,None,:] * half_width[:,None,None] * np.linspace(-1.,1.,15)[None,:,None]
    return centreline, i, s, xy, edge, curvature, apron_gate


def rays(xy, s, span_m, spacing_m):
    """Sightline samples as affine combinations of elevations at route stations."""
    for i in np.flatnonzero(np.diff(np.floor(s/spacing_m), prepend=0.)>0.):
        j = int(np.searchsorted(s, s[i]+span_m))
        if j >= len(s):
            continue
        t = np.linspace(0., 1., 41)
        chord = xy[i] + t[:,None]*(xy[j]-xy[i])
        yield i, j, t, chord


def profile(world, s, xy, edge, curvature, apron_gate):
    ground_band = sample_grid(world, edge)
    ground = sample_grid(world, xy)
    s_offset = np.linspace(-1.,1.,edge.shape[1])
    half = np.linalg.norm(edge[:,-1]-xy, axis=1)
    rim_slope = np.clip(gaussian_filter1d(-curvature, 2.5)*1.3, -.045, .045)
    close_to_ends = smooth((s-8.)/17.) * (1.-smooth((s-s[apron_gate]+12.)/13.))
    bank = (.014 + rim_slope) * close_to_ends
    side_offsets = half[:,None]*s_offset
    z_offset = bank[:,None]*side_offsets

    seam_w = smooth((s-9.)/14.)
    # The first section stays terrain-draped across the public road. Support rises gradually
    # beyond its edge. The fitted deck covers the original terrain without a hidden substitute.
    z_offset = (1.-seam_w[:,None])*(ground_band-ground[:,None]) + seam_w[:,None]*z_offset
    floor = np.max(ground_band-z_offset, axis=1) + .025*seam_w
    floor[:5] = ground[:5]
    hi, rows, columns, values = [], [], [], []

    def limit(index, weight, rhs):
        rows.extend([len(hi)]*len(index))
        columns.extend(index)
        values.extend(weight)
        hi.append(rhs)

    step = np.diff(s)
    for i, ds in enumerate(step):
        limit([i,i+1], [-1.,1.], MAX_GRADE*ds)
        limit([i,i+1], [1.,-1.], MAX_GRADE*ds)
    for i in range(1,len(s)-1):
        ds, dn = step[i-1:i+1]
        w = np.array([1./ds, -1./ds-1./dn, 1./dn])
        cap = MAX_VERTICAL_CURVATURE*(ds+dn)/2.
        limit([i-1,i,i+1], w, cap)
        limit([i-1,i,i+1], -w, cap)
    for i, j, t, chord in rays(xy,s,30.,5.):
        line_ground = sample_grid(world,chord)
        lift = np.minimum(1.8-.8*t, 1.+.8*t)
        for k in range(1,len(t)-1):
            limit([i,j], [t[k]-1.,-t[k]], lift[k]-.18-line_ground[k])
    for i in range(apron_gate,len(s)-1):
        limit([i,i+1], [1.,-1.], 0.)
        limit([i,i+1], [-1.,1.], 0.)

    bounds = [(z,None) for z in floor]
    # At the centre crossing, the sampled terrain is the support. Keep its full width continuous.
    start_unraised = int(np.searchsorted(s,9.))
    bounds[:start_unraised] = [(z,z) for z in ground[:start_unraised]]
    bounds[apron_gate] = (max(floor[apron_gate],92.55),94.)
    matrix = coo_matrix((values,(rows,columns)), shape=(len(hi),len(s))).tocsr()
    result = linprog(np.ones(len(s)), A_ub=matrix, b_ub=hi, bounds=bounds, method='highs')
    if not result.success:
        raise ValueError(f'No admissible uncut profile with these seam and skyline constraints: {result.message}')
    return result.x, result.x[:,None]+z_offset, bank, ground_band


def solid_top(solids, points):
    """Same convex half-space test used when the stock mission checks a surface."""
    xy = np.asarray(points)
    roof = np.full(xy.shape[0], -np.inf)
    for item in solids:
        centre = np.asarray(item['center'])
        delta = xy-centre[:2]
        interest = np.where(np.all(abs(delta)<=np.asarray(item['half'][:2])+1e-5,axis=1))[0]
        if not len(interest):
            continue
        eqs=np.asarray(item['planes'])
        d = delta[interest] @ eqs[:,:2].T + eqs[:,3]
        top, bottom = eqs[:,2]>1e-8, eqs[:,2]<-1e-8
        ceiling = np.min(-d[:,top]/eqs[top,2],axis=1)
        floor = np.max(-d[:,bottom]/eqs[bottom,2],axis=1)
        inside = (ceiling>=floor-1e-5)&np.all(d[:,~(top|bottom)]<=1e-5,axis=1)
        roof[interest[inside]] = np.maximum(roof[interest[inside]], centre[2]+ceiling[inside])
    return roof


def beam(masonry, name, a, b, half, role='support'):
    direction = b-a
    direction /= np.linalg.norm(direction)
    guide = [1.,0.,0.] if abs(direction[0])<.8 else [0.,1.,0.]
    u = np.cross(direction, guide)
    u *= half / np.linalg.norm(u)
    v = np.cross(direction, u)
    points = [end+i*u+j*v for end in (a,b) for i in (-1.,1.) for j in (-1.,1.)]
    masonry.hull(PREFIX+name, points, 'loopMetal')
    masonry.solids[-1]['role'] = role


def deck(world, s, xy, edge, heights, ground_band, apron_gate):
    masonry = Masonry()
    top = np.concatenate((edge[:,[0,-1],:],heights[:,[0,-1],None]), axis=-1)
    center = np.column_stack((xy, heights[:,edge.shape[1]//2]))
    # Adjacent slabs share the entire section. A recessed overlapping feather
    # keeps the embedded end cap below the running surface.
    for i in range(1,apron_gate):
        tangent = center[i+1]-center[i]
        tangent /= np.linalg.norm(tangent)
        cap0, cap1 = top[i:i+2]
        lead = cap0 - .24*tangent - [0.,0.,.036]
        tail = cap1 + .24*tangent - [0.,0.,.036]
        lower = np.vstack((cap0,cap1)) - [0.,0.,DECK_THICKNESS]
        masonry.hull(PREFIX+f'deck-{i:03d}',np.vstack((lead,cap0,cap1,tail,lower)),
                     'loopBed', landable=True, station_index=i)
        masonry.solids[-1]['role'] = 'deck'
    # A single real landing surface covers the complete bench. Splitting the apron
    # into narrow slabs would report individual roof edges under the stock admission check.
    apron = np.vstack((top[apron_gate],top[-1]))
    masonry.hull(PREFIX+'deck-apron', np.vstack((apron,apron-[0.,0.,DECK_THICKNESS])),
                 'loopBed', landable=True, station_index=apron_gate)
    masonry.solids[-1]['role'] = 'deck'
    deck_count = len(masonry.solids)
    erected = []
    frame_stations = np.r_[np.arange(17.,s[apron_gate]-2.,12.), s[apron_gate]+[.7,13.8]]
    for station in frame_stations:
        i = int(np.argmin(abs(s-station)))
        if np.max(heights[i]-ground_band[i]) < .87:
            continue
        edges = top[i]
        post_line = edges[0] + np.array([.21,.79])[:,None]*(edges[1]-edges[0])
        for p, (x,y,cap) in enumerate(post_line):
            width=.82
            base = float(sample_grid(world, [[x,y]])[0])
            bottom = min(base-.60,cap-.94)
            masonry.box(PREFIX+f'foot-{i:03d}-{p}',x,y,bottom-.48,bottom+.17,width,width,'loopStone')
            masonry.solids[-1]['role'] = 'foundation'
            beam(masonry,f'post-{i:03d}-{p}',np.array([x,y,bottom+.09]),
                 np.array([x,y,cap-DECK_THICKNESS+.035]),.35)
        beam(masonry, f'bent-{i:03d}',edges[0]+[0.,0.,-.88],edges[1]+[0.,0.,-.88],.29)
        erected.append(i)
    return center, top, masonry, deck_count, erected


def add_guards(masonry, s, top):
    """Put real rail contacts on the actual structural edges and recovery end."""
    edge = top.copy()
    edge += (edge[:,::-1,:]-edge)*.011
    stops = np.r_[np.searchsorted(s,np.arange(24.,s[-1]-1.,5.)),len(s)-1]
    for side in range(2):
        for n,(i,j) in enumerate(zip(stops[:-1],stops[1:])):
            a,b = edge[[i,j],side]+[0.,0.,.83]
            beam(masonry,f'guard-side-{side}-{n:03d}',a,b,.077,'guard')
            beam(masonry,f'guard-post-{side}-{n:03d}',a-[0.,0.,.90],a,.069,'guard')
        a = edge[-1,side]+[0.,0.,.84]
        beam(masonry,f'guard-corner-{side}',a-[0.,0.,.91],a,.07,'guard')
    a,b = edge[-1]+[0.,0.,.83]
    beam(masonry,'guard-end',a,b,.077,'guard')
    beam(masonry,'guard-end-centre',(a+b)/2.-[0.,0.,.89],(a+b)/2.,.069,'guard')


def west_turn(mainline, tie, s, xy, edges):
    """Find a smooth stock-road turn contained in the union of both paved surfaces."""
    roads = stations(mainline)
    _, k, f = project(tie,mainline)
    road_join = roads[k]+f*(roads[k+1]-roads[k])
    local = mainline[(roads>=road_join-65.)&(roads<=road_join+32.)]
    branch = xy[s<=37.]
    half_width = np.linalg.norm(edges[:,0]-xy,axis=1)
    tangents = np.gradient(xy,s,axis=0)
    tangents /= np.linalg.norm(tangents,axis=1)[:,None]
    t = np.linspace(0.,1.,87)[:,None]
    one = 1.-t
    best = None
    for setback in np.arange(9.,21.,2.):
        a_s = road_join-setback
        alpha = int(np.searchsorted(roads,a_s))-1
        tangent = mainline[alpha+1]-mainline[alpha]
        tangent /= np.linalg.norm(tangent)
        a = mainline[alpha]+tangent*(a_s-roads[alpha])
        for downrange in (8.,10.,12.,14.,16.,18.):
            index = int(np.searchsorted(s,downrange))
            d = xy[index]
            for head in (.43,.57,.70,.84):
                for tail in (.43,.57,.70,.84):
                    b = a + tangent*setback*head
                    c = d - tangents[index]*downrange*tail
                    path = one**3*a + 3.*one**2*t*b + 3.*one*t*t*c + t**3*d
                    how = 3.*(one**2*(b-a)+2.*one*t*(c-b)+t*t*(d-c))
                    rate = 6.*(one*(c-2.*b+a)+t*(d-2.*c+b))
                    speed = np.linalg.norm(how,axis=1)
                    radius = 1./np.max(abs(how[:,0]*rate[:,1]-how[:,1]*rate[:,0])/speed**3)
                    if best and radius<=best[0]:
                        continue
                    n = np.column_stack((-how[:,1],how[:,0]))/speed[:,None]
                    test = (path[:,None,:]+n[:,None,:]*np.linspace(-2.25,2.25,10)[None,:,None]).reshape(-1,2)
                    road_margin = 11.-project(test,local)[0]
                    deck_dist, ir, fr = project(test,branch)
                    deck_margin = half_width[ir]+fr*(half_width[ir+1]-half_width[ir])-deck_dist
                    margin = float(np.max(np.column_stack((road_margin,deck_margin)),axis=1).min())
                    if margin<.12:
                        continue
                    best = radius,margin,path,index,a_s
    if best is None:
        raise ValueError('No paved west turn admitted the 4.5 m swept corridor.')
    radius, margin, path, index, a_s = best
    earlier = mainline[(roads>=road_join-63.)&(roads<a_s-.01)]
    path_s = stations(path)
    sampled = np.column_stack([np.interp(np.linspace(0.,path_s[-1],math.ceil(path_s[-1]/.75)+1),path_s,v) for v in path.T])
    paved = np.vstack((earlier,sampled))
    leave = np.flatnonzero(project(paved,local)[0]>11.)
    passed_tie = stations(paved)[leave[0]] if len(leave) else stations(paved)[-1]
    return paved,index,passed_tie,dict(origin='west', minimum_radius_m=radius, minimum_4_5m_band_edge_margin_m=margin)


def cameras_and_clearance(world, s, xy, top, center, solids, apron_gate):
    boundary = top[:,:,:2].reshape(-1,2)
    roofs = np.hypot(
        np.maximum(abs(boundary[:,0,None]-LODGE_ROOFS[:,0])-LODGE_ROOFS[:,2],0.),
        np.maximum(abs(boundary[:,1,None]-LODGE_ROOFS[:,1])-LODGE_ROOFS[:,3],0.),
    )
    poles = LIFT[0]+np.arange(4)[:,None]*(LIFT[1]-LIFT[0])/3.
    cable_dist, _, cable_t = project(boundary,LIFT)
    cable_xy = LIFT[0]+cable_t[:,None]*(LIFT[1]-LIFT[0])
    cable_ground = sample_grid(world,cable_xy)
    cable_z = np.maximum(sample_grid(world,LIFT)[0]*(1.-cable_t) + sample_grid(world,LIFT)[1]*cable_t+20., cable_ground+7.)
    overhead = cable_z-top[:,:,2].ravel()
    adjacent = cable_dist < 2.
    if not adjacent.any():
        raise ValueError('Expected route to pass below the surveyed lift line.')
    dense_s = np.linspace(0,s[-1],math.ceil(s[-1]*4)+1)
    dense_xyz=np.column_stack([np.interp(dense_s,s,coord) for coord in center.T])
    deck_soff = solid_top(solids,dense_xyz[:,:2])-dense_xyz[:,2]
    actual_z = np.maximum(deck_soff+dense_xyz[:,2],sample_grid(world,dense_xyz[:,:2]))
    vision = []
    for i,j,t,chord in rays(xy,s,30.,3.):
        base_line = center[i,2]+t*(center[j,2]-center[i,2])
        low_eye = base_line+np.minimum(1.8-.8*t, 1.+.8*t)
        obstruction = np.maximum(sample_grid(world,chord),solid_top(solids,chord))
        vision.append(float(np.min(low_eye-obstruction)))
    return {
        'max_sampled_centreline_solved_grade':float(np.max(abs(np.diff(center[:,2])/np.diff(s)))),
        'min_running_surface_vs_centreline_m':float(np.min(actual_z-dense_xyz[:,2])),
        'max_running_surface_vs_centreline_m':float(np.max(actual_z-dense_xyz[:,2])),
        'min_30m_bidirectional_sightline_margin_m':float(min(vision)),
        'min_distance_from_finished_edge_to_piste_edge_m':float(np.min(project(boundary,MEADOW)[0])-18.),
        'min_distance_from_finished_edge_to_lodge_roof_m':float(roofs.min()),
        'min_distance_from_finished_edge_to_lift_pole_m':float(np.min(np.linalg.norm(boundary[:,None,:]-poles[None,:,:],axis=-1))),
        'min_lift_line_above_deck_where_adjacent_m':float(np.min(overhead[adjacent])),
        'apron_width_m':float(np.linalg.norm(top[apron_gate,1,:2]-top[apron_gate,0,:2])),
        'last_stop_clearance_to_deck_end_m':float(s[-1]-s[apron_gate+5]),
    }


def build(world):
    pin = world_fingerprint(world)
    if pin not in PINS.values():
        raise ValueError('This prototype is restricted to the two surveyed base worlds.')
    mainline, i, s, xy, edges, curvature, apron_gate = plan(world)
    z, heights, bank, ground = profile(world,s,xy,edges,curvature,apron_gate)
    center, top, masonry, deck_count, supports = deck(world,s,xy,edges,heights,ground,apron_gate)
    measured = cameras_and_clearance(world,s,xy,top,center,masonry.solids[:deck_count],apron_gate)
    pre_guard_count = len(masonry.solids)
    add_guards(masonry,s,top)
    measured.update(
        maximum_deck_elevation_above_terrain_m=float(np.max(heights-ground)),
        min_deck_elevation_above_terrain_m=float(np.min(heights-ground)),
        max_section_crossfall=float(np.max(abs(np.diff(heights,axis=1))/np.linalg.norm(np.diff(edges,axis=1),axis=-1))),
        max_section_crossfall_after_taper=float(np.max(abs(bank[s>25.]))),
        deck_length_m=float(s[-1]),
        min_plan_radius_m=float(1./np.max(abs(curvature))),
        deck_solids=deck_count,
        foundation_frames=len(supports),
        guard_solids=len(masonry.solids)-pre_guard_count,
    )
    # Test routes start on a real through road. The distinct junction legs are
    # exported separately so a normal controller can use its own turning model.
    routes = []
    lead_west, west_join, west_threshold, west_check = west_turn(mainline,xy[0],s,xy,edges)
    east = np.vstack((mainline[min(len(mainline)-1,i+7):i:-1],xy[0]))
    stop = apron_gate+5
    for direction, lead, join, passed_tie in (
        ('west', lead_west, west_join, west_threshold),
        ('east', east, 0, stations(east)[-1]),
    ):
        merged = np.vstack((lead[:-1],xy[join:stop+1]))
        lead_m = stations(lead)[-1]-s[join]
        gates = [
            {'name':'East Perimeter tie','station_m':float(passed_tie)},
            {'name':'engineered deck','station_m':float(lead_m+s[56]),'expected_support_prefix':PREFIX+'deck-'},
            {'name':'arrival apron','station_m':float(lead_m+s[apron_gate]),'expected_support_prefix':PREFIX+'deck-'},
            {'name':'protected stop','station_m':float(lead_m+s[stop]),'expected_support_prefix':PREFIX+'deck-apron'},
        ]
        routes.append(dict(name=direction+' perimeter', width_m=ROAD_WIDTH, points=merged.round(6).tolist(), gates=gates))
    return {
        'identity':TRIAL,'units':'m','axes':'east,north,height','accepted_pins':PINS,
        'points':routes[0]['points'],'gates':routes[0]['gates'],'drive_routes':routes,
        'centerline_enu':center.round(6).tolist(),'left_enu':top[:,1].round(6).tolist(),'right_enu':top[:,0].round(6).tolist(),
        'solids':masonry.solids,'measurement':measured,'apron_center_enu':center[apron_gate].round(6).tolist(),
        'apron_stationary_start_enu':center[stop].round(6).tolist(),'west_turn_measurement':west_check,
        'taper_end_station_m':23.,'width_m':ROAD_WIDTH,'baseline_terrain_changed':False,
    }


def attach_trial(world, payload):
    """Load the exported exact geometry in memory for an explicitly offline fixture."""
    environment = world.environment_key
    base = world_fingerprint(world)
    if base != PINS.get(environment) or payload['identity'] not in REVIEWED_TRIALS or payload['accepted_pins'] != PINS:
        raise ValueError('Expected this geometry certificate and a fresh pinned world.')
    solids = payload['solids']
    ids = {solid['id'] for solid in solids}
    if len(ids)!=len(solids) or any(not k.startswith(PREFIX) for k in ids) or ids & {o['id'] for o in world.obstacles}:
        raise ValueError('The trial contains unexpected or overlapping collision identifiers.')
    world.obstacles.extend(solids)
    world._shells.extend((o,np.asarray(o['planes'])) for o in solids if o['landable'])
    world.vaderland['routes'].append(dict(
        name='East Ridge trial road', kind='road', surface='bridge', width_m=ROAD_WIDTH,
        points=[p[:2] for p in payload['centerline_enu']],
    ))
    world.vaderland['east_ridge_offline_trial'] = dict(identity=payload['identity'], base_pin=base)
    return world


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    world = make_world('vaderland-33')
    payload = build(world)
    blob = (json.dumps(payload,separators=(',',':'),allow_nan=False)+'\n').encode()
    with args.output.open('xb') as file:
        file.write(blob)
    print(json.dumps({'sha256':sha256(blob).hexdigest(),**payload['measurement']},indent=2))


if __name__ == '__main__':
    main()
