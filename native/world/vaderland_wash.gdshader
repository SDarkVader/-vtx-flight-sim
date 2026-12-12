shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never;
#include "res://world/vaderland_haze.gdshaderinc"
#include "res://world/vaderland_water_depth.gdshaderinc"

uniform float night_amount;
uniform vec3 sun_direction;
uniform float scenery_time;

void fragment() {
	vec2 survey = vec2(site.x, -site.z);
	float footprint = max(length(dFdx(survey)),length(dFdy(survey)));
	vec2 bed = water_bed(survey);
	if (bed.y >= 55.0) { discard; }
	float depth = water_depth(bed.x,SCREEN_UV,INV_PROJECTION_MATRIX,CAMERA_POSITION_WORLD);
	if (depth <= 0.0 || depth >= 1.75) { discard; }
	float warp = swell(survey*0.033);
	float cross_bend = swell(survey*vec2(0.058,0.037)+17.0)-0.5;
	// Keep shoal breakers local to surveyed banks. Deep harbour walls stay clear.
	float near_shore = 1.0 - smoothstep(21.0, 55.0, bed.y);
	float wash = swell(survey * 0.19 + vec2(0.13, -0.11) * scenery_time);
	// Bend the breaker in survey space. The shallower the water, the closer
	// the fragments lie to the bank, even on a long, straight terrain cut.
	vec2 rotated = vec2(dot(survey, vec2(0.8, -0.6)), dot(survey, vec2(0.6, 0.8)));
	float curl = swell(rotated * 0.58 + vec2(-0.14, 0.08) * scenery_time + 1.40 * vec2(wash, warp));
	curl = mix(curl, 0.5, smoothstep(0.42, 1.38, footprint));
	float detail = 1.0 - smoothstep(0.16, 0.48, footprint);
	float lace = 0.5;
	float grain = 0.5;
	if (detail > 0.0) {
		lace = swell(survey * 1.73 + vec2(0.15, 0.20) * scenery_time + 1.16 * vec2(curl, wash));
		lace = mix(0.5, lace, detail);
		if (footprint < 0.20) {
			grain = swell(rotated * 4.63 + vec2(0.43, -0.19) * scenery_time + 0.87 * vec2(lace, curl));
			grain = mix(grain, 0.5, smoothstep(0.056, 0.20, footprint));
		}
	}

	float crest = 0.32 + 0.15 * sin(scenery_time * 1.2 + warp * 8.0 + cross_bend * 3.6)
		+ 0.26 * (wash - 0.5) + 0.23 * (curl - 0.5) + 0.095 * (lace - 0.5);
	float energy = smoothstep(0.25, 0.77, wash * 0.52 + curl * 0.48);
	float span = 0.072 + 0.13 * energy;
	float front = 1.0 - smoothstep(0.0, span, abs(depth - crest));
	float trail = 1.0 - smoothstep(0.0, span * 1.4, abs(depth - crest - span * 0.91));

	// Porous crests leave broken threads on the deeper side. Fade the
	// threads themselves before the small cells average to a solid stripe.
	float froth = smoothstep(0.34, 0.74, lace * 0.54 + grain * 0.46);
	float ridge = detail * (1.0 - smoothstep(0.01, 0.16, abs(lace + 0.32 * (grain - 0.5) - 0.5)));
	float body = front * (0.05 + 0.72 * froth + 0.29 * ridge);
	float wisp = trail * (0.07 * froth + ridge * (0.08 + 0.34 * grain));
	float edge = smoothstep(0.025, 0.145, depth) * (1.0 - smoothstep(0.72, 1.75, depth));
	float cover = near_shore * edge * min(0.50, (body + wisp) * energy * 0.63);
	vec3 tint = vec3(0.71, 0.81, 0.79) * mix(0.96, 0.27, night_amount) * (0.73 + 0.30 * max(sun_direction.y, 0.0));
	ALBEDO = vtx_aerial_haze(tint,site,CAMERA_POSITION_WORLD,night_amount);
	ALPHA = cover;
}
