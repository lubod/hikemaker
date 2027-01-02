shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float u_time = 0.0;
uniform float u_wind_strength = 1.0;
uniform float u_rain_amount = 0.0;
uniform vec3 u_swimmer_pos = vec3(0.0, -999.0, 0.0);
uniform vec2 u_swimmer_vel = vec2(0.0, 0.0);
uniform float u_swimmer_active = 0.0;
uniform float u_kick_pulse = 0.0;
uniform vec4 u_ripple_0 = vec4(0.0, 0.0, -99.0, 0.0);
uniform vec4 u_ripple_1 = vec4(0.0, 0.0, -99.0, 0.0);
uniform vec4 u_ripple_2 = vec4(0.0, 0.0, -99.0, 0.0);
uniform vec4 u_ripple_3 = vec4(0.0, 0.0, -99.0, 0.0);
uniform vec3 shallow_color : source_color = vec3(0.07, 0.50, 0.44);
uniform vec3 deep_color : source_color = vec3(0.015, 0.14, 0.22);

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

float wave_height(vec2 xz) {
	float w1 = noise2(xz * 0.65 + vec2(u_time * 0.35, -u_time * 0.25));
	float w2 = noise2(xz * 1.45 - vec2(u_time * 0.22, u_time * 0.42));
	float w3 = noise2(xz * 3.10 + vec2(u_time * 0.48, u_time * 0.36));
	return (w1 * 0.48 + w2 * 0.34 + w3 * 0.18);
}

float river_flow_wave(vec2 xz, vec2 flow) {
	float p0 = fract(u_time * 0.55);
	float p1 = fract(u_time * 0.55 + 0.5);
	float blend = abs(p0 * 2.0 - 1.0);
	vec2 uv0 = xz * 1.15 - flow * (p0 * 3.2);
	vec2 uv1 = xz * 1.15 - flow * (p1 * 3.2) + vec2(7.3, 4.1);
	float a = noise2(uv0) * 0.55 + noise2(uv0 * 2.4) * 0.30 + noise2(uv0 * 4.8) * 0.15;
	float b = noise2(uv1) * 0.55 + noise2(uv1 * 2.4) * 0.30 + noise2(uv1 * 4.8) * 0.15;
	return mix(a, b, blend);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float river_w_v = smoothstep(18.0, 34.0, v_world_pos.z);
	VERTEX.y += (wave_height(v_world_pos.xz) - 0.5) * mix(0.024, 0.044, river_w_v) * clamp(u_wind_strength, 0.6, 2.8);
}

void fragment() {
	float raw_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 upos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	vec3 scene_view = upos.xyz / upos.w;
	float water_depth = max(0.0, (-scene_view.z) - (-VERTEX.z));

	float river_w = smoothstep(18.0, 34.0, v_world_pos.z);
	float dxdz = cos((v_world_pos.z - 32.0) * 0.036) * 0.72 + cos((v_world_pos.z - 14.0) * 0.075) * 0.5625;
	vec2 flow_dir = normalize(vec2(dxdz, 1.0)) * (1.45 * river_w + 0.18 * (1.0 - river_w));

	float eps = 0.14;
	float lake0 = wave_height(v_world_pos.xz);
	float lake_x = wave_height(v_world_pos.xz + vec2(eps, 0.0));
	float lake_z = wave_height(v_world_pos.xz + vec2(0.0, eps));
	float flow0 = lake0;
	float flow_x = lake_x;
	float flow_z = lake_z;
	if (river_w > 0.01) {
		flow0 = river_flow_wave(v_world_pos.xz, flow_dir);
		flow_x = river_flow_wave(v_world_pos.xz + vec2(eps, 0.0), flow_dir);
		flow_z = river_flow_wave(v_world_pos.xz + vec2(0.0, eps), flow_dir);
	}
	float h0 = mix(lake0, flow0, river_w * 0.78);
	float hx = mix(lake_x, flow_x, river_w * 0.78);
	float hz = mix(lake_z, flow_z, river_w * 0.78);
	float chop = mix(0.85, 1.85, river_w) * clamp(0.85 + (u_wind_strength - 1.0) * 0.25, 0.85, 1.45);
	vec2 rain_rip = vec2(0.0);
	if (u_rain_amount > 0.04) {
		float rt = u_time * 3.8;
		float r1 = noise2(v_world_pos.xz * 1.4 + vec2(rt, -rt * 0.8)) - 0.5;
		float r2 = noise2(v_world_pos.xz * 1.9 - vec2(rt * 0.7, rt * 1.1)) - 0.5;
		rain_rip = vec2(r1, r2) * (0.22 * u_rain_amount);
	}

	vec2 swim_rip = vec2(0.0);
	float swim_foam = 0.0;
	if (u_swimmer_active > 0.01) {
		vec2 d_sw = v_world_pos.xz - u_swimmer_pos.xz;
		float dist_sw = length(d_sw);
		if (dist_sw < 9.5) {
			vec2 dir_sw = dist_sw > 0.01 ? (d_sw / dist_sw) : vec2(1.0, 0.0);
			// Constant subtle body ring + frog-kick surge ring
			float body_ring = sin(dist_sw * 9.5 - u_time * 6.5) * exp(-dist_sw * 0.65);
			swim_rip += dir_sw * body_ring * (0.38 + u_kick_pulse * 0.42) * u_swimmer_active;
			swim_foam += smoothstep(0.35, 0.92, body_ring) * exp(-dist_sw * 0.85) * (0.30 + u_kick_pulse * 0.45) * u_swimmer_active;

			// V-shaped trailing wake behind moving swimmer
			float spd = length(u_swimmer_vel);
			if (spd > 0.25) {
				vec2 fwd = u_swimmer_vel / spd;
				vec2 side_v = vec2(-fwd.y, fwd.x);
				float behind = -dot(d_sw, fwd);
				float lat = abs(dot(d_sw, side_v));
				if (behind > -0.3 && behind < 7.5) {
					float v_edge = abs(lat - (0.32 + max(0.0, behind) * 0.36));
					float wake_env = exp(-v_edge * 2.8) * exp(-max(0.0, behind) * 0.34) * smoothstep(-0.3, 0.25, behind);
					float wake_wave = sin(v_edge * 14.0 - u_time * 5.2);
					swim_rip += side_v * wake_wave * wake_env * 0.55 * u_swimmer_active;
					swim_foam += wake_env * (0.42 + 0.32 * max(0.0, wake_wave)) * u_swimmer_active;
				}
			}
		}
	}
	vec4 ripples[4] = vec4[4](u_ripple_0, u_ripple_1, u_ripple_2, u_ripple_3);
	for (int ri = 0; ri < 4; ri++) {
		vec4 rp = ripples[ri];
		float age = u_time - rp.z;
		if (rp.w > 0.01 && age > 0.0 && age < 4.2) {
			vec2 dv = v_world_pos.xz - rp.xy;
			float d = length(dv);
			if (d < 8.5 && d > 0.02) {
				float rad = age * 1.55;
				float band = exp(-pow((d - rad) / 0.55, 2.0)) * exp(-age * 0.65) * rp.w;
				float wv = sin((d - rad) * 11.0);
				swim_rip += (dv / d) * wv * band * 0.65;
				swim_foam += band * max(0.0, wv) * 0.42;
			}
		}
	}

	vec3 world_n = normalize(vec3((h0 - hx) * chop + rain_rip.x + swim_rip.x, 1.0, (h0 - hz) * chop + rain_rip.y + swim_rip.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);

	// Depth-safe anti-bleed screen-space refraction
	vec2 cand_uv = clamp(SCREEN_UV + NORMAL.xy * clamp(water_depth * 0.016, 0.0, 0.025), vec2(0.002), vec2(0.998));
	float refr_raw = texture(depth_tex, cand_uv).r;
	vec4 refr_upos = INV_PROJECTION_MATRIX * vec4(cand_uv * 2.0 - 1.0, refr_raw, 1.0);
	vec3 refr_view = refr_upos.xyz / refr_upos.w;
	float refr_depth = (-refr_view.z) - (-VERTEX.z);
	vec2 refr_uv = (refr_depth > 0.02) ? cand_uv : SCREEN_UV;
	float eff_depth = max(0.0, (refr_depth > 0.02) ? refr_depth : water_depth);
	vec3 raw_bg = texture(screen_tex, SCREEN_UV).rgb;
	vec3 bg = texture(screen_tex, refr_uv).rgb;

	// Dual-layer animated underwater caustics on shallow refracted riverbed
	if (eff_depth > 0.04 && eff_depth < 4.5) {
		float ca1 = sin(v_world_pos.x * 2.8 + u_time * 1.5 + noise2(v_world_pos.xz * 0.8) * 3.0) * cos(v_world_pos.z * 2.5 - u_time * 1.2);
		float ca2 = sin((v_world_pos.x - v_world_pos.z) * 3.4 + u_time * 1.9);
		float caust = pow(clamp((ca1 * 0.55 + ca2 * 0.45) * 0.5 + 0.5, 0.0, 1.0), 4.0);
		bg += vec3(0.24, 0.34, 0.28) * caust * exp(-eff_depth * 0.38) * 0.55;
	}

	// Physical Beer-Lambert RGB spectral absorption & glacial volume scattering
	float edge_fade = smoothstep(0.0, 0.18, eff_depth);
	vec3 transmittance = exp(-eff_depth * vec3(0.48, 0.13, 0.10));
	vec3 storm_shallow = shallow_color * mix(1.0, 0.65, clamp(u_rain_amount * 0.8, 0.0, 0.7));
	vec3 water_tint = mix(storm_shallow, deep_color, clamp(eff_depth / 4.8, 0.0, 1.0));

	float foam_wave = sin(eff_depth * 18.0 - u_time * 3.2) * 0.5 + 0.5;
	float foam_break = smoothstep(0.42, 0.82, noise2(v_world_pos.xz * 2.6 - flow_dir * u_time * 1.1));
	float foam_band = smoothstep(0.02, 0.14, eff_depth) * (1.0 - smoothstep(0.14, 0.48, eff_depth));
	float rapids_foam = river_w * smoothstep(0.62, 0.86, flow0) * smoothstep(0.15, 1.2, eff_depth) * 0.55;
	float foam_mask = foam_band * foam_wave * foam_break * (1.0 + clamp(u_wind_strength - 1.0, 0.0, 1.6) * 0.45) + rapids_foam;
	float foam_amt = clamp(foam_mask * 0.46 + swim_foam * 0.65, 0.0, 0.84);

	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	vec3 scatter_col = (vec3(1.0) - transmittance) * water_tint;
	ALBEDO = mix(scatter_col, vec3(0.88, 0.94, 0.98), foam_amt) * edge_fade;
	EMISSION = mix(raw_bg, bg * transmittance * (1.0 - foam_amt), edge_fade);
	ROUGHNESS = mix(0.03, 0.14, clamp(u_rain_amount * 0.65, 0.0, 0.75)) * (1.0 - fresnel * 0.25);
	METALLIC = 0.08;
	SPECULAR = 0.88 + fresnel * 0.12;
	ALPHA = 1.0;
}
