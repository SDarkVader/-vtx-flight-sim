shader_type spatial;
render_mode unshaded, shadows_disabled;
uniform float night_amount = 0.;

void fragment() {
	float diffuser = smoothstep(.78,.93,dot(NORMAL,VIEW_MATRIX[1].xyz));
	ALBEDO = vec3(.04,.06,.07) + diffuser * vec3(1.,.68,.37) * (.12 + night_amount * 2.3);
}
