import assert from 'node:assert/strict';
import test from 'node:test';
import { cityRoadJunctions, mitredRoadEdges } from '../public/vtx-env/vaderland/road-junctions.js';

const road = (kind, width_m, start, end, deck_z_m) => ({ kind, width_m, points: [start, end], mitre: true, deck_z_m });

function roadFaces(route, width = route.width_m, offset = 0) {
  const [[left, right], [endLeft, endRight]] = mitredRoadEdges(route.points, width, offset, route);
  return [[left, endLeft, right], [endLeft, endRight, right]];
}

function area(faces) {
  return faces.reduce((total, [a, b, c]) => total + Math.abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2, 0);
}

test('a North Mews crossing keeps the paved union with one surface at the intersection', () => {
  const street = road('local', 14, [-20, 3150], [20, 3150]);
  const bike = road('cycleway', 4, [0, 3130], [0, 3170]);
  const junction = cityRoadJunctions([bike, street]);
  const upper = junction.clip(street, roadFaces(street), true);
  const lower = junction.clip(bike, roadFaces(bike), true);
  assert.equal(area(upper), 560);
  assert.equal(area(lower), 104);
  assert.ok(lower.every(face => face.every(({ y }) => y <= 3143) || face.every(({ y }) => y >= 3157)));
});

test('same-level opposing pavement cuts a strip at its footprint and retains the strip approaches', () => {
  const major = road('street', 14, [-20, 1600], [20, 1600]);
  const minor = road('local', 10, [0, 1580], [0, 1620]);
  const junction = cityRoadJunctions([minor, major]);
  const verge = junction.clip(minor, roadFaces(minor, 1.25, 7.015), false);
  assert.equal(area(verge), 32.5);
  assert.ok(verge.every(face => face.every(({ y }) => y <= 1593) || face.every(({ y }) => y >= 1607)));
});

test('fixed decks and airport routes retain their separate strip paths', () => {
  const gradeSeparated = road('street', 12, [-20, 3150], [20, 3150], 48);
  const bike = road('cycleway', 4, [0, 3130], [0, 3170]);
  const terminal = road('street', 14, [-20, -300], [20, -300]);
  const junction = cityRoadJunctions([gradeSeparated, bike, terminal]);
  const fields = route => mitredRoadEdges(route.points, route.width_m, 0, route);
  assert.equal(junction.covers(gradeSeparated, ...fields(gradeSeparated)), false);
  assert.equal(junction.covers(terminal, ...fields(terminal)), false);
  assert.equal(area(junction.clip(bike, roadFaces(bike), true)), 160);
});
