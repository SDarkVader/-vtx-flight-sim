import assert from 'node:assert/strict';
import test from 'node:test';
import {clipOfficeInterior} from '../public/vtx-env/vaderland/office-liner-clipping.js';

test('office preview removes inner faces and preserves exterior faces and cut attributes', () => {
  const batch={
    xyz:[
      1000,-326,17, 1001,-326,17, 1001,-324,17,
      1000,-309,19, 1001,-309,19, 1001,-308,19,
      1028,-326,18, 1030,-326,18, 1030,-324,18,
    ],
    normals:Array.from({length:9},()=>[0,0,1]).flat(),
    uv:[0,0, 1,0, 1,1, 0,0, 1,0, 1,1, 0,0, 1,0, 1,1],
    civicWall:null,
    spans:[{end:1,id:'inside'},{end:2,id:'outside'},{end:3,id:'axial'}],
  };
  const cut=clipOfficeInterior(batch,[1000,-325,18]);
  assert.deepEqual(cut.spans,[{end:0,id:'inside'},{end:1,id:'outside'},{end:3,id:'axial'}]);
  assert.deepEqual(cut.xyz.slice(0,9),batch.xyz.slice(9,18));
  const points=cut.xyz.slice(9).filter((_,index)=>index%3===0);
  assert.ok(points.every(x=>x>=1028.8-1e-8));
  assert.ok(points.some(x=>Math.abs(x-1028.8)<1e-8));
  assert.ok(cut.uv.slice(6).some(u=>Math.abs(u-.4)<1e-8));
  assert.equal(batch.xyz.length,27);
});
