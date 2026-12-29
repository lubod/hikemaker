class_name TrailSystem
extends Node3D

const DIRT_COST := 15
const ASPHALT_COST := 40
const SNAP_RADIUS := 3.6
const SEG_TARGET := 5.0

const GRADE_COLORS := {
	"green": Color(0.14, 0.78, 0.38),
	"blue": Color(0.22, 0.74, 0.96),
	"red": Color(0.94, 0.27, 0.27),
	"black": Color(0.12, 0.15, 0.20)
}

const KST_COLORS := {
	"red": Color(0.76, 0.14, 0.14),
	"blue": Color(0.13, 0.38, 0.74),
	"green": Color(0.16, 0.54, 0.24),
	"yellow": Color(0.86, 0.66, 0.10)
}

var nodes: Array[Dictionary] = []
var edges: Array[Dictionary] = []
var _node_by_id := {}
var edge_props := {}
var custom_props: Array[Node3D] = []
var night_lamps: Array[Dictionary] = [] # {mat, light}
var next_id := 1
var signpost_count := 0
var _dirt_edge_counter := 0
var day0_peek := false

var _wood_mat: StandardMaterial3D = null
var _plank_mat: StandardMaterial3D = null
var _iron_mat: StandardMaterial3D = null
var _rock_mat: StandardMaterial3D = null
var _paint_mats := {}

var terrain_ref: TerrainSystem
var nature_ref: NatureSystem
var buildings_ref: BuildingSystem = null
var ferrata_ref = null

func setup(terrain: TerrainSystem, nature: NatureSystem, buildings: BuildingSystem = null) -> void:
	terrain_ref = terrain
	nature_ref = nature
	buildings_ref = buildings

func _make_id(prefix: String) -> String:
	next_id += 1
	return "%s-%d" % [prefix, next_id]

func _find_or_create_node(x: float, z: float) -> Dictionary:
	var best = null
	var best_d := SNAP_RADIUS
	for n in nodes:
		var d := Vector2(float(n["x"]) - x, float(n["z"]) - z).length()
		if d < best_d:
			best_d = d
			best = n
	if best != null:
		return best

	var deck_y := buildings_ref.get_walkable_height(x, z) if buildings_ref != null else -9999.0
	if ferrata_ref != null:
		deck_y = maxf(deck_y, ferrata_ref.get_walkable_height(x, z))
	var base_y := maxf(terrain_ref.get_terrain_height(x, z), deck_y)
	var y := maxf(base_y, terrain_ref.get_water_surface_y(x, z) + 0.15) if terrain_ref.is_water_at(x, z) else base_y
	var node := {"id": _make_id("tn"), "x": x, "y": y, "z": z}
	nodes.append(node)
	_node_by_id[node["id"]] = node
	return node

func register_bridge_span(end_a: Vector2, end_b: Vector2, bridge_id: String) -> void:
	var na := _find_or_create_node(end_a.x, end_a.y)
	var nb := _find_or_create_node(end_b.x, end_b.y)
	if na["id"] == nb["id"]:
		return
	var dup := edges.any(func(e): return (e["a"] == na["id"] and e["b"] == nb["id"]) or (e["a"] == nb["id"] and e["b"] == na["id"]))
	if dup:
		return
	var len_m := Vector2(float(nb["x"]) - float(na["x"]), float(nb["z"]) - float(na["z"])).length()
	var edge := {
		"id": _make_id("te"),
		"a": na["id"],
		"b": nb["id"],
		"surface": "dirt",
		"grade": "green",
		"slope_deg": 4.0,
		"length": len_m,
		"on_bridge": true,
		"bridge_id": bridge_id
	}
	edges.append(edge)

func remove_bridge_span(bridge_id: String) -> void:
	var kept: Array[Dictionary] = []
	var changed := false
	for e in edges:
		if String(e.get("bridge_id", "")) == bridge_id:
			changed = true
			if edge_props.has(e["id"]):
				(edge_props[e["id"]] as Node).queue_free()
				edge_props.erase(e["id"])
		else:
			kept.append(e)
	if changed:
		edges = kept
		var used := {}
		for e in edges:
			used[e["a"]] = true
			used[e["b"]] = true
		nodes = nodes.filter(func(n): return used.has(n["id"]))
		_rebuild_node_map()

func _rebuild_node_map() -> void:
	_node_by_id.clear()
	for n in nodes:
		_node_by_id[n["id"]] = n

func _parse_max_id_suffix(items: Array) -> int:
	var best := 0
	for it in items:
		var id_s := String((it as Dictionary).get("id", ""))
		var dash := id_s.rfind("-")
		if dash >= 0 and dash + 1 < id_s.length():
			var num_s := id_s.substr(dash + 1)
			if num_s.is_valid_int():
				best = maxi(best, int(num_s))
	return best

func add_path_segment(x1: float, z1: float, x2: float, z2: float, surface: String, budget: int, route_color: String = "", route_name: String = "", max_grade_override: float = -1.0) -> Dictionary:
	var dist := Vector2(x2 - x1, z2 - z1).length()
	if dist < 2.5:
		return {"spent": 0, "added": 0, "blocked_water": false, "blocked_steep": false}

	var steps := maxi(1, int(round(dist / SEG_TARGET)))
	var unit_cost := DIRT_COST if surface == "dirt" else ASPHALT_COST
	var spent := 0
	var added := 0
	var blocked_water := false
	var blocked_steep := false

	var prev = null
	var prev_x := x1
	var prev_z := z1
	var max_grade := max_grade_override if max_grade_override > 0.0 else (20.0 if surface == "asphalt" else 34.0)
	for s in range(1, steps + 1):
		if budget - spent < unit_cost:
			break
		var t := float(s) / float(steps)
		var px := lerpf(x1, x2, t)
		var pz := lerpf(z1, z2, t)
		var on_bw: bool = ferrata_ref != null and bool(ferrata_ref.is_on_boardwalk(px, pz))
		var on_br: bool = (buildings_ref != null and buildings_ref.is_on_bridge(px, pz)) or on_bw
		if terrain_ref.is_water_at(px, pz) and not on_br:
			blocked_water = true
			prev = null
			prev_x = px
			prev_z = pz
			continue

		var prev_on_br: bool = (buildings_ref != null and buildings_ref.is_on_bridge(prev_x, prev_z)) or (ferrata_ref != null and bool(ferrata_ref.is_on_boardwalk(prev_x, prev_z)))
		var deck_y := buildings_ref.get_walkable_height(px, pz) if buildings_ref != null else -9999.0
		if ferrata_ref != null:
			deck_y = maxf(deck_y, ferrata_ref.get_walkable_height(px, pz))
		var cand_y := maxf(terrain_ref.get_terrain_height(px, pz), deck_y)
		if terrain_ref.is_water_at(px, pz):
			cand_y = maxf(cand_y, terrain_ref.get_water_surface_y(px, pz) + 0.15)
		var prev_deck := buildings_ref.get_walkable_height(prev_x, prev_z) if buildings_ref != null else -9999.0
		if ferrata_ref != null:
			prev_deck = maxf(prev_deck, ferrata_ref.get_walkable_height(prev_x, prev_z))
		var prev_raw_y := maxf(terrain_ref.get_terrain_height(prev_x, prev_z), prev_deck)
		if terrain_ref.is_water_at(prev_x, prev_z):
			prev_raw_y = maxf(prev_raw_y, terrain_ref.get_water_surface_y(prev_x, prev_z) + 0.15)
		var prev_y := float(prev["y"]) if prev != null else prev_raw_y
		var cand_len := Vector2(px - prev_x, pz - prev_z).length()
		var cand_slope := rad_to_deg(atan2(absf(cand_y - prev_y), maxf(0.5, cand_len)))
		if not on_br and not prev_on_br and cand_slope > max_grade:
			blocked_steep = true
			prev = null
			prev_x = px
			prev_z = pz
			continue

		if prev == null:
			if terrain_ref.is_water_at(prev_x, prev_z) and not prev_on_br:
				prev_x = px
				prev_z = pz
				continue
			prev = _find_or_create_node(prev_x, prev_z)
		var nxt := _find_or_create_node(px, pz)
		if nxt["id"] == prev["id"]:
			prev_x = px
			prev_z = pz
			continue

		var dup := edges.any(func(e): return (e["a"] == prev["id"] and e["b"] == nxt["id"]) or (e["a"] == nxt["id"] and e["b"] == prev["id"]))
		if dup:
			prev = nxt
			prev_x = float(nxt["x"])
			prev_z = float(nxt["z"])
			continue

		var len_m := Vector2(float(nxt["x"]) - float(prev["x"]), float(nxt["z"]) - float(prev["z"])).length()
		var dy := absf(float(nxt["y"]) - float(prev["y"]))
		var slope_deg := rad_to_deg(atan2(dy, maxf(0.5, len_m)))
		var grade := "green"
		if slope_deg >= 26.0:
			grade = "red"
		elif slope_deg >= 14.0:
			grade = "blue"

		var edge := {
			"id": _make_id("te"),
			"a": prev["id"],
			"b": nxt["id"],
			"surface": surface,
			"grade": grade,
			"route_color": route_color,
			"route_name": route_name,
			"slope_deg": slope_deg,
			"length": len_m
		}
		edges.append(edge)
		_apply_edge_to_world(edge, prev, nxt)
		spent += unit_cost
		added += 1
		prev = nxt
		prev_x = float(nxt["x"])
		prev_z = float(nxt["z"])

	return {"spent": spent, "added": added, "blocked_water": blocked_water, "blocked_steep": blocked_steep}

func _apply_edge_to_world(edge: Dictionary, a: Dictionary, b: Dictionary) -> void:
	if bool(edge.get("on_bridge", false)):
		return
	var mx := (float(a["x"]) + float(b["x"])) * 0.5
	var mz := (float(a["z"]) + float(b["z"])) * 0.5
	if buildings_ref != null and buildings_ref.is_on_bridge(mx, mz):
		return
	if ferrata_ref != null and ferrata_ref.is_on_boardwalk(mx, mz):
		return

	var samples := 5
	var rad := 2.4 if edge["surface"] == "dirt" else 3.6
	var clear_rad := 3.4 if edge["surface"] == "dirt" else 5.6

	for i in range(samples + 1):
		var t := float(i) / float(samples)
		var sx := lerpf(float(a["x"]), float(b["x"]), t)
		var sz := lerpf(float(a["z"]), float(b["z"]), t)
		var sy := lerpf(float(a["y"]), float(b["y"]), t)
		var surf_type := 2 if edge["surface"] == "dirt" else 3
		var b_str := 1.0 if edge["surface"] == "asphalt" else 0.46
		terrain_ref.paint_surface(sx, sz, rad, surf_type, sy, b_str)
		nature_ref.clear_nature_in_radius(sx, sz, clear_rad, edge["id"])

	_build_edge_prop(edge, a, b)

func _get_wood_mat() -> StandardMaterial3D:
	if _wood_mat != null:
		return _wood_mat
	_wood_mat = StandardMaterial3D.new()
	_wood_mat.albedo_color = Color(0.56, 0.46, 0.36)
	_wood_mat.roughness = 0.90
	var alb := load("res://assets/textures/wood_planks_albedo.png") as Texture2D
	var nrm := load("res://assets/textures/wood_planks_normal.png") as Texture2D
	if alb != null:
		_wood_mat.albedo_texture = alb
		_wood_mat.uv1_scale = Vector3(1.5, 1.5, 1.5)
	if nrm != null:
		_wood_mat.normal_enabled = true
		_wood_mat.normal_texture = nrm
	return _wood_mat

func _get_plank_mat() -> StandardMaterial3D:
	if _plank_mat != null:
		return _plank_mat
	_plank_mat = _get_wood_mat().duplicate() as StandardMaterial3D
	_plank_mat.albedo_color = Color(0.84, 0.72, 0.56)
	_plank_mat.roughness = 0.86
	return _plank_mat

func _get_iron_mat() -> StandardMaterial3D:
	if _iron_mat != null:
		return _iron_mat
	_iron_mat = StandardMaterial3D.new()
	_iron_mat.albedo_color = Color(0.16, 0.16, 0.18)
	_iron_mat.metallic = 0.55
	_iron_mat.roughness = 0.65
	return _iron_mat

func _get_rock_mat() -> StandardMaterial3D:
	if _rock_mat != null:
		return _rock_mat
	_rock_mat = StandardMaterial3D.new()
	_rock_mat.albedo_color = Color(0.64, 0.63, 0.60)
	_rock_mat.roughness = 0.92
	var alb := load("res://assets/textures/rock_albedo.png") as Texture2D
	var nrm := load("res://assets/textures/rock_normal.png") as Texture2D
	if alb != null:
		_rock_mat.albedo_texture = alb
	if nrm != null:
		_rock_mat.normal_enabled = true
		_rock_mat.normal_texture = nrm
	return _rock_mat

func _get_paint_mat(key: String, col: Color) -> StandardMaterial3D:
	if _paint_mats.has(key):
		return _paint_mats[key] as StandardMaterial3D
	var pm := StandardMaterial3D.new()
	pm.albedo_color = col
	pm.roughness = 0.74
	_paint_mats[key] = pm
	return pm

func _build_edge_prop(edge: Dictionary, a: Dictionary, b: Dictionary) -> void:
	var mx := (float(a["x"]) + float(b["x"])) * 0.5
	var mz := (float(a["z"]) + float(b["z"])) * 0.5
	var my := terrain_ref.get_terrain_height(mx, mz)
	var ang := atan2(float(b["x"]) - float(a["x"]), float(b["z"]) - float(a["z"]))

	if edge["surface"] == "dirt":
		_dirt_edge_counter += 1
		if _dirt_edge_counter % 4 != 1:
			return
		var rcol_key := String(edge.get("route_color", ""))
		var blaze_col: Color = KST_COLORS.get(rcol_key, GRADE_COLORS.get(edge["grade"], KST_COLORS["red"]))
		var side_sign := 1.0 if ((_dirt_edge_counter / 4) % 2 == 0) else -1.0
		var px := mx + cos(ang) * 1.85 * side_sign
		var pz := mz - sin(ang) * 1.85 * side_sign
		var py := terrain_ref.get_terrain_height(px, pz)
		if terrain_ref.is_water_at(px, pz):
			return
		var holder := Node3D.new()

		var white_mat := _get_paint_mat("white", Color(0.92, 0.91, 0.88))
		var col_mat := _get_paint_mat("col_" + (rcol_key if rcol_key != "" else String(edge["grade"])), blaze_col)

		if py > 32.0:
			# Alpine stone cairn ("muzik") above treeline with painted KST 3-stripe blaze
			var cairn := Node3D.new()
			cairn.position = Vector3(px, py, pz)
			cairn.rotation.y = fmod(px * 0.7 + pz * 0.4, TAU)
			var radii := [0.28, 0.21, 0.14]
			var ys := [0.14, 0.38, 0.56]
			for ci in range(3):
				var stone := MeshInstance3D.new()
				var sm := SphereMesh.new()
				sm.radius = radii[ci]
				sm.height = radii[ci] * 1.35
				sm.radial_segments = 8
				sm.rings = 4
				stone.mesh = sm
				stone.material_override = _get_rock_mat()
				stone.position = Vector3(0.0, ys[ci], 0.0)
				stone.scale = Vector3(1.18, 0.76, 1.02)
				cairn.add_child(stone)
			for zi in [-1.0, 1.0]:
				var plate := Node3D.new()
				plate.position = Vector3(0.0, 0.17, zi * 0.25)
				for bi in range(3):
					var stripe := MeshInstance3D.new()
					var bxm := BoxMesh.new()
					bxm.size = Vector3(0.14, 0.036, 0.025)
					stripe.mesh = bxm
					stripe.material_override = col_mat if bi == 1 else white_mat
					stripe.position = Vector3(0.0, (bi - 1) * 0.038, 0.0)
					plate.add_child(stripe)
				cairn.add_child(plate)
			holder.add_child(cairn)
		else:
			# Weathered square-hewn wooden KST trail post with matte 3-band blaze
			var post_piv := Node3D.new()
			post_piv.position = Vector3(px, py, pz)
			post_piv.rotation = Vector3(sin(px * 0.5) * 0.035, ang, cos(pz * 0.5) * 0.035)
			var post := MeshInstance3D.new()
			var pm := BoxMesh.new()
			pm.size = Vector3(0.11, 1.25, 0.11)
			post.mesh = pm
			post.material_override = _get_wood_mat()
			post.position = Vector3(0.0, 0.56, 0.0)
			post_piv.add_child(post)

			var cap := MeshInstance3D.new()
			var cm := BoxMesh.new()
			cm.size = Vector3(0.13, 0.04, 0.13)
			cap.mesh = cm
			cap.material_override = _get_wood_mat()
			cap.position = Vector3(0.0, 1.19, 0.0)
			cap.rotation.x = 0.22
			post_piv.add_child(cap)

			for bi in range(3):
				var band := MeshInstance3D.new()
				var bm := BoxMesh.new()
				bm.size = Vector3(0.122, 0.052, 0.122)
				band.mesh = bm
				band.material_override = col_mat if bi == 1 else white_mat
				band.position = Vector3(0.0, 0.88 + float(bi - 1) * 0.054, 0.0)
				post_piv.add_child(band)
			holder.add_child(post_piv)

		_apply_prop_cull(holder, 95.0, false)
		edge_props[edge["id"]] = holder
		add_child(holder)
		return

	if terrain_ref != null and terrain_ref.map_mode == "velicka":
		return
	var holder := Node3D.new()
	if true:
		var dash := MeshInstance3D.new()
		var dm := BoxMesh.new()
		dm.size = Vector3(0.24, 0.08, maxf(1.5, float(edge["length"]) * 0.55))
		dash.mesh = dm
		var ymat := StandardMaterial3D.new()
		ymat.albedo_color = Color(0.98, 0.80, 0.15)
		dash.material_override = ymat
		dash.position = Vector3(mx, my + 0.06, mz)
		dash.rotation.y = ang
		holder.add_child(dash)

		if edges.size() % 2 == 0:
			var sx := mx + cos(ang) * 2.6
			var sz := mz - sin(ang) * 2.6
			var sy := terrain_ref.get_terrain_height(sx, sz)
			var pole := MeshInstance3D.new()
			var pm := CylinderMesh.new()
			pm.top_radius = 0.08
			pm.bottom_radius = 0.12
			pm.height = 4.0
			pole.mesh = pm
			pole.position = Vector3(sx, sy + 2.0, sz)
			holder.add_child(pole)

			var bulb := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.28
			sm.height = 0.56
			bulb.mesh = sm
			var lmat := StandardMaterial3D.new()
			lmat.albedo_color = Color(1.0, 0.94, 0.55)
			lmat.emission_enabled = true
			lmat.emission = Color(1.0, 0.78, 0.22)
			lmat.emission_energy_multiplier = 0.4
			bulb.material_override = lmat
			bulb.position = Vector3(sx, sy + 4.05, sz)
			holder.add_child(bulb)

			var omni := OmniLight3D.new()
			omni.light_color = Color(1.0, 0.82, 0.45)
			omni.omni_range = 16.0
			omni.light_energy = 0.0
			omni.position = bulb.position
			holder.add_child(omni)
			night_lamps.append({"mat": lmat, "light": omni})

	edge_props[edge["id"]] = holder
	add_child(holder)

func add_signpost(x: float, z: float, yaw: float, arrows: Array) -> void:
	var y := terrain_ref.get_terrain_height(x, z)
	var root := Node3D.new()
	root.position = Vector3(x, y, z)
	root.rotation.y = yaw

	var post := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(0.14, 2.55, 0.14)
	post.mesh = pm
	post.material_override = _get_wood_mat()
	post.position = Vector3(0.0, 1.24, 0.0)
	root.add_child(post)

	# Pitched wooden rain-cap roof ("strieska")
	for side in [-1.0, 1.0]:
		var rf := MeshInstance3D.new()
		var rm := BoxMesh.new()
		rm.size = Vector3(0.32, 0.035, 0.42)
		rf.mesh = rm
		rf.material_override = _get_wood_mat()
		rf.position = Vector3(side * 0.11, 2.56, 0.0)
		rf.rotation.z = -side * 0.44
		root.add_child(rf)

	var white_mat := _get_paint_mat("white", Color(0.92, 0.91, 0.88))
	for ai in range(arrows.size()):
		var arr: Dictionary = arrows[ai]
		var rcol_key := String(arr.get("color", "red"))
		var acol: Color = KST_COLORS.get(rcol_key, KST_COLORS["red"])
		var col_mat := _get_paint_mat("col_" + rcol_key, acol)

		var arm := Node3D.new()
		arm.position = Vector3(0.0, 2.24 - float(ai) * 0.23, 0.0)
		var world_ry := 0.0
		if arr.has("target"):
			var tgt: Vector2 = arr["target"]
			world_ry = atan2(-(tgt.y - z), tgt.x - x) - yaw
		else:
			world_ry = float(arr.get("dir_yaw", 0.0)) - yaw
		arm.rotation.y = world_ry

		var collar := MeshInstance3D.new()
		var cm := BoxMesh.new()
		cm.size = Vector3(0.17, 0.06, 0.17)
		collar.mesh = cm
		collar.material_override = _get_iron_mat()
		arm.add_child(collar)

		var plank := MeshInstance3D.new()
		var plm := BoxMesh.new()
		plm.size = Vector3(0.96, 0.16, 0.034)
		plank.mesh = plm
		plank.material_override = _get_plank_mat()
		plank.position = Vector3(0.52, 0.0, 0.0)
		arm.add_child(plank)

		var tip := MeshInstance3D.new()
		var tm := PrismMesh.new()
		tm.size = Vector3(0.16, 0.14, 0.034)
		tip.mesh = tm
		tip.material_override = _get_plank_mat()
		tip.rotation.z = -PI * 0.5
		tip.position = Vector3(1.07, 0.0, 0.0)
		arm.add_child(tip)

		var kst_sq := MeshInstance3D.new()
		var km := BoxMesh.new()
		km.size = Vector3(0.12, 0.135, 0.040)
		kst_sq.mesh = km
		kst_sq.material_override = col_mat
		kst_sq.position = Vector3(0.90, 0.0, 0.0)
		arm.add_child(kst_sq)

		var border_sq := MeshInstance3D.new()
		var bqm := BoxMesh.new()
		bqm.size = Vector3(0.145, 0.155, 0.037)
		border_sq.mesh = bqm
		border_sq.material_override = white_mat
		border_sq.position = Vector3(0.90, 0.0, 0.0)
		arm.add_child(border_sq)

		var txt := String(arr.get("text", "Trail"))
		for side in [-1.0, 1.0]:
			var lbl := Label3D.new()
			lbl.text = txt
			lbl.font_size = 34
			lbl.pixel_size = 0.0029
			lbl.modulate = Color(0.97, 0.94, 0.86)
			lbl.outline_size = 4
			lbl.outline_modulate = Color(0.14, 0.09, 0.05)
			lbl.shaded = false
			lbl.position = Vector3(0.45, 0.0, side * 0.022)
			if side < 0.0:
				lbl.rotation.y = PI
			arm.add_child(lbl)

		root.add_child(arm)

	_apply_prop_cull(root, 140.0, false)
	post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(root)
	custom_props.append(root)
	signpost_count += 1

func _apply_prop_cull(node: Node, vis_end: float, allow_shadow: bool) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		gi.visibility_range_end = vis_end
		gi.visibility_range_end_margin = 8.0
		gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if not allow_shadow:
			gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for ch in node.get_children():
		_apply_prop_cull(ch, vis_end, allow_shadow)

func add_split_rail_fence(p1: Vector2, p2: Vector2) -> void:
	var dist := p1.distance_to(p2)
	if dist < 1.5:
		return
	var bays := maxi(1, int(round(dist / 3.0)))
	var pts: Array[Vector3] = []
	for i in range(bays + 1):
		var p := p1.lerp(p2, float(i) / float(bays))
		var y := terrain_ref.get_terrain_height(p.x, p.y)
		pts.append(Vector3(p.x, y, p.y))

	var holder := Node3D.new()
	var wmat := _get_wood_mat()
	for i in range(pts.size()):
		var p := pts[i]
		var post := MeshInstance3D.new()
		var pm := CylinderMesh.new()
		pm.top_radius = 0.058
		pm.bottom_radius = 0.072
		pm.height = 1.12
		pm.radial_segments = 7
		post.mesh = pm
		post.material_override = wmat
		post.position = p + Vector3(0.0, 0.50, 0.0)
		post.rotation = Vector3(sin(p.x * 0.3) * 0.03, 0.0, cos(p.z * 0.3) * 0.03)
		holder.add_child(post)

		if i < pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var mid := (a + b) * 0.5
			var seg_len := a.distance_to(b) + 0.08
			var seg_dir := (b - a).normalized()
			for ry in [0.44, 0.84]:
				var rail := MeshInstance3D.new()
				var rm := BoxMesh.new()
				rm.size = Vector3(0.07, 0.09, seg_len)
				rail.mesh = rm
				rail.material_override = wmat
				rail.transform = Transform3D(Basis.looking_at(seg_dir, Vector3.UP), mid + Vector3(0.0, ry, 0.0))
				holder.add_child(rail)

	_apply_prop_cull(holder, 135.0, false)
	add_child(holder)
	custom_props.append(holder)

func add_alpine_cairn(x: float, z: float) -> void:
	if terrain_ref == null:
		return
	var gy := terrain_ref.get_terrain_height(x, z)
	var rmat := _get_rock_mat()
	var holder := Node3D.new()
	holder.position = Vector3(x, gy - 0.04, z)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(absf(x * 73.1 + z * 191.7)) + 901
	var cur_y := 0.0
	var stones := [
		Vector3(0.42, 0.16, 0.36),
		Vector3(0.32, 0.14, 0.28),
		Vector3(0.24, 0.12, 0.21),
		Vector3(0.17, 0.10, 0.15),
		Vector3(0.11, 0.08, 0.10)
	]
	for si in range(stones.size()):
		var sz: Vector3 = stones[si]
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = sz.x * 0.42
		cm.bottom_radius = sz.x * 0.54
		cm.height = sz.y
		cm.radial_segments = 7
		mi.mesh = cm
		mi.material_override = rmat
		mi.position = Vector3(rng.randf_range(-0.02, 0.02), cur_y + sz.y * 0.5, rng.randf_range(-0.02, 0.02))
		mi.rotation = Vector3(rng.randf_range(-0.07, 0.07), rng.randf_range(0.0, TAU), rng.randf_range(-0.07, 0.07))
		mi.scale = Vector3(1.0, 1.0, sz.z / maxf(0.01, sz.x))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		holder.add_child(mi)
		cur_y += sz.y * 0.88
	_apply_prop_cull(holder, 110.0, false)
	add_child(holder)
	custom_props.append(holder)

func get_nearest_route_info(x: float, z: float, max_dist: float = 8.0) -> Dictionary:
	if _node_by_id.size() != nodes.size():
		_rebuild_node_map()
	var best_d := max_dist
	var best := {}
	var p := Vector2(x, z)
	for e in edges:
		var rname := String(e.get("route_name", ""))
		if rname == "":
			continue
		if not _node_by_id.has(e["a"]) or not _node_by_id.has(e["b"]):
			continue
		var a: Dictionary = _node_by_id[e["a"]]
		var b: Dictionary = _node_by_id[e["b"]]
		var va := Vector2(float(a["x"]), float(a["z"]))
		var vb := Vector2(float(b["x"]), float(b["z"]))
		var ab := vb - va
		var l2 := ab.length_squared()
		var t := clampf((p - va).dot(ab) / l2, 0.0, 1.0) if l2 > 0.001 else 0.0
		var d := p.distance_to(va + ab * t)
		if d < best_d:
			best_d = d
			best = {"name": rname, "color": String(e.get("route_color", ""))}
	return best

func demolish_near(x: float, z: float, radius: float = 8.5) -> bool:
	_rebuild_node_map()
	var p := Vector2(x, z)
	var removed := false
	var kept: Array[Dictionary] = []
	for e in edges:
		if not _node_by_id.has(e["a"]) or not _node_by_id.has(e["b"]):
			continue
		if bool(e.get("on_bridge", false)):
			kept.append(e)
			continue
		var a: Dictionary = _node_by_id[e["a"]]
		var b: Dictionary = _node_by_id[e["b"]]
		var va := Vector2(float(a["x"]), float(a["z"]))
		var vb := Vector2(float(b["x"]), float(b["z"]))
		var ab := vb - va
		var l2 := ab.length_squared()
		var t := clampf((p - va).dot(ab) / l2, 0.0, 1.0) if l2 > 0.001 else 0.0
		var d := p.distance_to(va + ab * t)
		if d <= radius:
			if edge_props.has(e["id"]):
				(edge_props[e["id"]] as Node).queue_free()
				edge_props.erase(e["id"])
			nature_ref.restore_nature_for_reason(e["id"])
			removed = true
		else:
			kept.append(e)

	if not removed:
		return false
	edges = kept
	# Prune freed streetlight references
	night_lamps = night_lamps.filter(func(item): return is_instance_valid(item.get("light")))

	var used := {}
	for e in edges:
		used[e["a"]] = true
		used[e["b"]] = true
	nodes = nodes.filter(func(n): return used.has(n["id"]))
	_rebuild_node_map()

	terrain_ref.begin_batch_edit()
	terrain_ref.clear_player_surfaces()
	for e in edges:
		if bool(e.get("on_bridge", false)):
			continue
		if not _node_by_id.has(e["a"]) or not _node_by_id.has(e["b"]):
			continue
		var a: Dictionary = _node_by_id[e["a"]]
		var b: Dictionary = _node_by_id[e["b"]]
		var mx := (float(a["x"]) + float(b["x"])) * 0.5
		var mz := (float(a["z"]) + float(b["z"])) * 0.5
		if buildings_ref != null and buildings_ref.is_on_bridge(mx, mz):
			continue
		if ferrata_ref != null and ferrata_ref.is_on_boardwalk(mx, mz):
			continue
		var rad := 2.4 if e["surface"] == "dirt" else 3.6
		var is_dirt := String(e["surface"]) == "dirt"
		for i in range(6):
			var t := float(i) / 5.0
			var sx := lerpf(float(a["x"]), float(b["x"]), t)
			var sz := lerpf(float(a["z"]), float(b["z"]), t)
			var sy := lerpf(float(a["y"]), float(b["y"]), t)
			terrain_ref.paint_surface(sx, sz, rad, 2 if is_dirt else 3, sy, 0.46 if is_dirt else 1.0)
	if buildings_ref != null and buildings_ref.has_method("reapply_terrain_pads"):
		buildings_ref.reapply_terrain_pads()
	terrain_ref.end_batch_edit()
	return true

func _has_graph_cycle() -> bool:
	var adj := {}
	for n in nodes:
		adj[n["id"]] = []
	for e in edges:
		if adj.has(e["a"]) and adj.has(e["b"]):
			(adj[e["a"]] as Array).append(e["b"])
			(adj[e["b"]] as Array).append(e["a"])
	var visited := {}
	for start_id in adj.keys():
		if visited.has(start_id):
			continue
		var stack: Array = [[start_id, ""]]
		while not stack.is_empty():
			var item: Array = stack.pop_back()
			var cur = item[0]
			var parent = item[1]
			if visited.has(cur):
				return true
			visited[cur] = true
			for nb in adj[cur]:
				if nb != parent:
					if visited.has(nb):
						return true
					stack.append([nb, cur])
	return false

func get_stats() -> Dictionary:
	var trail_m := 0.0
	var road_m := 0.0
	var high_m := 0.0
	if _node_by_id.size() != nodes.size():
		_rebuild_node_map()
	for e in edges:
		if e["surface"] == "dirt":
			trail_m += float(e["length"])
			if _node_by_id.has(e["a"]) and _node_by_id.has(e["b"]):
				if float(_node_by_id[e["a"]]["y"]) > 30.0 or float(_node_by_id[e["b"]]["y"]) > 30.0:
					high_m += float(e["length"])
		else:
			road_m += float(e["length"])
	return {
		"trail_meters": int(round(trail_m)),
		"road_meters": int(round(road_m)),
		"high_meters": int(round(high_m)),
		"has_loop": edges.size() >= 3 and _has_graph_cycle()
	}

func update_atmosphere(is_night: bool) -> void:
	for item in night_lamps:
		if is_instance_valid(item["light"]):
			(item["mat"] as StandardMaterial3D).emission_energy_multiplier = 2.4 if is_night else 0.25
			(item["light"] as OmniLight3D).light_energy = 2.6 if is_night else 0.0

func set_day0_peek(enabled: bool) -> void:
	day0_peek = enabled
	visible = not enabled

func clear_all() -> void:
	for p in edge_props.values():
		(p as Node).queue_free()
	edge_props.clear()
	for cp in custom_props:
		if is_instance_valid(cp):
			cp.queue_free()
	custom_props.clear()
	signpost_count = 0
	_dirt_edge_counter = 0
	night_lamps.clear()
	nodes.clear()
	edges.clear()
	_node_by_id.clear()

func export_data() -> Dictionary:
	return {"nodes": nodes.duplicate(true), "edges": edges.duplicate(true)}

func import_data(n_list: Array, e_list: Array) -> void:
	clear_all()
	for n in n_list:
		if n is Dictionary:
			nodes.append((n as Dictionary).duplicate())
	for e in e_list:
		if e is Dictionary:
			edges.append((e as Dictionary).duplicate())
	_rebuild_node_map()
	for e in edges:
		if _node_by_id.has(e["a"]) and _node_by_id.has(e["b"]):
			_apply_edge_to_world(e, _node_by_id[e["a"]], _node_by_id[e["b"]])
	next_id = maxi(next_id, maxi(_parse_max_id_suffix(nodes), _parse_max_id_suffix(edges)) + 1)
