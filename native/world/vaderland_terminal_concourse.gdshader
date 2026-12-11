shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;

uniform sampler2D slate_tiles : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform int kind;
uniform float night_amount : hint_range(0.0, 1.0) = 0.65;
varying vec3 surveyed;

float hash_grid(vec2 point) {
	vec3 mix_point = fract(point.xyx * vec3(.1031, .1154, .0973));
	mix_point += dot(mix_point, mix_point.yzx + 33.33);
	return fract((mix_point.x + mix_point.y) * mix_point.z);
}

float fine_line(float position, float width) {
	return 1.0 - smoothstep(width, width + max(.0005, fwidth(position)), abs(position));
}

float tile_joint(float position, float size) {
	float seam = abs(fract(position / size + .5) - .5) * size;
	return fine_line(seam, .013) * (1.0 - smoothstep(.18, .8, fwidth(position)));
}

void vertex() {
	surveyed = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 eye = normalize(CAMERA_POSITION_WORLD - surveyed);
	vec3 mirror = reflect(-eye, vec3(0.0, 1.0, 0.0));
	vec2 point = surveyed.xz;
	const vec3 brass = vec3(.32, .190, .086);
	vec3 shade = vec3(.053, .058, .064);
	vec3 glow = vec3(0.0);
	float reflectivity = .16;
	float roughness = .4;
	if (kind == 2) {
		// The ceiling plate is a fixed optical atlas under the existing roof.
		vec2 atlas = (point - vec2(0.0, 303.0)) / 6.05;
		float radius = length(atlas);
		float angle = atan(atlas.y, atlas.x + .0000001);
		float arms = pow(.5 + .5 * cos(angle * 2.0 - log(max(radius, .042)) * 6.77), 5.0);
		float spiral = arms * smoothstep(.03, .20, radius) * (1.0 - smoothstep(.69, .95, radius));
		float center = exp(-radius * 6.3);
		vec2 stars = atlas * 64.0;
		float grain = hash_grid(floor(stars));
		vec2 jitter = vec2(hash_grid(floor(stars) + .79), hash_grid(floor(stars) + 6.7)) * .64 + .18;
		float starsize = length(fract(stars) - jitter);
		float spark = (1.0 - smoothstep(.025, .16, starsize)) * step(.91,grain);
		spark *= 1.0 - smoothstep(.47, 1.25, max(length(dFdx(stars)), length(dFdy(stars))));
		float grid = fine_line(abs(fract(radius * 4.22 + .5) - .5), .003);
		grid += fine_line(sin(angle * 8.0) * radius, .007) * smoothstep(.81, .92, radius);
		shade = vec3(.010, .021, .047) + vec3(.028, .060, .100) * spiral;
		glow = vec3(.07,.145,.281) * spiral * (.58 + .4 * night_amount)
			+ vec3(.33,.130,.076)*center + vec3(.42,.29,.18)*center*center
			+ vec3(.94,.76,.51)*(spark*.52 + grid*.11);
	} else if (kind == 3) {
		float finished = .5 + .5 * sin(surveyed.y * 139.0 + .5 * sin(point.x * 9.3));
		finished = mix(finished,.5,smoothstep(.003,.012,fwidth(surveyed.y)));
		shade = vec3(.038, .058, .086) * (.86 + .25 * finished);
		roughness = .32;
		reflectivity = .42;
	} else if (kind == 4) {
		// The glass-fronted shop holds engraved charts, each in its real frame.
		vec2 q = vec2(point.y * 4.0, surveyed.y * 4.0);
		vec2 cell = fract(q) - .5;
		float radius = length(cell);
		float etch = fine_line(abs(fract(radius * 8.15 + .5) - .5), .016);
		float tide = .5 + .5 * cos(point.y * 3.0 + surveyed.y * 2.2);
		shade = mix(vec3(.025,.045,.074),vec3(.106,.057,.028),tide);
		glow = vec3(.49,.28,.10) * etch * .13;
		roughness = .36;
	} else {
		vec2 origin = kind == 1 ? vec2(-12.0,319.0) : vec2(0.0,303.0);
		vec2 stone_uv = point * mat2(vec2(.468,.164), vec2(-.164,.468));
		vec3 slate = texture(slate_tiles, stone_uv).rgb;
		float vein = .5 + .5*sin(point.x * 1.28 + point.y * 2.71 + .7*sin(point.x*.67-point.y*.95));
		vec2 tile = vec2(point.x*.89 + point.y*.456, point.y*.89 - point.x*.456);
		float row = floor(tile.y / 1.12);
		float joint = max(tile_joint(tile.x + mod(row, 2.0) * 0.88, 1.76), tile_joint(tile.y, 1.12));
		shade = (vec3(.072,.060,.057) + slate * vec3(.29,.25,.28)) * (.9 + .16 * vein - .38 * joint);
		roughness = .245 + .05 * vein;
		float graze = pow(1.0 - clamp(eye.y,.0,1.0), 2.9);
		if (mirror.y > .04) {
			vec2 ceiling = point + mirror.xz * (14.55 - surveyed.y) / max(mirror.y,.035);
			float span = length(ceiling - vec2(0.0,300.0));
			float strip = abs(fract(span/14.0+.5)-.5)*14.0;
			float light = (1.0 - smoothstep(.09,.75,strip)) * (1.0 - smoothstep(72.0,83.0,span));
			glow = vec3(.77,.32,.076) * light * graze * (.26 + .53 * night_amount);
			float atlas = length(ceiling - vec2(0.0,303.0));
			glow += vec3(.065,.115,.235) * exp(-atlas * 0.31) * graze * (.26 + .36 * night_amount);
		}
		if (kind == 1) {
			vec2 q = (point - origin) / vec2(2.85,3.63);
			float distance = length(q);
			float inset = smoothstep(.965, 1.0, distance);
			float marking = fine_line(distance - .947,.007);
			marking += fine_line(distance - .82,.019) * step(.64,fract(atan(q.y,q.x + .0000001)*1.2732395 + .5)) * .55;
			shade = mix(shade * .55 + vec3(.026,.044,.071), brass, min(.83, marking));
			shade = mix(shade,vec3(.13,.09,.065),inset);
			vec2 lamp = point + mirror.xz * .177 / max(mirror.y, .025) - origin;
			float ring = abs(length(lamp / vec2(1.0,.81)) - 1.44);
			glow += vec3(.92,.38,.10) * (1.0 - smoothstep(.016,.16,ring)) * graze * .42;
		} else {
			float rail = fine_line(abs(point.x) - 5.08, .011);
			float inner = fine_line(abs(point.x) - 5.37, .010);
			shade = mix(shade,brass,(rail + inner*.57) * .84);
			glow += vec3(.030,.012,.004) * (rail + inner*.33);
		}
	}
	ALBEDO = shade;
	EMISSION = glow;
	ROUGHNESS = roughness;
	METALLIC = reflectivity;
}
