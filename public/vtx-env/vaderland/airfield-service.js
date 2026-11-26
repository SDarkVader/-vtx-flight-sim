export const airportServiceFinish = `
uniform sampler2D offices,alloyColor,slateColor;

float servicePanel(vec2 at,vec2 low,vec2 high,vec2 feather){
  vec2 lo=smoothstep(low-feather,low+feather,at);
  vec2 hi=1.-smoothstep(high-feather,high+feather,at);
  return lo.x*lo.y*hi.x*hi.y;
}

vec3 serviceFacade(vec3 N,vec3 view,vec3 local,vec3 dim,vec3 reflected,float direct){
  bool end=abs(N.x)>.5;
  float span=end?dim.y:dim.x;
  float columns=max(2.,floor(span/6.4+.5));
  float firstLevel=min(5.4,dim.z*.52),roofBand=.82;
  float upper=max(1.,dim.z-firstLevel-roofBand);
  float storeys=max(1.,floor(upper/4.25+.5));
  float ht=(local.z+.5)*dim.z;
  bool ground=ht<firstLevel;
  vec2 section=vec2(((end?local.y:local.x)+.5)*columns,(ht-firstLevel)*storeys/upper);
  vec2 dx=dFdx(section),dy=dFdy(section);
  float heightRate=fwidth(ht);
  vec2 bay=floor(section),at=fract(section);
  vec2 aa=clamp((abs(dx)+abs(dy))*.66,vec2(.004),vec2(.12));
  if(ground){at.y=ht/firstLevel;bay.y=-1.;}
  vec2 anchor=floor(p.xy-local.xy*dim.xy+.5);
  float face=dot(N.xy,vec2(3.,7.));
  float identity=hash(anchor);
  float wing=floor(columns*mix(.24,.70,hash(anchor+face)));
  float room=hash(bay+anchor+face);
  float tenancy=hash(vec2(floor((bay.x+1.)/2.),floor((bay.y+1.)/2.))+anchor+face);
  bool core=bay.x==wing;
  bool closed=core || (bay.y>0. && room>.78 && tenancy>.58);
  bool loading=ground && (core || (dim.z<15. && room>.32 && bay.x>0. && bay.x<columns-1.));

  float metre=section.x*span/columns;
  float grain=texture2D(alloyColor,vec2(metre/2.9,ht*.22)).r;
  float streak=noise2(vec2(metre*6.2,ht*.16)+anchor);
  float weather=noise2(vec2(metre*.34,ht*.73)+anchor*.43);
  float joint=(1.-smoothstep(.008,.027+aa.x,min(at.x,1.-at.x)))*.29;
  float floorJoint=1.-smoothstep(.01,.044+aa.y,min(at.y,1.-at.y));
  vec3 graphite=mix(vec3(.040,.061,.083),vec3(.100,.123,.135),identity);
  vec3 alloy=mix(graphite,vec3(.154,.129,.099),float(core)*.53);
  alloy*=(.78+.27*grain)*(.72+.66*direct)*(1.-joint-.18*floorJoint);
  alloy*=1.-smoothstep(.48,.78,streak)*.15*(.47+.53*weather);
  alloy+=reflected*(.035+.061*pow(1.-abs(dot(view,N)),2.));
  float stone=texture2D(slateColor,vec2(metre,ht)/2.6).r;
  vec3 plinth=vec3(.087,.083,.074)*(.68+.62*stone)*(.81+.37*direct);
  vec3 c=mix(alloy,plinth,1.-smoothstep(.89,.99,ht));

  vec2 low=ground?vec2(.12,.32):vec2(.12,.43);
  vec2 high=ground?vec2(.88,.84):vec2(.88,.88);
  if(loading){low.y=.035;high.y=.81;}
  float outer=servicePanel(at,low,high,aa);
  float inner=servicePanel(at,low+vec2(.029,.047),high-vec2(.029,.037),aa);
  float bevel=outer-inner;
  vec3 trim=mix(vec3(.030,.035,.041),vec3(.163,.137,.106),direct+.18*identity);
  c=mix(c,trim*(.67+.38*streak),outer);
  c+=bevel*vec3(.039,.033,.023)*smoothstep(.33,.80,at.y);

  if(closed||loading){
    float ribs=1.-smoothstep(.04,.16,abs(fract(ht/.24)-.5));
    ribs*=1.-smoothstep(.075,.25,heightRate);
    vec3 shutter=mix(vec3(.046,.054,.057),vec3(.104,.088,.065),tenancy);
    shutter*=.77+.34*grain-.20*ribs;
    c=mix(c,shutter+reflected*.055,inner);
  }else{
    vec2 roomSize=high-low-vec2(.058,.084);
    vec2 uv=(at-low-vec2(.029,.047))/roomSize;
    vec3 tangent=end?vec3(0.,1.,0.):vec3(1.,0.,0.);
    vec2 recess=.14*vec2(dot(view,tangent),view.z);
    vec2 inset=clamp(uv-recess,vec2(.025),vec2(.975));
    vec2 tile=floor(vec2(tenancy,room)*vec2(4.,7.));
    vec3 photo=textureGrad(offices,(tile+.065+inset*.87)/vec2(4.,7.),
                          dx*.87/(vec2(4.,7.)*roomSize),dy*.87/(vec2(4.,7.)*roomSize)).rgb;
    float dusk=smoothstep(.05,.75,night);
    float occupied=smoothstep(.31,.74,.78*tenancy+.22*room);
    float time=max(0.,clock)/(208.+room*125.)+room*21.+tenancy*9.;
    float late=mix(hash(bay+anchor+floor(time)),hash(bay+anchor+floor(time)+1.),
                   smoothstep(.84,.98,fract(time)));
    occupied*=mix(1.,.78+.22*late,step(.80,room));
    vec3 lamp=mix(vec3(.72,.86,1.04),vec3(1.19,.76,.40),smoothstep(.19,.78,tenancy*.67+identity*.45));
    float facing=abs(dot(view,N));
    vec3 glass=vec3(.012,.022,.034)+reflected*vec3(.25,.36,.51)*(.45+.45*pow(1.-facing,3.));
    float sillShadow=smoothstep(.04,.23,inset.y);
    float headShadow=1.-.58*smoothstep(.71,1.,inset.y);
    glass+=photo*lamp*(.19+.73*occupied*dusk)*sillShadow*headShadow*(.40+.60*facing);
    float mullion=(1.-smoothstep(.010,.027+aa.x,abs(at.x-.50)));
    float transom=(1.-smoothstep(.012,.03+aa.y,abs(uv.y-.74)))*step(.55,room);
    glass=mix(glass,vec3(.034,.043,.049)+reflected*.085,max(mullion,transom)*.90);
    c=mix(c,glass,inner);
  }
  float crown=smoothstep(dim.z-roofBand,dim.z-.58,ht);
  vec3 fascia=alloy*vec3(.71,.78,.84)+reflected*.057;
  return mix(c,fascia,crown);
}
`;
