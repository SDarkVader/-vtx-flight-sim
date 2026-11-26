import assert from 'node:assert/strict';
import {test} from 'node:test';
import * as THREE from 'three';
import {buildCityLife,streetLampClearance} from '../public/vtx-env/vaderland/city-life.js';
import {streetLightField} from '../public/vtx-env/vaderland/street-light-field.js';

const flat={heights_m:[[0,0],[0,0]],half_m:200,obstacles:[]};
const across={kind:'local',width_m:10,points:[[-55,0],[55,0]]};
const cross={kind:'local',width_m:10,points:[[0,-55],[0,55]]};

test('street poles keep crossing pavements and runway shoulders clear at matching heights',()=>{
  const runway={x0:25,x1:90,yc:40,width:12,shoulder_width:3,elevation_m:0};
  const bridge={...cross,deck_z_m:15};
  const clear=streetLampClearance({...flat,runway},[across,bridge]);
  assert.equal(clear(0,6.2,0,9.5),true,'ground pole below deck');
  assert.equal(clear(0,6.2,15,23.5),false,'same position on deck');
  assert.equal(clear(0,6.2,10,18.5),false,'pole extending up through deck');
  assert.equal(clear(0,0,0,4.2),false,'road surface crossing');
  assert.equal(clear(1,5.2,0,4.2),false,'pole width and verge margin');
  assert.equal(clear(45,48.5,0,4.2),false,'runway shoulder');
  assert.equal(clear(45,50,0,4.2),true,'off shoulder');
});

test('a pole stays outside mitered pavement including a closed route seam',()=>{
  const corner={width_m:10,points:[[-10,0],[0,0],[0,10]]};
  const open=streetLampClearance(flat,[corner]);
  assert.equal(open(4.6,-4.6,0,8),false,'outer miter extends beyond both segment radii');
  assert.equal(open(6,-6,0,8),true);
  const closed={...corner,points:[[0,0],[0,30],[-30,30],[-30,0],[0,0]]};
  assert.equal(streetLampClearance(flat,[closed])(4.6,-4.6,0,8),false);
});

test('production street lights remove the pole, head and light pool at crossing roads',()=>{
  const density={sample:()=>1};
  const build=(routes)=>{
    const group=new THREE.Group();
    const {stats}=buildCityLife(group,{...flat,vaderland:{routes}},{night:{value:1}},density);
    const poles=group.getObjectByName('Street lamp posts');
    const heads=group.getObjectByName('Street lamps');
    const pools=group.getObjectByName('Street light pools');
    assert.equal(poles.count,stats.lamps);
    assert.equal(heads.geometry.instanceCount,stats.lamps);
    assert.equal(pools.geometry.instanceCount,stats.lamps);
    return {stats,poles};
  };
  const standalone=build([across]);
  const other=build([cross]);
  const combined=build([across,cross]);
  assert.equal(standalone.stats.rejectedLamps,0);
  assert.ok(combined.stats.rejectedLamps>0);
  assert.equal(combined.stats.lamps+combined.stats.rejectedLamps,standalone.stats.lamps+other.stats.lamps);
  const matrix=new THREE.Matrix4(), point=new THREE.Vector3();
  const clear=streetLampClearance(flat,[across,cross]);
  for(let i=0;i<combined.poles.count;i++){
    combined.poles.getMatrixAt(i,matrix);
    point.setFromMatrixPosition(matrix);
    assert.equal(clear(point.x,point.y,0,2*point.z+.55),true);
  }
});

test('road spill stays near its fixture, falls toward the unlit road and preserves tint',()=>{
  const field=streetLightField([{
    x:0,y:0,alongX:1,alongY:0,inwardX:0,inwardY:1,lampHeight:9.5,reach:20,level:1,tone:1,
  }],{x0:-24,x1:24,y0:-16,y1:24},1);
  const {data,width}=field.texture.image;
  const pixel=(x,y)=>Array.from(data.slice(((y+16)*width+x+24)*4,((y+16)*width+x+24)*4+3));
  const emitter=(x,y)=>data[((y+16)*width+x+24)*4+3];
  const [r,g,b]=pixel(0,6);
  assert.ok(r>g&&g>b&&b>0);
  assert.ok(r>pixel(0,0)[0]);
  assert.equal(emitter(0,0),165); // Texel centre is half a metre from the emitter on each axis.
  assert.equal(emitter(0,6),0);
  assert.deepEqual(pixel(0,22),[0,0,0]);
  assert.deepEqual(pixel(22,6),[0,0,0]);
  field.texture.dispose();
});

test('mapped city spill replaces each eligible planar pool once and keeps elevated lamps',()=>{
  const main={kind:'street',width_m:18,points:[[-90,2100],[90,2100]]};
  const deck={kind:'viaduct',width_m:12,deck_z_m:35,points:[[-110,2240],[110,2240]]};
  const w={...flat,vaderland:{routes:[main,deck]}};
  const group=new THREE.Group();
  const {stats,roadLighting,update}=buildCityLife(group,w,{night:{value:.6}},{sample:()=>1},true);
  const posts=group.getObjectByName('Street lamp posts');
  const pools=group.getObjectByName('Street light pools');
  assert.ok(stats.drapedLamps>0);
  assert.ok(pools.geometry.instanceCount>0);
  assert.equal(pools.geometry.instanceCount+stats.drapedLamps,posts.count);
  assert.ok(roadLighting.texture.image.data.some(value=>value>0));
  update(0,'dusk');
  assert.equal(roadLighting.lit.value,.85);
  roadLighting.texture.dispose();
});
