import {MERIDIAN_STREET_PLAN} from './meridian-street-plan.js';
import {MERIDIAN_CRESCENT_ROUTES} from './meridian-crescent-routes.js';
import {hasVaderland33Layout} from './presentation-version.js';

const FORMER_GRID = /^(North street|Terrace) \d+$/;

// The newer municipal street layout is shared by paint, lights, traffic and the map.
// Existing surveyed routes are retained so trials and established connections read the same.
export function meridianStreets(world) {
  const routes = world.vaderland?.routes ?? [];
  return hasVaderland33Layout(world)
    ? [...routes.filter(route=>!FORMER_GRID.test(route.name)), ...MERIDIAN_STREET_PLAN, ...MERIDIAN_CRESCENT_ROUTES]
    : routes;
}
