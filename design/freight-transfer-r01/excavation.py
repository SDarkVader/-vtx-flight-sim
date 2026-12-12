"""Break back the exposed slope outside the R01 loading lane, in survey metres.
The original structure, retaining lines, road, turning circle and contacts on
all playable surfaces are left intact. Parent globals are from freight.py.
"""
def excavate():
    local = random.Random(41031)
    rand = local.uniform
    # Each piece has a foot, a dry seam, a proud crown and a buried tail.
    # Relative heights of the two ends follow the measured slope, not world up.
    def flake(x, y, reach, depth, height, dip, fine=False):
        pts, faces = [], []
        ring = [(-.85,-.32),(-.35,-.57),(.64,-.5),(1.,-.04),
                (.65,.52),(-.34,.54),(-1.,.21)]
        corners = [(u+rand(-.12,.12),v+rand(-.095,.095),rand(-.14,.14)) for u,v in ring]
        sets = [(-.75,.94,.14),(.38,1.,-.17),(.91,.67,.055)] if fine else [
            (-.96,.92,.16),(.08,1.,-.15),(.17,.83,.065),(.25,1.04,-.12),(.79,.96,-.15),(1.,.71,.06)]
        for j,(h,width,back) in enumerate(sets):
            for k,(u,v,n) in enumerate(corners):
                dx = (width*u + h*dip)*reach
                dy = (width*v + back + u*.13)*depth
                sx,sy = x+dx,y+dy
                z = terrain(x,y)+.34*dy-.118*dx+height*(h+n)
                pts.append((sx,sy,z))
                if j:
                    a = (j-1)*7+k
                    b = (j-1)*7+(k+1)%7
                    faces += [(a,b,b+7),(a,b+7,a+7)]
        faces += [tuple(range(6,-1,-1)),tuple(range(len(pts)-7,len(pts)))]
        mesh(pts,faces,Q)
    batch('01   Terrain','Gneiss | stair fractures at the toe of the cut',0)
    # Along the turn the retaining offset is in road normals, not survey Y.
    for start,stop in ((-48.,-17.4),(18.3,42.)):
        station = start
        while station < stop:
            span = min(stop-station,rand(2.5,6.9))
            mid = station+span*.50
            x,y,_ = path(mid,rand(7.92,8.35))
            # Only an excavated face is eligible. The bend runs out onto fill.
            if natural(x,y)>1.05:
                dip = rand(-.12,.07)
                for tier in range(3):
                    px = x+tier*.31
                    py = y+tier*rand(1.04,1.48)
                    flake(px,py,span*rand(.47,.63),rand(1.16,1.94),rand(.62,1.37),dip)
                # Rockfall tails follow the bench. They stay outside the wall.
                for i in range(int(span*15)):
                    s = mid+rand(-.5,.5)*span
                    xx,yy,_ = path(s,rand(6.42,7.87))
                    size = rand(.11,.62)**2
                    flake(xx,yy,size,size*rand(.63,1.6),size*rand(.41,1.22),dip,True)
            station += span
    # Bedding around the bearing seats below the projecting table. Keep the
    # approach and its clearance envelope open. Avoid repeating a rock asset.
    batch('01   Terrain','Foundation | daylighting beds at sockets',0)
    for anchor in (-7.,7.):
        for i in range(6):
            px = anchor+rand(-2.91,2.91)
            py = -14.+i*1.13
            flake(px,py,rand(1.14,2.63),rand(1.2,2.5),rand(.46,1.32),-.13)
            for j in range(13):
                x,y = px+rand(-2.1,2.1),py-rand(.55,2.47)
                r = rand(.13,.76)**2
                flake(x,y,r,.89*r,.68*r,-.12,True)
    # A few daylighting shoulders behind the headhouse. The joint direction
    # carries into the hill while the exposed depth diminishes near the crest.
    for start,stop in ((-28.,-8.),(7.,28.)):
        x = start
        while x < stop:
            w = rand(1.45,3.41)
            y = 21.9+abs(x)*.149+rand(0.,1.32)
            for i in range(3):
                flake(x+.55*i,y+1.95*i,w,rand(1.7,3.48),rand(1.18,2.76),-.13)
            x += w*1.6

    # Narrow chutes shed onto fans. Concentrate big fragments along a
    # fracture's run, thinning to small stones at the deposition edge.
    batch('01   Terrain','Colluvium | protected fans below the headwall',0)
    for mx,my,hand in [(-22.,30.,-1.),(-33.,26.,-1.),(18.,26.,1.),(25.,22.,1.),(35.,19.,1.)]:
        for tier in range(4):
            x = mx+hand*1.45*tier
            y = my-1.72*tier
            flake(x,y,rand(1.9,3.8),rand(1.83,3.47),rand(1.23,2.82),-.17)
            for j in range(18):
                sx,sy = x+rand(-3.16,3.16),y-rand(.2,3.3)
                if abs(sx)<17.6 or sy-lane(sx)<7.4:
                    continue
                radius = rand(.18,1.04)**2
                flake(sx,sy,radius,radius*rand(.72,1.26),radius*.72,-.08,True)

excavate()
del excavate
