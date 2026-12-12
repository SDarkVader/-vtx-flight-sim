uniform sampler2D bed_elevation : filter_nearest, repeat_disable;
uniform vec3 bed_grid;
varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float sample_hash(vec2 cell) {
	vec3 v = fract(vec3(cell.xyx) * 0.1031);
	v += dot(v, v.yzx + 33.33);
	return fract((v.x + v.y) * v.z);
}

float swell(vec2 p) {
	vec2 cell = floor(p);
	vec2 weight = fract(p);
	weight = weight * weight * (3.0 - 2.0 * weight);
	return mix(mix(sample_hash(cell), sample_hash(cell + vec2(1.0, 0.0)), weight.x),
		mix(sample_hash(cell + vec2(0.0, 1.0)), sample_hash(cell + vec2(1.0)), weight.x), weight.y);
}

// Use the same diagonal as the surveyed terrain. Bilinear sampling produces
// a second, mismatched shoreline when dry ground crosses a grid cell.
vec2 water_bed(vec2 survey) {
	vec2 limit = vec2(textureSize(bed_elevation, 0)) - 1.0001;
	vec2 grid = clamp((survey - bed_grid.xy) * bed_grid.z, vec2(0.0), limit);
	ivec2 cell = ivec2(floor(grid));
	vec2 part = fract(grid);
	vec2 first = texelFetch(bed_elevation, cell, 0).rg;
	vec2 last = texelFetch(bed_elevation, cell + ivec2(1), 0).rg;
	if (part.x > part.y) {
		vec2 middle = texelFetch(bed_elevation, cell + ivec2(1, 0), 0).rg;
		return first * (1.0 - part.x) + middle * (part.x - part.y) + last * part.y;
	}
	vec2 middle = texelFetch(bed_elevation, cell + ivec2(0, 1), 0).rg;
	return first * (1.0 - part.y) + middle * (part.y - part.x) + last * part.x;
}


// The terrain is the lower bound. The resolved opaque depth also sees
// submerged rock, pier footings and the shingle shoulder. Its linearized
// distance can only shorten the optical path, never flood a dry triangle.
uniform sampler2D opaque_depth : hint_depth_texture, filter_nearest, repeat_disable;

float water_depth(float bed_y, vec2 uv, mat4 inv_projection, vec3 eye) {
	float d = texture(opaque_depth,uv).r;
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	d = d*2.0-1.0;
	#endif
	vec4 point = inv_projection * vec4(uv*2.0-1.0,d,1.0);
	float clearance = length(point.xyz) / max(point.w,0.000001) - distance(site,eye);
	return min(site.y - bed_y, max(0.0,clearance));
}
