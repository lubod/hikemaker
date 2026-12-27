shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform float u_time = 0.0;
uniform bool use_pbr_tex = false;
uniform sampler2D albedo_tex : source_color;
uniform sampler2D normal_tex : hint_normal;
uniform bool use_normal_tex = false;
uniform vec3 species_tint = vec3(1.0);

varying vec3 v_world_pos;

void vertex() {
	float phase = INSTANCE_CUSTOM.x;
	float swim_speed = max(INSTANCE_CUSTOM.y, 0.4);
	// Fish model spans z in roughly [-0.52, +0.48] with nose at +Z and tail at -Z.
	// Nose stays steady while body and caudal tail whip in a natural S-curve.
	float body_t = clamp((0.44 - VERTEX.z) / 1.0, 0.0, 1.0);
	float sway_amp = (0.012 + body_t * body_t * 0.088) * clamp(0.65 + swim_speed * 0.25, 0.7, 1.45);
	float freq = 5.4 + swim_speed * 2.1;
	float wave = sin(u_time * freq + phase - body_t * 3.6);
	VERTEX.x += wave * sway_amp;
	// Slight yaw compensation at tail tip
	VERTEX.z += abs(wave) * body_t * 0.012;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 inst_col = pow(max(COLOR.rgb, vec3(0.001)), vec3(2.2));
	vec3 base_col = inst_col;
	if (use_pbr_tex) {
		base_col = texture(albedo_tex, UV).rgb * species_tint * inst_col;
	}
	if (use_normal_tex) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
		NORMAL_MAP_DEPTH = 0.85;
	}
	float shimmer = sin(v_world_pos.x * 16.0 + v_world_pos.z * 14.0 + u_time * 3.8) * 0.5 + 0.5;
	float world_up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
	vec3 col = base_col * mix(0.92, 1.20, shimmer * clamp(world_up * 0.5 + 0.5, 0.0, 1.0));
	// Gentle underwater light attenuation based on distance below alpine lake/river surface
	float sub_caustic = sin(v_world_pos.x * 4.5 + u_time * 1.9) * cos(v_world_pos.z * 4.5 - u_time * 1.5);
	col *= 1.0 + max(0.0, sub_caustic) * max(0.0, world_up) * 0.16;
	ALBEDO = clamp(col, vec3(0.01), vec3(1.0));
	ROUGHNESS = use_pbr_tex ? 0.18 : 0.22;
	METALLIC = use_pbr_tex ? 0.18 : 0.10;
	SPECULAR = 0.78;
}
