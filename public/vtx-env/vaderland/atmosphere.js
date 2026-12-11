// Meridian atmosphere: render-only weather over the city. Deterministic in the presentation
// clock; it never touches physics, wind or the world fingerprint.
//
// Lit streets create a diffuse sky glow. The opaque sky shader uses this function,
// so foreground scenery keeps its own contrast and depth.
import * as THREE from 'three';
import {cityDensity,DENSITY_BOUNDS as LB} from './city-density.js';

export const twilightAtmosphere=`
// The same west light and height layers drive the sky, reflections and distance haze.
const vec2 twilightWest=vec2(-.88838,.45912);
float twilightWestLight(vec3 ray){
  vec2 azimuth=ray.xy/max(length(ray.xy),.001);
  return pow(max(0.,dot(azimuth,twilightWest)),4.);
}
vec3 twilightAir(vec3 ray){
  float height=max(0.,ray.z);
  vec3 horizon=mix(vec3(.173,.138,.248),vec3(.66,.284,.107),twilightWestLight(ray));
  vec3 middle=mix(vec3(.083,.109,.235),vec3(.172,.118,.202),twilightWestLight(ray));
  vec3 sky=mix(horizon,middle,smoothstep(.012,.34,height));
  return mix(sky,vec3(.025,.051,.131),smoothstep(.17,.80,height));
}
vec3 twilightSky(vec3 ray,vec3 cloudPhoto){
  float height=max(0.,ray.z);
  float west=twilightWestLight(ray);
  float luma=dot(cloudPhoto,vec3(.2126,.7152,.0722));
  float clouds=smoothstep(.19,.60,luma);
  vec3 air=twilightAir(ray);
  // Keep the source cloud formations. The underside cools higher up as it loses sunset light.
  vec3 cloud=mix(vec3(.204,.157,.275),vec3(.79,.365,.193),west);
  cloud=mix(cloud,vec3(.095,.087,.180),smoothstep(.06,.60,height));
  vec3 sky=mix(air,cloud,clouds*.58);
  // Colour follows elevation, with broad contrast still coming from the photographic clouds.
  vec3 photo=cloudPhoto*mix(vec3(.27,.39,.73),vec3(1.32,.61,.33),west*exp(-height*3.8));
  sky=mix(sky,photo,.44);
  return sky+vec3(.10,.022,.005)*west*west*exp(-height*10.);
}
vec3 twilightHaze(vec3 color,vec3 ray,float distance,float altitude){
  float density=.29+.71*exp(-max(0.,altitude)*.00061);
  float extinction=1.-exp(-max(0.,distance-270.)*.000107*density);
  vec3 air=mix(vec3(.065,.108,.206),twilightAir(ray),.17);
  return mix(color,air,extinction*.70);
}
`;

export const valleyInversion=`
  float meanLayerDensity(float firstZ,float lastZ,float baseZ,float height){
    float bottom=min(firstZ,lastZ)-baseZ,top=max(firstZ,lastZ)-baseZ;
    if(top<=0.)return 1.;
    float rise=top-bottom;
    if(rise<2.)return exp(-max(0.,.5*(top+bottom))/height);
    float below=max(0.,-bottom);
    float above=height*(exp(-max(bottom,0.)/height)-exp(-top/height));
    return clamp((below+above)/rise,0.,1.);
  }

  // Integrate only the part of the view ray crossing the low basin.
  float basinPath(vec3 eye,vec3 ray,float start,float end,vec2 centre,vec2 extent,vec2 layer){
    vec2 o=(eye.xy-centre)/extent,dir=ray.xy/extent;
    float a=dot(dir,dir),b=dot(o,dir),c=dot(o,o)-1.;
    if(a>1.e-12){
      float disc=b*b-a*c;
      if(disc<=0.)return 0.;
      float edge=sqrt(disc);
      start=max(start,(-b-edge)/a);
      end=min(end,(-b+edge)/a);
    }else if(c>=0.)return 0.;
    if(end<=start)return 0.;
    vec2 middle=o+dir*(.5*(start+end));
    float segment=end-start;
    float crossSection=clamp(1.-dot(middle,middle)-a*segment*segment/12.,0.,1.);
    float density=meanLayerDensity(eye.z+ray.z*start,eye.z+ray.z*end,layer.x,layer.y);
    return segment*density*crossSection;
  }

  vec3 valleyScatter(vec3 surface,vec3 eye,vec3 ray,float travel,float nightAmount){
    if(travel<140.)return surface;
    // The coastal basin follows the harbour, runway and Meridian plain. The second
    // layer is restricted to the surveyed western river valley below the falls.
    float pierAir=basinPath(eye,ray,100.,travel,vec2(-115.,1200.),vec2(2660.,3460.),vec2(18.,122.));
    float riverAir=basinPath(eye,ray,100.,travel,vec2(-4735.,3280.),vec2(1140.,1370.),vec2(93.,74.));
    float opticalDepth=(pierAir*.00043+riverAir*.00049)*smoothstep(140.,520.,travel);
    if(opticalDepth<.001)return surface;
    float veil=1.-exp(-opticalDepth);
    vec3 cool=vec3(.074,.111,.171),warm=vec3(.158,.125,.135);
    vec3 dusk=mix(cool,warm,twilightWestLight(ray)*.55);
    vec3 air=mix(dusk,vec3(.024,.040,.073),nightAmount);
    return mix(surface,air,veil*.82);
  }
`;

export const citySkyGlow=`
float meridianSkyGlow(vec3 ray){
  const vec3 spread=vec3(1450.,1350.,260.);
  vec3 origin=(cameraPosition-vec3(440.,2760.,70.))/spread;
  vec3 direction=ray/spread;
  float distance=max(0.,-dot(origin,direction)/dot(direction,direction));
  vec3 closest=origin+direction*distance;
  float horizon=smoothstep(-.18,.04,ray.z)*exp(-max(0.,ray.z-.02)*3.8);
  return exp(-dot(closest,closest))*smoothstep(0.,160.,distance)*horizon;
}`;

// ---- the city's light, from population density: sodium amber, a whiter core ---------------
function cityLightMap(density){
  const {nx,ny,level}=density,scale=4,W=nx*scale,H=ny*scale;
  const raw=document.createElement('canvas');raw.width=nx;raw.height=ny;
  const g=raw.getContext('2d'),img=g.createImageData(nx,ny);
  const smooth=(a,b,x)=>{const t=Math.min(1,Math.max(0,(x-a)/(b-a)));return t*t*(3-2*t);};
  for(let j=0;j<ny;j++)for(let i=0;i<nx;i++){
    const d=level[j*nx+i],k=((ny-1-j)*nx+i)*4,core=smooth(.72,.97,d);
    const warm=Math.pow(d,1.5)*.85;
    let r=warm*1.0+core*.30,gr=warm*.50+core*.27,b=warm*.18+core*.24;
    const x=LB.x0+(i+.5)*LB.cell,y=LB.y0+(j+.5)*LB.cell,par=Math.exp(-((x-90)**2+(y-2383)**2)/(2*260*260));
    r+=par*.04;gr+=par*.10;b+=par*.14;                                  // a faint cool trace at Parallax only
    img.data[k]=Math.min(255,r*255);img.data[k+1]=Math.min(255,gr*255);img.data[k+2]=Math.min(255,b*255);img.data[k+3]=255;
  }
  g.putImageData(img,0,0);
  const out=document.createElement('canvas');out.width=W;out.height=H;
  const c=out.getContext('2d');c.imageSmoothingEnabled=true;c.filter='blur(3px)';c.drawImage(raw,0,0,W,H);
  const tex=new THREE.CanvasTexture(out);tex.colorSpace=THREE.NoColorSpace;tex.minFilter=THREE.LinearFilter;tex.magFilter=THREE.LinearFilter;
  return tex;
}

const shared=`
uniform sampler2D cityLight;uniform float time,weather;
float h1(vec2 a){vec3 p=fract(vec3(a.xyx)*.1031);p+=dot(p,p.yzx+33.33);return fract((p.x+p.y)*p.z);}
float n2(vec2 a){vec2 i=floor(a),f=fract(a);f=f*f*(3.-2.*f);
  return mix(mix(h1(i),h1(i+vec2(1,0)),f.x),mix(h1(i+vec2(0,1)),h1(i+1.),f.x),f.y);}
float fog2(vec2 xy){vec2 d=vec2(time*3.1,time*1.4);
  return .55*n2((xy+d)/900.)+.30*n2((xy-d*1.7)/330.+7.)+.15*n2((xy+d*2.3)/120.+3.);}
vec3 lightAt(vec2 xy){vec2 uv=(xy-vec2(${LB.x0}.,${LB.y0}.))/vec2(${LB.x1-LB.x0}.,${LB.y1-LB.y0}.);
  if(any(lessThan(uv,vec2(0.)))||any(greaterThan(uv,vec2(1.))))return vec3(0.);return texture2D(cityLight,uv).rgb;}
`;

// ---- drifting light motes and wandering rain cells around the viewer ---------------------------
function particles(u,count,rain){
  const seeds=new Float32Array(count*4);
  let state=rain?90211:40961;const next=()=>((state=Math.imul(state,1664525)+1013904223>>>0)/4294967296);
  for(let i=0;i<count*4;i++)seeds[i]=next();
  const g=new THREE.BufferGeometry();
  g.setAttribute('position',new THREE.Float32BufferAttribute(new Float32Array(count*3),3));
  g.setAttribute('seed',new THREE.Float32BufferAttribute(seeds,4));
  const box=rain?new THREE.Vector3(420,420,240):new THREE.Vector3(380,380,150);
  const m=new THREE.ShaderMaterial({uniforms:{...u,box:{value:box}},transparent:true,depthWrite:false,blending:THREE.AdditiveBlending,fog:false,toneMapped:false,
    vertexShader:shared+`attribute vec4 seed;uniform vec3 box;varying vec3 tint;varying float fade;
    void main(){
      vec3 drift=${rain?'vec3(2.,1.,-17.-seed.w*6.)':'vec3(3.1,1.4,.35+seed.w*.6)'}*time;
      vec3 rel=fract(seed.xyz+(drift-cameraPosition)/box)-.5;
      vec3 p=cameraPosition+rel*box;
      float d=length(p-cameraPosition);
      float edge=1.-smoothstep(.36,.5,max(abs(rel.x),max(abs(rel.y),abs(rel.z))));
      float cell=${rain?'smoothstep(.58,.70,n2(p.xy/1600.+vec2(time*.004,-time*.003)))*(.4+.6*weather)':'(.35+.65*fog2(p.xy))*(.5+.6*weather)'};
      vec3 l=lightAt(p.xy);
      tint=${rain?'vec3(.22,.25,.30)+l*.25':'l*.56'};
      fade=edge*cell*smoothstep(2.,25.,d);
      ${rain?`fade*=(1.-smoothstep(26.,82.,d))*(1.-smoothstep(100.,174.,p.z));`
        :`fade*=(1.-smoothstep(36.,116.,d))*(1.-smoothstep(75.,132.,p.z))
          *smoothstep(.072,.26,max(l.r,max(l.g,l.b)));`}
      vec4 view=viewMatrix*vec4(p,1.);
      gl_Position=projectionMatrix*view;
      gl_PointSize=clamp(${rain?'200.':'91.'}/max(1.,-view.z),${rain?'.90,4.2':'.75,2.2'});
    }`,
    fragmentShader:`varying vec3 tint;varying float fade;
    void main(){vec2 q=gl_PointCoord-.5;
      float shape=${rain?'(1.-smoothstep(.02,.06,abs(q.x)))*(1.-smoothstep(.35,.5,abs(q.y)))':'exp(-dot(q,q)*14.)'};
      gl_FragColor=vec4(tint*shape*fade*${rain?'.28':'1.'},1.);}`});
  const pts=new THREE.Points(g,m);pts.frustumCulled=false;pts.renderOrder=6;pts.name=rain?'Rain cells':'Light motes';
  return pts;
}

export function buildAtmosphere(group,w,density=cityDensity(w)){
  const u={cityLight:{value:cityLightMap(density)},time:{value:0},weather:{value:.7}};
  const root=new THREE.Group();root.name='Meridian atmosphere';group.add(root);
  root.add(particles(u,1200,false),particles(u,14000,true));
  return {update(seconds){
    u.time.value=seconds;
    u.weather.value=.55+.45*Math.sin(seconds*2*Math.PI/900+1.3);
  }};
}
