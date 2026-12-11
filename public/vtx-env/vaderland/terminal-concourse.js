import * as THREE from 'three';
import {mergeGeometries} from 'three/addons/BufferGeometryUtils.js';

export const CONCOURSE_ARMILLARY_SITE = Object.freeze({
  center: Object.freeze([-12,-319,.023]),
  halfBay: Object.freeze([3,4]),
});
const layouts = {
  'vaderland-33':'3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed',
  'vaderland-33-playgrounds':'3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c',
};
const axleHeight = 2.99;
const zAxis = new THREE.Vector3(0,0,1);
const yAxis = new THREE.Vector3(0,1,0);
const xAxis = new THREE.Vector3(1,0,0);

export function supportsConcourseArmillary(world) {
  const pin = layouts[world.id];
  return !!pin && world.displayed_world_sha256===pin &&
    world.vaderland?.arrivals?.asset==='meridian-open-terminal.glb';
}

function lathe(profile, segments=64) {
  return new THREE.LatheGeometry(profile.map(([r,z])=>new THREE.Vector2(r,z)),segments).rotateX(Math.PI/2);
}

function annulus(radius, width, thickness) {
  const a=radius-width*.5,b=radius+width*.5,h=thickness*.5,k=.006;
  return lathe([[a,-h+k],[a+k,-h],[b-k,-h],[b,-h+k],[b,h-k],[b-k,h],[a+k,h],[a,h-k],[a,-h+k]],72);
}

function exhibitFinish(uniforms,common,kind) {
  const palette = {
    stone: ['.032,.040,.044',.72,.16],
    steel: ['.064,.078,.093',.40,.65],
    bronze: ['.273,.146,.060',.37,.79],
    brass: ['.43,.275,.088',.28,.82],
    light: ['.96,.47,.145',.39,0],
    glass: ['.035,.079,.091',.23,.72],
  };
  const [tint,roughness,metal] = palette[kind];
  return new THREE.ShaderMaterial({
    uniforms,side:THREE.DoubleSide,transparent:kind==='glass',depthWrite:kind!=='glass',
    vertexShader:`varying vec3 p,n;void main(){
      p=(modelMatrix*vec4(position,1.)).xyz;n=normalize(mat3(modelMatrix)*normal);
      gl_Position=projectionMatrix*viewMatrix*vec4(p,1.);
    }`,
    fragmentShader:'uniform sampler2D clouds;'+common+`
      void main(){
        vec3 N=normalize(n)*(gl_FrontFacing?1.:-1.),V=normalize(cameraPosition-p);
        vec3 R=reflect(-V,N);
        vec3 ink=vec3(${tint});
        float cosNV=clamp(dot(N,V),0.,1.);
        float fres=pow(1.-cosNV,4.);
        float grain=noise2(vec2(p.x*.62+p.y*.45,p.z*2.7));
        vec3 c=ink*(.37+.28*grain)*mix(1.,.86,night);
        vec3 reflected=skySample(clouds,R);
        c+=reflected*(.064+.096*fres)*${metal.toFixed(2)};
        // The real ceiling has recessed lights at 14 m radial intervals.
        float upward=max(R.z,.014);
        vec2 ceiling=p.xy+R.xy*(14.55-p.z)/upward-vec2(0.,-300.);
        float span=length(ceiling);
        float line=abs(fract(span/14.+.5)-.5)*14.;
        float spill=(1.-smoothstep(.30,1.5+${roughness.toFixed(2)},line))
          *smoothstep(.045,.22,R.z)*(1.-smoothstep(65.,81.,span));
        c+=vec3(1.,.57,.25)*spill*(.15+.65*fres)*${metal.toFixed(2)}*(.56+.44*night);
        ${kind==='light'?'c=ink*(.49+.57*night);':''}
        gl_FragColor=vec4(haze(c),${kind==='glass'?'.26+.50*fres':'1.'});
        #include <colorspace_fragment>
      }`,
  });
}

function sculpture(root,uniforms,common) {
  const pieces=new Map();
  function add(finish,shape) {
    const geometry=shape.index?shape.toNonIndexed():shape;
    if(geometry!==shape)shape.dispose();
    geometry.deleteAttribute('uv');
    if(!pieces.has(finish))pieces.set(finish,[]);
    pieces.get(finish).push(geometry);
  }
  add('stone',lathe([[0,0],[1.70,0],[1.75,.055],[1.74,.132],[1.69,.169],[1.46,.205],[0,.205]]).scale(1,.81,1));
  add('bronze',lathe([[1.43,.187],[1.46,.187],[1.46,.214],[1.41,.214],[1.43,.187]]).scale(1,.81,1));
  add('light',lathe([[1.429,.194],[1.448,.195],[1.448,.201],[1.429,.201],[1.429,.194]],64).scale(1,.81,1));
  add('steel',lathe([[0,.205],[.47,.205],[.51,.244],[.48,.382],[.30,.41],[.20,.65],[.20,.79],[0,.79]],48));
  add('brass',lathe([[.30,.404],[.32,.404],[.31,.437],[.29,.439],[.30,.404]],48));

  for(const side of [-1,1]){
    const fork=new THREE.CubicBezierCurve3(new THREE.Vector3(side*.17,0,.62),
      new THREE.Vector3(side*.62,0,1.00),new THREE.Vector3(side*1.28,.04,1.39),
      new THREE.Vector3(side*1.46,.035,axleHeight-.04));
    add('steel',new THREE.TubeGeometry(fork,24,.071,10));
    add('brass',new THREE.CylinderGeometry(.135,.137,.13,24).rotateZ(Math.PI/2)
      .translate(side*1.38,.04,axleHeight-.043));
  }
  const meridian = new THREE.Euler(Math.PI/2-.09,0,.071);
  const mountAxes=rotation=>zAxis.clone().applyAxisAngle(xAxis,rotation.x)
    .applyAxisAngle(yAxis,rotation.y).applyAxisAngle(zAxis,rotation.z);
  const outsideAxis=mountAxes(meridian);
  for(const [radius,width,depth,rotation,finish] of [
    [1.415,.103,.052,meridian,'bronze'],
    [1.245,.077,.040,new THREE.Euler(.32,.12,-.34),'brass'],
    [1.095,.068,.038,new THREE.Euler(.73,-.78,.31),'bronze'],
    [.951,.043,.023,new THREE.Euler(1.43,.93,.57),'brass'],
  ]){
    add(finish,annulus(radius,width,depth).rotateX(rotation.x).rotateY(rotation.y).rotateZ(rotation.z).translate(0,0,axleHeight));
    if(rotation===meridian)continue;
    const trunnion=outsideAxis.clone().cross(mountAxes(rotation)).normalize();
    const joint=new THREE.Quaternion().setFromUnitVectors(yAxis,trunnion);
    for(const side of [-1,1]){
      const contact=trunnion.clone().multiplyScalar(side*(radius+1.415)*.5);
      contact.z+=axleHeight;
      add('steel',new THREE.CylinderGeometry(.020,.020,1.415-radius+.051,8).applyQuaternion(joint).translate(...contact));
    }
  }
  add('brass',new THREE.TorusGeometry(1.43,.013,5,80).rotateX(meridian.x).rotateZ(meridian.z).translate(0,0,axleHeight));
  for(let i=0;i<48;i++){
    const t=i*Math.PI/24,major=i%4===0;
    add(major?'light':'brass',new THREE.BoxGeometry(major?.061:.035,.012,.009)
      .translate(1.401,0,.029).rotateZ(t).rotateX(meridian.x).rotateZ(meridian.z).translate(0,0,axleHeight));
  }
  add('steel',new THREE.SphereGeometry(.420,32,18).translate(0,0,axleHeight));
  for(const delta of [-.35,-.18,0,.18,.35]){
    add('brass',new THREE.TorusGeometry(Math.sqrt(.51**2-delta**2),.008,5,38).translate(0,0,axleHeight+delta));
  }
  for(let i=0;i<4;i++){
    add('bronze',new THREE.TorusGeometry(.511,.008,5,38).rotateX(Math.PI/2).rotateZ(i*Math.PI/4)
      .translate(0,0,axleHeight));
  }
  add('steel',new THREE.CylinderGeometry(.018,.018,2.82,12).rotateX(meridian.x).rotateZ(meridian.z)
    .translate(0,0,axleHeight));

  // A small glazed legend shares the plinth; it occupies none of the driving corridor.
  add('steel',new THREE.CylinderGeometry(.034,.06,.56,12).rotateX(Math.PI/2).rotateY(.18).translate(.88,-.77,.45));
  const toward=new THREE.Vector3(.24,-.80,.55).normalize();
  const facing=new THREE.Quaternion().setFromUnitVectors(zAxis,toward);
  const position=new THREE.Vector3(.88,-.77,.76);
  add('bronze',new THREE.BoxGeometry(.73,.37,.033).applyQuaternion(facing).translate(...position));
  const pane=position.clone().addScaledVector(toward,.022);
  add('glass',new THREE.PlaneGeometry(.69,.32).applyQuaternion(facing).translate(...pane));

  for(const [finish,parts] of pieces){
    const merged=mergeGeometries(parts);
    parts.forEach(geometry=>geometry.dispose());
    const mesh=new THREE.Mesh(merged,exhibitFinish(uniforms,common,finish));
    mesh.name='Meridian armillary '+finish;
    root.add(mesh);
  }

  const canvas=document.createElement('canvas');canvas.width=576;canvas.height=248;
  const label=canvas.getContext('2d');
  label.fillStyle='#172127';label.fillRect(0,0,576,248);
  label.fillStyle='#a27b4b';label.fillRect(32,168,512,2);
  label.fillStyle='#f8e5b6';label.textAlign='center';label.font='600 40px system-ui';
  label.fillText('REFERENCE FRAMES',288,132);
  label.font='500 23px system-ui';label.fillText('MERIDIAN TERMINAL',288,209);
  const map=new THREE.CanvasTexture(canvas);map.colorSpace=THREE.SRGBColorSpace;map.anisotropy=8;
  const display=new THREE.Mesh(new THREE.PlaneGeometry(.663,.285),new THREE.MeshBasicMaterial({map}));
  display.quaternion.copy(facing);display.position.copy(position).addScaledVector(toward,.019);
  display.name='Armillary legend';root.add(display);
}

function stoneInlay(root,uniforms,common) {
  const geometry=new THREE.CircleGeometry(1,80).scale(2.85,3.63,1);
  geometry.translate(0,0,.004);
  const material=new THREE.ShaderMaterial({
    uniforms,side:THREE.DoubleSide,transparent:true,depthWrite:false,polygonOffset:true,polygonOffsetFactor:-1,
    vertexShader:`varying vec3 p,n;varying vec2 local;
      void main(){p=(modelMatrix*vec4(position,1.)).xyz;n=vec3(0.,0.,1.);local=position.xy;
        gl_Position=projectionMatrix*viewMatrix*vec4(p,1.);}`,
    fragmentShader:'uniform sampler2D slateColor;uniform sampler2D clouds;'+common+`
      varying vec2 local;
      void main(){
        vec2 q=local/vec2(2.85,3.63);
        float radius=length(q);
        vec3 V=normalize(cameraPosition-p),R=reflect(-V,n);
        float graze=pow(1.-max(V.z,0.),3.6);
        vec3 slate=texture2D(slateColor,local*.61).rgb;
        vec3 c=(vec3(.052,.065,.083)+slate*.26)*mix(1.,.59,night);
        c+=skySample(clouds,R)*graze*.16;
        // Reflect the plinth's own low circular light at the actual strip height.
        vec2 lamp=local+R.xy*.177/max(R.z,.02);
        float mirror=abs(length(lamp/vec2(1.,.81))-1.440);
        c+=vec3(.83,.41,.13)*(1.-smoothstep(.022,.23,mirror))*graze*(.24+.31*night);
        float wire=1.-smoothstep(.006,.006+max(.003,fwidth(radius)),abs(radius-.947));
        float bearing=1.-smoothstep(.014,.052,abs(radius-.821));
        float breaks=step(.64,fract(atan(q.y,q.x)*1.2732395+.5));
        c=mix(c,vec3(.36,.22,.095),clamp(wire*.74+bearing*breaks*.56,0.,1.));
        gl_FragColor=vec4(haze(c),1.-smoothstep(.955,1.,radius));
        #include <colorspace_fragment>
      }`,
  });
  const mesh=new THREE.Mesh(geometry,material);
  mesh.name='Flush stone exhibit inlay';root.add(mesh);
}

export function buildTerminalConcoursePreview(group,w,uniforms,common) {
  if(!supportsConcourseArmillary(w))return null;
  const root=new THREE.Group();
  root.name='Meridian Terminal armillary visual preview';
  root.userData.visualPreviewOnly=true;
  root.position.fromArray(CONCOURSE_ARMILLARY_SITE.center);
  stoneInlay(root,uniforms,common);
  sculpture(root,uniforms,common);
  group.add(root);
  return root;
}
