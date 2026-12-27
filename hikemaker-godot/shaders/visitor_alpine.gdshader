shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec3 u_jacket_col = vec3(0.24, 0.33, 0.21);
uniform vec3 u_pants_col = vec3(0.18, 0.20, 0.24);
uniform vec3 u_hair_col = vec3(0.18, 0.12, 0.08);
uniform vec3 u_skin_col = vec3(0.74, 0.56, 0.45);

varying vec3 v_local_pos;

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

vec3 srgb_to_lin(vec3 c) {
	return pow(max(c, vec3(0.0)), vec3(2.2));
}

void vertex() {
	v_local_pos = VERTEX;
	float head_w = smoothstep(1.155, 1.225, VERTEX.z);
	if (head_w > 0.0) {
		vec3 hc = vec3(0.0, 0.0, 1.335);
		vec3 d = VERTEX - hc;
		vec3 ell_r = vec3(0.105, 0.088, 0.132);
		vec3 dn = d / ell_r;
		float r_len = length(dn);
		if (r_len > 0.001) {
			vec3 target = hc + (dn / r_len) * ell_r;
			VERTEX = mix(VERTEX, target, head_w * 0.92);
			NORMAL = normalize(mix(NORMAL, normalize(dn / ell_r), head_w * 0.85));
		}
	}
}

void fragment() {
	// CesiumMan GLB local vertex space: Z = height (0..1.51), Y = lateral (-0.57..0.57), X = forward (-0.13..0.18)
	float h = v_local_pos.z;
	float r_lat = abs(v_local_pos.y);
	float fwd = v_local_pos.x;

	float weave = noise2(vec2(v_local_pos.y * 48.0 + fwd * 36.0, h * 52.0));
	float fold_ao = 0.88 + 0.22 * noise2(vec2(v_local_pos.y * 12.0, h * 11.0));
	float flannel_chk = 0.92 + 0.14 * sin(v_local_pos.y * 34.0) * sin(h * 32.0);

	vec3 j_lin = srgb_to_lin(u_jacket_col);
	vec3 p_lin = srgb_to_lin(u_pants_col);
	vec3 h_lin = srgb_to_lin(u_hair_col);
	vec3 s_lin = srgb_to_lin(u_skin_col);

	vec3 sole_col = srgb_to_lin(vec3(0.08, 0.07, 0.06));
	vec3 boot_col = srgb_to_lin(vec3(0.22, 0.15, 0.10)) * (0.90 + 0.20 * weave);
	vec3 sock_col = srgb_to_lin(vec3(0.68, 0.64, 0.56));
	vec3 pants_col = p_lin * (0.88 + 0.22 * weave) * fold_ao;
	vec3 jacket_col = j_lin * (0.90 + 0.20 * weave) * fold_ao * flannel_chk;
	vec3 yoke_col = jacket_col * 0.68;
	vec3 belt_col = srgb_to_lin(vec3(0.14, 0.10, 0.08));
	vec3 buckle_col = srgb_to_lin(vec3(0.62, 0.50, 0.24));
	vec3 strap_col = srgb_to_lin(vec3(0.15, 0.12, 0.10));

	float sole_mask = 1.0 - smoothstep(0.025, 0.036, h);
	float sock_mask = smoothstep(0.140, 0.152, h) * (1.0 - smoothstep(0.175, 0.188, h));
	float belt_mask = smoothstep(0.70, 0.715, h) * (1.0 - smoothstep(0.75, 0.765, h));
	float buckle_mask = belt_mask * smoothstep(0.055, 0.085, fwd) * (1.0 - smoothstep(0.028, 0.044, r_lat));
	float yoke_mask = smoothstep(1.01, 1.07, h);
	float strap_mask = (1.0 - smoothstep(0.018, 0.028, abs(r_lat - 0.102))) * smoothstep(0.005, 0.035, fwd) * smoothstep(0.76, 0.80, h) * (1.0 - smoothstep(1.09, 1.12, h));
	// Lateral hands/wrists in T-pose local vertex coordinates
	float hand_mask = smoothstep(0.23, 0.27, r_lat) * smoothstep(0.74, 0.78, h) * (1.0 - smoothstep(1.12, 1.16, h));

	vec3 col = pants_col;
	float rough = 0.86;

	if (h < 0.145) {
		col = mix(boot_col, sole_col, sole_mask);
		rough = mix(0.58, 0.90, sole_mask);
	} else if (h < 0.185) {
		col = mix(pants_col, sock_col, sock_mask);
		rough = 0.88;
	} else if (h < 0.720) {
		float knee_wear = exp(-pow((h - 0.44) / 0.10, 2.0)) * 0.10;
		col = pants_col * (1.0 + knee_wear);
		rough = 0.88;
	} else if (h < 1.120) {
		vec3 top_col = mix(jacket_col, yoke_col, yoke_mask * 0.55);
		top_col = mix(top_col, belt_col, belt_mask);
		top_col = mix(top_col, buckle_col, buckle_mask);
		top_col = mix(top_col, strap_col, strap_mask * 0.85);
		col = mix(top_col, s_lin * fold_ao, hand_mask * 0.92);
		rough = mix(mix(0.82, 0.52, belt_mask), 0.35, buckle_mask);
	} else if (h < 1.175) {
		float collar = 1.0 - smoothstep(1.13, 1.16, h);
		col = mix(s_lin, jacket_col * 0.85, collar * (1.0 - smoothstep(0.02, 0.08, fwd)));
		rough = mix(0.62, 0.82, collar);
	} else {
		float brow_shd = 1.0 - exp(-pow((h - 1.32) / 0.028, 2.0)) * 0.14;
		vec3 face_col = s_lin * brow_shd * (0.94 + 0.08 * fold_ao);
		float face_mask = smoothstep(0.030, 0.072, fwd) * (1.0 - smoothstep(0.070, 0.120, r_lat)) * (1.0 - smoothstep(1.360, 1.400, h));
		float hair_zone = 1.0 - face_mask;
		col = mix(face_col, h_lin * (0.88 + 0.22 * weave), hair_zone);
		rough = mix(0.60, 0.84, hair_zone);
	}

	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.26;
}
