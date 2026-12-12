// Survey east/north. Both faces share the axis at E1000 N-325. Positive
// local x runs outwards from the two door datums E968.45 and E1031.55.
vec2 iris_ground_local(vec2 p) {
	return vec2(abs(p.x - 1000.0) - 31.55, p.y + 325.0);
}

bool iris_ground_site(vec2 q) {
	return q.x > -4.0 && q.x < 20.0 && q.y > -32.0 && q.y < 41.0;
}

float iris_round_bed(vec2 delta, vec2 half_m, float radius) {
	vec2 v = abs(delta) - half_m + radius;
	return length(max(v, vec2(0.0))) + min(max(v.x,v.y),0.0) - radius;
}

// Shared by the ground and tuft roots. Return signed distance to the
// outer bedding, clearance to the masonry and the stair landing distance.
vec3 iris_ground_profile(vec2 q, bool west) {
	// Curved sweep follows the ring into the two glazed wing plinths.
	float fan = max(length(q + vec2(5.5,0.0)) - 15.2, -q.x - 1.1);
	float wings = iris_round_bed(q - vec2(2.85,5.45),vec2(2.55,32.15),1.25);
	// The end ribs land at N-351.27 and N-290.60.
	float feet = iris_round_bed(vec2(q.x-2.85,abs(q.y-4.065)-30.335),vec2(3.55,1.6),0.85);
	float edge = min(fan,min(wings,feet));
	float wall = mix(0.96,2.88,smoothstep(11.8,12.5,abs(q.y)));
	float contact_m = max(q.x-wall,max(-26.3-q.y,q.y-37.0));
	float landing = 100.0;
	if (west) {
		// Records stair starts at E954.959, N-344. Its 3.2 m wide tread
		// opens onto a swept landing and a short connection to the footway.
		vec2 toe = q-vec2(13.49,-19.0);
		float stair = iris_round_bed(toe+vec2(5.55,0.0),vec2(5.55,1.6),0.04);
		landing = iris_round_bed(toe+vec2(3.9,0.0),vec2(7.5,2.38),1.22);
		float walk = iris_round_bed(toe-vec2(1.86,-3.9),vec2(1.74,5.08),1.12);
		landing = min(landing,walk);
		edge = min(edge,landing);
		contact_m = min(contact_m,stair);
	}
	return vec3(edge,contact_m,landing);
}
