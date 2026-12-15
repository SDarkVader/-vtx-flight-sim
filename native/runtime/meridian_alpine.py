"""The mountain circuit links the surveyed F01 underpass and four additional decks.

All coordinates are east, north, elevation in metres. The same contacts feed
the renderer, the tyre model and the selection survey. The original F01 owns
its 11 through-lane segments. The mountain circuit starts and ends at its two joints.
"""
import math

import numpy as np


ENTRY = np.array([-3355.98817825, 5710.99359065])
EXIT = np.array([-3325.63675980, 5805.63747100])
START = np.array([-3347.39271299, 5761.26403901])
YAW = 1.40144952123068
DATUM = 224.614691
# Construction set-out for the existing cuts, portals and concrete pads.
# It is independent of the surveyed distance along the eleven F01 slabs.
SET_OUT = 47.


def _unit(v):
    return v / np.linalg.norm(v)


def _left(v):
    return np.array([-v[1], v[0]])


def _ray(yaw):
    return np.array([math.cos(yaw), math.sin(yaw)])


def _alignment():
    # The first and last tangents coincide with the two surveyed F01 lanes.
    # Break each turn into short chords and bisect the joints so no cracks
    # open between the inner and outer wheel paths.
    points = [EXIT]
    left = [_left(_ray(YAW-math.pi/6))]
    corners = [
        (*(EXIT + 525.*_ray(YAW-math.pi/6)), 420.),
        (-1240., 6250., 920.),
        (180., 6420., 830.),
        (2050., 6260., 970.),
        (3680., 6480., 322.),
        (3900., 5850., 260.),
        (1810., 5910., 810.),
        (850., 5780., 620.),
        (-1150., 5900., 850.),
        (-2380., 5820., 550.),
        (*(ENTRY - 305.*_ray(YAW)), 155.)
    ]
    def line(p, tangent):
        count = math.ceil(np.linalg.norm(p-points[-1])/16.)
        for pt in np.linspace(points[-1], p, count+1)[1:]:
            points.append(pt)
            left.append(_left(tangent))

    controls = [EXIT] + [np.array([x,y]) for x,y,_ in corners] + [ENTRY]
    curves = []
    for j, (_,_,r) in enumerate(corners):
        a,b,c = controls[j:j+3]
        incoming, outgoing = _unit(b-a), _unit(c-b)
        theta = math.atan2(_left(incoming)@outgoing,incoming@outgoing)
        d = r*math.tan(abs(theta)*.5)
        tangent = b-incoming*d
        if (tangent-points[-1]) @ incoming < 0.:
            raise ValueError('Mountain tangent overlap')
        line(tangent, incoming)
        first = len(points)-1
        side = math.copysign(r,theta)
        centre = tangent+side*_left(incoming)
        n = math.ceil(abs(theta)*r/10.)
        for t in np.linspace(0.,theta,n+1)[1:]:
            direction = math.cos(t)*incoming+math.sin(t)*_left(incoming)
            normal = _left(direction)
            points.append(centre-side*normal)
            left.append(normal)
        curves.append((first,len(points)-1))
    if (ENTRY-points[-1]) @ _ray(YAW) <= 0.:
        raise ValueError('F01 entry tangent overlap')
    line(ENTRY, _ray(YAW))
    station = np.r_[0.,np.cumsum(np.linalg.norm(np.diff(points,axis=0),axis=1))]+SET_OUT
    return np.array(points),np.array(left),station,curves

# Each circular bend has a constant grade datum, independent of the rolling
# vertical tangents on the straights. At the underpasses the runway is level.
BEND_HEIGHTS = (236., 315., 375., 373., 332., 332., 274., 288., 241., 212., DATUM)
CHECKPOINT_HEIGHTS = (DATUM, 348., 372., 290., 241.)
# Chainages on straight rock spurs with genuine overburden. Snap to joints.
BORES = ((762., 1320.), (1740., 2230.), (3890., 5370.), (6420., 6830.))
SPRING = 2.25
RADIUS = 9.
FACETS = 17
RIB_RADIUS = 8.70


# Two high, exposed straights span natural low ground. Short covered
# galleries on opposite flanks shelter the line where it skirts the cliff.
GAPS = ((8080.,8780.,0), (10840.,11540.,0))
GALLERIES = ((3180.,3450.,1), (12800.,13300.,-1))


def _reaches(station,ranges):
    reaches = []
    for start,stop,side in ranges:
        a,b = (int(np.argmin(abs(station-s))) for s in (start,stop))
        reaches.append(dict(first=a,last=b,start_m=round(float(station[a]),7),
                            end_m=round(float(station[b]),7),side=side))
    return reaches


def _smooth(u):
    t = np.clip(u, 0., 1.)
    return t*t*(3.-2.*t)


def _profile():
    p, left, station, bends = _alignment()
    length = station[-1]+51.
    centres = np.arange(5)*length/5.
    floors = [(station[a],station[b],z) for (a,b),z in zip(bends,BEND_HEIGHTS)]
    floors.extend((stop-95.,stop+95.,z) for stop,z in zip(centres[1:],CHECKPOINT_HEIGHTS[1:]))
    floors.extend([(0.,130.,DATUM), (length-75.,length,DATUM)])
    floors.sort()
    # Refine each Hermite ramp to limit the change of grade between
    # neighbouring solids. Grade is exactly zero on horizontal curves.
    refined = list(station)
    for (_,a,z0),(b,_,z1) in zip(floors,floors[1:]):
        if b <= a:
            raise ValueError("Freight deck lands on a curve")
        if z0 == z1:
            continue
        maximum = .006*(b-a)**2 / (6.*abs(z1-z0))
        for lo,hi in zip(station,station[1:]):
            if hi>a and lo<b and hi-lo>maximum:
                refined.extend(np.linspace(lo,hi,math.ceil((hi-lo)/maximum)+1)[1:-1])
    refined = np.sort(refined)
    p = np.column_stack([np.interp(refined,station,v) for v in p.T])
    left = np.column_stack([np.interp(refined,station,v) for v in left.T])
    station = refined
    height = np.full_like(station, DATUM)
    for (_,a,z0),(b,_,z1) in zip(floors,floors[1:]):
        height += (z1-z0)*_smooth((station-a)/(b-a))
    distance = np.abs(station[:,None] - np.r_[centres,length]).min(axis=1)
    widths = 8.+8.*_smooth((distance-66.)/116.)
    checkpoints = _stops(p,station,centres)
    return np.column_stack([p,height]),left,station,widths,checkpoints


def _stops(p,station,centres):
    checkpoints = [dict(index=0, station_m=0., center=[*START.tolist(),DATUM], yaw_rad=YAW)]
    for i,stop in enumerate(centres[1:],1):
        idx = np.searchsorted(station,stop)
        direction = _unit(p[idx]-p[idx-1])
        point = p[idx-1]+(stop-station[idx-1])*direction
        checkpoints.append(dict(index=i,station_m=round(stop,7),
            center=[*point.round(8).tolist(),CHECKPOINT_HEIGHTS[i]],
            yaw_rad=round(math.atan2(direction[1],direction[0]),12)))
    return checkpoints


def _original():
    # Eleven physical lane segments at F01, merged neither with the new
    # track nor with the terrain. Its cross-section turns through 30 degrees.
    p = [np.r_[ENTRY,DATUM]]
    fore = _ray(YAW)
    for angle in np.linspace(0.,math.pi/6,10):
        q = START + (20.+12.*math.sin(angle))*fore + 12.*(math.cos(angle)-1.)*_left(fore)
        p.append(np.r_[q,DATUM])
    p.append(np.r_[EXIT,DATUM])
    return np.asarray(p)


def _bench(world, points, checkpoints, gaps):
    # Exact nearest-segment projection in the contact grid. Flatten the
    # witness vertices on each side of each tyre path before blending the
    # cuts and retaining slopes back into the *original* mountain.
    axis = np.linspace(-world.half,world.half,world.n)
    if abs(axis[1]-axis[0]-20.) > 1.e-8:
        raise ValueError('Unexpected alpine grid spacing')
    x = np.where((axis>=-3600.) & (axis<=4000.))[0]
    y = np.where((axis>=5280.) & (axis<=6660.))[0]
    shape = (len(y),len(x))
    best = np.full(shape,np.inf)
    bench = np.zeros(shape)
    lane = np.vstack([points,_original()[1:]])
    for a,b in zip(lane,lane[1:]):
        # Only intersect grid nodes within a local 200 m window.
        j0,i0 = np.maximum(np.floor((a[:2]-[axis[x[0]],axis[y[0]]]-120.)/20.).astype(int),0)
        j1,i1 = j0+14,i0+14
        dy,dx = axis[y[i0:i1],None]-a[1],axis[x[None,j0:j1]]-a[0]
        d = b-a
        f = np.clip((dx*d[0]+dy*d[1])/(d[:2]@d[:2]),0.,1.)
        d2 = (dx-d[0]*f)**2 + (dy-d[1]*f)**2
        subset = best[i0:i1,j0:j1]
        use = d2<subset
        bench[i0:i1,j0:j1][use] = a[2]+f[use]*d[2]
        subset[use]=d2[use]
    distance = np.sqrt(best)
    # 20 m square terrain cells have a 28.29 m diagonal. A 37 m shelf
    # covers every cell intersecting the entire 16 m driving surface.
    mask = 1.-_smooth((distance-37.)/38.)
    # On the two valley crossings leave the original terrain below the
    # slab. Suppress fill at each true bearing point and feather the cut
    # over the approach span, well away from freight station foundations.
    for gap in gaps:
        a,b = gap["first"],gap["last"]
        tangent = _unit(points[b,:2]-points[a,:2])
        along = (axis[x][None,:]-points[a,0])*tangent[0] + (axis[y][:,None]-points[a,1])*tangent[1]
        to_end = np.linalg.norm(points[b,:2]-points[a,:2])-along
        entrance = np.minimum(along,to_end)
        side = (axis[x][None,:]-points[a,0])*tangent[1] - (axis[y][:,None]-points[a,1])*tangent[0]
        mask *= 1.-_smooth((entrance-5.)/42.)*(1.-_smooth((np.abs(side)-80.)/15.))
    ij = np.ix_(y,x)
    old = world.heights[ij]
    new = old+(bench-.50-old)*mask
    for cp in checkpoints:
        cx,cy,cz = cp["center"]
        # Broad, level benches carry the entire plinth and retaining walls.
        radius = np.hypot(axis[x][None,:]-cx,axis[y][:,None]-cy)
        weight = 1.-_smooth((radius-(87. if cp["index"]==0 else 62.))/28.)
        # The shallowest original footing ends at -0.31 m.
        new += (cz-.30-new)*weight
    world.heights[ij] = np.where(new==old,old,new.round(7))
    return int(np.count_nonzero(old!=world.heights[ij]))

# Six planar faces in crossing order. Only the outer rock roof may warp
# between hillside samples, so select the outward diagonal of that quad.
_QUADS = ((0,3,2,1), (4,5,6,7), (0,1,5,4), (1,2,6,5), (2,3,7,6), (3,0,4,7))
_WEDGE = ((0,1,2), (3,4,5), (0,1,4,3), (1,2,5,4), (2,0,3,5))


def _hull(part, section, side, vertices):
    xyz = np.round(vertices, 7)
    # A triangle prism centroid sits strictly inside both chamfer faces.
    centre = np.mean(xyz,axis=0).round(8)
    p = (xyz-centre).round(8)
    faces,planes = [],[]
    def triangle(a,b,c):
        n = np.cross(p[b]-p[a],p[c]-p[a])
        n /= np.linalg.norm(n)
        if n@p[a] < 0.:
            b,c = c,b
            n *= -1.
        return [a,b,c], np.r_[n,-n@p[a]]
    for indices in (_WEDGE if len(xyz)==6 else _QUADS):
        face,plane = triangle(*indices[:3])
        if len(indices)==4:
            a,b,c,d = indices
            dist = plane[:3]@p[d]+plane[3]
            if dist > 1.e-6:
                a,b,c,d = b,c,d,a
                face,plane = triangle(a,b,c)
            other,plane2 = triangle(a,c,d)
            faces.append(other)
            if abs(dist)>1.e-6:
                planes.append(plane2)
        faces.append(face)
        planes.append(plane)
    planes = np.round(np.array(planes),10)
    if not np.isfinite(planes).all() or (planes[:,:3]@p.T + planes[:,3:]).max()>2.e-6:
        raise ValueError(f"Non-convex mountain contact {part} {section} {side}")
    return dict(id=f"alpine-{part}-{section:04d}-{side}",kind="mesh",
                role="meridian-alpine",part=part,section=int(section),side=side,
                center=centre.tolist(),half=np.abs(p).max(axis=0).tolist(),
                vertices=p.tolist(),faces=faces,planes=planes.tolist(),
                landable=part=="deck",color="#374656" if part=="deck" else "#526273")


def _profile_blocks(points, normals, station, widths, world):
    blocks = []
    tunnels = []
    sides = np.c_[normals,np.zeros(len(points))]
    up = np.array([0.,0.,1.])
    edges = sides*widths[:,None]*.5
    for i in range(len(station)-1):
        a,b = points[i:i+2]
        l,r = edges[i:i+2]
        slab = np.array([a+l,a-l,b-r,b+r])
        blocks.append(_hull("deck",i,0,np.vstack([slab-.80*up,slab])))

    for number,(start,stop) in enumerate(BORES):
        # The long ridge bores use a full half circle. Shorter cuts
        # rise from taller walls into a shallower elliptical vault.
        spring,rise_m = (SPRING,RADIUS) if number%2==0 else (4.85,4.60)
        top_z = spring + rise_m*math.cos(math.pi/(2*FACETS))
        first,last = (int(np.argmin(abs(station-s))) for s in (start,stop))
        roof = {}
        for j in range(first,last+1):
            a = points[j]
            depth = world.terrain_z(*a[:2])-a[2]
            if depth < 15.:
                raise ValueError("Tunnel leaves natural overburden")
            # The summit directly over the bore is restored with convex
            # rock contacts. Grade down at each portal to expose the lip.
            blend = float(_smooth(min(station[j]-station[first],station[last]-station[j])/105.))
            rise = 14.+blend*(depth-14.)
            roof[j] = {0:rise}
            for sign in (1,-1):
                p = a + sign*78.*sides[j]
                roof[j][sign] = float(world.terrain_z(*p[:2])-p[2])-2.
        rings = []
        tunnels.append(dict(start_m=round(station[first],7),end_m=round(station[last],7),
                            first=first,last=last,radius_m=RADIUS,spring_m=spring,rise_m=rise_m,
                            facets=FACETS,ring_radius_m=RIB_RADIUS,ring_sections=rings))
        for i in range(first,last):
            if np.linalg.norm(sides[i]-sides[i+1])>1.e-8:
                raise ValueError("Curved tunnel section")
            def pos(j, t, z):
                return points[j] + t*sides[j] + z*up
            def band(l,r,lo,hi):
                return [pos(i,l,lo),pos(i,r,lo),pos(i+1,r,hi),pos(i+1,l,hi)]
            def flat(l,r,bottom,top):
                return band(l,r,bottom,bottom)+band(l,r,top,top)
            blocks.append(_hull("roof",i,0,
                band(15.,-15.,top_z,top_z)+band(15.,-15.,roof[i][0],roof[i+1][0])))
            # Each liner chord is its own convex fan segment. The exact
            # central chord is also the lowest face of the rock crown.
            def arc(k,r):
                t = k*math.pi/FACETS
                return (r*math.cos(t),spring+(rise_m+r-RADIUS)*math.sin(t))
            for sign in (1,-1):
                h,l = (15.,9.) if sign==1 else (-9.,-15.)
                blocks.append(_hull("wall",i,sign,flat(h,l,-1.,top_z)))
                for k in range(FACETS//2):
                    profile = (arc(k,RADIUS),(RADIUS,top_z),arc(k+1,RADIUS))
                    verts = [pos(j,sign*y,z) for j in (i,i+1) for y,z in profile]
                    item = _hull("liner",i,sign,verts)
                    item["id"] += f"-{k}"
                    blocks.append(item)
                # Key each outside cheek into the untouched mountain.
                # The inner plane mates with the wall and crown together.
                l,r = (78.,15.) if sign==1 else (-15.,-78.)
                foot = min(-2.,roof[i][sign]-5.,roof[i+1][sign]-5.)
                top = [pos(j,t,roof[j][sign if abs(t)>15. else 0])
                       for j,t in ((i,l),(i,r),(i+1,r),(i+1,l))]
                blocks.append(_hull("rock",i,sign,band(l,r,foot,foot)+top))
            # Full rolled collars at both mouths, then at regular bays.
            # Sweep along the grade so the feet meet both spring lines.
            if i in (first,last-1) or (i-first)%3==0 and i<last-2:
                rings.append(i)
                depth = 1.65 if i in (first,last-1) else .82
                f = depth/(station[i+1]-station[i])
                lo = 0. if i==first else (1.-f if i==last-1 else .5-.5*f)
                for k in range(FACETS):
                    profile = (arc(k,RIB_RADIUS),arc(k,RADIUS+.04),
                               arc(k+1,RADIUS+.04),arc(k+1,RIB_RADIUS))
                    vertices = [pos(i,y,z)+t*(points[i+1]-points[i])
                                for t in (lo,lo+f) for y,z in profile]
                    item = _hull("collar",i,0,vertices)
                    item["id"] += f"-{k}"
                    blocks.append(item)

    return blocks,tunnels


def _survey(points,station):
    # Rebase once onto real horizontal distance from the F01 checkpoint.
    # Include all nine turn chords and the full exit tangent before placing
    # the four structures on the level pads. Do not move cuts or grades.
    original = _original().round(7)
    approach = np.linalg.norm(START-ENTRY)
    through = np.linalg.norm(np.diff(original[:,:2],axis=0),axis=1).sum()
    station = station.round(7) + round(float(through-approach-SET_OUT),7)
    length = round(float(station[-1]+approach),7)
    checkpoints = _stops(points[:,:2],station,np.arange(5)*length/5.)
    return station,length,checkpoints


def install_alpine(world):
    if "meridian_alpine" in world.vaderland:
        raise ValueError("Mountain circuit already installed")
    points,normals,station,widths,pads = _profile()
    blocks,tunnels = _profile_blocks(points,normals,station,widths,world)
    gaps = _reaches(station,GAPS)
    galleries = _reaches(station,GALLERIES)
    changed = _bench(world,points,pads,gaps)

    station,length,checkpoints = _survey(points,station)
    for reach in tunnels+gaps+galleries:
        reach["start_m"] = round(float(station[reach["first"]]),7)
        reach["end_m"] = round(float(station[reach["last"]]),7)

    world.obstacles.extend(blocks)
    world._shells.extend((o,np.asarray(o["planes"])) for o in blocks)
    world.vaderland["meridian_alpine"] = dict(name="F01 Mountain Circuit",
        points=points.round(7).tolist(),widths_m=widths.round(7).tolist(),
        stations_m=station.round(7).tolist(),length_m=length,
        tunnels=tunnels,checkpoints=checkpoints,original=_original().round(7).tolist(),
        gaps=gaps,galleries=galleries,terrain_cells=changed)
