shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float u_wind_time = 0.0;
uniform float wind_strength = 0.24;
uniform float fade_start = 60.0;
uniform float fade_end = 98.0;
uniform float u_wetness = 0.0;
uniform float u_snow_cover = 0.0;
uniform float u_petal_preserve = 0.0;
uniform vec3 u_player_pos = vec3(0.0, -999.0, 0.0);

varying float v_tip;
varying float v_dist;
varying vec3 v_world_pos;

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
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_tip = clamp(1.0 - UV.y, 0.0, 1.0);
	if (m_valid) {
		mat3 inv_m3 = inverse(m3);
		float gust = sin(u_wind_time * 1.45 + wp.x * 0.08 + wp.z * 0.06) * 0.55
			+ sin(u_wind_time * 2.3 + wp.x * 0.24 + wp.z * 0.18) * 0.30
			+ cos(u_wind_time * 3.8 + wp.x * 0.48 - wp.z * 0.34) * 0.15;
		vec3 wind_world = vec3(gust * wind_strength * v_tip * v_tip, 0.0, gust * wind_strength * 0.45 * v_tip * v_tip);
		VERTEX += inv_m3 * wind_world;

		vec2 d_xz = wp.xz - u_player_pos.xz;
		float pd = length(d_xz);
		float y_close = 1.0 - smoothstep(0.4, 2.2, abs(wp.y - u_player_pos.y));
		if (pd < 1.35 && pd > 0.01 && y_close > 0.01) {
			float push = (1.0 - smoothstep(0.15, 1.35, pd)) * y_close * v_tip * v_tip;
			vec2 p_dir = d_xz / pd;
			VERTEX += inv_m3 * vec3(p_dir.x * 0.48 * push, -0.18 * push, p_dir.y * 0.48 * push);
		}
	}
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_dist = distance(v_world_pos.xz, CAMERA_POSITION_WORLD.xz);
	vec3 n_mix = mix(NORMAL, vec3(0.0, 1.0, 0.0), 0.68);
	NORMAL = length(n_mix) > 1e-5 ? normalize(n_mix) : vec3(0.0, 1.0, 0.0);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	float dist_alpha = 1.0 - smoothstep(fade_start, fade_end, v_dist);
	ALPHA = tex.a * dist_alpha;
	ALPHA_SCISSOR_THRESHOLD = 0.18;

	vec3 blade_tex = pow(max(tex.rgb, vec3(0.01)), vec3(0.74)) * 1.06;
	float p_var = noise2(v_world_pos.xz * 0.018);
	float dry_var = noise2(v_world_pos.xz * 0.028 + vec2(4.2, -3.7));
	float clov_var = noise2(v_world_pos.xz * 0.085);
	vec3 pasture_match = mix(vec3(0.34, 0.52, 0.24), vec3(0.54, 0.56, 0.28), p_var);
	pasture_match = mix(pasture_match, vec3(0.60, 0.53, 0.30), smoothstep(0.56, 0.84, dry_var) * 0.34);
	pasture_match = mix(pasture_match, vec3(0.22, 0.39, 0.18), smoothstep(0.55, 0.85, clov_var) * 0.38);

	vec3 root_col = pasture_match * vec3(0.34, 0.42, 0.28);
	vec3 grass_tip = blade_tex * mix(vec3(1.0), COLOR.rgb, 0.30) * pasture_match * 0.90;
	grass_tip = mix(grass_tip, grass_tip * vec3(1.12, 1.06, 0.78), smoothstep(0.62, 1.0, v_tip) * (0.18 + 0.32 * dry_var));
	vec3 grass_col = mix(root_col, grass_tip, smoothstep(0.0, 0.52, v_tip));
	vec3 petal_col = mix(root_col * 1.15, COLOR.rgb * 1.08, smoothstep(0.32, 0.68, v_tip));
	vec3 col = mix(grass_col, petal_col, u_petal_preserve);
	col *= mix(1.0, 0.76, u_wetness * 0.65);
	float frost = clamp(u_snow_cover * smoothstep(0.35, 0.95, v_tip) * 0.78, 0.0, 0.82);
	col = mix(col, vec3(0.88, 0.93, 0.98), frost);
	ALBEDO = col;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = 0.42;
	ROUGHNESS = clamp(mix(0.76, 0.42, u_wetness) - frost * 0.12, 0.30, 0.85);
	SPECULAR = mix(0.25, 0.58, max(u_wetness, frost * 0.4));
	BACKLIGHT = col * vec3(1.06, 1.08, 0.70) * 0.48 * (1.0 - frost * 0.6);
}
