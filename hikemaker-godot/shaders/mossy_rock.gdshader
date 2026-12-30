shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D rock_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float u_wetness = 0.0;
uniform float u_snow_cover = 0.0;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec3 v_color;

float height_blend_rock(float h_a, float h_b, float factor, float contrast) {
	float f = clamp(factor, 0.0, 1.0);
	float diff = (h_b - h_a) * contrast;
	return smoothstep(0.05, 0.95, clamp(f + diff * (f * (1.0 - f) * 4.0), 0.0, 1.0));
}

vec4 triplanar_sample(sampler2D tex, vec3 wp, vec3 wn, float scale) {
	vec3 b = pow(abs(wn), vec3(4.0));
	b /= max(dot(b, vec3(1.0)), 0.001);
	return texture(tex, wp.zy * scale) * b.x + texture(tex, wp.xz * scale) * b.y + texture(tex, wp.xy * scale) * b.z;
}

// The compressed textures only hold x and y
vec3 unpack_normal(vec4 stored) {
	vec2 xy = stored.xy * 2.0 - 1.0;
	return vec3(xy, sqrt(max(0.0, 1.0 - dot(xy, xy))));
}

vec3 triplanar_world_normal(sampler2D ntex, vec3 wp, vec3 wn, float scale, float strength) {
	vec3 b = pow(abs(wn), vec3(4.0));
	b /= max(dot(b, vec3(1.0)), 0.001);
	vec3 tx = unpack_normal(texture(ntex, wp.zy * scale));
	vec3 ty = unpack_normal(texture(ntex, wp.xz * scale));
	vec3 tz = unpack_normal(texture(ntex, wp.xy * scale));
	tx.xy *= strength;
	ty.xy *= strength;
	tz.xy *= strength;
	float sx = wn.x >= 0.0 ? 1.0 : -1.0;
	float sy = wn.y >= 0.0 ? 1.0 : -1.0;
	float sz = wn.z >= 0.0 ? 1.0 : -1.0;
	vec3 nx = vec3(abs(wn.x) * max(0.001, tx.z) * sx, tx.y + wn.y, -tx.x * sx + wn.z);
	vec3 ny = vec3(ty.x + wn.x, abs(wn.y) * max(0.001, ty.z) * sy, -ty.y * sy + wn.z);
	vec3 nz = vec3(tz.x * sz + wn.x, tz.y + wn.y, abs(wn.z) * max(0.001, tz.z) * sz);
	return normalize(nx * b.x + ny * b.y + nz * b.z);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn_raw = MODEL_NORMAL_MATRIX * NORMAL;
	v_world_normal = length(wn_raw) > 1e-5 ? normalize(wn_raw) : vec3(0.0, 1.0, 0.0);
	v_color = COLOR.rgb;
}

void fragment() {
	vec3 wn = length(v_world_normal) > 1e-5 ? normalize(v_world_normal) : vec3(0.0, 1.0, 0.0);
	vec3 r_macro = triplanar_sample(rock_albedo, v_world_pos, wn, 0.07).rgb;
	vec3 r_mid = triplanar_sample(rock_albedo, v_world_pos, wn, 0.18).rgb;
	vec3 r_raw = mix(r_macro, r_mid, 0.52);
	float r_luma = dot(r_raw, vec3(0.299, 0.587, 0.114));
	float dolo_h = smoothstep(46.0, 74.0, v_world_pos.y);
	vec3 rock_grade = mix(vec3(0.76, 0.79, 0.83), vec3(0.96, 0.95, 0.93), dolo_h);
	vec3 r_alb = mix(r_raw, vec3(r_luma), 0.68) * rock_grade * v_color;
	vec3 r_orm = mix(triplanar_sample(rock_orm, v_world_pos, wn, 0.07).rgb, triplanar_sample(rock_orm, v_world_pos, wn, 0.18).rgb, 0.52);

	vec3 r_nrm_macro = triplanar_world_normal(rock_normal, v_world_pos, wn, 0.12, 1.12);
	vec3 r_nrm_micro = triplanar_world_normal(rock_normal, v_world_pos, wn, 0.42, 0.72);
	vec3 r_wnrm = normalize(r_nrm_macro + (r_nrm_micro - wn) * 0.48);

	float top_fac = smoothstep(0.48, 0.82, wn.y) * smoothstep(36.0, 14.0, v_world_pos.y) * 0.92;
	float top_mask = 0.0;
	vec3 m_alb = vec3(0.0);
	vec3 m_nrm = vec3(0.0, 0.0, 1.0);
	vec3 m_orm = r_orm;
	if (top_fac > 0.01) {
		m_alb = texture(moss_albedo, v_world_pos.xz * 0.22).rgb * vec3(0.54, 0.86, 0.44);
		m_nrm = texture(moss_normal, v_world_pos.xz * 0.22).rgb * 2.0 - 1.0;
		m_orm = texture(moss_orm, v_world_pos.xz * 0.22).rgb;
		top_mask = height_blend_rock(r_orm.b, m_orm.b, top_fac, 0.45);
	}
	float high_snow = smoothstep(58.0, 74.0, v_world_pos.y) * smoothstep(0.54, 0.82, wn.y);
	float weather_snow = u_snow_cover * smoothstep(0.28, 0.72, wn.y) * 0.88;
	float snow_dust = clamp(max(high_snow, weather_snow), 0.0, 1.0);

	vec3 col = mix(r_alb, m_alb, top_mask);
	vec3 cur_orm = mix(r_orm, m_orm, top_mask);

	float local_wy = 7.5;
	if (distance(v_world_pos.xz, vec2(0.0, -68.0)) < 24.0) local_wy = 33.0;
	else if (distance(v_world_pos.xz, vec2(235.0, -225.0)) < 56.0) local_wy = 28.0;
	else if (distance(v_world_pos.xz, vec2(-195.0, -205.0)) < 30.0) local_wy = 25.0;
	else if (distance(v_world_pos.xz, vec2(-155.0, 275.0)) < 26.0) local_wy = 11.7;
	float shore_wet = 1.0 - smoothstep(local_wy - 0.05, local_wy + 0.90, v_world_pos.y);
	float d_wf = min(distance(v_world_pos, vec3(0.0, 12.0, -24.0)), distance(v_world_pos, vec3(188.0, 20.0, -180.0)));
	float spray_wet = (1.0 - smoothstep(12.0, 26.0, d_wf)) * 0.82;
	float wet_rock = clamp(max(u_wetness, max(shore_wet, spray_wet)) * (1.0 - snow_dust * 0.85), 0.0, 1.0);

	col *= mix(0.65, 1.04, cur_orm.r);
	col *= mix(1.0, 0.62, wet_rock * 0.78);
	col = mix(col, vec3(0.90, 0.94, 0.98), snow_dust * 0.88);

	vec3 moss_wnrm = normalize(wn + vec3(m_nrm.x, 0.0, m_nrm.y) * 0.65);
	vec3 final_nrm = normalize(mix(r_wnrm, moss_wnrm, top_mask));
	NORMAL = normalize((VIEW_MATRIX * vec4(final_nrm, 0.0)).xyz);

	ALBEDO = col;
	float base_rough = mix(clamp(cur_orm.g, 0.35, 0.96), 0.72, snow_dust);
	ROUGHNESS = clamp(mix(base_rough, 0.16, wet_rock), 0.14, 0.96);
	SPECULAR = mix(mix(0.28, 0.48, snow_dust), 0.74, wet_rock);
}
