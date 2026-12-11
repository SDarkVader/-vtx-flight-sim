import assert from 'node:assert/strict';
import test from 'node:test';
import {Group} from 'three';
import {buildCathedral} from '../public/vtx-env/vaderland/cathedral.js';

test('Cathedral stone rendering leaves the shared Speedway bridge to its own renderer', () => {
  const world = {
    obstacles: [
      {id: 'cathedral-speedway-bridge-north', center: [0, 0, 0], vertices: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], faces: [[0, 1, 2]]},
      {id: 'cathedral-wall-west', skin: 'cathedralStone', center: [0, 0, 0], vertices: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], faces: [[0, 1, 2]]},
    ],
    vaderland: {
      cathedral: {},
      routes: [
        {name: 'Gallery west approach', points: [[2820, -4350], [2900, -4350]]},
        {name: 'Gallery east approach', points: [[3500, -4350], [3560, -4350]]},
      ],
    },
  };
  const ground = {drapeTriangles: () => ({pos: [], nor: [], att: []})};
  const scene = new Group();
  buildCathedral(scene, world, ground, {granite: {value: null}}, '');
  const meshes = scene.getObjectByName('Cathedral of Velocity').children;
  assert.deepEqual(meshes.map(mesh => mesh.name), ['Cathedral cathedralStone', 'Cathedral approach and bore surface']);
  assert.ok(meshes.every(mesh => !mesh.material.fragmentShader.includes('undefined')));
});
