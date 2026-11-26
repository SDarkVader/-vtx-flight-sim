import * as THREE from 'three';

const colors=[
  [0.77,0.89,1.00],
  [1.00,0.71,0.43],
  [1.00,0.42,0.32],
  [0.38,0.65,1.00],
];

export const streetLightRange=.24;

// RGB is the ground spill. Alpha marks the emitter itself for wet-road reflections.
// Both are placed in metres by the same verified fixtures.
export function streetLightField(fixtures, bounds, cell=5) {
  const {x0,x1,y0,y1}=bounds;
  const width=Math.ceil((x1-x0)/cell),height=Math.ceil((y1-y0)/cell);
  const pixels=new Uint8Array(width*height*4);
  const scale=255/streetLightRange;
  for(const {x,y,alongX,alongY,inwardX,inwardY,lampHeight,reach,level,tone} of fixtures){
    const centerX=x+inwardX*lampHeight*.65,centerY=y+inwardY*lampHeight*.65;
    const across=Math.min(11,lampHeight+1.2);
    const extentX=Math.hypot(alongX*reach,inwardX*across);
    const extentY=Math.hypot(alongY*reach,inwardY*across);
    const i0=Math.max(0,Math.floor((centerX-extentX-x0)/cell));
    const i1=Math.min(width-1,Math.floor((centerX+extentX-x0)/cell));
    const j0=Math.max(0,Math.floor((centerY-extentY-y0)/cell));
    const j1=Math.min(height-1,Math.floor((centerY+extentY-y0)/cell));
    const tint=colors[tone];
    const sourceRadius=1.6*cell;
    for(let j=Math.max(0,Math.floor((y-sourceRadius-y0)/cell));
      j<=Math.min(height-1,Math.floor((y+sourceRadius-y0)/cell));j++){
      const dy=y0+(j+.5)*cell-y;
      for(let i=Math.max(0,Math.floor((x-sourceRadius-x0)/cell));
        i<=Math.min(width-1,Math.floor((x+sourceRadius-x0)/cell));i++){
        const dx=x0+(i+.5)*cell-x;
        const edge=Math.max(0,1-(dx*dx+dy*dy)/(sourceRadius*sourceRadius));
        const index=(j*width+i)*4+3;
        pixels[index]=Math.max(pixels[index],Math.round(edge*edge*level*255));
      }
    }
    for(let j=j0;j<=j1;j++){
      const dy=y0+(j+.5)*cell-centerY;
      for(let i=i0;i<=i1;i++){
        const dx=x0+(i+.5)*cell-centerX;
        const u=(dx*alongX+dy*alongY)/reach;
        const v=(dx*inwardX+dy*inwardY)/across;
        const radiusSquared=u*u+v*v;
        if(radiusSquared>=1)continue;
        const falloff=(1-radiusSquared)**2;
        const strength=falloff/(1+.9*radiusSquared)*level*.115*scale;
        const index=(j*width+i)*4;
        for(let channel=0;channel<3;channel++){
          pixels[index+channel]=Math.min(255,pixels[index+channel]+Math.round(tint[channel]*strength));
        }
      }
    }
  }
  const texture=new THREE.DataTexture(pixels,width,height,THREE.RGBAFormat);
  texture.magFilter=THREE.LinearFilter;
  texture.minFilter=THREE.LinearMipmapLinearFilter;
  texture.generateMipmaps=true;
  texture.needsUpdate=true;
  return {texture,bounds:new THREE.Vector4(x0,y0,width*cell,height*cell)};
}
