import * as THREE from 'three';
import {addMeridianParkObjects} from './meridian-park-objects.js';
import {leafyCluster} from './parallax-court.js';

const gardens = [
  {id:'Northlight wind exhibit',kind:'ring',xy:[-884,3276],heading_deg:91.7,
    max_radius_m:4.9,max_height_m:9.3,edge:[-865.5,3275.5],radius:11.5,phase:.6},
  {id:'Civic Aviator garden',kind:'aviator',xy:[-900,3550],heading_deg:81.8,
    max_radius_m:2.6,max_height_m:6.5,edge:[-885,3552.2],radius:8.6,phase:1.6},
];

export function buildNorthMewsGardens(group, ground, uniforms, common, optics) {
  const root = new THREE.Group();
  root.name = 'North Mews exhibition gardens';
  const triangles = [], shrubs = [];
  const vertex = (x, y, planting = 0) => ({x,y,a:[planting]});
  const sides = 36, turn = Math.PI * 2;

  for (const {xy:[x,y],edge:[ex,ey],radius,phase} of gardens) {
    const inward = Math.atan2(y-ey,x-ex);
    const towardsRoad = inward + Math.PI;
    function oval(i, border, surface) {
      const a = i * turn / sides;
      const r = radius + .67 * Math.sin(3 * a + phase) + .36 * Math.sin(5 * a) - border;
      return vertex(x + r * Math.cos(a), y + .83 * r * Math.sin(a), surface);
    }

    for (let i = 0; i < sides; i++) {
      triangles.push([vertex(x,y),oval(i,1.65,0),oval(i+1,1.65,0)]);
      const a = i * turn / sides;
      if (Math.cos(a-towardsRoad) > .87) continue;
      const [a0,b0,a1,b1] = [oval(i,0,1),oval(i+1,0,1),oval(i,1.65,1),oval(i+1,1.65,1)];
      triangles.push([a1,a0,b0],[a1,b0,b1]);
      if (i % 2 === 0) shrubs.push(oval(i,.70,1));
    }

    const end = new THREE.Vector2(x + Math.cos(towardsRoad) * radius * .59,
      y + Math.sin(towardsRoad) * radius * .59);
    const start = new THREE.Vector2(ex, ey);
    const bend = start.clone().lerp(end, .50).add(new THREE.Vector2(-Math.sin(inward), Math.cos(inward)).multiplyScalar(1.8));
    const path = new THREE.QuadraticBezierCurve(start, bend, end);
    let previous;
    for (let i = 0; i <= 14; i++) {
      const t = i / 14, point = path.getPoint(t), heading = path.getTangent(t);
      const halfWidth = 1.15 + t * t * .73;
      const pair = [-1,1].map(side => vertex(point.x-side*heading.y*halfWidth,point.y+side*heading.x*halfWidth));
      if(previous) triangles.push([previous[0],pair[0],previous[1]],[previous[1],pair[0],pair[1]]);
      previous = pair;
    }
  }

  const draped = ground.drapeTriangles(triangles,{offset:.031});
  const paving = new THREE.BufferGeometry();
  for (const [name, data, stride] of [['position',draped.pos,3],['normal',draped.nor,3],['planted',draped.att,1]]) {
    paving.setAttribute(name,new THREE.Float32BufferAttribute(data,stride));
  }
  const surface = new THREE.Mesh(paving,new THREE.ShaderMaterial({uniforms,side:THREE.DoubleSide,
    polygonOffset:true,polygonOffsetFactor:-1.5,polygonOffsetUnits:-2,
    vertexShader:`attribute float planted;varying float bed;varying vec3 p,n;
      void main(){p=position;n=normal;bed=planted;gl_Position=projectionMatrix*modelViewMatrix*vec4(p,1.);}`,
    fragmentShader:common+`uniform sampler2D paving;varying float bed;
      void main(){
        vec2 uv=mat2(.86,.51,-.51,.86)*p.xy;
        float grit=texture2D(paving,uv/3.6).r;
        float worn=texture2D(paving,uv/9.2+.42).g;
        vec2 seam=abs(fract(uv/vec2(1.27,.81)+vec2(.5,fract(floor(uv.x/1.27)*.5)))-.5);
        float joints=(1.-smoothstep(.012,.036,min(seam.x,seam.y)))*(1.-smoothstep(.03,.36,length(fwidth(uv))));
        vec3 stone=mix(vec3(.137,.122,.107),vec3(.27,.246,.213),worn)*(.76+.65*grit)*(1.-.20*joints);
        vec3 soil=mix(vec3(.038,.052,.031),vec3(.08,.091,.051),worn)*(.75+.55*grit);
        vec3 color=mix(stone,soil,bed)*mix(vec3(.94,.97,1.),vec3(.61,.55,.52),night);
        gl_FragColor=vec4(haze(color),1.);
        #include <colorspace_fragment>
      }`}));
  surface.name = 'Curved stone walks and planted beds';
  root.add(surface);

  const shrubsMesh = new THREE.InstancedMesh(leafyCluster(),new THREE.MeshStandardMaterial({
    color:'#77845e',vertexColors:true,roughness:.94,side:THREE.DoubleSide}),shrubs.length);
  shrubsMesh.name = 'Garden low shrubs';
  const pose = new THREE.Object3D(), tint = new THREE.Color();
  for (const [i,{x,y}] of shrubs.entries()) {
    const variation = .5 + .5 * Math.sin(i * 9.157);
    pose.position.set(x,y,ground.heightAt(x,y)+.17);
    pose.rotation.z=i*1.71;
    pose.scale.set(.60+.42*variation,.56+.37*variation,.47+.38*variation);
    pose.updateMatrix();
    shrubsMesh.setMatrixAt(i,pose.matrix);
    shrubsMesh.setColorAt(i,tint.setRGB(.76+.24*variation,.83+.17*variation,.77+.13*variation));
  }
  shrubsMesh.computeBoundingSphere();
  root.add(shrubsMesh);
  const exhibits=addMeridianParkObjects(root,gardens,ground,uniforms);
  group.add(root);
  return {update(mode) {
    const probe=optics?.reflectionForMode(mode);
    if(probe)exhibits.setReflection(probe);
  }};
}
