// Bake the authored browser exhibit into surveyed glTF coordinates. The Node
// loader resolves Three.js to the version already shipped by VTX.
import {readFileSync, writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import * as THREE from 'three';
import {buildTerminalConcoursePreview} from '../../public/vtx-env/vaderland/terminal-concourse.js';

const [worldPath, outputPath] = process.argv.slice(2);
if (!worldPath || !outputPath) throw Error('Expected a pinned world JSON and an output GLB');

// Native uses the same plaque plane and draws its lettering with Label3D.
const makeLabel = () => ({fillRect() {}, fillText() {}});
globalThis.document = {createElement(name) {
  if (name !== 'canvas') throw Error('Only the exhibit lettering uses a canvas');
  return {getContext: makeLabel};
}};
const world = JSON.parse(readFileSync(worldPath, 'utf8'));
const parent = new THREE.Group();
const root = buildTerminalConcoursePreview(parent, world, {}, '');
if (!root) throw Error('Unrecognised terminal world and exhibit location');
parent.updateMatrixWorld(true);

const finish = {
  'Flush stone exhibit inlay': ['Inlay', [.085,.094,.103,1], .19, .27],
  'Meridian armillary stone': ['Stone', [.052,.063,.069,1], .16, .66],
  'Meridian armillary steel': ['Steel', [.111,.138,.171,1], .65, .37],
  'Meridian armillary bronze': ['Bronze', [.315,.166,.066,1], .79, .34],
  'Meridian armillary brass': ['Brass', [.47,.292,.092,1], .82, .26],
  'Meridian armillary light': ['Light', [.96,.47,.145,1], .0, .39, [1,.46,.13]],
  'Meridian armillary glass': ['Glass', [.035,.079,.091,.28], .12, .23],
  'Armillary legend': ['Legend', [.028,.041,.053,1], .04, .55],
};

const gltf = {
  asset:{version:'2.0',generator:'VTX native conversion of original armillary terminal-concourse.js'},
  scene:0,scenes:[{nodes:[]}],nodes:[],meshes:[],materials:[],buffers:[{}],bufferViews:[],accessors:[],
  extras:{world_scope:'two surveyed terminal world pins',solar_frame:'east/up/south'},
};
const binary = [];
let byteLength = 0;
const addBuffer = (array, type, count, componentType, target, bounds) => {
  const bytes = Buffer.from(array.buffer, array.byteOffset, array.byteLength);
  const bufferView = gltf.bufferViews.length;
  gltf.bufferViews.push({buffer:0, byteOffset:byteLength, byteLength:bytes.length, target});
  byteLength += bytes.length;
  binary.push(bytes);
  const id = gltf.accessors.length;
  gltf.accessors.push({bufferView,componentType,count,type,...bounds});
  return id;
};
const point = new THREE.Vector3(), normal = new THREE.Vector3(), rotation = new THREE.Matrix3();
let triangleCount = 0;
for (const mesh of root.children) {
  const [name,baseColorFactor,metallicFactor,roughnessFactor,emissiveFactor] = finish[mesh.name];
  const material = {name,doubleSided:true,pbrMetallicRoughness:{baseColorFactor,metallicFactor,roughnessFactor}};
  if (emissiveFactor) material.emissiveFactor=emissiveFactor;
  if (baseColorFactor[3]<1) material.alphaMode='BLEND';
  gltf.materials.push(material);
  const position = mesh.geometry.getAttribute('position');
  const orientation = mesh.geometry.getAttribute('normal');
  const index = mesh.geometry.index;
  const vectors = [], normals = [], indices = [];
  const cache = new Map();
  const min = [Infinity,Infinity,Infinity], max = [-Infinity,-Infinity,-Infinity];
  rotation.getNormalMatrix(mesh.matrixWorld);
  for (let i = 0; i < (index?.count ?? position.count); i++) {
    const k = index ? index.getX(i) : i;
    point.fromBufferAttribute(position, k).applyMatrix4(mesh.matrixWorld);
    normal.fromBufferAttribute(orientation, k).applyNormalMatrix(rotation);
    const xyz = [point.x,point.z,-point.y].map(Math.fround);
    const n = [normal.x,normal.z,-normal.y].map(Math.fround);
    const key = xyz.concat(n).join(',');
    if (!cache.has(key)) {
      cache.set(key,vectors.length/3);
      vectors.push(...xyz);
      normals.push(...n);
      xyz.forEach((v,c)=>{min[c]=Math.min(min[c],v);max[c]=Math.max(max[c],v);});
    }
    indices.push(cache.get(key));
  }
  const length = vectors.length/3;
  const attributes = {
    POSITION:addBuffer(Float32Array.from(vectors),'VEC3',length,5126,34962,{min,max}),
    NORMAL:addBuffer(Float32Array.from(normals),'VEC3',length,5126,34962),
  };
  const indexAccessor = addBuffer(Uint32Array.from(indices),'SCALAR',indices.length,5125,34963);
  triangleCount += indices.length/3;
  const object = gltf.nodes.length;
  gltf.meshes.push({name,primitives:[{attributes,indices:indexAccessor,material:object}]});
  gltf.nodes.push({name,mesh:object,extras:{authoring:'terminal-concourse.js',role:'visual exhibit'}});
  gltf.scenes[0].nodes.push(object);
}
gltf.buffers[0].byteLength = byteLength;
const json = Buffer.from(JSON.stringify(gltf));
const padded = Buffer.alloc((json.length+3)&~3,0x20);
json.copy(padded);
const header = Buffer.alloc(20), chunk = Buffer.alloc(8);
header.write('glTF');
header.writeUInt32LE(2,4);
header.writeUInt32LE(28+padded.length+byteLength,8);
header.writeUInt32LE(padded.length,12);
header.write('JSON',16);
chunk.writeUInt32LE(byteLength);
chunk.write('BIN\0',4);
const glb = Buffer.concat([header,padded,chunk,...binary]);
writeFileSync(outputPath,glb,{flag:'wx'});
console.log(JSON.stringify({triangles:triangleCount,materials:gltf.materials.length,
  sha256:createHash('sha256').update(glb).digest('hex')}));
