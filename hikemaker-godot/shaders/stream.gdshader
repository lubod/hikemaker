shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_schlick_ggx;

// Running water of a stream laid over the ground, or of a river with a level surface.
// UV.x goes from 0 to 2 across, UV.y in metres down the stream.
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform bool river = false;

varying float steep;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 41.2);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x), mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x), u.y);
}

void vertex() {
	steep = 1.0 - NORMAL.y;
	// Distant terrain is coarser than the water. Moving a point towards the camera changes its depth, not its place on the screen.
	vec3 v = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float far = length(v);
	float bias = min(clamp((far - 12.0) * 0.03, 0.0, 8.0), far * 0.5);
	POSITION = PROJECTION_MATRIX * vec4(v * (1.0 - bias / max(far, 0.01)), 1.0);
}

float ripples(vec2 uv, float stretch) {
	float t = TIME * (river ? 0.9 : 1.7);
	return noise2(vec2(uv.x * 3.1, uv.y * 1.6 / stretch - t)) * 0.55 + noise2(vec2(uv.x * 6.7 + 3.0, uv.y * 3.4 / stretch - t * 1.7)) * 0.30
		+ noise2(vec2(uv.x * 13.0 - 5.0, uv.y * 7.0 / stretch - t * 2.6)) * 0.15;
}

void fragment() {
	vec2 uv = river ? vec2(UV.x * 3.0, UV.y * 0.6) : UV;
	float fall = smoothstep(0.10, 0.42, steep);
	float stretch = 1.0 + fall * 2.5; // falling water is drawn out into threads
	float n = ripples(uv, stretch);
	float nx = ripples(uv + vec2(0.06, 0.0), stretch);
	float ny = ripples(uv + vec2(0.0, 0.08), stretch);
	float across = abs(UV.x - 1.0);
	float alpha;
	float foam;
	if (river) {
		float raw = texture(depth_tex, SCREEN_UV).r;
		vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
		float depth = max(0.0, VERTEX.z - behind.z / behind.w);
		alpha = clamp(0.30 + depth * 0.75, 0.0, 0.92) * smoothstep(0.0, 0.06, depth);
		foam = smoothstep(0.62, 0.84, n) * 0.30 + (1.0 - smoothstep(0.03, 0.16, depth)) * 0.25 * n;
		if (-VERTEX.z > 250.0) {
			alpha = 0.9; // the depth is too coarse there
			foam = 0.0;
		}
	} else {
		float shore = across + (noise2(vec2(UV.y * 0.8, floor(UV.x) * 9.0)) - 0.5) * 0.55;
		alpha = (1.0 - smoothstep(0.58, 0.86, shore)) * mix(0.80, 0.94, fall);
		foam = fall * (0.45 + 0.75 * n) + smoothstep(0.60, 0.82, n) * smoothstep(0.004, 0.06, steep) * 0.75;
	}
	foam = clamp(foam, 0.0, 1.0);
	ALBEDO = mix(river ? vec3(0.055, 0.105, 0.085) : vec3(0.060, 0.085, 0.070), vec3(0.86, 0.91, 0.93), foam);
	NORMAL_MAP = vec3(0.5 + (n - nx) * 1.6, 0.5 + (n - ny) * 1.3, 1.0);
	ROUGHNESS = mix(0.07, 0.55, foam);
	SPECULAR = 0.6;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
