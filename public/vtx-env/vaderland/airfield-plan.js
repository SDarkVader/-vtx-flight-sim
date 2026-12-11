import * as THREE from 'three';
import {primaryRunwayCues} from '../runway-layout.js';

// The browser and native airfields both use this authored survey.
export function surveyedAirfieldPlan(w){
  const newLayer=()=>({positions:[],types:[],mark:[],col:[]});
  const hardstanding=newLayer(),runway=newLayer(),lamps=[],canopyLamps=[],signs=[];
  const cues=primaryRunwayCues(w),r=cues.runway;
  function polygon(points,z,type,tint,layer=hardstanding){
    const verts=THREE.ShapeUtils.triangulateShape(points.map(p=>new THREE.Vector2(...p)),[]);
    const rgb=tint?new THREE.Color(tint):null;
    for(const tri of verts)for(const i of tri){
      (rgb?layer.mark:layer.positions).push(...points[i],z);
      if(rgb)layer.col.push(rgb.r,rgb.g,rgb.b);else layer.types.push(type);
    }
  }
  function rect(x,y,a,b,z,type,tint,layer){
    polygon([[x-a,y-b],[x+a,y-b],[x+a,y+b],[x-a,y+b]],z,type,tint,layer);
  }
  function strip(points,width,offset,z,type,tint){
    const sides=[];
    for(let i=0;i<points.length;i++){
      const p=points[i],a=points[Math.max(0,i-1)],b=points[Math.min(points.length-1,i+1)];
      const dx=b[0]-a[0],dy=b[1]-a[1],l=Math.hypot(dx,dy)||1;
      sides.push([-1,1].map(sign=>[p[0]-dy/l*(offset+sign*width/2),p[1]+dx/l*(offset+sign*width/2)]));
    }
    for(let i=1;i<sides.length;i++)polygon([sides[i-1][0],sides[i][0],sides[i][1],sides[i-1][1]],z,type,tint);
  }
  // The terrain shader leaves this footprint to the surveyed deck.
  const runwayY=r.yc;
  const runwayZ=r.elevation_m, halfWidth=r.width/2, halfShoulder=r.shoulder_width/2;
  const spanCount=Math.ceil(r.length/200), span=r.length/spanCount;
  for(let i=0;i<spanCount;i++){
    const x=r.x0+(i+.5)*span;
    rect(x,runwayY,span/2,halfWidth,runwayZ,2,null,runway);
    for(const side of [-1,1]){
      rect(x,runwayY+side*(halfWidth+halfShoulder),span/2,halfShoulder,runwayZ,0,null,runway);
    }
  }
  rect(0,-45,r.length/2-42,6,.018,0);
  rect(7,-78,260,32,.019,1);
  if(w.vaderland.arrivals){
    const ring=(r,turn=0)=>Array.from({length:145},(_,i)=>{
      const a=turn+i*Math.PI/72;return [r*Math.cos(a),-437+r*Math.sin(a)];
    });
    strip(ring(16.3),4.6,0,.018,1);
    rect(0,-395,42,8,.019,1);
    const inner=Array.from({length:61},(_,i)=>{const a=(-72+i*2.4)*Math.PI/180;return [80*Math.sin(a),-300-80*Math.cos(a)];});
    polygon([...inner,[91,-350],[84,-377],[63,-391],[37,-404],[-37,-404],[-63,-391],[-84,-377],[-91,-350]],.017,3);
    for(const road of w.vaderland.routes.filter(r=>r.kind==='arrivals')){
      strip(road.points,road.width_m+1.1,0,.026,0);strip(road.points,road.width_m,0,.032,0);
      for(const side of [-1,1]){
        strip(road.points,.15,side*(road.width_m/2-.25),.046,0,'#ad9c77');
        strip(road.points,.22,side*(road.width_m/2+.30),.043,0,'#77766a');
      }
    }
    for(let i=0;i<36;i++){
      const a=i*Math.PI/18, x=15.5*Math.cos(a),y=-437+15.5*Math.sin(a);
      lamps.push([x,y,.081,'#e5a14f',.53]);
    }
    for(const side of [-1,1]){
      for(let i=0;i<8;i++)rect(side*(27+i*.84),-395,.20,3.85,.054,0,'#d2cabc');
      for(let i=0;i<9;i++){
        const x=side*(3+i*3.35),y=-400.65,z=9.02+2.1*(1-((3+i*3.35)/38)**2)-.57;
        lamps.push([x,y,z,'#ffe0a0',.38]);
        canopyLamps.push([x,y,z]);
      }
    }
  }
  for(const h of w.vaderland.airfield.aprons){
    const [x,y]=h.xy,[a,b]=h.half,q=19;
    polygon([[x-a+q,y-b],[x+a-q,y-b],[x+a,y-b+q],[x+a,y+b-q],
      [x+a-q,y+b],[x-a+q,y+b],[x-a,y+b-q],[x-a,y-b+q]],.021,1);
  }
  // Curved exits join the marked runway and parallel taxiway. Their line
  // widths, markings and insets use world metres throughout.
  for(let x=-3550;x<=3550;x+=710){
    const exit=[];
    for(let j=0;j<=24;j++){const t=j/24;exit.push([x+88*t,-45*t*t*(3-2*t)]);}
    strip(exit,16,0,.022,0);
    strip(exit.slice(8),.25,0,.052,0,'#f5c35e');
    for(let j=7;j<23;j+=4)lamps.push([exit[j][0],exit[j][1],.072,'#81e7ad',.32]);
  }
  for(const road of w.vaderland.routes.filter(o=>o.kind==='taxi')){
    strip(road.points,road.width_m,0,.029,0);
    strip(road.points,.26,0,.059,0,'#efbd55');
    for(const side of [-1,1])strip(road.points,.19,side*(road.width_m/2-.43),.057,0,'#c9ab73');
    let next=0,station=0;
    for(let i=1;i<road.points.length;i++){
      const a=road.points[i-1],b=road.points[i],dx=b[0]-a[0],dy=b[1]-a[1],l=Math.hypot(dx,dy);
      while(next<=station+l){
        const t=(next-station)/l;
        for(const side of [-1,1])lamps.push([a[0]+t*dx-side*dy/l*(road.width_m/2+.55),
          a[1]+t*dy+side*dx/l*(road.width_m/2+.55),.14,'#568aff',.55]);
        next+=22;
      }
      station+=l;
    }
  }
  const runwayMark=(x,y,a,b,tint)=>rect(x,y,a,b,runwayZ,0,tint,runway);
  for(let x=-r.length/2+103;x<r.length/2-90;x+=58)runwayMark(x,0,13.5,.28,'#dfe0d7');
  for(const side of [-1,1]){
    runwayMark(0,side*14.45,r.length/2-.1,.19,'#edebdf');
    for(const direction of [-1,1]){
      const end=(r.length/2)*direction;
      for(const distance of [160,310,465,620]){
        if(distance===310)runwayMark(end-direction*distance,side*8.2,18,2.20,'#e8e5d9');
        else for(let i=0;i<(distance===160?3:distance===465?2:1);i++)
          runwayMark(end-direction*distance,side*(8.5+i*1.15),10.8,.35,'#dbdfd6');
      }
      for(let i=0;i<5;i++)runwayMark(end-direction*17,side*(3+i*2.1),12.6,.57,'#eeece2');
    }
  }
  for(const n of cues.numbers){
    signs.push({label:n.label,color:'#e5e5d9',width:15.5,height:15.5,
      position:[n.x+(n.label==='08'?24:-24),0,runwayZ],rotation:n.rotation,runway:true});
  }
  for(const lamp of [...cues.edgeLights,...cues.thresholdLights])lamps.push([lamp[0],lamp[1],.16,lamp[2],.56]);
  for(const p of w.vaderland.airfield.pads){
    const arc=(r,lo,hi)=>Array.from({length:65},(_,i)=>{const a=lo+(hi-lo)*i/64;return [p.x+r*Math.cos(a),p.y+r*Math.sin(a)];});
    strip(arc(16.6,.22,2*Math.PI-.22),.36,0,.062,0,'#ece5ca');strip(arc(14.9,.23,2*Math.PI-.23),.22,0,.062,0,'#daa54b');
    strip([[p.x,p.y+35],[p.x,p.y+6]],.30,0,.065,0,'#f3b44f');
    for(const s of [-1,1])rect(p.x+s*5.15,p.y,1.25,2.55,.063,0,'#dddeda');
    signs.push({label:p.code,color:'#e7dfca',width:10.4,height:3.8,
      position:[p.x,p.y-4.6,.069],rotation:0,runway:false});
    for(let i=0;i<12;i++){const t=i*Math.PI/6;lamps.push([p.x+17.45*Math.cos(t),p.y+17.45*Math.sin(t),.105,'#eac06d',.5]);}
  }
  for(const [x,y,z] of w.vaderland.airfield.lamps)lamps.push([x,y,z-.15,'#ffe0a1',1.05]);
  return {hardstanding,runway,lamps,canopyLamps,signs,datum:r};
}
