import * as THREE from 'three';

const designs={
  village:     {name:'East Ridge base lodge', frontage:'lgddglgg', rear:'sgdg', eave:.81, crown:.93, rake:.07},
  mid:         {name:'Mid-station contour shelter', frontage:'vggs', rear:'ss', eave:.81, crown:.97, rake:-.09},
  summit:      {name:'Ridge lift machinery station', frontage:'vgs', rear:'sg', eave:.70, crown:.89, rake:.16},
  'mountain-foot':{name:'High lift operations', frontage:'gvg', rear:'gdg', eave:.78, crown:.95, rake:-.16},
  rental:      {name:'Village equipment room', frontage:'gds', rear:'sg', eave:.78, crown:.94, rake:.13},
  workshop:    {name:'Village maintenance workshop', frontage:'vsv', rear:'ss', eave:.80, crown:.93, rake:-.21},
  warming:     {name:'Village warming hut', frontage:'dgg', rear:'gs', eave:.71, crown:.99, rake:.0},
};
const stone=['#666968','#74736e','#626768'];
const timber=['#66554d','#7b624e','#665a4e','#826450'];
const alloy=['#576672','#677682','#606c75','#6b7881','#53616d'];
const dark='#353d44', trim='#424d56', agedBronze='#846246';
const glass=['#f1b275','#a4a7a0','#dbaa78','#fcc484','#828e98','#d9b094'];

function meshBuffer(){return {position:[],color:[],finish:[]};}

function quad(out,a,b,c,d,tint,finish=0){
  const {r,g,b:blue}=new THREE.Color(tint);
  for(const p of [a,b,c,a,c,d]){
    out.position.push(...p);
    out.color.push(r,g,blue);
    out.finish.push(finish);
  }
}

function finishMesh(batch,material,name){
  const geom=new THREE.BufferGeometry();
  geom.setAttribute('position',new THREE.Float32BufferAttribute(batch.position,3));
  geom.setAttribute('color',new THREE.Float32BufferAttribute(batch.color,3));
  geom.setAttribute('stationFinish',new THREE.Float32BufferAttribute(batch.finish,1));
  geom.computeVertexNormals();
  geom.computeBoundingSphere();
  const mesh=new THREE.Mesh(geom,material);
  mesh.name=name;
  return mesh;
}

export function alpineStationMaterials(night){
  const structure=new THREE.MeshStandardMaterial({
    vertexColors:true, roughness:.8, metalness:.12, side:THREE.DoubleSide,
    userData:{alpineStationSurface:'cladding'},
  });
  const panes=new THREE.MeshStandardMaterial({
    vertexColors:true, roughness:.29, metalness:.19, side:THREE.DoubleSide,
    userData:{alpineStationSurface:'glazing'},
  });
  for(const [material,glazing] of [[structure,false],[panes,true]]){
    material.customProgramCacheKey=()=>glazing?'east-ridge-station-glazing':'east-ridge-station-envelope';
    material.onBeforeCompile=shader=>{
      const channel='varying vec3 stationPoint; varying float stationKind;\n';
      shader.vertexShader='attribute float stationFinish;\n'+channel+shader.vertexShader.replace(
        '#include <begin_vertex>','#include <begin_vertex>\nstationPoint=position;stationKind=stationFinish;');
      shader.fragmentShader=channel+shader.fragmentShader;
      if(glazing){
        shader.uniforms.stationNight=night;
        shader.fragmentShader='uniform float stationNight;\n'+shader.fragmentShader.replace(
          '#include <color_fragment>',`#include <color_fragment>
            vec3 windowTint=diffuseColor.rgb;
            diffuseColor.rgb=vec3(.063,.101,.145)*(.83+windowTint*.17);
          `).replace('#include <emissivemap_fragment>',`#include <emissivemap_fragment>
            float lamps=smoothstep(.015,.65,stationNight);
            totalEmissiveRadiance+=windowTint*lamps*stationKind*1.13;
          `);
      }else{
        shader.fragmentShader=shader.fragmentShader.replace('#include <color_fragment>',`#include <color_fragment>
            // Filter metre-scale masonry joints and narrow timber grain as the roofs recede.
            vec3 p=stationPoint;
            float woodMask=1.-step(.48,abs(stationKind-1.));
            float stoneMask=1.-step(.48,abs(stationKind));
            float rings=sin(17.9*(p.x+p.y)+sin(p.z*6.)*.48)*sin((p.x-p.y)*8.7+p.z*2.3);
            float grain=rings*(1.-smoothstep(.018,.14,length(fwidth(p.xy))));
            float courses=p.z*1.54+.085*sin((p.x+p.y)*3.1);
            float groove=1.-smoothstep(.023+fwidth(courses)*.42,.052+fwidth(courses),abs(fract(courses+.5)-.5));
            diffuseColor.rgb*=1.+woodMask*grain*.12-stoneMask*groove*.15*(1.-smoothstep(.08,.35,fwidth(courses)));
          `).replace('#include <roughnessmap_fragment>',`#include <roughnessmap_fragment>
            roughnessFactor=mix(.86,.47,step(1.5,stationKind));
          `).replace('#include <metalnessmap_fragment>',`#include <metalnessmap_fragment>
            metalnessFactor=mix(.025,.36,step(1.5,stationKind));
          `);
      }
    };
  }
  return {structure,panes,dispose(){structure.dispose();panes.dispose();}};
}

function facade(solid,panes,start,end,sections,terrain,roof,height,id){
  const [ax,ay]=start,[dx,dy]=[end[0]-ax,end[1]-ay];
  const length=Math.hypot(dx,dy);
  // Clockwise from the inside, so (-dy,+dx) points into the wall.
  const point=(t,z,recess=0)=>[ax+dx*t-dy*recess/length,ay+dy*t+dx*recess/length,z];
  const ground=t=>terrain(...point(t,0));
  const cap=t=>roof(point(t,0)[1])-.13;
  const face=(out,a,b,za,zb,zc,zd,tint,kind,recess=0)=>quad(out,
    point(a,za,recess),point(b,zb,recess),point(b,zc,recess),point(a,zd,recess),tint,kind);
  const paint=(a,b,za,zb,zc,zd,tint,kind)=>face(solid,a,b,za,zb,zc,zd,tint,kind);
  function footing(a,b,topA,topB,tint){
    const segments=Math.ceil((b-a)*length/.72);
    let previous=a, top=topA, base=Math.min(ground(a)-.035,top-.025);
    for(let i=1;i<=segments;i++){
      const next=a+(b-a)*i/segments, nextTop=THREE.MathUtils.lerp(topA,topB,i/segments);
      const nextBase=Math.min(ground(next)-.035,nextTop-.025);
      paint(previous,next,base,nextBase,nextTop,top,tint,0);
      previous=next;top=nextTop;base=nextBase;
    }
  }
  for(let j=0;j<sections.length;j++){
    const a=j/sections.length,b=(j+1)/sections.length,c=(a+b)/2;
    const lowA=ground(a),lowB=ground(b),highA=cap(a),highB=cap(b);
    const high=Math.min(highA,highB),base=Math.max(lowA,lowB,ground(c));
    // A deeply buried retaining face stays closed. Trim never shows through the uphill bank.
    if(high<=Math.min(lowA,lowB)+.06)continue;
    const topA=Math.min(Math.max(lowA+.69,base*.54+lowA*.46+.33),highA-.065);
    const topB=Math.min(Math.max(lowB+.69,base*.54+lowB*.46+.33),highB-.065);
    const panel=timber[(j+id)%timber.length];
    const plinth=stone[j%stone.length];
    const type=sections[j];
    const door=type==='d'||type==='v';
    const sill=door?base+.10:Math.max(topA,topB,base+height*.105);
    const lintel=Math.min(high-.35,sill+(type==='l'?height*.275:door?height*.36:height*.234));
    if(type==='s'||lintel-sill<.55){
      footing(a,b,topA,topB,plinth);
      paint(a,b,topA,topB,highB,highA,panel,1);
      continue;
    }
    const inset=.14*(b-a),left=a+inset,right=b-inset,depth=.30;
    // Keep the stone under the window, but open the lower wall all the way to a door threshold.
    const trimLowA=door?Math.min(topA,sill):topA,trimLowB=door?Math.min(topB,sill):topB;
    if(!door){
      footing(a,b,topA,topB,plinth);
      paint(a,b,topA,topB,sill,sill,panel,1);
    }else{
      footing(a,left,trimLowA,sill,plinth);
      footing(left,right,sill,sill,plinth);
      footing(right,b,sill,trimLowB,plinth);
    }
    paint(a,left,trimLowA,sill,lintel,lintel,panel,1);
    paint(right,b,sill,trimLowB,lintel,lintel,panel,1);
    paint(a,b,lintel,lintel,highB,highA,panel,1);
    quad(solid,point(left,sill),point(left,lintel),point(left,lintel,depth),point(left,sill,depth),trim,2);
    quad(solid,point(right,sill,depth),point(right,lintel,depth),point(right,lintel),point(right,sill),trim,2);
    quad(solid,point(left,lintel),point(right,lintel),point(right,lintel,depth),point(left,lintel,depth),dark,2);
    quad(solid,point(left,sill,depth),point(right,sill,depth),point(right,sill),point(left,sill),trim,2);
    if(door){
      const threshold=lintel-(lintel-sill)*(type==='v'?.28:.43);
      face(solid,left,right,sill,sill,threshold,threshold,type==='v'?trim:panel,2,depth);
      const rail=(right-left)*.43,mid=(left+right)/2;
      const number=type==='v'?3:2;
      for(let k=1;k<number;k++){
        const lo=sill+(threshold-sill)*k/number;
        face(solid,mid-rail,mid+rail,lo,lo,lo+.035,lo+.035,dark,2,depth-.014);
      }
      face(panes,left,right,threshold,threshold,lintel,lintel,glass[(j+id)%glass.length],type==='v'?.33:.64,depth);
    }else {
      const occupied=(j+id*3)%7;
      const intensity=[.81,.44,.77,0,.59,.33,.70][occupied];
      face(panes,left,right,sill,sill,lintel,lintel,glass[occupied%glass.length],intensity,depth);
    }
    const mid=(left+right)/2,bar=Math.min(.10/length,(right-left)*.18);
    const barColor=type==='d'?agedBronze:trim;
    if(type!=='v')face(solid,mid-bar,mid+bar,sill,sill,lintel,lintel,barColor,2,depth-.022);
    face(solid,left,right,lintel-.10,lintel-.10,lintel,lintel,trim,2,.055);
    if(type==='d'||type==='l'){
      const f=(right-left)*.27;
      face(panes,mid-f,mid+f,lintel+.106,lintel+.106,lintel+.153,lintel+.153,'#eeb371',.7,-.012);
    }
  }
}

function foldedRoof(solid,halfWidth,profile,materialOffset){
  for(let k=0;k<profile.length-1;k++){
    const [a,za]=profile[k],[b,zb]=profile[k+1];
    const thickness=.13;
    const sections=Math.ceil(halfWidth*2/2.3);
    for(let i=0;i<sections;i++){
      const left=-halfWidth+2*halfWidth*i/sections,right=-halfWidth+2*halfWidth*(i+1)/sections;
      quad(solid,[left,a,za],[right,a,za],[right,b,zb],[left,b,zb],alloy[(i%3+k+materialOffset)%alloy.length],2);
      if(i===0)continue;
      const r=.055,lip=.055;
      quad(solid,[left,a,za],[left+r,a,za+lip],[left+r,b,zb+lip],[left,b,zb],trim,2);
      quad(solid,[left+r,a,za+lip],[left+2*r,a,za],[left+2*r,b,zb],[left+r,b,zb+lip],alloy[1],2);
    }
    quad(solid,[-halfWidth,b,zb],[-halfWidth,a,za],[-halfWidth,a,za-thickness],[-halfWidth,b,zb-thickness],trim,2);
    quad(solid,[halfWidth,a,za],[halfWidth,b,zb],[halfWidth,b,zb-thickness],[halfWidth,a,za-thickness],trim,2);
  }
  for(const [y,z] of [profile[0],profile.at(-1)]){
    quad(solid,[-halfWidth,y,z],[halfWidth,y,z],[halfWidth,y,z-.13],[-halfWidth,y,z-.13],trim,2);
  }
}

export function buildAlpineStation(root,point,ground,size,role,materials){
  const [x,y]=point,z=ground(x,y),[width,depth,height]=size;
  const halfWidth=width/2,halfDepth=depth/2,halfSlab=height*.075;
  const oldEave=halfDepth*1.18*Math.cos(.14)+halfSlab*Math.sin(.14);
  const oldPeak=height*.85+halfDepth*1.18*Math.sin(.14)+halfSlab*Math.cos(.14);
  const design=designs[role], mid=role==='mid';
  const minZ=-height*.24;
  const terrain=(dx,dy)=>ground(x+dx,y+dy)-z;
  // Seat the façades on the available contours without filling or editing the physical terrain.
  const a=mid?-halfWidth*.54:-halfWidth*.94,b=mid?halfWidth*.78:halfWidth*.94;
  const rear=mid?halfDepth*.60:halfDepth*.94;
  let front=-halfDepth*.94;
  const lowestAt=y=>Math.min(...Array.from({length:25},(_,i)=>terrain(a+(b-a)*i/24,y)));
  while(front<rear-.7 && lowestAt(front)<minZ+.075)front+=.16;
  const ridge=front+(rear-front)*(.46+design.rake);
  const roofFront=Math.max(-oldEave,front-(mid?.52:Math.min(2.2,height*.21)));
  const roofBack=Math.min(oldEave,rear+height*.095);
  const profile=[[roofFront,oldPeak*design.eave],[ridge,oldPeak*design.crown-.06],
    [roofBack,oldPeak*(design.eave+design.rake*.28)]];
  const roof=y=>{
    const [l,r]=y<ridge?profile.slice(0,2):profile.slice(1,3);
    return THREE.MathUtils.lerp(l[1],r[1],(y-l[0])/(r[0]-l[0]));
  };
  const solid=meshBuffer(),panes=meshBuffer(),id=Object.keys(designs).indexOf(role);
  const clampedGround=(x,y)=>Math.max(minZ+.035,terrain(x,y));
  const walls=[[[a,front],[b,front],design.frontage],[[b,front],[b,ridge],'s'],[[b,ridge],[b,rear],'s'],
    [[b,rear],[a,rear],design.rear],[[a,rear],[a,ridge],'s'],[[a,ridge],[a,front],'s']];
  for(const [start,end,sections] of walls)facade(solid,panes,start,end,sections,clampedGround,roof,height,id);
  const roofWidth=mid?Math.max(-a,b)+.98:width*.575;
  foldedRoof(solid,roofWidth,profile,id);
  const station=new THREE.Group();
  station.name=design.name;
  station.userData.visualOnly=true;
  station.userData.stationRole=role;
  station.userData.surveyEnvelope={min:[-width*.575,-oldEave,minZ],max:[width*.575,oldEave,oldPeak]};
  station.position.set(x,y,z);
  station.add(finishMesh(solid,materials.structure,'Clad walls, stone footings and folded roof'));
  if(panes.position.length)station.add(finishMesh(panes,materials.panes,'Recessed station glazing'));
  root.add(station);
}
