shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform float u_time = 0.0;
uniform float u_wind_strength = 1.0;
uniform bool u_is_floating = false;

varying vec3 v_world_pos;

void vertex() {
	vec3 origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	if (u_is_floating) {
		// Gentle wave bobbing matched to water_alpine surface amplitude
		float bob = sin(u_time * 1.8 + origin.x * 0.7 + origin.z * 0.55) * 0.016 * clamp(u_wind_strength, 0.6, 2.0) + 0.014;
		float tilt = cos(u_time * 1.4 + origin.z * 0.8) * 0.022 * clamp(u_wind_strength, 0.5, 1.8);
		VERTEX.y += bob + VERTEX.x * tilt;
	} else {
		// Submerged kelp & riverweed: anchor root at y=0, bend upper fronds with world downstream current
		float h_fac = clamp(VERTEX.y, 0.0, 1.8);
		float phase = origin.x * 0.43 + origin.z * 0.37;
		float current_sway = sin(u_time * 1.7 + phase + h_fac * 2.1) * 0.095;
		float cross_sway = cos(u_time * 1.3 + phase * 1.3 + h_fac * 1.7) * 0.065;
		// Stronger downstream (+Z) lean in flowing river (z > 24), transformed from world to local
		float river_flow = smoothstep(20.0, 36.0, origin.z);
		mat3 m3 = mat3(MODEL_MATRIX);
		if (abs(determinant(m3)) > 1e-6) {
			vec3 world_disp = vec3(
				(current_sway + cross_sway * 0.5) * h_fac * (0.75 + river_flow * 0.55),
				0.0,
				(cross_sway + river_flow * 0.24) * h_fac
			);
			VERTEX += inverse(m3) * world_disp;
		}
	}
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 col = pow(max(COLOR.rgb, vec3(0.001)), vec3(2.2));
	if (u_is_floating) {
		// Subtle waxy leaf sheen & radial edge warmth on floating pads/petals
		ALBEDO = col;
		ROUGHNESS = 0.30;
		SPECULAR = 0.54;
	} else {
		// Underwater sunlight caustic shimmer + translucent green/amber backlight
		float c1 = sin(v_world_pos.x * 2.8 + u_time * 1.6) * cos(v_world_pos.z * 2.6 - u_time * 1.3);
		float c2 = sin((v_world_pos.x + v_world_pos.z) * 3.4 - u_time * 2.1);
		float caustic = clamp((c1 * 0.5 + c2 * 0.5) * 0.5 + 0.5, 0.0, 1.0);
		col *= mix(0.84, 1.24, caustic * caustic);
		ALBEDO = col;
		ROUGHNESS = 0.44;
		SPECULAR = 0.42;
		BACKLIGHT = col * 0.38;
	}
}
