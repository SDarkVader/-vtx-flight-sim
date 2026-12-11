import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
import * as THREE from 'three';
import {buildAlpineResort} from '../../public/vtx-env/vaderland/alpine-resort.js';

// Bake only authored resort visuals. The terrain and all collision stay in the solver.
const [worldPath, outputPath] = process.argv.slice(2);
if (!worldPath || !outputPath) throw Error('Expected world.json and output directory');
const world = JSON.parse(readFileSync(worldPath, 'utf8'));
const root = new THREE.Group();
const resort = buildAlpineResort(root, world, {value: 0.65});
resort.update();
root.updateMatrixWorld(true);

const groups = new Map();
const point = new THREE.Vector3();
const normal = new THREE.Vector3();
const normalMatrix = new THREE.Matrix3();
const lightGeometry = new THREE.IcosahedronGeometry(0.64, 0);
const wireGeometry = new THREE.CylinderGeometry(1, 1, 1, 6);
const up = new THREE.Vector3(0, 1, 0);
const transform = new THREE.Matrix4();

function append(geometry, matrix, color, luminous = false, material) {
  const worldPosition = new THREE.Vector3().setFromMatrixPosition(matrix);
  // Browser-authored station batches may already use survey coordinates.
  const normalAttribute = geometry.getAttribute('normal');
  const pbr = material?.isMeshStandardMaterial && normalAttribute;
  const vertexColor = pbr && material.vertexColors ? geometry.getAttribute('color') : null;
  let finish;
  if (pbr) {
    if (!geometry.boundingBox) geometry.computeBoundingBox();
    geometry.boundingBox.getCenter(worldPosition).applyMatrix4(matrix);
    normalMatrix.getNormalMatrix(matrix);
    finish = {
      name: material.name,
      doubleSided: material.side === THREE.DoubleSide,
      alphaMode: material.transparent ? 'BLEND' : material.alphaTest > 0 ? 'MASK' : 'OPAQUE',
      ...(material.alphaTest > 0 && !material.transparent ? {alphaCutoff: material.alphaTest} : {}),
      pbrMetallicRoughness: {
        metallicFactor: material.metalness, roughnessFactor: material.roughness,
        baseColorFactor: [...color.toArray(), material.opacity],
      },
    };
    const emissive = material.emissive.toArray().map(value => value * material.emissiveIntensity);
    const intensity = Math.max(1, ...emissive);
    if (emissive.some(value => value > 0)) finish.emissiveFactor = emissive.map(value => value / intensity);
    if (intensity > 1) finish.extensions = {KHR_materials_emissive_strength: {emissiveStrength: intensity}};
  }
  const tile = [Math.floor(worldPosition.x / 800), Math.floor(worldPosition.y / 800)].join(':');
  const key = pbr ? [tile, !!vertexColor, JSON.stringify(finish)].join('/') : [tile, color.getHexString(), luminous].join('/');
  if (!groups.has(key)) groups.set(key, {color: color.toArray(), positions: [], normals: [], colors: [], luminous, finish});
  const {positions, normals, colors} = groups.get(key);
  const source = geometry.getAttribute('position');
  for (let k = 0; k < (geometry.index?.count ?? source.count); k++) {
    const index = geometry.index ? geometry.index.getX(k) : k;
    point.fromBufferAttribute(source, index).applyMatrix4(matrix);
    // Convert the surveyed east/north/up axes to glTF east/up/south.
    positions.push(point.x, point.z, -point.y);
    if (pbr) {
      normal.fromBufferAttribute(normalAttribute, index).applyNormalMatrix(normalMatrix);
      normals.push(normal.x, normal.z, -normal.y);
    }
    if (vertexColor) colors.push(vertexColor.getX(index), vertexColor.getY(index), vertexColor.getZ(index));
  }
}

function appendStation(node) {
  const source = node.geometry;
  const glazing = node.material.userData.alpineStationSurface === 'glazing';
  const {position, normal, color, stationFinish} = source.attributes;
  const faces = new Map();
  const vertex = (attribute, k) => [attribute.getX(k), attribute.getY(k), attribute.getZ(k)];
  const index = source.index;
  for (let offset = 0; offset < (index?.count ?? position.count); offset += 3) {
    const first = index ? index.getX(offset) : offset;
    const finish = stationFinish.getX(first);
    const [r, , b] = vertex(color, first);
    const key = glazing ? (finish < .01 ? 'dark' : (r-b>.18?'warm':'cool')+(finish>.55?' lit':' low'))
      : finish > 1.5 ? 'alloy' : 'cladding';
    if (!faces.has(key)) faces.set(key, {position:[], normal:[], color:[], emission:[0,0,0]});
    const batch = faces.get(key);
    for (let i = offset; i < offset + 3; i++) {
      const k = index ? index.getX(i) : i;
      batch.position.push(...vertex(position,k));
      batch.normal.push(...vertex(normal,k));
      const tint = vertex(color,k);
      batch.color.push(...(glazing ? tint.map(v => .83 + .17*v) : tint));
      if (glazing) tint.forEach((v,i) => { batch.emission[i] += v * finish * 1.13; });
    }
  }
  for (const [key, {emission, ...attributes}] of faces) {
    const geometry = new THREE.BufferGeometry();
    for (const [name, values] of Object.entries(attributes)) {
      geometry.setAttribute(name, new THREE.Float32BufferAttribute(values,3));
    }
    const material = node.material.clone();
    material.name = 'East Ridge station ' + key;
    if (glazing) {
      material.color.setRGB(.063,.101,.145);
      material.emissive.setRGB(...emission.map(v => v / geometry.attributes.position.count));
    } else {
      material.roughness = key === 'alloy' ? .47 : .86;
      material.metalness = key === 'alloy' ? .36 : .025;
    }
    append(geometry, node.matrixWorld, material.color, false, material);
  }
}

function appendWire(a, b, color, radius) {
  const delta = b.clone().sub(a);
  if (delta.lengthSq() < 0.0001) return;
  const rotation = new THREE.Quaternion().setFromUnitVectors(up, delta.clone().normalize());
  transform.compose(a.clone().lerp(b, 0.5), rotation, new THREE.Vector3(radius, delta.length(), radius));
  append(wireGeometry, transform, color);
}

let lamps = 0;
const local = new THREE.Matrix4();
root.traverse(node => {
  if (node.isMesh) {
    if (node.material.userData.alpineStationSurface) {
      appendStation(node);
    } else if (node.isInstancedMesh) {
      for (let i = 0; i < node.count; i++) {
        node.getMatrixAt(i, local);
        append(node.geometry, transform.multiplyMatrices(node.matrixWorld, local), node.material.color);
      }
    } else {
      append(node.geometry, node.matrixWorld, node.material.color);
    }
  } else if (node.isPoints) {
    const positions = node.geometry.getAttribute('position');
    const colors = node.geometry.getAttribute('lampColor');
    if (!colors) return;
    for (let i = 0; i < positions.count; i++) {
      const location = new THREE.Vector3().fromBufferAttribute(positions, i).applyMatrix4(node.matrixWorld);
      const color = new THREE.Color(colors.getX(i), colors.getY(i), colors.getZ(i));
      append(lightGeometry, transform.makeTranslation(location.x, location.y, location.z), color, true);
      lamps++;
    }
  } else if (node.isLine) {
    const positions = node.geometry.getAttribute('position');
    const step = node.isLineSegments ? 2 : 1;
    const radius = node.isLineSegments ? 0.37 : 0.19;
    const write = (i, j) => appendWire(
      new THREE.Vector3().fromBufferAttribute(positions, i).applyMatrix4(node.matrixWorld),
      new THREE.Vector3().fromBufferAttribute(positions, j).applyMatrix4(node.matrixWorld),
      node.material.color, radius);
    for (let i = 0; i + 1 < positions.count; i += step) write(i, i + 1);
    if (node.isLineLoop) write(positions.count - 1, 0);
  }
});

const chunks = [];
const model = {
  asset: {version: '2.0', generator: 'VTX original Road alpine survey'},
  extensionsUsed: ['KHR_materials_unlit'], scene: 0, scenes: [{nodes: []}],
  nodes: [], meshes: [], materials: [], accessors: [], bufferViews: [], buffers: [],
};
let offset = 0;
let triangleCount = 0;
function accessVec3(values, withBounds = false) {
  const data = Buffer.alloc(values.length * 4);
  const min = [Infinity, Infinity, Infinity], max = [-Infinity, -Infinity, -Infinity];
  values.forEach((value, i) => {
    if (withBounds) {
      const axis = i % 3;
      min[axis] = Math.min(min[axis], value);
      max[axis] = Math.max(max[axis], value);
    }
    data.writeFloatLE(value, i * 4);
  });
  const index = model.accessors.length;
  model.bufferViews.push({buffer: 0, byteOffset: offset, byteLength: data.length, target: 34962});
  model.accessors.push({bufferView: index, componentType: 5126, count: values.length / 3, type: 'VEC3',
    ...(withBounds ? {min, max} : {}),
  });
  offset += data.length;
  chunks.push(data);
  return index;
}
for (const {positions, normals, colors, color, luminous, finish} of groups.values()) {
  const index = model.nodes.length;
  const attributes = {POSITION: accessVec3(positions, true)};
  if (normals.length) attributes.NORMAL = accessVec3(normals);
  if (colors.length) attributes.COLOR_0 = accessVec3(colors);
  if (finish?.extensions?.KHR_materials_emissive_strength && !model.extensionsUsed.includes('KHR_materials_emissive_strength')) {
    model.extensionsUsed.push('KHR_materials_emissive_strength');
  }
  model.materials.push(finish ?? {
    doubleSided: true,
    pbrMetallicRoughness: {metallicFactor: 0, roughnessFactor: 1, baseColorFactor: [...color, 1]},
    extensions: {KHR_materials_unlit: {}},
    ...(luminous ? {name: 'Surveyed piste lights', emissiveFactor: color} : {}),
  });
  model.meshes.push({primitives: [{attributes, material: index, mode: 4}]});
  model.nodes.push({mesh: index});
  model.scenes[0].nodes.push(index);
  triangleCount += positions.length / 9;
}
model.buffers.push({byteLength: offset});
const json = Buffer.from(JSON.stringify(model));
const jsonPad = Buffer.alloc((4 - json.length % 4) % 4, 0x20);
const headers = Buffer.alloc(28);
headers.writeUInt32LE(0x46546c67, 0);
headers.writeUInt32LE(2, 4);
headers.writeUInt32LE(28 + json.length + jsonPad.length + offset, 8);
headers.writeUInt32LE(json.length + jsonPad.length, 12);
headers.writeUInt32LE(0x4e4f534a, 16);
headers.writeUInt32LE(offset, 20);
headers.writeUInt32LE(0x004e4942, 24);

mkdirSync(outputPath, {recursive: true});
writeFileSync(join(outputPath, 'east-ridge-survey.glb'),
  Buffer.concat([headers.subarray(0, 20), json, jsonPad, headers.subarray(20), ...chunks]));

// TGA keeps the original four linear data channels, including track coverage in alpha.
const {width, height, data} = resort.texture.image;
const tga = Buffer.alloc(18 + data.length);
tga[2] = 2;
tga.writeUInt16LE(width, 12);
tga.writeUInt16LE(height, 14);
tga[16] = 32;
tga[17] = 0x28;
for (let i = 0; i < data.length; i += 4) {
  tga[18 + i] = data[i + 2];
  tga[19 + i] = data[i + 1];
  tga[20 + i] = data[i];
  tga[21 + i] = data[i + 3];
}
writeFileSync(join(outputPath, 'east-ridge-ground.tga'), tga);
process.stdout.write(JSON.stringify({
  bounds: resort.bounds, zones: resort.zones, routes: resort.routes, salvage: resort.salvage,
  lamps, batches: groups.size, triangles: triangleCount, textureSize: [width, height],
}, null, 2) + '\n');
