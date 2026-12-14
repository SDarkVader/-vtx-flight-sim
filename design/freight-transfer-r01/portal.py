"""F01 paired loading-vault portals. Evaluated by freight.py in the formed study."""

def _formed_portals():
    group = '05   Loading vault'
    # Section coordinates are distance from the centre of the hall along X
    # and offset outwards from the rectangular 8.00 m × 5.60 m clear opening.
    centre, half, height = 7.5, 4.0, 5.6

    def rounded(profile, radius):
        # Roll the exposed edges before sweeping the sheet around each knee.
        # Keeping common vertices gives the shoulder a continuous optical normal.
        result = []
        for i, (x, r) in enumerate(profile):
            def approach(p):
                dx, dr = p[0] - x, p[1] - r
                f = min(.43, radius / math.hypot(dx, dr))
                return x + f * dx, r + f * dr
            a = approach(profile[i - 1])
            b = approach(profile[(i + 1) % len(profile)])
            for k in range(6):
                t = k / 5
                u = 1 - t
                result.append((u*u*a[0] + 2*u*t*x + t*t*b[0],
                               u*u*a[1] + 2*u*t*r + t*t*b[1]))
        return result

    # Two short rolled corners are tangent to the full lintel and jambs.
    # The outside leg splays into the wing. The bolt land stays parallel
    # to the lane so the original connection plates sit against a flat seat.
    leg = [(-.12, 0), (.46, 0), (1.20, 0), (2.14, 0), (3.19, 0),
           (4.18, 0), (4.93, 0), (5.35, 0), (height, 0)]
    knee = [(height, i * pi / 32) for i in range(17)]

    def sweep(end, profile, stations, finish):
        rings = []
        for side, z, angle in stations:
            ring = []
            for x, r in profile:
                spread = max(0.0, r - .85) * (1 - z / height)**2
                reach = half + cos(angle)*r + spread * (.87 if side < 0 else .61)
                ring.append((end*x, centre + side*reach, z + sin(angle)*r))
            rings.append(ring)
        # Keep outward winding at both mirrored road ends.
        area = sum(x*b - r*a for (x,r),(a,b) in zip(profile,profile[1:]+profile[:1]))
        if area * end > 0:
            for ring in rings:
                ring.reverse()
        n = len(profile)
        last = (len(rings)-1)*n
        faces = [tuple(reversed(range(n))), tuple(range(last, last+n))]
        for k in range(0, last, n):
            for j in range(n):
                a, b = k+j, k+(j+1)%n
                faces.append((a, b, b+n, a+n))
        mesh([v for ring in rings for v in ring], faces, finish)

    def arch(path):
        return [(-1,z,a) for z,a in path] + [(1,z,a) for z,a in reversed(path)]

    run = arch(leg + knee[1:])
    for end in (-1, 1):
        name = 'Portal east' if end > 0 else 'Portal west'
        # These are the actual bearing surfaces measured by the road probes.
        # The liner steps away from them towards daylight, never into the lane.
        batch(group, name + ' | deep reveal and bearing seat', .016)
        for side in (-1, 1):
            box(end*15.43, centre + side*4.675, 2.75, .60, 1.35, 5.72, A)
            box(end*15.126, centre + side*4.584, 2.75, .091, 1.122, 5.72, B)
        box(end*15.12, centre, 6.225, 1.22, 10.70, 1.25, A)
        box(end*14.95, centre, 6.874, .84, 10.64, .102, B)

        # A dark recessed web shows through the open seams. Rounded silver
        # faces bear against it, leaving the old tie plates and bolts proud.
        batch(group, name + ' | load path and rolled shoulders', 0)
        sweep(end, [(15.68,.024),(15.812,.086),(15.812,1.39),(15.68,1.39)], run, B)
        sweep(end, rounded([(15.71,.020),(15.825,.055),(15.899,.103),
                            (15.899,.128),(15.789,.128),(15.71,.078)],.017), run, A)
        sweep(end, rounded([(15.79,.237),(15.970,.246),(15.983,.318),
                            (15.945,.405),(15.945,.810),(15.84,.868),
                            (15.79,.868)],.038), run, P)
        sweep(end, rounded([(15.78,.924),(15.873,.924),(15.874,1.177),
                            (15.817,1.302),(15.594,1.472),(15.169,1.505),
                            (15.139,1.394),(15.691,1.252)],.063), run, P)
        # Hidden side of the load spreader. Each wide return tapers from
        # the jamb into the retained wall, above the original road kerb.
        sweep(end, rounded([(15.101,1.225),(15.661,1.241),(15.752,1.319),
                            (15.59,1.456),(15.073,1.418)],.036), run, A)

        # Three luminous inserts per end, like the original. Each vertical
        # lens ends in its own shadow joint just below the continuous head.
        batch(group, name + ' | recessed lane guides', 0)
        lamp = rounded([(15.808,.146),(15.852,.153),(15.865,.165),
                        (15.865,.202),(15.846,.216),(15.808,.216)],.007)
        for side in (-1, 1):
            sweep(end, lamp, [(side,.13,0),(side,5.56,0)][::-side], E)
        sweep(end, lamp, arch(knee), E)

        # Seat the existing F01 lettering at X = ±15.99 between the
        # shoulders. The dark face folds back instead of projecting a sign.
        batch(group, name + ' | recessed nameplate and sill seats', .011)
        yz(end*15.779, end*.192, [(5.48,6.477),(5.75,6.337),(9.25,6.337),
            (9.52,6.477),(9.52,6.877),(9.25,7.018),(5.75,7.018),(5.48,6.877)], B)
        for side in (-1,1):
            # The four existing stop markers mount on a continuous wear strip.
            box(end*15.988, centre + side*4.30, 1.055, .064, .19, 1.54, A)
            # A single batten continues the sill underneath the bolt line.
            box(end*15.949, centre + side*4.615, .345, .085, .402, .465, B)


_formed_portals()
del _formed_portals
