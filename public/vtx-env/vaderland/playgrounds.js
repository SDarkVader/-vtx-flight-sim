import * as THREE from 'three';
import {isVaderlandPlaygrounds} from './presentation-version.js';

const PROVING_ROUTES = new Set([
  'Proving Apron Grand Loop access',
  'Proving Apron Grand Loop deck',
  'Proving Apron Grand Loop braking straight',
  'Proving Apron Grand Loop return to Gallery east approach',
]);

function boundsOfGrid(grid) {
  const [east, north] = grid.origin;
  return [east, north, east + (grid.columns - 1) * grid.step_m, north + (grid.rows - 1) * grid.step_m];
}

export function playgroundsFeatures(world) {
  if (!isVaderlandPlaygrounds(world)) return null;
  const {cathedral_speedway: speedway, proving_loop: proving, cirque_stage: cirque} = world.vaderland;
  const grid = speedway?.terrain_grid;
  if (!grid || !grid.origin?.every(Number.isFinite) || grid.origin.length !== 2 ||
      !Number.isInteger(grid.columns) || grid.columns < 2 || !Number.isInteger(grid.rows) || grid.rows < 2 ||
      !(grid.step_m > 0) || grid.heights_cm?.length !== grid.columns * grid.rows ||
      grid.color_ids?.length !== grid.heights_cm.length || !grid.colors?.length || !proving?.sections || !cirque?.ledge) {
    throw new Error('Incomplete reviewed Vaderland Playgrounds scenery');
  }

  const provingSolids = world.obstacles.filter(solid => solid.id.startsWith('proving-loop-'));
  const cirqueSolids = world.obstacles.filter(solid => solid.id === cirque.ledge.id || solid.id === cirque.local_access.rock_step_id);
  const courseMeshes = speedway.meshes.map(mesh => mesh.id);
  if (!provingSolids.length || cirqueSolids.length !== 2 || !courseMeshes.length) {
    throw new Error('Missing shared route or launch geometry');
  }
  return {
    grid, speedway, proving, cirque, provingSolids, cirqueSolids, bounds: boundsOfGrid(grid),
    obstacleIds: new Set([...provingSolids.map(solid => solid.id), ...cirqueSolids.map(solid => solid.id), ...courseMeshes]),
    roadNames: PROVING_ROUTES,
  };
}

function surveyedMaterial(uniforms, vertex, common) {
  return new THREE.ShaderMaterial({
    uniforms,
    side: THREE.DoubleSide,
    vertexShader: 'attribute vec3 surfaceTone; attribute vec3 surfaceGuide; varying vec3 tone, guide;\n'
      + vertex.replace('p = positionWorld.xyz;', 'p = positionWorld.xyz; tone = surfaceTone; guide = surfaceGuide;'),
    fragmentShader: 'uniform sampler2D asphaltColor; uniform sampler2D granite; varying vec3 tone, guide;\n'
      + common + `
      float ledgeMark(vec2 offset,vec2 halfSize,vec2 filterWidth){
        vec2 edge=1.-smoothstep(halfSize-filterWidth,halfSize+filterWidth,abs(offset));
        vec2 coverage=edge*min(halfSize/filterWidth,vec2(1.));
        return coverage.x*coverage.y;
      }
      void main(){
        vec3 normal=normalize(n);
        float light=max(dot(normal,sun),0.);
        float aggregate=texture2D(asphaltColor,p.xy*.39+vec2(p.z*.09)).r;
        float grain=fbm(p.xy*.76+vec2(p.z*.11));
        vec3 surface=tone*(.72+.55*aggregate+.22*grain);
        if(guide.z>2.5 && guide.z<4.5){
          // The exposed deck and its stepping threshold use a coarse nonslip finish.
          float grit=texture2D(granite,p.xy*.42).r;
          float wear=fbm(p.xy*.16);
          surface=tone*(.60+1.40*grit)*(.75+.32*grain+.34*wear);
          if(guide.z<3.5){
            // Five edge ticks and two rear guides share the take-off direction.
            vec2 antialias=max(fwidth(guide.xy)*.53,vec2(.012));
            float tick=2.*clamp(floor(guide.x*.5+.5),-2.,2.);
            float departure=ledgeMark(guide.xy-vec2(tick,4.95),vec2(.50,.14),antialias);
            float rear=ledgeMark(vec2(abs(guide.x)-1.32,guide.y+4.95),vec2(.10,.32),antialias);
            surface=mix(surface,vec3(.58,.36,.14),max(departure,rear)*(.82+.12*wear));
          }
        }else if(guide.z>1.5){
          vec3 weights=pow(abs(normal),vec3(4.));
          weights/=max(dot(weights,vec3(1.)),.001);
          float stone=texture2D(granite,p.yz*.19).r*weights.x
            +texture2D(granite,p.xz*.19).r*weights.y
            +texture2D(granite,p.xy*.19).r*weights.z;
          surface=tone*(.55+2.05*stone)*(.77+.43*grain);
          if(guide.z>4.5){
            // Follow the surrounding gneiss strata and shade the surveyed contact line.
            float bed=p.z+dot(p.xy,vec2(.10,-.064))+4.3*fbm(p.xy*.017);
            float bedding=fbm(vec2(bed*.19,(p.x+p.y)*.034));
            float stained=1.-smoothstep(.25,3.1,guide.x);
            surface*=.68+.57*bedding;
            surface*=mix(vec3(1.),vec3(.57,.67,.73),stained*.63);
          }
        }else if(guide.z>.5){
          float edge=1.-smoothstep(.07,.13,abs(abs(guide.x)-6.55));
          float dash=(1.-smoothstep(.065,.12,abs(guide.x)))*step(.56,fract(guide.y/13.));
          surface=mix(surface,vec3(.46,.34,.14),edge);
          surface=mix(surface,vec3(.58,.54,.40),dash);
        }
        vec3 lit=surface*(mix(vec3(.67,.72,.86),vec3(.36,.43,.63),night)+vec3(.66,.40,.25)*light*(1.-night));
        if(guide.z<-.5) lit=mix(lit,tone, .67);
        gl_FragColor=vec4(haze(lit),1.);
        #include <colorspace_fragment>
      }
      `,
  });
}

function surfaceBatch() {
  const positions = [];
  const tints = [];
  const guides = [];
  return {
    face(points, color, mapping = [[0,0,0],[0,0,0],[0,0,0]]) {
      for (let i = 0; i < 3; i++) {
        positions.push(...points[i]);
        tints.push(color.r, color.g, color.b);
        guides.push(...mapping[i]);
      }
    },
    attach(group, name, material) {
      if (!positions.length) return null;
      const geometry = new THREE.BufferGeometry();
      geometry.setAttribute('position', new THREE.Float32BufferAttribute(positions,3));
      geometry.setAttribute('surfaceTone', new THREE.Float32BufferAttribute(tints,3));
      geometry.setAttribute('surfaceGuide', new THREE.Float32BufferAttribute(guides,3));
      geometry.computeVertexNormals();
      const mesh = new THREE.Mesh(geometry,material);
      mesh.name = name;
      group.add(mesh);
      return mesh;
    },
  };
}

function addFineTerrain(parent, features, uniforms, vertex, terrainFragment) {
  const {grid, speedway, bounds} = features;
  const {columns, rows, origin, step_m: step, heights_cm: heights, color_ids: shades, colors} = grid;
  const edge = grid.edge_blend_m || step;
  const earth = new Set(grid.base_color_ids ?? [shades[0]]);
  const pigment = new Uint8Array(shades.length * 4);
  for (let i = 0; i < shades.length; i++) {
    const x = i % columns, y = Math.floor(i / columns);
    const radius = Math.min(x, columns - 1 - x, y, rows - 1 - y) * step;
    const alpha = earth.has(shades[i]) ? 0 : Math.min(1, radius / edge);
    pigment.set([...colors[shades[i]],alpha].map(value => Math.round(value * 255)),i * 4);
  }
  const trackMap = new THREE.DataTexture(pigment,columns,rows);
  trackMap.minFilter = trackMap.magFilter = THREE.LinearFilter;
  trackMap.needsUpdate = true;

  const crossing = new THREE.Vector2(...speedway.crossing.point);
  const lamps = speedway.lights.filter(([x,y]) => Math.abs(x-crossing.x)<18 && Math.abs(y-crossing.y)<57)
    .map(([x,y]) => new THREE.Vector2(x,y));
  const material = new THREE.ShaderMaterial({
    uniforms: {...uniforms,
      trackMap: {value:trackMap}, trackBounds: {value:new THREE.Vector4(...bounds)},
      trackPixels: {value:new THREE.Vector2(columns,rows)}, trackCrossing: {value:crossing}, trackLamps: {value:lamps},
    },
    vertexShader: vertex,
    fragmentShader: 'uniform sampler2D asphaltColor, trackMap; uniform vec4 trackBounds;\n'
      + 'uniform vec2 trackPixels,trackCrossing,trackLamps['+lamps.length+'];\n'
      + terrainFragment.replace('gl_FragColor=vec4(haze(floorLight),1.);', `
      vec2 surveyUV=(p.xy-trackBounds.xy)/(trackBounds.zw-trackBounds.xy);
      vec2 uv=(surveyUV*(trackPixels-1.)+.5)/trackPixels;
      vec2 filterOffset=.44/trackPixels;
      vec4 trackPigment=texture2D(trackMap,uv)*.56;
      trackPigment+=.11*(texture2D(trackMap,uv+vec2( filterOffset.x,0.))
                         +texture2D(trackMap,uv+vec2(-filterOffset.x,0.))
                         +texture2D(trackMap,uv+vec2(0., filterOffset.y))
                         +texture2D(trackMap,uv+vec2(0.,-filterOffset.y)));
      float grit=texture2D(asphaltColor,p.xy*.63).r;
      float soil=smoothstep(.055,.17,trackPigment.r-trackPigment.g);
      float wear=fbm(p.xy*.13+vec2(4.7,9.1));
      float aggregate=mix(.62+grit*1.1+.24*grain,.63+.58*wear+.26*grain,soil);
      vec3 trackLight=mix(vec3(.65,.69,.77),vec3(.33,.39,.53),night)
        +vec3(.65,.43,.24)*lambert*(1.-night);
      vec3 pigment=trackPigment.rgb * trackPigment.rgb;
      pigment=mix(pigment,pigment*vec3(.74,.95,1.15),soil*.57);
      vec3 trail=pigment*trackLight*aggregate;
      vec2 toTunnel=abs(p.xy-trackCrossing);
      if(toTunnel.x<21. && toTunnel.y<58.){
        float shelter=(1.-smoothstep(7.,9.,toTunnel.x))*(1.-smoothstep(13.,18.,toTunnel.y));
        trail*=1.-.38*shelter;
        for(int i=0;i<`+lamps.length+`;++i){
          float glow=1.-smoothstep(0.,9.8,distance(p.xy,trackLamps[i]));
          trail+=vec3(.17,.091,.035)*glow*glow*night;
        }
      }
      floorLight=mix(floorLight,trail,trackPigment.a);
      gl_FragColor=vec4(haze(floorLight),1.);
      `),
  });
  material.addEventListener('dispose',()=>trackMap.dispose());

  const tile = 80;

  for (let startN = 0; startN < rows - 1; startN += tile) {
    for (let startE = 0; startE < columns - 1; startE += tile) {
      const nx = Math.min(columns - 1 - startE, tile) + 1;
      const ny = Math.min(rows - 1 - startN, tile) + 1;
      const position = new Float32Array(nx * ny * 3);
      const normal = new Float32Array(nx * ny * 3);
      const indices = new Uint16Array((nx - 1) * (ny - 1) * 6);
      let index = 0;
      for (let j = 0; j < ny; j++) {
        const y = startN + j;
        const lower = Math.max(0, y - 1), upper = Math.min(rows - 1, y + 1);
        for (let i = 0; i < nx; i++) {
          const x = startE + i;
          const left = Math.max(0, x - 1), right = Math.min(columns - 1, x + 1);
          const k = j * nx + i, surveyed = y * columns + x;
          const dx = (heights[y * columns + right] - heights[y * columns + left]) / (100 * step * (right - left));
          const dy = (heights[upper * columns + x] - heights[lower * columns + x]) / (100 * step * (upper - lower));
          const length = Math.hypot(dx, dy, 1);
          position.set([origin[0] + x * step, origin[1] + y * step, heights[surveyed] * .01], k * 3);
          normal.set([-dx/length, -dy/length, 1/length], k * 3);
          if (i < nx - 1 && j < ny - 1) {
            indices.set([k,k+1,k+nx+1,k,k+nx+1,k+nx], index);
            index += 6;
          }
        }
      }
      const geometry = new THREE.BufferGeometry();
      geometry.setAttribute('position', new THREE.BufferAttribute(position, 3));
      geometry.setAttribute('normal', new THREE.BufferAttribute(normal, 3));
      geometry.setIndex(new THREE.BufferAttribute(indices, 1));
      const mesh = new THREE.Mesh(geometry, material);
      mesh.name = 'Cathedral Speedway fine surveyed terrain';
      parent.add(mesh);
    }
  }
}

function readStations(profile) {
  const courses = new Map();
  let chain = 0;
  for (const [key, section] of Object.entries(profile.sections)) {
    const centers = section.centerline_enu.map(point => new THREE.Vector3(...point));
    const left = section.left_enu.map(point => new THREE.Vector3(...point));
    const right = section.right_enu.map(point => new THREE.Vector3(...point));
    const distance = [chain];
    for (let i = 1; i < centers.length; i++) distance.push(distance[i - 1] + centers[i].distanceTo(centers[i - 1]));
    chain = distance.at(-1);
    courses.set(key, {centers, left, right, distance, halfWidth: section.width_m / 2, source: section});
  }
  return courses;
}

function courseCorners(vertices, course, first) {
  const ids = new Map();
  for (const station of [first, first + 1]) {
    for (const [side, points] of [[-1, course.left], [1, course.right]]) {
      const index = vertices.findIndex(vertex => vertex.distanceToSquared(points[station]) < .002 ** 2);
      if (index < 0) throw new Error('Missing driving corner in Proving Apron collision hull');
      ids.set(index, [side * course.halfWidth, course.distance[station], 1]);
    }
  }
  if (ids.size !== 4) throw new Error('Duplicate driving corner in Proving Apron collision hull');
  return ids;
}

function terrainRibbon(batch, ground, stations, first, last, color, width, offset, style, liftAt = null) {
  if (first >= last) return;
  const triangles = [];
  let previous;
  for (let i = first; i <= last; i++) {
    const center = new THREE.Vector3().addVectors(stations.left[i], stations.right[i]).multiplyScalar(.5);
    const left = center.clone().lerp(stations.left[i], width / stations.halfWidth);
    const right = center.clone().lerp(stations.right[i], width / stations.halfWidth);
    const pair = [left, right].map((point, side) => ({
      x: point.x, y: point.y, a: [(side * 2 - 1) * width, stations.distance[i]],
    }));
    if (previous) triangles.push([previous[0],previous[1],pair[1]],[previous[0],pair[1],pair[0]]);
    previous = pair;
  }
  const {pos, att} = ground.drapeTriangles(triangles, {offset});
  for (let i = 0; i < pos.length; i += 9) {
    const points = [], uv = [];
    for (let j = 0; j < 3; j++) {
      const point = pos.slice(i + j * 3, i + j * 3 + 3);
      const [side, distance] = att.slice((i / 3 + j) * 2, (i / 3 + j) * 2 + 2);
      if (liftAt) point[2] += liftAt(side, distance, point[2]);
      points.push(point);
      uv.push([side, distance, style]);
    }
    batch.face(points,color,uv);
  }
}

function apronSeam(course, join, blendDistance, offset) {
  const [left, right] = [course.left[join].z, course.right[join].z];
  return (side, distance, currentHeight) => {
    const fraction = Math.min(1, Math.abs(distance - course.distance[join]) / blendDistance);
    const target = THREE.MathUtils.lerp(left, right, side / (course.halfWidth * 2) + .5);
    return Math.max(target - currentHeight, .006 - offset) * (1 - fraction * fraction * (3 - 2 * fraction));
  };
}

function addProving(group, features, ground, material) {
  const courses = readStations(features.proving);
  const asphalt = new THREE.Color('#353e48');
  const palette = { loopBed: '#46515b', loopMetal: '#536573', loopGold: '#c2782b', loopStone: '#746b60' };
  const surfaces = surfaceBatch(), structure = surfaceBatch();
  for (const solid of features.provingSolids) {
    const vertices = solid.vertices.map(point => new THREE.Vector3(...point).add(new THREE.Vector3(...solid.center)));
    const inner = vertices.reduce((sum, point) => sum.add(point), new THREE.Vector3()).multiplyScalar(1 / vertices.length);
    const course = solid.role === 'deck' ? courses.get(solid.section) : null;
    const start = solid.station_index;
    const corners = course ? courseCorners(vertices, course, start) : new Map();
    const up = course ? new THREE.Vector3().subVectors(course.right[start], course.left[start])
      .cross(new THREE.Vector3().subVectors(course.centers[start + 1], course.centers[Math.max(0, start - 1)]))
      .normalize() : null;
    const tint = new THREE.Color(palette[solid.skin] ?? solid.color);
    let tops = 0;
    for (const face of solid.faces) {
      let [a,b,c] = face;
      const normal = new THREE.Vector3().subVectors(vertices[b],vertices[a]).cross(
        new THREE.Vector3().subVectors(vertices[c],vertices[a])).normalize();
      const fromCenter = vertices[a].clone().add(vertices[b]).add(vertices[c]).multiplyScalar(1/3).sub(inner);
      if (normal.dot(fromCenter) < 0) { [b,c] = [c,b]; normal.negate(); }
      const indices = [a,b,c], points = indices.map(k => vertices[k].toArray());
      if (course && indices.every(k => corners.has(k))) {
        surfaces.face(points, asphalt, indices.map(k => corners.get(k)));
        tops++;
      } else if (!course || normal.dot(up) <= .60) {
        structure.face(points, tint);
      }
    }
    if (course && tops !== 2) throw new Error('Incomplete driving surface on Proving Apron collision hull');
  }

  const approach = courses.get('approach');
  if (approach) terrainRibbon(surfaces, ground, approach, 0, approach.centers.length - 1,
    new THREE.Color('#e8ba64'), .12, .025, -1);
  const arc = courses.get('arc'), apronJoin = arc.source.first_collision_station_index;
  terrainRibbon(surfaces, ground, arc, 0, apronJoin, asphalt, arc.halfWidth, .02, 1,
    apronSeam(arc, apronJoin, arc.distance[apronJoin] - arc.distance[0], .02));
  const returning = courses.get('return'), seam = returning.source.terrain_from_index;
  terrainRibbon(surfaces, ground, returning, seam, returning.source.terrain_through_index, asphalt,
    returning.halfWidth, .02, 1, apronSeam(returning, seam, 16, .02));
  surfaces.attach(group, 'Proving Apron surveyed driving surface', material);
  structure.attach(group, 'Proving Apron deck supports and foundations', material);
}

function courseHeight(grid, x, y) {
  const e = (x - grid.origin[0]) / grid.step_m, n = (y - grid.origin[1]) / grid.step_m;
  const i = Math.max(0, Math.min(grid.columns - 2, Math.floor(e)));
  const j = Math.max(0, Math.min(grid.rows - 2, Math.floor(n)));
  const a = Math.min(1, Math.max(0, e-i)), b = Math.min(1, Math.max(0, n-j));
  const k = j * grid.columns + i, h = grid.heights_cm;
  return (h[k]*(1-Math.max(a,b)) + h[k+grid.columns+1]*Math.min(a,b)
    + h[k+1]*Math.max(a-b,0) + h[k+grid.columns]*Math.max(b-a,0))*.01;
}

function addSpeedwayFinish(group, features, material) {
  const bridges = surfaceBatch(), paint = surfaceBatch();
  const asphalt = new THREE.Color('#353e47'), concrete = new THREE.Color('#77736d');
  for (const part of features.speedway.meshes) {
    for (const triangle of part.triangles) bridges.face(triangle.map(index => part.vertices[index]),
      part.material === 'asphalt' ? asphalt : concrete);
  }
  bridges.attach(group,'Cathedral Speedway surveyed crossings',material);
  const deck = features.speedway.meshes.filter(mesh => mesh.material === 'asphalt');
  const corners = deck.flatMap(mesh => mesh.vertices);
  const bridgeLeft = Math.min(...corners.map(point => point[0]));
  const bridgeRight = Math.max(...corners.map(point => point[0]));
  const bridgeSouth = Math.min(...corners.map(point => point[1]));
  const bridgeNorth = Math.max(...corners.map(point => point[1]));
  const ink = new THREE.Color('#ddcea7');
  for (const route of features.speedway.routes.filter(route => ['oval','access'].includes(route.id))) {
    const isOval = route.id === 'oval';
    for (const sign of [-1,1]) {
      const pairs = route.points.map(([x,y,z],i,points) => {
        const previous = i === 0 ? (route.closed ? points.length - 1 : 0) : i - 1;
        const next = i === points.length - 1 ? (route.closed ? 0 : i) : i + 1;
        const before = points[previous], after = points[next];
        const dx = after[0]-before[0], dy = after[1]-before[1], length = Math.hypot(dx,dy);
        return [-.14,.14].map(delta => {
          const offset = sign*(route.width_m/2-.7)+delta;
          const east=x-dy/length*offset, north=y+dx/length*offset;
          const overBridge=isOval && east>=bridgeLeft && east<=bridgeRight && north>=bridgeSouth && north<=bridgeNorth;
          return [east,north,(overBridge ? z : courseHeight(features.grid,east,north)) + .035];
        });
      });
      const segments = route.closed ? pairs.length : pairs.length - 1;
      for (let i = 0; i < segments; i++) {
        const [a,b]=pairs[i], [c,d]=pairs[(i+1)%pairs.length];
        const colorGuide = [[0,0,-1],[0,0,-1],[0,0,-1]];
        paint.face([a,b,d],ink,colorGuide);
        paint.face([a,d,c],ink,colorGuide);
      }
    }
  }
  paint.attach(group,'Cathedral Speedway surveyed lane markings',material);
}

function addSpeedwaySigns(group, {signs = [], lights = []}) {
  const postGeometry = new THREE.BoxGeometry(.1,.1,1.45);
  const postMaterial = new THREE.MeshStandardMaterial({color:'#444d4c',roughness:.86});
  for (const {text, position, toward, color} of signs) {
    const canvas = document.createElement('canvas');
    canvas.width=768;
    canvas.height=100;
    const ctx=canvas.getContext('2d');
    ctx.fillStyle='#16242d';
    ctx.fillRect(0,0,canvas.width,canvas.height);
    ctx.fillStyle=color;
    ctx.fillRect(0,0,canvas.width,7);
    ctx.font='600 48px "Arial Narrow", sans-serif';
    ctx.textBaseline='middle';
    ctx.fillText(text,22,55,724);
    const texture = new THREE.CanvasTexture(canvas);
    texture.colorSpace=THREE.SRGBColorSpace;
    texture.anisotropy=8;
    const sign = new THREE.Mesh(new THREE.PlaneGeometry(7.68,1),
      new THREE.MeshBasicMaterial({map:texture,side:THREE.DoubleSide}));
    const normal = new THREE.Vector3(...toward, 0).normalize(), up = new THREE.Vector3(0,0,1);
    const right = new THREE.Vector3().crossVectors(up,normal);
    sign.setRotationFromMatrix(new THREE.Matrix4().makeBasis(right,up,normal));
    sign.position.set(...position).addScaledVector(up,1.9);
    sign.name = text;
    group.add(sign);
    for (const offset of [-2.5,2.5]) {
      const post=new THREE.Mesh(postGeometry,postMaterial);
      post.position.set(...position).addScaledVector(right,offset).addScaledVector(up,.72);
      group.add(post);
    }
  }
  if (lights.length) {
    const shape = new THREE.BoxGeometry(.34,.34,.18);
    const material = new THREE.MeshBasicMaterial({color:'#ffd499'});
    const lamps = new THREE.InstancedMesh(shape,material,lights.length);
    const place = new THREE.Matrix4();
    lights.forEach(([x,y,z],index) => lamps.setMatrixAt(index,place.makeTranslation(x,y,z+.67)));
    lamps.name='Cathedral Speedway surveyed threshold and tunnel lights';
    group.add(lamps);
  }
}

function addCirque(group, features, ground, material) {
  const shelf = surfaceBatch(), bench = surfaceBatch();
  const rock = new THREE.Color('#596476'), deck = new THREE.Color('#646971');
  const ledge = features.cirque.ledge;
  const [east,north] = ledge.center;
  const [firstEast,firstNorth] = features.cirque.airborne_profile[0];
  const forward = new THREE.Vector2(firstEast-east,firstNorth-north).normalize();
  const right = new THREE.Vector2(forward.y,-forward.x);
  for (const block of features.cirqueSolids) {
    const geometry = new THREE.BoxGeometry(...block.half.map(value => value * 2));
    geometry.translate(...block.center);
    const points = geometry.getAttribute('position'), normals = geometry.getAttribute('normal');
    for (let i = 0; i < geometry.index.count; i += 3) {
      const up = normals.getZ(geometry.index.getX(i)) > .5;
      const triangle = Array.from({length:3},(_,j) => new THREE.Vector3()
        .fromBufferAttribute(points,geometry.index.getX(i+j)).toArray());
      const guides = triangle.map(([x,y,z]) => up
        ? [(x-east)*right.x+(y-north)*right.y,(x-east)*forward.x+(y-north)*forward.y,block.id===ledge.id?3:4]
        : [z-ground.heightAt(x,y),0,5]);
      shelf.face(triangle,up?deck:rock,guides);
    }
    geometry.dispose();
  }
  shelf.attach(group,'Northwest Cirque surveyed ledge and threshold',material);
  const trail = features.cirque.local_access.dry_bench;
  const [start, finish] = trail.centreline;
  const dx=finish[0]-start[0], dy=finish[1]-start[1], width=trail.width_m*.5;
  const length=Math.hypot(dx,dy);
  const lateral = new THREE.Vector3(-dy/length,dx/length,0).multiplyScalar(width);
  const path = trail.centreline.map(point => new THREE.Vector3(...point,0));
  const stations = {
    left:path.map(point => point.clone().add(lateral)), right:path.map(point => point.clone().sub(lateral)),
    distance:[0,length], halfWidth:width,
  };
  terrainRibbon(bench, ground, stations, 0, 1, new THREE.Color('#6c6857'),width,.018,2);
  bench.attach(group,'Northwest Cirque surveyed dry bench traverse',material);
}

export function buildPlaygroundsScenery(parent, features, ground, uniforms, shaders) {
  const group = new THREE.Group();
  group.name = 'Vaderland Playgrounds';
  const material = surveyedMaterial(uniforms, shaders.vertex, shaders.common);
  addFineTerrain(group, features, uniforms, shaders.vertex, shaders.terrainFragment);
  addSpeedwayFinish(group,features,material);
  addSpeedwaySigns(group,features.speedway);
  addProving(group,features,ground,material);
  addCirque(group,features,ground,material);
  parent.add(group);
  return group;
}
