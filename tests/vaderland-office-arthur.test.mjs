import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {test} from 'node:test';
import * as THREE from 'three';
import {GLTFLoader} from '../public/vendor/GLTFLoader.js';
import {arthurOfficeFloor,buildArthurOfficeRoutine,sampleArthurOfficeRoutine} from '../public/vtx-env/vaderland/office-arthur.js';

const makeRoute=(seed,seconds)=>{
  const sequence=[];
  for(let t=0;t<seconds;t+=.08){
    const pose=sampleArthurOfficeRoutine(t,seed);
    if(pose.activity!=='walk'&&sequence.at(-1)!==pose.station)sequence.push(pose.station);
  }
  return sequence;
};

test('Arthur starts at the retro desk and shuffles reproducible rounds without repeat stops',()=>{
  const a=makeRoute(12,258);
  assert.deepEqual(a,makeRoute(12,258));
  assert.notDeepEqual(a,makeRoute(30,258));
  assert.equal(a[0],'retro');
  assert.ok(a.length>25);
  for(let i=1;i+2<a.length;i+=3)assert.deepEqual(a.slice(i,i+3).sort(),['current','records','retro']);
  const seeks=[0,4.5,15,45,987.4,14.2,51];
  const positions=seeks.map(t=>sampleArthurOfficeRoutine(t,12));
  assert.deepEqual([...seeks].reverse().map(t=>sampleArthurOfficeRoutine(t,12)).reverse(),positions);
});

test('all walking segments remain on the fitted deck with a safe body-width buffer',()=>{
  const boxes=[[-1.10,-.548,1.10,.548],[-2.25,-1.175,2.25,-.420]];
  const gap=([x,y],[x0,y0,x1,y1])=>Math.hypot(Math.max(x0-x,0,x-x1),Math.max(y0-y,0,y-y1));
  let nearest=Infinity,speed=0,previous=null;
  const arriving=new Set(),work=new Set();
  for(let j=0;j<=9000;j++){
    const t=j*.025,p=sampleArthurOfficeRoutine(t,171);
    const [x,y,z]=p.xyz;
    assert.equal(z,arthurOfficeFloor(y));
    assert.ok(x> -2.65&&x<2.65&&y>=.245&&y<1.73);
    for(const box of boxes)nearest=Math.min(nearest,gap([x,y],box));
    if(previous)speed=Math.max(speed,Math.hypot(x-previous.xyz[0],y-previous.xyz[1])/.025);
    if(p.activity==='walk')arriving.add(p.station);
    else work.add(p.activity);
    previous=p;
  }
  assert.ok(nearest>=.58,`minimum furniture clearance ${nearest}`);
  assert.ok(speed<1.22,`peak walking speed ${speed}`);
  assert.equal(arriving.size,3);
  assert.deepEqual([...work].sort(),['analyse','inspect','type']);
});

test('canonical Arthur plants a real sole on the liner as the office rotates',async()=>{
  const buffer=await readFile(new URL('../public/vtx-env/vaderland/arthur-finch.glb',import.meta.url));
  const {scene}=await new GLTFLoader().parseAsync(buffer.buffer.slice(buffer.byteOffset,buffer.byteOffset+buffer.byteLength),'');
  const attachment=new THREE.Group(),routine=buildArthurOfficeRoutine(attachment,scene,171);
  const contactNames=['Arthur_L_DarkRubberSole','Arthur_R_DarkRubberSole'];
  for(const [index,t] of [0,3.16,4.69,5.28,5.63,7.7,8.15,12.75,18.28,22.99,39.4,86.7].entries()){
    attachment.rotation.x=index*Math.PI/6;
    routine.update(t);attachment.updateMatrixWorld(true);
    const roomInv=routine.room.matrixWorld.clone().invert();
    let minimum=Infinity;
    for(const name of contactNames){
      const shoe=scene.getObjectByName(name),position=shoe.geometry.attributes.position;
      const toRoom=roomInv.clone().multiply(shoe.matrixWorld);
      for(let i=0;i<position.count;i++){
        const q=new THREE.Vector3().fromBufferAttribute(position,i).applyMatrix4(toRoom);
        minimum=Math.min(minimum,q.z-arthurOfficeFloor(q.y));
      }
    }
    assert.ok(minimum>.0008&&minimum<.0012,`planted sole error ${minimum} m at ${t} s`);
  }
  for(const mesh of routine.props.children){
    const matrix=new THREE.Matrix4(),v=new THREE.Vector3();
    for(let i=0;i<mesh.count;i++){
      mesh.getMatrixAt(i,matrix);
      for(const x of [-.5,.5])for(const y of [-.5,.5])for(const z of [-.5,.5]){
        v.set(x,y,z).applyMatrix4(matrix).applyMatrix4(routine.room.matrix);
        const radius=Math.hypot(v.y,v.z);
        assert.ok(v.x>=15.90&&v.x<=18.10&&radius>11&&radius<14.84);
      }
    }
  }
});
