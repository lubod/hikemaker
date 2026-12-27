shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float u_time = 0.0;
uniform float u_veil = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 41.2);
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
	float sway = sin(UV.y * 12.0 - u_time * 8.0 + VERTEX.x * 1.4) * (0.14 + u_veil * 0.08);
	VERTEX.z += sway;
}

void fragment() {
	vec2 uv1 = vec2(UV.x * 7.5, UV.y * 3.4 - u_time * 2.15);
	vec2 uv2 = vec2(UV.x * 15.0 + 1.3, UV.y * 6.4 - u_time * 3.10);
	vec2 uv3 = vec2(UV.x * 26.0 - 2.1, UV.y * 10.5 - u_time * 4.35);
	float streak1 = noise2(uv1);
	float streak2 = noise2(uv2);
	float streak3 = noise2(uv3);
	float ribbons = streak1 * 0.46 + streak2 * 0.36 + streak3 * 0.18;
	float foam = smoothstep(0.26, 0.80, ribbons);

	float edge_noise = noise2(vec2(UV.x * 8.0, UV.y * 4.0 - u_time * 1.4)) * 0.14;
	float edge_fade = smoothstep(0.04 + edge_noise, 0.24, UV.x) * smoothstep(0.96 - edge_noise, 0.76, UV.x);
	float top_fade = smoothstep(0.0, 0.08, UV.y);
	float bottom_fade = smoothstep(1.0, 0.78, UV.y);
	float plunge_boost = smoothstep(0.70, 0.94, UV.y) * bottom_fade;

	vec2 cand_uv = clamp(SCREEN_UV + vec2(streak2 - 0.5, streak1 - 0.5) * 0.018, vec2(0.002), vec2(0.998));
	float refr_raw = texture(depth_tex, cand_uv).r;
	vec4 refr_upos = INV_PROJECTION_MATRIX * vec4(cand_uv * 2.0 - 1.0, refr_raw, 1.0);
	vec3 refr_view = refr_upos.xyz / refr_upos.w;
	float refr_depth = (-refr_view.z) - (-VERTEX.z);
	vec2 refr_uv = (refr_depth > 0.02) ? cand_uv : SCREEN_UV;
	vec3 bg = texture(screen_tex, refr_uv).rgb;

	float foam_cov = clamp(foam * 0.84 + plunge_boost * 0.42 + u_veil * 0.18, 0.0, 0.92);
	vec3 water_core = vec3(0.14, 0.36, 0.42);
	vec3 aerated_foam = vec3(0.86, 0.91, 0.95);
	float base_alpha = (0.34 + foam * 0.54 + plunge_boost * 0.14) * mix(1.0, 0.48, u_veil);
	float mask = clamp(base_alpha * edge_fade * top_fade * bottom_fade, 0.0, 0.92);

	ALBEDO = mix(water_core, aerated_foam, foam_cov) * mask;
	EMISSION = bg * (1.0 - foam_cov * 0.72) * (1.0 - mask * 0.45) + aerated_foam * (plunge_boost * 0.05 * foam);
	ROUGHNESS = mix(0.08, 0.42, clamp(foam + u_veil * 0.25, 0.0, 1.0));
	SPECULAR = 0.85;
	ALPHA = clamp(mask * 1.15, 0.0, 1.0);
}
