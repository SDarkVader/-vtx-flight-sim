// Filter orthogonal mortar joints over a pixel footprint measured on the paved surface.
export const pavingJoints = `
  float pavingJointCoverage(vec2 metres,vec2 pitch,float jointHalfWidth){
    vec2 pixel=max(fwidth(metres),vec2(.001));
    vec2 edge=abs(fract(metres/pitch+.5)-.5)*pitch;
    vec2 halfPixel=pixel*.5;
    vec2 overlap=min(edge+halfPixel,jointHalfWidth)-max(edge-halfPixel,-jointHalfWidth);
    vec2 coverage=clamp(overlap/pixel,0.,1.);
    vec2 resolved=1.-smoothstep(vec2(.21),vec2(.72),pixel/pitch);
    coverage=mix(2.*jointHalfWidth/pitch,coverage,resolved);
    return 1.-(1.-coverage.x)*(1.-coverage.y);
  }
`;
