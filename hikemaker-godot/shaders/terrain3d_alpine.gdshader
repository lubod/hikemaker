// Terrain3D v1.1.0 Clipmap + HikeMaker Alpine PBR Shader
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx, skip_vertex_transform;

#define MAX_REGIONS 1024

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
    #define fma(a, b, c) ((a) * (b) + (c))
    #define dFdxCoarse(a) dFdx(a)
    #define dFdyCoarse(a) dFdy(a)
#endif

// Terrain3D Private Clipmap Uniforms
group_uniforms private;
uniform vec3 _target_pos = vec3(0.f);
uniform float _mesh_size = 48.f;
uniform float _subdiv = 1.f;
uniform uint _background_mode = 0u; // NONE = 0, FLAT = 1, NOISE = 2
uniform uint _mouse_layer = 0x80000000u;
uniform float _vertex_spacing = 1.0;
uniform float _vertex_density = 1.0;
uniform float _region_size = 1024.0;
uniform float _region_texel_size = 0.0009765625;
uniform int _region_map_size = 32;
uniform int _region_map[1024];
uniform highp sampler2DArray _height_maps : repeat_disable;
uniform highp sampler2DArray _control_maps : repeat_disable;
group_uniforms;

// HikeMaker Alpine PBR Uniforms
group_uniforms alpine_pbr;
uniform sampler2D splat_tex : filter_linear, repeat_disable;
uniform sampler2D macro_normal_tex : filter_linear, repeat_disable;
uniform sampler2D rock_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D meadow_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D meadow_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D meadow_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cobble_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cobble_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cobble_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_orm : filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec2 world_size = vec2(1500.0);
uniform float water_y = 7.5;
uniform bool real_tatry_mode = false;
uniform float real_base_asl = 920.0;
uniform highp sampler2D water_level_tex : filter_nearest, repeat_disable; // water level around the tarns of a real map
uniform sampler2D cover_tex : filter_nearest, repeat_disable; // land cover of a real map, see COVER_* in terrain_system.gd
uniform bool slope_overlay = false;
uniform float u_time = 0.0;
uniform float u_cloud_strength = 0.44;
uniform float u_wetness = 0.0;
uniform float u_rain_amount = 0.0;
uniform float u_snow_cover = 0.0;
group_uniforms;

varying vec3 v_vertex;
varying float v_vertex_xz_dist;
varying vec3 v_camera_pos;

ivec3 get_index_coord(const vec2 uv) {
	vec2 r_uv = round(uv);
	ivec2 pos = ivec2(floor(r_uv * _region_texel_size)) + (_region_map_size / 2);
	int bounds = int(uint(pos.x | pos.y) < uint(_region_map_size));
	int safe_idx = bounds != 0 ? (pos.y * _region_map_size + pos.x) : 0;
	int map_val = bounds != 0 ? _region_map[safe_idx] : 0;
	int raw_index = map_val - 1;
	int is_region = bounds * int(raw_index >= 0) * int(raw_index < MAX_REGIONS);
	int is_dummy = bounds * int(map_val < 0);
	int layer_index = is_region * raw_index
	               + is_dummy * (map_val - 1)
	               - (1 - is_region - is_dummy);
	return ivec3(ivec2(mod(r_uv, _region_size)), layer_index);
}

bool is_none_bg(const vec2 uv) {
	ivec4 regions = ivec4(
		get_index_coord(uv - vec2(0.5, 0.0)).z,
		get_index_coord(uv - vec2(0.0, 0.5)).z,
		get_index_coord(uv + vec2(1.0, 0.0)).z,
		get_index_coord(uv + vec2(0.0, 1.0)).z);
	return any(equal(regions, ivec4(-1)));
}

float interpolated_height(vec2 pos) {
	const vec2 offsets = vec2(0, 1);
	vec2 index_id = floor(pos);
	ivec3 index[4];
	index[0] = get_index_coord(index_id + offsets.xy);
	index[1] = get_index_coord(index_id + offsets.yy);
	index[2] = get_index_coord(index_id + offsets.yx);
	index[3] = get_index_coord(index_id + offsets.xx);
	float h0 = index[0].z >= 0 ? texelFetch(_height_maps, index[0], 0).r : 0.0;
	float h1 = index[1].z >= 0 ? texelFetch(_height_maps, index[1], 0).r : h0;
	float h2 = index[2].z >= 0 ? texelFetch(_height_maps, index[2], 0).r : h0;
	float h3 = index[3].z >= 0 ? texelFetch(_height_maps, index[3], 0).r : h0;
	vec2 f = fract(pos);
	vec2 i = 1.0 - f;
	vec4 w = vec4(i.x * f.y, f.x * f.y, f.x * i.y, i.x * i.y);
	return h0 * w[0] + h1 * w[1] + h2 * w[2] + h3 * w[3];
}

void vertex() {
	v_camera_pos = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	v_vertex = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_vertex_xz_dist = length(v_vertex.xz - _target_pos.xz);

	float scale = MODEL_MATRIX[0][0];
	float inv_scale = 1.0 / scale;
	float max_xz = max(abs(v_vertex.x - _target_pos.x), abs(v_vertex.z - _target_pos.z));
	float vertex_lerp = smoothstep(0.0, 1.0, (max_xz * inv_scale - _mesh_size - 4.0) / (_mesh_size - 4.0));
	vec2 vertex_fract = fract(VERTEX.xz * 0.5) * 2.0;
	vec2 shift = (scale < _vertex_spacing / _subdiv + 1e-6) ?
		mix(vertex_fract, vec2(vertex_fract.x, -vertex_fract.y),
			round(fract(round(mod(v_vertex.z * inv_scale, 4.0)) *
			round(mod(v_vertex.x * inv_scale, 4.0)) * 0.25))) :
		vertex_fract * round((fract(v_vertex.xz * 0.25 * inv_scale) - 0.5) * 4.0);
	vec2 start_pos = v_vertex.xz * _vertex_density;
	vec2 end_pos = (v_vertex.xz - shift * scale) * _vertex_density;
	v_vertex.xz -= shift * scale * vertex_lerp;

	UV = v_vertex.xz * _vertex_density;
	UV2 = fma(UV, vec2(_region_texel_size), vec2(0.5 * _region_texel_size));

	ivec3 v_region = get_index_coord(start_pos);
	uint control = v_region.z >= 0 ? floatBitsToUint(texelFetch(_control_maps, ivec3(min(v_region.xy, textureSize(_control_maps, 0).xy - 1), v_region.z), 0)).r : 0u;
	bool hole = bool(control >> 2u & 0x1u);

	if (!(CAMERA_VISIBLE_LAYERS == _mouse_layer) &&
			(hole || (_background_mode == 0u && is_none_bg(UV)))) {
		v_vertex.x = 0.0 / 0.0;
	} else {
		float h;
		if (scale < _vertex_spacing) {
			h = interpolated_height(UV);
		} else {
			ivec3 coord_a = get_index_coord(start_pos);
			ivec3 coord_b = get_index_coord(end_pos);
			float ha = coord_a.z >= 0 ? texelFetch(_height_maps, coord_a, 0).r : 0.0;
			float hb = coord_b.z >= 0 ? texelFetch(_height_maps, coord_b, 0).r : ha;
			h = mix(ha, hb, vertex_lerp);
		}
		v_vertex.y = h;
	}

	VERTEX = (VIEW_MATRIX * vec4(v_vertex, 1.0)).xyz;
	NORMAL = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	BINORMAL = normalize((MODELVIEW_MATRIX * vec4(BINORMAL, 0.0)).xyz);
	TANGENT = normalize((MODELVIEW_MATRIX * vec4(TANGENT, 0.0)).xyz);
}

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

vec4 triplanar_sample(sampler2D tex, vec3 wp, vec3 wn, float scale) {
	vec3 b = pow(abs(wn), vec3(4.0));
	b /= max(dot(b, vec3(1.0)), 0.001);
	return texture(tex, wp.zy * scale) * b.x + texture(tex, wp.xz * scale) * b.y + texture(tex, wp.xy * scale) * b.z;
}

// The compressed textures only hold x and y
vec3 unpack_normal(vec4 stored) {
	vec2 xy = stored.xy * 2.0 - 1.0;
	return vec3(xy, sqrt(max(0.0, 1.0 - dot(xy, xy))));
}

vec3 triplanar_world_normal(sampler2D ntex, vec3 wp, vec3 wn, float scale, float strength) {
	vec3 b = pow(abs(wn), vec3(4.0));
	b /= max(dot(b, vec3(1.0)), 0.001);
	vec3 tx = unpack_normal(texture(ntex, wp.zy * scale));
	vec3 ty = unpack_normal(texture(ntex, wp.xz * scale));
	vec3 tz = unpack_normal(texture(ntex, wp.xy * scale));
	tx.xy *= strength;
	ty.xy *= strength;
	tz.xy *= strength;
	float sx = wn.x >= 0.0 ? 1.0 : -1.0;
	float sy = wn.y >= 0.0 ? 1.0 : -1.0;
	float sz = wn.z >= 0.0 ? 1.0 : -1.0;
	vec3 nx = vec3(abs(wn.x) * max(0.001, tx.z) * sx, tx.y + wn.y, -tx.x * sx + wn.z);
	vec3 ny = vec3(ty.x + wn.x, abs(wn.y) * max(0.001, ty.z) * sy, -ty.y * sy + wn.z);
	vec3 nz = vec3(tz.x * sz + wn.x, tz.y + wn.y, abs(wn.z) * max(0.001, tz.z) * sz);
	return normalize(nx * b.x + ny * b.y + nz * b.z);
}

// How much of the ground is forest, dwarf pines and bare rock, smooth between the cells
vec3 land_cover(vec2 xz) {
	ivec2 dim = textureSize(cover_tex, 0);
	vec2 at = (xz / world_size + vec2(0.5)) * vec2(dim) - vec2(0.5);
	ivec2 cell = ivec2(floor(at));
	vec2 f = fract(at);
	vec3 sum = vec3(0.0);
	for (int i = 0; i < 4; i++) {
		ivec2 o = ivec2(i & 1, i >> 1);
		int kind = int(texelFetch(cover_tex, clamp(cell + o, ivec2(0), dim - ivec2(1)), 0).r * 255.0 + 0.5);
		float w = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y);
		sum += w * vec3(float(kind == 1), float(kind == 2), kind == 5 ? 1.0 : (kind == 4 ? 0.75 : 0.0));
	}
	return sum;
}

float local_water_y(vec2 xz) {
	if (real_tatry_mode) {
		return texture(water_level_tex, xz / world_size + vec2(0.5)).r;
	}
	if (distance(xz, vec2(0.0, -68.0)) < 23.0) return 33.0;
	if (distance(xz, vec2(235.0, -225.0)) < 54.0) return 28.0;
	if (distance(xz, vec2(-195.0, -205.0)) < 28.0) return 25.0;
	if (distance(xz, vec2(-155.0, 275.0)) < 24.0) return 11.7;
	return water_y;
}

float cloud_shadow_at(vec2 xz) {
	vec2 uv = xz * 0.0038 + vec2(u_time * 0.008, u_time * 0.003);
	float n = fbm(uv) * 0.7 + fbm(uv * 2.3 - vec2(u_time * 0.004, 0.0)) * 0.3;
	return smoothstep(0.48, 0.76, n);
}

vec3 sample_anti_tile(sampler2D tex, vec2 p_uv, float blend_w) {
	vec2 uv_b = mat2(vec2(0.7986, -0.6018), vec2(0.6018, 0.7986)) * p_uv * 1.17 + vec2(3.7, 8.2);
	return mix(texture(tex, p_uv).rgb, texture(tex, uv_b).rgb, blend_w);
}

vec3 sample_anti_tile_nrm(sampler2D ntex, vec2 p_uv, float blend_w) {
	vec2 uv_b = mat2(vec2(0.7986, -0.6018), vec2(0.6018, 0.7986)) * p_uv * 1.17 + vec2(3.7, 8.2);
	vec3 na = texture(ntex, p_uv).rgb * 2.0 - 1.0;
	vec3 nb = texture(ntex, uv_b).rgb * 2.0 - 1.0;
	vec2 rot_nb = mat2(vec2(0.7986, 0.6018), vec2(-0.6018, 0.7986)) * nb.xy;
	return normalize(mix(na, vec3(rot_nb.x, rot_nb.y, nb.z), blend_w));
}

float height_blend(float h_a, float h_b, float factor, float contrast) {
	float f = clamp(factor, 0.0, 1.0);
	float diff = (h_b - h_a) * contrast;
	return smoothstep(0.05, 0.95, clamp(f + diff * (f * (1.0 - f) * 4.0), 0.0, 1.0));
}

void fragment() {
	vec2 h_uv = UV;
	const vec3 offsets = vec3(0, 1, 2);
	vec2 index_id = floor(h_uv);
	vec2 weight = min(fract(h_uv), 1.0 - 1e-7);
	vec2 invert = 1.0 - weight;
	vec4 weights = vec4(
		invert.x * weight.y,
		weight.x * weight.y,
		weight.x * invert.y,
		invert.x * invert.y
	);

	vec3 base_ddx = dFdxCoarse(v_vertex);
	vec3 base_ddy = dFdyCoarse(v_vertex);
	float region_mip = log2(max(length(base_ddx.xz), length(base_ddy.xz)) * _vertex_density);
	bool bilerp = region_mip < 4.0;

	ivec3 index[4];
	index[0] = get_index_coord(index_id + offsets.xy);
	index[1] = get_index_coord(index_id + offsets.yy);
	index[2] = get_index_coord(index_id + offsets.yx);
	index[3] = get_index_coord(index_id + offsets.xx);

	vec3 index_normal[4];
	float h_n[4];
	h_n[3] = index[3].z >= 0 ? texelFetch(_height_maps, index[3], 0).r : v_vertex.y;
	h_n[2] = index[2].z >= 0 ? texelFetch(_height_maps, index[2], 0).r : h_n[3];
	h_n[0] = index[0].z >= 0 ? texelFetch(_height_maps, index[0], 0).r : h_n[3];
	index_normal[3] = normalize(vec3(h_n[3] - h_n[2], _vertex_spacing, h_n[3] - h_n[0]));

	vec3 w_normal = index_normal[3];

	if (bilerp) {
		h_n[1] = index[1].z >= 0 ? texelFetch(_height_maps, index[1], 0).r : h_n[3];
		ivec3 i4 = get_index_coord(index_id + offsets.yz);
		ivec3 i5 = get_index_coord(index_id + offsets.zy);
		ivec3 i6 = get_index_coord(index_id + offsets.zx);
		ivec3 i7 = get_index_coord(index_id + offsets.xz);
		float h_4 = i4.z >= 0 ? texelFetch(_height_maps, i4, 0).r : h_n[1];
		float h_5 = i5.z >= 0 ? texelFetch(_height_maps, i5, 0).r : h_n[1];
		float h_6 = i6.z >= 0 ? texelFetch(_height_maps, i6, 0).r : h_n[2];
		float h_7 = i7.z >= 0 ? texelFetch(_height_maps, i7, 0).r : h_n[0];

		index_normal[0] = normalize(vec3(h_n[0] - h_n[1], _vertex_spacing, h_n[0] - h_7));
		index_normal[1] = normalize(vec3(h_n[1] - h_5, _vertex_spacing, h_n[1] - h_4));
		index_normal[2] = normalize(vec3(h_n[2] - h_6, _vertex_spacing, h_n[2] - h_n[1]));

		w_normal =
			index_normal[0] * weights[0] +
			index_normal[1] * weights[1] +
			index_normal[2] * weights[2] +
			index_normal[3] * weights[3];
	}

	vec3 wn = normalize(w_normal);
	vec3 wp = v_vertex;
	vec3 cam_pos = v_camera_pos;
	float slope = 1.0 - clamp(wn.y, 0.0, 1.0);
	float slope_deg = degrees(acos(clamp(wn.y, 0.0, 1.0)));

	// Concavity ambient occlusion sampled safely across active Terrain3D regions
	ivec3 ao_idx_l = get_index_coord(index_id + vec2(-3.0, 0.0));
	ivec3 ao_idx_r = get_index_coord(index_id + vec2(3.0, 0.0));
	ivec3 ao_idx_d = get_index_coord(index_id + vec2(0.0, -3.0));
	ivec3 ao_idx_u = get_index_coord(index_id + vec2(0.0, 3.0));
	float ao_hl = ao_idx_l.z >= 0 ? texelFetch(_height_maps, ao_idx_l, 0).r : wp.y;
	float ao_hr = ao_idx_r.z >= 0 ? texelFetch(_height_maps, ao_idx_r, 0).r : wp.y;
	float ao_hd = ao_idx_d.z >= 0 ? texelFetch(_height_maps, ao_idx_d, 0).r : wp.y;
	float ao_hu = ao_idx_u.z >= 0 ? texelFetch(_height_maps, ao_idx_u, 0).r : wp.y;
	float h_avg3 = (ao_hl + ao_hr + ao_hd + ao_hu) * 0.25;
	// Compared with the exact height, not with the simplified distant mesh; the same slope counts the same on every spacing
	float exact_y = bilerp ? dot(vec4(h_n[0], h_n[1], h_n[2], h_n[3]), weights) : h_n[3];
	float v_ao = clamp(1.0 - max(0.0, (h_avg3 - exact_y) * (real_tatry_mode ? 0.08 : 0.22)), 0.42, 1.0);

	if (slope_overlay) {
		vec3 s_col = vec3(0.18, 0.72, 0.38);
		if (slope_deg >= 35.0) s_col = vec3(0.76, 0.16, 0.22);
		else if (slope_deg >= 24.0) s_col = vec3(0.92, 0.45, 0.18);
		else if (slope_deg >= 14.0) s_col = vec3(0.22, 0.56, 0.90);
		ALBEDO = s_col;
		ROUGHNESS = 0.85;
		vec3 o_ref = abs(wn.z) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 0.0, 1.0);
		vec3 o_tan = normalize(cross(wn, o_ref));
		vec3 o_bin = normalize(cross(wn, o_tan));
		NORMAL = normalize(mat3(VIEW_MATRIX) * wn);
		TANGENT = normalize(mat3(VIEW_MATRIX) * o_tan);
		BINORMAL = normalize(mat3(VIEW_MATRIX) * o_bin);
	} else {
		float h = wp.y;
		float h_biome = real_tatry_mode ? ((h + real_base_asl - 900.0) * 0.044 + 8.0) : h;
		float loc_wy = local_water_y(wp.xz);
		vec2 uv = wp.xz * 0.11;
		vec2 ddx_uv = dFdx(uv);
		vec2 ddy_uv = dFdy(uv);
		float macro = fbm(wp.xz * (real_tatry_mode ? 0.012 : 0.032));
		float tile_blend = smoothstep(0.28, 0.74, noise2(wp.xz * 0.055 + vec2(9.1, 2.3)));

		// Distance-faded 4-step Parallax Occlusion Mapping (POM) within 18m with explicit gradients
		float cam_dist = length(cam_pos - wp);
		float pom_w = (1.0 - smoothstep(10.0, 18.0, cam_dist)) * (1.0 - smoothstep(0.28, 0.55, slope));
		if (pom_w > 0.01) {
			vec3 v_dir = normalize(cam_pos - wp);
			vec2 step_uv = -v_dir.xz / max(0.38, abs(v_dir.y)) * (0.022 * pom_w) / 4.0;
			vec2 cur_uv = uv;
			float layer_d = 0.0;
			float shore_w = 1.0 - smoothstep(loc_wy - 0.2, loc_wy + 1.0, h);
			float for_w = smoothstep(0.36, 0.68, macro) * smoothstep(10.0, 17.0, h_biome);
			for (int pi = 0; pi < 4; pi++) {
				float hm = textureGrad(meadow_orm, cur_uv, ddx_uv, ddy_uv).b;
				float hf = textureGrad(forest_orm, cur_uv * 1.15, ddx_uv * 1.15, ddy_uv * 1.15).b;
				float hc = textureGrad(cobble_orm, cur_uv * 1.35, ddx_uv * 1.35, ddy_uv * 1.35).b;
				float h_sample = mix(mix(hm, hf, for_w), hc, shore_w);
				if (1.0 - h_sample <= layer_d) {
					break;
				}
				cur_uv += step_uv;
				layer_d += 0.25;
			}
			uv = cur_uv;
		}

		vec3 m_alb = sample_anti_tile(meadow_albedo, uv, tile_blend);
		vec3 m_nrm = sample_anti_tile_nrm(meadow_normal, uv, tile_blend);
		vec3 m_orm = sample_anti_tile(meadow_orm, uv, tile_blend);
		float pasture_var = fbm(wp.xz * 0.018);
		float dry_patch = fbm(wp.xz * 0.028 + vec2(4.2, -3.7));
		float clover_var = fbm(wp.xz * 0.085);
		float loam_var = fbm(wp.xz * 0.14);
		vec3 meadow_tint = mix(vec3(0.45, 0.62, 0.31), vec3(0.74, 0.72, 0.38), pasture_var);
		meadow_tint = mix(meadow_tint, vec3(0.80, 0.69, 0.42), smoothstep(0.56, 0.84, dry_patch) * 0.40);
		meadow_tint = mix(meadow_tint, vec3(0.26, 0.45, 0.22), smoothstep(0.55, 0.85, clover_var) * 0.44);
		meadow_tint = mix(meadow_tint, vec3(0.44, 0.37, 0.23), smoothstep(0.64, 0.90, loam_var) * 0.28);
		m_alb *= meadow_tint;

		// A little noise hides the 10 m cells of the land cover
		vec3 cover = real_tatry_mode ? land_cover(wp.xz + (vec2(noise2(wp.xz * 0.21), noise2(wp.zx * 0.23 + 7.0)) - 0.5) * 9.0) : vec3(0.0);
		float forest_fac = real_tatry_mode
			? max(cover.r * 0.95, cover.g * 0.55) * (1.0 - smoothstep(0.32, 0.52, slope))
			: smoothstep(0.36, 0.68, macro) * smoothstep(10.0, 17.0, h_biome) * (1.0 - smoothstep(28.0, 42.0, h_biome)) * 0.85;
		vec3 f_alb = vec3(0.14, 0.22, 0.10);
		vec3 f_nrm = vec3(0.0, 0.0, 1.0);
		vec3 f_orm = vec3(1.0, 0.85, 0.5);
		if (forest_fac > 0.005) {
			float litter_var = fbm(wp.xz * 0.09);
			vec3 forest_tint = mix(vec3(0.28, 0.42, 0.20), vec3(0.36, 0.28, 0.18), litter_var);
			f_alb = sample_anti_tile(forest_albedo, uv * 1.15, tile_blend) * forest_tint;
			f_nrm = sample_anti_tile_nrm(forest_normal, uv * 1.15, tile_blend);
			f_orm = sample_anti_tile(forest_orm, uv * 1.15, tile_blend);
		}

		vec2 splat_uv = wp.xz / world_size + vec2(0.5);
		bool in_splat = splat_uv.x >= 0.0 && splat_uv.x <= 1.0 && splat_uv.y >= 0.0 && splat_uv.y <= 1.0;
		vec4 sp = in_splat ? texture(splat_tex, splat_uv) : vec4(0.0);
		if (real_tatry_mode) {
			sp = vec4(0.0, sp.r, sp.g, 0.0); // real maps store only dirt and asphalt
		}
		float subalpine_band = smoothstep(real_tatry_mode ? 28.0 : 19.0, real_tatry_mode ? 36.0 : 29.0, h_biome) * (1.0 - smoothstep(real_tatry_mode ? 48.0 : 46.0, real_tatry_mode ? 62.0 : 58.0, h_biome));
		float scree_w = smoothstep(0.19, 0.35, slope) * smoothstep(22.0, 32.0, h_biome);
		float gravel_var = (macro - 0.5) * 0.72 + (fbm(wp.xz * 0.14) - 0.5) * 0.45;
		float shore_fac = clamp((1.0 - smoothstep(loc_wy - 0.25, loc_wy + 1.05 + gravel_var, h)) * 0.96, 0.0, 1.0);
		bool need_cobble = (shore_fac > 0.005) || (subalpine_band > 0.005 && scree_w > 0.005) || (sp.g > 0.005);
		vec3 c_alb = vec3(0.52, 0.53, 0.54);
		vec3 c_nrm = vec3(0.0, 0.0, 1.0);
		vec3 c_orm = vec3(1.0, 0.85, 0.5);
		if (need_cobble) {
			c_alb = sample_anti_tile(cobble_albedo, uv * 1.35, tile_blend);
			c_nrm = sample_anti_tile_nrm(cobble_normal, uv * 1.35, tile_blend);
			c_orm = sample_anti_tile(cobble_orm, uv * 1.35, tile_blend);
		}

		float snow_line = (real_tatry_mode ? mix(86.0, 16.0, u_snow_cover) : mix(59.0, 6.8, u_snow_cover)) + slope * mix(26.0, 11.0, u_snow_cover) + (macro - 0.5) * 9.0 - (1.0 - v_ao) * mix(16.0, 6.0, u_snow_cover);
		float snow_ledge = smoothstep(mix(0.56, 0.26, u_snow_cover), mix(0.76, 0.54, u_snow_cover), wn.y + (1.0 - v_ao) * 0.16);
		float snow_drift = (u_snow_cover > 0.01) ? clamp(0.85 + (fbm(wp.xz * 0.09) - 0.35) * 0.65, 0.4, 1.0) : 1.0;
		float snow_fac = smoothstep(snow_line - 2.5, snow_line + 3.5, h_biome) * snow_ledge * (1.0 - smoothstep(0.34, mix(0.56, 0.78, u_snow_cover), slope));
		snow_fac = clamp(snow_fac * mix(1.0, snow_drift, u_snow_cover), 0.0, 1.0);
		vec3 s_alb = vec3(0.94, 0.96, 1.0);
		vec3 s_nrm = vec3(0.0, 0.0, 1.0);
		vec3 s_orm = vec3(1.0, 0.55, 0.6);
		if (snow_fac > 0.005) {
			s_alb = sample_anti_tile(snow_albedo, uv * 0.75, tile_blend) * vec3(1.02, 1.04, 1.08);
			s_nrm = sample_anti_tile_nrm(snow_normal, uv * 0.75, tile_blend);
			s_orm = sample_anti_tile(snow_orm, uv * 0.75, tile_blend);
		}

		float rock_fac = clamp(max(smoothstep(0.24, 0.43, slope), smoothstep(42.0, 56.0, h_biome) * 0.92), 0.0, 1.0);
		if (real_tatry_mode) {
			float bare = smoothstep(0.30, 0.75, cover.b + (macro - 0.5) * 0.5);
			rock_fac = clamp(max(smoothstep(0.27, 0.45, slope) * (1.0 - max(cover.r, cover.g) * 0.6 * (1.0 - smoothstep(0.34, 0.50, slope))), bare * 0.94), 0.0, 1.0);
		}
		vec3 r_alb = vec3(0.5);
		vec3 r_orm = vec3(1.0, 0.85, 0.5);
		vec3 r_world_nrm = wn;
		if (rock_fac > 0.005) {
			// From afar the repeated texture would show as a net: it is bent, and a much larger one takes over
			float r_far = real_tatry_mode ? smoothstep(60.0, 500.0, cam_dist) : 0.0;
			vec3 rp = wp + (vec3(macro, fbm(wp.zx * 0.017 + 4.0), fbm(wp.xz * 0.015 - 9.0)) - 0.5) * 70.0 * r_far;
			vec3 r_macro = triplanar_sample(rock_albedo, rp, wn, 0.022).rgb;
			vec3 r_micro = triplanar_sample(rock_albedo, rp, wn, mix(0.095, 0.0067, step(0.5, r_far))).rgb;
			vec3 r_orm_ma = triplanar_sample(rock_orm, rp, wn, 0.022).rgb;
			vec3 r_orm_mi = triplanar_sample(rock_orm, rp, wn, 0.095).rgb;
			r_orm = mix(r_orm_ma, r_orm_mi, 0.56);
			vec3 r_base = mix(r_macro, r_micro, 0.56);
			float r_luma = dot(r_base, vec3(0.299, 0.587, 0.114));
			r_base = mix(r_base, vec3(r_luma), 0.62);
			float rock_warp = fbm(wp.xz * 0.035 + vec2(2.1, -4.8)) * 7.5 + macro * 4.2;
			float dip_bed = sin(wp.y * 0.24 + wp.x * 0.12 - wp.z * 0.09 + rock_warp);
			float vert_joint = sin((wp.x * 0.22 - wp.z * 0.19) + rock_warp * 1.15);
			float vert_flute = sin((wp.x * 0.36 - wp.z * 0.30) + fbm(wp.xz * 0.06) * 4.2);
			float horz_strata = sin(wp.y * 0.32 + wp.x * 0.08 - wp.z * 0.07 + rock_warp * 0.75);
			float dolomites_alt = smoothstep(46.0, 82.0, h_biome);
			vec3 low_rock_tint = mix(vec3(0.36, 0.39, 0.43), vec3(0.62, 0.61, 0.58), smoothstep(-0.45, 0.65, dip_bed));
			vec3 high_dolomite_tint = real_tatry_mode
				? mix(vec3(0.42, 0.44, 0.48), vec3(0.68, 0.67, 0.66), smoothstep(-0.35, 0.60, horz_strata))
				: mix(vec3(0.58, 0.61, 0.66), vec3(0.88, 0.85, 0.80), smoothstep(-0.35, 0.60, horz_strata));
			vec3 rock_tint = mix(low_rock_tint, high_dolomite_tint, dolomites_alt);
			if (real_tatry_mode) {
				// Granite has no beds: from afar they would look like contour lines
				rock_tint = mix(rock_tint, mix(vec3(0.45, 0.46, 0.48), vec3(0.58, 0.575, 0.56), macro), smoothstep(60.0, 400.0, cam_dist));
			}
			float seam = 1.0 - smoothstep(0.76, 0.99, abs(horz_strata)) * 0.15 - smoothstep(0.82, 0.99, abs(vert_joint)) * 0.11 - smoothstep(0.76, 0.99, abs(vert_flute)) * 0.16;
			float faces = 0.74 + 0.52 * fbm(vec2(wp.x + wp.z * 0.6, wp.y * 0.45 + wp.z * 0.5) * 0.011); // darker and lighter walls instead of the joints
			r_alb = r_base * rock_tint * mix(seam, faces, r_far);
			float rock_lichen = smoothstep(0.58, 0.85, fbm(wp.xz * 0.16 + vec2(7.3, 1.9))) * (1.0 - smoothstep(32.0, 56.0, h_biome));
			r_alb = mix(r_alb, vec3(0.46, 0.48, 0.30) * r_luma, rock_lichen * 0.35);
			float rock_ledge_green = smoothstep(0.60, 0.84, wn.y) * (1.0 - smoothstep(26.0, 44.0, h_biome)) * smoothstep(0.32, 0.68, fbm(wp.xz * 0.11));
			r_alb = mix(r_alb, m_alb * vec3(0.76, 0.90, 0.64), rock_ledge_green * 0.65);
			float rock_seep = smoothstep(0.62, 0.88, fbm(vec2(wp.x * 0.30 + wp.z * 0.30, wp.y * 0.045))) * smoothstep(0.18, 0.55, slope);
			r_alb *= mix(1.0, 0.64, rock_seep);
			r_orm.g = mix(r_orm.g, 0.32, rock_seep * 0.75);
			vec3 r_nrm_macro = triplanar_world_normal(rock_normal, rp, wn, 0.055, mix(1.38, 0.35, r_far));
			vec3 r_nrm_micro = r_far < 0.5 ? triplanar_world_normal(rock_normal, rp, wn, 0.24, 0.90 * (1.0 - 2.0 * r_far)) : triplanar_world_normal(rock_normal, rp, wn, 0.0067, 1.8 * r_far - 0.9);
			r_world_nrm = normalize(r_nrm_macro + (r_nrm_micro - wn) * 0.60);
		}

		float forest_mask = height_blend(m_orm.b, f_orm.b, forest_fac, 0.48);
		vec3 base_col = mix(m_alb, f_alb, forest_mask);
		vec3 base_nrm = mix(m_nrm, f_nrm, forest_mask);
		vec3 cur_orm = mix(m_orm, f_orm, forest_mask);

		// High/Low Tatras subalpine hoľné lúky + dark kosodrevina belts + pale Dolomites talus/scree fans (h_biome = 19..58m)
		if (subalpine_band > 0.005) {
			float koso_patch = smoothstep(0.44, 0.68, fbm(wp.xz * 0.075 + vec2(3.1, -5.4))) * (1.0 - smoothstep(0.24, 0.40, slope));
			vec3 alpine_turf = m_alb * vec3(0.88, 1.02, 0.62);
			vec3 koso_col = vec3(0.07, 0.18, 0.08) * (0.85 + 0.30 * macro);
			vec3 scree_col = c_alb * mix(vec3(0.74, 0.77, 0.81), vec3(0.90, 0.91, 0.92), smoothstep(32.0, 56.0, h_biome));
			vec3 subalpine_col = mix(alpine_turf, koso_col, koso_patch * 0.78);
			subalpine_col = mix(subalpine_col, scree_col, scree_w);
			float subalpine_fac = subalpine_band * max(koso_patch * 0.80, scree_w * 0.92);
			float subalpine_mask = height_blend(cur_orm.b, c_orm.b, subalpine_fac, 0.45);
			base_col = mix(base_col, subalpine_col, subalpine_mask);
			base_nrm = mix(base_nrm, c_nrm, subalpine_mask * scree_w * 0.76);
			cur_orm = mix(cur_orm, c_orm, subalpine_mask * scree_w);
		}

		// River & lake cobbles, gravel bars, and wet bank transition (main + elevated alpine tarns)
		float wet_factor = 0.0;
		if (shore_fac > 0.005) {
			float shore_mask = height_blend(cur_orm.b, c_orm.b, shore_fac, 0.52);
			base_col = mix(base_col, c_alb, shore_mask);
			base_nrm = mix(base_nrm, c_nrm, shore_mask);
			cur_orm = mix(cur_orm, c_orm, shore_mask);
			wet_factor = 1.0 - smoothstep(loc_wy - 0.15, loc_wy + 0.42, h);
			base_col *= mix(1.0, 0.62, wet_factor);
		}

		// Submerged riverbed & lakebed: subtle olive algal silt & animated sunlight caustics
		float sub_depth = max(0.0, loc_wy - 0.04 - h);
		float sub_mask = smoothstep(0.0, 0.35, sub_depth);
		if (sub_mask > 0.001) {
			float algae_noise = smoothstep(0.32, 0.78, fbm(wp.xz * 0.26));
			vec3 algae_tint = mix(vec3(0.20, 0.28, 0.16), vec3(0.28, 0.36, 0.22), algae_noise);
			base_col = mix(base_col, base_col * 0.68 + algae_tint * 0.36, sub_mask * 0.62);
			float c_a = sin(wp.x * 2.4 + u_time * 1.4 + fbm(wp.xz * 0.6) * 3.1) * cos(wp.z * 2.2 - u_time * 1.15);
			float c_b = sin((wp.x - wp.z) * 3.1 + u_time * 1.85);
			float caustics = pow(clamp((c_a * 0.55 + c_b * 0.45) * 0.5 + 0.5, 0.0, 1.0), 4.0);
			float depth_fade = exp(-sub_depth * 0.36) * sub_mask * clamp(wn.y, 0.2, 1.0);
			base_col += vec3(0.18, 0.25, 0.22) * caustics * depth_fade * (1.0 - u_cloud_strength * 0.45);
		}

		float rock_mask = height_blend(cur_orm.b, r_orm.b, rock_fac, 0.44);
		base_col = mix(base_col, r_alb * mix(0.66, 1.04, v_ao), rock_mask);
		cur_orm = mix(cur_orm, r_orm, rock_mask);

		float snow_mask = height_blend(cur_orm.b, s_orm.b * 0.9 + 0.1, snow_fac, 0.46);
		base_col = mix(base_col, s_alb, snow_mask);
		base_nrm = mix(base_nrm, s_nrm, snow_mask);
		cur_orm = mix(cur_orm, s_orm, snow_mask);

		if (in_splat && (sp.r + sp.g + sp.b + sp.a) > 0.005) {
			vec3 d_alb = texture(dirt_albedo, uv * 1.4).rgb * vec3(0.72, 0.66, 0.56);
			vec3 d_nrm = texture(dirt_normal, uv * 1.4).rgb * 2.0 - 1.0;
			vec3 d_orm = texture(dirt_orm, uv * 1.4).rgb;

			float trail_noise = smoothstep(0.18, 0.78, fbm(wp.xz * 0.42));
			float path_edge = fbm(wp.xz * 0.55);
			float animal_soil = height_blend(cur_orm.b, d_orm.b, clamp(sp.r * (0.45 + 0.55 * trail_noise) * (1.0 - rock_mask * 0.88), 0.0, 1.0), 0.40);
			float animal_scuff = clamp(sp.r * rock_mask * 0.65, 0.0, 1.0);
			base_col = mix(base_col, d_alb * 0.78, animal_soil * 0.72 * (1.0 - u_snow_cover * 0.65));
			base_col = mix(base_col, r_alb * 1.14, animal_scuff);
			if (sp.g > 0.005) {
				float dirt_wear = clamp(sp.g * (0.72 + 0.45 * path_edge), 0.0, 1.0);
				float center_tuft = smoothstep(0.84, 0.99, sp.g) * smoothstep(0.46, 0.78, fbm(wp.xz * 0.34)) * 0.24 * (1.0 - smoothstep(16.0, 28.0, h));
				float dirt_m = height_blend(cur_orm.b, d_orm.b, clamp(dirt_wear - center_tuft, 0.0, 1.0) * (1.0 - u_snow_cover * 0.42), 0.44);
				float stone_path_w = clamp(mix(0.42, 0.80, smoothstep(14.0, 30.0, h)) + smoothstep(0.42, 0.78, path_edge) * 0.22, 0.0, 0.92);
				float stone_blend = height_blend(d_orm.b, c_orm.b, stone_path_w, 0.55);
				vec3 flagstone_alb = c_alb * vec3(0.82, 0.84, 0.86);
				vec3 path_col = mix(d_alb, flagstone_alb, stone_blend);
				vec3 path_nrm = normalize(mix(d_nrm, c_nrm, stone_blend));
				vec3 path_orm = mix(d_orm, c_orm, stone_blend);
				base_col = mix(base_col, path_col, dirt_m * 0.94);
				base_nrm = mix(base_nrm, path_nrm, max(animal_soil * 0.68, dirt_m * 0.92));
				cur_orm = mix(cur_orm, path_orm, clamp(max(animal_soil * 0.6, dirt_m), 0.0, 1.0));
			} else if (animal_soil > 0.005) {
				base_nrm = mix(base_nrm, d_nrm, animal_soil * 0.68);
				cur_orm = mix(cur_orm, d_orm, animal_soil * 0.6);
			}
			if (sp.b > 0.005) {
				vec3 a_alb = texture(asphalt_albedo, uv * 1.8).rgb;
				vec3 a_nrm = texture(asphalt_normal, uv * 1.8).rgb * 2.0 - 1.0;
				vec3 a_orm = texture(asphalt_orm, uv * 1.8).rgb;
				base_col = mix(base_col, a_alb, sp.b * 0.96 * (1.0 - u_snow_cover * 0.45));
				base_nrm = mix(base_nrm, a_nrm, sp.b * 0.85);
				cur_orm = mix(cur_orm, a_orm, sp.b * 0.9);
			}
			if (sp.a > 0.005) {
				base_col = mix(base_col, vec3(0.42, 0.43, 0.46), sp.a * 0.9 * (1.0 - u_snow_cover * 0.45));
			}
		}

		vec3 ground_pert = normalize(wn + vec3(base_nrm.x, 0.0, -base_nrm.y) * 0.75);
		vec3 world_pert = normalize(mix(ground_pert, r_world_nrm, rock_mask * (1.0 - snow_mask * 0.75)));
		if (in_splat) {
			vec3 mn_s = texture(macro_normal_tex, splat_uv).rgb;
			vec2 mn_xz = mn_s.rg * 2.0 - 1.0;
			vec3 mn_w = normalize(vec3(mn_xz.x, sqrt(max(0.05, 1.0 - dot(mn_xz, mn_xz))), mn_xz.y));
			world_pert = normalize(mix(world_pert, mn_w, 0.22 * smoothstep(35.0, 140.0, cam_dist)));
			base_col *= clamp(1.0 + (mn_s.b - 0.5) * 0.28, 0.84, 1.18);
		}

		float puddle_raw = 0.0;
		float puddle_mask = 0.0;
		if (u_wetness > 0.01) {
			puddle_raw = smoothstep(0.44, 0.72, fbm(wp.xz * 0.16)) * (1.0 - smoothstep(0.08, 0.20, slope));
			puddle_mask = clamp(u_wetness * puddle_raw * (1.0 - snow_mask * 0.9), 0.0, 1.0);
			if (puddle_mask > 0.05) {
				vec2 p_rip = vec2(0.0);
				if (u_rain_amount > 0.05) {
					vec2 cell = floor(wp.xz * 1.6);
					vec2 fl = fract(wp.xz * 1.6) - 0.5;
					float t_drop = fract(u_time * 1.45 + hash21(cell) * 6.28);
					float d_ring = length(fl) - t_drop * 0.46;
					float ring_w = exp(-d_ring * d_ring * 140.0) * (1.0 - t_drop) * sin(d_ring * 42.0);
					p_rip = (length(fl) > 0.001 ? normalize(fl) : vec2(1.0, 0.0)) * ring_w * u_rain_amount * 0.18;
				}
				world_pert = normalize(mix(world_pert, normalize(wn + vec3(p_rip.x, 0.0, p_rip.y)), puddle_mask));
			}
		}

		vec3 final_w_nrm = normalize(world_pert);
		vec3 ref_axis = abs(final_w_nrm.z) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 0.0, 1.0);
		vec3 w_tangent = normalize(cross(final_w_nrm, ref_axis));
		vec3 w_binormal = normalize(cross(final_w_nrm, w_tangent));
		NORMAL = normalize(mat3(VIEW_MATRIX) * final_w_nrm);
		TANGENT = normalize(mat3(VIEW_MATRIX) * w_tangent);
		BINORMAL = normalize(mat3(VIEW_MATRIX) * w_binormal);

		float rain_wet = clamp(u_wetness * (0.55 + 0.45 * clamp(puddle_raw, 0.0, 1.0)) * (1.0 - snow_mask * 0.85), 0.0, 1.0);
		float total_wet = clamp(max(max(wet_factor, rain_wet), puddle_mask * 1.15), 0.0, 1.0);
		base_col *= mix(1.0, 0.64, rain_wet * 0.72 + puddle_mask * 0.25);

		float snow_glint = 0.0;
		if (snow_mask > 0.35 && cam_dist < 42.0) {
			float sg_hash = noise2(wp.xz * 8.5 + VIEW.xz * 2.4);
			snow_glint = smoothstep(0.91, 0.99, sg_hash) * snow_mask * (1.0 - u_cloud_strength * 0.75) * (1.0 - smoothstep(22.0, 42.0, cam_dist)) * 0.22;
		}
		float c_shadow = cloud_shadow_at(wp.xz);
		base_col *= mix(1.0, 0.62, c_shadow * u_cloud_strength);
		base_col *= mix(0.64, 1.04, cur_orm.r) * mix(0.70, 1.0, v_ao);
		base_col += vec3(0.92, 0.97, 1.0) * snow_glint;

		float canopy = 0.0;
		if (real_tatry_mode) {
			// Beyond the range of the trees the ground takes their colour
			float mottle = 0.72 + 0.56 * noise2(wp.xz * 0.09);
			float trees = cover.r * smoothstep(2300.0, 3000.0, cam_dist);
			float bushes = cover.g * smoothstep(300.0, 420.0, cam_dist) * 0.9;
			base_col = mix(base_col, vec3(0.012, 0.030, 0.010) * mottle, trees * (1.0 - u_snow_cover * 0.45));
			vec3 bush_col = vec3(0.024, 0.047, 0.014) * mottle;
			// From above single bushes can be told apart, almost black with light gaps
			float from_above = bushes * smoothstep(0.25, 0.65, (cam_pos.y - wp.y) / max(cam_dist, 1.0)) * (1.0 - smoothstep(900.0, 2200.0, cam_dist));
			if (from_above > 0.01) {
				float gap = smoothstep(0.42, 0.72, noise2(wp.xz * 0.36) * 0.75 + noise2(wp.xz * 0.11 + 5.0) * 0.25);
				bush_col = mix(bush_col, mix(vec3(0.014, 0.032, 0.009), vec3(0.046, 0.078, 0.026), gap), from_above);
			}
			base_col = mix(base_col, bush_col, bushes * (1.0 - u_snow_cover * 0.55));
			canopy = max(trees, bushes);
		}
		ALBEDO = base_col;
		float orm_rough = clamp(cur_orm.g, 0.25, 0.98);
		ROUGHNESS = clamp(mix(mix(orm_rough, 0.14, total_wet), 0.06, puddle_mask) - snow_mask * 0.12, 0.05, 0.98);
		SPECULAR = mix(0.28, 0.84, max(max(total_wet, puddle_mask), snow_mask * 0.45)) * (1.0 - 0.7 * canopy);
	}
}
