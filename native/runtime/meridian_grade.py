"""Versioned Meridian grading on top of the unchanged Grand Loop survey."""
import re
import numpy as np

ENVIRONMENT = "vaderland-33-meridian"
VERSION = "33.1-meridian-r9"
PARENT_PIN = "3246de7571f50e2af2fb7edaf41094db32ff590ca3ff6275e69efde70e85d607"


R02_PIN = "99188c1472f474e035d9fd827375f0aece8afb07d9e60ba1fb30184de93bd491"


R03_PIN = "671a9ee2c8fb5e7f294eb4da5fd66767f056582c322536e21a5edc7f78c55197"


R04_PIN = "508e1d9e94caa1802c8c1f411cd244b737b6927e16e67b92f4689ebd4de67485"
R07_PIN = "db61408c64bae9490d03fdd3521f6044fd862348321ddc933e2c3cac3f1d5be3"


R08_PIN = "87e5efad9a474439b34a5cbf09b2e939161e1e7b9663549b606f989e8d455193"
PIN = "cf2d1224884f4222fb01713d0e73e8cb81709f92f4e4e11555be089bccb2b8bd"


def register_pin():
    # Bind only the new survey. Keep historical hashes and Python plant
    # sources byte-identical for the original checkpoint readers.
    from vtx.harpie_live import WORLD_PINS
    WORLD_PINS[ENVIRONMENT] = PIN


def _ramp(x):
    u = np.clip(x, 0., 1.)
    return u*u*u*(10. + u*(6.*u - 15.))


def grade(world):
    """Apply the same plane to the physical hfield and its public mesh samples."""
    land = world.vaderland
    avenue = next(r for r in land["routes"] if r["name"] == "Meridian Avenue")
    path = np.asarray(avenue["points"])
    north0, north1 = path[[0,-1],1]
    z0, z1 = (world.terrain_z(*p) for p in path[[0,-1]])
    slope = (z1-z0)/(north1-north0)
    step = 2.*world.half/(world.n-1)
    axis = np.linspace(-world.half,world.half,world.n)
    east = np.interp(axis, path[:,1], path[:,0])
    lateral = np.abs(axis[None,:]-east[:,None])
    # Include whole terrain triangles under the verges, even on a bend and
    # at oblique end caps. Blend the residual, not the original relief, into
    # adjacent streets. Keep the airport and both southern approaches intact.
    shoulder = avenue["width_m"]*.5 + step*1.8
    plane = z0 + (axis - north0)*slope
    reference = np.array([np.interp(x,axis,row) for x,row in zip(east,world.heights)])
    end_weight = _ramp((axis-500.)/(north0-step-500.))*_ramp((north1+810.-axis)/790.)
    correction = (plane-reference)*end_weight
    smooth = np.convolve(correction, np.array([1.,4.,6.,4.,1.])/16.,mode="same")
    transition = 220. + 17.*np.abs(smooth)
    blend = _ramp((lateral-shoulder)/90.)
    outer = _ramp((lateral-shoulder-60.)/transition[:,None])
    delta = (1.-blend)*(plane[:,None]-world.heights)*end_weight[:,None] + blend*smooth[:,None]*(1.-outer)
    delta[axis<=500.,:] = 0.
    if not np.isfinite(delta).all() or np.min(world.heights+delta) < -1e-8:
        raise ValueError("Invalid Meridian elevation field")
    world.heights += delta

    _follow_ground(world, delta, step)
    # Physical launch shelves at surveyed summits. Both renderer and solver
    # read these obstacles, with exactly the same edge and support surface.
    for name, center in (("north", [-1140.,7080.,1146.65]),
                         ("east", [3480.,6900.,1070.95]),
                         ("rim", [6940.,4360.,1280.35])):
        world.obstacles.append(dict(id=f"harpie-{name}-ledge", kind="box",
                                    center=center, half=[1.8,1.5,.65],
                                    color="#615d56", landable=True))
    land["meridian_grade"] = dict(endpoints_m=[float(z0),float(z1)],slope=float(slope),
                                    width_m=avenue["width_m"],parent_sha256=PARENT_PIN)


def _follow_ground(world, delta, step):
    land = world.vaderland
    def shift(xy):
        x, y = xy[:2]
        i = (x+world.half)/step
        j = (y+world.half)/step
        if not 0<=i<world.n-1 or not 0<=j<world.n-1:
            return 0.
        a,b = i-int(i),j-int(j)
        c,r = int(i),int(j)
        return float((1-max(a,b))*delta[r,c] + max(0.,a-b)*delta[r,c+1] +
                     max(0.,b-a)*delta[r+1,c] + min(a,b)*delta[r+1,c+1])

    # Solid hulls use centre-relative vertices and contact planes. Translate
    # groups rigidly so storeys, roof pads and moving parts keep their pivots.
    seen = set()
    def move(xyz,offset=None):
        if not isinstance(xyz,list) or len(xyz)!=3 or id(xyz) in seen:
            return
        seen.add(id(xyz))
        dz = shift(xyz) if offset is None else offset
        if dz:
            xyz[2] += dz

    quarter = land["quarter"]
    blocks = {}
    for lot in quarter["lots"]:
        dz = shift(lot["xy"])
        blocks[lot["id"].removesuffix("-shops")] = dz
        lot["datum"] += dz
    civic = land["civic_district"]
    plaza_dz = shift(civic["plaza"])
    move(civic["plaza"],plaza_dz)
    move(civic["monument"]["center"],plaza_dz)
    for gate in civic["course"]["gates"]:
        move(gate["center"])
    def support(name,position):
        match = re.match(r"market-block-\d+",name)
        return blocks.get(match[0] if match else "",shift(position))
    groups = {}
    for data in land["city_lights"]["buildings"]:
        dz = support(data["support"],data["point"])
        data["roof_m"] += dz
        groups[data["name"].lower().split()[-1] if data["name"].startswith("Exchange") else data["name"].lower().split()[0]] = dz
    landmark = land["parallax"]
    tower_dz = support(landmark["foundation"],landmark["point"])
    groups.update(parallax=tower_dz,instrument=tower_dz,court=tower_dz)
    move(landmark["point"],tower_dz)
    landmark["passage_height_m"] += tower_dz
    move(land["instrument_room"]["origin"],tower_dz)
    court = land["parallax_court"]
    court["datum"] += tower_dz
    for p in court["storefronts"]+court["lamps"]:
        move(p)
    for bed in court["beds"]:
        move(bed["point"])
    for trial in land.get("air_trials",[]):
        if trial["name"] in ("Parallax Thread","Meridian High Line"):
            for gate in trial["gates"]:
                move(gate["center"],tower_dz)
            for p in trial["clear_bounds"]:
                move(p,tower_dz)
    for p in quarter["trees"]+quarter["stalls"]:
        p["z"] += shift(p["xy"])
    for sign in quarter["signs"]:
        sign["height_m"] += shift(sign["xy"])
    for person in quarter["people"]:
        move(person["origin"])
        if person.get("heights"):
            for i in range(len(person["heights"])):
                t = i*2.*np.pi/len(person["heights"])
                point = np.asarray(person["center"]) + np.asarray(person["a"])*np.cos(t)+np.asarray(person["b"])*np.sin(t)
                person["heights"][i] += shift(point)
    park = land["crest_gardens"]
    for item in park["trees"]+park["lamps"]:
        move(item["position"])
    for item in [park["fountain"],*park["fog"]]:
        move(item["center"])
    for p in land["frontage"]["lights"]:
        move(p["xyz"])
    offsets = {}
    for obj in world.obstacles:
        key = obj["id"]
        xyz = obj["center"]
        root = key.split("-")[0]
        if key.startswith(("civic-dais-","civic-monument","civic-turntable","plaza-compass")) or obj.get("motion",{}).get("name") == "vaderland-crest":
            dz = plaza_dz
        elif root in groups:
            dz = groups[root]
        else:
            group = re.match(r"(?:ward-\d+-\d+-\d+|meridian-[a-z]+-\d+|market-block-\d+)(?:-|$)",key)
            base = group[0].rstrip("-") if group else key
            dz = offsets.setdefault(base, support(base,xyz))
        offsets[key] = dz
        if dz:
            move(xyz,dz)
            move(obj.get("motion",{}).get("origin"),dz)
    for pad in land["neighbourhoods"]["pads"]:
        move(pad["center"],offsets.get(pad.get("roof")))


def _ease_streets(world):
    # Keep the established avenue plane, wet cells, seafront, other courses
    # and the measured bridge tie-ins. Smooth the delta on the shared 20 m
    # collision grid, not on the rendered road strip. A compact symmetric
    # kernel preserves a constant grade and damps alternating wheel loads.
    h = world.heights
    axis = np.linspace(-world.half, world.half, world.n)
    x, y = axis[None,:], axis[:,None]
    avenue = next(r for r in world.vaderland["routes"] if r["name"]=="Meridian Avenue")
    xy = np.asarray(avenue["points"])
    offset = np.abs(x - np.interp(y, xy[:,1], xy[:,0]))
    active = _ramp((2100.-np.abs(x))/400.) * _ramp((y-510.)/140.) * _ramp((3900.-y)/390.)
    active *= _ramp((offset-72.)/80.)
    active *= 1.-(1.-_ramp((np.abs(y-2520.)-45.)/90.))*(1.-_ramp((np.abs(x+41.)-265.)/110.))
    smooth = h.copy()
    # At 20 m spacing, four passes give a 28.3 m standard deviation.
    for _ in range(4):
        for d in (0,1):
            smooth = .25*(np.roll(smooth,1,d) + 2.*smooth + np.roll(smooth,-1,d))
    delta = np.round(active*(smooth-h), 7)
    # Parts of the southern grid lie below harbour level on dry land.
    # Check actual chart bounds with one terrain cell of clearance.
    northern_shore = world.harbour["origin"][1] - min(p[1] for p in world.harbour["layout"]["outer"])
    if not np.isfinite(delta).all() or np.any(h+delta < 0.) or np.any(delta[axis <= northern_shore+20.]):
        raise ValueError("Invalid Meridian street grade")
    h += delta
    _follow_ground(world,delta,2.*world.half/(world.n-1))
    world.vaderland["meridian_grade"]["city_smoothing"] = dict(
        cells=int(np.count_nonzero(delta)),max_change_m=float(np.max(np.abs(delta))))


def make_meridian_r8(seed=41031):
    from proving_access import make_approaches_world, survey
    world = make_approaches_world(seed)
    if survey.world_fingerprint(world)!=PARENT_PIN:
        raise ValueError("Meridian requires the verified Loop Approaches survey")
    grade(world)
    _install_stations(world)
    world.id = world.environment_key = ENVIRONMENT
    world.version = "33.1-meridian-r2"
    world.label = "VTX Meridian · continuous avenue"
    if survey.world_fingerprint(world) != R02_PIN:
        raise ValueError("Entry arches require the complete R02 survey")
    _install_avenue_arches(world)
    world.version = "33.1-meridian-r3"
    if survey.world_fingerprint(world) != R03_PIN:
        raise ValueError("Exchange flyover requires the complete R03 survey")
    from meridian_crossing import install_crossing
    _ease_streets(world)
    # The west end of Archive street stopped above Carriage Alley. Round
    # the last 11 m onto the approach, with the full street width carried
    # past the alley. Both ends are now on the existing public network.
    archive = next(r for r in world.vaderland["routes"] if r["name"] == "Archive street")
    if archive["width_m"] != 10. or archive["points"][0] != [-395.8218995209116, 2402]:
        raise ValueError("Archive street alignment changed")
    archive["points"][:1] = [[-400.,2375.]] + [
        [round(-389.-11.*np.cos(a),6), round(2391.+11.*np.sin(a),6)]
        for a in np.linspace(0.,np.pi/2.,9)]
    install_crossing(world)
    world.version = "33.1-meridian-r4"
    if survey.world_fingerprint(world) != R04_PIN:
        raise ValueError("F01 circuit requires the complete R04 survey")
    from meridian_alpine import install_alpine
    from meridian_freight import install_freight
    from meridian_ribs import install_ribs
    install_alpine(world)
    install_freight(world)
    install_ribs(world)
    world.version = "33.1-meridian-r7"
    if survey.world_fingerprint(world) != R07_PIN:
        raise ValueError("Summit requires the intact Meridian R07 survey")
    from meridian_summit import install_summit
    from meridian_headwaters import install_headwaters
    install_summit(world)
    install_headwaters(world)
    _eastern_shelf(world)
    _grade_approaches(world)
    world.label = "VTX Playground · Meridian"
    world.version = "33.1-meridian-r8"
    return world


# The new carriageways occupy previously built land. Translate each parcel
# as a rigid group so renderer, approach tests and solver share the same roof.
STREET_SETBACKS = {
    "courtyard-1570": (54., -48.),
    "courtyard-1597": (42., 6.),
    "courtyard-273": (-12., 36.),
    "courtyard-362": (-6., -30.),
    "ward-07-07-2": (12., 66.),
}


def make_meridian_world(seed=41031):
    from proving_access import survey
    world = make_meridian_r8(seed)
    if survey.world_fingerprint(world) != R08_PIN:
        raise ValueError("Street extensions require the intact Meridian R08 survey")
    by_id = {o["id"]: o for o in world.obstacles}
    for parcel, (dx, dy) in STREET_SETBACKS.items():
        base = by_id[parcel]
        x, y, z = base["center"]
        a, b = base["half"][:2]
        # Seat on the lowest sampled footing, including sloping verges.
        def datum(east, north):
            return min(world.terrain_z(east + i*a, north + j*b)
                       for i in (-1, 0, 1) for j in (-1, 0, 1))
        dz = datum(x + dx, y + dy) - (z - base["half"][2]) - .12
        for key in (parcel, parcel + "-body", parcel + "-crown"):
            if key in by_id:
                item = by_id[key]
                if item["kind"] != "box" or "motion" in item:
                    raise ValueError("Unexpected parcel component " + key)
                u, v, w = item["center"]
                item["center"] = [u + dx, v + dy, w + dz]
    world.version = VERSION
    return world


def _grade_approaches(world):
    """Bench the East perimeter fork and the dry climb to Sound crossing.

    Survey control points in metres (east, north, original Z, finished Z).
    The offline fit minimises total absolute cut and fill on the 20 m grid
    with grade and crossfall constraints on triangles under both road edges.
    Store the centimetre survey here so the physical and visible surfaces
    agree without running an optimiser at startup. No road vectors move.
    """
    if world.half != 8000 or world.n != 801:
        raise ValueError("Unexpected Meridian terrain grid")
    for east, north, before, after in (
        # Eastern descent / East perimeter. Keep their junction at 32.3 m.
        (4360, 800, 27.8, 27.87),
        (4360, 820, 28.8, 29.93),
        (4380, 760, 24.3, 24.6),
        (4380, 780, 25.2, 26.8),
        (4380, 800, 26.5, 28.88),
        (4380, 820, 33.7, 30.94),
        (4380, 840, 33.7, 33),
        (4400, 740, 21.7, 21.91),
        (4400, 760, 23, 24.42),
        (4400, 780, 24.3, 27.72),
        (4400, 800, 25.2, 29.91),
        (4400, 820, 35.4, 31.97),
        (4400, 840, 35, 34.03),
        (4420, 740, 20.7, 21.82),
        (4420, 760, 22, 24.24),
        (4420, 780, 23, 27.51),
        (4420, 800, 37.4, 30.87),
        (4420, 820, 37, 32.64),
        (4420, 840, 36.7, 34.41),
        (4440, 720, 18.4, 18.91),
        (4440, 740, 19.7, 20.67),
        (4440, 760, 21, 23.09),
        (4440, 800, 39, 33.78),
        (4440, 820, 38.7, 35.55),
        (4440, 840, 38.4, 37.31),
        (4460, 800, 40.7, 36.68),
        (4460, 820, 40.4, 38.42),
        (4480, 800, 42, 39.54),
        (4480, 820, 42, 41.13),
        (4500, 800, 43.7, 42.35),
        (4520, 800, 45.3, 44.75),
        # Terminal shore road. Leave the 21.7 m bridge landing intact.
        (-1680, -680, 21.7, 21.48),
        (-1680, -660, 21.7, 20.02),
        (-1660, -700, 21.5, 20.7),
        (-1660, -680, 21.7, 19.19),
        (-1660, -660, 21.7, 17.75),
        (-1660, -640, 20.9, 16.29),
        (-1640, -680, 18.8, 16.99),
        (-1640, -660, 18.7, 15.5),
        (-1640, -640, 16.6, 14.06),
        (-1640, -620, 12.1, 12.62),
        (-1640, -600, 8.8, 10.64),
        (-1620, -640, 11, 11.82),
        (-1620, -620, 9.1, 10.42),
        (-1620, -600, 7.8, 9.29),
        (-1620, -580, 6.5, 7.31),
        (-1600, -620, 8.1, 8.16),
        (-1600, -580, 5.5, 5.95),
    ):
        row, col = (north + 8000) // 20, (east + 8000) // 20
        if abs(world.heights[row, col] - before) > .00001:
            raise ValueError(f"Unexpected approach datum at {east}, {north}")
        world.heights[row, col] = after


def _eastern_shelf(world):
    """Carry the 18 m Eastern descent across the shelf above the ravine.

    The old centreline ran across a 12.5 m transverse drop. Blend into
    the measured neighbouring shelf between unchanged road junctions.
    """
    from scipy.ndimage import gaussian_filter1d

    road = next(r for r in world.vaderland["routes"] if r["name"] == "Eastern descent")
    xy = np.asarray(road["points"], dtype=float)
    if xy.shape != (600, 2) or road["width_m"] != 18:
        raise ValueError("Unexpected Eastern descent survey")
    chainage = np.r_[0., np.cumsum(np.linalg.norm(np.diff(xy, axis=0), axis=1))]
    forward = gaussian_filter1d(np.gradient(xy, axis=0), 4., axis=0)
    forward /= np.linalg.norm(forward, axis=1, keepdims=True)
    left = forward[:, ::-1] * [-1., 1.]
    weight = _ramp(np.minimum((chainage - 1820.) / 570., (2900. - chainage) / 480.))
    road["points"] = np.round(xy + left * (88. * weight)[:, None], 2).tolist()


def _install_stations(world):
    """R02 retains the old world in its original bundle. All coordinates are ENU."""
    import json
    from pathlib import Path
    solids = json.loads(Path(__file__).with_name("station_contacts.json").read_bytes())
    # Bench the heightfield under the through road. Keep the perimeter samples
    # of the 120 m visual terrain patch fixed. The lane itself is a solid.
    axis = np.linspace(-world.half, world.half, world.n)
    for row in np.where(abs(axis - 5760) < 60)[0]:
        for col in np.where(abs(axis + 3340) < 60)[0]:
            if axis[col] >= -3360:
                world.heights[row,col] = min(world.heights[row,col], 224.614691 - .34)
    for side, east, north, top in [("west",-6700,-1460,110.1), ("east",4600,-2940,118.6)]:
        heights = [world.terrain_z(east+x,north+y) for x in range(-60,61,10) for y in range(-50,51,10)]
        if abs(max(heights)+.2-top) > .01:
            raise ValueError(f"Outer {side} foundation datum mismatch: {max(heights)}")
        low, high = min(heights)-.25, top-.19
        solids.append(dict(id=f"outer-{side}-foundation", kind="box",
                           center=[east,north,(low+high)/2], half=[59.99,49.99,(high-low)/2],
                           landable=False, color="#445566"))
    for solid in solids:
        solid["role"] = "station"
    world.obstacles.extend(solids)
    # Index the original physical F01 meshes for surface_z, just as the
    # four checkpoint copies are indexed by install_freight.
    world._shells.extend((o, np.asarray(o["planes"])) for o in solids
                         if o["kind"] == "mesh" and o["id"].startswith("f01-"))
    for name,point in [("F01 freight",[-3340,5760]),("Outer West",[-6700,-1460]),("Outer East",[4600,-2940])]:
        world.vaderland["places"].append(dict(name=name,point=point))


def _install_avenue_arches(world):
    """R03. Sagittal sections of each arch are shared by MuJoCo and Godot.

    ENU coordinates in metres. The solid shoulder begins 4 m outside the
    pavement. Only overhead segments are excluded from the NV-001 support
    search. Every segment remains a collidable hull for every vehicle.
    """
    from math import cos, pi, sin
    from scipy.spatial import ConvexHull

    avenue = next(r for r in world.vaderland["routes"] if r["name"] == "Meridian Avenue")
    xy = np.asarray(avenue["points"])
    if avenue["width_m"] != 70.0:
        raise ValueError("Entry arches require the original Meridian carriageway")
    entries = []
    # Northing, rise to spring line, corner radius, radial members per side, depth, shell.
    for number, (y, rise, radius, count, depth, gauge) in enumerate((
            (1106., 23., 18., 7, 6., 4.4),
            (1258., 22., 13., 4, 4.5, 3.6),
            (1500., 24., 15., 6, 7., 5.0)), 1):
        x = round(float(np.interp(y, xy[:, 1], xy[:, 0])), 6)
        floor = round(float(world.terrain_z(x, y)), 6)
        opening = 39.
        shoulder = opening - radius
        anchor = [x, y, floor]
        entries.append(dict(index=number, center=anchor, spring_m=rise, radius_m=radius,
                            depth_m=depth, thickness_m=gauge, clear_width_m=2*opening, facets=count))

        def solid(part, side, index, profile):
            verts = np.round([[x+side*u, y+v, floor+z] for v in (-depth/2, depth/2)
                              for u, z in profile], 6)
            center = (verts.min(axis=0) + verts.max(axis=0)) / 2.
            local = np.round(verts - center, 7)
            hull = ConvexHull(local)
            faces = []
            for (a, b, c), plane in zip(hull.simplices, hull.equations):
                if np.dot(np.cross(local[b] - local[a], local[c] - local[a]), plane[:3]) < 0:
                    b, c = c, b
                tri = [int(a), int(b), int(c)]
                start = tri.index(min(tri))
                faces.append(tri[start:] + tri[:start])
            planes = np.unique(np.round(hull.equations, 10), axis=0)
            if len(planes) != 6 or len(faces) != 12:
                raise ValueError("Entry arch has a non-planar section")
            world.obstacles.append(dict(
                id=f"meridian-entry-{number}-{part}-{side}-{index}", kind="mesh",
                role="avenue-arch", part=part, gate=number, side=side, section=index,
                center=np.round(center, 7).tolist(), half=np.max(abs(local), axis=0).tolist(),
                landable=False, color="#273345", vertices=local.tolist(),
                faces=sorted(faces), planes=planes.tolist()))

        for side in (-1, 1):
            solid("pier", side, 0, [(opening, -1.), (opening+gauge+1., -1.),
                                   (opening+gauge, rise), (opening, rise)])
            def corner(j, r):
                theta = pi*j/(2*count)
                return shoulder+r*cos(theta), rise+r*sin(theta)
            for j in range(count):
                solid("bend", side, j, [corner(j, radius), corner(j, radius+gauge),
                                       corner(j+1, radius+gauge), corner(j+1, radius)])
        high = rise + radius
        solid("lintel", 1, 0, [(-shoulder, high), (-shoulder, high+gauge),
                               (shoulder, high+gauge), (shoulder, high)])
    world.vaderland["meridian_entrance"] = dict(parent_sha256=R02_PIN, arches=entries)
