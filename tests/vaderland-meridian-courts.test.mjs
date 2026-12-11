import assert from 'node:assert/strict';
import {test} from 'node:test';
import {meridianCourtField} from '../public/vtx-env/vaderland/meridian-courts.js';

test('ground finishes follow architecture and surface streets',()=>{
  const world={id:'fixture',obstacles:[
    {role:'architecture',kind:'box',center:[0,2400,26],half:[12,9,20]},
    {role:'architecture',kind:'cylinder',center:[-150,2400,21],half:[10,10,15]},
    {role:'rock',kind:'box',center:[100,2400,18],half:[12,9,12]},
  ],vaderland:{routes:[
    {kind:'street',width_m:12,points:[[-120,2100],[120,2100]]},
    {kind:'street',width_m:12,deck_z_m:40,points:[[-120,2600],[120,2600]]},
    {kind:'runway',width_m:50,points:[[-120,2800],[120,2800]]},
  ]}};
  const {texture,bounds}=meridianCourtField(world);
  const {data,width,height}=texture.image;
  const pixel=(x,y)=>{
    const col=Math.floor((x-bounds.x)*width/bounds.z);
    const row=Math.floor((y-bounds.y)*height/bounds.w);
    return Array.from(data.subarray((row*width+col)*4,(row*width+col)*4+3));
  };
  assert.deepEqual(pixel(0,2400),[255,255,0]);
  const [court,shade]=pixel(18,2400);
  assert.ok(court>shade&&shade>0);
  assert.deepEqual(pixel(-150,2400),[255,255,0]);
  assert.deepEqual(pixel(100,2400),[0,0,0]);
  assert.equal(pixel(0,2100)[2],255);
  assert.ok(pixel(0,2114)[2]>0&&pixel(0,2114)[2]<255);
  assert.deepEqual(pixel(0,2600),[0,0,0]);
  assert.deepEqual(pixel(0,2800),[0,0,0]);
  texture.dispose();
});

test('a sculpted mesh uses its contact outline instead of its outer bounding box',()=>{
  const base=[[25,0,-5],[0,25,-5],[-25,0,-5],[0,-25,-5]];
  const upper=[[-30,-30,5],[30,-30,5],[30,30,5],[-30,30,5]];
  const obstacle={role:'architecture',kind:'mesh',center:[0,2400,38],half:[30,30,5],vertices:[...base,...upper]};
  const {texture,bounds}=meridianCourtField({obstacles:[obstacle],vaderland:{routes:[]}});
  const {data,width}=texture.image;
  const contact=(x,y)=>{
    const col=Math.floor((x-bounds.x)/8),row=Math.floor((y-bounds.y)/8);
    return data[(row*width+col)*4+1];
  };
  assert.equal(contact(0,2400),255);
  assert.equal(contact(24,2420),0);
  assert.ok(contact(24,2400)>150);
  texture.dispose();
});
