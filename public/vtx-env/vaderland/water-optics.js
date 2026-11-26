import * as THREE from 'three';
import {harbourWorldPoint} from '../harbour-map.js';
import {harbourDeckStrip} from './landing.js';

const SHORE_REACH_M=140;
const PIER_REFLECTION_REACH_M=76;

function distanceToShore(width,height,shore){
  const diagonal=Math.SQRT2;
  for(let row=0;row<height;row++)for(let col=0;col<width;col++){
    const i=row*width+col;
    if(col)shore[i]=Math.min(shore[i],shore[i-1]+1);
    if(row){
      shore[i]=Math.min(shore[i],shore[i-width]+1);
      if(col)shore[i]=Math.min(shore[i],shore[i-width-1]+diagonal);
      if(col+1<width)shore[i]=Math.min(shore[i],shore[i-width+1]+diagonal);
    }
  }
  for(let row=height-1;row>=0;row--)for(let col=width-1;col>=0;col--){
    const i=row*width+col;
    if(col+1<width)shore[i]=Math.min(shore[i],shore[i+1]+1);
    if(row+1<height){
      shore[i]=Math.min(shore[i],shore[i+width]+1);
      if(col)shore[i]=Math.min(shore[i],shore[i+width-1]+diagonal);
      if(col+1<width)shore[i]=Math.min(shore[i],shore[i+width+1]+diagonal);
    }
  }
}

function harbourPierReflections(world){
  const {harbour,vaderland}=world;
  if(harbourDeckStrip.height<=harbour.waterLevelM ||
     harbourDeckStrip.height>=harbour.waterLevelM+1.2)return null;
  const finishedPiers=[
    new Set(vaderland?.landing?.chart_structures),
    new Set(vaderland?.lantern_marina?.dock_finishes?.map(([id])=>id)),
  ];
  const piers=[],directions=[],bounds=[],ranges=[];
  for(const finished of finishedPiers){
    const groupBounds=new THREE.Box2();
    const start=piers.length;
    for(const pier of harbour.docks?.piers??[]){
      if(!finished.has(pier.id))continue;
      const [x,y]=harbourWorldPoint(harbour,pier.center);
      const along=new THREE.Vector2(Math.cos(pier.heading),-Math.sin(pier.heading));
      const halfLength=pier.length*.5,halfWidth=pier.width*.5;
      const dx=Math.abs(along.x)*halfLength+Math.abs(along.y)*halfWidth;
      const dy=Math.abs(along.y)*halfLength+Math.abs(along.x)*halfWidth;
      groupBounds.expandByPoint(new THREE.Vector2(x-dx,y-dy));
      groupBounds.expandByPoint(new THREE.Vector2(x+dx,y+dy));
      piers.push(new THREE.Vector4(x,y,halfLength,halfWidth));
      directions.push(along);
    }
    if(start===piers.length)continue;
    groupBounds.expandByScalar(PIER_REFLECTION_REACH_M);
    bounds.push(new THREE.Vector4(...groupBounds.min,...groupBounds.max));
    ranges.push([start,piers.length]);
  }
  if(!piers.length)return null;
  return {ranges,count:piers.length,uniforms:{
    harbourPiers:{value:piers},harbourPierAxes:{value:directions},harbourPierBounds:{value:bounds},
  }};
}

// The first channel keeps the actual bed lattice. The second marks proximity
// to charted banks and islands for visual wash and wet mineral ground only.
export function buildWaterChart(world){
  const {harbour,heights_m:heights,half_m:half}=world;
  const n=heights.length,step=2*half/(n-1);
  const toXY=ring=>ring.map(point=>harbourWorldPoint(harbour,point));
  const outer=toXY(harbour.layout.outer);
  const rings=[outer,...(harbour.layout.islands??[]).map(island=>toXY(island.ring))];
  const getIndex=(value,sign,round)=>THREE.MathUtils.clamp(round((value+sign*SHORE_REACH_M+half)/step),0,n-1);
  const startX=getIndex(Math.min(...outer.map(point=>point[0])),-1,Math.floor);
  const startY=getIndex(Math.min(...outer.map(point=>point[1])),-1,Math.floor);
  const endX=getIndex(Math.max(...outer.map(point=>point[0])),1,Math.ceil);
  const endY=getIndex(Math.max(...outer.map(point=>point[1])),1,Math.ceil);
  const width=endX-startX+1,height=endY-startY+1;
  const originX=startX*step-half,originY=startY*step-half;
  const shore=new Float32Array(width*height).fill(SHORE_REACH_M/step+2);
  for(const ring of rings)for(let i=0;i<ring.length;i++){
    const a=ring[i],b=ring[(i+1)%ring.length];
    // The chart edges at the playable map boundary are open water.
    if(a.some((value,axis)=>Math.abs(Math.abs(value)-half)<step*.05 && Math.abs(b[axis]-value)<step*.05))continue;
    const samples=Math.max(1,Math.ceil(Math.hypot(b[0]-a[0],b[1]-a[1])/(step*.35)));
    for(let k=0;k<=samples;k++){
      const col=Math.round((a[0]+(b[0]-a[0])*k/samples-originX)/step);
      const row=Math.round((a[1]+(b[1]-a[1])*k/samples-originY)/step);
      if(row>=0 && row<height && col>=0 && col<width)shore[row*width+col]=0;
    }
  }
  distanceToShore(width,height,shore);
  const field=new Float32Array(width*height*2);
  for(let row=0;row<height;row++)for(let col=0;col<width;col++){
    const i=row*width+col;
    field[i*2]=heights[row+startY][col+startX];
    field[i*2+1]=shore[i]*step;
  }
  const texture=new THREE.DataTexture(field,width,height,THREE.RGFormat,THREE.FloatType);
  texture.name='Vaderland water survey height and shore proximity';
  texture.needsUpdate=true;
  return {texture,pierReflections:harbourPierReflections(world),uniforms:{
    waterChart:{value:texture},
    waterChartGrid:{value:new THREE.Vector4(originX,originY,1/step,harbour.waterLevelM)},
    waterChartSize:{value:new THREE.Vector2(width,height)},
  }};
}

export const waterChartShader=`
uniform highp sampler2D waterChart;
uniform vec4 waterChartGrid;
uniform vec2 waterChartSize;
vec2 chartTexel(vec2 index){return texture2D(waterChart,(index+0.5)/waterChartSize).rg;}
vec2 chartWaterBed(vec2 xy){
  vec2 grid=(xy-waterChartGrid.xy)*waterChartGrid.z;
  if(any(lessThan(grid,vec2(-.001)))||any(greaterThan(grid,waterChartSize-.999)))return vec2(waterChartGrid.w-8.,300.);
  grid=clamp(grid,vec2(0.),waterChartSize-1.0001);
  vec2 cell=floor(grid),part=fract(grid);
  vec2 a=chartTexel(cell),d=chartTexel(cell+1.);
  if(part.x>part.y)return a*(1.-part.x)+chartTexel(cell+vec2(1.,0.))*(part.x-part.y)+d*part.y;
  return a*(1.-part.y)+chartTexel(cell+vec2(0.,1.))*(part.y-part.x)+d*part.x;
}`;

export const coastalWetRockShader=`
  if(p.z>waterChartGrid.w-8. && p.z<waterChartGrid.w+2.6){
    float coastalEdge=1.-smoothstep(13.,34.,chartWaterBed(p.xy).y);
    float shoreHeight=p.z-waterChartGrid.w;
    float wet=1.-smoothstep(.08,1.15,shoreHeight);
    float tideReach=(1.-smoothstep(1.65,2.6,shoreHeight))*coastalEdge;
    float pebble=fbm(p.xy*.83);
    vec3 shingle=mix(vec3(.061,.070,.068),vec3(.29,.240,.172),pebble);
    vec3 lowRock=shingle*(.42+.75*lambert)*mix(1.,.25,night);
    lowRock*=mix(vec3(1.),vec3(.59,.69,.77),wet);
    floorLight=mix(floorLight,lowRock,tideReach*.88);
  }`;

const surfaceOptics=`
vec2 waterSlope(vec2 xy,vec2 along,float wavelength,float strength,float time,float pixel,float phaseOffset){
  float k=6.2831853/wavelength;
  float phase=k*dot(xy,along)-sqrt(9.81*k)*time+phaseOffset;
  float footprint=max(pixel,max(abs(dFdx(phase)),abs(dFdy(phase)))/k);
  float detail=1.-smoothstep(wavelength*.12,wavelength*.46,footprint);
  return along*(strength*cos(phase)*detail);
}
float waterReflectance(float cosine){
  float grazing=1.-clamp(cosine,0.,1.);
  return .0204+(1.-.0204)*grazing*grazing*grazing*grazing*grazing;
}`;

function harbourPierReflectionShader({ranges,count}){
  return `
uniform vec4 harbourPiers[${count}],harbourPierBounds[${ranges.length}];
uniform vec2 harbourPierAxes[${count}];
float pierFaceDistance(vec2 from,vec2 ray,vec2 halfSize){
  vec2 inverse=mix(vec2(-1.),vec2(1.),step(vec2(0.),ray))/max(abs(ray),vec2(.0001));
  vec2 a=(-halfSize-from)*inverse,b=(halfSize-from)*inverse;
  vec2 near=min(a,b),far=max(a,b);
  float enter=max(near.x,near.y), leave=min(far.x,far.y);
  return enter>0.&&leave>=enter?enter:${PIER_REFLECTION_REACH_M}.;
}
float harbourStripReflection(vec3 point,vec3 ray,float pixel){
  if(ray.z<=0.||point.z>=${harbourDeckStrip.height})return 0.;
  float closest=${PIER_REFLECTION_REACH_M}.;
  ${ranges.map(([start,end],group)=>`
  if(all(greaterThanEqual(point.xy,harbourPierBounds[${group}].xy))&&
     all(lessThanEqual(point.xy,harbourPierBounds[${group}].zw))){
    for(int i=${start};i<${end};i++){
      vec4 pier=harbourPiers[i];
      vec2 along=harbourPierAxes[i],across=vec2(-along.y,along.x);
      vec2 offset=point.xy-pier.xy;
      vec2 from=vec2(dot(along,offset),dot(across,offset));
      vec2 projected=vec2(dot(along,ray.xy),dot(across,ray.xy));
      closest=min(closest,pierFaceDistance(from,projected,pier.zw));
    }
  }`).join('')}
  float heightMiss=abs(point.z+closest*ray.z-${harbourDeckStrip.height});
  float spread=.080+closest*.0025+min(pixel,1.)*ray.z*.55;
  float glint=1.-smoothstep(.028,spread,heightMiss);
  return glint*(1.-smoothstep(38.,${PIER_REFLECTION_REACH_M}.,closest));
}
`;
}

export function buildVaderlandWaterMaterial({uniforms,chart,vertex,common,raceWater,lanternCount,lanternUniforms}){
  const raceDeclarations=raceWater?.declarations??'';
  const pierReflections=chart.pierReflections;
  const lanternDeclarations=lanternCount?
    'uniform vec3 lanternPosition['+lanternCount+'],lanternColor['+lanternCount+'];':'';
  const waterVertex='varying float surfaceOffset;\n'+vertex.replace(
    'p = positionWorld.xyz;', 'p = positionWorld.xyz;surfaceOffset=position.z;');
  return new THREE.ShaderMaterial({
    uniforms:{...uniforms,...chart.uniforms,...lanternUniforms,...raceWater?.uniforms,...pierReflections?.uniforms},
    transparent:true,depthWrite:true,side:THREE.DoubleSide,forceSinglePass:true,
    vertexShader:waterVertex,
    fragmentShader:'uniform sampler2D clouds;uniform float clock,waterClock,physicalTide;varying float surfaceOffset;'
      +lanternDeclarations+raceDeclarations+common+waterChartShader+surfaceOptics
      +(pierReflections?harbourPierReflectionShader(pierReflections):'')+`
    void main(){
      vec3 v=normalize(cameraPosition-p);
      vec2 chartSample=chartWaterBed(p.xy);
      float depth=max(0.,p.z-chartSample.x);
      float shore=chartSample.y;
      float pixel=max(length(dFdx(p.xy)),length(dFdy(p.xy)));
      float sheltered=1.-smoothstep(27.,130.,shore);
      float visualTime=clock;
      float warp=noise2(p.xy*.033);
      float ripple=noise2(p.xy*.24+vec2(visualTime*.19,-visualTime*.11));
      // Broken wave packets keep open-water swells and small sheltered ripples distinct.
      float swellPatch=noise2(p.xy*vec2(.027,.046)-visualTime*vec2(.017,.011)+23.);
      float windPatch=noise2(p.xy*vec2(.093,.068)-visualTime*vec2(.031,.014));
      float crossBend=noise2(p.xy*vec2(.058,.037)+17.)-.5;
      float swellEnvelope=mix(.38,1.22,smoothstep(.20,.80,swellPatch));
      float rippleEnvelope=mix(.45,1.16,smoothstep(.16,.84,windPatch));
      float longWater=mix(1.32,.13,sheltered)*swellEnvelope;
      float midWater=mix(1.32,.37,sheltered)*rippleEnvelope;
      vec2 bend=vec2(warp-.5,crossBend)*mix(3.3,6.7,sheltered);
      vec2 slopes=waterSlope(p.xy,vec2(.94,.342),22.,.031*longWater,visualTime,pixel,bend.x+.72*bend.y)
                 +waterSlope(p.xy,vec2(-.48,.877),8.6,.026*midWater,visualTime,pixel,bend.y-.63*bend.x)
                 +waterSlope(p.xy,vec2(.843,-.538),3.4,.024*midWater,visualTime,pixel,2.9*(swellPatch-windPatch));
      slopes+=waterSlope(p.xy,vec2(.57,.822),1.12,.026*rippleEnvelope,visualTime,pixel,2.6*(windPatch-.5)+.4*bend.y)
             +waterSlope(p.xy,vec2(-.78,.626),.49,.016*rippleEnvelope,visualTime,pixel,1.9*(swellPatch-.5)-.72*bend.x);
      // Vary small surface facets independently of the swell direction.
      vec2 wind=p.xy-visualTime*vec2(.61,.28);
      vec2 facet=vec2(noise2(wind*.48),noise2(wind*.56+14.5))-.5;
      slopes+=facet*.09*(1.-smoothstep(.21,1.1,pixel));
      vec3 norm=normalize(normalize(n)+vec3(slopes,0.));
      ${raceWater?.normal??''}
      float cosine=clamp(dot(norm,v),0.,1.);
      float fresnel=waterReflectance(cosine);
      vec3 refl=reflect(-v,norm);
      vec3 skyLight=skySample(clouds,refl)*mix(vec3(.88,.95,1.),vec3(.60,.71,.86),night*.53);
      float through=exp(-.49*depth/sqrt(1.-.568*(1.-cosine*cosine)));
      float alpha=clamp(1.-(1.-fresnel)*through,.04,1.);
      float fres=fresnel/alpha;
      float sediment=noise2(p.xy*.035);
      vec3 shoal=vec3(.041,.155,.137)+vec3(.045,.039,.012)*(sediment-.5);
      vec3 sea=mix(shoal,vec3(.006,.037,.065),smoothstep(.5,7.,depth));
      vec3 surfaceColor=sea*((1.-fresnel)*(1.-through)/alpha)*mix(1.,.41,night)+skyLight*fres;
      float sunGlint=pow(max(0.,dot(refl,sun)),mix(145.,205.,sheltered));
      surfaceColor+=vec3(.81,.56,.32)*sunGlint*(.62+.38*ripple)*(1.-night)*mix(.45,1.,alpha);
      ${pierReflections?`
      if(night>.24){
        float deckLight=harbourStripReflection(p,refl,pixel);
        surfaceColor+=${harbourDeckStrip.color}*deckLight*fres*.72*smoothstep(.24,.66,night);
      }`:''}
      ${lanternCount?`
      if(p.x>420.&&p.x<810.&&p.y>-1350.&&p.y<-1020.){
        for(int i=0;i<${lanternCount};i++){
          vec3 ray=lanternPosition[i]-p;
          float d2=dot(ray,ray);
          if(d2<2250.){
            float spec=pow(max(0.,dot(refl,ray*inversesqrt(max(d2,.01)))),76.);
            surfaceColor+=lanternColor[i]*spec*(22./(12.+d2))*mix(.36,1.4,night);
          }
        }
      }`:''}
      // Use the shallow breaker band for shore wash, keeping the chart's deep
      // edges clear and the surveyed rapids moving on their own clock.
      float nearShore=1.-smoothstep(21.,55.,shore);
      float edge=1.-smoothstep(.72,1.75,depth);
      float wash=noise2(p.xy*.19+vec2(.13,-.11)*visualTime);
      float crestDepth=.46+.24*sin(visualTime*1.2+warp*8.)+.60*(wash-.5);
      float breaker=1.-smoothstep(.09,.39,abs(depth-crestDepth));
      float lace=noise2(p.xy*1.2-vec2(visualTime*.18,visualTime*.15));
      lace=mix(lace,.5,smoothstep(.12,.73,pixel));
      float outerWash=smoothstep(.32,.73,wash*.79+lace*.30);
      float shoreFoam=nearShore*edge*breaker*outerWash*smoothstep(.025,.16,depth);
      float physicalCrest=smoothstep(.026,.10,surfaceOffset)*smoothstep(.024,.085,length(normalize(n).xy))*physicalTide;
      float foam=clamp(shoreFoam*.64+physicalCrest*.37,0.,.84);
      vec3 foamTint=vec3(.71,.81,.79)*mix(.96,.27,night)*(.73+.30*max(dot(norm,sun),0.));
      surfaceColor=mix(surfaceColor,foamTint,foam);
      alpha=mix(alpha,1.,foam*.88);
      ${raceWater?.colour??''}
      ${raceWater?'alpha=max(alpha,smoothstep(.08,.37,raceTex.r)*raceEdge*.96);':''}
      if(p.z<chartSample.x-.08)discard;
      gl_FragColor=vec4(haze(surfaceColor),alpha);
      #include <colorspace_fragment>
    }`
  });
}
