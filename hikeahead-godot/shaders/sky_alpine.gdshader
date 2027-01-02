shader_type sky;

uniform vec3 sun_dir = vec3(0.4, 0.6, -0.6);
uniform float daylight = 1.0;
uniform float golden = 0.0;
uniform float vegas_factor = 0.0;
uniform float u_time = 0.0;
uniform float cloud_cover = 0.30;
uniform float storm_darkness = 0.0;
uniform float haze_amount = 0.0;
uniform float lightning_flash = 0.0;
uniform int cloud_steps = 10;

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

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * noise2(p);
		p = rot * p * 2.04 + vec2(13.1, 7.7);
		a *= 0.5;
	}
	return v;
}

float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	for (int i = 0; i < 3; i++) {
		v += a * noise2(p);
		p = rot * p * 2.04 + vec2(13.1, 7.7);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float h = dir.y;
	vec3 sdir = normalize(sun_dir);

	vec3 day_zenith = mix(vec3(0.018, 0.10, 0.40), vec3(0.28, 0.32, 0.42), vegas_factor * 0.35);
	vec3 day_horiz = mix(vec3(0.34, 0.62, 0.88), vec3(0.75, 0.64, 0.82), vegas_factor * 0.25);
	vec3 night_zenith = mix(vec3(0.015, 0.025, 0.06), vec3(0.18, 0.03, 0.28), vegas_factor * 0.8);
	vec3 night_horiz = mix(vec3(0.05, 0.08, 0.14), vec3(0.45, 0.08, 0.34), vegas_factor * 0.85);
	vec3 sunset_horiz = vec3(0.95, 0.48, 0.22);

	float overcast_mix = clamp(cloud_cover * 0.78 + haze_amount * 0.42, 0.0, 0.96);
	vec3 storm_zenith = mix(vec3(0.36, 0.42, 0.48), vec3(0.11, 0.14, 0.19), storm_darkness);
	vec3 storm_horiz = mix(vec3(0.64, 0.70, 0.76), vec3(0.22, 0.26, 0.32), storm_darkness);

	day_zenith = mix(day_zenith, storm_zenith, overcast_mix);
	day_horiz = mix(day_horiz, storm_horiz, overcast_mix);

	vec3 zenith = mix(night_zenith, day_zenith, daylight);
	vec3 horiz = mix(night_horiz, day_horiz, daylight);
	horiz = mix(horiz, sunset_horiz, golden * 0.68 * (1.0 - overcast_mix * 0.75));
	vec3 mist_veil = mix(vec3(0.16, 0.20, 0.26), vec3(0.76, 0.82, 0.88), daylight);
	horiz = mix(horiz, mist_veil, haze_amount * 0.72);

	vec3 col = mix(horiz, zenith, pow(max(h, 0.0), 0.42));
	if (h < 0.0) {
		col = mix(horiz, horiz * 0.45, min(1.0, -h * 4.0));
	}

	// Mie solar scatter & crisp sun disk (dimmed under heavy overcast)
	float sun_amt = max(dot(dir, sdir), 0.0);
	float sun_vis = smoothstep(-0.08, 0.2, sdir.y) * clamp(1.0 - cloud_cover * 0.90 - haze_amount * 0.55, 0.04, 1.0);
	vec3 sun_col = mix(vec3(1.0, 0.95, 0.86), vec3(1.0, 0.56, 0.22), golden * 0.82);
	col += sun_col * (pow(sun_amt, 4.0) * 0.08 + pow(sun_amt, 8.0) * 0.14 + pow(sun_amt, 90.0) * 0.55) * sun_vis;
	col += sun_col * 3.5 * smoothstep(0.9993, 0.9998, sun_amt) * sun_vis;

	// True 3D spherical-shell raymarched volumetric alpine cumulus + high cirrus
	if (h > 0.015 && cloud_cover >= 0.02) {
		float Re = 6371.0;
		float cb = 1.40;
		float ct = 2.55;
		float b_ray = Re * h;
		float t0 = -b_ray + sqrt(b_ray * b_ray + 2.0 * Re * cb + cb * cb);
		float t1 = -b_ray + sqrt(b_ray * b_ray + 2.0 * Re * ct + ct * ct);
		int max_steps = AT_CUBEMAP_PASS ? 4 : clamp(cloud_steps, 4, 14);
		int light_steps = AT_CUBEMAP_PASS ? 1 : 2;
		float dt_m = (t1 - t0) / float(max_steps);
		float jitter = AT_CUBEMAP_PASS ? 0.5 : hash21(dir.xz * 417.3 + vec2(fract(u_time * 0.1) * 17.0, 3.1));
		vec2 wind_km = vec2(u_time * (0.042 + storm_darkness * 0.065), u_time * (0.016 + storm_darkness * 0.025));
		float thresh = mix(0.60, 0.20, clamp(cloud_cover, 0.0, 1.0));

		// Dual-lobe Henyey-Greenstein phase for silver lining + back-scatter
		float cos_t = dot(dir, sdir);
		float hg1 = (1.0 - 0.5184) / (4.0 * 3.14159 * pow(max(0.05, 1.0 + 0.5184 - 1.44 * cos_t), 1.5));
		float hg2 = (1.0 - 0.0625) / (4.0 * 3.14159 * pow(max(0.05, 1.0 + 0.0625 + 0.50 * cos_t), 1.5));
		float phase = mix(hg1, hg2, 0.35) * 2.6 + 0.55;

		vec3 c_amb_lit = mix(vec3(0.08, 0.11, 0.18), mix(vec3(1.02, 0.99, 0.95), vec3(0.46, 0.52, 0.60), storm_darkness * 0.72), daylight);
		c_amb_lit = mix(c_amb_lit, vec3(1.0, 0.74, 0.48), golden * 0.80 * (1.0 - storm_darkness * 0.75));
		c_amb_lit = mix(c_amb_lit, vec3(0.85, 0.42, 0.88), (1.0 - daylight) * vegas_factor * 0.65);

		vec3 c_amb_shd = mix(vec3(0.03, 0.05, 0.09), mix(vec3(0.30, 0.42, 0.60), vec3(0.14, 0.18, 0.24), storm_darkness * 0.86), daylight);
		c_amb_shd = mix(c_amb_shd, vec3(0.46, 0.22, 0.18), golden * 0.55 * (1.0 - storm_darkness * 0.8));
		c_amb_shd = mix(c_amb_shd, vec3(0.38, 0.08, 0.36), (1.0 - daylight) * vegas_factor * 0.7);

		vec3 accum_c = vec3(0.0);
		float trans = 1.0;

		for (int si = 0; si < max_steps; si++) {
			float t_cur = t0 + (float(si) + jitter) * dt_m;
			vec3 pk = vec3(0.0, Re, 0.0) + dir * t_cur;
			float hf = clamp((length(pk) - Re - cb) / (ct - cb), 0.0, 1.0);
			float vert_p = smoothstep(0.0, 0.22, hf) * (1.0 - smoothstep(0.42, 1.0, hf));
			float sh = fbm(pk.xz * 0.16 + wind_km);
			float det = AT_CUBEMAP_PASS ? 0.5 : fbm3(pk.xz * 0.46 - wind_km * 0.55 + vec2(hf * 1.4, -hf * 0.9));
			float base_d = smoothstep(thresh, thresh + 0.24, sh * 0.76 + det * 0.24) * vert_p;
			float dens = max(0.0, base_d - (1.0 - det) * 0.16) * (1.25 + cloud_cover * 0.65);
			if (dens > 0.004) {
				float l_od = 0.0;
				if (dens > 0.015) {
					for (int li = 1; li <= light_steps; li++) {
						vec3 lk = pk + sdir * (float(li) * 0.38);
						float lhf = clamp((length(lk) - Re - cb) / (ct - cb), 0.0, 1.0);
						float lvp = smoothstep(0.0, 0.22, lhf) * (1.0 - smoothstep(0.42, 1.0, lhf));
						float lsh = fbm3(lk.xz * 0.16 + wind_km);
						l_od += smoothstep(thresh, thresh + 0.24, lsh * 0.80 + 0.12) * lvp * (light_steps == 1 ? 0.68 : 0.44);
					}
				}
				float direct_l = exp(-l_od * 2.15) * (1.0 - exp(-dens * dt_m * 2.6) * 0.45);
				vec3 s_col = mix(c_amb_shd, c_amb_lit, clamp(direct_l * phase * (0.45 + 0.55 * sun_vis), 0.0, 1.0));
				s_col += sun_col * direct_l * phase * 0.24 * sun_vis * clamp(hf * 1.4, 0.15, 1.0);
				float step_a = 1.0 - exp(-dens * dt_m * 0.92);
				accum_c += trans * s_col * step_a;
				trans *= (1.0 - step_a);
				if (trans < 0.02) {
					break;
				}
			}
		}

		// High-altitude wispy cirrus strands
		vec2 cirrus_uv = dir.xz / (h + 0.22) * 2.6 + wind_km * 0.18;
		float cir_n = fbm(cirrus_uv * vec2(1.0, 2.2));
		float cir = smoothstep(0.62 - cloud_cover * 0.15, 0.86, cir_n) * smoothstep(0.03, 0.18, h) * 0.32 * (1.0 - storm_darkness * 0.7);
		vec3 cir_col = mix(c_amb_shd, c_amb_lit, 0.82);

		float hfade = smoothstep(0.015, 0.12, h);
		float cov = (1.0 - trans) * hfade * mix(0.90, 0.98, storm_darkness);
		vec3 cloud_final = accum_c / max(0.001, 1.0 - trans);
		col = mix(col, cir_col, cir * daylight);
		col = mix(col, cloud_final, cov);
		col += vec3(0.76, 0.88, 1.0) * lightning_flash * (0.45 + cov * 1.15) * hfade;
	}

	// Mist belt near horizon
	float horiz_mist = (1.0 - smoothstep(0.0, 0.26, abs(h))) * haze_amount;
	col = mix(col, mist_veil, clamp(horiz_mist * 0.82, 0.0, 0.92));

	// Night stars dimmed by Vegas light pollution and overcast clouds (smooth radial falloff for TAA)
	if (daylight < 0.4 && h > 0.05 && !AT_CUBEMAP_PASS) {
		vec2 s_grid = dir.xz / (h + 0.2) * 210.0;
		vec2 st_id = floor(s_grid);
		vec2 st_fl = fract(s_grid) - 0.5;
		float st_val = hash21(st_id);
		float radial = smoothstep(0.32, 0.04, length(st_fl));
		float star = smoothstep(0.9945, 0.9992, st_val) * radial * (1.0 - daylight * 2.5) * (1.0 - vegas_factor * 0.85) * (1.0 - cloud_cover * 0.92);
		col += vec3(0.9, 0.94, 1.0) * star * 1.6;
	}

	COLOR = col;
}
