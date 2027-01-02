shader_type spatial;
// Trees, dwarf pines and rocks of real_nature.gd beyond the lists around the player
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float alpha_cut = 0.30;
uniform vec3 tint = vec3(0.74, 0.88, 0.64);
uniform vec2 u_center = vec2(0.0); // centre of the near lists
uniform float u_near = 90.0;
uniform float u_far = 300.0;
uniform bool card = false; // one upright picture that turns to the camera
uniform bool thin_out = false; // seen from above the plants end gradually, not in a circle
uniform float u_time = 0.0;
uniform float u_cloud_strength = 0.42;
uniform float u_wetness = 0.0;
uniform float u_snow_cover = 0.0;

varying vec3 v_world_pos;
varying float v_up;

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

void vertex() {
	vec3 at = MODEL_MATRIX[3].xyz;
	float d = distance(at.xz, u_center);
	if (thin_out) {
		d /= 1.0 - 0.55 * hash21(at.xz) * smoothstep(60.0, 220.0, CAMERA_POSITION_WORLD.y - at.y);
	}
	// Plants close to the player are drawn by the near lists, here they only cast a shadow
	if ((d < u_near && !IN_SHADOW_PASS) || d > u_far) {
		VERTEX = vec3(0.0);
	} else if (card) {
		vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), CAMERA_POSITION_WORLD - at));
		vec3 to_cam = cross(side, vec3(0.0, 1.0, 0.0));
		float wide = length(MODEL_MATRIX[0].xyz);
		// From above an upright picture would be only a line: it leans back until its crown can be seen
		vec3 look = normalize(CAMERA_POSITION_WORLD - at);
		float lean = smoothstep(0.30, 0.85, look.y);
		vec3 trunk = normalize(mix(vec3(0.0, 1.0, 0.0), cross(look, side), lean * 0.8));
		vec3 world = at + side * VERTEX.x * wide + trunk * VERTEX.y * length(MODEL_MATRIX[1].xyz) + vec3(0.0, 5.0 * lean, 0.0);
		VERTEX = (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz;
		vec3 n = normalize(to_cam * 0.55 + side * VERTEX.x * 0.12 + vec3(0.0, 0.85, 0.0));
		NORMAL = normalize(transpose(mat3(MODEL_MATRIX)) * n);
	}
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_up = 1.0 - UV.y;
}

void fragment() {
	// The normals point outwards on both sides; Godot turns them round on the back
	NORMAL = FRONT_FACING ? NORMAL : -NORMAL;
	vec4 tex = texture(albedo_tex, UV);
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	float cloud = smoothstep(0.48, 0.76, noise2(v_world_pos.xz * 0.0038 + vec2(u_time * 0.008, u_time * 0.003)));
	vec3 col = tex.rgb * COLOR.rgb * tint * mix(0.68, 1.05, v_up) * mix(1.0, 0.65, cloud * u_cloud_strength);
	col *= mix(1.0, 0.78, u_wetness * 0.65);
	float frost = clamp(u_snow_cover * smoothstep(0.30, 0.85, v_up) * 0.68, 0.0, 0.70);
	ALBEDO = mix(col, vec3(0.92, 0.95, 0.99), frost);
	ROUGHNESS = 0.85;
	SPECULAR = 0.2;
	BACKLIGHT = ALBEDO * vec3(0.96, 1.15, 0.68) * 0.55;
}
