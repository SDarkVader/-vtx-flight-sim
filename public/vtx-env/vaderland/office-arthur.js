import * as THREE from 'three';

// The Arthur station in the original 5f58eb7 office sits at X17 and phase +105°.
// These values are in that station's tangent frame after fitting the original liner to R14.84.
const phase=105*Math.PI/180;
const linerRadius=14.84;
const floorKnots=[[-.485551,.007946],[.242808,.001987],[.970583,.031773],[1.696019,.097235],[2.417369,.198213]];
const furniture=[[-1.10,-.548,1.10,.548],[-2.25,-1.175,2.25,-.420]];
const walkingArea=[-2.65,.245,2.65,1.73];
const routeClearance=.615;
const stops=[
  {id:'retro',xy:[-.58,1.19],yaw:.31,activity:'type'},
  {id:'current',xy:[.59,1.19],yaw:-.17,activity:'analyse'},
  {id:'records',xy:[-1.79,.50],yaw:1.43,activity:'inspect'},
];
const deskTop=.50839;
const initialDwell=4.5;
const clamp=(v,a=0,b=1)=>Math.min(b,Math.max(a,v));
const ease=t=>{t=clamp(t);return t*t*(3-2*t);};
const mix=(a,b,t)=>a+(b-a)*t;
const distance=([x,y],[a,b])=>Math.hypot(a-x,b-y);
const pointAt=([x,y],[a,b],t)=>[mix(x,a,t),mix(y,b,t)];

export function arthurOfficeFloor(y){
  for(let i=1;i<floorKnots.length;i++){
    const [a,z]=floorKnots[i-1],[b,h]=floorKnots[i];
    if(y<=b)return mix(z,h,clamp((y-a)/(b-a)));
  }
  return floorKnots.at(-1)[1];
}

const keepOut=furniture.map(([x0,y0,x1,y1])=>[x0-routeClearance,y0-routeClearance,x1+routeClearance,y1+routeClearance]);

function blocksSegment(a,b,rect){
  // A segment on an inflated rectangle's edge is a valid visibility edge.
  let low=0,high=1;
  for(let axis=0;axis<2;axis++){
    const lower=rect[axis]+1e-7,upper=rect[axis+2]-1e-7;
    const delta=b[axis]-a[axis];
    if(Math.abs(delta)<1e-7){if(a[axis]<=lower||a[axis]>=upper)return false;continue;}
    const t0=(lower-a[axis])/delta,t1=(upper-a[axis])/delta;
    low=Math.max(low,Math.min(t0,t1));high=Math.min(high,Math.max(t0,t1));
  }
  return low<high;
}

function routeBetween(start,finish){
  const [x0,y0,x1,y1]=walkingArea;
  const corners=keepOut.flatMap(([a,b,c,d])=>[[a,b],[c,b],[c,d],[a,d]])
    .filter(([x,y])=>x>=x0&&x<=x1&&y>=y0&&y<=y1);
  const nodes=[start,finish,...corners], length=nodes.map(()=>Infinity), previous=[];
  const pending=new Set(nodes.keys());length[0]=0;
  while(pending.size){
    const node=[...pending].reduce((best,i)=>length[i]<length[best]?i:best);
    pending.delete(node);
    if(node===1||!Number.isFinite(length[node]))break;
    for(const next of pending){
      const d=length[node]+distance(nodes[node],nodes[next]);
      if(d>=length[next]||keepOut.some(rect=>blocksSegment(nodes[node],nodes[next],rect)))continue;
      length[next]=d;previous[next]=node;
    }
  }
  if(!Number.isFinite(length[1]))throw new Error('Arthur station is outside the surveyed walking aisle');
  const cornersInOrder=[];
  for(let i=1;i!==undefined;i=previous[i])cornersInOrder.unshift(nodes[i]);
  const rounded=[start];
  for(let i=1;i<cornersInOrder.length-1;i++){
    const [a,c,b]=cornersInOrder.slice(i-1,i+2);
    const radius=Math.min(.08,distance(a,c)*.25,distance(b,c)*.25);
    const entry=pointAt(c,a,radius/distance(a,c)),exit=pointAt(c,b,radius/distance(b,c));
    for(let j=0;j<=4;j++){
      const t=j/4;rounded.push(pointAt(pointAt(entry,c,t),pointAt(c,exit,t),t));
    }
  }
  rounded.push(finish);
  const stations=[0];
  for(let i=1;i<rounded.length;i++)stations.push(stations.at(-1)+distance(rounded[i-1],rounded[i]));
  return {points:rounded,stations,length:stations.at(-1)};
}

const routes=stops.map((a,i)=>stops.map((b,j)=>i===j?null:routeBetween(a.xy,b.xy)));
const travelSeconds=length=>length/.79+.55;
const visitSeconds=Math.max(...routes.flat().filter(Boolean).map(r=>travelSeconds(r.length)))+4.4;

function positionAt(route,length){
  length=clamp(length,0,route.length);
  const i=route.stations.findIndex((s,index)=>index>0&&s>=length);
  return pointAt(route.points[i-1],route.points[i],(length-route.stations[i-1])/(route.stations[i]-route.stations[i-1]));
}

function shuffle(seed,round){
  let state=(seed^Math.imul(round+1,0x9e3779b9))>>>0||0x6d2b79f5;
  const order=[0,1,2];
  for(let i=2;i>0;i--){
    state^=state<<13;state^=state>>>17;state^=state<<5;
    const j=(state>>>0)%(i+1);[order[i],order[j]]=[order[j],order[i]];
  }
  return order;
}

function heading(a,b,t){
  const delta=b-a;
  return a+Math.atan2(Math.sin(delta),Math.cos(delta))*t;
}

function atStop(stop,activityTime,remaining){
  const [x,y]=stop.xy;
  return {station:stop.id,activity:stop.activity,xyz:[x,y,arthurOfficeFloor(y)],yaw:stop.yaw,distanceM:0,effort:0,
    activityTime,workWeight:ease(activityTime/.42)*ease(remaining/.42)};
}

export function sampleArthurOfficeRoutine(seconds,seed=0x41525448){
  const elapsed=Number.isFinite(seconds)?Math.max(0,seconds):0;
  if(elapsed<initialDwell)return atStop(stops[0],elapsed,initialDwell-elapsed);
  const time=elapsed-initialDwell,leg=Math.floor(time/visitSeconds),round=Math.floor(leg/3),index=leg%3;
  const preceding=round===0?0:shuffle(seed,round-1)[2];
  const order=shuffle(seed,round);
  // Keep the end of a round fixed while avoiding an immediate revisit at its next boundary.
  if(order[0]===preceding)[order[0],order[1]]=[order[1],order[0]];
  const from=stops[index?order[index-1]:preceding],to=stops[order[index]];
  const route=routes[stops.indexOf(from)][stops.indexOf(to)];
  const local=time-leg*visitSeconds,walk=travelSeconds(route.length);
  if(local>=walk)return atStop(to,local-walk,visitSeconds-local);
  const t=local/walk,meters=route.length*ease(t),[x,y]=positionAt(route,meters);
  const [ax,ay]=positionAt(route,meters-.065),[bx,by]=positionAt(route,meters+.065);
  const tangent=Math.atan2(by-ay,bx-ax)+Math.PI/2;
  const yaw=heading(heading(from.yaw,tangent,ease(t/.28)),to.yaw,ease((t-.72)/.28));
  return {station:to.id,activity:'walk',xyz:[x,y,arthurOfficeFloor(y)],yaw,distanceM:meters,
    effort:ease(t/.18)*ease((1-t)/.21),activityTime:local,workWeight:0};
}

function roundedHousing(bevel,taper=0){
  const geometry=new THREE.BoxGeometry(1,1,1,7,7,7);
  const {position,normal}=geometry.attributes;
  const limit=.5-bevel,edge=new THREE.Vector3();
  for(let i=0;i<position.count;i++){
    const x=position.getX(i),y=position.getY(i),z=position.getZ(i);
    const a=clamp(x,-limit,limit),b=clamp(y,-limit,limit),c=clamp(z,-limit,limit);
    edge.set(x-a,y-b,z-c).normalize();
    const u=a+edge.x*bevel,v=b+edge.y*bevel,w=c+edge.z*bevel;
    const scale=1.-taper*(v+.5),slope=-taper*(w+.5);
    position.setXYZ(i,u,v,(w+.5)*scale-.5);
    edge.set(edge.x,edge.y-slope*edge.z/scale,edge.z/scale).normalize();
    normal.setXYZ(i,edge.x,edge.y,edge.z);
  }
  return geometry;
}

function workstations(room){
  const tableMaterials={
    ivory:new THREE.MeshStandardMaterial({color:'#aea38b',roughness:.65}),
    keys:new THREE.MeshStandardMaterial({color:'#544e45',roughness:.66}),
    frame:new THREE.MeshStandardMaterial({color:'#20292f',metalness:.59,roughness:.47}),
    glass:new THREE.MeshStandardMaterial({color:'#1a3740',emissive:'#18513d',emissiveIntensity:.48,roughness:.36}),
    pixels:new THREE.MeshStandardMaterial({color:'#638d78',emissive:'#50765e',emissiveIntensity:.44}),
    screen:new THREE.MeshStandardMaterial({color:'#152b3b',emissive:'#12374e',emissiveIntensity:.53,roughness:.35}),
    blue:new THREE.MeshStandardMaterial({color:'#618999',emissive:'#376b87',emissiveIntensity:.68}),
    paper:new THREE.MeshStandardMaterial({color:'#d4c5a6',roughness:.99}),
    yellow:new THREE.MeshStandardMaterial({color:'#eebc2b',roughness:.51}),
    orange:new THREE.MeshStandardMaterial({color:'#c66c27',roughness:.57}),
    dark:new THREE.MeshStandardMaterial({color:'#242525',roughness:.56}),
  };
  tableMaterials.keyboard=tableMaterials.ivory;
  const shapes={};
  const add=(finish,x,y,z,w,l,h)=>(shapes[finish]??=[]).push({x,y,z:deskTop+z,w,l,h});
  // The CRT, keyboard and modern bases sit on unoccupied portions of the surveyed 2.2 × 1.1 m desk.
  add('ivory',-.145,-.352,.134,.365,.224,.268);
  add('keys',-.145,-.233,.146,.299,.023,.196);
  add('glass',-.145,-.218,.145,.264,.012,.158);
  for(let row=0;row<4;row++)add('pixels',-.17+row*.008,-.209,.109+row*.025,.154-row*.014,.006,.005);
  for(let i=0;i<5;i++)add('keys',.035,-.411+i*.022,.201,.008,.011,.058);
  add('keyboard',-.61,.423,.0385,.442,.168,.063);
  for(const x of [-.77,-.45]){
    add('keys',x,.361,.007,.045,.022,.014);
    add('keys',x,.488,.0035,.045,.022,.007);
  }
  for(let row=0;row<4;row++)for(let col=0;col<11;col++)add('keys',-.81+col*.031,.375+row*.023,.0686-row*.0034,.025,.017,.008);
  add('keys',-.496,.508,.037,.138,.009,.009);
  add('keys',-.407,.477,.046,.012,.045,.008);
  add('frame',.324,-.292,.013,.170,.130,.026);
  add('frame',.324,-.305,.116,.033,.036,.210);
  add('frame',.324,-.282,.282,.438,.038,.215);
  add('screen',.324,-.258,.282,.404,.015,.183);
  for(let row=0;row<4;row++)add('blue',.266+row*.018,-.246,.226+row*.029,.147-row*.012,.005,.0045);
  add('frame',.59,.408,.012,.411,.156,.024);
  for(let row=0;row<3;row++)for(let col=0;col<12;col++)add('blue',.406+col*.032,.364+row*.025,.026,.019,.012,.004);
  add('frame',.947,-.225,.122,.141,.173,.244);
  for(let i=0;i<4;i++)add('keys',.947,-.135,.041+i*.034,.098,.009,.008);
  add('blue',.984,-.129,.205,.016,.006,.013);
  // The compliance slip and rubber duck keep the oddities on the original tabletop.
  add('paper',-.255,.424,.001,.158,.086,.002);
  const glyphs={A:'010101111101101',C:'011100100100011',T:'111010010010010',I:'111010010010111',
    O:'010101101101010',N:'101111111111101',D:'110101101101110',E:'111100110100111',F:'111100110100100',R:'110101110101101'};
  for(const [line,word] of ['ACTION','DEFERRED'].entries()){
    for(const [letter,id] of [...word].entries())for(let dot=0;dot<15;dot++){
      if(glyphs[id][dot]==='1')add('keys',-.255+(letter*4+dot%3-word.length*2+.7)*.0044,
        .399+line*.026+Math.floor(dot/3)*.0044,.0023,.0037,.0037,.0006);
    }
  }
  add('yellow',.952,.296,.025,.074,.080,.050);
  add('yellow',.952,.317,.061,.048,.047,.048);
  add('orange',.952,.344,.056,.040,.024,.015);
  for(const x of [.934,.970])add('dark',x,.331,.067,.009,.008,.010);
  const geometry=new THREE.BoxGeometry(),bead=new THREE.SphereGeometry(.5,12,8);
  const casing=roundedHousing(.13),bezel=roundedHousing(.095),keyboard=roundedHousing(.09,.397);
  const forms={yellow:bead,orange:bead,dark:bead,ivory:casing,frame:bezel,glass:bezel,screen:bezel,keyboard};
  const dummy=new THREE.Object3D();
  const root=new THREE.Group();root.name='Arthur’s retro and current desktop stations';room.add(root);
  for(const [finish,instances] of Object.entries(shapes)){
    const mesh=new THREE.InstancedMesh(forms[finish]??geometry,tableMaterials[finish],instances.length);
    mesh.name='Arthur workstation '+finish;
    for(const [i,{x,y,z,w,l,h}] of instances.entries()){
      dummy.position.set(x,y,z);dummy.scale.set(w,l,h);dummy.updateMatrix();mesh.setMatrixAt(i,dummy.matrix);
    }
    mesh.computeBoundingSphere();root.add(mesh);
  }
  return root;
}

export function buildArthurOfficeRoutine(attachment,arthurScene,seed){
  const room=new THREE.Group();room.name='Arthur Finch · Compliance and Records';
  room.position.set(17,-linerRadius*Math.sin(phase),-linerRadius*Math.cos(phase));room.rotation.x=-phase;
  attachment.add(room);
  const props=workstations(room);
  const carrier=new THREE.Group(),upright=new THREE.Group();
  carrier.name='Arthur Finch rounds';upright.rotation.x=Math.PI/2;upright.position.z=-.006;
  upright.add(arthurScene);carrier.add(upright);room.add(carrier);
  const joints=new Map();
  for(const key of ['head','thighL','thighR','shinL','shinR','upper_armL','upper_armR','forearmL','forearmR']){
    const bone=arthurScene.getObjectByName(key);
    if(bone)joints.set(key,{bone,rest:bone.quaternion.clone()});
  }
  const soles=['Arthur_L_DarkRubberSole','Arthur_R_DarkRubberSole'].map(id=>arthurScene.getObjectByName(id))
    .filter(mesh=>mesh?.geometry?.attributes.position);
  const axis=new THREE.Vector3(1,0,0),turn=new THREE.Quaternion(),point=new THREE.Vector3();
  const invRoom=new THREE.Matrix4(),soleInRoom=new THREE.Matrix4();
  function pose(key,angle){
    const joint=joints.get(key);
    if(joint)joint.bone.quaternion.copy(joint.rest).multiply(turn.setFromAxisAngle(axis,angle));
  }
  function update(seconds){
    const state=sampleArthurOfficeRoutine(seconds,seed);
    carrier.position.set(...state.xyz);carrier.rotation.z=state.yaw;
    const [t,d]=[state.activityTime,state.distanceM];
    const swing=Math.sin(d*Math.PI*2/.68)*state.effort,work=state.workWeight;
    const typing=state.activity==='type',analyse=state.activity==='analyse';
    pose('thighL',swing*.31);pose('thighR',-swing*.31);
    pose('shinL',Math.max(0,-swing)*.19);pose('shinR',Math.max(0,swing)*.19);
    pose('upper_armL',-swing*.27+work*(typing?-.56:analyse?-.36:-.25));
    pose('upper_armR',swing*.27+work*(typing?-.57:analyse?-.51:-.12));
    pose('forearmL',work*(typing?-.35-.08*Math.sin(t*8.1):analyse?-.14:-.59));
    pose('forearmR',work*(typing?-.32+.08*Math.sin(t*7.4):analyse?-.37-.08*Math.sin(t*2.8):-.10));
    pose('head',work*(typing?.15:analyse?.035:.22)+Math.sin((Number.isFinite(seconds)?Math.max(0,seconds):0)*1.2)*.019);
    // Plant a real boot sole against the faceted liner under the current pose.
    room.updateWorldMatrix(true,false);invRoom.copy(room.matrixWorld).invert();
    let correction=-Infinity;
    for(const sole of soles){
      sole.updateWorldMatrix(true,false);soleInRoom.multiplyMatrices(invRoom,sole.matrixWorld);
      const position=sole.geometry.attributes.position;
      for(let i=0;i<position.count;i++){
        point.fromBufferAttribute(position,i).applyMatrix4(soleInRoom);
        correction=Math.max(correction,arthurOfficeFloor(point.y)-point.z);
      }
    }
    if(Number.isFinite(correction))carrier.position.z+=correction+.001;
    return state;
  }
  update(0);
  return {update,room,props};
}
