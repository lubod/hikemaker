shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D orm_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_normal_tex = true;
uniform bool use_orm_tex = true;
uniform bool use_ao_from_orm = true;
uniform float moss_amount = 0.35;
uniform vec3 base_tint = vec3(1.0);
uniform float color_tint_strength = 0.28;
uniform float rock_desat = 0.0;
uniform float u_time = 0.0;
uniform float u_cloud_strength = 0.42;
uniform float u_wetness = 0.0;
uniform float u_snow_cover = 0.0;
uniform float u_water_y = 7.5;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec3 v_color;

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
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn_raw = MODEL_NORMAL_MATRIX * NORMAL;
	v_world_normal = length(wn_raw) > 1e-5 ? normalize(wn_raw) : vec3(0.0, 1.0, 0.0);
	v_color = COLOR.rgb;
}

void fragment() {
	vec3 wn = length(v_world_normal) > 1e-5 ? normalize(v_world_normal) : vec3(0.0, 1.0, 0.0);
	vec3 raw_alb = texture(albedo_tex, UV).rgb;
	if (rock_desat > 0.001) {
		float rl = dot(raw_alb, vec3(0.299, 0.587, 0.114));
		raw_alb = mix(raw_alb, vec3(rl), rock_desat);
		float dolo_h = smoothstep(46.0, 74.0, v_world_pos.y);
		raw_alb *= mix(vec3(0.76, 0.78, 0.82), vec3(0.96, 0.96, 0.96), dolo_h);
	}
	vec3 alb = raw_alb * base_tint * mix(vec3(1.0), v_color, color_tint_strength);
	vec3 orm = use_orm_tex ? texture(orm_tex, UV).rgb : vec3(1.0, 0.85, 0.0);

	float moss_mask = smoothstep(0.48, 0.84, wn.y) * moss_amount * smoothstep(38.0, 14.0, v_world_pos.y);
	vec3 col = alb;
	if (moss_mask > 0.01) {
		float moss_var = 0.55 + 0.45 * noise2(v_world_pos.xz * 0.25);
		vec3 m_alb = texture(moss_albedo, v_world_pos.xz * 0.28).rgb * vec3(0.54, 0.86, 0.44);
		col = mix(alb, m_alb, clamp(moss_mask * moss_var, 0.0, 0.84));
	}

	float high_snow = smoothstep(58.0, 74.0, v_world_pos.y) * smoothstep(0.54, 0.82, wn.y);
	float weather_snow = u_snow_cover * smoothstep(0.32, 0.76, wn.y) * 0.88;
	float snow_dust = clamp(max(high_snow, weather_snow), 0.0, 1.0);

	float local_wy = u_water_y;
	if (distance(v_world_pos.xz, vec2(0.0, -68.0)) < 24.0) local_wy = 33.0;
	else if (distance(v_world_pos.xz, vec2(235.0, -225.0)) < 56.0) local_wy = 28.0;
	else if (distance(v_world_pos.xz, vec2(-195.0, -205.0)) < 30.0) local_wy = 25.0;
	else if (distance(v_world_pos.xz, vec2(-155.0, 275.0)) < 26.0) local_wy = 11.7;
	float shore_wet = 1.0 - smoothstep(local_wy - 0.1, local_wy + 0.85, v_world_pos.y);
	float wet = clamp(max(u_wetness, shore_wet) * (1.0 - snow_dust * 0.85), 0.0, 1.0);

	float ao_val = (use_orm_tex && use_ao_from_orm) ? orm.r : 1.0;
	col *= mix(0.68, 1.04, ao_val);
	col *= mix(1.0, 0.64, wet * 0.72);
	col = mix(col, vec3(0.90, 0.94, 0.98), snow_dust * 0.88);

	float cn = noise2(v_world_pos.xz * 0.0038 + vec2(u_time * 0.008, u_time * 0.003));
	float c_shadow = smoothstep(0.48, 0.76, cn);
	col *= mix(1.0, 0.68, c_shadow * u_cloud_strength);

	ALBEDO = col;
	if (use_normal_tex) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
		NORMAL_MAP_DEPTH = mix(1.05, 0.45, snow_dust);
	}
	float base_rough = clamp(mix(orm.g, 0.74, snow_dust), 0.28, 0.96);
	ROUGHNESS = clamp(mix(base_rough, 0.16, wet), 0.15, 0.96);
	METALLIC = use_ao_from_orm ? (orm.b * 0.12) : 0.0;
	SPECULAR = mix(mix(0.32, 0.50, snow_dust), 0.74, wet);
}
