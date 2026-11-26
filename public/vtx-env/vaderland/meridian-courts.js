import * as THREE from 'three';
import {meridianStreets} from './meridian-streets.js';

// Follow surveyed streets and architecture rather than a procedural grid of blocks.
const CITY = {west:-3300,south:1400,east:3300,north:5000,step:8};
const STREETS = new Set(['boulevard','arterial','street','local','lane']);

function falloff(distance,inner,outer){
  const t=THREE.MathUtils.clamp((distance-inner)/(outer-inner),0,1);
  return 1-t*t*(3-2*t);
}

function bottomOutline(vertices){
  const bottom=Math.min(...vertices.map(v=>v[2]));
  const top=Math.max(...vertices.map(v=>v[2]));
  const low=vertices.filter(v=>v[2]<=bottom+Math.min(.50,(top-bottom)*.18));
  const ordered=(low.length>=3?low:vertices).map(([x,y])=>[x,y]).sort((a,b)=>a[0]-b[0]||a[1]-b[1]);
  const points=ordered.filter((p,i)=>i===0||p[0]!==ordered[i-1][0]||p[1]!==ordered[i-1][1]);
  function chain(sequence){
    const outline=[];
    for(const p of sequence){
      while(outline.length>=2){
        const [ax,ay]=outline.at(-2),[bx,by]=outline.at(-1);
        if((bx-ax)*(p[1]-ay)-(by-ay)*(p[0]-ax)>1e-8)break;
        outline.pop();
      }
      outline.push(p);
    }
    return outline.slice(0,-1);
  }
  return [...chain(points),...chain(points.slice().reverse())];
}

function courtDistance(obstacle){
  const [x,y]=obstacle.center,[a,b]=obstacle.half;
  if(obstacle.kind==='cylinder')return (px,py)=>Math.max(0,Math.hypot(px-x,py-y)-a);
  if(obstacle.kind==='mesh'&&obstacle.vertices?.length>=3){
    const outline=bottomOutline(obstacle.vertices);
    if(outline.length>=3){
      const edges=outline.map(([ax,ay],i)=>{
        const [bx,by]=outline[(i+1)%outline.length],dx=bx-ax,dy=by-ay;
        return [x+ax,y+ay,dx,dy,dx*dx+dy*dy];
      });
      return (px,py)=>{
        let nearest=Infinity,exterior=false;
        for(const [ax,ay,dx,dy,squared] of edges){
          const x=px-ax,y=py-ay;
          exterior ||= dx*y-dy*x<0;
          const t=THREE.MathUtils.clamp((x*dx+y*dy)/squared,0,1);
          nearest=Math.min(nearest,(x-t*dx)**2+(y-t*dy)**2);
        }
        return exterior?Math.sqrt(nearest):0;
      };
    }
  }
  return (px,py)=>Math.hypot(Math.max(0,Math.abs(px-x)-a),Math.max(0,Math.abs(py-y)-b));
}

export function meridianCourtField(world){
  const {west,south,east,north,step}=CITY;
  const columns=Math.ceil((east-west)/step),rows=Math.ceil((north-south)/step);
  const width=columns*step,length=rows*step;
  const values=new Uint8Array(columns*rows*4);

  function visit(xmin,ymin,xmax,ymax,apply){
    const i0=Math.max(0,Math.floor((xmin-west)/step)),i1=Math.min(columns-1,Math.floor((xmax-west)/step));
    const j0=Math.max(0,Math.floor((ymin-south)/step)),j1=Math.min(rows-1,Math.floor((ymax-south)/step));
    for(let j=j0;j<=j1;j++)for(let i=i0;i<=i1;i++){
      apply(west+(i+.5)*step,south+(j+.5)*step,(j*columns+i)*4);
    }
  }

  for(const obstacle of world.obstacles){
    if(obstacle.role!=='architecture')continue;
    const [x,y]=obstacle.center,[a,b,h]=obstacle.half;
    if(Math.min(a,b)<3||h<3)continue;
    const contact=Math.min(20,6+Math.sqrt(h)*1.2),court=Math.min(40,contact+15);
    const distanceFromWall=courtDistance(obstacle);
    visit(x-a-court,y-b-court,x+a+court,y+b+court,(px,py,index)=>{
      const distance=distanceFromWall(px,py);
      values[index]=Math.max(values[index],Math.round(falloff(distance,4,court)*255));
      values[index+1]=Math.max(values[index+1],Math.round(falloff(distance,0,contact)*255));
    });
  }

  for(const street of meridianStreets(world)){
    if(!STREETS.has(street.kind)||!street.width_m||street.deck_z_m!==undefined)continue;
    const shoulder=Math.min(30,14+street.width_m*.32),half=street.width_m/2;
    const reach=half+shoulder;
    for(let i=1;i<street.points.length;i++){
      const [ax,ay]=street.points[i-1],[bx,by]=street.points[i],dx=bx-ax,dy=by-ay;
      const squared=dx*dx+dy*dy;
      if(!squared)continue;
      visit(Math.min(ax,bx)-reach,Math.min(ay,by)-reach,Math.max(ax,bx)+reach,Math.max(ay,by)+reach,(x,y,index)=>{
        const t=THREE.MathUtils.clamp(((x-ax)*dx+(y-ay)*dy)/squared,0,1);
        const distance=Math.hypot(x-ax-dx*t,y-ay-dy*t);
        // The terrain receives a softer apron beyond the separate asphalt and kerb meshes.
        const edge=Math.max(0,distance-half);
        values[index+2]=Math.max(values[index+2],Math.round(falloff(edge,1,shoulder)*255));
      });
    }
  }

  const texture=new THREE.DataTexture(values,columns,rows,THREE.RGBAFormat);
  texture.minFilter=texture.magFilter=THREE.LinearFilter;
  texture.needsUpdate=true;
  return {texture,bounds:new THREE.Vector4(west,south,width,length)};
}

export const meridianCourtShader=`
  uniform sampler2D meridianCourtField;
  uniform vec4 meridianCourtBounds;
  vec3 courtFieldAt(vec2 point){
    vec2 uv=(point-meridianCourtBounds.xy)/meridianCourtBounds.zw;
    if(any(lessThanEqual(uv,vec2(0.)))||any(greaterThanEqual(uv,vec2(1.))))return vec3(0.);
    return texture2D(meridianCourtField,uv).rgb;
  }
`;
