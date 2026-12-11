import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import {Color,Group,Vector3} from 'three';
import {buildAirTrialMarkers} from '../public/vtx-env/vaderland/air-trials.js';

const courses=JSON.parse(await readFile(new URL('../inputs/vaderland/meridian-air-29.json',import.meta.url)));
const [highLine,parallax]=courses;
const at=(x,y,z)=>({position:new Vector3(x,y,z)});

function markers(){
  const scene=new Group(),update=buildAirTrialMarkers(scene,courses);
  const gate=(course,i=0)=>scene.getObjectByName(course.name+' gate '+(i+1));
  return {scene,update,gate};
}

test('camera-aware air cues keep all authored gate corner geometry and the optional legacy update',()=>{
  const {scene,update,gate}=markers();
  const geometry=()=>scene.children.map(group=>group.children.map(piece=>[
    piece.position.toArray(),piece.quaternion.toArray(),piece.geometry.parameters,
  ]));
  const original=geometry();
  const active=new Color('#70dae9').multiplyScalar(2.6);
  const idle=new Color('#70dae9');
  assert.equal(scene.children.length,8);
  assert.ok(scene.children.every(group=>group.children.length===8&&group.visible));
  assert.ok(gate(highLine).children[0].material.color.equals(active));

  update(undefined,at(-390,1590,230));
  assert.ok(scene.children.filter(group=>group.visible).every(group=>group===gate(highLine)),
    'only the off-screen acquisition cue is allowed near this course’s staging area');
  update(undefined,at(-765,-1110,325));
  assert.ok(scene.children.every(group=>!group.visible),'unchallenged airport approach');

  update({[highLine.name]:{next:2}});
  assert.ok(scene.children.every(group=>group.visible));
  assert.ok(gate(highLine).children[0].material.color.equals(idle));
  assert.ok(gate(highLine,2).children[0].material.color.equals(active));
  assert.deepEqual(geometry(),original);
});

test('both start cues remain visible from their surveyed staging area and direct approach',()=>{
  const {update,gate}=markers();
  for(const course of courses){
    const [x,y,z]=course.gates[0].center;
    update(undefined,at(...course.spawn,32));
    assert.equal(gate(course).visible,true);
    assert.equal(gate(course).children[0].material.opacity,.72);
    update(undefined,at(x-710,y-25,z+15));
    assert.equal(gate(course).visible,true);
    assert.equal(gate(course).children[0].material.opacity,1);
    assert.equal(gate(course).children[0].material.depthTest,true);
  }
});

test('air cues follow exact timing state with numeric-zero start and fade smoothly after disarm',()=>{
  const {update,gate}=markers();
  const [x,y,z]=highLine.gates[0].center;
  const timing={[highLine.name]:{start:0,next:2}};
  update(timing,at(x-550,y+240,z+40));
  assert.equal(gate(highLine,2).visible,true,'deflected recovery still shows active next gate');
  assert.equal(gate(highLine,2).children[0].material.opacity,1);
  assert.equal(gate(parallax).visible,false);

  update({[highLine.name]:{start:0,next:1}},at(-595,2355,398));
  assert.equal(gate(highLine).visible,false,'a passed gate does not cover the active approach');
  assert.equal(gate(highLine,1).visible,true);

  update({[highLine.name]:{start:0,next:4}},at(x+950,y,z));
  assert.equal(gate(highLine,4).visible,true,'finish is visible during the run');
  assert.equal(gate(highLine,4).children[0].material.opacity,1);
  update({[highLine.name]:{start:null,next:0,last:31}},at(x+950,y,z));
  assert.equal(gate(highLine,4).visible,false,'completed race returns to acquisition cues');

  const opacity=[];
  for(const distance of [760,850,970,1100,1150]){
    update(undefined,at(x-distance,y,z));
    opacity.push(gate(highLine).children[0].material.opacity);
  }
  assert.equal(opacity[0],1);
  assert.equal(opacity.at(-1),0);
  assert.ok(opacity.every((sample,i)=>!i||sample<opacity[i-1]));
});
