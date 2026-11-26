import * as THREE from 'three';
import {mergeGeometries} from 'three/addons/BufferGeometryUtils.js';
import aviatorParts from './meridian-aviator-geometry.js';

const tau = 2 * Math.PI;

const metal = (color, metalness, roughness, extras = {}) =>
  new THREE.MeshStandardMaterial({color, metalness, roughness, ...extras});

const lamp = (color, strength) =>
  new THREE.MeshBasicMaterial({color: new THREE.Color(color).multiplyScalar(strength), toneMapped: false});

const makeFinish = () => ({
  stone: metal('#77736a', .06, .79),
  foundation: metal('#242626', .18, .78),
  housing: metal('#39464e', .67, .39),
  band: metal('#a29483', .63, .34),
  internal: metal('#232e35', .45, .63),
  blades: metal('#798489', .55, .31),
  brass: metal('#875b34', .56, .43),
  warm: lamp('#ffb866', 1.32),
  cyan: lamp('#6bdadd', 1.22),
  darkbronze: metal('#473c33', .45, .55),
  bronze: metal('#79604b', .49, .51),
  brightbronze: metal('#ad875e', .57, .38),
  patina: metal('#55736a', .43, .58),
  leather: metal('#5b5145', .27, .60),
  visor: metal('#3d5a5d', .57, .28),
  gold: metal('#a5844f', .61, .44),
});

function addBatch(batches, key, geometry) {
  geometry.deleteAttribute('uv');
  if (geometry.index) {
    const indexed = geometry;
    geometry = indexed.toNonIndexed();
    indexed.dispose();
  }
  if (!batches.has(key)) batches.set(key, []);
  batches.get(key).push(geometry);
}

function finishBatches(batches) {
  return Array.from(batches, ([key, parts]) => {
    const geometry = parts.length === 1 ? parts[0] : mergeGeometries(parts);
    if (parts.length > 1) parts.forEach(part => part.dispose());
    return {key, geometry};
  });
}

function platform(batches, scale, depthRatio) {
  function disk(key, top, bottom, rise, z) {
    addBatch(batches, key, new THREE.CylinderGeometry(top, bottom, rise, 64)
      .rotateX(Math.PI / 2).scale(scale, scale * depthRatio, 1).translate(0, 0, z));
  }
  // The tapered foundation partly embeds in the terrain. The bronze reveal sits above it.
  disk('foundation', .99, 1.04, .44, -.17);
  disk('stone', .87, .995, .42, .22);
  disk('brass', .862, .873, .039, .421);
  disk('stone', .79, .858, .125, .492);
}

function fanBlade() {
  const geometry = new THREE.BufferGeometry();
  const positions = [], indices = [];
  const stations = 14, edges = 4;
  for (let i = 0; i <= stations; i++) {
    const fraction = i / stations, radius = .61 + 1.99 * fraction;
    const twist = .4 * fraction - .69 * fraction * fraction;
    const chord = .29 + .48 * Math.sin(Math.PI * (.13 + .77 * fraction));
    const thick = .052 - .021 * fraction;
    // Two cambered faces joined at their edges. The chord sweeps backwards along the span.
    for (const [across, side] of [[-.5, -1], [.5, -1], [.5, 1], [-.5, 1]]) {
      const angle = twist + across * chord / radius;
      const y = -.37 + .31 * fraction + across * chord * (.78 - .46 * fraction) + side * thick;
      positions.push(radius * Math.cos(angle), y, radius * Math.sin(angle));
    }
    if (i === 0) continue;
    const previous = (i - 1) * edges, current = i * edges;
    for (let edge = 0; edge < edges; edge++) {
      const next = (edge + 1) % edges;
      indices.push(previous + edge, current + edge, previous + next,
        previous + next, current + edge, current + next);
    }
  }
  const tip = stations * edges;
  indices.push(0, 1, 2, 0, 2, 3, tip, tip + 2, tip + 1, tip, tip + 3, tip + 2);
  geometry.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
  geometry.setIndex(indices);
  geometry.computeVertexNormals();
  return geometry;
}

function turbine() {
  const batches = new Map(), hubHeight = 4.87;
  platform(batches, 4.62, .64);
  const lathe = (key, profile, segments = 76) => {
    addBatch(batches, key, new THREE.LatheGeometry(profile.map(p => new THREE.Vector2(...p)), segments)
      .translate(0, 0, hubHeight));
  };
  const torus = (key, radius, cross, y, start = 0, arc = tau) => {
    addBatch(batches, key, new THREE.TorusGeometry(radius, cross, 8,
      Math.max(8, Math.ceil(arc / tau * 72)), arc)
      .rotateZ(start).rotateX(Math.PI / 2).translate(0, y, hubHeight));
  };
  // One thick flared cowl, with rolled outer lips and a deep, guarded intake.
  lathe('housing', [[4.03,-1.59],[4.16,-1.51],[4.30,-1.18],[4.34,-.71],[4.33,.56],
    [4.20,1.1],[3.94,1.44],[3.57,1.47],[3.18,1.19],[2.76,.63],[2.74,.06],
    [2.87,-.62],[3.22,-1.2],[3.63,-1.54],[4.03,-1.59]]);
  lathe('internal', [[3.56,-1.52],[3.26,-1.24],[2.94,-.73],[2.72,.04],[2.73,.82],
    [2.62,.86],[2.6,.04],[2.82,-.79],[3.13,-1.32],[3.49,-1.54]]);
  addBatch(batches, 'internal', new THREE.CylinderGeometry(2.71, 2.71, .16, 76)
    .translate(0, .88, hubHeight));
  lathe('band', [[.008,-.88],[.35,-.83],[.59,-.66],[.78,-.42],[.87,-.16],[.83,.32]]);
  addBatch(batches, 'band', new THREE.CircleGeometry(.055, 24)
    .rotateX(Math.PI / 2).translate(0, -.888, hubHeight));
  for (const [radius, cross, y] of [[4.045,.068,-1.60],[4.277,.069,-.96],[4.303,.036,.48],
    [4.17,.052,1.18],[3.492,.059,-1.51],[3.051,.038,-.98],[2.83,.035,-.47],[.775,.052,-.44]]) {
    torus('band', radius, cross, y);
  }
  torus('brass', 3.76, .046, -1.587);
  torus('internal', 4.021, .085, 1.36);
  const blade = fanBlade();
  for (let i = 0; i < 9; i++) {
    addBatch(batches, i % 3 === 0 ? 'band' : 'blades',
      blade.clone().rotateY(tau * i / 9).translate(0, 0, hubHeight));
  }
  blade.dispose();

  // Angular support shoes are stainless ribs on a low ellipsoid foundation.
  for (const side of [-1, 1]) {
    addBatch(batches, 'housing', new THREE.CylinderGeometry(.48, .89, 2.52, 20)
      .rotateZ(-side * .27).rotateX(Math.PI / 2).translate(side * 3.42, .21, 1.51));
    addBatch(batches, 'band', new THREE.CylinderGeometry(.61, .72, .28, 24)
      .rotateX(Math.PI / 2).translate(side * 3.54, .21, .67));
    addBatch(batches, 'warm', new THREE.SphereGeometry(.115, 12, 8).translate(side * 3.27, -1.29, .72));
  }
  for (let i = 0; i < 12; i++) {
    const a = i * tau / 12;
    torus('warm', 3.77, .033, -1.633, a + .10, .11);
    const plate = new THREE.BoxGeometry(.22, .070, .30)
      .translate(3.94, -1.581, 0).rotateY(-a).translate(0, 0, hubHeight);
    addBatch(batches, 'internal', plate);
  }
  for (const start of [1.31, 1.55, 1.79]) torus('cyan', 3.942, .033, -1.628, start, .103);
  return finishBatches(batches);
}

function historicAviator() {
  const batches = new Map();
  platform(batches, 2.38, .77);
  for (const [key, part] of Object.entries(aviatorParts)) {
    const geometry = new THREE.BufferGeometry();
    geometry.setAttribute('position', new THREE.Float32BufferAttribute(part.positions, 3));
    geometry.setIndex(part.indices);
    geometry.computeVertexNormals();
    addBatch(batches, key, geometry.scale(.136, .136, .136).translate(0, 0, .551));
  }
  for (const x of [-1.34, 1.34]) {
    addBatch(batches, 'brass', new THREE.CylinderGeometry(.19, .29, .36, 16)
      .rotateX(Math.PI / 2).translate(x, -1.12, .47));
    addBatch(batches, 'warm', new THREE.SphereGeometry(.12, 12, 8).translate(x, -1.12, .68));
  }
  return finishBatches(batches);
}

function measure(parts) {
  let radius = 0, height = 0, triangles = 0;
  for (const {geometry} of parts) {
    const position = geometry.getAttribute('position');
    triangles += position.count / 3;
    for (let i = 0; i < position.count; i++) {
      radius = Math.max(radius, Math.hypot(position.getX(i), position.getY(i)));
      height = Math.max(height, position.getZ(i));
    }
  }
  return {radius, height, triangles};
}

const builders = {ring: turbine, aviator: historicAviator};
const names = {ring: 'Meridian wind turbine exhibit', aviator: 'Restored Civic Aviator'};

export function addMeridianParkObjects(group, sites, ground, uniforms) {
  const objects = new THREE.Group(), placements = [], prototypes = new Map();
  const finish = makeFinish();
  objects.name = 'North Mews park exhibits';
  for (const site of sites) {
    const {kind, xy, heading_deg: heading, max_radius_m: maxRadius, max_height_m: maxHeight} = site;
    if (!Object.hasOwn(builders, kind) || !Array.isArray(xy) || xy.length !== 2 ||
        ![...xy, heading, maxRadius, maxHeight].every(Number.isFinite) || maxRadius <= 0 || maxHeight <= 0) {
      throw new Error('Invalid North Mews exhibit site');
    }
    if (!prototypes.has(kind)) {
      const parts = builders[kind]();
      prototypes.set(kind, {parts, ...measure(parts)});
    }
    const prototype = prototypes.get(kind);
    const scale = Math.min(1, maxRadius / prototype.radius, maxHeight / prototype.height);
    const z = typeof ground === 'function' ? ground(...xy) : ground.heightAt(...xy);
    if (!Number.isFinite(z)) throw new Error('North Mews exhibit has no surveyed ground height');
    const node = new THREE.Group();
    node.name = site.id ?? names[kind];
    node.position.set(...xy, z);
    // Both local designs look toward -Y. Heading is compass degrees, with north at zero.
    node.rotation.z = Math.PI - THREE.MathUtils.degToRad(heading);
    node.scale.setScalar(scale);
    for (const {key, geometry} of prototype.parts) {
      const mesh = new THREE.Mesh(geometry, finish[key]);
      mesh.name = names[kind] + ' ' + key;
      mesh.receiveShadow = key !== 'warm' && key !== 'cyan';
      node.add(mesh);
    }
    objects.add(node);
    placements.push({id: node.name, kind, xy: [...xy], heading_deg: heading, ground_m: z,
      radius_m: prototype.radius * scale, height_m: prototype.height * scale,
      triangles: prototype.triangles, draw_calls: prototype.parts.length});
  }
  if (placements.length) group.add(objects);
  const reflective = Object.values(finish).filter(material=>material.isMeshStandardMaterial&&material.metalness>.15);
  return {objects, placements,setReflection(probe) {
    for(const material of reflective){
      if(material.envMap===probe)continue;
      material.envMap=probe;
      material.envMapIntensity=1.2;
      material.needsUpdate=true;
    }
  }};
}
