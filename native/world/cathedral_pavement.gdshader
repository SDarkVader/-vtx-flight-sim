shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://world/vtx_palette.gdshaderinc"
#include "res://world/vtx_aggregate.gdshaderinc"

uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 bore; // West and east easting, scene Z centre, altitude of the road.
uniform float clear_height;
uniform float half_width;
uniform float median_half;
uniform float divider;
varying vec3 survey;

float hash_cell(vec2 p) {
	vec3 h = fract(vec3(p.xyx) * 0.1031);
	h += dot(h, h.yzx + 33.33);
	return fract((h.x + h.y) * h.z);
}

float mottling(vec2 p) {
	vec2 corner = floor(p);
	vec2 weight = fract(p);
	weight = weight * weight * (3.0 - 2.0 * weight);
	return mix(mix(hash_cell(corner), hash_cell(corner + vec2(1.0, 0.0)), weight.x),
		mix(hash_cell(corner + vec2(0.0, 1.0)), hash_cell(corner + vec2(1.0)), weight.x), weight.y);
}

float stripes(float distance, float width) {
	return vtx_line(distance,width);
}

void vertex() {
	survey = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float x = survey.x - bore.x;
	float z = survey.z - bore.z;
	vec2 road = vec2(x, z);
	// Road's Cathedral survey projects east/north at 3.17 m per repeat.
	// Scene Z already reverses north for the top-left image origin.
	vec2 uv = survey.xz / 3.17;
	vec3 grit = texture(asphalt, uv).rgb;
	vec2 bump = texture(asphalt_normal, uv).rg * 2.0 - 1.0;
	float rough = texture(asphalt_roughness, uv).r;
	float resolved = vtx_resolve(road);
	float patch = mottling(road * vec2(1.27, 1.95));
	float wet = 0.34 + 0.66 * smoothstep(0.27, 0.69, mottling(uv * vec2(0.92, 0.58)));
	float portal = smoothstep(0.0, 20.0, x) * smoothstep(0.0, 20.0, bore.y - survey.x);
	vec2 aggregate_uv = mat2(vec2(.8,-.6),vec2(.6,.8))*road/7.31;
	vec3 wear = texture(asphalt,aggregate_uv).rgb;
	// Both carriageways have two measured lane centres on each side.
	float lane = divider - median_half;
	float across = abs(abs(z) - divider) - .5 * lane;
	float tracks = abs(across) - min(.96, lane * .22);
	float broad = texture(asphalt_roughness, road * vec2(.038,.35)).r;
	vec4 scan = vtx_aggregate(survey.xz,1.,rough,broad,exp(-tracks*tracks*5.),.76+.22*wet,resolved);
	wet *= .36+.64*scan.y;
	vec3 pavement = mix(grit,wear,.23)*vec3(.175,.197,.23)*(1.12-.32*wet+.17*patch);
	pavement *= clamp(.61+1.6*grit,.64,1.48)*mix(1.,scan.w,.67);
	vec3 viewer = normalize(CAMERA_POSITION_WORLD - survey);
	float slope = vtx_micro_normal(road,scan,resolved);
	vec3 normal = normalize(vec3(bump.x * slope, 1., -bump.y * slope));
	// Keep the long throw of the ceiling reflection on a broader lobe.
	vec3 reflected = reflect(-viewer,normalize(mix(vec3(0.,1.,0.),normal,.17)));
	vec3 bounce = survey + reflected * (clear_height / max(0.022, reflected.y));
	// Integrate the reflected overhead strip over the footprint of the ray.
	// At grazing incidence a single pixel can span several bays.
	float stripe_width = mix(1.35, .62, scan.y);
	float rib = vtx_dash(bounce.x - bore.x + stripe_width*.5, 16., stripe_width);
	rib *= .62 / stripe_width;
	float distance_mask = smoothstep(0., 4., min(bounce.x-bore.x, bore.y-bounce.x));
	float bounded_side = (1.0 - smoothstep(half_width * 0.81, half_width, abs(bounce.z - bore.z)));
	vec3 amber = VTX_AMBER * .79;
	vec3 violet = VTX_LANE_VIOLET * .61;
	vec3 tint = mix(violet, amber, smoothstep(-4.0, 4.0, bounce.z - bore.z));
	float reflected_light = rib * wet * (.89 - .21 * rough) * bounded_side * distance_mask * portal;
	pavement += tint * reflected_light * (0.16 + 0.84 * pow(1.0 - abs(viewer.y), 2.0));
	float wash = exp(-abs(fract(x / 16.0 + 0.5) - 0.5) * 8.0);
	wash = mix(wash,.245,smoothstep(1.,10.,fwidth(x)));
	pavement += mix(violet, amber, smoothstep(-7.0, 7.0, z)) * wash * portal * (0.08 + 0.28 * wet) * grit;
	// Banks at wheel level and the 16 m overhead stations illuminate
	// the same lane positions as the geometry above. Keep the median neutral.
	vec3 side_lamp = mix(violet, amber, smoothstep(-4.0, 4.0, z));
	float wall_distance = max(0.0, half_width - abs(z));
	float wall_wash = exp(-0.54 * wall_distance);
	pavement += (VTX_LANE_CYAN * wall_wash * (0.11 + 0.11 * wet)
		+ side_lamp * (0.018 + 0.21 * wash) * (0.43 + 0.57 * wet)) * (0.36 + 1.94 * grit);
	float median = stripes(abs(z) - median_half, 0.07);
	float road_edge = stripes(abs(z) - half_width + 0.27, 0.09);
	float dash_on = vtx_dash(x, 12., 4.);
	float lane_mark = stripes(abs(z) - divider, 0.09) * dash_on;
	float pigment = vtx_pigment(grit.r,rough,resolved);
	pavement = mix(pavement, vec3(.83,.59,.21)*pigment, .82 * median);
	pavement = mix(pavement, VTX_SKY_FILL*.86* pigment, .86 * max(road_edge,lane_mark));
	float studs = stripes(abs(z) - half_width + .37,.15) * vtx_dash(x+.32,8.,.64);
	NORMAL = normalize(mat3(VIEW_MATRIX)*normal);
	ROUGHNESS = scan.x;
	SPECULAR = mix(.45,.68,scan.y);
	// The enclosed bore receives reflected bank and ceiling light even
	// when the exterior sun is occluded by the real gallery roof.
	ALBEDO = pavement * .31;
	EMISSION = pavement * .81 + mix(violet, amber, step(0.,z)) * studs * .64;
}
