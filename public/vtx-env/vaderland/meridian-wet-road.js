// The existing city streets and the inlaid Night Velocity circuit share the same wet binder.
export const meridianWetRoad = `
  vec3 meridianWetFinish(vec3 tint,vec3 aggregate,float polish,float skyAngle,
                         vec3 sky,float roughness,float night){
    float film=smoothstep(.14,.84,polish);
    float damp=.57+.29*film;
    vec3 binder=mix(vec3(.043,.046,.048),tint,.24);
    binder*=(.75+.57*clamp(aggregate*3.65,vec3(0.),vec3(1.)))*mix(1.12,.60,night);
    binder*=mix(vec3(1.03,1.00,.94),vec3(.93,1.00,1.10),night);
    float fresnel=.028+.972*pow(1.-clamp(skyAngle,0.,1.),5.);
    float reflection=damp*(1.-.52*roughness);
    return binder*(1.-.28*film)+sky*fresnel*reflection;
  }

  vec2 meridianRoadSky(vec3 mirror){
    return vec2(fract(atan(mirror.y,mirror.x)/6.2831853),
      clamp(asin(max(mirror.z,0.))*.63662,.001,.999));
  }
`;
