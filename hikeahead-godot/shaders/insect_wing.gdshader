shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform float u_time = 0.0;

void vertex() {
	float phase = INSTANCE_CUSTOM.x;
	float flap_freq = max(INSTANCE_CUSTOM.y, 4.0);
	float wing_amp = INSTANCE_CUSTOM.z;
	float ax = abs(VERTEX.x);
	if (ax > 0.016) {
		float s = sign(VERTEX.x);
		float ang = sin(u_time * flap_freq + phase) * wing_amp;
		float ca = cos(ang);
		float sa = sin(ang);
		float hx = ax - 0.016;
		float wy = VERTEX.y;
		float nx = ca * hx - sa * wy + 0.016;
		float ny = sa * hx + ca * wy;
		VERTEX.x = nx * s;
		VERTEX.y = ny;
		float nrx = NORMAL.x * s;
		float nry = NORMAL.y;
		NORMAL.x = (ca * nrx - sa * nry) * s;
		NORMAL.y = sa * nrx + ca * nry;
	}
}

void fragment() {
	vec3 col = pow(max(COLOR.rgb, vec3(0.001)), vec3(2.2));
	ALBEDO = col;
	ROUGHNESS = 0.42;
	SPECULAR = 0.48;
	BACKLIGHT = col * 0.35;
}
