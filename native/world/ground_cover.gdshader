shader_type spatial;
render_mode unshaded, cull_disabled, skip_vertex_transform;
#include "res://world/vaderland_cloud_light.gdshaderinc"
#include "res://world/vaderland_iris_ground.gdshaderinc"
uniform vec3 sun_direction = vec3(-0.873, 0.186, -0.451);
uniform sampler2D bed : filter_nearest, repeat_disable;
uniform sampler2D verge_field : hint_default_black, filter_linear, repeat_disable;
uniform int force_count = 0;
uniform sampler2D sealed : filter_linear, repeat_disable;
uniform sampler2D soil_field : filter_linear_mipmap, repeat_enable;
uniform float soil_pitch;
uniform float map_span;
uniform int cells;
uniform float cell_m;
uniform int far_cells;
uniform float far_cell_m;
uniform float scenery_clock;
uniform float night_amount;
uniform vec4 pressure[8];
varying vec3 tint;

vec3 patch_hash(vec2 grid) {
	vec3 p = fract(vec3(grid.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yzz) * p.zyx);
}

void vertex() {
	// The second, coarser grid grows in underneath the first. Both stay
	// anchored to the survey when the camera moves or changes quality.
	bool outer_grid = INSTANCE_ID >= cells*cells;
	int index = outer_grid ? INSTANCE_ID - cells*cells : INSTANCE_ID;
	int rows = outer_grid ? far_cells : cells;
	float pitch = outer_grid ? far_cell_m : cell_m;
	vec2 anchor = vec2(CAMERA_POSITION_WORLD.x, -CAMERA_POSITION_WORLD.z);
	vec2 cell = floor(anchor/pitch) + vec2(float(index % rows),float(index / rows)) - float(rows/2);
	vec3 rand = patch_hash(cell);
	vec2 p = (cell + rand.xy) * pitch;
	// Reject the square corners, out-of-map sites and all authored hard
	// surfaces before fetching the height, weather or clump fields.
	vec2 uv = p / map_span + 0.5;
	float reach = float(rows/2 - 1) * pitch;
	vec2 eye = p-anchor;
	bool near_site = dot(eye,eye) < reach*reach && max(abs(uv.x-0.5),abs(uv.y-0.5)) < 0.4999;
	vec3 root = vec3(p.x, 0.0, -p.y);
	tint = vec3(0.0);
	// A sealed nearest texel contributes at least 1/4 to a bilinear sample,
	// even at a corner. Stay below that bound and feather only the open side.
	float hard = near_site ? textureLod(sealed,uv,0.0).r : 1.0;
	if (hard < 0.24) {
		float intervals = float(textureSize(bed,0).x-1);
		vec2 grid = uv*intervals;
		ivec2 i = ivec2(floor(grid));
		vec2 f = fract(grid);
		float h0 = texelFetch(bed,i,0).r;
		float h1 = texelFetch(bed,i+ivec2(1,1),0).r;
		float h2 = texelFetch(bed,i+(f.x > f.y ? ivec2(1,0) : ivec2(0,1)),0).r;
		float h = (1.0-max(f.x,f.y))*h0+min(f.x,f.y)*h1+abs(f.x-f.y)*h2;
		root.y = h-0.009;
		float distance_m = length(root-CAMERA_POSITION_WORLD);
		// The mesh fades on both axes. Convert the target leaf area
		// to an edge length so the two tiers overlap through the fade.
		float fade = 1.0-smoothstep(reach*0.64,reach,distance_m);
		if (outer_grid) {
			float overlap = float(cells/2-1)*cell_m;
			fade *= smoothstep(overlap*0.52,overlap*0.89,distance_m);
		}
		float keep = sqrt(fade)*(1.0-smoothstep(580.0,820.0,h));
		// The gradient of the exact supporting triangle in east/north.
		vec2 gradient = vec2(h2-h0,h1-h2)*(intervals/map_span);
		if (f.x <= f.y) { gradient = gradient.yx; }
		float grade = length(gradient);
		keep *= 1.0-smoothstep(0.17,0.38,grade);
		keep *= 1.0-smoothstep(0.0,0.24,hard);
		vec2 iris_q = iris_ground_local(p);
		if (iris_ground_site(iris_q)) {
			float outside_m = iris_ground_profile(iris_q,p.x<1000.0).x;
			keep *= smoothstep(0.18,1.86,outside_m+0.34*(rand.y-0.5));
		}
		if (keep > 0.001) {
			vec2 verge = textureLod(verge_field,uv,0.0).rg;
			float edge_m = 24.0 - 32.0*verge.r;
			float influence = 1.0-smoothstep(2.0,15.0,edge_m);
			float weathering = influence*(1.0-0.62*verge.g);
			float grit = smoothstep(0.045,0.24,grade);
			// Thinner, broken vegetation survives on the rising gravel bank.
			float shoulder = smoothstep(3.0+1.5*grit,8.0+2.0*grit+1.2*(rand.z-.5),edge_m);
			keep *= smoothstep(0.5,2.5,edge_m);
			const mat2 turn = mat2(vec2(0.8,-0.6),vec2(0.6,0.8));
			vec2 flecks = turn*p*(6.35/soil_pitch) + vec2(0.37,0.23);
			float dirt = mix(textureLod(soil_field,p/soil_pitch,0.0).r,
				textureLod(soil_field,flecks,0.0).r,0.35);
			float dry = dirt + 0.175*weathering + 0.075*grit;
			float bare = smoothstep(0.54,0.80,dry);
			float phi = rand.x*TAU;
			mat2 rotate = mat2(vec2(cos(phi),sin(phi)),vec2(-sin(phi),cos(phi)));
			float sun = 1.0-0.47*vtx_cloud_path(root,sun_direction)*(1.0-night_amount);
			float day = mix(1.0,0.095,night_amount);
			vec3 offset;
			// Loose, embedded fragments use the same draw and triangle
			// budget. Only spawn on exposed, worn shoulders on the close grid.
			if (!outer_grid && rand.y < weathering*bare*(0.061+0.24*grit)) {
				vec2 stone = (COLOR.rg-0.5)*vec2(0.173,0.113);
				offset = vec3(stone.x,COLOR.b*0.052,stone.y)*(0.58+0.55*rand.z);
				offset.xz = rotate*offset.xz;
				offset.y += dot(offset.xz,gradient*vec2(1.0,-1.0));
				vec3 chip = mix(vec3(0.095,0.083,0.071),vec3(0.241,0.219,0.184),rand.z);
				tint = chip*(0.33+0.66*COLOR.b+dot(stone,sun_direction.xz)*3.5)
					*(vec3(0.23,0.32,0.47)+vec3(0.94,0.66,0.34)*sun)*day;
			} else {
				// Short, separated straw on exposed banks. Taller soft
				// blades survive in the lee of a hedgerow or retaining wall.
				float cover = 1.0-smoothstep(0.59,0.83,dry+0.085*(rand.y-0.5));
				float t = UV.y;
				offset = VERTEX*(0.68+0.63*rand.z);
				offset.xz = rotate*offset.xz;
				// A wider group at distance retains the projected mass of
				// the meadow. Carry height by blade, not by grid pitch.
				if (outer_grid) {
					// Keep the surveyed exclusion on hard surfaces and verges.
					float spread = .84 * far_cell_m / cell_m;
					offset.xz *= mix(2.05,spread,shoulder*(1.-smoothstep(0.,.16,hard)));
					offset.y *= 1.14;
				}
				offset.y *= 1.0+0.16*verge.g-0.31*weathering-0.20*grit;
				offset.y += dot(offset.xz,gradient*vec2(1.0,-1.0));
				if (t > 0.0) {
					// Ascending into the wind increases fetch. Banks facing
					// away from it and measured obstacles arrest the swell.
					float rise = dot(gradient,vec2(0.92848,0.37139));
					float crest = smoothstep(0.015,0.18,rise);
					float lee = max(smoothstep(0.34,0.88,verge.g),smoothstep(0.055,0.21,-rise));
					float fetch = (1.0+0.64*weathering+0.52*crest)*(1.0-lee);
					float gust = sin(dot(p,vec2(0.55,0.22))-scenery_clock*1.90)
						+ 0.33*sin(p.y*1.68+0.6*p.x-scenery_clock*3.2+UV.x);
					float bow = t*t*(0.019+0.023*cloud_fraction)*fetch*(0.82+gust);
					offset.xz += vec2(0.93,-0.37)*bow;
					offset.y -= 0.22*abs(bow);
					for (int j = 0; j < force_count; ++j) {
						vec4 source = pressure[j];
						if (source.w > 0.0) {
							vec2 dir = p-source.xy;
							float radius = length(dir);
							float k = source.w*(1.0-smoothstep(0.0,source.z,radius));
							offset.xz += 0.148*t*k*vec2(dir.x,-dir.y)/max(0.14,radius);
							offset.y *= 1.0-0.85*k;
						}
					}
				}
				float straw = smoothstep(0.42,0.77,dry-0.075*verge.g);
				vec3 fresh = mix(vec3(0.040,0.093,0.028),vec3(0.105,0.166,0.042),rand.z);
				vec3 straw_leaf = mix(vec3(0.14,0.139,0.044),vec3(0.265,0.221,0.087),UV.x);
				vec3 leaf = mix(fresh,straw_leaf,clamp(straw+(UV.x-0.5)*0.28,0.0,1.0));
				float facing = dot(offset.xz,sun_direction.xz)/max(0.012,length(offset.xz));
				float rim = 0.50+0.40*abs(facing)+0.14*max(facing,0.0);
				vec3 light = vec3(0.26,0.39,0.63)+vec3(1.93,0.99,0.49)*sun*(0.10+0.31*rim);
				tint = leaf*light*(0.37+0.95*t)*day;
				// Keep scattered short straw visible at the gravel transition.
				offset *= sqrt(cover*shoulder);
			}
			root += offset*keep;
		}
	}
	VERTEX = (VIEW_MATRIX * vec4(root,1.0)).xyz;
}

void fragment() {
	ALBEDO = tint;
}
