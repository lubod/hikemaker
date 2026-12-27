class_name CaveSystem
extends Node3D

var caves: Array[Dictionary] = []
var voxel_gi_count := 0
var reflection_probe_count := 0
var _vgi_nodes: Array[Dictionary] = []
var _portal_boulder_mesh: ArrayMesh = null
var _crystal_mats: Array[StandardMaterial3D] = []
var _pulse_lights: Array[Dictionary] = []
var _weather_mats: Array[ShaderMaterial] = []
var _beam_shader: Shader = null
var _cave_stone_mat: StandardMaterial3D
var _cave_ice_mat: StandardMaterial3D
var _stal_stone_mat: StandardMaterial3D
var _stal_ice_mat: StandardMaterial3D
var _portal_rock_mat: Material

func setup() -> void:
	_init_materials()
	for def_var in TerrainMath.CAVE_DEFS:
		var def: Dictionary = def_var
		var built := _build_cave(def)
		caves.append(built)
	call_deferred("_bake_cave_voxel_gis")

func _init_materials() -> void:
	_cave_stone_mat = StandardMaterial3D.new()
	_cave_stone_mat.albedo_texture = load("res://assets/textures/rock_albedo.png")
	_cave_stone_mat.normal_enabled = true
	_cave_stone_mat.normal_texture = load("res://assets/textures/rock_normal.png")
	_cave_stone_mat.normal_scale = 1.45
	var r_orm := load("res://assets/textures/rock_orm.png")
	_cave_stone_mat.ao_enabled = true
	_cave_stone_mat.ao_texture = r_orm
	_cave_stone_mat.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	_cave_stone_mat.roughness_texture = r_orm
	_cave_stone_mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	_cave_stone_mat.albedo_color = Color(0.56, 0.60, 0.66)
	_cave_stone_mat.roughness = 0.56
	_cave_stone_mat.clearcoat_enabled = true
	_cave_stone_mat.clearcoat = 0.38
	_cave_stone_mat.clearcoat_roughness = 0.22
	_cave_stone_mat.uv1_triplanar = true
	_cave_stone_mat.uv1_world_triplanar = true
	_cave_stone_mat.uv1_scale = Vector3(0.18, 0.18, 0.18)
	_cave_stone_mat.vertex_color_use_as_albedo = true
	_cave_stone_mat.cull_mode = BaseMaterial3D.CULL_BACK

	_cave_ice_mat = StandardMaterial3D.new()
	_cave_ice_mat.normal_enabled = true
	_cave_ice_mat.normal_texture = load("res://assets/textures/rock_normal.png")
	_cave_ice_mat.normal_scale = 0.95
	_cave_ice_mat.albedo_color = Color(0.46, 0.78, 0.96)
	_cave_ice_mat.roughness = 0.22
	_cave_ice_mat.clearcoat_enabled = true
	_cave_ice_mat.clearcoat = 0.85
	_cave_ice_mat.clearcoat_roughness = 0.12
	_cave_ice_mat.uv1_triplanar = true
	_cave_ice_mat.uv1_world_triplanar = true
	_cave_ice_mat.uv1_scale = Vector3(0.22, 0.22, 0.22)
	_cave_ice_mat.vertex_color_use_as_albedo = true
	_cave_ice_mat.cull_mode = BaseMaterial3D.CULL_BACK

	_stal_stone_mat = StandardMaterial3D.new()
	_stal_stone_mat.albedo_texture = load("res://assets/textures/rock_albedo.png")
	_stal_stone_mat.normal_enabled = true
	_stal_stone_mat.normal_texture = load("res://assets/textures/rock_normal.png")
	_stal_stone_mat.albedo_color = Color(0.68, 0.72, 0.76)
	_stal_stone_mat.roughness = 0.68
	_stal_stone_mat.uv1_triplanar = true
	_stal_stone_mat.uv1_world_triplanar = true
	_stal_stone_mat.uv1_scale = Vector3(0.32, 0.32, 0.32)

	_stal_ice_mat = StandardMaterial3D.new()
	_stal_ice_mat.albedo_color = Color(0.72, 0.92, 1.0, 0.88)
	_stal_ice_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_stal_ice_mat.roughness = 0.14
	_stal_ice_mat.clearcoat_enabled = true
	_stal_ice_mat.clearcoat = 0.92
	_stal_ice_mat.emission_enabled = true
	_stal_ice_mat.emission = Color(0.18, 0.45, 0.65)
	_stal_ice_mat.emission_energy_multiplier = 0.25

	var portal_sh := ShaderMaterial.new()
	portal_sh.shader = load("res://shaders/mossy_rock.gdshader")
	portal_sh.set_shader_parameter("rock_albedo", load("res://assets/textures/rock_albedo.png"))
	portal_sh.set_shader_parameter("rock_normal", load("res://assets/textures/rock_normal.png"))
	portal_sh.set_shader_parameter("rock_orm", r_orm)
	portal_sh.set_shader_parameter("moss_albedo", load("res://assets/textures/forest_albedo.png"))
	portal_sh.set_shader_parameter("moss_normal", load("res://assets/textures/forest_normal.png"))
	portal_sh.set_shader_parameter("moss_orm", load("res://assets/textures/forest_orm.png"))
	_portal_rock_mat = portal_sh
	_weather_mats.append(portal_sh)

func _catmull(a: float, b: float, c: float, d: float, t: float) -> float:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * b) + (-a + c) * t + (2.0 * a - 5.0 * b + 4.0 * c - d) * t2 + (-a + 3.0 * b - 3.0 * c + d) * t3)

func _resample_spine(raw_pts: Array, portals: Array, is_through: bool, is_ice: bool) -> Array:
	var n := raw_pts.size()
	var samples: Array = []
	# Extend slightly outward before first portal so threshold merges seamlessly into outside ground
	var p0: Dictionary = raw_pts[0]
	var pt0: Dictionary = portals[0]
	var in0: Vector2 = pt0["in_dir"]
	samples.append({
		"pos": Vector3((p0["pos"] as Vector3).x - in0.x * 0.8, (p0["pos"] as Vector3).y - 0.04, (p0["pos"] as Vector3).z - in0.y * 0.8),
		"rx": float(p0["rx"]) * 1.00,
		"ry": float(p0["ry"]) * 1.00,
		"u": 0.0
	})

	var total_segs := n - 1
	var steps_per_seg := 9
	for i in range(total_segs):
		var p_prev: Dictionary = raw_pts[maxi(0, i - 1)]
		var p_a: Dictionary = raw_pts[i]
		var p_b: Dictionary = raw_pts[i + 1]
		var p_next: Dictionary = raw_pts[mini(n - 1, i + 2)]
		var va: Vector3 = p_a["pos"]
		var vb: Vector3 = p_b["pos"]
		var vp: Vector3 = p_prev["pos"]
		var vn: Vector3 = p_next["pos"]
		for s in range(steps_per_seg):
			var t := float(s) / float(steps_per_seg)
			var u := (float(i) + t) / float(total_segs)
			var pos := Vector3(
				_catmull(vp.x, va.x, vb.x, vn.x, t),
				_catmull(vp.y, va.y, vb.y, vn.y, t),
				_catmull(vp.z, va.z, vb.z, vn.z, t)
			)
			var rx := lerpf(float(p_a["rx"]), float(p_b["rx"]), t)
			var ry := lerpf(float(p_a["ry"]), float(p_b["ry"]), t)
			samples.append({"pos": pos, "rx": rx, "ry": ry, "u": u})

	var p_last: Dictionary = raw_pts[n - 1]
	samples.append({"pos": p_last["pos"], "rx": float(p_last["rx"]), "ry": float(p_last["ry"]), "u": 1.0})
	if is_through and portals.size() >= 2:
		var pt1: Dictionary = portals[1]
		var in1: Vector2 = pt1["in_dir"]
		samples.append({
			"pos": Vector3((p_last["pos"] as Vector3).x - in1.x * 0.8, (p_last["pos"] as Vector3).y - 0.04, (p_last["pos"] as Vector3).z - in1.y * 0.8),
			"rx": float(p_last["rx"]) * 1.00,
			"ry": float(p_last["ry"]) * 1.00,
			"u": 1.0
		})
	elif not is_through:
		# Seal far end with tapered dead-end dome
		var end_v: Vector3 = p_last["pos"]
		var prev_v: Vector3 = raw_pts[n - 2]["pos"]
		var end_dir := (end_v - prev_v).normalized()
		samples.append({"pos": end_v + end_dir * (float(p_last["rx"]) * 0.55), "rx": float(p_last["rx"]) * 0.45, "ry": float(p_last["ry"]) * 0.55, "u": 1.0})
		samples.append({"pos": end_v + end_dir * (float(p_last["rx"]) * 0.85), "rx": 0.12, "ry": 0.12, "u": 1.0})

	for idx in range(samples.size()):
		var prev_i := maxi(0, idx - 1)
		var next_i := mini(samples.size() - 1, idx + 1)
		var d_v := ((samples[next_i]["pos"] as Vector3) - (samples[prev_i]["pos"] as Vector3))
		var tang := Vector3(d_v.x, 0.0, d_v.z)
		tang = Vector3(1.0, 0.0, 0.0) if tang.length_squared() < 0.0001 else tang.normalized()
		var right := Vector3(-tang.z, 0.0, tang.x).normalized()
		samples[idx]["tang"] = tang
		samples[idx]["right"] = right
		samples[idx]["is_ice"] = is_ice
	return samples

func _build_cave(def: Dictionary) -> Dictionary:
	var cid := String(def["id"])
	var cname := String(def["name"])
	var is_ice := bool(def["is_ice"])
	var is_through := bool(def["is_through"])
	var raw_pts: Array = def["points"]
	var portals: Array = def["portals"]
	var pool_center: Vector3 = def.get("pool_center", Vector3.ZERO)
	var pool_radius: float = float(def.get("pool_radius", 0.0))

	var root := Node3D.new()
	root.name = "Cave_" + cid
	add_child(root)

	var spine := _resample_spine(raw_pts, portals, is_through, is_ice)
	var shell_mesh := _build_cave_shell_mesh(spine, is_ice, pool_center, pool_radius)
	var mi := MeshInstance3D.new()
	mi.mesh = shell_mesh
	mi.material_override = _cave_ice_mat if is_ice else _cave_stone_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(mi)

	var body := StaticBody3D.new()
	body.collision_layer = 2
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var tri_shape := shell_mesh.create_trimesh_shape()
	tri_shape.backface_collision = true
	cs.shape = tri_shape
	body.add_child(cs)
	root.add_child(body)

	# Entrance rock portal hoods & lanterns
	for pt_var in portals:
		var pt: Dictionary = pt_var
		_build_portal_hood(root, pt["pos"], pt["in_dir"], float(pt["rx"]), float(pt["ry"]), is_ice)

	var obs := _populate_cave_details(root, spine, def)

	if pool_radius > 0.5:
		_build_subterranean_pool(root, pool_center, pool_radius, def["accent_color"])

	# Compute cave world bounds strictly from deep interior spine so unrotated AABBs stay underground
	var start_i := maxi(2, int(spine.size() * 0.22))
	var end_i := (spine.size() - 1) if not is_through else mini(spine.size() - 2, int(spine.size() * 0.78))
	var min_b := Vector3(1e9, 1e9, 1e9)
	var max_b := Vector3(-1e9, -1e9, -1e9)
	for si in range(start_i, end_i + 1):
		var sp: Dictionary = spine[si]
		var p: Vector3 = sp["pos"]
		var rx := float(sp["rx"])
		var ry := float(sp["ry"])
		min_b = min_b.min(p - Vector3(rx + 1.5, 2.0, rx + 1.5))
		max_b = max_b.max(p + Vector3(rx + 1.5, ry + 1.0, rx + 1.5))
	var b_center := (min_b + max_b) * 0.5
	var b_size := (max_b - min_b).max(Vector3(12.0, 10.0, 12.0))

	var probe := ReflectionProbe.new()
	probe.position = b_center
	probe.size = b_size
	probe.interior = false
	probe.box_projection = true
	probe.enable_shadows = true
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
	root.add_child(probe)
	reflection_probe_count += 1

	var vgi := VoxelGI.new()
	vgi.position = b_center
	vgi.size = b_size
	vgi.subdiv = VoxelGI.SUBDIV_64
	root.add_child(vgi)
	_vgi_nodes.append({"vgi": vgi, "root": root})
	voxel_gi_count += 1

	var min_x := 1e9
	var max_x := -1e9
	var min_z := 1e9
	var max_z := -1e9
	for sp_var in spine:
		var sp_b: Dictionary = sp_var
		var pb: Vector3 = sp_b["pos"]
		var rxb := float(sp_b["rx"]) + 4.0
		min_x = minf(min_x, pb.x - rxb)
		max_x = maxf(max_x, pb.x + rxb)
		min_z = minf(min_z, pb.z - rxb)
		max_z = maxf(max_z, pb.z + rxb)
	for pt_var in portals:
		var ptp: Vector3 = (pt_var as Dictionary)["pos"]
		var ptr := float((pt_var as Dictionary)["rx"]) + 8.0
		min_x = minf(min_x, ptp.x - ptr)
		max_x = maxf(max_x, ptp.x + ptr)
		min_z = minf(min_z, ptp.z - ptr)
		max_z = maxf(max_z, ptp.z + ptr)

	return {
		"id": cid,
		"name": cname,
		"is_ice": is_ice,
		"is_through": is_through,
		"portals": portals,
		"spine": spine,
		"raw_pts": raw_pts,
		"obstacles": obs,
		"pool_center": pool_center,
		"pool_radius": pool_radius,
		"min_x": min_x,
		"max_x": max_x,
		"min_z": min_z,
		"max_z": max_z,
		"root": root
	}

func _ring_point(sp: Dictionary, k: int, radial_n: int, pool_center: Vector3, pool_radius: float) -> Dictionary:
	var p: Vector3 = sp["pos"]
	var rgt: Vector3 = sp["right"]
	var rx := float(sp["rx"])
	var ry := float(sp["ry"])
	var u := float(sp["u"])
	var arch_segs := 14
	var lx := 0.0
	var ly := 0.0
	var ao := 0.85
	var noise_scale := clampf(u * 3.0, 0.25, 1.0) * clampf((1.0 - u) * 3.0, 0.25, 1.0)
	if k <= arch_segs:
		var ang := float(k) / float(arch_segs) * PI
		var ca := cos(ang)
		var sa := sin(ang)
		var seam_fade := sa # 0.0 at k=0 and k=arch_segs so arch meets floor cleanly
		var w_wp := p + rgt * (ca * rx) + Vector3(0.0, sa * ry, 0.0)
		var disp := (TerrainMath.fbm(w_wp.x * 0.14 + 3.1, w_wp.z * 0.14 + w_wp.y * 0.19, 3) - 0.48) * 1.65 * noise_scale * seam_fade
		var rib := (TerrainMath.ridged_fbm(w_wp.x * 0.09, w_wp.z * 0.09 + w_wp.y * 0.11, 2) - 0.5) * 1.15 * noise_scale * seam_fade
		var r_x := maxf(0.10, rx + (disp + rib * 0.5) * absf(ca))
		var r_y := maxf(0.10, ry + (disp * 0.8 + rib) * sa)
		lx = ca * r_x
		ly = sa * r_y
		ao = lerpf(0.72, 0.96, sa) - clampf(-disp * 0.12, 0.0, 0.22)
	else:
		var ft := float(k - arch_segs) / float(radial_n - arch_segs)
		lx = lerpf(-rx, rx, ft)
		var floor_edge_fade := sin(ft * PI)
		var wx := p.x + rgt.x * lx
		var wz := p.z + rgt.z * lx
		var floor_bump := (TerrainMath.fbm(wx * 0.22 + 5.7, wz * 0.22 - 2.3, 2) - 0.5) * 0.18 * floor_edge_fade
		ly = floor_bump
		if pool_radius > 0.5:
			var pd := Vector2(wx - pool_center.x, wz - pool_center.z).length()
			if pd < pool_radius + 1.2:
				var pt := 1.0 - TerrainMath._smoothstep(pool_radius * 0.35, pool_radius + 1.2, pd)
				ly -= pt * 1.35 * floor_edge_fade
		ao = 0.68 + absf(lx / maxf(1.0, rx)) * 0.08
	var wp := p + rgt * lx + Vector3(0.0, ly, 0.0)
	return {"pos": wp, "ao": clampf(ao, 0.45, 1.05), "theta": float(k) / float(radial_n)}

func _build_cave_shell_mesh(spine: Array, _is_ice: bool, pool_center: Vector3, pool_radius: float) -> ArrayMesh:
	var radial_n := 20
	var rings: Array = []
	for i in range(spine.size()):
		var ring: Array = []
		for k in range(radial_n):
			ring.append(_ring_point(spine[i], k, radial_n, pool_center, pool_radius))
		# Close seam identically to vertex 0 with theta = 1.0
		var r_first: Dictionary = ring[0]
		ring.append({"pos": r_first["pos"], "ao": r_first["ao"], "theta": 1.0})
		rings.append(ring)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var arc_len := 0.0
	for i in range(rings.size() - 1):
		var r0: Array = rings[i]
		var r1: Array = rings[i + 1]
		var sp0: Vector3 = spine[i]["pos"]
		var sp1: Vector3 = spine[i + 1]["pos"]
		var seg_d := sp0.distance_to(sp1)
		var v0 := arc_len * 0.18
		arc_len += seg_d
		var v1 := arc_len * 0.18
		for k in range(radial_n):
			var a: Dictionary = r0[k]
			var b: Dictionary = r0[k + 1]
			var c: Dictionary = r1[k + 1]
			var d: Dictionary = r1[k]
			var ca := Color(float(a["ao"]), float(a["ao"]), float(a["ao"]))
			var cb := Color(float(b["ao"]), float(b["ao"]), float(b["ao"]))
			var cc := Color(float(c["ao"]), float(c["ao"]), float(c["ao"]))
			var cd := Color(float(d["ao"]), float(d["ao"]), float(d["ao"]))
			# True inward-facing CW winding so front faces and normals point into cavern
			st.set_color(ca); st.set_uv(Vector2(float(a["theta"]), v0)); st.add_vertex(a["pos"])
			st.set_color(cc); st.set_uv(Vector2(float(c["theta"]), v1)); st.add_vertex(c["pos"])
			st.set_color(cb); st.set_uv(Vector2(float(b["theta"]), v0)); st.add_vertex(b["pos"])
			st.set_color(ca); st.set_uv(Vector2(float(a["theta"]), v0)); st.add_vertex(a["pos"])
			st.set_color(cd); st.set_uv(Vector2(float(d["theta"]), v1)); st.add_vertex(d["pos"])
			st.set_color(cc); st.set_uv(Vector2(float(c["theta"]), v1)); st.add_vertex(c["pos"])
	st.index()
	st.generate_normals()
	return st.commit()

func _make_crag_boulder_mesh(seed_v: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var rings := 6
	var segs := 10
	var ring_verts: Array = []
	for ri in range(rings + 1):
		var phi := float(ri) / float(rings) * PI
		var sp := sin(phi)
		var cp := cos(phi)
		var row: Array = []
		for si in range(segs + 1):
			var theta := float(si % segs) / float(segs) * TAU
			var nx := sp * cos(theta)
			var ny := cp
			var nz := sp * sin(theta)
			var disp := 0.78 + 0.38 * TerrainMath.fbm(nx * 2.1 + seed_v, ny * 2.1 + nz * 2.1 - seed_v, 2)
			var pos := Vector3(nx * disp, ny * disp, nz * disp)
			var ao_tone := clampf(0.76 + 0.14 * ny, 0.58, 0.94)
			row.append({"pos": pos, "col": Color(ao_tone, ao_tone * 0.99, ao_tone * 0.98)})
		ring_verts.append(row)
	for ri in range(rings):
		var r0: Array = ring_verts[ri]
		var r1: Array = ring_verts[ri + 1]
		for si in range(segs):
			var p00: Dictionary = r0[si]
			var p01: Dictionary = r0[si + 1]
			var p10: Dictionary = r1[si]
			var p11: Dictionary = r1[si + 1]
			for tri in [[p00, p01, p11], [p00, p11, p10]]:
				var a: Dictionary = tri[0]
				var b: Dictionary = tri[1]
				var c: Dictionary = tri[2]
				st.set_color(a["col"]); st.add_vertex(a["pos"])
				st.set_color(b["col"]); st.add_vertex(b["pos"])
				st.set_color(c["col"]); st.add_vertex(c["pos"])
	st.index()
	st.generate_normals()
	return st.commit()

func _make_stalactite_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var rings := 6
	var segs := 10
	var rows: Array = []
	for ri in range(rings + 1):
		var t := float(ri) / float(rings)
		var y := lerpf(-0.5, 0.5, t)
		var base_r := lerpf(0.28, 0.015, pow(t, 0.82))
		var tip_blend := clampf((t - 0.7) / 0.3, 0.0, 1.0)
		var row: Array[Vector3] = []
		for si in range(segs + 1):
			var ang := float(si % segs) / float(segs) * TAU
			var flute := 1.0 + 0.16 * sin(ang * 5.0 + t * 2.5) + 0.10 * sin(t * TAU * 1.5)
			var r := base_r * lerpf(flute, 1.0, tip_blend)
			row.append(Vector3(cos(ang) * r, y, sin(ang) * r))
		rows.append(row)
	for ri in range(rings):
		var r0: Array = rows[ri]
		var r1: Array = rows[ri + 1]
		for si in range(segs):
			var p00: Vector3 = r0[si]
			var p01: Vector3 = r0[si + 1]
			var p10: Vector3 = r1[si]
			var p11: Vector3 = r1[si + 1]
			for tri in [[p00, p11, p10], [p00, p01, p11]]:
				st.add_vertex(tri[0])
				st.add_vertex(tri[1])
				st.add_vertex(tri[2])
	st.index()
	st.generate_normals()
	return st.commit()

func _make_crystal_prism_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	var segs := 6
	var r_bot := 0.145
	var r_mid := 0.115
	var y_bot := -0.50
	var y_mid := 0.22
	var apex := Vector3(0.0, 0.50, 0.0)
	var center_bot := Vector3(0.0, y_bot, 0.0)
	var bot_v: Array[Vector3] = []
	var mid_v: Array[Vector3] = []
	for si in range(segs + 1):
		var ang := float(si % segs) / float(segs) * TAU
		bot_v.append(Vector3(cos(ang) * r_bot, y_bot, sin(ang) * r_bot))
		mid_v.append(Vector3(cos(ang) * r_mid, y_mid, sin(ang) * r_mid))
	for si in range(segs):
		var b0: Vector3 = bot_v[si]
		var b1: Vector3 = bot_v[si + 1]
		var m0: Vector3 = mid_v[si]
		var m1: Vector3 = mid_v[si + 1]
		for tri in [[b0, m0, m1], [b0, m1, b1], [m0, apex, m1], [b0, b1, center_bot]]:
			st.add_vertex(tri[0])
			st.add_vertex(tri[1])
			st.add_vertex(tri[2])
	st.generate_normals()
	return st.commit()

func _build_portal_hood(parent: Node3D, ppos: Vector3, in_dir: Vector2, rx: float, ry: float, is_ice: bool) -> void:
	# Solid 5-ring sculpted granite/ice cliff facade collar bridging seamlessly from inner cave throat into hillside
	var side := Vector2(-in_dir.y, in_dir.x)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var arch_segs := 18
	var ring_defs := [
		{"along": 2.4, "rx": rx * 0.96, "ry": ry * 0.96, "amp": 0.08, "ao": 0.58},
		{"along": -0.8, "rx": rx * 0.96, "ry": ry * 0.96, "amp": 0.22, "ao": 0.76},
		{"along": 0.2, "rx": rx + 1.8, "ry": ry + 1.8, "amp": 0.85, "ao": 0.86},
		{"along": 3.8, "rx": rx + 4.4, "ry": ry + 4.2, "amp": 1.25, "ao": 0.92},
		{"along": 7.6, "rx": rx + 5.4, "ry": ry + 5.2, "amp": 1.45, "ao": 0.88}
	]
	var rings: Array = []
	for r_var in ring_defs:
		var rd: Dictionary = r_var
		var along := float(rd["along"])
		var rrx := float(rd["rx"])
		var rry := float(rd["ry"])
		var amp := float(rd["amp"])
		var base_ao := float(rd["ao"])
		var ring_pts: Array = []
		for ai in range(arch_segs + 1):
			var t := float(ai) / float(arch_segs) * PI
			var st_sin := sin(t)
			var n_val := (TerrainMath.fbm(ppos.x * 0.13 + cos(t) * 2.4 + along * 0.35, ppos.z * 0.13 + st_sin * 2.4 - along * 0.25, 3) - 0.5) * 2.0 * amp
			var crag_mask := clampf(st_sin * 3.0, 0.25, 1.0)
			var lx := cos(t) * (rrx + n_val * crag_mask)
			var ly := st_sin * (rry + n_val * 0.9 * crag_mask)
			if ai == 0 or ai == arch_segs:
				ly = -2.2
			var wp := Vector3(ppos.x + in_dir.x * along + side.x * lx, ppos.y + ly, ppos.z + in_dir.y * along + side.y * lx)
			var tone := clampf(base_ao + st_sin * 0.06 + n_val * 0.04, 0.48, 0.98)
			ring_pts.append({"pos": wp, "col": Color(tone, tone * 0.99, tone * 0.98)})
		rings.append(ring_pts)

	for ri in range(rings.size() - 1):
		var r0: Array = rings[ri]
		var r1: Array = rings[ri + 1]
		for ai in range(arch_segs):
			var p00: Dictionary = r0[ai]
			var p01: Dictionary = r0[ai + 1]
			var p10: Dictionary = r1[ai]
			var p11: Dictionary = r1[ai + 1]
			for tri in [[p00, p11, p10], [p00, p01, p11]]:
				var a: Dictionary = tri[0]
				var b: Dictionary = tri[1]
				var c: Dictionary = tri[2]
				st.set_color(a["col"]); st.add_vertex(a["pos"])
				st.set_color(b["col"]); st.add_vertex(b["pos"])
				st.set_color(c["col"]); st.add_vertex(c["pos"])
	st.index()
	st.generate_normals()
	var portal_mat: Material = _cave_ice_mat if is_ice else _portal_rock_mat
	var hood := MeshInstance3D.new()
	hood.mesh = st.commit()
	hood.material_override = portal_mat
	hood.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	hood.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	parent.add_child(hood)

	# Solid entrance threshold floor slab covering any terrain cutout edge flush at portal level
	var slab := MeshInstance3D.new()
	var sm := BoxMesh.new()
	sm.size = Vector3((rx + 1.8) * 2.0, 0.5, 4.8)
	slab.mesh = sm
	slab.material_override = _cave_ice_mat if is_ice else _stal_stone_mat
	slab.position = Vector3(ppos.x + in_dir.x * 0.6, ppos.y - 0.34, ppos.z + in_dir.y * 0.6)
	slab.rotation = Vector3(0.0, atan2(in_dir.x, in_dir.y), 0.0)
	slab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	slab.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	parent.add_child(slab)
	var slab_body := StaticBody3D.new()
	slab_body.collision_layer = 2
	slab_body.collision_mask = 0
	slab_body.position = slab.position
	slab_body.rotation = slab.rotation
	var slab_cs := CollisionShape3D.new()
	var slab_box := BoxShape3D.new()
	slab_box.size = sm.size
	slab_cs.shape = slab_box
	slab_body.add_child(slab_cs)
	parent.add_child(slab_body)

	# 10 photogrammetric pale-limestone buttress crags framing jambs & overhanging cliff brow
	var ph_boulder := _get_photoreal_portal_boulder()
	var buttress_specs := [
		{"across": -(rx + 1.85), "along": -0.55, "y": 1.15, "scale": Vector3(2.2, 2.4, 2.0), "seed": 11.4},
		{"across": (rx + 1.85), "along": -0.45, "y": 1.25, "scale": Vector3(2.3, 2.5, 2.1), "seed": 27.8},
		{"across": -(rx + 1.45), "along": 2.35, "y": 2.65, "scale": Vector3(2.8, 3.0, 2.8), "seed": 31.5},
		{"across": (rx + 1.50), "along": 2.25, "y": 2.55, "scale": Vector3(2.7, 2.9, 2.7), "seed": 37.9},
		{"across": -(rx * 0.62), "along": 1.35, "y": ry - 0.25, "scale": Vector3(2.8, 2.3, 2.6), "seed": 43.2},
		{"across": (rx * 0.58), "along": 1.55, "y": ry - 0.15, "scale": Vector3(2.9, 2.4, 2.6), "seed": 61.9},
		{"across": 0.0, "along": 1.15, "y": ry + 0.05, "scale": Vector3(3.3, 2.5, 2.9), "seed": 74.1},
		{"across": -(rx + 1.15), "along": 3.85, "y": ry - 1.10, "scale": Vector3(3.6, 3.4, 3.4), "seed": 83.6},
		{"across": (rx + 1.25), "along": 3.80, "y": ry - 1.10, "scale": Vector3(3.5, 3.3, 3.4), "seed": 91.2},
		{"across": -(rx + 3.40), "along": -1.10, "y": 0.70, "scale": Vector3(2.1, 1.8, 2.2), "seed": 97.4}
	]
	for b_var in buttress_specs:
		var bs: Dictionary = b_var
		var b_mi := MeshInstance3D.new()
		b_mi.mesh = ph_boulder if (ph_boulder != null and not is_ice) else _make_crag_boulder_mesh(float(bs["seed"]))
		b_mi.material_override = portal_mat if is_ice else (null if ph_boulder != null else portal_mat)
		var ac := float(bs["across"])
		var al := float(bs["along"])
		b_mi.position = Vector3(ppos.x + in_dir.x * al + side.x * ac, ppos.y + float(bs["y"]), ppos.z + in_dir.y * al + side.y * ac)
		b_mi.scale = bs["scale"]
		b_mi.rotation = Vector3(0.12, float(bs["seed"]) * 0.4, -0.08)
		b_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		b_mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
		parent.add_child(b_mi)

	# Explorer waystone lantern outside portal left edge
	var post_xz := Vector2(ppos.x, ppos.z) - in_dir * 2.8 - side * (rx + 1.0)
	var post_mi := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.08
	pm.bottom_radius = 0.11
	pm.height = 1.6
	post_mi.mesh = pm
	post_mi.material_override = _stal_stone_mat
	post_mi.position = Vector3(post_xz.x, ppos.y + 0.8, post_xz.y)
	parent.add_child(post_mi)

	var bulb := MeshInstance3D.new()
	var bm := SphereMesh.new()
	bm.radius = 0.14
	bm.height = 0.24
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = Color(1.0, 0.82, 0.45)
	bmat.emission_enabled = true
	bmat.emission = Color(1.0, 0.68, 0.24)
	bmat.emission_energy_multiplier = 2.6
	bulb.mesh = bm
	bulb.material_override = bmat
	bulb.position = Vector3(post_xz.x, ppos.y + 1.65, post_xz.y)
	parent.add_child(bulb)

	var l_light := OmniLight3D.new()
	l_light.light_color = Color(1.0, 0.72, 0.35)
	l_light.omni_range = 16.0
	l_light.light_energy = 1.45
	l_light.position = Vector3(post_xz.x, ppos.y + 1.75, post_xz.y)
	parent.add_child(l_light)
	_pulse_lights.append({"light": l_light, "base": 1.45, "phase": randf_range(0.0, TAU)})

func _populate_cave_details(parent: Node3D, spine: Array, def: Dictionary) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(String(def["id"]).hash()) & 0x7fffffff
	var is_ice := bool(def["is_ice"])
	var accent: Color = def["accent_color"]
	var second: Color = def["secondary_color"]
	var stal_mat := _stal_ice_mat if is_ice else _stal_stone_mat
	var obs: Array = []

	var cone := _make_stalactite_mesh()

	# Stalactites & floor edge stalagmites along interior spline
	var stal_count := 0
	for i in range(4, spine.size() - 3, 2):
		var sp: Dictionary = spine[i]
		var p: Vector3 = sp["pos"]
		var rgt: Vector3 = sp["right"]
		var rx := float(sp["rx"])
		var ry := float(sp["ry"])
		for ss in [-1.0, 1.0]:
			var side_sign := float(ss)
			if rng.randf() < 0.78:
				var x_off := side_sign * rng.randf_range(0.15, rx * 0.62)
				var sl_h := rng.randf_range(1.1, minf(3.6, ry * 0.42))
				var ceil_h := p.y + ry * sqrt(maxf(0.15, 1.0 - pow(x_off / maxf(1.0, rx), 2.0))) - 0.15
				var st_mi := MeshInstance3D.new()
				st_mi.mesh = cone
				st_mi.material_override = stal_mat
				st_mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
				st_mi.position = Vector3(p.x + rgt.x * x_off, ceil_h - sl_h * 0.45, p.z + rgt.z * x_off)
				st_mi.rotation = Vector3(PI, rng.randf_range(0.0, TAU), 0.0)
				st_mi.scale = Vector3(rng.randf_range(0.55, 1.35), sl_h, rng.randf_range(0.55, 1.35))
				parent.add_child(st_mi)
				stal_count += 1
			if rng.randf() < 0.48 and rx >= 4.4:
				var m_off := side_sign * rng.randf_range(rx * 0.64, rx * 0.85)
				var mg_h := rng.randf_range(0.85, 2.5)
				var mx := p.x + rgt.x * m_off
				var mz := p.z + rgt.z * m_off
				var m_rad := rng.randf_range(0.26, 0.48)
				var mg_mi := MeshInstance3D.new()
				mg_mi.mesh = cone
				mg_mi.material_override = stal_mat
				mg_mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
				mg_mi.position = Vector3(mx, p.y + mg_h * 0.46, mz)
				mg_mi.scale = Vector3(m_rad / 0.28, mg_h, m_rad / 0.28)
				parent.add_child(mg_mi)
				obs.append({"x": mx, "z": mz, "r": m_rad + 0.10})

	# Glowing Mineral / Glacial Crystal Clusters + Chamber Lighting
	var c_mat := StandardMaterial3D.new()
	c_mat.albedo_color = accent
	c_mat.emission_enabled = true
	c_mat.emission = accent
	c_mat.emission_energy_multiplier = 1.15
	c_mat.roughness = 0.08
	c_mat.metallic = 0.08
	c_mat.clearcoat_enabled = true
	c_mat.clearcoat = 0.95
	c_mat.clearcoat_roughness = 0.08
	_crystal_mats.append(c_mat)

	var c_mat2 := StandardMaterial3D.new()
	c_mat2.albedo_color = second
	c_mat2.emission_enabled = true
	c_mat2.emission = second
	c_mat2.emission_energy_multiplier = 1.05
	c_mat2.roughness = 0.08
	c_mat2.metallic = 0.08
	c_mat2.clearcoat_enabled = true
	c_mat2.clearcoat = 0.95
	c_mat2.clearcoat_roughness = 0.08
	_crystal_mats.append(c_mat2)

	var raw_pts: Array = def["points"]
	for pi in range(1, raw_pts.size()):
		var rp: Dictionary = raw_pts[pi]
		var cp: Vector3 = rp["pos"]
		var rx := float(rp["rx"])
		var ry := float(rp["ry"])
		var prev_cp: Vector3 = raw_pts[pi - 1]["pos"]
		var tang := (cp - prev_cp)
		tang = Vector3(tang.x, 0.0, tang.z).normalized()
		var rgt := Vector3(-tang.z, 0.0, tang.x)

		# Chamber atmospheric OmniLight3D so chambers are dramatic & legible even in 3rd-person Drone view
		var l_col := accent.lerp(Color.WHITE, 0.35) if (pi % 2 == 1) else second.lerp(Color.WHITE, 0.35)
		var om := OmniLight3D.new()
		om.light_color = l_col
		om.omni_range = maxf(20.0, rx * 2.2)
		om.light_energy = 1.95 if rx >= 8.0 else 1.35
		om.position = Vector3(cp.x, cp.y + minf(ry * 0.65, 5.2), cp.z)
		parent.add_child(om)
		_pulse_lights.append({"light": om, "base": om.light_energy, "phase": float(pi) * 1.3})

		# Cluster formations around wall edges
		var clusters_here := 5 if rx >= 8.0 else 2
		for ci in range(clusters_here):
			var side := -1.0 if (ci % 2 == 0) else 1.0
			var cpos := cp + rgt * (side * rng.randf_range(rx * 0.68, rx * 0.88)) + tang * rng.randf_range(-rx * 0.35, rx * 0.35)
			var cl_mat := c_mat if (ci % 2 == 0) else c_mat2
			_spawn_crystal_cluster(parent, cpos, cl_mat, rng, 1.35 if rx >= 8.0 else 0.90)

		# Soft Fresnel volumetric skylight god-ray shaft in grand vaults
		if (rx >= 9.0):
			var shaft := MeshInstance3D.new()
			var scyl := CylinderMesh.new()
			scyl.top_radius = 1.1
			scyl.bottom_radius = 4.2
			scyl.height = ry * 0.98
			scyl.radial_segments = 24
			scyl.cap_top = false
			scyl.cap_bottom = false
			shaft.mesh = scyl
			if _beam_shader == null:
				_beam_shader = Shader.new()
				_beam_shader.code = """shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
uniform vec3 beam_color = vec3(0.98, 0.90, 0.72);
uniform float beam_opacity = 0.14;
void fragment() {
	float fres = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), 2.2);
	float vfade = smoothstep(0.0, 0.28, UV.y) * smoothstep(1.0, 0.18, UV.y);
	ALBEDO = beam_color;
	ALPHA = fres * vfade * beam_opacity;
}"""
			var smat := ShaderMaterial.new()
			smat.shader = _beam_shader
			smat.set_shader_parameter("beam_color", Vector3(0.62, 0.86, 1.0) if is_ice else Vector3(0.98, 0.90, 0.72))
			smat.set_shader_parameter("beam_opacity", 0.15 if is_ice else 0.14)
			shaft.material_override = smat
			shaft.position = Vector3(cp.x, cp.y + ry * 0.49, cp.z)
			parent.add_child(shaft)

	return obs

func _spawn_crystal_cluster(parent: Node3D, base_pos: Vector3, mat: StandardMaterial3D, rng: RandomNumberGenerator, scale_f: float) -> void:
	var cluster := Node3D.new()
	cluster.position = base_pos
	parent.add_child(cluster)
	var prism := _make_crystal_prism_mesh()
	for _p in range(5):
		var mi := MeshInstance3D.new()
		mi.mesh = prism
		mi.material_override = mat
		var h := rng.randf_range(0.75, 1.95) * scale_f
		mi.scale = Vector3(rng.randf_range(0.65, 1.25) * scale_f, h, rng.randf_range(0.65, 1.25) * scale_f)
		mi.rotation = Vector3(rng.randf_range(-0.42, 0.42), rng.randf_range(0.0, TAU), rng.randf_range(-0.42, 0.42))
		mi.position = Vector3(rng.randf_range(-0.18, 0.18), h * 0.42, rng.randf_range(-0.18, 0.18))
		cluster.add_child(mi)

func _build_subterranean_pool(parent: Node3D, pool_center: Vector3, pool_radius: float, accent: Color) -> void:
	var pm := CylinderMesh.new()
	pm.top_radius = pool_radius
	pm.bottom_radius = pool_radius
	pm.height = 0.16
	pm.radial_segments = 32
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.08, 0.62, 0.68, 0.78)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.08
	mat.emission_enabled = true
	mat.emission = accent * 0.45
	mat.emission_energy_multiplier = 0.65
	var mi := MeshInstance3D.new()
	mi.mesh = pm
	mi.material_override = mat
	mi.position = pool_center
	parent.add_child(mi)

func is_near_portal(x: float, z: float, radius: float = 10.5) -> bool:
	var p2 := Vector2(x, z)
	for cave_var in caves:
		var portals: Array = cave_var["portals"]
		for pt_var in portals:
			var ppos: Vector3 = pt_var["pos"]
			if p2.distance_to(Vector2(ppos.x, ppos.z)) < radius:
				return true
	return false

func query_cave(pos: Vector3) -> Dictionary:
	var p2 := Vector2(pos.x, pos.z)
	for cave_var in caves:
		var cave: Dictionary = cave_var
		var res := _eval_cave_at(cave, p2, pos.y)
		if bool(res["inside"]) or bool(res["near_mouth"]):
			return res
	return {"inside": false, "near_mouth": false, "floor_y": -9999.0, "ceil_y": 9999.0, "cave_id": "", "cave_name": "", "darkness": 0.0, "is_ice": false, "in_pool": false}

func _eval_cave_at(cave: Dictionary, p2: Vector2, _y: float) -> Dictionary:
	var spine: Array = cave["spine"]
	var portals: Array = cave["portals"]
	var best_d := 99999.0
	var best_sp := Vector3.ZERO
	var best_rx := 4.0
	var best_ry := 5.0
	var best_u := 0.0

	for i in range(spine.size() - 1):
		var sa: Dictionary = spine[i]
		var sb: Dictionary = spine[i + 1]
		var pa: Vector3 = sa["pos"]
		var pb: Vector3 = sb["pos"]
		var seg := TerrainMath._dist_to_seg(p2.x, p2.y, pa.x, pa.z, pb.x, pb.z)
		if seg.x < best_d:
			best_d = seg.x
			best_sp = pa.lerp(pb, seg.y)
			best_rx = lerpf(float(sa["rx"]), float(sb["rx"]), seg.y)
			best_ry = lerpf(float(sa["ry"]), float(sb["ry"]), seg.y)
			best_u = lerpf(float(sa["u"]), float(sb["u"]), seg.y)

	# Determine longitudinal depth inside nearest portal (- = outside, + = inside cave)
	var min_portal_along := 99.0
	for pt_var in portals:
		var pt: Dictionary = pt_var
		var ppos: Vector3 = pt["pos"]
		var in_dir: Vector2 = pt["in_dir"]
		var along := (p2 - Vector2(ppos.x, ppos.z)).dot(in_dir)
		if (p2 - Vector2(ppos.x, ppos.z)).length() < float(pt["rx"]) + 6.5:
			min_portal_along = minf(min_portal_along, along)

	var in_cross := best_d <= best_rx + 1.05
	var past_mouth := (min_portal_along >= -0.6) if min_portal_along < 90.0 else true
	var inside := in_cross and past_mouth
	var near_mouth := min_portal_along < 90.0 and min_portal_along >= -3.5 and in_cross

	var floor_y := best_sp.y
	var pool_rad := float(cave["pool_radius"])
	var in_pool := false
	if pool_rad > 0.5:
		var pc: Vector3 = cave["pool_center"]
		var pd := p2.distance_to(Vector2(pc.x, pc.z))
		if pd < pool_rad:
			in_pool = true
			var pt := 1.0 - TerrainMath._smoothstep(pool_rad * 0.35, pool_rad, pd)
			floor_y -= pt * 1.15

	var edge_fade := clampf((min_portal_along + 0.4) / 7.5, 0.0, 1.0) if min_portal_along < 90.0 else 1.0
	if not bool(cave["is_through"]):
		edge_fade = maxf(edge_fade, clampf(best_u * 3.5, 0.0, 1.0)) if min_portal_along >= -0.6 else edge_fade
	var darkness := clampf(edge_fade * 0.92, 0.0, 0.95) if inside else 0.0
	var wall_t := clampf(best_d / maxf(1.0, best_rx), 0.0, 1.0)
	var ceil_y := floor_y + best_ry * sqrt(maxf(0.18, 1.0 - wall_t * wall_t * 0.85)) - 0.15

	return {
		"inside": inside,
		"near_mouth": near_mouth,
		"floor_y": floor_y,
		"ceil_y": ceil_y,
		"cave_id": String(cave["id"]),
		"cave_name": String(cave["name"]),
		"darkness": darkness,
		"is_ice": bool(cave["is_ice"]),
		"in_pool": in_pool,
		"best_sp": best_sp,
		"best_rx": best_rx,
		"best_d": best_d,
		"min_portal_along": min_portal_along
	}

func resolve_player_movement(pos_xz: Vector2, feet_y: float, player_radius: float, active_cave_id: String = "") -> Dictionary:
	for cave_var in caves:
		var cave: Dictionary = cave_var
		if active_cave_id != "" and String(cave["id"]) != active_cave_id:
			continue
		if active_cave_id == "" and (pos_xz.x < float(cave["min_x"]) or pos_xz.x > float(cave["max_x"]) or pos_xz.y < float(cave["min_z"]) or pos_xz.y > float(cave["max_z"])):
			continue
		var res := _eval_cave_at(cave, pos_xz, feet_y)
		if active_cave_id == "" and not bool(res["inside"]):
			continue
		# Check if player stepped cleanly out through open portal mouth
		var min_al := float(res["min_portal_along"])
		if min_al < -0.6:
			return {"pos": pos_xz, "inside": false, "floor_y": feet_y, "ceil_y": 9999.0, "cave_id": "", "cave_name": "", "darkness": 0.0, "is_ice": false, "in_pool": false}

		var cur := pos_xz
		var sp: Vector3 = res["best_sp"]
		var rx := float(res["best_rx"])
		var max_r := minf(maxf(0.15, rx - player_radius - 0.18), rx + 0.45)
		var sp2 := Vector2(sp.x, sp.z)
		var radial := cur - sp2
		var d := radial.length()
		if d > max_r and d > 0.001:
			cur = sp2 + (radial / d) * max_r

		# Resolve interior stalagmites
		for ob_var in cave["obstacles"]:
			var ob: Dictionary = ob_var
			var oc := Vector2(float(ob["x"]), float(ob["z"]))
			var min_d := float(ob["r"]) + player_radius
			var dv := cur - oc
			var od2 := dv.length_squared()
			if od2 < min_d * min_d:
				var od := sqrt(od2)
				cur = oc + (Vector2(1.0, 0.0) if od < 0.001 else dv / od) * min_d

		# Re-clamp to tunnel wall so stalagmite push-out can never eject player onto mountain roof
		var rad_post := cur - sp2
		var d_post := rad_post.length()
		if d_post > max_r and d_post > 0.001:
			cur = sp2 + (rad_post / d_post) * max_r

		var post := _eval_cave_at(cave, cur, feet_y)
		return {
			"pos": cur,
			"inside": true,
			"floor_y": float(post["floor_y"]),
			"ceil_y": float(post["ceil_y"]),
			"cave_id": String(post["cave_id"]),
			"cave_name": String(post["cave_name"]),
			"darkness": float(post["darkness"]),
			"is_ice": bool(post["is_ice"]),
			"in_pool": bool(post["in_pool"])
		}
	return {"pos": pos_xz, "inside": false, "floor_y": feet_y, "ceil_y": 9999.0, "cave_id": "", "cave_name": "", "darkness": 0.0, "is_ice": false, "in_pool": false}

func _get_photoreal_portal_boulder() -> ArrayMesh:
	if _portal_boulder_mesh != null:
		return _portal_boulder_mesh
	var p := "res://assets/models/nature/rock_moss_set_01/rock_moss_set_01.gltf"
	if not ResourceLoader.exists(p):
		return null
	var packed := load(p) as PackedScene
	if packed == null:
		return null
	var inst := packed.instantiate()
	var stack: Array[Node] = [inst]
	var src_mesh: Mesh = null
	var fallback_mesh: Mesh = null
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D and (cur as MeshInstance3D).mesh != null:
			var mm := (cur as MeshInstance3D).mesh
			if fallback_mesh == null:
				fallback_mesh = mm
			if String(cur.name).to_lower().contains("medium"):
				src_mesh = mm
				break
		for ch in cur.get_children():
			stack.append(ch)
	if src_mesh == null:
		src_mesh = fallback_mesh
	if src_mesh == null:
		inst.free()
		return null
	var aabb := src_mesh.get_aabb()
	var center := aabb.position + aabb.size * 0.5
	var max_ext := maxf(0.01, maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z)))
	var inv_s := 1.85 / max_ext
	var out := ArrayMesh.new()
	for si in range(src_mesh.get_surface_count()):
		var arr := src_mesh.surface_get_arrays(si)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nv := PackedVector3Array()
		nv.resize(v.size())
		for vi in range(v.size()):
			nv[vi] = (v[vi] - center) * inv_s
		arr[Mesh.ARRAY_VERTEX] = nv
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var sm := src_mesh.surface_get_material(si) as StandardMaterial3D
		var pmat := ShaderMaterial.new()
		pmat.shader = load("res://shaders/photoreal_prop.gdshader")
		if sm != null:
			pmat.set_shader_parameter("albedo_tex", sm.albedo_texture)
			pmat.set_shader_parameter("use_normal_tex", sm.normal_texture != null)
			if sm.normal_texture != null:
				pmat.set_shader_parameter("normal_tex", sm.normal_texture)
			pmat.set_shader_parameter("use_orm_tex", sm.roughness_texture != null)
			if sm.roughness_texture != null:
				pmat.set_shader_parameter("orm_tex", sm.roughness_texture)
			pmat.set_shader_parameter("use_ao_from_orm", sm.ao_texture != null)
		pmat.set_shader_parameter("moss_albedo", load("res://assets/textures/forest_albedo.png"))
		pmat.set_shader_parameter("moss_amount", 0.48)
		pmat.set_shader_parameter("base_tint", Vector3(0.86, 0.90, 0.95))
		pmat.set_shader_parameter("color_tint_strength", 0.0)
		pmat.set_shader_parameter("rock_desat", 0.85)
		out.surface_set_material(si, pmat)
		_weather_mats.append(pmat)
	inst.free()
	_portal_boulder_mesh = out
	return _portal_boulder_mesh

func _bake_cave_voxel_gis() -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	for entry_var in _vgi_nodes:
		var entry: Dictionary = entry_var
		var vgi: VoxelGI = entry["vgi"]
		var root: Node3D = entry["root"]
		if is_instance_valid(vgi) and is_instance_valid(root):
			vgi.bake(root)
			if vgi.data != null:
				vgi.data.interior = true
				vgi.data.use_two_bounces = true
				vgi.data.energy = 1.10
				vgi.data.propagation = 0.72

func update_weather(elapsed: float, weather_state: Dictionary) -> void:
	var cloud_str := clampf(0.32 + float(weather_state.get("cloud_cover", 0.30)) * 0.54, 0.25, 0.88)
	var wet := float(weather_state.get("wetness", 0.0))
	var snow := float(weather_state.get("snow_cover", 0.0))
	for wm in _weather_mats:
		if wm == null:
			continue
		wm.set_shader_parameter("u_wetness", wet)
		wm.set_shader_parameter("u_snow_cover", snow)
		if wm.shader != null and wm.shader.resource_path.ends_with("photoreal_prop.gdshader"):
			wm.set_shader_parameter("u_time", elapsed)
			wm.set_shader_parameter("u_cloud_strength", cloud_str)

func update_caves(elapsed: float) -> void:
	for i in range(_pulse_lights.size()):
		var entry: Dictionary = _pulse_lights[i]
		var l := entry["light"] as OmniLight3D
		if l != null:
			l.light_energy = float(entry["base"]) * (0.92 + 0.10 * sin(elapsed * 2.4 + float(entry["phase"])))
	for i in range(_crystal_mats.size()):
		var m := _crystal_mats[i]
		if m != null:
			m.emission_energy_multiplier = 1.9 + 0.35 * sin(elapsed * 1.8 + float(i) * 1.1)
