import * as THREE from 'three';
import {addMeridianParkObjects} from './meridian-park-objects.js';
import {leafyCluster} from './parallax-court.js';

const gardens = [
  {id:'Northlight wind exhibit',kind:'ring',xy:[-884,3276],heading_deg:91.7,
    max_radius_m:4.9,max_height_m:9.3,edge:[-865.5,3275.5],radius:11.5,phase:.6},
  {id:'Civic Aviator garden',kind:'aviator',xy:[-900,3550],heading_deg:81.8,
    max_radius_m:2.6,max_height_m:6.5,edge:[-885,3552.2],radius:8.6,phase:1.6},
];

const foliageColors = [0x4d633e, 0x788354, 0x3e624f, 0x706b48];
const flowerColors = [0xb87b9f, 0xc28c6b, 0x936b9a, 0xc9ac83];

export function buildNorthMewsGardens(group, ground, uniforms, common, optics) {
  const root = new THREE.Group();
  root.name = 'North Mews exhibition gardens';
  const triangles = [], shrubs = [], flowers = [], siteAxes = [], insetLamps = [];
  const sides = 36, turn = Math.PI * 2;

  for (const [site,{xy:[x,y],edge:[ex,ey],radius,phase}] of gardens.entries()) {
    const vertex = (x, y, planting = 0) => ({x,y,a:[planting,site]});
    const inward = Math.atan2(y-ey,x-ex);
    const towardsRoad = inward + Math.PI;
    siteAxes.push(new THREE.Vector2(Math.cos(towardsRoad),Math.sin(towardsRoad)));
    function oval(i, border, surface) {
      const a = i * turn / sides;
      const r = radius + .67 * Math.sin(3 * a + phase) + .36 * Math.sin(5 * a) - border;
      return vertex(x + r * Math.cos(a), y + .83 * r * Math.sin(a), surface);
    }

    // Two low fittings flank the stone entrance, embedded inside its existing outline.
    for (const offset of [-.83,.83]) {
      const lamp = oval((towardsRoad+offset)*sides/turn,2.02,0);
      insetLamps.push(new THREE.Vector2(lamp.x,lamp.y));
    }

    for (let i = 0; i < sides; i++) {
      triangles.push([vertex(x,y),oval(i,1.65,0),oval(i+1,1.65,0)]);
      const a = i * turn / sides;
      if (Math.cos(a-towardsRoad) > .87) continue;
      const [a0,b0,a1,b1] = [oval(i,0,1),oval(i+1,0,1),oval(i,1.65,1),oval(i+1,1.65,1)];
      triangles.push([a1,a0,b0],[a1,b0,b1]);

      const station = i + .28 + .12 * Math.sin(i * 3.44 + phase);
      if (Math.cos(station*turn/sides-towardsRoad) > .77) continue;
      const variety = (i + 2 * site) % foliageColors.length;
      const spread = .5 + .5 * Math.sin(i * 6.91 + phase);
      const plant = oval(station,.81,1);
      shrubs.push({...plant, angle:i*1.71+phase, tint:foliageColors[variety],
        width:.27+.20*spread, height:variety===2?.43+.18*spread:.21+.20*spread});
      if (variety===0 || variety===3) {
        const bloom = oval(station+.06,.80,1);
        flowers.push({...bloom, angle:i*2.47, tint:flowerColors[(i+site)%flowerColors.length],
          width:.06+.045*spread, height:.062, lift:.15+.15*spread});
      }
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
  for (const [name, data, stride] of [['position',draped.pos,3],['normal',draped.nor,3],['garden',draped.att,2]]) {
    paving.setAttribute(name,new THREE.Float32BufferAttribute(data,stride));
  }
  const surfaceUniforms = {...uniforms,
    gardenSites:{value:gardens.map(({xy,radius,phase})=>new THREE.Vector4(...xy,radius,phase))},
    gardenAxes:{value:siteAxes}, gardenLamps:{value:insetLamps}};
  const surface = new THREE.Mesh(paving,new THREE.ShaderMaterial({uniforms:surfaceUniforms,side:THREE.DoubleSide,
    polygonOffset:true,polygonOffsetFactor:-1.5,polygonOffsetUnits:-2,
    vertexShader:`attribute vec2 garden;varying vec2 groundStyle;varying vec3 p,n;
      void main(){p=position;n=normal;groundStyle=garden;gl_Position=projectionMatrix*modelViewMatrix*vec4(p,1.);}`,
    fragmentShader:common+`
      uniform sampler2D paving,alloyColor;
      uniform vec4 gardenSites[2];
      uniform vec2 gardenAxes[2],gardenLamps[4];
      varying vec2 groundStyle;
      vec2 fitting(vec2 source,vec2 point,vec2 aa){
        vec2 d=abs(source-point);
        float footprint=max(aa.x,aa.y*.59);
        float coverage=min(1.,.19/footprint);
        float slot=(1.-smoothstep(.095,.095+footprint,max(d.x,d.y*.59)))*coverage*coverage;
        float wash=exp(-dot(d,d)*.62)/(1.+dot(d,d)*.31);
        return vec2(slot,wash);
      }
      void main(){
        vec2 uv=mat2(.86,.51,-.51,.86)*p.xy;
        float grit=texture2D(paving,uv/3.6).r;
        float worn=texture2D(paving,uv/9.2+.42).g;
        vec2 seam=abs(fract(uv/vec2(1.27,.81)+vec2(.5,fract(floor(uv.x/1.27)*.5)))-.5);
        float joints=(1.-smoothstep(.012,.036,min(seam.x,seam.y)))*(1.-smoothstep(.03,.36,length(fwidth(uv))));
        float aviator=step(.5,groundStyle.y);
        vec4 site=mix(gardenSites[0],gardenSites[1],aviator);
        vec2 axis=mix(gardenAxes[0],gardenAxes[1],aviator);
        vec2 q=(p.xy-site.xy)/vec2(1.,.83);
        float r=length(q), a=atan(q.y,q.x+.0001);
        float edge=site.z+.67*sin(3.*a+site.w)+.36*sin(5.*a)-1.65;
        float closedSide=1.-smoothstep(.78,.88,dot(q/max(r,.001),axis));
        float inner=1.-smoothstep(site.z*.36,site.z*.67,r);
        float rimDistance=abs(r-edge+.18);
        float rim=(1.-smoothstep(.047,.047+max(.018,fwidth(rimDistance)),rimDistance))*closedSide;
        float slateTone=clamp(worn*.73+grit*.27,0.,1.);
        vec3 ash=mix(vec3(.070,.080,.091),vec3(.127,.142,.160),slateTone);
        vec3 limestone=mix(vec3(.105,.087,.064),vec3(.185,.155,.116),slateTone);
        vec3 stone=mix(ash,limestone,aviator*.71);
        stone*=mix(1.18,.70,inner)*(1.-.23*joints);
        vec3 brushed=texture2D(alloyColor,vec2(uv.x*2.9,uv.y*.29)).rgb;
        vec3 trim=mix(vec3(.19,.22,.23),vec3(.23,.155,.093),aviator*.78);
        stone=mix(stone,trim*(.64+.78*brushed),rim*.78);
        vec3 soil=mix(vec3(.034,.043,.027),vec3(.088,.077,.046),slateTone)*(.70+.63*grit);
        vec3 color=mix(stone,soil,groundStyle.x)*mix(vec3(.94,.97,1.),vec3(.63,.65,.69),night);

        vec2 aa=max(fwidth(p.xy),vec2(.015));
        vec2 left=mix(gardenLamps[0],gardenLamps[2],aviator);
        vec2 right=mix(gardenLamps[1],gardenLamps[3],aviator);
        vec2 glow=fitting(left,p.xy,aa)+fitting(right,p.xy,aa);
        vec3 brass=vec3(.88,.48,.19);
        vec3 view=normalize(cameraPosition-p);
        float grazing=pow(1.-max(0.,dot(normalize(n),view)),2.);
        color+=brass*glow.y*night*(.15+.13*grazing)*(1.-.42*groundStyle.x);
        color=mix(color,brass*(.25+.55*night),glow.x*(1.-groundStyle.x));
        gl_FragColor=vec4(haze(color),1.);
        #include <colorspace_fragment>
      }`}));
  surface.name = 'Curved stone walks and planted beds';
  root.add(surface);

  const pose = new THREE.Object3D(), tint = new THREE.Color();
  for (const [name,plants,geometry,emissive] of [
    ['Garden low foliage',shrubs,leafyCluster(),0x192816],
    ['Garden heather and flowers',flowers,new THREE.IcosahedronGeometry(1,0),0x462738],
  ]) {
    const mesh = new THREE.InstancedMesh(geometry,new THREE.MeshStandardMaterial({
      vertexColors:!!geometry.attributes.color,emissive,emissiveIntensity:.38,
      roughness:.94,side:THREE.DoubleSide}),plants.length);
    mesh.name = name;
    for (const [i,{x,y,angle,width,height,tint:color,lift=height*.34}] of plants.entries()) {
      pose.position.set(x,y,ground.heightAt(x,y)+lift);
      pose.rotation.z=angle;
      pose.scale.set(width,width*.88,height);
      pose.updateMatrix();
      mesh.setMatrixAt(i,pose.matrix);
      mesh.setColorAt(i,tint.setHex(color));
    }
    mesh.computeBoundingSphere();
    root.add(mesh);
  }
  const exhibits=addMeridianParkObjects(root,gardens,ground,uniforms);
  group.add(root);
  return {update(mode) {
    const probe=optics?.reflectionForMode(mode);
    if(probe)exhibits.setReflection(probe);
  }};
}
