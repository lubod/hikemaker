shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_normal_tex = true;
uniform float color_tint_strength = 1.0;
uniform float alpha_cut = 0.36;
uniform float luma_cut = 0.0;
uniform float u_time = 0.0;
uniform float u_wind_time = 0.0;
uniform float wind_strength = 0.18;
uniform float u_cloud_strength = 0.42;
uniform float u_wetness = 0.0;
uniform float u_snow_cover = 0.0;
uniform vec3 foliage_vitality = vec3(0.74, 0.88, 0.64);
uniform vec3 u_player_pos = vec3(0.0, -999.0, 0.0);
uniform bool u_open_view = false; // no boughs between the camera and the hiker

varying vec3 v_world_pos;
varying float v_up;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

void vertex() {
	mat3 m3 = mat3(MODEL_MATRIX);
	float mdet = determinant(m3);
	bool m_valid = abs(mdet) > 1e-6;
	vec3 inst_pos = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float h_weight = smoothstep(0.05, 1.2, VERTEX.y) * 0.25 + smoothstep(0.3, 6.5, VERTEX.y) * 0.75;
	float phase = inst_pos.x * 0.23 + inst_pos.z * 0.19;
	float gust = sin(u_wind_time * 1.4 + phase) * 0.6 + sin(u_wind_time * 3.1 + phase * 2.2 + inst_pos.x * 0.45) * 0.4;
	if (m_valid) {
		mat3 inv_m3 = inverse(m3);
		vec3 wind_world = vec3(
			gust * wind_strength * h_weight,
			0.0,
			cos(u_wind_time * 1.2 + phase * 0.8) * wind_strength * 0.45 * h_weight
		);
		VERTEX += inv_m3 * wind_world;
		if (VERTEX.y < 1.6) {
			vec3 wp_pre = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
			vec2 d_xz = wp_pre.xz - u_player_pos.xz;
			float pd = length(d_xz);
			float y_close = 1.0 - smoothstep(0.4, 2.2, abs(wp_pre.y - u_player_pos.y));
			if (pd < 1.35 && pd > 0.01 && y_close > 0.01) {
				float push = (1.0 - smoothstep(0.15, 1.35, pd)) * y_close * clamp(VERTEX.y, 0.0, 1.0);
				vec2 p_dir = d_xz / pd;
				VERTEX += inv_m3 * vec3(p_dir.x * 0.28 * push, -0.08 * push, p_dir.y * 0.28 * push);
			}
		}
	}
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn_raw = MODEL_NORMAL_MATRIX * NORMAL;
	vec3 wn = length(wn_raw) > 1e-5 ? normalize(wn_raw) : vec3(0.0, 1.0, 0.0);
	v_up = clamp(abs(wn.y) * 0.72 + (1.0 - UV.y) * 0.45, 0.0, 1.0);
}

void fragment() {
	if (u_open_view && !IN_SHADOW_PASS) {
		vec3 axis = u_player_pos + vec3(0.0, 1.1, 0.0) - CAMERA_POSITION_WORLD;
		vec3 from_cam = v_world_pos - CAMERA_POSITION_WORLD;
		float t = clamp(dot(from_cam, axis) / max(dot(axis, axis), 0.01), 0.0, 1.0);
		float gap = distance(from_cam, axis * t);
		// In the first person the camera is in the head of the hiker and only the nearest needles have to go
		float wide = min(2.6, 0.4 + 0.6 * length(axis));
		if (gap < mix(wide, 1.0, t) * (0.75 + 0.25 * hash21(floor(FRAGCOORD.xy)))) {
			discard;
		}
	}
	vec4 tex = texture(albedo_tex, UV);
	float lin_luma_cut = pow(max(luma_cut, 0.0), 2.2);
	float tex_a = (luma_cut > 0.001) ? smoothstep(lin_luma_cut, lin_luma_cut + 0.025, dot(tex.rgb, vec3(0.299, 0.587, 0.114))) : tex.a;
	ALPHA = (alpha_cut > 0.001 || luma_cut > 0.001) ? tex_a : 1.0;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;

	float n = noise2(v_world_pos.xz * 0.0038 + vec2(u_time * 0.008, u_time * 0.003));
	float c_shadow = smoothstep(0.48, 0.76, n);

	vec3 col = tex.rgb * mix(vec3(1.0), COLOR.rgb, color_tint_strength) * foliage_vitality * mix(0.68, 1.08, v_up) * mix(1.0, 0.65, c_shadow * u_cloud_strength);
	col *= mix(1.0, 0.78, u_wetness * 0.65);
	float frost = clamp(u_snow_cover * smoothstep(0.46, 0.94, v_up) * 0.68, 0.0, 0.70);
	col = mix(col, vec3(0.92, 0.95, 0.99), frost);

	ALBEDO = col;
	if (use_normal_tex) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
		NORMAL_MAP_DEPTH = 0.85;
	}
	ROUGHNESS = clamp(mix(0.78, 0.42, u_wetness) - frost * 0.12, 0.28, 0.88);
	SPECULAR = mix(0.25, 0.62, max(u_wetness, frost * 0.45));
	vec3 sss_col = mix(col, col * vec3(0.96, 1.24, 0.68), 0.48);
	BACKLIGHT = sss_col * (0.95 + 0.35 * (1.0 - c_shadow * u_cloud_strength)) * (1.0 - frost * 0.72);
}
