shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform float u_time = 0.0;

varying float v_kind;
varying vec3 v_local_pos;

void vertex() {
	float phase = INSTANCE_CUSTOM.x;
	float move_spd = INSTANCE_CUSTOM.y;
	float kind_id = INSTANCE_CUSTOM.z;
	v_kind = kind_id;
	v_local_pos = VERTEX;

	if (kind_id < 0.5) {
		// Lizard: lateral S-curve spine & whip-tail slither when scurrying; subtle breath pulse when basking
		if (move_spd > 0.1) {
			float tail_w = clamp(-VERTEX.z, 0.0, 0.5);
			float amp = (0.018 + tail_w * 0.12) * clamp(move_spd * 0.4, 0.0, 1.0);
			VERTEX.x += sin(u_time * 16.0 + phase + VERTEX.z * 9.0) * amp;
		} else {
			VERTEX.y += sin(u_time * 2.5 + phase) * 0.004 * smoothstep(0.0, 0.06, VERTEX.y);
		}
	} else {
		// Squirrel / Rabbit: lively scurrying spine flex & tail bob when bounding
		float amp = 0.016 * clamp(move_spd * 0.35, 0.0, 1.0);
		VERTEX.y += sin(u_time * 13.0 + phase - VERTEX.z * 5.0) * amp;
	}
}

void fragment() {
	vec3 col = pow(max(COLOR.rgb, vec3(0.001)), vec3(2.2));
	float fur_mask = step(0.5, v_kind);
	float dapple = sin(v_local_pos.z * 95.0 + sin(v_local_pos.x * 80.0)) * 0.08;
	col *= 1.0 + dapple;
	float fres = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 3.0) * 0.14 * fur_mask;
	float world_up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
	float sky_rim = (1.0 - fur_mask) * smoothstep(0.15, 0.9, max(world_up, 0.0));
	ALBEDO = col + vec3(0.10, 0.16, 0.06) * sky_rim + col * fres;
	ROUGHNESS = mix(0.30, 0.84, fur_mask);
	SPECULAR = mix(0.68, 0.25, fur_mask);
}
