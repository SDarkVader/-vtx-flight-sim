import assert from 'node:assert/strict';
import {test} from 'node:test';
import * as THREE from 'three';
import {buildCityLife,streetLampClearance} from '../public/vtx-env/vaderland/city-life.js';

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
