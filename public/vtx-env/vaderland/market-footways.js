import {MARKET_FOOTWAY_SURVEY, MARKET_FOOTWAY_WORLD_PINS} from './market-footway-survey.js';

export function marketFootways(world){
  const paving=world.vaderland.quarter.paving;
  const sourceHash=MARKET_FOOTWAY_WORLD_PINS[world.id];
  if(!sourceHash || world.displayed_world_sha256!==sourceHash)return paving;

  const {retained,points,clipped}=MARKET_FOOTWAY_SURVEY;
  return [...retained.map(index=>paving[index]),...clipped.map(face=>face.map(index=>points[index]))];
}
