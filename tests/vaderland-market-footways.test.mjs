import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {gunzipSync} from 'node:zlib';
import {marketFootways} from '../public/vtx-env/vaderland/market-footways.js';
import {MARKET_FOOTWAY_WORLD_PINS, MARKET_FOOTWAY_SURVEY} from '../public/vtx-env/vaderland/market-footway-survey.js';

const {quarter} = JSON.parse(gunzipSync(readFileSync(new URL('../inputs/vaderland/market-16.json.gz', import.meta.url))));
const world = (id, hash) => ({id, displayed_world_sha256:hash, vaderland:{quarter}});

function covers(triangles, point){
  return triangles.some(triangle=>{
    const sides=triangle.map(([x,y],index)=>{
      const [nx,ny]=triangle[(index+1)%3];
      return (nx-x)*(point[1]-y)-(ny-y)*(point[0]-x);
    });
    return sides.every(value=>value>=0) || sides.every(value=>value<=0);
  });
}

test('reviewed Meridian worlds share clipped footways and older or unknown worlds retain their exact paving', ()=>{
  const canonical=marketFootways(world('vaderland-33',MARKET_FOOTWAY_WORLD_PINS['vaderland-33']));
  const shared=marketFootways(world('vaderland-33-playgrounds',MARKET_FOOTWAY_WORLD_PINS['vaderland-33-playgrounds']));
  const {retained,clipped}=MARKET_FOOTWAY_SURVEY;
  assert.deepEqual(shared,canonical);
  assert.equal(canonical.length,retained.length+clipped.length);
  retained.forEach((index,i)=>assert.equal(canonical[i],quarter.paving[index]));
  for(const triangle of canonical){
    assert.equal(triangle.length,3);
    assert.ok(triangle.every(point=>point.length===2 && point.every(Number.isFinite)));
  }
  assert.equal(marketFootways(world('vaderland-32',MARKET_FOOTWAY_WORLD_PINS['vaderland-33'])),quarter.paving);
  assert.equal(marketFootways(world('vaderland-33','modified-world')),quarter.paving);
  assert.equal(marketFootways(world('vaderland-33-playgrounds',undefined)),quarter.paving);
});

test('retired North Street 6 gives up the empty through-alignment while protecting authored frontage', ()=>{
  const footways=marketFootways(world('vaderland-33',MARKET_FOOTWAY_WORLD_PINS['vaderland-33']));
  const clearRetiredGaps=[[-874.5,3297],[-836.5,3297]];
  for(const sample of clearRetiredGaps){
    assert.equal(covers(quarter.paving,sample),true);
    assert.equal(covers(footways,sample),false);
  }
  const frontage=quarter.lots.find(lot=>lot.id==='market-block-298-shops');
  const doorstep=frontage.door.map((coordinate,i)=>coordinate+frontage.front[i]*3.1);
  assert.equal(covers(quarter.paving,doorstep),true);
  assert.equal(covers(footways,doorstep),true);
});
