"""F01 formed roof, in the metre frame of freight.py. Applied only by --formed."""


def build_f01_mantle():
    # Loft a single closed shell. The narrow cut-back at the flanks leaves
    # the rear stays and the two independent mast heads outside the roof.
    # Station = half span, leading Y, brow datum Z, trailing crown Z.
    stations = [
        (0.00, -4.26, 20.36, 19.92),
        (1.84, -4.03, 20.22, 19.79),
        (3.65, -3.34, 19.92, 19.59),
        (5.30, -2.25, 19.79, 19.40),
        (6.83, -0.75, 19.61, 19.24),
        (7.92,  0.74, 19.17, 19.23),
        (8.58,  2.25, 18.99, 19.28),
        (8.96,  4.07, 19.17, 19.30),
        (9.38,  5.62, 19.58, 19.33),
        (9.82,  6.22, 19.87, 19.28),
        (10.25, 6.75, 19.57, 19.11),
        (10.82, 7.87, 18.78, 18.52),
        (11.08, 9.03, 18.19, 18.00),
    ]

    def section(x):
        u = abs(x)
        i = next(k for k in range(len(stations)-1) if u <= stations[k+1][0]+1e-7)
        a, b = stations[i:i+2]
        delta = b[0]-a[0]
        t = (u-a[0])/delta

        def ordinate(j):
            def gradient(k):
                left, right = stations[k:k+2]
                return (right[j]-left[j])/(right[0]-left[0])

            def tangent(k):
                if not k:
                    return 0.0
                if k == len(stations)-1:
                    return gradient(k-1)
                before, after = gradient(k-1), gradient(k)
                return 2*before*after/(before+after) if before*after > 0 else 0.0

            return (a[j]+(b[j]-a[j])*t*t*(3-2*t)
                    + delta*t*(1-t)*((1-t)*tangent(i)-t*tangent(i+1)))

        return tuple(ordinate(j) for j in (1,2,3))

    # Main skin rises off the leading radius, then falls toward the back
    # gutter. Two shallow inset cassettes occupy the outer third of the skin.
    def crown(x, q):
        lead, z, rear = section(x)
        y0 = lead+2.52
        return y0+(18.45-y0)*q, (z+0.43)*(1-q)+rear*q

    def profile_at(x):
        y, z, rear = section(x)
        u = abs(x)
        edge = []

        def add(front, height, material):
            # Material belongs to the following edge in the YZ section.
            edge.append(((x,front,height),material))

        add(y,      z-0.135, P)
        add(y+0.05, z+0.010, P)
        add(y+0.21, z+0.149, P)
        add(y+0.57, z+0.278, P)
        add(y+1.32, z+0.388, P)
        for q in (0.0, 0.31, 0.335, 0.825, 0.85, 1.0):
            front, height = crown(x,q)
            inset = 4.23 <= u <= 6.28 and 0.335 <= q <= 0.825
            add(front, height-(0.15 if inset else 0.0), P)
        add(18.62, rear-0.09, A)
        add(18.62, rear-0.33, B)
        add(18.38, rear-0.42, A)
        add(y+2.74, z-0.295, B)
        add(y+1.29, z-0.515, A)
        # A narrow return below a recessed intake. The continuous upper
        # edge and the clipped lower blade catch different sky reflections.
        add(y+0.76, z-0.88, A)
        add(y+0.39, z-0.83, P)
        add(y+0.23, z-0.68, P)
        add(y+0.26, z-0.62, B)
        add(y+0.58, z-0.56, B)
        add(y+0.56, z-0.465, L)
        add(y+0.54, z-0.385, B)
        add(y+0.49, z-0.29, A)
        add(y+0.10, z-0.255, P)
        return edge

    fixed = {0.0,0.32,0.46,4.07,4.23,6.28,6.44,8.47,9.00,10.03}
    half = fixed.copy()
    for a,b in zip(stations,stations[1:]):
        n = max(4,math.ceil((b[0]-a[0])/0.29))
        half.update(a[0]+(b[0]-a[0])*k/n for k in range(1,n+1))
    # Do not leave hairline faces where a grille break meets a loft sample.
    half = sorted(u for u in half if u in fixed or min(abs(u-v) for v in fixed)>0.042)
    spans = [-u for u in reversed(half[1:])] + half
    rings = [profile_at(x) for x in spans]
    width = len(rings[0])
    vertices = [p for row in rings for p,_ in row]
    faces = [tuple(range(width))]
    finishes = [A]
    for i,row in enumerate(rings[:-1]):
        u = abs(0.5*(spans[i]+spans[i+1]))
        for j,(_,skin) in enumerate(row):
            a, b = i*width+j, i*width+(j+1)%width
            if 6 <= j <= 8 and 4.07 < u < 6.44:
                skin = B if j == 7 and 4.23 < u < 6.28 else A
            elif 3 <= j <= 9 and (0.32 < u < 0.46 or 8.47 < u < 9.0):
                skin = A
            if skin is L and (u < 0.46 or u > 8.47):
                skin = B
            faces.append((a,a+width,b+width,b))
            finishes.append(skin)
    faces.append(tuple(reversed(range(len(vertices)-width,len(vertices)))))
    finishes.append(A)
    batch("08   High bay","Swept brow and inset light reveal",0)
    mesh(vertices,faces,A)
    # Keep the section watertight across changes of finish, including the
    # narrow L ribbon. freight.mesh appends one material entry per face.
    store[tag][2][-len(faces):] = finishes

    batch("08   High bay","Recessed louvre pairs and cap seats",0.011)
    for side in (-1,1):
        for k in range(10):
            q = 0.354+k*0.049
            def tip(x):
                y,z = crown(x,q)
                return (side*x,y,z-0.057)
            beam(tip(4.17),tip(6.34),0.215,0.121,A)
        # Close the weather joint above the existing high side parapet.
        # The stepped front stays aft of the backstay's lower anchor.
        yz(side*9.84-0.11,0.22,[(7.04,18.86),(18.22,18.86),(18.22,19.01),
                                (9.00,19.67),(7.60,19.43),(7.04,19.06)],B)
        for shift in (0.0,0.17):
            beam((side*9.99,7.90,19.04+shift),
                 (side*9.99,13.35,18.99+shift),0.12,0.048,A)
        # Short transverse shoes bolt the shell to the five original ribs.
        # Leave the service pipes, fan of stays and travelling crane free.
        for j in range(5):
            y = 1.76+4.06*j
            for x in (1.87,5.66):
                below = 19.33-x*0.76/7.09+0.195
                lead,z,rear = section(x)
                t = (y-lead-2.74)/(18.38-lead-2.74)
                above = (z-0.295)*(1-t)+(rear-0.42)*t+0.055
                if above > below+0.045:
                    box(side*x,y,(below+above)*0.5,0.68,0.49,above-below,B)


build_f01_mantle()
