shader_type spatial;
// Land around a real map: colours by altitude and slope, matched to the distant look of terrain3d_alpine
render_mode diffuse_burley, specular_schlick_ggx;

uniform float base_asl = 920.0;
uniform float u_snow_cover = 0.0;

varying vec3 v_pos;
varying vec3 v_nrm;

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), f.x), mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	v_pos = VERTEX;
	v_nrm = NORMAL;
}

void fragment() {
	vec3 n = normalize(v_nrm);
	float asl = v_pos.y + base_asl;
	float slope = 1.0 - n.y;
	float patch_a = noise2(v_pos.xz * 0.0011) * 0.6 + noise2(v_pos.xz * 0.0047) * 0.4;
	float jag = (noise2(v_pos.xz * 0.006) - 0.5) * 160.0;

	vec3 field = mix(vec3(0.20, 0.25, 0.09), vec3(0.27, 0.26, 0.12), patch_a);
	vec3 forest = vec3(0.040, 0.068, 0.030);
	vec3 alpine = mix(vec3(0.13, 0.16, 0.065), vec3(0.20, 0.20, 0.11), patch_a);
	vec3 rock = mix(vec3(0.24, 0.235, 0.225), vec3(0.33, 0.325, 0.315), patch_a);

	float forest_w = smoothstep(800.0, 980.0, asl + jag) * (1.0 - smoothstep(1480.0, 1600.0, asl + jag * 0.5));
	forest_w = max(forest_w, smoothstep(0.52, 0.60, patch_a) * step(asl, 1480.0));
	vec3 col = mix(field, alpine, smoothstep(1400.0, 1550.0, asl));
	col = mix(col, forest, forest_w);
	float rock_w = max(smoothstep(0.10, 0.26, slope) * smoothstep(1500.0, 1750.0, asl + jag * 0.5), smoothstep(1950.0, 2200.0, asl + jag * 0.5) * 0.8);
	col = mix(col, rock, rock_w);
	float snow = u_snow_cover * smoothstep(0.55, 0.25, slope) * mix(1.0, 0.55, forest_w);
	col = mix(col, vec3(0.86, 0.89, 0.94), snow);

	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.15;
}
