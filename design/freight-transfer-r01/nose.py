"""R01 landing table. Executed by freight.py before the two contact slabs."""


def _formed_table():
    saved_batch = tag
    group = '03   Landing table'

    # Stations carry (x, y, outward normal x, outward normal y). The running
    # surface stays full width at the landing centre. A 7 m tangent radius
    # leaves a straight 7.2 m identification face at the original nose line.
    def mirror(stations):
        return stations + [(-x, y, -nx, ny) for x, y, nx, ny in reversed(stations)]

    def corner(angle):
        c, s = cos(angle), sin(angle)
        return -3.6 - 7.0*c, -14.4 - 7.0*s, -c, -s

    bend = [corner(i*pi/192) for i in range(96)]
    bend.append((-3.6, -21.4, 0., -1.))
    outline = [p[:2] for p in mirror([(-10.6, -5., -1., 0.)] + bend)]

    # Round the re-entrant shoulder independently of the slab joint. The
    # inner return crosses the mitre so the skin stays seated on both sides.
    angle = math.atan2(4.2, 5.8)
    radius = 1.4
    tangent_y = -5.0 - radius*math.tan(angle/2)
    shoulder = [(-14.8, .8, -cos(angle), -sin(angle))]
    for i in range(25):
        a = angle*(1.0 - i/24)
        shoulder.append((-10.6 - radius*(1.0-cos(a)), tangent_y + radius*sin(a),
                         -cos(a), -sin(a)))
    edge = mirror(shoulder + bend)
    lit_edge = mirror([shoulder[-1]] + bend)

    def sweep(section, material, stations=edge):
        # Each ring uses one set of shared vertices. Cap the two remote
        # ends only, so the folds have no internal station faces.
        area = sum(u*b - v*a for (u, v), (a, b) in zip(section, section[1:] + section[:1]))
        if area < 0:
            section = section[::-1]
        n = len(section)
        verts = [(x + nx*u, y + ny*u, z) for x, y, nx, ny in stations for u, z in section]
        faces = [tuple(range(n)), tuple(range(len(verts)-1, len(verts)-n-1, -1))]
        for start in range(0, len(verts)-n, n):
            for i in range(n):
                a, b = start+i, start+(i+1)%n
                faces.append((a, a+n, b+n, b))
        mesh(verts, faces, material)

    def roll(u, z, r, start, end):
        return [(u + r*cos(a), z + r*sin(a)) for a in
                (radians(start + (end-start)*i/10) for i in range(11))]

    # Section dimensions are metres out from the slab and absolute height.
    # The silver crown rolls inward over a shadow recess. The gunmetal
    # shoe folds another 320 mm beneath the slab to meet the bearing line.
    batch(group, 'Nose | rolled edge and bearing return', 0)
    crown = [(-.145, 7.589)] + roll(.047, 7.526, .063, 90, 0)
    crown += roll(.064, 7.502, .046, 0, -70)
    sweep(crown + [(.005, 7.432), (-.145, 7.432)], P)
    sweep([(-.16, 7.446), (.012, 7.446), (.012, 6.977), (-.16, 6.977)], B)
    shoe = [(-.136, 7.037), (.074, 7.037)] + roll(.074, 7.009, .028, 90, -48)[1:]
    sweep(shoe + [(-.099, 6.817), (-.320, 6.817), (-.320, 6.867),
                  (-.144, 6.902)], A)
    sweep([(-.112, 6.844), (-.127, 6.793), (-.39, 6.793), (-.39, 6.939),
           (-.162, 6.939)], B)
    # Existing deck-edge emitter, shielded by the crown. Stop the strip
    # at the shoulders. The finish pass assigns the cool starboard sector.
    sweep([(.009, 7.345), (.048, 7.345), (.048, 7.393), (.009, 7.393)], E, lit_edge)

    batch(group, 'Nose | cassette joints and recessed lamps', .005)
    # Index the narrow joint covers to real tangent sections rather than
    # spacing them by the tessellation of the curve.
    a, b = shoulder[:2]
    joints = [(a[0] + k*(b[0]-a[0]), a[1] + k*(b[1]-a[1]), a[2], a[3])
              for k in (.025, .35, .675)]
    joints += [(-10.6, tangent_y + (-14.4-tangent_y)*i/6, -1., 0.) for i in range(6)]
    joints += [corner(i*pi/14) for i in range(8)]
    for x, y, nx, ny in mirror(joints):
        def point(u, t, z):
            return x + nx*u - ny*t, y + ny*u + nx*t, z

        def bar(offset, z, length, depth, height, mat):
            beam(point(offset, -length/2, z), point(offset, length/2, z), depth, height, mat)

        bar(.047, 7.233, .151, .081, .457, A)
        bar(.091, 7.226, .104, .018, .406, B)
        bar(.052, 7.041, .190, .094, .050, P)
        if y <= tangent_y:
            bar(.086, 7.367, .237, .048, .106, A)
            bar(.104, 7.367, .180, .021, .060, L)
        for z in (7.115, 7.270):
            bolt(point(.096, 0., z), point(.109, 0., z), .020)

    # Freight.py positions the lettering at y = -21.55, z = 7.157.
    # Keep its backing clear of the strip and the through-deck joints.
    batch(group, 'Nose | recessed freight plaque', .009)
    box(0., -21.467, 7.171, 4.68, .124, .28, B)
    for side in (-1, 1):
        box(side*2.246, -21.531, 7.171, .056, .018, .204, P)

    batch(*saved_batch)
    return outline


nose = _formed_table()
