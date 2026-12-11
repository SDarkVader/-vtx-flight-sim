import * as THREE from 'three';

const fade = (distance, full, hidden) => 1 - THREE.MathUtils.smoothstep(distance, full, hidden);

function cueOpacity(row, gate, index, next, underway, camera){
  const dx=camera.x-gate.center.x,dy=camera.y-gate.center.y,dz=camera.z-gate.center.z;
  const distanceSq=dx*dx+dy*dy+dz*dz;
  const distance = Math.sqrt(distanceSq);
  const axial=dx*gate.normal.x+dy*gate.normal.y+dz*gate.normal.z;
  const crossTrack = Math.sqrt(Math.max(0, distanceSq - axial * axial));

  if(underway){
    if(index<next)return 0.;
    if(index===next)return fade(distance,1250,2000);
    if(index===next+1)return .65*fade(distance,450,710)*fade(crossTrack,140,320);
    return .24*fade(distance,105,295)*fade(crossTrack,90,220);
  }
  if(index!==0){
    // Let a pilot lined up at the start see context, while leaving the distant skyline clear.
    return .34*fade(distance,105,index===1?460:295)*fade(crossTrack,65,150);
  }

  const nearby=fade(distance,220,460);
  const approach=fade(distance,760,1150)*fade(crossTrack,75,245);
  const spawn=row.course.spawn;
  const staging=spawn?.length>=2 ? .72*fade(Math.hypot(camera.x-spawn[0],camera.y-spawn[1]),100,315)*
    fade(distance,row.stagingRange,row.stagingRange+145) : 0;
  // The surveyed starts are south of the gates. Acquisition must work from the staging area
  // before the pilot turns onto the course axis.
  return Math.max(nearby,approach,staging);
}

export function buildAirTrialMarkers(group,courses){
  const all=courses.map((course,index)=>{
    const tint=new THREE.Color(index?'#ffb367':'#70dae9');
    const active=new THREE.MeshBasicMaterial({color:tint.clone().multiplyScalar(2.6),toneMapped:false});
    const idle=new THREE.MeshBasicMaterial({color:tint,toneMapped:false});
    const gates=course.gates.map((gate,i)=>{
      const marker=new THREE.Group();
      marker.name=course.name+' gate '+(i+1);
      const center=new THREE.Vector3(...gate.center);
      const right=new THREE.Vector3(...gate.right);
      const up=new THREE.Vector3(...gate.up);
      const normal=(gate.normal?new THREE.Vector3(...gate.normal):right.clone().cross(up)).normalize();
      const cue=idle.clone();
      cue.transparent=true;
      cue.depthWrite=false;
      const scale=Math.min(gate.height_m,gate.width_m);
      const thickness=scale*.036;
      const arm=scale*.25;
      const add=(a,b)=>{
        const edge=b.clone().sub(a);
        const piece=new THREE.Mesh(new THREE.BoxGeometry(thickness,thickness,edge.length()),idle);
        piece.position.copy(a.clone().lerp(b,.5));
        piece.quaternion.setFromUnitVectors(new THREE.Vector3(0,0,1),edge.normalize());
        marker.add(piece);
      };
      for(const side of [-1,1])for(const high of [-1,1]){
        const corner=center.clone().addScaledVector(right,side*gate.width_m/2)
          .addScaledVector(up,high*gate.height_m/2);
        add(corner,corner.clone().addScaledVector(right,-side*arm));
        add(corner,corner.clone().addScaledVector(up,-high*arm));
      }
      group.add(marker);
      return {marker,center,normal,cue};
    });
    const start=gates[0]?.center;
    const stagingRange=start&&course.spawn?.length>=2 ?
      Math.hypot(start.x-course.spawn[0],start.y-course.spawn[1],500) : 0;
    return {course,gates,active,idle,tint,stagingRange};
  });
  const update=(timing,camera)=>{
    const position=camera?.position;
    for(const row of all){
      const state=timing?.[row.course.name];
      const next=state?.next??0;
      const underway=state?.start!=null || (state?.start===undefined && next>0);
      for(const [i,gate] of row.gates.entries()){
        const {marker,cue}=gate;
        let material=i===next?row.active:row.idle;
        if(position){
          const opacity=cueOpacity(row,gate,i,next,underway,position);
          cue.opacity=opacity;
          marker.visible=opacity>.007;
          if(!marker.visible)continue;
          cue.color.copy(row.tint).multiplyScalar(underway&&i===next?1.75:i===0&&!underway?1.12:.86);
          material=cue;
        }else marker.visible=true;
        if(marker.children[0].material===material)continue;
        for(const piece of marker.children)piece.material=material;
      }
    }
  };
  update();
  return update;
}
