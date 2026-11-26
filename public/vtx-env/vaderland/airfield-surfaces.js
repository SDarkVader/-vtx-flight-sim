import {pavingJoints} from './paving-joints.js';

export function surveyedAirfieldFinish(lightCount) {
  return `
    uniform sampler2D asphaltNormal,slateColor,slateNormal;
    uniform vec3 mainRunway;
    ${lightCount ? `uniform vec3 canopyLamp[${lightCount}];` : ''}
    ${pavingJoints}

    vec3 surveyedPavement(vec3 world,float surface){
      vec2 uv=world.xy;
      vec2 oblique=mat2(.922,-.388,.388,.922)*uv;
      float weather=noise2(oblique*.045+.38);
      float patches=noise2(uv*.014+vec2(8.1,13.7));
      float aggregate=texture2D(asphaltColor,oblique/5.34).r;
      float grain=smoothstep(.05,.44,aggregate);
      float damp=.42+.32*smoothstep(.19,.81,weather);
      bool slab=surface>.5&&surface<1.5;
      bool track=surface>1.5&&surface<2.5;
      bool flags=surface>2.5;
      vec3 color=mix(vec3(.048,.057,.062),vec3(.089,.092,.086),patches);
      color*=.78+.39*grain+.16*weather;
      if(slab){
        float joint=pavingJointCoverage(uv,vec2(12.2,9.1),.027);
        color=mix(vec3(.145,.145,.132),vec3(.238,.223,.195),patches);
        color*=(.85+.22*grain+.14*weather)*(1.-.22*joint);
      }else if(flags){
        float cut=pavingJointCoverage(uv,vec2(2.2,1.10),.018);
        vec3 stone=texture2D(slateColor,oblique/3.9).rgb;
        color=mix(vec3(.086,.099,.104),vec3(.197,.171,.135),patches);
        color*=(.78+.58*clamp(stone*2.15,vec3(0.),vec3(1.)))*(1.-.29*cut);
        damp+=.15;
      }else if(track){
        float fromEnd=min(uv.x-mainRunway.x,mainRunway.y-uv.x);
        float landingZone=smoothstep(64.,210.,fromEnd)*(1.-smoothstep(468.,1030.,fromEnd));
        float tyre=(abs(uv.y-mainRunway.z)-3.8)*.39;
        float wheelTracks=exp(-tyre*tyre);
        float rubber=.57+.43*noise2(vec2(uv.x*.058,uv.y*.43));
        color*=1.-.38*landingZone*wheelTracks*rubber;
        damp*=.63;
      }
      vec3 V=normalize(cameraPosition-world);
      vec2 grit=(flags?texture2D(slateNormal,oblique/3.9).rg:texture2D(asphaltNormal,oblique/5.34).rg)*2.-1.;
      vec3 N=normalize(vec3(grit*(track?.055:flags?.11:.079),1.));
      vec3 sky=skySample(clouds,reflect(-V,N));
      float fresnel=.03+.97*pow(1.-max(0.,dot(N,V)),5.);
      color=color*(1.-damp*.22)+sky*fresnel*damp*(track?.13:flags?.31:.20);
      ${lightCount ? `
      if(!track&&abs(uv.x)<92.&&uv.y>-496.&&uv.y<-349.){
        vec3 reflected=vec3(0.);
        for(int i=0;i<${lightCount};i++){
          vec3 delta=canopyLamp[i]-world;
          vec3 H=normalize(normalize(delta)+V);
          float glint=pow(clamp(dot(N,H),0.,1.),flags?96.:48.);
          reflected+=vec3(1.1,.60,.25)*glint/(1.+.036*dot(delta,delta));
        }
        color+=reflected*damp*(.11+.62*night);
      }` : ''}
      return color;
    }
  `;
}
