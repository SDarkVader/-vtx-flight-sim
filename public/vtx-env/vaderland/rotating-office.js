import * as THREE from 'three';
import {GLTFLoader} from '../../vendor/GLTFLoader.js';
import {loadPinnedGltf} from '../../visual-identity.js';

export const OFFICE_ROTATION_SECONDS=12;
const officeAsset=['vaderland-rotating-office-5f58eb7.glb',
  'd5b519f43af0af50b4133979caa853097651601f1568b0cd5ef5f2253b15bc84'];
const turn=2*Math.PI;
const actorPins={
  arthur:['arthur-finch.glb','1d7f2b9744a2ef0efb063bf196b094ca60ff3a9ffe07ac0da4c6ea97f065dd8b'],
  raymond:['raymond-winston-fa124932.glb','ad14812c56cfbab463e7dd662c6a885532edf1d6239579529101cd6ebaed6af3'],
};
const assetUrl=file=>new URL(file,import.meta.url).href;

function finishLiner(material) {
  material.map=null;
  material.emissiveMap=null;
  material.emissive.set(0x000000);
  material.color.set('#44505b');
  material.metalness=.68;
  material.roughness=.47;
  material.customProgramCacheKey=()=> 'office-formed-metal-liner';
  material.onBeforeCompile=shader=>{
    shader.vertexShader='varying vec3 linerPosition;\n'+shader.vertexShader.replace(
      '#include <begin_vertex>','#include <begin_vertex>\nlinerPosition=position;');
    shader.fragmentShader='varying vec3 linerPosition;\n'+shader.fragmentShader.replace(
      '#include <color_fragment>',`#include <color_fragment>
      float angle=atan(linerPosition.z,linerPosition.y);
      float panel=angle*2.546479; // Sixteen formed plates around the liner.
      float seam=abs(fract(panel+.5)-.5);
      float wallJoint=1.-smoothstep(.012,.022+min(.12,fwidth(panel)),seam);
      float endJoint=1.-smoothstep(.035,.07+min(.21,fwidth(linerPosition.x)),
        abs(fract(linerPosition.x/9.6+.5)-.5)*9.6);
      float brushed=.5+.5*sin(linerPosition.x*89.+1.7*sin(linerPosition.x*11.2)+.8*sin(angle*57.));
      brushed=mix(.5,brushed,1.-smoothstep(.025,.15,fwidth(linerPosition.x)));
      diffuseColor.rgb*=mix(.81,1.16,smoothstep(-.4,.4,sin(angle*2.+.8)))*(.973+.054*brushed);
      diffuseColor.rgb*=1.-.38*max(wallJoint,endJoint);
      `);
  };
  material.needsUpdate=true;
}

function lightOffice(rotor) {
  const recordsAngle=165*Math.PI/180;
  const rails=[-24,-12,0,12,24];
  const strips=new Map(['housing','amber','violet'].map(name=>[name,[]]));
  const point=(x,r,a)=>[x,r*Math.cos(a),r*Math.sin(a)];
  function ribbon(vertices,x,width,r,a,b) {
    for(let i=0;i<5;i++){
      const from=a+(b-a)*(i/5),to=a+(b-a)*((i+1)/5);
      const p=point(x-width/2,r,from),q=point(x+width/2,r,from);
      const s=point(x-width/2,r,to),t=point(x+width/2,r,to);
      vertices.push(...p,...s,...q,...q,...s,...t);
    }
  }
  // The narrow lenses follow the actual five steel trusses and rotate with them.
  for(const [index,x] of rails.entries()){
    const step=turn/24;
    for(let i=0;i<24;i++){
      if((i+2*index)%6===5)continue;
      const channel=(i+index*2)%8<2?'violet':'amber';
      const offset=index===0?.165:-.165;
      const a=(i+.08)*step,b=(i+.92)*step;
      ribbon(strips.get('housing'),x+offset,.144,14.558,a,b);
      ribbon(strips.get(channel),x+offset,.061,14.545,a+.018,b-.018);
    }
  }
  const materials={
    housing:new THREE.MeshStandardMaterial({color:0x58636e,metalness:.78,roughness:.33,side:THREE.DoubleSide}),
    amber:new THREE.MeshBasicMaterial({color:new THREE.Color(4.15,1.71,.43),side:THREE.DoubleSide,toneMapped:false}),
    violet:new THREE.MeshBasicMaterial({color:new THREE.Color(1.41,.49,3.05),side:THREE.DoubleSide,toneMapped:false}),
  };
  for(const [name,vertices] of strips){
    const geometry=new THREE.BufferGeometry().setAttribute('position',new THREE.Float32BufferAttribute(vertices,3));
    geometry.computeVertexNormals();
    const mesh=new THREE.Mesh(geometry,materials[name]);
    mesh.name='Iris truss lighting '+name;
    rotor.add(mesh);
  }

  // Each recessed fixture lights a nearby ring or work surface.
  for(const [x,a,color,intensity,range] of [
    [-23,.42,0xffb172,178,12],[-12.7,1.94,0xbe87ff,152,13],[-.8,3.8,0xffb974,235,16],
    [10.9,5.5,0xa593ff,168,14],[16.1,recordsAngle-.16,0xffc591,53,9],[21.9,recordsAngle+.48,0xffa15c,141,12],
  ]){
    const light=new THREE.PointLight(color,intensity,range,2);
    light.position.fromArray(point(x,x===16.1?12.3:13.1,a));
    light.name='Iris practical light';
    rotor.add(light);
  }
}

export function officeRotation(seconds) {
  const phase=(seconds%OFFICE_ROTATION_SECONDS+OFFICE_ROTATION_SECONDS)%OFFICE_ROTATION_SECONDS;
  return phase*turn/OFFICE_ROTATION_SECONDS;
}

// The rotating assembly and Arthur use the office frame. Raymond's solver pose
// is relative to the fixed axle origin, outside the rotating group.
export function buildRotatingOffice(group,{center,seed,makeArthur,pilot=false}) {
  const root=new THREE.Group();
  root.name="Arthur's rotating office";
  root.position.fromArray(center);
  group.add(root);
  const previewMask={value:new THREE.Vector4(...center,0)};

  const rotor=new THREE.Group();
  rotor.name='Furnished shell on the longitudinal axle';
  root.add(rotor);
  const pilotBody=new THREE.Group();
  pilotBody.name='Raymond in the fixed frame';
  pilotBody.visible=false;
  if(pilot)root.add(pilotBody);

  const loader=new GLTFLoader();
  const read=([file,sha])=>loadPinnedGltf(loader,assetUrl(file),sha).then(gltf=>gltf.scene);
  const interior=read(officeAsset).then(model=>{
    model.rotation.x=Math.PI/2;
    model.traverse(node=>{if(node.material?.name==='Mat_Cylinder_Canonical_Deck')finishLiner(node.material);});
    rotor.add(model);
    lightOffice(rotor);
  });
  const arthur=makeArthur?read(actorPins.arthur).then(model=>makeArthur(rotor,model,seed)):null;
  const raymond=pilot?read(actorPins.raymond).then(model=>{
    model.rotation.x=Math.PI/2;
    // This fixture's body origin is above the sole of its boot colliders.
    model.position.z=-.815;
    pilotBody.add(model);
  }):null;
  let routine;
  let loaded=false;
  const ready=Promise.all([interior,arthur,raymond]).then(([,steps])=>{routine=steps;loaded=true;});

  return {
    root,
    ready,
    previewMask,
    update(camera,seconds,pilotState) {
      root.visible=loaded&&camera.position.distanceToSquared(root.position)<245**2;
      previewMask.value.w=root.visible?1:0;
      rotor.rotation.x=pilotState?.room_angle_rad??officeRotation(seconds);
      if(root.visible)routine?.update(seconds);
      if(pilot){
        pilotBody.visible=!!(pilotState?.raymond_position_world_m&&pilotState?.room_origin_world_m&&pilotState?.raymond_quaternion_wxyz);
        if(pilotBody.visible){
          const [px,py,pz]=pilotState.raymond_position_world_m;
          const [ox,oy,oz]=pilotState.room_origin_world_m;
          pilotBody.position.set(px-ox,py-oy,pz-oz);
          const [w,x,y,z]=pilotState.raymond_quaternion_wxyz;
          pilotBody.quaternion.set(x,y,z,w);
        }
      }
    },
  };
}
