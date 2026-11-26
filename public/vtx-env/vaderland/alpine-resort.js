import * as THREE from 'three';
import {heightfieldZ} from '../landscape.js';
import {ALPINE_ACCESS, ALPINE_LIFTS, ALPINE_ROUTES, ALPINE_ZONES, besideTrail, distanceToTrail} from './alpine-layout.js';
import {placeAlpineSalvage} from './alpine-salvage.js';
import {meridianStreets} from './meridian-streets.js';

const RESORT_BOUNDS = [3720, 730, 3540, 4190];
const ACCESS_WIDTH_M = 12; // Width of the access alignment in the tactical map.
const POST_CLEARANCE_M = 2.5;
const WARM = new THREE.Color('#ffc17f');
const COOL = new THREE.Color('#a8d6ff');

function resample(points, step) {
  const vertices = [];
  for (let i = 1; i < points.length; i++) {
    const [ax, ay] = points[i-1], [bx, by] = points[i];
    const count = Math.max(1, Math.ceil(Math.hypot(bx-ax, by-ay)/step));
    for (let j = 0; j < count; j++) vertices.push([ax+(bx-ax)*j/count, ay+(by-ay)*j/count]);
  }
  vertices.push(points.at(-1));
  return vertices;
}

function spanHeights(route,ground) {
  return route.points.map((point,i)=>ground(...point)+(route.heights?.[i]??(route.kind==='zipline'?42:20)));
}

// Measure the authored map line against the same triangles used for rendered terrain.
export function measureAlpineRoutes(ground, waterLevel=0) {
  return [...ALPINE_LIFTS, ...ALPINE_ROUTES].map(route => {
    const points = resample(route.points, 10);
    let distance = 0, steepest = 0;
    for (let i = 1; i < points.length; i++) {
      const a = points[i-1], b = points[i];
      const length = Math.hypot(b[0]-a[0], b[1]-a[1]);
      distance += length;
      steepest = Math.max(steepest, (ground(...a)-ground(...b))/length);
    }
    const start = ground(...points[0]), end = ground(...points.at(-1));
    const waypointHeights=route.kind==='zipline'||!route.kind?spanHeights(route,ground):
      route.points.map((point,i)=>ground(...point)+(route.heights?.[i]??0));
    let clearance;
    if(route.kind==='zipline'){
      const [z0,z1]=waypointHeights;
      clearance=Math.min(...points.map((point,i)=>z0+(z1-z0)*i/(points.length-1)
        -Math.max(waterLevel,ground(...point))));
    }
    return {...route, distance, start, end, steepest, clearance, highPoint:Math.max(...waypointHeights)};
  });
}

function groundLightMap(lamps, tracks) {
  const size = 512, values = new Float32Array(size*size*4);
  const [left, bottom, width, length] = RESORT_BOUNDS;
  for (const {point:[x,y], color, radius, strength} of [...lamps,...tracks]) {
    const minI = Math.max(0, Math.floor((x-radius-left)/width*size));
    const maxI = Math.min(size-1, Math.ceil((x+radius-left)/width*size));
    const minJ = Math.max(0, Math.floor((y-radius-bottom)/length*size));
    const maxJ = Math.min(size-1, Math.ceil((y+radius-bottom)/length*size));
    for (let j=minJ; j<=maxJ; j++) for (let i=minI; i<=maxI; i++) {
      const dx=(left+(i+.5)*width/size-x)/radius, dy=(bottom+(j+.5)*length/size-y)/radius;
      const mark = Math.max(0, 1-dx*dx-dy*dy)**2 * strength, k=(j*size+i)*4;
      if(color){values[k]+=mark*color.r;values[k+1]+=mark*color.g;values[k+2]+=mark*color.b;}
      else values[k+3]=Math.max(values[k+3],mark);
    }
  }
  const pixels = Uint8Array.from(values,value=>Math.round(Math.min(1,value)*255));
  const texture = new THREE.DataTexture(pixels,size,size);
  texture.minFilter=texture.magFilter=THREE.LinearFilter;
  texture.needsUpdate=true;
  return texture;
}

function bulbs(lamps, ground, night) {
  const g=new THREE.BufferGeometry();
  g.setAttribute('position',new THREE.Float32BufferAttribute(lamps.flatMap(({point:[x,y],height})=>[x,y,ground(x,y)+height]),3));
  g.setAttribute('lampColor',new THREE.Float32BufferAttribute(lamps.flatMap(({color})=>color.toArray()),3));
  const m=new THREE.ShaderMaterial({uniforms:{night,viewportHeight:{value:540}},transparent:true,
    depthWrite:false,blending:THREE.AdditiveBlending,vertexShader:`
    attribute vec3 lampColor;
    uniform float viewportHeight;
    varying vec3 colour;
    varying float visibility;
    void main(){
      vec4 eye=modelViewMatrix*vec4(position,1.);
      colour=lampColor;
      float warm=smoothstep(-.05,.05,lampColor.r-lampColor.b);
      float haloMetres=mix(2.2,3.4,warm);
      float divisor=projectionMatrix[2][3]<-.5?max(1.,-eye.z):1.;
      float diameter=haloMetres*.5*viewportHeight*projectionMatrix[1][1]/divisor;
      float coverage=min(diameter,1.);
      float reach=1.-smoothstep(mix(2700.,5000.,warm),mix(6300.,11500.,warm),length(eye.xyz));
      // Subpixel bulbs occupy one raster pixel but contribute only their projected area.
      visibility=coverage*coverage*reach;
      gl_Position=projectionMatrix*eye;
      gl_PointSize=clamp(diameter,1.,10.);
    }`,
    fragmentShader:`uniform float night;varying vec3 colour;varying float visibility;
    void main(){float r=length(gl_PointCoord-.5);float core=1.-smoothstep(.08,.22,r);
      float glow=(1.-smoothstep(.12,.50,r))*.34;
      gl_FragColor=vec4(colour,(core+glow)*min(1.,night*1.7)*visibility);
      #include <colorspace_fragment>
    }`});
  const points=new THREE.Points(g,m);
  points.name='East Ridge piste and lodge lights';
  const viewport=new THREE.Vector4();
  points.onBeforeRender=renderer=>{m.uniforms.viewportHeight.value=renderer.getCurrentViewport(viewport).w;};
  return points;
}

function lampPosts(lamps,ground) {
  const supports=lamps.flatMap(({point:[x,y],height})=>{
    const z=ground(x,y);
    return [new THREE.Vector3(x,y,z),new THREE.Vector3(x,y,z+height)];
  });
  return new THREE.LineSegments(new THREE.BufferGeometry().setFromPoints(supports),
    new THREE.LineBasicMaterial({color:'#737b80'}));
}

function lightSwitchbacks(route,place) {
  const points=route.points;
  let previous;
  for(let i=1;i<points.length-1;i++){
    const [ax,ay]=points[i-1], [x,y]=points[i], [bx,by]=points[i+1];
    const dx=x-ax,dy=y-ay,ux=bx-x,uy=by-y;
    const cosine=(dx*ux+dy*uy)/Math.max(1,Math.hypot(dx,dy)*Math.hypot(ux,uy));
    if(cosine>.72 || (previous&&Math.hypot(x-previous[0],y-previous[1])<73))continue;
    const side=dx*uy>dy*ux?-1:1;
    const position=besideTrail(route,[x,y],bx-ax,by-ay,3,side);
    if(!position)continue;
    place(position,WARM,34,.33,6);
    previous=[x,y];
  }
}

function station(root, point, ground, size, night) {
  const [x,y]=point, z=ground(x,y), [width,depth,height]=size;
  const lodge=new THREE.Mesh(new THREE.BoxGeometry(width,depth,height),
    new THREE.MeshBasicMaterial({color:'#79523c'}));
  lodge.position.set(x,y,z+height*.26);
  const roof=new THREE.Mesh(new THREE.BoxGeometry(width*1.15,depth*1.18,height*.15),
    new THREE.MeshBasicMaterial({color:'#48382c'}));
  roof.rotation.x=-.14;
  roof.position.set(x,y,z+height*.85);
  const windows=new THREE.Mesh(new THREE.PlaneGeometry(width*.77,height*.26),new THREE.MeshBasicMaterial({color:'#aa7751',side:THREE.DoubleSide}));
  windows.rotation.x=Math.PI/2;windows.position.set(x,y-depth/2-.04,z+height*.40);
  root.add(lodge,roof,windows);
  return () => windows.material.color.set(night.value>.01 ? '#ffd193' : '#779393');
}

function span(root,route,ground) {
  const [a,b]=route.points, length=Math.hypot(b[0]-a[0],b[1]-a[1]);
  const [z0,z1]=spanHeights(route,ground);
  const samples=Math.max(10,Math.ceil(length/22));
  const line=[], legs=[];
  for (let i=0;i<=samples;i++) {
    const f=i/samples, x=a[0]+(b[0]-a[0])*f, y=a[1]+(b[1]-a[1])*f;
    const groundZ=ground(x,y), lineZ=z0+(z1-z0)*f;
    const z=route.kind==='zipline'?lineZ:Math.max(lineZ,groundZ+7);
    line.push(new THREE.Vector3(x,y,z));
    if (i===0 || i===samples || (route.kind!=='zipline' && i%6===0))
      legs.push(new THREE.Vector3(x,y,groundZ),new THREE.Vector3(x,y,z));
  }
  const wire=new THREE.Line(new THREE.BufferGeometry().setFromPoints(line),
    new THREE.LineBasicMaterial({color:route.color ?? '#768a95',transparent:true,opacity:.56}));
  wire.name=route.name+' survey line';
  const pylons=new THREE.LineSegments(new THREE.BufferGeometry().setFromPoints(legs),
    new THREE.LineBasicMaterial({color:'#8c8e89'}));
  root.add(wire,pylons);
}

function summitCrown(root,[x,y],ground,night) {
  const z=ground(x,y);
  const feet=[[-14,-10],[14,-10],[0,17]].map(([dx,dy])=>
    new THREE.Vector3(x+dx,y+dy,ground(x+dx,y+dy)));
  const tips=[[-8,4,27],[17,0,42],[1,13,30]].map(([dx,dy,dz])=>
    new THREE.Vector3(x+dx,y+dy,z+dz));
  const geometry=new THREE.CylinderGeometry(.65,1.1,1,5);
  const copper=new THREE.MeshBasicMaterial({color:'#895333'});
  const shape=new THREE.InstancedMesh(geometry,copper,6);
  const dummy=new THREE.Object3D(), up=new THREE.Vector3(0,1,0);
  const beams=[...feet.map((foot,i)=>[foot,tips[i]]),...tips.map((tip,i)=>[tip,tips[(i+1)%3]])];
  beams.forEach(([a,b],i)=>{
    const direction=b.clone().sub(a);
    dummy.position.copy(a).lerp(b,.5);
    dummy.quaternion.setFromUnitVectors(up,direction.clone().normalize());
    dummy.scale.set(1,direction.length(),1);
    dummy.updateMatrix();shape.setMatrixAt(i,dummy.matrix);
  });
  shape.instanceMatrix.needsUpdate=true;
  shape.name='Vaderland summit signal crown';
  const crownLight=new THREE.LineLoop(new THREE.BufferGeometry().setFromPoints(tips),
    new THREE.LineBasicMaterial({color:'#ffd092',transparent:true,opacity:.4}));
  root.add(shape,crownLight);
  return ()=>{crownLight.material.opacity=night.value>.01?1:.4;};
}

export function buildAlpineResort(group, world, night) {
  const ground=(x,y)=>heightfieldZ(world,x,y);
  const root=new THREE.Group();root.name='East Ridge Ski Resort';group.add(root);
  const lamps=[], tracks=[], salvage=[];
  const access={points:ALPINE_ACCESS,width:ACCESS_WIDTH_M};
  const pistes=ALPINE_ROUTES.filter(route=>route.width);
  const roads=meridianStreets(world).filter(route=>route.width_m>0&&route.points.length>1);
  const roadClear=([x,y])=>distanceToTrail(x,y,access.points)>=access.width*.5+POST_CLEARANCE_M &&
    roads.every(({width_m,points})=>distanceToTrail(x,y,points)>=width_m*.5+POST_CLEARANCE_M);
  const place=(point,color,radius,strength,height=6)=>{
    if(roadClear(point))lamps.push({point,color,radius,strength,height});
  };
  const approach=resample(access.points,32);
  for(let i=1;i<approach.length-1;i++){
    const point=approach[i], [ax,ay]=approach[i-1], [bx,by]=approach[i+1];
    for(const side of [i%2?-1:1,i%2?1:-1]){
      const verge=besideTrail(access,point,bx-ax,by-ay,POST_CLEARANCE_M,side);
      if(!verge||!roadClear(verge))continue;
      const [x,y]=verge;
      if(pistes.some(({width,points})=>distanceToTrail(x,y,points)<width*.5+POST_CLEARANCE_M))continue;
      const grade=Math.hypot(ground(x+2,y)-ground(x-2,y),ground(x,y+2)-ground(x,y-2))/4;
      if(!(grade<=.30))continue;
      place(verge,WARM,34,.22,4);
      break;
    }
  }
  for (const route of pistes) {
    const high=route.id==='storm-face';
    const path=resample(route.points,high?49:43);
    for(const point of resample(route.points,route.width*.34)) tracks.push({point,radius:route.width*.56,strength:.92});
    path.forEach(([x,y],i)=>{
      const [px,py]=path[Math.min(i+1,path.length-1)];
      const [qx,qy]=path[Math.max(0,i-1)];
      const side=i%2===0?-1:1;
      const preferred=besideTrail(route,[x,y],px-qx,py-qy,3,side);
      const position=preferred&&!roadClear(preferred)?besideTrail(route,[x,y],px-qx,py-qy,3,-side):preferred;
      if(position)place(position,COOL,high?41:47,high?.25:.28,high?7:6);
    });
    if(high)lightSwitchbacks(route,place);
    salvage.push(...placeAlpineSalvage(root,route,path,ground,place));
  }
  const windows=[];
  const resortZones=ALPINE_ZONES.filter(zone=>zone.area==='East Ridge Ski Resort');
  resortZones.forEach(({id,point:[x,y]},i)=>{
    if(id==='high-summit'){
      windows.push(summitCrown(root,[x,y],ground,night));
      for (const [dx,dy] of [[-10,-12],[24,-16],[-18,14]])place([x+dx,y+dy],WARM,58,.46,11);
      return;
    }
    windows.push(station(root,[x,y],ground,i===0?[42,22,11]:[22,14,8],night));
    for (const [dx,dy] of [[-20,-12],[24,-11],[-19,15],[21,16]]) place([x+dx,y+dy],WARM,41,.45);
    if (i===0) for (const [dx,dy] of [[-43,13],[42,17],[-11,-36]]) {
      windows.push(station(root,[x+dx,y+dy],ground,[16,12,6],night));
      place([x+dx,y+dy-8],WARM,33,.43,4);
    }
  });
  for (const route of [...ALPINE_LIFTS,...ALPINE_ROUTES.filter(route=>route.kind==='zipline')]) span(root,route,ground);
  const lights=bulbs(lamps,ground,night);root.add(lights,lampPosts(lamps,ground));
  for(const {id,point:[x,y]} of ALPINE_ZONES.filter(zone=>['cirque','gorge','east-launch','east-gully'].includes(zone.id))){
    const marker=new THREE.Mesh(new THREE.ConeGeometry(3.4,9,4),
      new THREE.MeshBasicMaterial({color:id==='east-launch'?'#acb6dc':'#dfa668'}));
    marker.rotation.x=Math.PI/2;marker.position.set(x,y,ground(x,y)+4.5);
    marker.name=id+' survey marker';root.add(marker);
  }
  const texture=groundLightMap(lamps,tracks);
  const zones=ALPINE_ZONES.map(zone=>({...zone,elevation:ground(...zone.point)}));
  let lit;
  return {zones,routes:measureAlpineRoutes(ground,world.harbour?.waterLevelM),texture,bounds:RESORT_BOUNDS,salvage,
    view(point,distance=110){
      const [x,y]=point, height=ground(x,y);
      return {eye:[x-distance*.6,y-distance,Math.max(height,ground(x-distance*.6,y-distance))+distance*.72],
        target:[x,y,height+5]};
    },
    update(){
      const active=night.value>.01;
      if(active===lit)return;
      lit=active;lights.visible=active;windows.forEach(show=>show());
    },
    dispose(){texture.dispose();}};
}
