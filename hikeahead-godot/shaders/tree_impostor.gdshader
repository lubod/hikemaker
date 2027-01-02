shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float u_time = 0.0;
uniform float u_cloud_strength = 0.42;
uniform float u_snow_cover = 0.0;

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
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 radial_n = NORMAL * 0.65 + vec3(VERTEX.x * 0.35, 0.75 + (1.0 - UV.y) * 0.35, VERTEX.z * 0.35);
	NORMAL = length(radial_n) > 1e-5 ? normalize(radial_n) : vec3(0.0, 1.0, 0.0);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = 0.38;

	float n = noise2(v_world_pos.xz * 0.0038 + vec2(u_time * 0.008, u_time * 0.003));
	float c_shadow = smoothstep(0.48, 0.76, n);

	vec3 col = tex.rgb * COLOR.rgb * mix(1.0, 0.64, c_shadow * u_cloud_strength);
	float frost = clamp(u_snow_cover * smoothstep(0.15, 0.75, 1.0 - UV.y) * 0.68, 0.0, 0.72);
	col = mix(col, vec3(0.90, 0.94, 0.98), frost);

	ALBEDO = col;
	ROUGHNESS = 0.84;
	SPECULAR = 0.18;
	BACKLIGHT = col * vec3(0.95, 1.10, 0.66) * 0.48 * (1.0 - frost * 0.75);
}
