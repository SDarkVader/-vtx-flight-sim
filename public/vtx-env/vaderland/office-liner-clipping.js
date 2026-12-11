// The retained outer architecture needs the same opening in colour, depth and normal passes.
// Partition against a convex 128-sided bore. Each plane emits only the first rejected part.
export function clipOfficeInterior(batch,center) {
  const halfLength=28.8, radius=14.855, facets=128;
  const planes=[[1,0,0,halfLength],[-1,0,0,halfLength]];
  const apothem=radius*Math.cos(Math.PI/facets);
  for(let i=0;i<facets;i++){
    const a=(i+.5)*2*Math.PI/facets;
    planes.push([0,Math.cos(a),Math.sin(a),apothem]);
  }
  const result={xyz:[],normals:[],uv:[],civicWall:batch.civicWall?[]:null,spans:[]};
  const vertex=index=>[
    ...batch.xyz.slice(index*3,index*3+3),...batch.normals.slice(index*3,index*3+3),
    ...batch.uv.slice(index*2,index*2+2),...(batch.civicWall?.slice(index*4,index*4+4)??[]),
  ];
  function emit(polygon){
    for(let j=1;j+1<polygon.length;j++){
      for(const v of [polygon[0],polygon[j],polygon[j+1]]){
        result.xyz.push(...v.slice(0,3));
        result.normals.push(...v.slice(3,6));
        result.uv.push(...v.slice(6,8));
        if(result.civicWall)result.civicWall.push(...v.slice(8));
      }
    }
  }
  let base=0;
  for(const span of batch.spans){
    for(let i=base*3;i<span.end*3;i+=3){
      let polygon=[vertex(i),vertex(i+1),vertex(i+2)];
      for(const [x,y,z,limit] of planes){
        const signed=polygon.map(v=>
          x*(v[0]-center[0])+y*(v[1]-center[1])+z*(v[2]-center[2])-limit);
        if(signed.every(d=>d<=0))continue;
        if(signed.every(d=>d>=0)){emit(polygon);break;}
        const interior=[],exterior=[];
        for(let j=0;j<polygon.length;j++){
          const next=(j+1)%polygon.length,a=signed[j],b=signed[next];
          const v=polygon[j];
          if(a<=0)interior.push(v);
          if(a>=0)exterior.push(v);
          if((a<0&&b>0)||(a>0&&b<0)){
            const t=a/(a-b),other=polygon[next];
            const crossing=v.map((value,axis)=>value+t*(other[axis]-value));
            interior.push(crossing);
            exterior.push(crossing);
          }
        }
        emit(exterior);
        polygon=interior;
      }
    }
    base=span.end;
    result.spans.push({end:result.xyz.length/9,id:span.id});
  }
  return result;
}
