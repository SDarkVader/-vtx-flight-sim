import * as THREE from 'three';
import {ALPINE_LIFTS,ALPINE_ROUTES,distanceToTrail} from './alpine-layout.js';
import {hash2} from './city-density.js';
import {meridianStreets} from './meridian-streets.js';

const CELL = 128, CHUNK = 384;
const MAX_TREES = 1500, MAX_ROCKS = 340;
const ROADSIDE_GAP = 12;

function spatialIndex() {
  const cells = new Map();
  const key = (i,j) => `${i},${j}`;
  return {
    add([x0,y0,x1,y1],value) {
      for (let i=Math.floor(x0/CELL); i<=Math.floor(x1/CELL); i++) {
        for (let j=Math.floor(y0/CELL); j<=Math.floor(y1/CELL); j++) {
          const cell=key(i,j);
          if (!cells.has(cell)) cells.set(cell,[]);
          cells.get(cell).push(value);
        }
      }
    },
    at(x,y) {return cells.get(key(Math.floor(x/CELL),Math.floor(y/CELL))) ?? [];},
  };
}

function existingClearance(world) {
  const solids=spatialIndex(), ways=spatialIndex();
  for (const {center:[x,y],half:[a,b],crown_radius_m:canopy=0} of world.obstacles) {
    const rx=Math.max(a,canopy)+5, ry=Math.max(b,canopy)+5;
    const bounds=[x-rx,y-ry,x+rx,y+ry];
    solids.add(bounds,bounds);
  }
  const city=world.vaderland;
  const routes=[...new Set([...city.routes,...meridianStreets(world),...(city.streams??[]),
    ...ALPINE_ROUTES.filter(route=>route.kind==='descent'),...ALPINE_LIFTS])];
  for (const route of routes) {
    const radius=(route.width_m??route.width??6)/2+ROADSIDE_GAP;
    for (let i=1; i<route.points.length; i++) {
      const a=route.points[i-1], b=route.points[i];
      ways.add([Math.min(a[0],b[0])-radius,Math.min(a[1],b[1])-radius,
        Math.max(a[0],b[0])+radius,Math.max(a[1],b[1])+radius],{points:[a,b],radius});
    }
  }
  const runway=world.runway;
  const raceBounds=city.cathedral_speedway?.bounds;
  return (x,y) => {
    if (runway && x>runway.x0-850 && x<runway.x1+850 && Math.abs(y-runway.yc)<455) return false;
    if (Array.isArray(raceBounds)&&raceBounds.length===4&&x>raceBounds[0]-18&&y>raceBounds[1]-18&&
        x<raceBounds[2]+18&&y<raceBounds[3]+18) return false;
    if (solids.at(x,y).some(([a,b,c,d])=>x>a&&x<c&&y>b&&y<d)) return false;
    return !ways.at(x,y).some(({points,radius})=>distanceToTrail(x,y,points)<radius);
  };
}

export function planWoodland(world,ground) {
  const clear=existingClearance(world), occupied=spatialIndex();
  const trees=[], rocks=[];
  const water=world.harbour?.waterLevelM??0;
  const [wx0,wy0,wx1,wy1]=world.vaderland.quarter?.bounds_m??[0,0,0,0];
  const hubs=world.obstacles.filter(({role})=>role==='conifer')
    .map(({center:[x,y],half:[,,height]})=>({x,y,height,rank:hash2(x*1.12,y*.94)}))
    .filter(({rank})=>rank<.43).sort((a,b)=>a.rank-b.rank);
  for (const {x:cx,y:cy,height,rank} of hubs) {
    for (let i=0; i<12; i++) {
      const seed=hash2(cx+i*137,cy-i*61);
      const a=i*2.399963+rank*6.283185;
      const spread=11+49*Math.sqrt((i+.4)/12);
      const x=cx+Math.cos(a)*spread, y=cy+Math.sin(a)*spread*(.62+.4*rank);
      if (Math.max(Math.abs(x),Math.abs(y))>world.half_m-10 || !clear(x,y) ||
          (wx0<x&&x<wx1&&wy0<y&&y<wy1)) continue;
      const z=ground.heightAt(x,y), up=ground.normalAt(x,y).z;
      if (z<water+2.6 || z>960 || up<.76) continue;
      const rock=(up<.976 || z<water+12) && seed<.18;
      const target=rock?rocks:trees;
      if (target.length>=(rock?MAX_ROCKS:MAX_TREES)) continue;
      const radius=rock ? 2.7:6.5;
      if (occupied.at(x,y).some(other=>Math.hypot(x-other.x,y-other.y)<Math.max(radius,other.radius))) continue;
      const item={x,y,z,seed,height:rock?.58+1.24*seed:Math.min(13,Math.max(4,height*(.62+seed*1.07)))};
      target.push(item);
      const margin=Math.max(radius,6.5);
      occupied.add([x-margin,y-margin,x+margin,y+margin],{x,y,radius});
    }
  }
  return {trees,rocks};
}

function farConifer() {
  const g=new THREE.ConeGeometry(.5,1,9,1,false).rotateX(Math.PI/2).toNonIndexed();
  const pos=g.attributes.position, colors=new Float32Array(pos.count*3);
  for (let i=0; i<pos.count; i++) {
    const z=pos.getZ(i), tone=z>.33?.91:.53+.19*Math.sin(Math.atan2(pos.getY(i),pos.getX(i))*5);
    pos.setZ(i,z*.91+.035);
    colors.set([tone*.88,tone,tone*.83],i*3);
  }
  g.setAttribute('color',new THREE.BufferAttribute(colors,3));
  g.computeVertexNormals();
  return g;
}

function rockGeometry() {
  const g=new THREE.IcosahedronGeometry(1,1), p=g.attributes.position;
  const positions=new Float32Array(p.count*3), colors=new Float32Array(positions.length);
  for (let i=0;i<p.count;i++) {
    const x=p.getX(i), y=p.getY(i), z=p.getZ(i), k=hash2(x*5+y,z*6-x);
    positions.set([x*(.85+.29*k)+z*.19,y*(.83+.28*k),z*(.57+.16*k)],i*3);
    const tone=.77+.29*k+.11*Math.sin(z*14+x*2);
    colors.set([tone*.94,tone*.98,tone],i*3);
  }
  g.setAttribute('position',new THREE.BufferAttribute(positions,3));
  g.setAttribute('color',new THREE.BufferAttribute(colors,3));
  g.computeVertexNormals();
  return g;
}

export function buildWoodland(group,world,ground,nearConifer) {
  const {trees,rocks}=planWoodland(world,ground), tiles=new Map(), batches=[];
  const root=new THREE.Group();root.name='Woodland margins and scree';group.add(root);
  const low=farConifer(), rockShape=rockGeometry();
  const canopy=new THREE.MeshStandardMaterial({vertexColors:true,roughness:1});
  const stone=new THREE.MeshStandardMaterial({vertexColors:true,roughness:.91});
  const pose=new THREE.Object3D(), tint=new THREE.Color();
  for (const [kind,items] of [['trees',trees],['rocks',rocks]]) {
    for (const item of items) {
      const col=Math.floor(item.x/CHUNK), row=Math.floor(item.y/CHUNK), key=`${col},${row}`;
      if (!tiles.has(key)) tiles.set(key,{x:(col+.5)*CHUNK,y:(row+.5)*CHUNK,trees:[],rocks:[]});
      tiles.get(key)[kind].push(item);
    }
  }
  function instances(geometry,material,items,isRock) {
    if (!items.length) return null;
    const mesh=new THREE.InstancedMesh(geometry,material,items.length);
    for (const [i,{x,y,z,height,seed}] of items.entries()) {
      pose.position.set(x,y,z+height*(isRock?.32:.47));
      pose.rotation.z=seed*6.283185;
      const width=height*(isRock?1.7:.32+seed*.16);
      pose.scale.set(width,width*(.83+.27*seed),height);
      pose.updateMatrix();mesh.setMatrixAt(i,pose.matrix);
      if(isRock)tint.setRGB(.18+.19*seed,.19+.17*seed,.19+.16*seed);
      else tint.setRGB(.088+.105*seed,.113+.116*seed,.067+.105*seed);
      mesh.setColorAt(i,tint);
    }
    mesh.computeBoundingSphere();root.add(mesh);
    return mesh;
  }
  for (const tile of tiles.values()) {
    batches.push({...tile,near:instances(nearConifer,canopy,tile.trees,false),
      far:instances(low,canopy,tile.trees,false),scree:instances(rockShape,stone,tile.rocks,true)});
  }
  const last=new THREE.Vector3(Infinity,Infinity,Infinity);
  return {stats:{trees:trees.length,rocks:rocks.length,tiles:tiles.size},update(camera) {
    if (last.distanceToSquared(camera.position)<225) return;
    last.copy(camera.position);
    const {x,y,z}=camera.position;
    for (const tile of batches) {
      const range=Math.hypot(tile.x-x,tile.y-y,z*.63);
      if(tile.near)tile.near.visible=range<(tile.near.visible?865:720);
      if(tile.far)tile.far.visible=!tile.near.visible && range<3600;
      if(tile.scree)tile.scree.visible=range<1350;
    }
  }};
}

export const valleyGroundMaterial = `
vec3 valleyGround(vec3 base,vec3 substrate,float slope,float macro,float grain,float variation,float town){
  // Drainage and exposed soil break the mid-distance green into irregular field and woodland margins.
  float dryRidge=abs(noise2(p.xy*.0039+vec2(variation*1.7,3.7))-.48);
  float drainage=(1.-smoothstep(.020,.12,dryRidge))*(1.-smoothstep(.10,.22,slope));
  float grassLine=smoothstep(12.,47.,p.z)*(1.-smoothstep(560.,960.,p.z));
  float wood=smoothstep(.37,.75,macro+.18*grain+.08*drainage)*grassLine;
  vec3 moss=mix(vec3(.028,.063,.031),vec3(.095,.123,.053),variation);
  vec3 prairie=mix(vec3(.089,.126,.049),vec3(.20,.191,.083),smoothstep(.20,.70,grain));
  vec3 turf=mix(prairie,moss,wood*.82);
  float earth=smoothstep(.56,.83,variation+.20*slope)*(1.-wood*.45);
  vec3 soil=mix(vec3(.087,.076,.058),vec3(.167,.128,.081),grain);
  turf=mix(turf,soil,earth*.46)*mix(vec3(1.),clamp(substrate*4.6,vec3(.47),vec3(1.55)),.52);
  float meadow=(1.-smoothstep(.085,.36,slope))*(1.-smoothstep(600.,1040.,p.z));
  float protectedField=1.-smoothstep(220.,470.,abs(p.y));
  protectedField*=1.-smoothstep(3950.,4750.,abs(p.x));
  return mix(base,turf,.69*meadow*(1.-town)*(1.-protectedField*.79));
}`;
