class_name WildlifeSystem
extends Node3D

var corridors := [
	{
		"id": "deer-corridor",
		"name": "Cedar-Lake Deer Trail",
		"species": "deer",
		"points": [
			Vector2(-86.0, 60.0),
			Vector2(-66.0, 56.0),
			Vector2(-50.0, 46.0),
			Vector2(-58.0, 32.0),
			Vector2(-66.0, 18.0),
			Vector2(-72.0, 36.0),
			Vector2(-88.0, 46.0)
		],
		"aerial": false,
		"integrity": 100
	},
	{
		"id": "bear-corridor",
		"name": "Silverveil Bear & Salmon Run",
		"species": "bear",
		"points": [
			Vector2(40.0, 12.0),
			Vector2(50.0, 20.0),
			Vector2(48.0, 42.0),
			Vector2(38.0, 68.0),
			Vector2(38.0, 92.0),
			Vector2(54.0, 82.0),
			Vector2(62.0, 40.0),
			Vector2(56.0, 18.0)
		],
		"aerial": false,
		"integrity": 100
	},
	{
		"id": "goat-corridor",
		"name": "Ironwall Ibex Ledge",
		"species": "goat",
		"points": [
			Vector2(-46.0, -10.0),
			Vector2(-54.0, -6.0),
			Vector2(-60.0, 4.0),
			Vector2(-62.0, 12.0),
			Vector2(-56.0, 8.0),
			Vector2(-48.0, -2.0)
		],
		"aerial": false,
		"integrity": 100
	},
	{
		"id": "eagle-corridor",
		"name": "Eaglecrest Thermal Spiral",
		"species": "eagle",
		"points": [
			Vector2(-64.0, -26.0),
			Vector2(-34.0, -90.0),
			Vector2(18.0, -98.0),
			Vector2(66.0, -56.0),
			Vector2(14.0, -30.0),
			Vector2(-42.0, -18.0)
		],
		"aerial": true,
		"integrity": 100
	},
	{
		"id": "eastern-larch-herd",
		"name": "Golden Larch Highlands Trail",
		"species": "deer",
		"points": [
			Vector2(215.0, 24.0),
			Vector2(258.0, 48.0),
			Vector2(292.0, 92.0),
			Vector2(248.0, 118.0),
			Vector2(204.0, 74.0)
		],
		"aerial": false,
		"integrity": 100
	},
	{
		"id": "frostfang-ibex",
		"name": "Frostfang Glacier Rim",
		"species": "goat",
		"points": [
			Vector2(-190.0, -172.0),
			Vector2(-216.0, -188.0),
			Vector2(-248.0, -196.0),
			Vector2(-232.0, -168.0)
		],
		"aerial": false,
		"integrity": 100
	},
	{
		"id": "delta-eagles",
		"name": "Southern Delta Thermal Loop",
		"species": "eagle",
		"points": [
			Vector2(-95.0, 265.0),
			Vector2(15.0, 345.0),
			Vector2(110.0, 275.0),
			Vector2(18.0, 195.0)
		],
		"aerial": true,
		"integrity": 100
	},
	{
		"id": "fox-meadow-corridor",
		"name": "Sunlit West Meadow Fox Trail",
		"species": "fox",
		"pack_b_trail": true,
		"points": [
			Vector2(-38.0, 38.0),
			Vector2(-24.0, 56.0),
			Vector2(-6.0, 66.0),
			Vector2(8.0, 54.0),
			Vector2(-10.0, 40.0)
		],
		"aerial": false,
		"integrity": 100
	},
	{
		"id": "wolf-ridge-corridor",
		"name": "North Pine Ridge Wolf Run",
		"species": "wolf",
		"pack_b_trail": true,
		"points": [
			Vector2(28.0, -48.0),
			Vector2(56.0, -52.0),
			Vector2(88.0, -34.0),
			Vector2(72.0, -18.0),
			Vector2(38.0, -24.0)
		],
		"aerial": false,
		"integrity": 100
	}
]

var curves: Array[Curve3D] = []
var overlay_root: Node3D
var overlay_meshes: Array[MeshInstance3D] = []
var agents: Array[Dictionary] = []
var fish_swim_mat: ShaderMaterial
var fish_mats: Array[ShaderMaterial] = []
var fish_mms: Array[MultiMesh] = []
var fish_agents: Array[Dictionary] = []
var fish_dry_error_count := 0
var fish_using_glb := false
var glb_species_count := 0
var glb_agent_count := 0
var _glb_species_loaded := {}
var terrain_ref: TerrainSystem
var dumpster_bear_notified := false
var _fur_normal_tex: NoiseTexture2D = null
var _eye_mat: StandardMaterial3D = null

func _relax_point(terrain: TerrainSystem, p: Vector2, max_slope_deg: float) -> Vector2:
	var cur := p
	if terrain.is_water_at(cur.x, cur.y) or terrain.get_terrain_height(cur.x, cur.y) < TerrainMath.WATER_Y + 0.65:
		var away := cur - TerrainMath.LAKE_CENTER
		away = Vector2(-1.0, 0.0) if away.length_squared() < 0.01 else away.normalized()
		for _step in range(10):
			cur += away * 3.5
			if not terrain.is_water_at(cur.x, cur.y) and terrain.get_terrain_height(cur.x, cur.y) >= TerrainMath.WATER_Y + 0.65:
				break
	for _it in range(24):
		if terrain.get_terrain_slope_deg(cur.x, cur.y) <= max_slope_deg:
			break
		var n := terrain.get_terrain_normal(cur.x, cur.y)
		var downhill := Vector2(n.x, n.z)
		if downhill.length_squared() < 0.001:
			break
		var cand := cur + downhill.normalized() * 2.5
		if terrain.get_terrain_height(cand.x, cand.y) >= TerrainMath.WATER_Y + 0.65:
			cur = cand
		else:
			break
	return cur

func _relax_ground_corridor(terrain: TerrainSystem, pts: Array, max_slope_deg: float) -> Array[Vector2]:
	var base: Array[Vector2] = []
	for pt in pts:
		base.append(_relax_point(terrain, pt as Vector2, max_slope_deg))
	# Insert relaxed midpoint wherever a segment spans too steeply
	var out: Array[Vector2] = []
	for i in range(base.size()):
		var a: Vector2 = base[i]
		var b: Vector2 = base[(i + 1) % base.size()]
		out.append(a)
		var ha := terrain.get_terrain_height(a.x, a.y)
		var hb := terrain.get_terrain_height(b.x, b.y)
		var seg_d := maxf(1.0, a.distance_to(b))
		var grade := rad_to_deg(atan2(absf(hb - ha), seg_d))
		var mid := (a + b) * 0.5
		if grade > max_slope_deg or terrain.get_terrain_slope_deg(mid.x, mid.y) > max_slope_deg + 3.0:
			out.append(_relax_point(terrain, mid, max_slope_deg))
	return out

func setup(terrain: TerrainSystem) -> void:
	terrain_ref = terrain
	overlay_root = Node3D.new()
	overlay_root.visible = false
	add_child(overlay_root)

	for c_idx in range(corridors.size()):
		var cor: Dictionary = corridors[c_idx]
		var curve := Curve3D.new()
		var pts: Array = cor["points"]
		if cor["aerial"]:
			for pt in pts:
				var v2: Vector2 = pt
				var y := maxf(terrain.get_terrain_height(v2.x, v2.y) + 22.0, 68.0)
				curve.add_point(Vector3(v2.x, y, v2.y))
		else:
			var max_sl := 31.0 if cor["species"] == "goat" else 20.0
			var relaxed := _relax_ground_corridor(terrain, pts, max_sl)
			for v2 in relaxed:
				var y := maxf(terrain.get_terrain_height(v2.x, v2.y) + 0.12, TerrainMath.WATER_Y + 0.65)
				curve.add_point(Vector3(v2.x, y, v2.y))
		curve.add_point(curve.get_point_position(0))
		curves.append(curve)

		if not cor["aerial"] and not bool(cor.get("pack_b_trail", false)):
			var samples := 140
			var carved_pts: Array[Vector3] = []
			var total := curve.get_baked_length()
			for s in range(samples):
				var p := curve.sample_baked(total * float(s) / float(samples))
				carved_pts.append(Vector3(p.x, terrain.get_terrain_height(p.x, p.z), p.z))
			carved_pts.append(carved_pts[0])
			var is_goat := String(cor["species"]) == "goat"
			terrain.carve_animal_trail(carved_pts, 0.95 if is_goat else 1.15, 0.20 if is_goat else 0.26, is_goat)

		_build_overlay_ribbon(curve, cor["aerial"])
		_spawn_corridor_agents(c_idx, cor)

	_setup_fish(terrain)

func get_corridor_polylines() -> Array:
	var out := []
	for i in range(corridors.size()):
		if corridors[i]["aerial"] or bool(corridors[i].get("pack_b_trail", false)):
			continue
		var curve := curves[i]
		var poly := []
		var total := curve.get_baked_length()
		for s in range(120):
			var p := curve.sample_baked(total * float(s) / 120.0)
			poly.append(Vector2(p.x, p.z))
		out.append(poly)
	return out

func _build_overlay_ribbon(curve: Curve3D, is_aerial: bool) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var steps := 72
	var total := curve.get_baked_length()
	var w := 0.7 if is_aerial else 1.0

	for i in range(steps):
		var p0 := curve.sample_baked(total * float(i) / float(steps))
		var p1 := curve.sample_baked(total * float((i + 1) % steps) / float(steps))
		if not is_aerial:
			p0.y = terrain_ref.get_terrain_height(p0.x, p0.z) + 1.1
			p1.y = terrain_ref.get_terrain_height(p1.x, p1.z) + 1.1
		var fwd := (p1 - p0).normalized()
		var right := Vector3(-fwd.z, 0.0, fwd.x) * w
		st.add_vertex(p0 - right)
		st.add_vertex(p0 + right)
		st.add_vertex(p1 + right)
		st.add_vertex(p0 - right)
		st.add_vertex(p1 + right)
		st.add_vertex(p1 - right)

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.15, 0.85, 0.42, 0.72)

	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	overlay_meshes.append(mi)
	overlay_root.add_child(mi)

func _spawn_corridor_agents(c_idx: int, cor: Dictionary) -> void:
	var counts := {"deer": 8, "bear": 3, "goat": 5, "eagle": 4, "fox": 4, "wolf": 3}
	var count: int = int(counts.get(cor["species"], 3))
	for i in range(count):
		var variant := "stag" if (cor["species"] == "deer" and i < 2) else ("fawn" if (cor["species"] == "deer" and i >= 6) else ("cub" if (cor["species"] == "bear" and i == 2) else "adult"))
		var built := _create_animal_node(cor["species"], variant)
		if variant in ["fawn", "cub"]:
			(built["root"] as Node3D).scale = Vector3.ONE * 0.68
		add_child(built["root"])
		if bool(built.get("is_glb", false)):
			glb_agent_count += 1
			_glb_species_loaded[String(cor["species"])] = true
			glb_species_count = _glb_species_loaded.size()
		agents.append({
			"corridor": c_idx,
			"species": cor["species"],
			"variant": variant,
			"root": built["root"],
			"legs": built["legs"],
			"shins": built["shins"],
			"neck": built["neck"],
			"wings": built["wings"],
			"is_glb": bool(built.get("is_glb", false)),
			"anim_player": built.get("anim_player"),
			"clip_walk": String(built.get("clip_walk", "")),
			"clip_idle": String(built.get("clip_idle", "")),
			"cur_clip": String(built.get("cur_clip", "")),
			"progress": fmod(float(i) / float(count) + randf() * 0.06, 1.0),
			"speed": 0.028 if cor["species"] == "eagle" else (0.014 if cor["species"] in ["deer", "fox", "wolf"] else 0.009),
			"lat": (1.0 if i % 2 == 0 else -1.0) * randf_range(0.6, 2.2),
			"phase": randf_range(0.0, TAU),
			"graze_timer": randf_range(2.0, 9.0),
			"is_grazing": false,
			"divert_casino": false
		})

# --- Sculpted Organic Lofted Body Builder ---

func _make_fur_material(rough: float = 0.90, base_col: Color = Color.WHITE, use_vcol: bool = true) -> StandardMaterial3D:
	if _fur_normal_tex == null:
		var fnl := FastNoiseLite.new()
		fnl.frequency = 0.22
		_fur_normal_tex = NoiseTexture2D.new()
		_fur_normal_tex.width = 256
		_fur_normal_tex.height = 256
		_fur_normal_tex.seamless = true
		_fur_normal_tex.as_normal_map = true
		_fur_normal_tex.bump_strength = 4.2
		_fur_normal_tex.noise = fnl
	var mat := StandardMaterial3D.new()
	mat.albedo_color = base_col
	mat.vertex_color_use_as_albedo = use_vcol
	mat.vertex_color_is_srgb = true
	mat.roughness = rough
	mat.normal_enabled = true
	mat.normal_texture = _fur_normal_tex
	mat.uv1_scale = Vector3(4.5, 4.5, 1.0)
	return mat

func _make_eye_material() -> StandardMaterial3D:
	if _eye_mat == null:
		_eye_mat = StandardMaterial3D.new()
		_eye_mat.albedo_color = Color(0.04, 0.03, 0.03)
		_eye_mat.roughness = 0.06
		_eye_mat.clearcoat_enabled = true
		_eye_mat.clearcoat = 0.90
		_eye_mat.clearcoat_roughness = 0.08
	return _eye_mat

func _ring_color(sin_t: float, top_col: Color, side_col: Color, belly_col: Color) -> Color:
	if sin_t < -0.15:
		return side_col.lerp(belly_col, clampf((-sin_t - 0.15) / 0.85, 0.0, 1.0))
	elif sin_t > 0.30:
		return side_col.lerp(top_col, clampf((sin_t - 0.30) / 0.70, 0.0, 1.0))
	return side_col

func _make_lofted_mesh(rings: Array, segs: int = 14, top_col: Color = Color.WHITE, side_col: Color = Color.WHITE, belly_col: Color = Color.WHITE) -> ArrayMesh:
	# rings: Array of {"z": float, "y": float, "rx": float, "ry": float}
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var r_last := rings.size() - 1
	for r_i in range(r_last):
		var a: Dictionary = rings[r_i]
		var b: Dictionary = rings[r_i + 1]
		var v0 := float(r_i) / float(r_last)
		var v1 := float(r_i + 1) / float(r_last)
		for s in range(segs):
			var u0 := absf(2.0 * float(s) / float(segs) - 1.0)
			var u1 := absf(2.0 * float((s + 1) % segs) / float(segs) - 1.0)
			var t0 := float(s) / float(segs) * TAU
			var t1 := float(s + 1) / float(segs) * TAU
			var st0 := sin(t0)
			var st1 := sin(t1)
			var ct0 := cos(t0)
			var ct1 := cos(t1)
			var c0 := _ring_color(st0, top_col, side_col, belly_col)
			var c1 := _ring_color(st1, top_col, side_col, belly_col)
			var p00 := Vector3(ct0 * float(a["rx"]), float(a["y"]) + st0 * float(a["ry"]), float(a["z"]))
			var p01 := Vector3(ct1 * float(a["rx"]), float(a["y"]) + st1 * float(a["ry"]), float(a["z"]))
			var p10 := Vector3(ct0 * float(b["rx"]), float(b["y"]) + st0 * float(b["ry"]), float(b["z"]))
			var p11 := Vector3(ct1 * float(b["rx"]), float(b["y"]) + st1 * float(b["ry"]), float(b["z"]))
			# Clockwise front-face winding for outward normals
			st.set_uv(Vector2(u0, v0))
			st.set_color(c0)
			st.add_vertex(p00)
			st.set_uv(Vector2(u1, v1))
			st.set_color(c1)
			st.add_vertex(p11)
			st.set_uv(Vector2(u1, v0))
			st.set_color(c1)
			st.add_vertex(p01)

			st.set_uv(Vector2(u0, v0))
			st.set_color(c0)
			st.add_vertex(p00)
			st.set_uv(Vector2(u0, v1))
			st.set_color(c0)
			st.add_vertex(p10)
			st.set_uv(Vector2(u1, v1))
			st.set_color(c1)
			st.add_vertex(p11)

	# Endcaps (-Z start cap, +Z end cap)
	var first_r: Dictionary = rings[0]
	var center_start := Vector3(0.0, float(first_r["y"]), float(first_r["z"]))
	for s in range(segs):
		var t0 := float(s) / float(segs) * TAU
		var t1 := float(s + 1) / float(segs) * TAU
		var c0 := _ring_color(sin(t0), top_col, side_col, belly_col)
		var c1 := _ring_color(sin(t1), top_col, side_col, belly_col)
		var p0 := Vector3(cos(t0) * float(first_r["rx"]), float(first_r["y"]) + sin(t0) * float(first_r["ry"]), float(first_r["z"]))
		var p1 := Vector3(cos(t1) * float(first_r["rx"]), float(first_r["y"]) + sin(t1) * float(first_r["ry"]), float(first_r["z"]))
		st.set_uv(Vector2(0.5, 0.0))
		st.set_color(side_col)
		st.add_vertex(center_start)
		st.set_uv(Vector2(0.2, 0.0))
		st.set_color(c0)
		st.add_vertex(p0)
		st.set_uv(Vector2(0.8, 0.0))
		st.set_color(c1)
		st.add_vertex(p1)

	var last_r: Dictionary = rings[r_last]
	var center_end := Vector3(0.0, float(last_r["y"]), float(last_r["z"]))
	for s in range(segs):
		var t0 := float(s) / float(segs) * TAU
		var t1 := float(s + 1) / float(segs) * TAU
		var c0 := _ring_color(sin(t0), top_col, side_col, belly_col)
		var c1 := _ring_color(sin(t1), top_col, side_col, belly_col)
		var p0 := Vector3(cos(t0) * float(last_r["rx"]), float(last_r["y"]) + sin(t0) * float(last_r["ry"]), float(last_r["z"]))
		var p1 := Vector3(cos(t1) * float(last_r["rx"]), float(last_r["y"]) + sin(t1) * float(last_r["ry"]), float(last_r["z"]))
		st.set_uv(Vector2(0.5, 1.0))
		st.set_color(side_col)
		st.add_vertex(center_end)
		st.set_uv(Vector2(0.8, 1.0))
		st.set_color(c1)
		st.add_vertex(p1)
		st.set_uv(Vector2(0.2, 1.0))
		st.set_color(c0)
		st.add_vertex(p0)

	st.index()
	st.generate_normals()
	st.generate_tangents()
	return st.commit()

func _make_curved_horn_mesh(pts: Array, radii: Array, segs: int = 10) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	for i in range(pts.size() - 1):
		var p0: Vector3 = pts[i]
		var p1: Vector3 = pts[i + 1]
		var dir := (p1 - p0).normalized()
		var ref := Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT
		var t1 := dir.cross(ref).normalized()
		var t2 := dir.cross(t1).normalized()
		var r0: float = radii[i]
		var r1: float = radii[i + 1]
		for s in range(segs):
			var a0 := float(s) / float(segs) * TAU
			var a1 := float(s + 1) / float(segs) * TAU
			var v00 := p0 + (t1 * cos(a0) + t2 * sin(a0)) * r0
			var v01 := p0 + (t1 * cos(a1) + t2 * sin(a1)) * r0
			var v10 := p1 + (t1 * cos(a0) + t2 * sin(a0)) * r1
			var v11 := p1 + (t1 * cos(a1) + t2 * sin(a1)) * r1
			st.add_vertex(v00)
			st.add_vertex(v11)
			st.add_vertex(v01)
			st.add_vertex(v00)
			st.add_vertex(v10)
			st.add_vertex(v11)
	st.index()
	st.generate_normals()
	return st.commit()

func _find_anim_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for c in node.get_children():
		var f := _find_anim_player(c)
		if f != null:
			return f
	return null

func _collect_glb_bounds(node: Node, acc_xf: Transform3D, bounds: Array) -> void:
	var nx := acc_xf
	if node is Node3D:
		nx = acc_xf * (node as Node3D).transform
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var ab := mi.mesh.get_aabb()
			for k in range(8):
				var p := nx * ab.get_endpoint(k)
				bounds[0] = (bounds[0] as Vector3).min(p)
				bounds[1] = (bounds[1] as Vector3).max(p)
	for c in node.get_children():
		_collect_glb_bounds(c, nx, bounds)

func _enhance_glb_animal_mats(node: Node, species: String) -> void:
	var is_eagle := (species == "eagle")
	if _fur_normal_tex == null:
		_make_fur_material()
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if mi.mesh != null:
			for si in range(mi.mesh.get_surface_count()):
				var surf_arr := mi.mesh.surface_get_arrays(si)
				var has_tangents := surf_arr.size() > Mesh.ARRAY_TANGENT and surf_arr[Mesh.ARRAY_TANGENT] != null and (surf_arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() > 0
				var src := mi.get_surface_override_material(si)
				if src == null:
					src = mi.mesh.surface_get_material(si)
				if src is StandardMaterial3D:
					var dup := (src as StandardMaterial3D).duplicate() as StandardMaterial3D
					if is_eagle:
						# Reskin Stork morph mesh with Golden Eagle umber & buff plumage
						dup.albedo_color = Color(0.24, 0.17, 0.12)
						dup.roughness = 0.85
						if has_tangents and _fur_normal_tex != null:
							dup.normal_enabled = true
							dup.normal_texture = _fur_normal_tex
							dup.normal_scale = 0.45
						else:
							dup.normal_enabled = false
					else:
						dup.roughness = clampf(dup.roughness, 0.78, 0.94)
						if has_tangents and _fur_normal_tex != null and dup.normal_texture == null:
							dup.normal_enabled = true
							dup.normal_texture = _fur_normal_tex
							dup.normal_scale = 0.30
						elif not has_tangents:
							dup.normal_enabled = false
					dup.rim_enabled = true
					dup.rim = 0.16 if not has_tangents else 0.14
					dup.rim_tint = 0.40
					mi.set_surface_override_material(si, dup)
	for c in node.get_children():
		_enhance_glb_animal_mats(c, species)

func _pick_clip(clips: PackedStringArray, needles: Array[String]) -> String:
	for ndl in needles:
		var low := ndl.to_lower()
		for cl in clips:
			if String(cl).to_lower().contains(low):
				return String(cl)
	return String(clips[0]) if not clips.is_empty() else ""

func _create_glb_animal_node(species: String, variant: String) -> Dictionary:
	var glb_path := ""
	var target_val := 1.0
	var by_wingspan := false
	if species == "deer":
		glb_path = "res://assets/models/wildlife/stag.glb" if variant == "stag" else "res://assets/models/wildlife/deer.glb"
		target_val = 1.75 if variant == "stag" else 1.38
	elif species == "fox":
		glb_path = "res://assets/models/wildlife/fox.glb"
		target_val = 0.58
	elif species == "wolf":
		glb_path = "res://assets/models/wildlife/wolf.glb"
		target_val = 0.90
	elif species == "eagle":
		glb_path = "res://assets/models/wildlife/eagle.glb"
		target_val = 2.35
		by_wingspan = true
	elif species == "bear" and ResourceLoader.exists("res://assets/models/wildlife/bear.glb"):
		glb_path = "res://assets/models/wildlife/bear.glb"
		target_val = 1.32
	elif species == "goat" and ResourceLoader.exists("res://assets/models/wildlife/goat.glb"):
		glb_path = "res://assets/models/wildlife/goat.glb"
		target_val = 1.05

	if glb_path.is_empty() or not ResourceLoader.exists(glb_path):
		return {}
	var packed := load(glb_path)
	if not (packed is PackedScene):
		return {}
	var scene_inst := (packed as PackedScene).instantiate() as Node3D
	if scene_inst == null:
		return {}

	var root := Node3D.new()
	var wrap := Node3D.new()
	wrap.add_child(scene_inst)
	root.add_child(wrap)

	var bounds := [Vector3(1e9, 1e9, 1e9), Vector3(-1e9, -1e9, -1e9)]
	_collect_glb_bounds(scene_inst, Transform3D.IDENTITY, bounds)
	var bmin: Vector3 = bounds[0]
	var bmax: Vector3 = bounds[1]
	var span := bmax - bmin
	var raw_dim := maxf(0.01, span.x if by_wingspan else span.y)
	var sc := target_val / raw_dim
	wrap.scale = Vector3(sc, sc, sc)
	if by_wingspan:
		wrap.position = Vector3(0.0, -(bmin.y + bmax.y) * 0.5 * sc, 0.0)
	else:
		wrap.position = Vector3(0.0, -bmin.y * sc, 0.0)

	_enhance_glb_animal_mats(scene_inst, species)

	var ap := _find_anim_player(scene_inst)
	var clip_walk := ""
	var clip_idle := ""
	var cur_clip := ""
	if ap != null:
		var clips := ap.get_animation_list()
		if not clips.is_empty():
			for cl in clips:
				var anim := ap.get_animation(cl)
				if anim != null:
					anim.loop_mode = Animation.LOOP_LINEAR
			if species == "eagle":
				clip_walk = _pick_clip(clips, ["fly", "flap", "glide"])
				clip_idle = clip_walk
			else:
				clip_walk = _pick_clip(clips, ["walk", "trot", "run", "gallop"])
				clip_idle = _pick_clip(clips, ["eating", "eat", "survey", "idle"])
			cur_clip = clip_walk
			if not cur_clip.is_empty():
				ap.play(cur_clip)
				var alen := ap.get_animation(cur_clip).length if ap.get_animation(cur_clip) != null else 1.0
				ap.seek(randf() * maxf(0.1, alen), true)
				if species == "eagle":
					ap.speed_scale = 0.85

	return {
		"root": root,
		"legs": [],
		"shins": [],
		"neck": null,
		"wings": [],
		"is_glb": true,
		"anim_player": ap,
		"clip_walk": clip_walk,
		"clip_idle": clip_idle,
		"cur_clip": cur_clip
	}

func _create_animal_node(species: String, variant: String) -> Dictionary:
	var glb_res := _create_glb_animal_node(species, variant)
	if not glb_res.is_empty():
		return glb_res

	var root := Node3D.new()
	var legs: Array[Node3D] = []
	var shins: Array[Node3D] = []
	var wings: Array[Node3D] = []
	var neck_pivot: Node3D = null

	if species == "deer":
		var fur_mat := _make_fur_material(0.88)
		var is_stag := variant == "stag"
		var top_col := Color(0.42, 0.27, 0.16) if is_stag else Color(0.54, 0.36, 0.21)
		var side_col := Color(0.58, 0.40, 0.25) if is_stag else Color(0.69, 0.49, 0.31)
		var belly_col := Color(0.86, 0.80, 0.69)
		var neck_top := Color(0.30, 0.20, 0.13) if is_stag else top_col
		var neck_side := Color(0.38, 0.26, 0.17) if is_stag else side_col
		var leg_coat := _make_fur_material(0.88, side_col, false)

		var hoof := StandardMaterial3D.new()
		hoof.albedo_color = Color(0.14, 0.13, 0.12)
		hoof.roughness = 0.55
		var dark_eye := _make_eye_material()

		# 8-ring sculpted torso: haunches -> tucked waist -> deep chest -> withers
		var torso := MeshInstance3D.new()
		torso.mesh = _make_lofted_mesh([
			{"z": -0.78, "y": 0.93, "rx": 0.07, "ry": 0.09},
			{"z": -0.66, "y": 0.93, "rx": 0.20, "ry": 0.22},
			{"z": -0.48, "y": 0.92, "rx": 0.24, "ry": 0.26},
			{"z": -0.18, "y": 0.90, "rx": 0.21, "ry": 0.23},
			{"z": 0.16, "y": 0.91, "rx": 0.25, "ry": 0.28},
			{"z": 0.44, "y": 0.93, "rx": 0.26, "ry": 0.30},
			{"z": 0.64, "y": 0.96, "rx": 0.18, "ry": 0.23},
			{"z": 0.74, "y": 0.99, "rx": 0.10, "ry": 0.14}
		], 14, top_col, side_col, belly_col)
		torso.material_override = fur_mat
		root.add_child(torso)

		# Slender tapered drooping deer tail (brown dorsal + cream underside)
		var tail_mesh := MeshInstance3D.new()
		tail_mesh.mesh = _make_lofted_mesh([
			{"z": -0.90, "y": 0.76, "rx": 0.015, "ry": 0.015},
			{"z": -0.84, "y": 0.84, "rx": 0.032, "ry": 0.028},
			{"z": -0.79, "y": 0.90, "rx": 0.044, "ry": 0.036},
			{"z": -0.74, "y": 0.94, "rx": 0.050, "ry": 0.042}
		], 10, top_col, side_col, Color(0.92, 0.88, 0.80))
		tail_mesh.material_override = fur_mat
		root.add_child(tail_mesh)

		# Articulated Neck + Head pivot (smooth grazing rotation)
		neck_pivot = Node3D.new()
		neck_pivot.position = Vector3(0.0, 0.98, 0.54)
		root.add_child(neck_pivot)

		var neck_mesh := MeshInstance3D.new()
		neck_mesh.mesh = _make_lofted_mesh([
			{"z": -0.08, "y": -0.04, "rx": 0.17, "ry": 0.21},
			{"z": 0.02, "y": 0.06, "rx": 0.15, "ry": 0.18},
			{"z": 0.10, "y": 0.22, "rx": 0.13, "ry": 0.15},
			{"z": 0.17, "y": 0.38, "rx": 0.11, "ry": 0.13},
			{"z": 0.22, "y": 0.52, "rx": 0.10, "ry": 0.11}
		], 14, neck_top, neck_side, belly_col)
		neck_mesh.material_override = fur_mat
		neck_pivot.add_child(neck_mesh)

		var head_mesh := MeshInstance3D.new()
		head_mesh.mesh = _make_lofted_mesh([
			{"z": 0.12, "y": 0.56, "rx": 0.09, "ry": 0.10},
			{"z": 0.20, "y": 0.58, "rx": 0.115, "ry": 0.125},
			{"z": 0.30, "y": 0.55, "rx": 0.095, "ry": 0.10},
			{"z": 0.39, "y": 0.52, "rx": 0.072, "ry": 0.075},
			{"z": 0.47, "y": 0.495, "rx": 0.052, "ry": 0.052},
			{"z": 0.53, "y": 0.485, "rx": 0.034, "ry": 0.036}
		], 12, top_col, side_col, Color(0.84, 0.76, 0.66))
		head_mesh.material_override = fur_mat
		neck_pivot.add_child(head_mesh)

		_add_sphere(neck_pivot, 0.032, hoof, Vector3(0.0, 0.485, 0.535))
		for side in [-1.0, 1.0]:
			_add_sphere(neck_pivot, 0.018, dark_eye, Vector3(side * 0.078, 0.56, 0.30))
			_add_cyl(neck_pivot, 0.012, 0.048, 0.17, leg_coat, Vector3(side * 0.12, 0.67, 0.16), Vector3(-0.35, 0, side * -0.68))

		if is_stag:
			var ant_mat := StandardMaterial3D.new()
			ant_mat.albedo_color = Color(0.86, 0.78, 0.66)
			ant_mat.roughness = 0.65
			for side in [-1.0, 1.0]:
				var main_beam := MeshInstance3D.new()
				main_beam.mesh = _make_curved_horn_mesh([
					Vector3(side * 0.07, 0.65, 0.20),
					Vector3(side * 0.20, 0.85, 0.12),
					Vector3(side * 0.34, 1.08, 0.02),
					Vector3(side * 0.38, 1.24, 0.16)
				], [0.028, 0.024, 0.018, 0.008])
				main_beam.material_override = ant_mat
				neck_pivot.add_child(main_beam)
				_add_cyl(neck_pivot, 0.006, 0.018, 0.22, ant_mat, Vector3(side * 0.18, 0.84, 0.24), Vector3(0.75, 0, side * -0.25))
				_add_cyl(neck_pivot, 0.006, 0.016, 0.24, ant_mat, Vector3(side * 0.29, 1.06, 0.14), Vector3(0.45, 0, side * -0.35))
				_add_cyl(neck_pivot, 0.005, 0.014, 0.20, ant_mat, Vector3(side * 0.36, 1.18, -0.02), Vector3(-0.35, 0, side * -0.2))

		for pos in [Vector3(-0.145, 0.78, 0.44), Vector3(0.145, 0.78, 0.44), Vector3(-0.155, 0.78, -0.46), Vector3(0.155, 0.78, -0.46)]:
			var leg_pair := _add_2seg_leg(root, 0.072, 0.40, 0.40, leg_coat, hoof, pos)
			legs.append(leg_pair[0])
			shins.append(leg_pair[1])

	elif species == "bear":
		var fur_mat := _make_fur_material(0.94)
		var b_top := Color(0.18, 0.11, 0.07)
		var b_side := Color(0.28, 0.18, 0.11)
		var b_belly := Color(0.20, 0.13, 0.08)
		var fur_leg := _make_fur_material(0.94, b_side, false)
		var b_snout := Color(0.50, 0.36, 0.24)
		var dark := StandardMaterial3D.new()
		dark.albedo_color = Color(0.08, 0.07, 0.06)
		var eye_m := _make_eye_material()

		var torso := MeshInstance3D.new()
		torso.mesh = _make_lofted_mesh([
			{"z": -0.92, "y": 0.86, "rx": 0.12, "ry": 0.12},
			{"z": -0.64, "y": 0.90, "rx": 0.40, "ry": 0.38},
			{"z": -0.10, "y": 0.93, "rx": 0.45, "ry": 0.44},
			{"z": 0.42, "y": 1.05, "rx": 0.43, "ry": 0.48},
			{"z": 0.78, "y": 0.98, "rx": 0.30, "ry": 0.32}
		], 14, b_top, b_side, b_belly)
		torso.material_override = fur_mat
		root.add_child(torso)

		neck_pivot = Node3D.new()
		neck_pivot.position = Vector3(0.0, 1.02, 0.72)
		root.add_child(neck_pivot)

		var head := MeshInstance3D.new()
		head.mesh = _make_lofted_mesh([
			{"z": -0.02, "y": 0.04, "rx": 0.26, "ry": 0.26},
			{"z": 0.16, "y": 0.07, "rx": 0.28, "ry": 0.27},
			{"z": 0.34, "y": 0.04, "rx": 0.19, "ry": 0.18}
		], 12, b_top, b_side, b_belly)
		head.material_override = fur_mat
		neck_pivot.add_child(head)

		var muz := MeshInstance3D.new()
		muz.mesh = _make_lofted_mesh([
			{"z": 0.30, "y": 0.02, "rx": 0.15, "ry": 0.13},
			{"z": 0.56, "y": -0.02, "rx": 0.095, "ry": 0.085}
		], 12, b_snout, b_snout, Color(0.42, 0.30, 0.20))
		muz.material_override = fur_mat
		neck_pivot.add_child(muz)
		_add_sphere(neck_pivot, 0.050, dark, Vector3(0.0, -0.01, 0.58))
		for side in [-1.0, 1.0]:
			_add_sphere(neck_pivot, 0.072, fur_leg, Vector3(side * 0.19, 0.27, 0.14))
			_add_sphere(neck_pivot, 0.024, eye_m, Vector3(side * 0.13, 0.12, 0.40))

		for pos in [Vector3(-0.26, 0.72, 0.48), Vector3(0.26, 0.72, 0.48), Vector3(-0.27, 0.72, -0.52), Vector3(0.27, 0.72, -0.52)]:
			var leg_pair := _add_2seg_leg(root, 0.145, 0.38, 0.36, fur_leg, dark, pos)
			legs.append(leg_pair[0])
			shins.append(leg_pair[1])

	elif species == "goat":
		var fur_mat := _make_fur_material(0.90)
		var g_top := Color(0.54, 0.48, 0.40)
		var g_side := Color(0.66, 0.61, 0.54)
		var g_belly := Color(0.72, 0.68, 0.62)
		var wool_leg := _make_fur_material(0.90, g_side, false)
		var horn_mat := StandardMaterial3D.new()
		horn_mat.albedo_color = Color(0.20, 0.18, 0.16)
		horn_mat.roughness = 0.62

		var torso := MeshInstance3D.new()
		torso.mesh = _make_lofted_mesh([
			{"z": -0.62, "y": 0.72, "rx": 0.08, "ry": 0.08},
			{"z": -0.40, "y": 0.72, "rx": 0.22, "ry": 0.23},
			{"z": 0.05, "y": 0.72, "rx": 0.24, "ry": 0.25},
			{"z": 0.46, "y": 0.76, "rx": 0.20, "ry": 0.22}
		], 14, g_top, g_side, g_belly)
		torso.material_override = fur_mat
		root.add_child(torso)

		neck_pivot = Node3D.new()
		neck_pivot.position = Vector3(0.0, 0.80, 0.40)
		root.add_child(neck_pivot)

		var head := MeshInstance3D.new()
		head.mesh = _make_lofted_mesh([
			{"z": 0.02, "y": 0.18, "rx": 0.12, "ry": 0.14},
			{"z": 0.20, "y": 0.24, "rx": 0.10, "ry": 0.10},
			{"z": 0.36, "y": 0.18, "rx": 0.06, "ry": 0.06}
		], 12, g_top, g_side, g_belly)
		head.material_override = fur_mat
		neck_pivot.add_child(head)
		_add_cyl(neck_pivot, 0.008, 0.026, 0.10, horn_mat, Vector3(0.0, 0.11, 0.30), Vector3(0.25, 0, 0))
		var g_eye := _make_eye_material()
		for side in [-1.0, 1.0]:
			_add_sphere(neck_pivot, 0.016, g_eye, Vector3(side * 0.075, 0.24, 0.22))

		for side in [-1.0, 1.0]:
			var h_mesh := MeshInstance3D.new()
			h_mesh.mesh = _make_curved_horn_mesh([
				Vector3(side * 0.06, 0.32, 0.16),
				Vector3(side * 0.09, 0.50, 0.04),
				Vector3(side * 0.12, 0.54, -0.18),
				Vector3(side * 0.14, 0.42, -0.34)
			], [0.042, 0.032, 0.022, 0.008])
			h_mesh.material_override = horn_mat
			neck_pivot.add_child(h_mesh)

		for pos in [Vector3(-0.145, 0.60, 0.34), Vector3(0.145, 0.60, 0.34), Vector3(-0.145, 0.60, -0.34), Vector3(0.145, 0.60, -0.34)]:
			var leg_pair := _add_2seg_leg(root, 0.062, 0.30, 0.30, wool_leg, horn_mat, pos)
			legs.append(leg_pair[0])
			shins.append(leg_pair[1])

	elif species == "fox" or species == "wolf":
		var fur := _make_fur_material(0.82)
		var coat := Color(0.76, 0.34, 0.14) if species == "fox" else Color(0.38, 0.39, 0.41)
		var belly := Color(0.88, 0.84, 0.78)
		var leg_col := Color(0.18, 0.14, 0.12)
		var body_m := _make_lofted_mesh([
			{"z": -0.42, "y": 0.38, "rx": 0.11, "ry": 0.12},
			{"z": 0.0, "y": 0.42, "rx": 0.14, "ry": 0.15},
			{"z": 0.38, "y": 0.46, "rx": 0.13, "ry": 0.14}
		], 10, coat, coat, belly)
		var b_mi := MeshInstance3D.new()
		b_mi.mesh = body_m
		b_mi.material_override = fur
		root.add_child(b_mi)
		neck_pivot.position = Vector3(0.0, 0.48, 0.38)
		var head_mi := MeshInstance3D.new()
		var hm := BoxMesh.new()
		hm.size = Vector3(0.18, 0.16, 0.32)
		head_mi.mesh = hm
		var hmat := StandardMaterial3D.new()
		hmat.albedo_color = coat
		hmat.roughness = 0.82
		head_mi.material_override = hmat
		head_mi.position = Vector3(0.0, 0.04, 0.14)
		neck_pivot.add_child(head_mi)
		var leg_m := StandardMaterial3D.new()
		leg_m.albedo_color = leg_col
		leg_m.roughness = 0.86
		for pos in [Vector3(-0.10, 0.36, 0.28), Vector3(0.10, 0.36, 0.28), Vector3(-0.10, 0.36, -0.28), Vector3(0.10, 0.36, -0.28)]:
			var leg_pair := _add_2seg_leg(root, 0.04, 0.19, 0.19, leg_m, leg_m, pos)
			legs.append(leg_pair[0])
			shins.append(leg_pair[1])

	else:
		# Sculpted Golden Eagle with cambered lofted wing airfoils & tapered primaries
		var fur_mat := _make_fur_material(0.75)
		var feather := StandardMaterial3D.new()
		feather.albedo_color = Color(0.30, 0.19, 0.11)
		feather.roughness = 0.78
		var head_mat := StandardMaterial3D.new()
		head_mat.albedo_color = Color(0.88, 0.78, 0.52)
		var beak_mat := StandardMaterial3D.new()
		beak_mat.albedo_color = Color(0.92, 0.72, 0.16)

		var body := MeshInstance3D.new()
		body.mesh = _make_lofted_mesh([
			{"z": -0.58, "y": 0.0, "rx": 0.04, "ry": 0.03},
			{"z": -0.25, "y": 0.0, "rx": 0.16, "ry": 0.14},
			{"z": 0.18, "y": 0.02, "rx": 0.18, "ry": 0.16},
			{"z": 0.46, "y": 0.04, "rx": 0.11, "ry": 0.10}
		], 12, Color(0.24, 0.15, 0.09), Color(0.36, 0.23, 0.13), Color(0.46, 0.32, 0.18))
		body.material_override = fur_mat
		root.add_child(body)

		_add_sphere(root, 0.115, head_mat, Vector3(0.0, 0.04, 0.52))
		_add_cyl(root, 0.01, 0.048, 0.14, beak_mat, Vector3(0.0, 0.01, 0.66), Vector3(PI * 0.5 + 0.3, 0, 0))
		var e_eye := _make_eye_material()
		for side in [-1.0, 1.0]:
			_add_sphere(root, 0.016, e_eye, Vector3(side * 0.085, 0.06, 0.56))

		var wing_foil := _make_lofted_mesh([
			{"z": 0.05, "y": 0.02, "rx": 0.24, "ry": 0.035},
			{"z": 0.45, "y": 0.05, "rx": 0.22, "ry": 0.028},
			{"z": 0.90, "y": 0.07, "rx": 0.16, "ry": 0.020},
			{"z": 1.32, "y": 0.06, "rx": 0.07, "ry": 0.010}
		], 10, Color(0.24, 0.15, 0.09), Color(0.34, 0.22, 0.13), Color(0.48, 0.35, 0.22))
		for side in [-1.0, 1.0]:
			var pivot := Node3D.new()
			var foil := MeshInstance3D.new()
			foil.mesh = wing_foil
			foil.material_override = fur_mat
			foil.rotation.y = side * PI * 0.5
			pivot.add_child(foil)
			for f_i in range(4):
				var t_f := float(f_i) / 3.0
				_add_cyl(pivot, 0.008, 0.030, 0.42 - t_f * 0.10, feather,
					Vector3(side * (1.24 - t_f * 0.06), 0.07, 0.04 - t_f * 0.10),
					Vector3(0.0, side * (-0.18 + t_f * 0.14), side * -PI * 0.5))
			root.add_child(pivot)
			wings.append(pivot)

	return {"root": root, "legs": legs, "shins": shins, "neck": neck_pivot, "wings": wings}

func _add_2seg_leg(parent: Node3D, r: float, len1: float, len2: float, coat: Material, foot_mat: Material, pos: Vector3) -> Array:
	var hip := Node3D.new()
	hip.position = pos
	var upper := MeshInstance3D.new()
	var cm1 := CylinderMesh.new()
	cm1.top_radius = r * 1.15
	cm1.bottom_radius = r * 0.72
	cm1.height = len1
	cm1.radial_segments = 8
	upper.mesh = cm1
	upper.material_override = coat
	upper.position.y = -len1 * 0.5
	hip.add_child(upper)

	var knee := Node3D.new()
	knee.position = Vector3(0.0, -len1, 0.0)
	var lower := MeshInstance3D.new()
	var cm2 := CylinderMesh.new()
	cm2.top_radius = r * 0.68
	cm2.bottom_radius = r * 0.50
	cm2.height = len2
	cm2.radial_segments = 8
	lower.mesh = cm2
	lower.material_override = coat
	lower.position.y = -len2 * 0.5
	knee.add_child(lower)

	var hoof := MeshInstance3D.new()
	var hm := CylinderMesh.new()
	hm.top_radius = r * 0.58
	hm.bottom_radius = r * 0.70
	hm.height = 0.08
	hoof.mesh = hm
	hoof.material_override = foot_mat
	hoof.position.y = -len2
	knee.add_child(hoof)

	hip.add_child(knee)
	parent.add_child(hip)
	return [hip, knee]

func _add_cyl(parent: Node3D, top_r: float, bot_r: float, h: float, mat: Material, pos: Vector3, rot: Vector3) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = top_r
	cm.bottom_radius = bot_r
	cm.height = h
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)

func _add_sphere(parent: Node3D, r: float, mat: Material, pos: Vector3) -> void:
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2.0
	var mi := MeshInstance3D.new()
	mi.mesh = sm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)

func evaluate_ecology(nodes: Array, edges: Array, buildings: Array) -> Dictionary:
	var bridges := buildings.filter(func(b): return b["type"] == "bridge")
	var vegas_blds := buildings.filter(func(b): return b["type"] in ["casino", "billboard", "parking", "gondola", "skywalk"])
	var casinos := buildings.filter(func(b): return b["type"] == "casino")

	var node_map := {}
	for n in nodes:
		node_map[n["id"]] = n

	var sum_int := 0
	var dumpster_event := false

	for idx in range(corridors.size()):
		var cor: Dictionary = corridors[idx]
		var curve := curves[idx]
		if cor["aerial"]:
			var pen := 0
			for vb in vegas_blds:
				if vb["type"] in ["casino", "gondola"]:
					pen += 14
			cor["integrity"] = maxi(20, 100 - pen)
			sum_int += cor["integrity"]
			_update_overlay_color(idx, cor["integrity"])
			continue

		var penalty := 0.0
		var total_len := curve.get_baked_length()
		for s in range(24):
			var pt := curve.sample_baked(total_len * float(s) / 24.0)
			var has_bridge := bridges.any(func(br): return Vector2(br["x"] - pt.x, br["z"] - pt.z).length() < 26.0)
			for edge in edges:
				if not node_map.has(edge["a"]) or not node_map.has(edge["b"]):
					continue
				var a: Dictionary = node_map[edge["a"]]
				var b: Dictionary = node_map[edge["b"]]
				var mx := (float(a["x"]) + float(b["x"])) * 0.5
				var mz := (float(a["z"]) + float(b["z"])) * 0.5
				if Vector2(mx - pt.x, mz - pt.z).length() < 12.0:
					if edge["surface"] == "asphalt":
						penalty += 3.5 if has_bridge else 8.5
					elif not has_bridge:
						penalty += 2.0
			for vb in vegas_blds:
				if Vector2(vb["x"] - pt.x, vb["z"] - pt.z).length() < 38.0:
					penalty += 14.0 if vb["type"] == "casino" else 8.0

		cor["integrity"] = clampi(int(round(100.0 - penalty)), 8, 100)
		sum_int += cor["integrity"]
		_update_overlay_color(idx, cor["integrity"])

	for ag in agents:
		if ag["species"] == "bear":
			var should_divert := not casinos.is_empty() and int(corridors[1]["integrity"]) < 85
			ag["divert_casino"] = should_divert
			if should_divert and not dumpster_bear_notified:
				dumpster_bear_notified = true
				dumpster_event = true
			elif not should_divert:
				dumpster_bear_notified = false
			break

	return {"average_integrity": int(round(float(sum_int) / float(corridors.size()))), "dumpster_bear": dumpster_event}

func _update_overlay_color(idx: int, integrity: int) -> void:
	var mat := overlay_meshes[idx].material_override as StandardMaterial3D
	if integrity >= 75:
		mat.albedo_color = Color(0.15, 0.85, 0.42, 0.72)
	elif integrity >= 45:
		mat.albedo_color = Color(0.95, 0.65, 0.12, 0.72)
	else:
		mat.albedo_color = Color(0.95, 0.22, 0.25, 0.76)

func set_overlay_visible(vis: bool) -> void:
	if overlay_root != null:
		overlay_root.visible = vis

func is_overlay_visible() -> bool:
	return overlay_root != null and overlay_root.visible

func update_animals(dt: float, elapsed: float, buildings: Array, player_pos: Vector3 = Vector3(9999.0, 0.0, 9999.0)) -> void:
	_update_fish(dt, elapsed, player_pos)
	var casino = null
	for b in buildings:
		if b["type"] == "casino":
			casino = b
			break

	for ag in agents:
		var cor: Dictionary = corridors[ag["corridor"]]
		var curve := curves[ag["corridor"]]
		var stress := 1.35 if int(cor["integrity"]) < 50 else 1.0
		var root: Node3D = ag["root"]
		var species: String = ag["species"]

		# Grazing / sniffing pause cycles for ground mammals (disabled while bear orbits casino)
		var grazing := false
		if not cor["aerial"] and stress <= 1.05 and not (ag["divert_casino"] and casino != null):
			ag["graze_timer"] = float(ag["graze_timer"]) - dt
			if float(ag["graze_timer"]) <= 0.0:
				ag["is_grazing"] = not bool(ag["is_grazing"])
				ag["graze_timer"] = randf_range(2.2, 4.2) if ag["is_grazing"] else randf_range(5.0, 12.0)
			grazing = bool(ag["is_grazing"])

		if ag["divert_casino"] and casino != null:
			var ang := elapsed * 0.55 + float(ag["phase"])
			var tx := float(casino["x"]) + cos(ang) * 13.0
			var tz := float(casino["z"]) + sin(ang) * 13.0
			var ty := maxf(terrain_ref.get_terrain_height(tx, tz), terrain_ref.get_water_surface_y(tx, tz) + 0.08 if terrain_ref.is_water_at(tx, tz) else -9999.0)
			root.position = Vector3(tx, ty, tz)
			var nx := float(casino["x"]) + cos(ang + 0.1) * 13.0
			var nz := float(casino["z"]) + sin(ang + 0.1) * 13.0
			if Vector2(nx - tx, nz - tz).length_squared() > 0.001:
				root.look_at(Vector3(nx, ty, nz), Vector3.UP, true)
		else:
			if not grazing:
				ag["progress"] = fmod(float(ag["progress"]) + float(ag["speed"]) * stress * dt, 1.0)
			var total := curve.get_baked_length()
			var p := curve.sample_baked(total * float(ag["progress"]))
			var p_next := curve.sample_baked(total * fmod(float(ag["progress"]) + 0.015, 1.0))
			var tan_diff := p_next - p
			var tan_v := tan_diff.normalized() if tan_diff.length_squared() > 1e-6 else Vector3.FORWARD
			var right := Vector3(-tan_v.z, 0.0, tan_v.x)
			var scatter := 3.2 if int(cor["integrity"]) < 45 else 1.0
			var lat := float(ag["lat"]) * scatter
			var x := p.x + right.x * lat
			var z := p.z + right.z * lat

			if cor["aerial"]:
				var sy := p.y + sin(elapsed * 0.8 + float(ag["phase"])) * 3.5
				root.position = Vector3(x, sy, z)
				var look_a := Vector3(p_next.x + right.x * lat, sy, p_next.z + right.z * lat)
				if Vector2(look_a.x - x, look_a.z - z).length_squared() > 0.001:
					root.look_at(look_a, Vector3.UP, true)
			else:
				var gy := terrain_ref.get_terrain_height(x, z)
				var use_lat := not terrain_ref.is_water_at(x, z) and gy >= TerrainMath.WATER_Y + 0.30
				if not use_lat:
					x = p.x
					z = p.z
					gy = terrain_ref.get_terrain_height(x, z)
				var y := maxf(gy, TerrainMath.WATER_Y + 0.05)
				var lx := p_next.x + (right.x * lat if use_lat else 0.0)
				var lz := p_next.z + (right.z * lat if use_lat else 0.0)
				var ny := maxf(terrain_ref.get_terrain_height(lx, lz), TerrainMath.WATER_Y + 0.05)
				root.position = Vector3(x, y, z)
				var look_p := Vector3(lx, ny, lz)
				if Vector2(look_p.x - x, look_p.z - z).length_squared() > 0.01:
					root.look_at(look_p, Vector3.UP, true)
					root.rotation.x = clampf(root.rotation.x, -0.35, 0.35)

		var legs: Array = ag["legs"]
		var shins: Array = ag["shins"]
		if legs.size() == 4:
			if grazing:
				for i in range(4):
					(legs[i] as Node3D).rotation.x = lerpf((legs[i] as Node3D).rotation.x, 0.0, dt * 6.0)
					(shins[i] as Node3D).rotation.x = lerpf((shins[i] as Node3D).rotation.x, 0.0, dt * 6.0)
			else:
				var gait := elapsed * 8.0 * stress + float(ag["phase"])
				var signs := [1.0, -1.0, -1.0, 1.0]
				for i in range(4):
					var swing := sin(gait) * 0.42 * float(signs[i])
					(legs[i] as Node3D).rotation.x = swing
					(shins[i] as Node3D).rotation.x = maxf(0.0, -swing * 0.8) if i < 2 else minf(0.0, -swing * 0.7)

		if ag["neck"] != null:
			var neck: Node3D = ag["neck"]
			var target_pitch := 1.05 if (grazing and species == "deer") else (0.35 if grazing else sin(elapsed * 1.4 + float(ag["phase"])) * 0.06)
			neck.rotation.x = lerpf(neck.rotation.x, target_pitch, minf(1.0, dt * 4.0))
			neck.rotation.y = sin(elapsed * 0.9 + float(ag["phase"])) * 0.14 if not grazing else sin(elapsed * 2.2) * 0.08

		var wings: Array = ag["wings"]
		if wings.size() == 2:
			var flap := sin(elapsed * 5.2 + float(ag["phase"])) * 0.42
			(wings[0] as Node3D).rotation.z = flap
			(wings[1] as Node3D).rotation.z = -flap

		if bool(ag.get("is_glb", false)):
			var ap: AnimationPlayer = ag.get("anim_player") as AnimationPlayer
			if ap != null:
				var walk_c := String(ag.get("clip_walk", ""))
				var idle_c := String(ag.get("clip_idle", ""))
				var want_c := idle_c if (grazing and not idle_c.is_empty()) else walk_c
				if not want_c.is_empty() and want_c != String(ag.get("cur_clip", "")):
					ap.play(want_c, 0.35)
					ag["cur_clip"] = want_c
				ap.speed_scale = 0.85 if species == "eagle" else clampf(stress * (1.15 if species in ["deer", "wolf", "fox"] else 1.0), 0.7, 1.8)

func _add_fin_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col_a: Color, col_b: Color) -> void:
	# Double-sided fin quad so thin fins are crisp from every underwater & overhead angle
	st.set_color(col_a)
	st.add_vertex(a)
	st.set_color(col_a)
	st.add_vertex(b)
	st.set_color(col_b)
	st.add_vertex(c)
	st.set_color(col_a)
	st.add_vertex(a)
	st.set_color(col_b)
	st.add_vertex(c)
	st.set_color(col_b)
	st.add_vertex(d)

	st.set_color(col_a)
	st.add_vertex(a)
	st.set_color(col_b)
	st.add_vertex(c)
	st.set_color(col_a)
	st.add_vertex(b)
	st.set_color(col_a)
	st.add_vertex(a)
	st.set_color(col_b)
	st.add_vertex(d)
	st.set_color(col_b)
	st.add_vertex(c)

func _make_fish_mesh(species_kind: String) -> ArrayMesh:
	var top_col := Color(0.20, 0.36, 0.24)
	var side_col := Color(0.76, 0.48, 0.48)
	var belly_col := Color(0.90, 0.92, 0.90)
	var fin_col := Color(0.58, 0.42, 0.38)
	var body_len := 1.0
	var depth_sc := 1.0
	var width_sc := 1.0
	if species_kind == "salmon":
		top_col = Color(0.18, 0.26, 0.36)
		side_col = Color(0.68, 0.68, 0.66)
		belly_col = Color(0.90, 0.92, 0.95)
		fin_col = Color(0.32, 0.36, 0.40)
		body_len = 1.24
		depth_sc = 1.15
		width_sc = 1.05
	elif species_kind == "minnow":
		top_col = Color(0.46, 0.34, 0.14)
		side_col = Color(0.88, 0.72, 0.26)
		belly_col = Color(0.96, 0.92, 0.72)
		fin_col = Color(0.76, 0.60, 0.24)
		body_len = 0.56
		depth_sc = 0.85
		width_sc = 0.82

	# Nose at +Z, caudal peduncle at -Z
	var rings := [
		{"z": -0.38 * body_len, "y": 0.0, "rx": 0.012 * width_sc, "ry": 0.024 * depth_sc},
		{"z": -0.25 * body_len, "y": 0.0, "rx": 0.032 * width_sc, "ry": 0.062 * depth_sc},
		{"z": -0.06 * body_len, "y": 0.0, "rx": 0.064 * width_sc, "ry": 0.112 * depth_sc},
		{"z": 0.14 * body_len, "y": 0.004, "rx": 0.072 * width_sc, "ry": 0.118 * depth_sc},
		{"z": 0.30 * body_len, "y": 0.0, "rx": 0.056 * width_sc, "ry": 0.092 * depth_sc},
		{"z": 0.42 * body_len, "y": -0.004, "rx": 0.024 * width_sc, "ry": 0.045 * depth_sc},
		{"z": 0.47 * body_len, "y": -0.008, "rx": 0.006 * width_sc, "ry": 0.014 * depth_sc}
	]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var segs := 12
	var r_last := rings.size() - 1
	for r_i in range(r_last):
		var a: Dictionary = rings[r_i]
		var b: Dictionary = rings[r_i + 1]
		for s in range(segs):
			var t0 := float(s) / float(segs) * TAU
			var t1 := float(s + 1) / float(segs) * TAU
			var st0 := sin(t0)
			var st1 := sin(t1)
			var ct0 := cos(t0)
			var ct1 := cos(t1)
			var c0 := _ring_color(st0, top_col, side_col, belly_col)
			var c1 := _ring_color(st1, top_col, side_col, belly_col)
			var p00 := Vector3(ct0 * float(a["rx"]), float(a["y"]) + st0 * float(a["ry"]), float(a["z"]))
			var p01 := Vector3(ct1 * float(a["rx"]), float(a["y"]) + st1 * float(a["ry"]), float(a["z"]))
			var p10 := Vector3(ct0 * float(b["rx"]), float(b["y"]) + st0 * float(b["ry"]), float(b["z"]))
			var p11 := Vector3(ct1 * float(b["rx"]), float(b["y"]) + st1 * float(b["ry"]), float(b["z"]))
			st.set_color(c0)
			st.add_vertex(p00)
			st.set_color(c1)
			st.add_vertex(p11)
			st.set_color(c1)
			st.add_vertex(p01)
			st.set_color(c0)
			st.add_vertex(p00)
			st.set_color(c0)
			st.add_vertex(p10)
			st.set_color(c1)
			st.add_vertex(p11)

	# Forked caudal tail fin (-0.37..-0.56 * body_len)
	var tail_z0 := -0.36 * body_len
	var tail_zm := -0.49 * body_len
	var tail_zt := -0.57 * body_len
	var tail_h := 0.135 * depth_sc
	_add_fin_quad(
		st,
		Vector3(0.0, 0.022 * depth_sc, tail_z0),
		Vector3(0.0, 0.0, tail_z0),
		Vector3(0.0, 0.014 * depth_sc, tail_zm),
		Vector3(0.0, tail_h, tail_zt),
		top_col.lerp(fin_col, 0.5),
		fin_col
	)
	_add_fin_quad(
		st,
		Vector3(0.0, 0.0, tail_z0),
		Vector3(0.0, -0.022 * depth_sc, tail_z0),
		Vector3(0.0, -tail_h * 0.92, tail_zt),
		Vector3(0.0, -0.014 * depth_sc, tail_zm),
		top_col.lerp(fin_col, 0.5),
		fin_col
	)
	# Dorsal fin
	_add_fin_quad(
		st,
		Vector3(0.0, 0.098 * depth_sc, 0.06 * body_len),
		Vector3(0.0, 0.088 * depth_sc, -0.11 * body_len),
		Vector3(0.0, 0.165 * depth_sc, -0.14 * body_len),
		Vector3(0.0, 0.185 * depth_sc, -0.02 * body_len),
		top_col,
		fin_col
	)
	# Paired pectoral fins
	for sx in [-1.0, 1.0]:
		_add_fin_quad(
			st,
			Vector3(0.048 * width_sc * sx, -0.025 * depth_sc, 0.22 * body_len),
			Vector3(0.042 * width_sc * sx, -0.045 * depth_sc, 0.14 * body_len),
			Vector3(0.145 * width_sc * sx, -0.065 * depth_sc, 0.06 * body_len),
			Vector3(0.135 * width_sc * sx, -0.040 * depth_sc, 0.15 * body_len),
			side_col,
			fin_col
		)
	st.generate_normals()
	return st.commit()

func _find_first_mesh_inst(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node as MeshInstance3D
	for c in node.get_children():
		var m := _find_first_mesh_inst(c)
		if m != null:
			return m
	return null

func _load_fish_glb_data() -> Dictionary:
	var path := "res://assets/models/wildlife/fish_pbr.glb"
	if not ResourceLoader.exists(path):
		return {}
	var packed := load(path)
	if not (packed is PackedScene):
		return {}
	var inst := (packed as PackedScene).instantiate()
	if inst == null:
		return {}
	var mi := _find_first_mesh_inst(inst)
	if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
		inst.free()
		return {}
	var src_mesh := mi.mesh
	var arr := src_mesh.surface_get_arrays(0)
	if arr.is_empty():
		inst.free()
		return {}
	# Bake node hierarchy transform (captures BarramundiFish's 180-deg Y node rotation so nose is +Z, tail is -Z!)
	var acc_xf := Transform3D.IDENTITY
	var cur_n: Node = mi
	while cur_n != null and cur_n != inst:
		if cur_n is Node3D:
			acc_xf = (cur_n as Node3D).transform * acc_xf
		cur_n = cur_n.get_parent()
	var nrm_b := acc_xf.basis.inverse().transposed()
	var src_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var t_verts := PackedVector3Array()
	t_verts.resize(src_v.size())
	var min_v := Vector3(1e9, 1e9, 1e9)
	var max_v := Vector3(-1e9, -1e9, -1e9)
	for vi in range(src_v.size()):
		var tv := acc_xf * src_v[vi]
		t_verts[vi] = tv
		min_v = min_v.min(tv)
		max_v = max_v.max(tv)
	var span := max_v - min_v
	var center := (min_v + max_v) * 0.5
	var sc := 1.0 / maxf(0.001, span.z)
	var out_v := PackedVector3Array()
	out_v.resize(t_verts.size())
	for vi in range(t_verts.size()):
		out_v[vi] = (t_verts[vi] - center) * sc
	arr[Mesh.ARRAY_VERTEX] = out_v
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array:
		var src_n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var out_n := PackedVector3Array()
		out_n.resize(src_n.size())
		for ni in range(src_n.size()):
			out_n[ni] = (nrm_b * src_n[ni]).normalized()
		arr[Mesh.ARRAY_NORMAL] = out_n
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == src_v.size() * 4:
		var src_t: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		var out_t := PackedFloat32Array()
		out_t.resize(src_t.size())
		for ti in range(src_v.size()):
			var bi := ti * 4
			var tv := (acc_xf.basis * Vector3(src_t[bi], src_t[bi + 1], src_t[bi + 2])).normalized()
			out_t[bi] = tv.x
			out_t[bi + 1] = tv.y
			out_t[bi + 2] = tv.z
			out_t[bi + 3] = src_t[bi + 3]
		arr[Mesh.ARRAY_TANGENT] = out_t
	var out_mesh := ArrayMesh.new()
	out_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

	var alb: Texture2D = null
	var nrm: Texture2D = null
	var smat := mi.get_surface_override_material(0)
	if smat == null:
		smat = src_mesh.surface_get_material(0)
	if smat is StandardMaterial3D:
		var st_m := smat as StandardMaterial3D
		alb = st_m.albedo_texture
		nrm = st_m.normal_texture
	inst.free()
	return {"mesh": out_mesh, "albedo": alb, "normal": nrm}

func _setup_fish(terrain: TerrainSystem) -> void:
	var fish_glb := _load_fish_glb_data()
	var fish_shader := load("res://shaders/fish_swim.gdshader")
	var tints := [Vector3(0.95, 1.00, 0.92), Vector3(0.84, 0.92, 1.06), Vector3(1.22, 1.04, 0.62)]
	var scale_mults := [1.0, 1.22, 0.58]
	fish_mats.clear()
	fish_using_glb = not fish_glb.is_empty()

	var species_names := ["trout", "salmon", "minnow"]
	var counts := [108, 76, 84]
	fish_mms.clear()
	fish_agents.clear()

	for s_i in range(3):
		var sp_mat := ShaderMaterial.new()
		sp_mat.shader = fish_shader
		sp_mat.set_shader_parameter("species_tint", tints[s_i])
		if fish_using_glb:
			sp_mat.set_shader_parameter("use_pbr_tex", fish_glb.get("albedo") != null)
			if fish_glb.get("albedo") != null:
				sp_mat.set_shader_parameter("albedo_tex", fish_glb["albedo"])
			sp_mat.set_shader_parameter("use_normal_tex", fish_glb.get("normal") != null)
			if fish_glb.get("normal") != null:
				sp_mat.set_shader_parameter("normal_tex", fish_glb["normal"])
		fish_mats.append(sp_mat)

		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.instance_count = counts[s_i]
		mm.mesh = fish_glb["mesh"] if fish_using_glb else _make_fish_mesh(species_names[s_i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = sp_mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# World-spanning MultiMesh at origin: do not origin-cull distant tarns/river fish
		mmi.visibility_range_end = 0.0
		mmi.custom_aabb = AABB(Vector3(-TerrainMath.HALF_WORLD, -10.0, -TerrainMath.HALF_WORLD), Vector3(TerrainMath.WORLD_SIZE, 110.0, TerrainMath.WORLD_SIZE))
		add_child(mmi)
		fish_mms.append(mm)
	fish_swim_mat = fish_mats[0]

	var rng := RandomNumberGenerator.new()
	rng.seed = 81307

	# Species 0: 108 Rainbow Trout (56 Valley Lake + 16 Upper Tarn + 36 Azure Mirror Tarn)
	var trout_placed := 0
	for _a in range(4200):
		var in_azure := trout_placed >= 72
		var in_tarn := trout_placed >= 56 and trout_placed < 72
		var x := rng.randf_range(192.0, 278.0) if in_azure else (rng.randf_range(-19.0, 19.0) if in_tarn else rng.randf_range(-52.0, 52.0))
		var z := rng.randf_range(-264.0, -186.0) if in_azure else (rng.randf_range(-86.0, -50.0) if in_tarn else rng.randf_range(-20.0, 38.0))
		var wd := terrain.get_water_depth(x, z)
		if wd < 0.48:
			continue
		var gy := terrain.get_terrain_height(x, z)
		var wy := terrain.get_water_surface_y(x, z)
		var depth_off := rng.randf_range(0.24, maxf(0.26, wd - 0.22))
		var pos := Vector3(x, gy + depth_off, z)
		var yaw := rng.randf_range(0.0, TAU)
		var sc := rng.randf_range(0.55, 0.88)
		var spd := rng.randf_range(1.15, 1.85)
		var col := Color(0.92, 0.98, 0.96).lerp(Color(1.06, 1.0, 0.94), rng.randf())
		fish_mms[0].set_instance_color(trout_placed, col)
		fish_agents.append({
			"sp": 0, "idx": trout_placed, "pos": pos, "home": pos,
			"yaw": yaw, "speed": spd, "base_speed": spd, "scale": sc,
			"phase": rng.randf_range(0.0, TAU),
			"mode": "tarn" if in_tarn else "lake",
			"orbit_r": rng.randf_range(3.5, 8.5),
			"depth_frac": rng.randf_range(0.32, 0.72),
			"turn_rate": rng.randf_range(0.35, 0.85) * (1.0 if rng.randf() < 0.5 else -1.0)
		})
		trout_placed += 1
		if trout_placed >= counts[0]:
			break
	fish_mms[0].visible_instance_count = trout_placed

	# Species 1: 76 Alpine River Salmon (including extended southern river & delta)
	var salmon_placed := 0
	for _a in range(4200):
		var z: float
		if salmon_placed < 14:
			z = rng.randf_range(53.0, 77.0)
		elif salmon_placed < 24:
			z = rng.randf_range(20.0, 36.0)
		elif salmon_placed < 48:
			z = rng.randf_range(26.0, 198.0)
		else:
			z = rng.randf_range(205.0, 690.0)
		var hw := TerrainMath.river_half_width(z) * 0.76
		var x := TerrainMath.river_center_x(z) + rng.randf_range(-hw, hw)
		var wd := terrain.get_water_depth(x, z)
		if wd < 0.42:
			continue
		var gy := terrain.get_terrain_height(x, z)
		var pos := Vector3(x, gy + rng.randf_range(0.22, maxf(0.24, wd - 0.22)), z)
		var spd := rng.randf_range(1.45, 2.35)
		var sc := rng.randf_range(0.68, 1.02) * (float(scale_mults[1]) if fish_using_glb else 1.0)
		var col := Color(0.90, 0.94, 0.98).lerp(Color(1.04, 0.96, 0.90), rng.randf())
		fish_mms[1].set_instance_color(salmon_placed, col)
		fish_agents.append({
			"sp": 1, "idx": salmon_placed, "pos": pos, "home": pos,
			"yaw": PI + rng.randf_range(-0.4, 0.4),
			"speed": spd, "base_speed": spd, "scale": sc,
			"phase": rng.randf_range(0.0, TAU),
			"mode": "river",
			"orbit_r": 4.0,
			"depth_frac": rng.randf_range(0.28, 0.65),
			"turn_rate": rng.randf_range(0.5, 1.2)
		})
		salmon_placed += 1
		if salmon_placed >= counts[1]:
			break
	fish_mms[1].visible_instance_count = salmon_placed

	# Species 2: 84 Golden Alpine Minnows in 7 tight schools of 12
	var school_centers := []
	for s_idx in range(7):
		var c_pos := Vector3(0.0, TerrainMath.WATER_Y - 0.5, 0.0)
		for _try in range(400):
			var tx: float
			var tz: float
			if s_idx == 6:
				tx = rng.randf_range(-16.0, 16.0)
				tz = rng.randf_range(-84.0, -52.0)
			elif s_idx == 5:
				tx = TerrainMath.river_center_x(64.0) + rng.randf_range(-3.0, 3.0)
				tz = rng.randf_range(56.0, 74.0)
			else:
				tx = rng.randf_range(-48.0, 48.0)
				tz = rng.randf_range(-16.0, 34.0)
			if terrain.get_water_depth(tx, tz) >= 0.48:
				c_pos = Vector3(tx, terrain.get_terrain_height(tx, tz) + 0.35, tz)
				break
		school_centers.append(c_pos)

	var minnow_placed := 0
	for s_idx in range(7):
		var center: Vector3 = school_centers[s_idx]
		var sch_phase := float(s_idx) * 1.37
		for _m in range(12):
			if minnow_placed >= counts[2]:
				break
			var ox := rng.randf_range(-1.6, 1.6)
			var oz := rng.randf_range(-1.6, 1.6)
			var px := center.x + ox
			var pz := center.z + oz
			if terrain.get_water_depth(px, pz) < 0.35:
				px = center.x
				pz = center.z
			var gy := terrain.get_terrain_height(px, pz)
			var pos := Vector3(px, gy + 0.35, pz)
			var spd := rng.randf_range(1.30, 1.85)
			var sc := rng.randf_range(0.42, 0.62) * (float(scale_mults[2]) if fish_using_glb else 1.0)
			fish_mms[2].set_instance_color(minnow_placed, Color(0.98, 0.92, 0.72).lerp(Color(1.06, 0.98, 0.80), rng.randf()))
			fish_agents.append({
				"sp": 2, "idx": minnow_placed, "pos": pos, "home": center,
				"yaw": rng.randf_range(0.0, TAU), "speed": spd, "base_speed": spd, "scale": sc,
				"phase": rng.randf_range(0.0, TAU),
				"sch_phase": sch_phase,
				"offset": Vector3(ox, 0.0, oz),
				"mode": "school",
				"orbit_r": rng.randf_range(3.2, 5.5),
				"depth_frac": rng.randf_range(0.45, 0.78),
				"turn_rate": 0.6
			})
			minnow_placed += 1
	fish_mms[2].visible_instance_count = minnow_placed

	_update_fish(0.016, 0.0, Vector3(9999.0, 0.0, 9999.0))

func _update_fish(dt: float, elapsed: float, player_pos: Vector3) -> void:
	if fish_mats.is_empty() or terrain_ref == null:
		return
	for fm in fish_mats:
		fm.set_shader_parameter("u_time", elapsed)
	fish_dry_error_count = 0
	var clamp_dt := minf(dt, 0.05)
	var is_init_pass := player_pos.x > 9000.0

	for f_var in fish_agents:
		var f: Dictionary = f_var
		var sp := int(f["sp"])
		var idx := int(f["idx"])
		var pos: Vector3 = f["pos"]
		if not is_init_pass:
			var dx_p := pos.x - player_pos.x
			var dz_p := pos.z - player_pos.z
			if dx_p * dx_p + dz_p * dz_p > 125.0 * 125.0:
				continue
		var yaw := float(f["yaw"])
		var spd := float(f["speed"])
		var base_spd := float(f["base_speed"])
		var mode := String(f["mode"])
		var home: Vector3 = f["home"]
		var phase := float(f["phase"])

		var desired_dir := Vector2(sin(yaw), cos(yaw))
		if mode == "school":
			var sch_p := float(f["sch_phase"])
			var orb := float(f["orbit_r"])
			var leader := Vector2(home.x + cos(elapsed * 0.42 + sch_p) * orb, home.z + sin(elapsed * 0.34 + sch_p * 1.3) * orb * 0.8)
			var off: Vector3 = f["offset"]
			var tgt := leader + Vector2(off.x + sin(elapsed * 1.4 + phase) * 0.45, off.z + cos(elapsed * 1.2 + phase) * 0.45)
			var to_tgt := tgt - Vector2(pos.x, pos.z)
			if to_tgt.length_squared() > 0.04:
				desired_dir = to_tgt.normalized()
		elif mode == "river":
			# Salmon swim mostly upstream (-Z) with sinusoidal weaving along channel centerline
			var rc := TerrainMath.river_center_x(pos.z)
			var center_pull := clampf((rc - pos.x) * 0.32, -0.75, 0.75)
			var weave := sin(elapsed * 0.95 + phase) * 0.38
			desired_dir = Vector2(center_pull + weave, -1.0).normalized()
			if pos.z < 23.0:
				pos.z = 380.0 + fmod(phase * 47.0, 280.0)
				pos.x = TerrainMath.river_center_x(pos.z)
		else:
			# Lake / Upper Tarn curving patrol around home
			yaw += float(f["turn_rate"]) * clamp_dt + sin(elapsed * 0.7 + phase) * 0.35 * clamp_dt
			var to_home := Vector2(home.x - pos.x, home.z - pos.z)
			desired_dir = Vector2(sin(yaw), cos(yaw))
			if to_home.length() > float(f["orbit_r"]):
				desired_dir = (desired_dir + to_home.normalized() * 0.85).normalized()

		# Gentle scatter when swimming player approaches within 4.5m
		var flee_boost := 1.0
		var d_player := Vector2(pos.x - player_pos.x, pos.z - player_pos.z)
		if d_player.length() < 4.5 and absf(pos.y - player_pos.y) < 3.5:
			if d_player.length_squared() > 0.001:
				desired_dir = d_player.normalized()
				flee_boost = 2.05

		var cand_x := pos.x + desired_dir.x * spd * clamp_dt
		var cand_z := pos.z + desired_dir.y * spd * clamp_dt
		var cand_wd := terrain_ref.get_water_depth(cand_x, cand_z)
		if cand_wd < 0.34:
			# Steer smoothly back toward deeper home/channel center
			var back_x := TerrainMath.river_center_x(pos.z) if mode == "river" else home.x
			var back_z := pos.z if mode == "river" else home.z
			var back_v := Vector2(back_x - pos.x, back_z - pos.z)
			if back_v.length_squared() > 0.01:
				desired_dir = back_v.normalized()
			cand_x = pos.x + desired_dir.x * spd * clamp_dt
			cand_z = pos.z + desired_dir.y * spd * clamp_dt
			cand_wd = terrain_ref.get_water_depth(cand_x, cand_z)

		var target_yaw := atan2(desired_dir.x, desired_dir.y)
		yaw = lerp_angle(yaw, target_yaw, minf(1.0, clamp_dt * 4.5))
		spd = lerpf(spd, base_spd * flee_boost, minf(1.0, clamp_dt * 3.5))
		if cand_wd >= 0.25:
			pos.x = cand_x
			pos.z = cand_z

		var gy := terrain_ref.get_terrain_height(pos.x, pos.z)
		var wy := terrain_ref.get_water_surface_y(pos.x, pos.z)
		var col_wd := wy - gy
		var target_y := gy + clampf(col_wd * float(f["depth_frac"]), 0.14, maxf(0.16, col_wd - 0.15))
		target_y += sin(elapsed * 1.4 + phase) * 0.05
		pos.y = clampf(lerpf(pos.y, target_y, minf(1.0, clamp_dt * 4.0)), gy + 0.12, maxf(gy + 0.13, wy - 0.12))
		if pos.y >= wy:
			fish_dry_error_count += 1

		f["pos"] = pos
		f["yaw"] = yaw
		f["speed"] = spd

		var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
		var sc := float(f["scale"])
		var xf := Transform3D(Basis.looking_at(-fwd, Vector3.UP).scaled(Vector3.ONE * sc), pos)
		var mm := fish_mms[sp]
		mm.set_instance_transform(idx, xf)
		mm.set_instance_custom_data(idx, Color(phase, spd, 0.0, 0.0))

func get_fish_summary() -> Dictionary:
	var below := 0
	for f_var in fish_agents:
		var f: Dictionary = f_var
		var p: Vector3 = f["pos"]
		if p.y < terrain_ref.get_water_surface_y(p.x, p.z) - 0.05:
			below += 1
	return {
		"total": fish_agents.size(),
		"trout": fish_mms[0].visible_instance_count if fish_mms.size() > 0 else 0,
		"salmon": fish_mms[1].visible_instance_count if fish_mms.size() > 1 else 0,
		"minnow": fish_mms[2].visible_instance_count if fish_mms.size() > 2 else 0,
		"submerged_ok": below,
		"dry_errors": fish_dry_error_count
	}

func find_sample_fish_pos(mode_wanted: String) -> Vector3:
	for f_var in fish_agents:
		var f: Dictionary = f_var
		if String(f["mode"]) == mode_wanted:
			return f["pos"]
	return fish_agents[0]["pos"] if not fish_agents.is_empty() else Vector3(0.0, TerrainMath.WATER_Y - 0.6, 10.0)
