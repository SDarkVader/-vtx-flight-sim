import assert from 'node:assert/strict';
import {test} from 'node:test';
import * as THREE from 'three';
import {buildVaderlandWaterMaterial,buildWaterChart} from '../public/vtx-env/vaderland/water-optics.js';

function chartFixture(){
  const origin=[27,-12];
  const fromWorld=([x,y])=>[x-origin[0],origin[1]-y];
  const outer=[[-100,-100],[100,-100],[100,40],[-100,40]].map(fromWorld);
  const island=[[-20,-60],[20,-60],[20,-20],[-20,-20]].map(fromWorld);
  const heights=Array.from({length:11},(_,row)=>Array.from({length:11},(_,col)=>row*1.25-col*.5));
  return {
    half_m:100,heights_m:heights,
    harbour:{origin,waterLevelM:7,layout:{outer,islands:[{ring:island}]}},
  };
}

test('optical bathymetry keeps the physical ENU lattice and identifies real shores',()=>{
  const world=chartFixture();
  const before=JSON.stringify(world);
  const chart=buildWaterChart(world);
  const {texture,uniforms}=chart;
  assert.equal(JSON.stringify(world),before);
  assert.deepEqual(uniforms.waterChartGrid.value.toArray(),[-100,-100,.05,7]);
  assert.equal(texture.format,THREE.RGFormat);
  assert.equal(texture.type,THREE.FloatType);
  assert.equal(texture.minFilter,THREE.NearestFilter);
  const {data,width}=texture.image;
  const pixel=(x,y)=>Array.from(data.slice(2*(x+y*width),2*(x+y*width)+2));
  for(const [col,row] of [[0,0],[2,7],[7,3],[5,5],[10,10]]){
    assert.equal(pixel(col,row)[0],world.heights_m[row][col]);
  }
  assert.equal(pixel(5,7)[1],0,'coast on the north side');
  assert.equal(pixel(4,3)[1],0,'charted island coast');
  assert.ok(pixel(0,0)[1]>40,'open map boundary lacks an artificial beach');
  texture.dispose();
});

test('an oblique chart edge retains its subcell distance',()=>{
  const world=chartFixture();
  for(const [vertex,height] of [[2,52],[3,44]]){
    world.harbour.layout.outer[vertex][1]=world.harbour.origin[1]-height;
  }
  const {texture}=buildWaterChart(world);
  const {data,width}=texture.image;
  // World (0, 40) is below the line 0.04x + 48; the old rounded seeds marked it as shoreline.
  const actual=data[2*(5+7*width)+1];
  assert.ok(Math.abs(actual-8/Math.hypot(1,.04))<1e-5,actual);
  texture.dispose();
});

test('charted optics preserves terrain occlusion, solver clock uniforms and the surveyed rapids hook',()=>{
  const chart=buildWaterChart(chartFixture());
  const waterClock={value:25};
  const material=buildVaderlandWaterMaterial({
    chart,uniforms:{waterClock},
    vertex:'void main(){vec4 positionWorld=vec4(0.);p = positionWorld.xyz;}',
    common:'',raceWater:{declarations:'uniform float raceCell;',normal:'norm.x+=raceCell;',colour:'float raceColour=0.;'},
    lanternCount:0,
  });
  assert.equal(material.transparent,true);
  assert.equal(material.depthTest,true);
  assert.equal(material.depthWrite,true);
  assert.equal(material.uniforms.waterClock,waterClock);
  assert.match(material.vertexShader,/surfaceOffset=position.z/);
  assert.match(material.fragmentShader,/uniform float raceCell/);
  assert.match(material.fragmentShader,/norm.x\+=raceCell/);
  assert.match(material.fragmentShader,/float raceColour=0/);
  material.dispose();
  chart.texture.dispose();
});
