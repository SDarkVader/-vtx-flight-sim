import * as THREE from 'three';
import {leafyCluster} from './parallax-court.js';

// Each plan stays on the existing terrain between surveyed walking routes.
const gardens = [
  {
    name:'Lower Market garden',
    meadow:true,
    paths:[{walk:[[-1293.15,1633],[-1288,1634.2],[-1280.2,1637.4],[-1273,1640.2],
      [-1266.3,1640.4],[-1253,1637],[-1242,1640],[-1231,1637],[-1228,1635],
      [-1223.2,1630],[-1221.9,1623.5],[-1225,1615.5],[-1230.8,1608.3],[-1238.6,1604.7],
      [-1246.8,1604.1],[-1250.7,1601],[-1251.15,1595.31]],width:3,pullOff:1.08}],
    beds:[
      [-1274.5,1618.2,12.7,7.1,.21],
      [-1247.7,1620.8,10.2,6,-.16],
      [-1270.7,1654.2,10,5.4,-.53],
      [-1246.7,1653.1,10.6,6.3,.18],
      [-1223.3,1648.9,4.75,5.1,.76],
    ],
  },
  {
    name:'North Mews pollinator beds',
    paths:[],
    beds:[[-897.1,3218.6,3.4,1.25,.18],[-890.4,3219.4,2.8,1.44,-.22],[-885.7,3218.7,1.2,1.03,.3]],
  },
  {
    name:'V Crest forecourt planting',
    paths:[{walk:[[-60,2312],[-64.4,2312.8],[-67.6,2314.7],[-68.2,2320],
      [-68.5,2326],[-67.1,2329.4],[-65.4,2331],[-62,2331.8]],width:2.45}],
    beds:[[-73.6,2317.2,5.4,2.2,1.27],[-73.5,2327.9,3.9,2.14,1.82]],
  },
];

const palettes = [
  ['#517255','#798d57','#55725f','#766d84','#958d68'],
  ['#406455','#697c50','#80956b','#b17c83','#b59976'],
];
const meadowColors=['#476248','#596941','#75854f','#566c58','#9f815c','#7f6479','#365844'];

function surfaceVertex(x,y,finish,across=0) {
  return {x,y,a:[finish,across]};
}

function pathSurface(triangles,{walk,width,pullOff=0}) {
  const points=walk.map(([x,y])=>new THREE.Vector3(x,y,0));
  const curve=new THREE.CatmullRomCurve3(points);
  const length=curve.getLength(),steps=Math.ceil(length/1.6);
  let previous;
  for(let i=0;i<=steps;i++){
    const t=i/steps,p=curve.getPointAt(t),d=curve.getTangentAt(t);
    const station=t*length;
    const bay=pullOff*THREE.MathUtils.smoothstep(station,60,69)*(1-THREE.MathUtils.smoothstep(station,74,83));
    const half=width*.5*(1.+.10*Math.sin(Math.PI*t))+bay;
    const edge=[-1,1].map(side=>surfaceVertex(p.x-d.y*half*side,p.y+d.x*half*side,0,side));
    if(previous)triangles.push([previous[0],edge[0],previous[1]],[previous[1],edge[0],edge[1]]);
    previous=edge;
  }
}

function bedSurface(triangles,plants,[x,y,a,b,turn],seed,meadow) {
  const cos=Math.cos(turn),sin=Math.sin(turn);
  const point=(angle,radius)=>{
    const u=a*Math.cos(angle)*radius,v=b*Math.sin(angle)*radius;
    return [x+u*cos-v*sin,y+u*sin+v*cos];
  };
  const steps=Math.max(24,Math.ceil(a*3));
  const hub=surfaceVertex(x,y,1);
  const rim=[];
  for(let i=0;i<steps;i++){
    const angle=i*Math.PI*2/steps;
    const contour=1+.07*Math.sin(3*angle+seed)+.037*Math.cos(5*angle-seed)
      +(meadow ? .037*Math.cos(2*angle+seed*.87) : 0);
    rim.push(surfaceVertex(...point(angle,contour),1,1));
  }
  for(let i=0;i<steps;i++)triangles.push([hub,rim[i],rim[(i+1)%steps]]);
  const count=Math.ceil(a*b*(meadow?1.2:2.16));
  for(let i=0;i<count;i++){
    const angle=i*2.39996323+seed*.38,r=(meadow ? .91 : .88)*Math.sqrt((i+.4)/count);
    const xy=point(angle,r),[px,py]=xy;
    const patch=meadow ? .5+.5*Math.sin(px*.41+Math.sin(py*.61))*Math.cos(py*.29+seed) : 0;
    if(meadow&&patch<.29)continue;
    const height=meadow ? .15+.28*patch : .27+.83*Math.pow(.5+.5*Math.sin(i*8.93+seed),1.7);
    plants.push({xy,angle,height,seed,i});
  }
}

function meadowMaterial(uniforms,common,vertexShader){
  return new THREE.ShaderMaterial({
    uniforms,vertexShader,side:THREE.DoubleSide,transparent:true,depthWrite:false,
    fragmentShader:common+`
      varying vec2 surface;
      uniform sampler2D granite;
      void main(){
        float stone=texture2D(granite,p.xy*.54).r;
        float weather=fbm(p.xy*.16), tufts=fbm(p.xy*.67+weather*.8);
        vec3 gravel=mix(vec3(.090,.102,.111),vec3(.28,.244,.186),stone);
        gravel*=.82+.47*tufts;
        float moisture=smoothstep(.27,.74,weather);
        vec3 meadow=mix(vec3(.095,.122,.045),vec3(.033,.075,.047),moisture);
        meadow=mix(meadow,vec3(.14,.132,.061),smoothstep(.48,.75,tufts)*.58);
        vec3 pigment=mix(gravel,meadow*(.69+.47*stone+.38*tufts),surface.x);
        float rim=abs(surface.y);
        float opacity=1.-smoothstep(mix(.96,.45,surface.x),1.,rim);
        // Let the gravel fade into the two existing stone sidewalk surfaces.
        vec2 junction=p.xy-vec2(-1300.,1590.);
        float distanceToRoad=min(dot(junction,vec2(.99951,.03123)),dot(junction,vec2(.05872,.99827)));
        opacity*=mix(smoothstep(8.18,9.24,distanceToRoad),1.,surface.x);
        float raking=.86+.14*max(dot(normalize(n),sun),0.);
        vec3 color=pigment*raking*mix(vec3(1.),vec3(.56,.63,.71),night);
        gl_FragColor=vec4(haze(color),opacity);
        #include <colorspace_fragment>
      }`,
  });
}

function dressingMaterial(uniforms,common){
  return new THREE.ShaderMaterial({
    uniforms,side:THREE.DoubleSide,polygonOffset:true,polygonOffsetFactor:-1,polygonOffsetUnits:-1,
    vertexShader:`attribute vec2 finish; varying vec2 surface;
      varying vec3 p,n;
      void main(){p=position;n=normal;surface=finish;gl_Position=projectionMatrix*modelViewMatrix*vec4(p,1.);}`,
    fragmentShader:common+`
      varying vec2 surface;
      uniform sampler2D granite;
      void main(){
        vec2 uv=mat2(.91,.41,-.41,.91)*p.xy;
        float grit=texture2D(granite,uv/3.4).r;
        float grain=texture2D(granite,uv/9.5+vec2(.34,.12)).g;
        vec3 stone=mix(vec3(.096,.108,.114),vec3(.213,.206,.177),grain);
        vec3 mortar=mix(vec3(.037,.045,.047),vec3(.082,.087,.074),grain);
        float rim=abs(surface.y);
        float seam=1.-smoothstep(.015,.040,abs(fract(uv.x*.67+.13*sin(uv.y*1.29))-.5));
        seam*=1.-smoothstep(.07,.33,length(fwidth(uv)));
        vec3 paving=mix(stone,mortar,clamp(smoothstep(.86,.99,rim)+seam*.18,0.,1.));
        float inlay=smoothstep(.77,.81,rim)*(1.-smoothstep(.84,.87,rim));
        float plate=smoothstep(.24,.46,abs(fract(uv.y*.46)-.5));
        paving=mix(paving,vec3(.36,.236,.111),inlay*plate*.77);
        vec3 soil=mix(vec3(.036,.047,.028),vec3(.108,.132,.065),grain);
        soil=mix(soil,vec3(.098,.102,.080),smoothstep(.80,1.,surface.y)*.72);
        vec3 tint=mix(paving,soil,surface.x)*(.76+.52*grit);
        float sunward=.82+.18*max(dot(normalize(n),sun),0.);
        vec3 color=tint*sunward*mix(vec3(1.),vec3(.51,.58,.69),night);
        color+=vec3(.053,.026,.008)*inlay*plate*night*(1.-surface.x);
        gl_FragColor=vec4(haze(color),1.);
        #include <colorspace_fragment>
      }`,
  });
}

export function buildMeridianPublicRealm(group,ground,uniforms,common){
  const dressing=dressingMaterial(uniforms,common);
  const meadow=meadowMaterial(uniforms,common,dressing.vertexShader);
  const leafGeometry=leafyCluster();
  const plantMaterial=new THREE.MeshStandardMaterial({vertexColors:true,roughness:.86,
    side:THREE.DoubleSide,emissive:'#23311a',emissiveIntensity:.41});
  const pose=new THREE.Object3D(),tint=new THREE.Color();
  for(const [index,plan] of gardens.entries()){
    const root=new THREE.Group();
    root.name=plan.name;
    const triangles=[],plants=[];
    for(const path of plan.paths)pathSurface(triangles,path);
    for(const [i,bed] of plan.beds.entries())bedSurface(triangles,plants,bed,i+index*7,plan.meadow);
    const draped=ground.drapeTriangles(triangles,{offset:.029});
    const geometry=new THREE.BufferGeometry();
    geometry.setAttribute('position',new THREE.Float32BufferAttribute(draped.pos,3));
    geometry.setAttribute('normal',new THREE.Float32BufferAttribute(draped.nor,3));
    geometry.setAttribute('finish',new THREE.Float32BufferAttribute(draped.att,2));
    const hardscape=new THREE.Mesh(geometry,plan.meadow?meadow:dressing);
    hardscape.name=plan.meadow?'Gravel link through Lower Market meadow':'Stone walks and planting beds';
    const foliage=new THREE.InstancedMesh(leafGeometry,plantMaterial,plants.length);
    foliage.name='Low ornamental planting';
    const colors=plan.meadow?meadowColors:palettes[index%palettes.length];
    for(const [i,{xy:[x,y],angle,height,seed}] of plants.entries()){
      pose.position.set(x,y,ground.heightAt(x,y)+height*(plan.meadow ? .58 : .64));
      pose.rotation.set(.12*Math.sin(i),.20*Math.cos(i),angle);
      if(plan.meadow)pose.scale.set(.29+height*.62,.23+height*.61,height);
      else pose.scale.set(.41+height*.74,.36+height*.62,height);
      pose.updateMatrix();
      foliage.setMatrixAt(i,pose.matrix);
      foliage.setColorAt(i,tint.set(colors[(i+seed)%colors.length]));
    }
    foliage.computeBoundingSphere();
    root.add(hardscape,foliage);
    group.add(root);
  }
}
