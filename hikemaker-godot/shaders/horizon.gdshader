shader_type spatial;
// Land up to the horizon and a real map itself beyond the detailed terrain, coloured like the distant look of terrain3d_alpine
render_mode diffuse_burley, specular_schlick_ggx;

uniform float base_asl = 920.0;
uniform vec2 world_size = vec2(1000.0);
uniform sampler2D macro_normal_tex : filter_linear_mipmap_anisotropic, repeat_disable; // of the map: slope and hollows
uniform sampler2D cover_tex : filter_linear_mipmap_anisotropic, repeat_disable; // of the map: forest, dwarf pines, bare rock, fields
uniform float u_from = 7000.0; // half the side of the detailed terrain around the camera
uniform float u_snow_cover = 0.0;
uniform float u_time = 0.0;
uniform float u_cloud_strength = 0.42;
instance uniform bool over_map = false;

varying vec3 v_pos;
varying vec3 v_nrm;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x), mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x), u.y);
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

// A mosaic of long fields, from afar only their mean colour
vec3 fields(vec2 xz, float dist) {
	vec2 q = mat2(vec2(0.88, 0.47), vec2(-0.47, 0.88)) * xz;
	q = (q + (vec2(noise2(xz * 0.0021), noise2(xz * 0.0019 + 7.0)) - 0.5) * 340.0) * vec2(0.0024, 0.0075);
	float kind = hash21(floor(q));
	vec3 col = kind < 0.45 ? vec3(0.050, 0.100, 0.026) : (kind < 0.78 ? vec3(0.078, 0.112, 0.035) : vec3(0.125, 0.125, 0.052));
	return mix(col, vec3(0.074, 0.108, 0.034), smoothstep(4000.0, 14000.0, dist) * 0.7);
}

// The same clouds as over the detailed terrain
float cloud_shadow_at(vec2 xz) {
	vec2 uv = xz * 0.0038 + vec2(u_time * 0.008, u_time * 0.003);
	float n = fbm(uv) * 0.7 + fbm(uv * 2.3 - vec2(u_time * 0.004, 0.0)) * 0.3;
	return smoothstep(0.48, 0.76, n);
}

void vertex() {
	v_pos = VERTEX;
	v_nrm = NORMAL;
	vec2 away = abs(VERTEX.xz - MAIN_CAM_INV_VIEW_MATRIX[3].xz);
	float dist = max(away.x, away.y);
	if (over_map && dist < u_from) {
		// Along the edge of the map it stays under the detailed terrain, whose coarser levels end up to 160 m earlier
		if (all(lessThan(abs(VERTEX.xz), world_size * 0.5 - 200.0))) {
			VERTEX.x = 0.0 / 0.0;
		} else {
			VERTEX.y -= mix(40.0, 6.0, smoothstep(800.0, 6000.0, dist));
		}
	}
}

void fragment() {
	vec3 n = normalize(v_nrm);
	float asl = v_pos.y + base_asl;
	vec2 at = v_pos.xz / world_size + vec2(0.5);
	bool in_map = at.x >= 0.0 && at.x <= 1.0 && at.y >= 0.0 && at.y <= 1.0;
	float patch_a = noise2(v_pos.xz * 0.0011) * 0.6 + noise2(v_pos.xz * 0.0047) * 0.4;
	float jag = (noise2(v_pos.xz * 0.006) - 0.5) * 160.0;
	float hollow = 0.0;
	vec4 cover;
	if (in_map) {
		vec3 mn = texture(macro_normal_tex, at).rgb;
		vec2 mn_xz = mn.rg * 2.0 - 1.0;
		n = vec3(mn_xz.x, sqrt(max(0.05, 1.0 - dot(mn_xz, mn_xz))), mn_xz.y);
		hollow = max(0.0, 0.5 - mn.b);
		cover = texture(cover_tex, at);
	} else {
		// What grows there follows from the altitude, the lowland is a mosaic of woods and fields
		float forest = smoothstep(800.0, 980.0, asl + jag) * (1.0 - smoothstep(1450.0, 1560.0, asl + jag * 0.5));
		forest = max(forest, smoothstep(0.52, 0.55, patch_a + (noise2(v_pos.xz * 0.015) - 0.5) * 0.10) * step(asl, 1450.0));
		float scrub = smoothstep(1450.0, 1560.0, asl + jag * 0.5) * (1.0 - smoothstep(1700.0, 1850.0, asl + jag * 0.5));
		float bare = max(smoothstep(1950.0, 2150.0, asl + jag * 0.5) * 0.9, smoothstep(0.09, 0.20, 1.0 - n.y) * smoothstep(1650.0, 1900.0, asl + jag * 0.5));
		cover = vec4(forest, scrub * 0.8 * (1.0 - bare), bare, 1.0 - smoothstep(850.0, 1100.0, asl));
	}
	float slope = 1.0 - n.y;

	float dist = distance(v_pos.xz, CAMERA_POSITION_WORLD.xz);
	vec3 field = fields(v_pos.xz, dist);
	vec3 grass = mix(vec3(0.042, 0.095, 0.022), vec3(0.066, 0.112, 0.030), patch_a);
	grass = mix(grass, vec3(0.13, 0.16, 0.11), smoothstep(0.55, 0.80, noise2(v_pos.xz * 0.027)) * smoothstep(1400.0, 1600.0, asl) * 0.6);
	vec3 rock = mix(vec3(0.14, 0.14, 0.14), vec3(0.20, 0.197, 0.193), noise2(v_pos.xz * 0.012));
	float mottle = 0.74 + 0.52 * mix(noise2(v_pos.xz * 0.09), noise2(v_pos.xz * 0.021), smoothstep(2000.0, 9000.0, dist));

	vec3 col = mix(grass, field, cover.a);
	col = mix(col, vec3(0.024, 0.047, 0.014) * mottle, cover.g * 0.9);
	col = mix(col, vec3(0.012, 0.030, 0.010) * mottle, cover.r);
	float rock_w = max(smoothstep(0.27, 0.45, slope) * (1.0 - max(cover.r, cover.g) * 0.6 * (1.0 - smoothstep(0.34, 0.50, slope))), smoothstep(0.30, 0.75, cover.b) * 0.94);
	col = mix(col, rock * mix(1.0, 0.7, hollow * 2.0), rock_w);
	float snow = u_snow_cover * smoothstep(0.55, 0.25, slope) * mix(1.0, 0.55, max(cover.r, cover.g));
	col = mix(col, vec3(0.86, 0.89, 0.94), snow);
	col *= mix(1.0, 0.62, cloud_shadow_at(v_pos.xz) * u_cloud_strength) * (1.0 - 0.4 * hollow);

	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.15;
}
