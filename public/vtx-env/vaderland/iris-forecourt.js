import * as THREE from 'three';
import {leafyCluster} from './parallax-court.js';

const coverColors=['#4e6d45','#637a49','#3a5947','#78825a','#586d50'];
const accentColors=['#8d7950','#a38e5f','#71627a'];
const random=(i)=>{
  const n=Math.sin(i*17.143+23.51)*43758.5453;
  return n-Math.floor(n);
};
const cross=(a,b,c)=>(b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]);

function planterTop(obstacle){
  if(obstacle.kind!=='mesh'||obstacle.skin!=='planterstone')return null;
  const {vertices,faces}=obstacle;
  const height=Math.max(...vertices.map(v=>v[2]));
  const cover=faces.filter(face=>face.every(i=>Math.abs(vertices[i][2]-height)<1e-6));
  const ring=[...new Set(cover.flat())].map(i=>vertices[i]);
  if(ring.length<3)return null;
  const x=ring.reduce((sum,p)=>sum+p[0],0)/ring.length;
  const y=ring.reduce((sum,p)=>sum+p[1],0)/ring.length;
  ring.sort((a,b)=>Math.atan2(a[1]-y,a[0]-x)-Math.atan2(b[1]-y,b[0]-x));
  const edges=ring.map((a,i)=>({a,b:ring[(i+1)%ring.length]}));
  const measured=edges.reduce((sum,{a,b})=>sum+cross([x,y],a,b),0);
  const covered=cover.reduce((sum,[a,b,c])=>sum+Math.abs(cross(vertices[a],vertices[b],vertices[c])),0);
  if(Math.abs(measured-covered)>.001)return null;
  for(const {a,b} of edges)if(ring.some(p=>cross(a,b,p)<-.000001))return null;
  return {x,y,z:obstacle.center[2]+height,ring,edges};
}

function slateDressing(uniforms,common){
  return new THREE.ShaderMaterial({uniforms,vertexShader:`
    varying vec3 p,n;
    void main(){p=position;n=vec3(0.,0.,1.);gl_Position=projectionMatrix*modelViewMatrix*vec4(p,1.);}
    `,fragmentShader:common+`
    uniform sampler2D slateColor;
    void main(){
      vec2 coord=mat2(.87,.49,-.49,.87)*p.xy;
      vec2 uv=coord/.73;
      float grain=texture2D(slateColor,uv).r;
      float speck=texture2D(slateColor,uv*2.71+vec2(.31,.14)).g;
      float weather=noise2(coord*.83);
      float mineral=smoothstep(.28,.71,weather);
      vec3 compost=mix(vec3(.043,.033,.024),vec3(.118,.081,.048),grain);
      vec3 slate=mix(vec3(.062,.077,.090),vec3(.181,.190,.171),grain);
      vec3 color=mix(compost,slate,mineral)*mix(.83,1.12,speck);
      color*=mix(vec3(.74+.26*max(0.,sun.z)),vec3(.56,.59,.67),night);
      gl_FragColor=vec4(haze(color),1.);
      #include <colorspace_fragment>
    }`});
}

export function buildIrisForecourt(group,world,uniforms,common){
  if(!world.vaderland?.operations?.annex)return;
  const obstacles=world.obstacles;
  const planters=obstacles.filter(o=>/^operations-planter-[0-4]$/.test(o.id));
  if(!planters.length)return;
  const leaf=leafyCluster();
  leaf.computeBoundingBox();
  const vertices=leaf.getAttribute('position');
  const leafReach=Math.max(...Array.from({length:vertices.count},(_,i)=>
    Math.hypot(vertices.getX(i),vertices.getY(i))));
  const soil=[],plants=[];
  const tint=new THREE.Color();
  const pose=new THREE.Object3D();
  for(const [index,planter] of planters.entries()){
    const top=planterTop(planter);
    if(!top)continue;
    const [ox,oy]=planter.center,[a,b]=planter.half;
    const level=top.z+.008;
    const neighbours=obstacles.filter(o=>o!==planter&&o.center&&o.half&&
      Math.abs(o.center[0]-ox)<o.half[0]+a&&Math.abs(o.center[1]-oy)<o.half[1]+b&&
      o.center[2]+o.half[2]>top.z&&o.center[2]-o.half[2]<top.z+.5);
    const surface=([x,y])=>[ox+top.x+(x-top.x)*.94,oy+top.y+(y-top.y)*.78,level];
    // Keep the original surface where an entrance finish crosses the existing stone cap.
    const capClear=neighbours.every(({center,half})=>Math.abs(center[2]-level)>half[2]||
      Math.abs(center[0]-ox-top.x)>half[0]+a*.94||Math.abs(center[1]-oy-top.y)>half[1]+b*.78);
    if(capClear){
      for(const {a,b} of top.edges)soil.push(ox+top.x,oy+top.y,level,...surface(a),...surface(b));
    }
    const count=Math.ceil(a*10);
    for(let i=0;i<count;i++){
      const seed=index*113+i;
      const along=(i+.24+.48*random(seed))/count*2-1;
      const x=top.x+along*a*.89;
      const y=top.y+Math.sin(i*2.399963+index)*(.28+.28*random(seed+31))*b;
      const carpet=random(seed+7);
      const width=.18+carpet*.14, depth=.16+carpet*.14;
      const reach=leafReach*Math.max(width,depth)+.08;
      if(top.edges.some(({a,b})=>cross(a,b,[x,y])<reach*Math.hypot(b[0]-a[0],b[1]-a[1])))continue;
      if(neighbours.some(o=>Math.hypot(Math.max(0,Math.abs(ox+x-o.center[0])-o.half[0]),
                                     Math.max(0,Math.abs(oy+y-o.center[1])-o.half[1]))<reach))continue;
      const foliageHeight=.10+.11*random(seed+63);
      const color=seed%9===4?accentColors[(index+i)%accentColors.length]:coverColors[(index+i)%coverColors.length];
      pose.position.set(ox+x,oy+y,level-leaf.boundingBox.min.z*foliageHeight-.006);
      pose.rotation.z=random(seed+41)*Math.PI*2;
      pose.scale.set(width,depth,foliageHeight);
      pose.updateMatrix();
      plants.push({matrix:pose.matrix.clone(),color});
    }
  }
  if(soil.length){
    const geo=new THREE.BufferGeometry();
    geo.setAttribute('position',new THREE.Float32BufferAttribute(soil,3));
    const dressing=new THREE.Mesh(geo,slateDressing(uniforms,common));
    dressing.name='Iris surveyed planter caps';
    group.add(dressing);
  }
  if(!plants.length){leaf.dispose();return;}

  const material=new THREE.MeshStandardMaterial({vertexColors:true,side:THREE.DoubleSide,
    roughness:.88,emissive:'#243522',emissiveIntensity:.32});
  const planting=new THREE.InstancedMesh(leaf,material,plants.length);
  planting.name='Iris forecourt low planting';
  for(const [i,{matrix,color}] of plants.entries()){
    planting.setMatrixAt(i,matrix);
    planting.setColorAt(i,tint.set(color));
  }
  planting.computeBoundingSphere();
  group.add(planting);
}
