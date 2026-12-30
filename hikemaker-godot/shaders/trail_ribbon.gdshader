shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D surface_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D curb_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 surface_tint = vec3(1.0);
uniform vec3 curb_tint = vec3(0.76, 0.74, 0.70);
uniform float uv_scale = 0.35;
uniform float u_wetness = 0.0;
uniform float u_snow_cover = 0.0;
uniform bool ragged_edge = false; // real maps: the trail ends in the grass without a kerb and never sinks into the distant terrain

void vertex() {
	if (ragged_edge) {
		// Distant terrain is coarser than the trail. Moving a point towards the camera changes its depth, not its place on the screen.
		vec3 v = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		float far = length(v);
		float bias = min(clamp((far - 12.0) * 0.03, 0.0, 9.0), far * 0.5);
		POSITION = PROJECTION_MATRIX * vec4(v * (1.0 - bias / max(far, 0.01)), 1.0);
	}
}

void fragment() {
	vec2 uv = UV * uv_scale;
	vec3 alb = texture(surface_albedo, uv).rgb * surface_tint;
	vec3 c_alb = texture(curb_albedo, uv * 0.9).rgb * curb_tint;
	vec3 nrm = texture(surface_normal, uv).rgb;
	vec3 orm = texture(surface_orm, uv).rgb;
	float tread = COLOR.r;
	if (ragged_edge) {
		float f = abs(UV.x - 1.0); // 0 in the middle, 1 at the edge
		tread = f < 0.5 ? 1.0 - 0.3 * f : 0.85 * (1.0 - f) * 2.0;
	}
	if (ragged_edge && tread + (orm.b - 0.5) * 0.7 + sin(UV.y * 2.3) * 0.06 < 0.34) {
		discard;
	}

	// tread = 1.0 in center tread, 0.0 at stone/earth shoulder skirt
	float tread_m = smoothstep(0.18, 0.72, tread);
	vec3 col = mix(c_alb, alb, tread_m);

	// Subtle center tread polish & edge darkening for crisp readability against grass/rock
	col *= mix(0.78, 1.06, tread_m);
	col *= mix(0.72, 1.05, orm.r);

	// Weather response (wet darkening + snow dusting)
	col *= mix(1.0, 0.66, u_wetness * 0.75);
	float snow_m = clamp(u_snow_cover * (0.45 + 0.35 * (1.0 - tread_m)), 0.0, 0.78);
	col = mix(col, vec3(0.92, 0.95, 0.99), snow_m);

	ALBEDO = col;
	NORMAL_MAP = nrm;
	NORMAL_MAP_DEPTH = 1.15;
	ROUGHNESS = clamp(mix(mix(orm.g, 0.24, u_wetness * 0.75), 0.70, snow_m), 0.16, 0.95);
	SPECULAR = mix(0.28, 0.68, u_wetness);
}
