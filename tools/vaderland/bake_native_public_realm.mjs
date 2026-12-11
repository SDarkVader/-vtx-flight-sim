import {readFileSync, writeFileSync} from 'node:fs';
import * as THREE from 'three';
import {createGround} from '../../public/vtx-env/ground.js';
import {buildIrisForecourt} from '../../public/vtx-env/vaderland/iris-forecourt.js';
import {buildMeridianPublicRealm} from '../../public/vtx-env/vaderland/meridian-public-realm.js';
import {MARKET_FOOTWAY_WORLD_PINS} from '../../public/vtx-env/vaderland/market-footway-survey.js';

const args=process.argv.slice(2).filter(arg=>arg!=='--check');
if(args.length<1)throw Error('Pass the original or Playgrounds serialized world');
const sourceWorlds=args.map(path=>JSON.parse(readFileSync(path,'utf8')));
const encode=values=>Buffer.from(Float32Array.from(values).buffer).toString('base64');
const convert=arr=>{
  const points=[];
  for(let i=0;i<arr.length;i+=3)points.push(arr[i],arr[i+2],-arr[i+1]);
  return encode(points);
};
const toGodot=new THREE.Matrix4().makeRotationX(-Math.PI/2);
const toSource=toGodot.clone().invert();
function generate(world){
  if(MARKET_FOOTWAY_WORLD_PINS[world.id]!==world.displayed_world_sha256)throw Error('Unreviewed realm terrain');
  const group=new THREE.Group();
  buildMeridianPublicRealm(group,createGround(world,null),{},'');
  const iris=new THREE.Group();
  iris.name='Iris forecourt planter caps';
  buildIrisForecourt(iris,world,{},'');
  if(iris.children.length===2){
    const caps=iris.children[0].geometry;
    caps.computeVertexNormals();
    const surface=new Float32Array(caps.attributes.position.count*2);
    for(let i=0;i<surface.length;i+=2)surface[i]=1;
    caps.setAttribute('finish',new THREE.Float32BufferAttribute(surface,2));
    group.add(iris);
  }
  const sites=[];
  const matrix=new THREE.Matrix4(), color=new THREE.Color();
  let leaf;
  for(const root of group.children){
    const [ground, plants]=root.children;
    leaf??=plants.geometry;
    const {position,normal,finish}=ground.geometry.attributes;
    const objects=[];
    for(let i=0;i<plants.count;i++){
      plants.getMatrixAt(i,matrix);
      matrix.premultiply(toGodot).multiply(toSource);
      plants.getColorAt(i,color);
      const m=matrix.elements;
      objects.push(m[0],m[4],m[8],m[12],m[1],m[5],m[9],m[13],m[2],m[6],m[10],m[14],color.r,color.g,color.b,1);
    }
    sites.push({name:root.name,meadow:ground.name.startsWith('Gravel'),...(root===iris?{planter:true}:{}),position:convert(position.array),
      normals:convert(normal.array),uv:encode(finish.array),foliage:encode(objects)});
  }
  return {sites,leaf:{position:convert(leaf.attributes.position.array),normal:convert(leaf.attributes.normal.array),
    color:encode(leaf.attributes.color.array)}};
}
const payload=generate(sourceWorlds[0]);
for(const world of sourceWorlds.slice(1)){
  if(JSON.stringify(generate(world))!==JSON.stringify(payload))throw Error('The two native realm surveys differ');
}
const file=new URL('../../native/world/meridian_public_realm_data.gd',import.meta.url);
const emit=(name,value)=>'const '+name+' = '+JSON.stringify(value,null,2)+'\n';
const output='# Generated from the authored Meridian Public Realm by tools/vaderland/bake_native_public_realm.mjs.\n'
  +'extends RefCounted\n\n'+emit('LEAF',payload.leaf)+'\n'+emit('SITES',payload.sites);
if(process.argv.includes('--check')){
  if(readFileSync(file,'utf8').replaceAll('\r\n','\n')!==output)throw Error('Native realm survey is out of date');
}else{
  writeFileSync(file,output);
}
