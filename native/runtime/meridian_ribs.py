"""Freight circuit. Structural steel, gallery hoods and valley bearings in ENU."""
from math import cos, pi, sin

import numpy as np
from meridian_alpine import _hull


def install_ribs(world):
    course = world.vaderland["meridian_alpine"]
    p = np.asarray(course["points"])
    s = np.asarray(course["stations_m"])
    up = np.array([0.,0.,1.])
    blocks = []

    def emit(part, vertices):
        item = _hull(part,len(blocks),side,vertices)
        item["role"] = "meridian-rib"
        blocks.append(item)

    def at(x, lateral, rise):
        station = np.array([np.interp(x,s,v) for v in p.T])
        return station + lateral*left + rise*up

    def lengthwise(part, x, y, u, v, h, k, thick):
        # Lower corners in plan, then matching upper corners.
        lower = [at(x,u,h),at(x,v,h),at(y,v,k),at(y,u,k)]
        emit(part,lower+[q+thick*up for q in lower])

    def across(part, x, depth, section):
        # Swept, quadrilateral transverse profile. Follow the local grade.
        emit(part,[at(station,u,h) for station in (x-depth/2,x+depth/2)
                   for u,h in section])

    for reach in course["gaps"]+course["galleries"]:
        a,b = reach["first"],reach["last"]
        tangent = (p[b]-p[a])/(s[b]-s[a])
        left = np.array([-tangent[1],tangent[0],0.])
        if np.max(abs((p[a:b+1]-p[a])@left)) > .00001:
            raise ValueError("Ribs require a straight surveyed chord")
        side = reach["side"]
        if side:
            # A continuous uphill wall with a haunch. A thin, ribbed
            # cantilever shelters the carriageway without a valley wall.
            for j in range(a,b):
                x,y = s[j:j+2]
                lengthwise("retaining",x,y,side*8.,side*11.,-1.,-1.,10.1)
                lengthwise("hood",x,y,side*9.,-side*8.,9.,9.,.82)
                across("vault",(x+y)/2,y-x,
                       [(side*8.,6.),(side*8.,9.),(side*4.,9.),(side*4.,8.96)])
            for x in np.linspace(s[a]+.6,s[b]-.6,round((s[b]-s[a])/24.)+1):
                # A rolled knee turns the open-side post into a canopy rib.
                def corner(i, r):
                    t = i*pi/12.
                    return (-side*(4.75+r*cos(t)),6.+r*sin(t))
                across("post",x,1.13,[(-side*7.32,-.6),(-side*8.,-.6),
                                     (-side*8.,6.),(-side*7.32,6.)])
                for i in range(6):
                    across("vault",x,1.13,[corner(i,2.57),corner(i,3.25),
                                          corner(i+1,3.25),corner(i+1,2.57)])
                across("vault",x,1.13,[(-side*4.75,8.57),(side*5.,8.57),
                                      (side*5.,9.25),(-side*4.75,9.25)])
            continue
        # Split the two long gaps differently. Each pair of arches has
        # its own surveyed footing. Bearings transfer the load below the
        # deck while the hangers follow its gently changing grade.
        spans = 2 if reach == course["gaps"][0] else 3
        joins = np.linspace(s[a],s[b],spans+1)
        reach["spans"] = spans
        for x in (joins[0], joins[-1]):
            # Key the stringers into both banks, including the terrain
            # cells where the approach bench begins to fall away.
            bed = min(world.terrain_z(*at(x+dx,u,0.)[:2])-at(x,0.,0.)[2]
                      for dx in (-5.,0.,5.) for u in (-8.,0.,8.))-3.
            across("abutment",x,10.,[(-8.,bed),(8.,bed),(7.95,-.58),(-7.95,-.58)])
        for x in joins[1:-1]:
            for side in (-1,1):
                bases = [at(x+dx,side*u,0.) for dx in (-4.,4.) for u in (2.,8.)]
                base = min(world.terrain_z(*q[:2]) for q in bases)-at(x,0,0)[2]-3.
                if base >= -12.:
                    raise ValueError("Bridge foundation outside the valley")
                across("foot",x,8.,[(side*2.,base),(side*8.,base),
                                    (side*7.,-4.),(side*4.,-4.)])
                across("bearing",x,7.,[(0.,-5.),(side*7.,-5.),
                                       (side*8.,-.59),(0.,-.59)])
        for start,end in zip(joins,joins[1:]):
            steps = 28 if spans==2 else 24
            run = np.linspace(start,end,steps+1)
            rise = (end-start)*(.148 if spans==2 else .185)
            height = rise*(1.-np.linspace(-1.,1.,steps+1)**2)-.23
            for side in (-1,1):
                for j,(x,y) in enumerate(zip(run,run[1:])):
                    h,k = height[j:j+2]
                    lengthwise("arch",x,y,side*7.07,side*8.35,h,k,1.72)
                    lengthwise("sill",x,y,side*7.51,side*8.14,-1.49,-1.49,2.43)
                    if j and h > .5:
                        across("hanger",x,.41,[(side*7.53,.34),(side*7.91,.34),
                                               (side*7.91,h+.6),(side*7.53,h+.6)])
            side = 0
            for j in range(3,steps-2,3):
                h = height[j]
                across("crown",run[j],1.10,[(-7.6,h+.4),(7.6,h+.4),
                                             (7.6,h+1.21),(-7.6,h+1.21)])
    world.obstacles.extend(blocks)
    world._shells.extend((item,np.asarray(item["planes"])) for item in blocks)
    course["ribs"] = len(blocks)
