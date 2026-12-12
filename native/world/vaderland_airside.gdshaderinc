// Directional shadow, base occlusion and the local pavement response to
// the airside work lights. Only evaluated on the immediate airport ground.
uniform vec4 service_bounds[8]; // surveyed east, north, half-width, half-depth
uniform float service_height[8];
uniform bool service_yard = false;

float air_stripe(float offset, float radius, float px) {
	float width = max(.016,px*.58);
	return (1.-smoothstep(radius-width,radius+width,abs(offset))) * min(1.,2.*radius/width);
}

vec3 airside_ground(vec3 base, vec2 xy, vec3 sun, float night, float pixel, bool lawn) {
	if (!service_yard || abs(xy.x)>490. || abs(xy.y)>401.) { return base; }
	// Clip the ray against the survey prisms. A soft penumbra at the far
	// end avoids a second hard-edged silhouette over a sloping roof.
	vec2 inv = 1./(vec2(sun.x,-sun.z)+vec2(.000012));
	float shadow = 0.;
	float contact = 0.;
	float stoop = 0.;
	float line_mask = 0.;
	float wear = 0.;
	vec3 lights = vec3(0.);
	for (int i=0;i<8;++i) {
		vec4 parcel = service_bounds[i];
		if (service_height[i]<=0.) { continue; }
		vec2 uv = xy-parcel.xy;
		vec2 q = abs(uv)-parcel.zw;
		float r = i==6 ? 3.0 : 1.8;
		float meters = length(max(q+r,vec2(0.)))-r;
		vec2 slabs = -uv*inv;
		vec2 reach = (parcel.zw-(i==6 ? 1.2 : .35))*abs(inv);
		float near_t = max(0.,max(slabs.x-reach.x,slabs.y-reach.y));
		float far_t = min(service_height[i]/max(sun.y,.18),min(slabs.x+reach.x,slabs.y+reach.y));
		shadow=max(shadow,smoothstep(-.33,1.73+near_t*.092,far_t-near_t));
		if (meters>22.) { continue; }
		contact=max(contact,1.-smoothstep(-.8,3.6,meters));
		float iso = max(0.,meters);
		bool flank=q.x>q.y;
		float extent=flank ? parcel.w : parcel.z;
		float along=flank ? uv.y : uv.x;
		float n=max(3.,round(extent*2./(i==4?5.1:(i==0?10.2:8.5))));
		float pitch=(2.*extent-1.2)/n;
		float fitting = abs(mod(along+extent-.6+pitch*.5,pitch)-pitch*.5);
		float lamp2 = fitting*fitting+(iso-1.4)*(iso-1.4)*.47;
		float outlet = 1./(1.+lamp2*.47);
		float halo = max(0.,1.-iso/17.);
		halo *= halo;
		vec3 hue=flank && uv.x>0. ? vec3(.31,.65,1.) : vec3(1.,.51,.205);
		lights+=hue*(.236*outlet+.050)*halo;
		float path = 1.-smoothstep(3.3,3.8,meters);
		stoop=max(stoop,path);
		line_mask=max(line_mask,air_stripe(meters-3.07,.073,pixel));
		if (i==0 || i==1) {
			float bay = (1.-smoothstep(9.8,10.14,iso))*(1.-smoothstep(extent-.8,extent,abs(along)));
			line_mask=max(line_mask,bay*air_stripe(fitting,.076,pixel));
			wear=max(wear,bay*(1.-smoothstep(.18,.73,abs(fitting-pitch*.5+1.25))));
		}
	}
	// Tint only the existing verge under the eaves. No road or driveable
	// surface is added, and the original survey remains the contact source.
	if (lawn && stoop>0.) {
		float joint=min(abs(mod(xy.x+.6,1.2)-.6),abs(mod(xy.y+.41,.82)-.41));
		vec3 step_color=vec3(.113,.128,.147)*mix(1.,.24,night)*(1.-.42*air_stripe(joint,.017,pixel));
		base=mix(base,step_color,stoop*.88);
	}
	base *= 1.-.25*wear;
	base=mix(base,vec3(.57,.385,.15)*mix(1.,.47,night),line_mask*.76);
	// The tree inside the west apron is a real surveyed cylinder. Keep it
	// visible and protect its footprint with an inset grated planting ring.
	float island=distance(xy,vec2(-136.4954,-70.88559));
	if (!lawn && island<5.0) {
		float grate=1.-smoothstep(2.67,2.85,island);
		base=mix(base,vec3(.039,.045,.046)*(1.-.54*air_stripe(mod(island,.31)-.155,.04,pixel)),grate);
		base=mix(base,vec3(.51,.38,.174),air_stripe(island-3.22,.14,pixel));
		contact=max(contact,1.-smoothstep(1.,4.,island));
	}
	// Hangar A has independent soffit lamps and shielded edge lights.
	vec2 hangar=abs(xy-vec2(85.,45.));
	if (hangar.x<39. && hangar.y<29.) {
		float roof=(1.-smoothstep(22.,24.,hangar.x))*(1.-smoothstep(16.45,17.8,hangar.y));
		shadow=max(shadow,roof);
		float doors=1.-smoothstep(.3,11.,abs(hangar.x-23.));
		float edge=1.-smoothstep(.1,6.4,abs(hangar.y-15.8));
		float rib=abs(mod(xy.x-62.+2.875,5.75)-2.875);
		float lamp=1./(1.+rib*rib*.35);
		lights+=vec3(1.,.62,.34)*roof*(.043+.084*lamp);
		lights+=(xy.y>45.?vec3(1.,.41,.12):vec3(.23,.43,1.))*edge*(.39*doors+.15*roof*lamp);
	}
	base *= mix(vec3(1.),vec3(.44,.55,.72),shadow*(1.-night));
	base *= 1.-.42*contact;
	return base + lights*(.064+1.25*night);
}
