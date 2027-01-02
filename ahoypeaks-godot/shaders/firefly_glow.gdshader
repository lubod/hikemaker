shader_type spatial;
render_mode unshaded, cull_back, blend_add, depth_draw_never;

uniform float u_time = 0.0;
uniform float u_night_glow = 0.0;

varying float v_phase;

void vertex() {
	float phase = INSTANCE_CUSTOM.x;
	v_phase = phase;
	if (u_night_glow < 0.02) {
		VERTEX = vec3(0.0);
	} else {
		VERTEX += vec3(
			sin(u_time * 1.4 + phase) * 0.04,
			cos(u_time * 1.8 + phase) * 0.05,
			sin(u_time * 1.1 + phase * 1.7) * 0.03
		);
	}
}

void fragment() {
	float pulse = mix(0.28, 1.0, pow(sin(u_time * 2.4 + v_phase) * 0.5 + 0.5, 1.8)) * u_night_glow;
	float core = pow(max(dot(NORMAL, VIEW), 0.0), 1.6);
	vec3 inst_col = pow(max(COLOR.rgb, vec3(0.01)), vec3(2.2));
	ALBEDO = inst_col * pulse * core * 5.2;
	ALPHA = clamp(pulse * core * 1.4, 0.0, 1.0);
}
