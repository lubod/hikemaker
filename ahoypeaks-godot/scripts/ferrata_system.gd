class_name FerrataSystem
extends Node3D

const DECK_CELL := 32.0
const RAIL_STEP_OVER := 0.6 # who comes down from a bank this high above the deck steps over the railing
const RAIL_START := 1.0 # the railings of a real footbridge begin a step behind its end
const DECK_LABELS := {"planks": "Drevená lávka", "steps": "Stúpačky", "suspension": "Visutá lávka", "road": "Most"}

var terrain_ref: TerrainSystem = null
var nature_ref: NatureSystem = null

var ferratas: Array[Dictionary] = []
var boardwalks: Array[Dictionary] = []
var _ferrata_by_id := {}
var _deck_cells := {} # square of DECK_CELL metres -> Array of boardwalks that reach into it

var _steel_mat: StandardMaterial3D = null
var _cable_mat: StandardMaterial3D = null
var _timber_mat: StandardMaterial3D = null
var _dark_timber_mat: StandardMaterial3D = null
var _sign_post_mat: StandardMaterial3D = null
var _day0_peek := false

func setup(terrain: TerrainSystem, nature: NatureSystem = null) -> void:
	terrain_ref = terrain
	nature_ref = nature
	_init_materials()

func _init_materials() -> void:
	_steel_mat = StandardMaterial3D.new()
	_steel_mat.albedo_color = Color(0.56, 0.59, 0.63)
	_steel_mat.metallic = 0.88
	_steel_mat.roughness = 0.34

	_cable_mat = StandardMaterial3D.new()
	_cable_mat.albedo_color = Color(0.36, 0.39, 0.43)
	_cable_mat.metallic = 0.92
	_cable_mat.roughness = 0.42

	_sign_post_mat = StandardMaterial3D.new()
	_sign_post_mat.albedo_color = Color(0.24, 0.26, 0.29)
	_sign_post_mat.metallic = 0.72
	_sign_post_mat.roughness = 0.46

	_timber_mat = StandardMaterial3D.new()
	_timber_mat.albedo_color = Color(0.54, 0.42, 0.30)
	_timber_mat.roughness = 0.86
	_timber_mat.uv1_triplanar = true
	_timber_mat.uv1_scale = Vector3(0.45, 0.45, 0.45)
	if ResourceLoader.exists("res://assets/textures/wood_planks_albedo.png"):
		_timber_mat.albedo_texture = load("res://assets/textures/wood_planks_albedo.png")
		_timber_mat.albedo_color = Color(0.86, 0.80, 0.72)
	if ResourceLoader.exists("res://assets/textures/wood_planks_normal.png"):
		_timber_mat.normal_enabled = true
		_timber_mat.normal_texture = load("res://assets/textures/wood_planks_normal.png")
		_timber_mat.normal_scale = 0.85
	if ResourceLoader.exists("res://assets/textures/wood_planks_orm.png"):
		_timber_mat.roughness_texture = load("res://assets/textures/wood_planks_orm.png")
		_timber_mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		_timber_mat.ao_enabled = true
		_timber_mat.ao_texture = load("res://assets/textures/wood_planks_orm.png")
		_timber_mat.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED

	_dark_timber_mat = _timber_mat.duplicate() as StandardMaterial3D
	_dark_timber_mat.albedo_color = Color(0.58, 0.50, 0.42)
	_dark_timber_mat.roughness = 0.90

func set_day0_peek(enabled: bool) -> void:
	_day0_peek = enabled
	visible = not enabled
	for bw in boardwalks:
		var sb := bw.get("col_body") as StaticBody3D
		if sb != null:
			sb.collision_layer = 0 if enabled else 1

func clear_all() -> void:
	for f in ferratas:
		var n := f.get("node") as Node
		if is_instance_valid(n):
			n.queue_free()
	ferratas.clear()
	_ferrata_by_id.clear()
	for bw in boardwalks:
		var n := bw.get("node") as Node
		if is_instance_valid(n):
			n.queue_free()
	boardwalks.clear()
	_deck_cells.clear()

func _safe_looking_at(dir: Vector3) -> Basis:
	var d := dir.normalized() if dir.length_squared() > 0.00001 else Vector3.FORWARD
	var ref_up := Vector3.RIGHT if absf(d.y) > 0.94 else Vector3.UP
	return Basis.looking_at(d, ref_up)

func _append_box(st: SurfaceTool, center: Vector3, basis: Basis, size: Vector3) -> void:
	var hx := size.x * 0.5
	var hy := size.y * 0.5
	var hz := size.z * 0.5
	var c := [
		center + basis * Vector3(-hx, -hy, -hz),
		center + basis * Vector3(hx, -hy, -hz),
		center + basis * Vector3(hx, hy, -hz),
		center + basis * Vector3(-hx, hy, -hz),
		center + basis * Vector3(-hx, -hy, hz),
		center + basis * Vector3(hx, -hy, hz),
		center + basis * Vector3(hx, hy, hz),
		center + basis * Vector3(-hx, hy, hz)
	]
	var faces := [
		[0, 1, 2, 3, Vector3(0, 0, -1)],
		[5, 4, 7, 6, Vector3(0, 0, 1)],
		[4, 0, 3, 7, Vector3(-1, 0, 0)],
		[1, 5, 6, 2, Vector3(1, 0, 0)],
		[3, 2, 6, 7, Vector3(0, 1, 0)],
		[4, 5, 1, 0, Vector3(0, -1, 0)]
	]
	for f in faces:
		var n: Vector3 = (basis * (f[4] as Vector3)).normalized()
		var p0: Vector3 = c[f[0]]
		var p1: Vector3 = c[f[1]]
		var p2: Vector3 = c[f[2]]
		var p3: Vector3 = c[f[3]]
		st.set_normal(n)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(p0)
		st.set_normal(n)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(p1)
		st.set_normal(n)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(p2)

		st.set_normal(n)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(p0)
		st.set_normal(n)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(p2)
		st.set_normal(n)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(p3)

func _append_beam(st: SurfaceTool, a: Vector3, b: Vector3, thick_x: float, thick_y: float) -> void:
	var seg := b - a
	var length := seg.length()
	if length < 0.01:
		return
	var basis := _safe_looking_at(seg / length)
	_append_box(st, (a + b) * 0.5, basis, Vector3(thick_x, thick_y, length))

func _make_ferrata_sign_texture(grade: String, title: String) -> ImageTexture:
	var w := 256
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var bg := Color(0.95, 0.78, 0.14)
	var border := Color(0.14, 0.14, 0.16)
	var stripe := Color(0.80, 0.14, 0.12)
	if grade.begins_with("B"):
		stripe = Color(0.16, 0.44, 0.78)
	elif grade.begins_with("C"):
		stripe = Color(0.84, 0.24, 0.10)
	img.fill(bg)
	for y in range(h):
		for x in range(w):
			if x < 6 or x >= w - 6 or y < 6 or y >= h - 6:
				img.set_pixel(x, y, border)
			elif y >= 6 and y < 40:
				img.set_pixel(x, y, stripe)
			elif y >= 86 and y < h - 6:
				img.set_pixel(x, y, Color(0.96, 0.96, 0.95))
	# Draw minimal crisp diagonal hazard bars in top corners for unmistakable alpine look
	for y in range(8, 38):
		for x in range(8, 44):
			if ((x + y) / 8) % 2 == 0:
				img.set_pixel(x, y, Color(0.98, 0.92, 0.30))
		for x in range(w - 44, w - 8):
			if ((x - y + 64) / 8) % 2 == 0:
				img.set_pixel(x, y, Color(0.98, 0.92, 0.30))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	return tex

func _spawn_ferrata_sign(parent: Node3D, pos: Vector3, face_dir: Vector3, grade: String, title: String) -> void:
	var post_h := 1.65
	var n2 := Vector3(face_dir.x, 0.0, face_dir.z)
	if n2.length_squared() < 0.001:
		n2 = Vector3.BACK
	else:
		n2 = n2.normalized()
	var yaw := atan2(n2.x, n2.z)
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = yaw

	var post := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.042
	pm.bottom_radius = 0.050
	pm.height = post_h + 0.35
	post.mesh = pm
	post.material_override = _sign_post_mat
	post.position = Vector3(0.0, post_h * 0.5 - 0.15, 0.0)
	root.add_child(post)

	var board := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.76, 0.40, 0.035)
	board.mesh = bm
	var smat := StandardMaterial3D.new()
	smat.albedo_texture = _make_ferrata_sign_texture(grade, title)
	smat.roughness = 0.48
	smat.metallic = 0.18
	board.material_override = smat
	board.position = Vector3(0.0, post_h - 0.18, 0.03)
	root.add_child(board)

	var lbl_top := Label3D.new()
	lbl_top.text = "VIA FERRATA"
	lbl_top.font_size = 24
	lbl_top.pixel_size = 0.0028
	lbl_top.modulate = Color(1.0, 1.0, 1.0)
	lbl_top.outline_size = 4
	lbl_top.outline_modulate = Color(0.1, 0.1, 0.1)
	lbl_top.position = Vector3(0.0, post_h - 0.08, 0.055)
	root.add_child(lbl_top)

	var lbl_mid := Label3D.new()
	lbl_mid.text = "OBTIAŽNOSŤ  %s" % grade
	lbl_mid.font_size = 28
	lbl_mid.pixel_size = 0.0028
	lbl_mid.modulate = Color(0.10, 0.10, 0.12)
	lbl_mid.outline_size = 0
	lbl_mid.position = Vector3(0.0, post_h - 0.21, 0.055)
	root.add_child(lbl_mid)

	var lbl_bot := Label3D.new()
	lbl_bot.text = title
	lbl_bot.font_size = 18
	lbl_bot.pixel_size = 0.0026
	lbl_bot.modulate = Color(0.12, 0.14, 0.18)
	lbl_bot.outline_size = 0
	lbl_bot.position = Vector3(0.0, post_h - 0.32, 0.055)
	root.add_child(lbl_bot)

	parent.add_child(root)

func _spawn_summit_cross(parent: Node3D, pos: Vector3) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_append_beam(st, Vector3(0.0, -0.45, 0.0), Vector3(0.0, 3.2, 0.0), 0.14, 0.14)
	_append_beam(st, Vector3(-1.05, 2.35, 0.0), Vector3(1.05, 2.35, 0.0), 0.12, 0.12)
	_append_box(st, Vector3(0.0, -0.1, 0.0), Basis.IDENTITY, Vector3(0.62, 0.38, 0.62))
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _steel_mat
	mi.position = pos
	parent.add_child(mi)

func _sample_ground_normal(x: float, z: float, fallback_dir: Vector3) -> Vector3:
	if terrain_ref == null:
		return fallback_dir
	var n := terrain_ref.get_terrain_normal(x, z)
	if n.length_squared() < 0.01:
		return fallback_dir
	n = n.normalized()
	# Ensure rock normal tilts outward noticeably on ledges so rungs always protrude cleanly
	if n.y > 0.86:
		var flat_f := Vector3(fallback_dir.x, 0.0, fallback_dir.z)
		if flat_f.length_squared() > 0.01:
			n = (flat_f.normalized() * 0.62 + Vector3.UP * 0.78).normalized()
	return n

func add_ferrata_route(spec: Dictionary) -> Dictionary:
	if terrain_ref == null:
		return {}
	var id := String(spec.get("id", "ferrata_%d" % ferratas.size()))
	var title := String(spec.get("name", "Via Ferrata"))
	var grade := String(spec.get("grade", "B/C"))
	var style := String(spec.get("style", "rungs"))
	var raw_pts: Array = spec.get("points", [])
	var summit_cross := bool(spec.get("summit_cross", false))
	var straight := bool(spec.get("straight", false)) # a ladder that leans over the hollows of the rock
	if raw_pts.size() < 2:
		return {}

	# Densify polyline along 3D terrain surface (ds ~ 0.50m)
	var raw_3d: Array[Vector3] = []
	for i in range(raw_pts.size() - 1):
		var a2: Vector2 = raw_pts[i]
		var b2: Vector2 = raw_pts[i + 1]
		var ha := terrain_ref.get_terrain_height(a2.x, a2.y)
		var hb := terrain_ref.get_terrain_height(b2.x, b2.y)
		var d3 := Vector3(b2.x - a2.x, hb - ha, b2.y - a2.y).length()
		var sub := maxi(2, int(ceil(d3 / 0.55)))
		for k in range(sub):
			if i > 0 and k == 0:
				continue
			var t := float(k) / float(sub)
			var px := lerpf(a2.x, b2.x, t)
			var pz := lerpf(a2.y, b2.y, t)
			var py := terrain_ref.get_terrain_height(px, pz)
			raw_3d.append(Vector3(px, py, pz))
	var last2: Vector2 = raw_pts[raw_pts.size() - 1]
	raw_3d.append(Vector3(last2.x, terrain_ref.get_terrain_height(last2.x, last2.y), last2.y))

	if raw_3d.size() < 2:
		return {}
	if straight:
		raw_3d = _taut(raw_3d)

	# Clear obstructing trees & boulders tightly along the climbing line
	if nature_ref != null:
		for i in range(0, raw_3d.size(), 3):
			nature_ref.clear_nature_in_radius(raw_3d[i].x, raw_3d[i].z, 2.4, "ferrata_" + id)

	# Build arc-length parameterized samples with smoothed rock normals
	var samples: Array[Dictionary] = []
	var s_acc := 0.0
	var raw_normals: Array[Vector3] = []
	for i in range(raw_3d.size()):
		var prev_p := raw_3d[maxi(0, i - 1)]
		var next_p := raw_3d[mini(raw_3d.size() - 1, i + 1)]
		var tang := (next_p - prev_p)
		tang = Vector3.UP if tang.length_squared() < 0.0001 else tang.normalized()
		var back_guess := Vector3(-tang.x, 0.25, -tang.z).normalized()
		if back_guess.length_squared() < 0.01:
			back_guess = Vector3.BACK
		var n := _sample_ground_normal(raw_3d[i].x, raw_3d[i].z, back_guess)
		raw_normals.append(n)

	for i in range(raw_3d.size()):
		var p := raw_3d[i]
		if i > 0:
			s_acc += p.distance_to(raw_3d[i - 1])
		var prev_p := raw_3d[maxi(0, i - 1)]
		var next_p := raw_3d[mini(raw_3d.size() - 1, i + 1)]
		var tang := next_p - prev_p
		tang = Vector3.UP if tang.length_squared() < 0.0001 else tang.normalized()
		var sn := Vector3.ZERO
		for j in range(maxi(0, i - 2), mini(raw_3d.size(), i + 3)):
			sn += raw_normals[j]
		sn = Vector3.BACK if sn.length_squared() < 0.001 else sn.normalized()
		if straight:
			var level := Vector2(tang.x, tang.z).length()
			sn = Vector3(-tang.x / maxf(0.01, level) * tang.y, level, -tang.z / maxf(0.01, level) * tang.y).normalized()
		var side := Vector3.UP.cross(sn) if absf(tang.y) < 0.45 else tang.cross(sn)
		if side.length_squared() < 0.001:
			side = Vector3(-sn.z, 0.0, sn.x).normalized()
		else:
			side = side.normalized()
		# Keep cable consistently to the climber's right (~0.26m) and 0.28m off rock
		var cable_p := p + sn * 0.28 + side * 0.26
		samples.append({
			"pos": p,
			"normal": sn,
			"tangent": tang,
			"side": side,
			"s": s_acc,
			"cable_pos": cable_p
		})

	var total_len := s_acc
	var holder := Node3D.new()
	holder.name = "Ferrata_" + id
	var st_steel := SurfaceTool.new()
	st_steel.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_cable := SurfaceTool.new()
	st_cable.begin(Mesh.PRIMITIVE_TRIANGLES)

	var rungs: Array[Dictionary] = []
	var rung_step := 0.38 if style == "ladder" else (0.58 if style == "traverse" else 0.46)
	var next_rung_s := 0.28
	var rung_idx := 0
	var prev_rail_l := Vector3.ZERO
	var prev_rail_r := Vector3.ZERO
	var has_prev_rail := false

	for i in range(samples.size()):
		var sm: Dictionary = samples[i]
		var s_val := float(sm["s"])
		if s_val < next_rung_s and i < samples.size() - 1:
			continue
		next_rung_s = s_val + rung_step
		var p: Vector3 = sm["pos"]
		var n: Vector3 = sm["normal"]
		var side: Vector3 = sm["side"]
		var tang: Vector3 = sm["tangent"]

		var half_w := 0.21 if style == "ladder" else (0.28 if style == "traverse" else 0.19)
		var out_d := 0.22 if style == "ladder" else 0.18
		var lat_off := 0.0
		if style == "rungs":
			lat_off = 0.09 if (rung_idx % 2 == 0) else -0.09
		var center_out := p + n * out_d + side * lat_off
		var left_out := center_out - side * half_w
		var right_out := center_out + side * half_w
		var left_in := left_out - n * (out_d + 0.32)
		var right_in := right_out - n * (out_d + 0.32)

		# Forged steel U-rung crossbar + two legs bolted deep into rock
		_append_beam(st_steel, left_out, right_out, 0.032, 0.032)
		if not straight or rung_idx % 7 == 1:
			_append_beam(st_steel, left_in, left_out, 0.028, 0.028)
			_append_beam(st_steel, right_in, right_out, 0.028, 0.028)

		# Ladder side rails spanning continuously between iron rungs
		if style == "ladder":
			if has_prev_rail:
				_append_beam(st_steel, prev_rail_l, left_out, 0.042, 0.032)
				_append_beam(st_steel, prev_rail_r, right_out, 0.042, 0.032)
			prev_rail_l = left_out
			prev_rail_r = right_out
			has_prev_rail = true

		# Secondary side grip staple on exposed traverse routes
		if style == "traverse" and (rung_idx % 2 == 0):
			var grip_a := p + n * 0.19 + side * 0.30 + tang * 0.16
			var grip_b := p + n * 0.19 + side * 0.30 - tang * 0.16
			_append_beam(st_steel, grip_a, grip_b, 0.028, 0.028)
			_append_beam(st_steel, grip_a - n * 0.42, grip_a, 0.024, 0.024)
			_append_beam(st_steel, grip_b - n * 0.42, grip_b, 0.024, 0.024)

		rungs.append({
			"s": s_val,
			"center": center_out,
			"left": center_out - side * (half_w * 0.65),
			"right": center_out + side * (half_w * 0.65),
			"normal": n
		})
		rung_idx += 1

	# Bolted piton anchors & tensioned braided steel safety cable
	var next_piton_s := 0.0
	var piton_pts: Array[Vector3] = []
	for i in range(samples.size()):
		var sm: Dictionary = samples[i]
		var s_val := float(sm["s"])
		if s_val >= next_piton_s or i == samples.size() - 1:
			var cp: Vector3 = sm["cable_pos"]
			var n: Vector3 = sm["normal"]
			var base_in := cp - n * 0.56
			_append_beam(st_steel, base_in, cp + n * 0.02, 0.038, 0.038)
			var plate_b := _safe_looking_at(n)
			_append_box(st_steel, cp - n * 0.25, plate_b, Vector3(0.11, 0.11, 0.024))
			_append_box(st_steel, cp, plate_b, Vector3(0.068, 0.068, 0.048))
			piton_pts.append(cp)
			next_piton_s = s_val + 3.0

	for i in range(piton_pts.size() - 1):
		var pa := piton_pts[i]
		var pb := piton_pts[i + 1]
		var sag_mid := (pa + pb) * 0.5 - Vector3(0.0, 0.028, 0.0)
		_append_beam(st_cable, pa, sag_mid, 0.026, 0.026)
		_append_beam(st_cable, sag_mid, pb, 0.026, 0.026)

	st_steel.generate_normals()
	var steel_mi := MeshInstance3D.new()
	steel_mi.mesh = st_steel.commit()
	steel_mi.material_override = _steel_mat
	steel_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	holder.add_child(steel_mi)

	st_cable.generate_normals()
	var cable_mi := MeshInstance3D.new()
	cable_mi.mesh = st_cable.commit()
	cable_mi.material_override = _cable_mat
	cable_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(cable_mi)

	# Bottom start signboard (offset slightly beside rungs so it never blocks climbing)
	var s0: Dictionary = samples[0]
	if bool(spec.get("sign", true)):
		var sign_pos: Vector3 = (s0["pos"] as Vector3) + (s0["side"] as Vector3) * 1.15 + (s0["normal"] as Vector3) * 0.45
		sign_pos.y = terrain_ref.get_terrain_height(sign_pos.x, sign_pos.z)
		_spawn_ferrata_sign(holder, sign_pos, s0["normal"] as Vector3, grade, title)

	if summit_cross:
		var slast: Dictionary = samples[samples.size() - 1]
		_spawn_summit_cross(holder, slast["pos"] as Vector3)

	if spec.has("view"):
		for part in [steel_mi, cable_mi]:
			part.visibility_range_end = float(spec["view"])
	add_child(holder)

	var box := AABB(samples[0]["pos"], Vector3.ZERO)
	for sm in samples:
		box = box.expand(sm["pos"])
	var route := {
		"box": box,
		"plain": not bool(spec.get("sign", true)),
		"id": id,
		"name": title,
		"grade": grade,
		"style": style,
		"samples": samples,
		"rungs": rungs,
		"total_len": total_len,
		"node": holder
	}
	ferratas.append(route)
	_ferrata_by_id[id] = route
	return route

func find_ferrata_near(feet_pos: Vector3, push_dir_2d: Vector2, max_dist: float = 2.4) -> Dictionary:
	if _day0_peek:
		return {"ok": false}
	var best_d := max_dist
	var best := {"ok": false}
	var pdir := push_dir_2d.normalized() if push_dir_2d.length_squared() > 0.001 else Vector2.ZERO
	for route in ferratas:
		if not (route["box"] as AABB).grow(best_d).has_point(feet_pos):
			continue
		var samples: Array = route["samples"]
		var total_len := float(route["total_len"])
		for i in range(samples.size()):
			var sm: Dictionary = samples[i]
			var sp: Vector3 = sm["pos"]
			var d := feet_pos.distance_to(sp)
			if d >= best_d:
				continue
			if pdir != Vector2.ZERO:
				var tang: Vector3 = sm["tangent"]
				var t2 := Vector2(tang.x, tang.z)
				var t2n := t2.normalized() if t2.length_squared() > 0.01 else Vector2.ZERO
				var n: Vector3 = sm["normal"]
				var n2 := Vector2(n.x, n.z)
				var align_n := pdir.dot(-n2.normalized()) if n2.length_squared() > 0.01 else 0.0
				var s_val := float(sm["s"])
				if s_val < 2.2:
					var into_start := pdir.dot(t2n) if t2n != Vector2.ZERO else align_n
					if into_start < 0.35 and align_n < 0.45:
						continue
				elif s_val > total_len - 2.2:
					var into_end := pdir.dot(-t2n) if t2n != Vector2.ZERO else align_n
					if into_end < 0.65:
						continue
				else:
					var align_t := absf(pdir.dot(t2n)) if t2n != Vector2.ZERO else 0.0
					if align_t < 0.25 and align_n < 0.25:
						continue
			best_d = d
			best = {
				"ok": true,
				"id": String(route["id"]),
				"name": String(route["name"]),
				"grade": String(route["grade"]),
				"style": String(route["style"]),
				"s": float(sm["s"]),
				"total_len": total_len,
				"pos": sp,
				"normal": sm["normal"],
				"tangent": sm["tangent"],
				"cable_pos": sm["cable_pos"],
				"dist": d
			}
	return best

# The line of a rope pulled tight over the points from below: it keeps the ends and never dips under a point
static func _taut(pts: Array[Vector3]) -> Array[Vector3]:
	var along := PackedFloat32Array([0.0])
	for i in range(1, pts.size()):
		along.append(along[i - 1] + Vector2(pts[i].x - pts[i - 1].x, pts[i].z - pts[i - 1].z).length())
	var knots: Array[int] = []
	for i in range(pts.size()):
		while knots.size() >= 2:
			var a := knots[-2]
			var b := knots[-1]
			if (pts[b].y - pts[a].y) * (along[i] - along[a]) > (pts[i].y - pts[a].y) * (along[b] - along[a]):
				break
			knots.pop_back()
		knots.append(i)
	var out: Array[Vector3] = []
	for k in range(knots.size() - 1):
		var a := knots[k]
		var b := knots[k + 1]
		for i in range(a, b):
			var t := (along[i] - along[a]) / maxf(0.001, along[b] - along[a])
			out.append(Vector3(pts[i].x, lerpf(pts[a].y, pts[b].y, t), pts[i].z))
	out.append(pts[-1])
	return out

func _find_nearest_rung(rungs: Array, target_s: float, side_key: String) -> Vector3:
	if rungs.is_empty():
		return Vector3.ZERO
	var lo := 0
	var hi := rungs.size() - 1
	while lo < hi:
		var mid := (lo + hi) / 2
		if float((rungs[mid] as Dictionary)["s"]) < target_s:
			lo = mid + 1
		else:
			hi = mid
	var idx := lo
	if idx > 0 and absf(float((rungs[idx - 1] as Dictionary)["s"]) - target_s) < absf(float((rungs[idx] as Dictionary)["s"]) - target_s):
		idx -= 1
	return (rungs[idx] as Dictionary)[side_key] as Vector3

func sample_ferrata_at(ferrata_id: String, s_in: float, climb_phase: float = 0.0) -> Dictionary:
	if not _ferrata_by_id.has(ferrata_id):
		return {"ok": false}
	var route: Dictionary = _ferrata_by_id[ferrata_id]
	var samples: Array = route["samples"]
	var rungs: Array = route["rungs"]
	var total_len := float(route["total_len"])
	var s := clampf(s_in, 0.0, total_len)

	# Binary search for segment containing s
	var lo := 0
	var hi := maxi(0, samples.size() - 2)
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if float((samples[mid] as Dictionary)["s"]) <= s:
			lo = mid
		else:
			hi = mid - 1
	var idx := lo
	var sa: Dictionary = samples[idx]
	var sb: Dictionary = samples[mini(samples.size() - 1, idx + 1)]
	var span := maxf(0.0001, float(sb["s"]) - float(sa["s"]))
	var t := clampf((s - float(sa["s"])) / span, 0.0, 1.0)

	var pos := (sa["pos"] as Vector3).lerp(sb["pos"] as Vector3, t)
	var n := (sa["normal"] as Vector3).lerp(sb["normal"] as Vector3, t).normalized()
	var tang := (sa["tangent"] as Vector3).lerp(sb["tangent"] as Vector3, t).normalized()
	var cable_pos := (sa["cable_pos"] as Vector3).lerp(sb["cable_pos"] as Vector3, t)

	# Alternate hand & boot rungs organically with climb_phase while keeping EVERY grip on real steel bars
	var cu := 0.5 + 0.5 * sin(climb_phase)
	var is_trav := String(route["style"]) == "traverse" or absf(tang.y) < 0.22
	var lh: Vector3
	var rh: Vector3
	var lf: Vector3
	var rf: Vector3
	if is_trav:
		var up_w := Vector3.UP - n * n.y
		up_w = Vector3.UP if up_w.length_squared() < 0.001 else up_w.normalized()
		var hand_up := up_w * 1.32 - n * 0.04
		lh = _find_nearest_rung(rungs, clampf(s + lerpf(-0.18, 0.22, cu), 0.0, total_len), "left") + hand_up
		rh = _find_nearest_rung(rungs, clampf(s + lerpf(0.22, -0.18, cu), 0.0, total_len), "right") + hand_up
		lf = _find_nearest_rung(rungs, clampf(s + lerpf(-0.12, 0.16, 1.0 - cu), 0.0, total_len), "left")
		rf = _find_nearest_rung(rungs, clampf(s + lerpf(0.16, -0.12, 1.0 - cu), 0.0, total_len), "right")
	else:
		var foot_max := maxf(0.0, total_len - 1.15)
		var l_hand_s := clampf(s + lerpf(1.18, 1.56, cu), 0.1, total_len)
		var r_hand_s := clampf(s + lerpf(1.56, 1.18, cu), 0.1, total_len)
		var l_foot_s := clampf(s + lerpf(0.04, 0.42, 1.0 - cu), 0.0, foot_max)
		var r_foot_s := clampf(s + lerpf(0.42, 0.04, 1.0 - cu), 0.0, foot_max)
		lh = _find_nearest_rung(rungs, l_hand_s, "left")
		rh = _find_nearest_rung(rungs, r_hand_s, "right")
		lf = _find_nearest_rung(rungs, l_foot_s, "left")
		rf = _find_nearest_rung(rungs, r_foot_s, "right")

	return {
		"ok": true,
		"id": ferrata_id,
		"name": String(route["name"]),
		"grade": String(route["grade"]),
		"style": String(route["style"]),
		"s": s,
		"total_len": total_len,
		"pos": pos,
		"normal": n,
		"tangent": tang,
		"cable_pos": cable_pos,
		"l_hand": lh,
		"r_hand": rh,
		"l_foot": lf,
		"r_foot": rf
	}

func add_boardwalk(spec: Dictionary) -> Dictionary:
	if terrain_ref == null:
		return {}
	var id := String(spec.get("id", "bw_%d" % boardwalks.size()))
	var title := String(spec.get("name", "Drevená lávka"))
	var raw_pts: Array = spec.get("points", [])
	var width := float(spec.get("width", 1.72))
	var lift := float(spec.get("lift", 0.55))
	var bridge_mode := bool(spec.get("bridge_mode", false))
	var railing_both := bool(spec.get("railing_both", true))
	if raw_pts.size() < 2:
		return {}

	var p_start: Vector2 = raw_pts[0]
	var p_end: Vector2 = raw_pts[raw_pts.size() - 1]
	var h_start := terrain_ref.get_terrain_height(p_start.x, p_start.y) + lift
	var h_end := terrain_ref.get_terrain_height(p_end.x, p_end.y) + lift

	# Compute total horizontal length for smooth bridge arches
	var total_len := 0.0
	for i in range(raw_pts.size() - 1):
		total_len += (raw_pts[i] as Vector2).distance_to(raw_pts[i + 1] as Vector2)
	if total_len < 1.0:
		return {}

	# Resample polyline into ~2.2m structural deck nodes
	var deck_pts: Array[Vector3] = []
	var d_acc := 0.0
	for i in range(raw_pts.size() - 1):
		var a2: Vector2 = raw_pts[i]
		var b2: Vector2 = raw_pts[i + 1]
		var seg_d := a2.distance_to(b2)
		var sub := maxi(1, int(ceil(seg_d / 2.2)))
		for k in range(sub):
			if i > 0 and k == 0:
				continue
			var t_seg := float(k) / float(sub)
			var px := lerpf(a2.x, b2.x, t_seg)
			var pz := lerpf(a2.y, b2.y, t_seg)
			var u := (d_acc + seg_d * t_seg) / total_len
			var th := terrain_ref.get_terrain_height(px, pz)
			var py := 0.0
			if bridge_mode:
				py = maxf(th + maxf(0.45, lift * 0.72), lerpf(h_start, h_end, u) + sin(u * PI) * 0.35)
			else:
				py = th + lift
			deck_pts.append(Vector3(px, py, pz))
		d_acc += seg_d
	deck_pts.append(Vector3(p_end.x, maxf(terrain_ref.get_terrain_height(p_end.x, p_end.y) + 0.25, h_end) if bridge_mode else (h_end), p_end.y))

	# Smooth interior elevation slightly for comfortable plank slopes
	if not bridge_mode and deck_pts.size() >= 3:
		var sm_y: Array[float] = []
		sm_y.resize(deck_pts.size())
		for i in range(deck_pts.size()):
			var lo := maxi(0, i - 1)
			var hi := mini(deck_pts.size() - 1, i + 1)
			var sum_y := 0.0
			for j in range(lo, hi + 1):
				sum_y += deck_pts[j].y
			var avg_y := sum_y / float(hi - lo + 1)
			sm_y[i] = maxf(avg_y, terrain_ref.get_terrain_height(deck_pts[i].x, deck_pts[i].z) + 0.22)
		for i in range(1, deck_pts.size() - 1):
			deck_pts[i].y = sm_y[i]

	if nature_ref != null:
		for dp in deck_pts:
			nature_ref.clear_nature_in_radius(dp.x, dp.z, width * 0.95 + 1.5, "bw_" + id)

	var st_deck := SurfaceTool.new()
	st_deck.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_posts := SurfaceTool.new()
	st_posts.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_cable := SurfaceTool.new()
	st_cable.begin(Mesh.PRIMITIVE_TRIANGLES)

	var half_w := width * 0.5
	var segs: Array[Dictionary] = []
	var min_x := 1e9
	var max_x := -1e9
	var min_z := 1e9
	var max_z := -1e9

	var col_faces := PackedVector3Array()

	for i in range(deck_pts.size() - 1):
		var a := deck_pts[i]
		var b := deck_pts[i + 1]
		var seg3 := b - a
		var d2 := Vector2(seg3.x, seg3.z)
		var l2 := d2.length()
		if l2 < 0.05:
			continue
		var dir2 := d2 / l2
		var right2 := Vector2(-dir2.y, dir2.x)
		var right3 := Vector3(right2.x, 0.0, right2.y)
		var deck_b := _safe_looking_at(seg3.normalized())

		min_x = minf(min_x, minf(a.x, b.x) - half_w - 0.6)
		max_x = maxf(max_x, maxf(a.x, b.x) + half_w + 0.6)
		min_z = minf(min_z, minf(a.z, b.z) - half_w - 0.6)
		max_z = maxf(max_z, maxf(a.z, b.z) + half_w + 0.6)

		segs.append({
			"a": a,
			"b": b,
			"dir2": dir2,
			"right2": right2,
			"len2": l2,
			"half_w": half_w,
			"is_first": i == 0,
			"is_last": i == deck_pts.size() - 2
		})

		# Walkable collision quad (top surface of planks, CW winding for +Y normal)
		var c0 := a - right3 * half_w
		var c1 := a + right3 * half_w
		var c2 := b + right3 * half_w
		var c3 := b - right3 * half_w
		col_faces.append(c0)
		col_faces.append(c2)
		col_faces.append(c1)
		col_faces.append(c0)
		col_faces.append(c3)
		col_faces.append(c2)

		# Longitudinal timber stringers beneath planks
		for sgn_v in [-1.0, 1.0]:
			var sgn := float(sgn_v)
			var off_r: Vector3 = right3 * (sgn * (half_w - 0.22))
			_append_beam(st_posts, a + off_r + Vector3(0.0, -0.13, 0.0), b + off_r + Vector3(0.0, -0.13, 0.0), 0.14, 0.16)

		# Spaced transverse weathered spruce planks every 0.26m
		var num_planks := maxi(2, int(round(l2 / 0.26)))
		for pi in range(num_planks):
			var tp := (float(pi) + 0.5) / float(num_planks)
			var pc := a.lerp(b, tp) + Vector3(0.0, -0.03, 0.0)
			_append_box(st_deck, pc, deck_b, Vector3(width, 0.06, 0.21))

		# Handrail posts, top timber rail & twin horizontal steel safety cables
		var sides := [-1.0, 1.0] if railing_both else [1.0]
		for sgn_v in sides:
			var sgn := float(sgn_v)
			var r_off: Vector3 = right3 * (sgn * (half_w - 0.05))
			var pa_top: Vector3 = a + r_off + Vector3(0.0, 1.02, 0.0)
			var pb_top: Vector3 = b + r_off + Vector3(0.0, 1.02, 0.0)
			_append_beam(st_posts, pa_top, pb_top, 0.085, 0.075)
			for cy in [0.36, 0.68]:
				_append_beam(st_cable, a + r_off + Vector3(0.0, cy, 0.0), b + r_off + Vector3(0.0, cy, 0.0), 0.020, 0.020)

		# Trestle support posts grounded solidly into terrain (at segment start + final end)
		var post_indices: Array[Vector3] = [a]
		if i == deck_pts.size() - 2:
			post_indices.append(b)
		for pp: Vector3 in post_indices:
			var th_l := terrain_ref.get_terrain_height(pp.x - right3.x * (half_w - 0.16), pp.z - right3.z * (half_w - 0.16))
			var th_r := terrain_ref.get_terrain_height(pp.x + right3.x * (half_w - 0.16), pp.z + right3.z * (half_w - 0.16))
			var leg_l_top: Vector3 = pp - right3 * (half_w - 0.16) + Vector3(0.0, -0.05, 0.0)
			var leg_r_top: Vector3 = pp + right3 * (half_w - 0.16) + Vector3(0.0, -0.05, 0.0)
			var leg_l_bot := Vector3(leg_l_top.x, minf(th_l - 1.25, leg_l_top.y - 0.55), leg_l_top.z)
			var leg_r_bot := Vector3(leg_r_top.x, minf(th_r - 1.25, leg_r_top.y - 0.55), leg_r_top.z)
			_append_beam(st_posts, leg_l_bot, leg_l_top, 0.13, 0.13)
			_append_beam(st_posts, leg_r_bot, leg_r_top, 0.13, 0.13)
			# Cross sleeper beam
			_append_beam(st_posts, leg_l_top + Vector3(0.0, -0.14, 0.0), leg_r_top + Vector3(0.0, -0.14, 0.0), 0.12, 0.12)
			# Diagonal X-brace on tall trestles (> 1.4m exposed height)
			var max_drop := maxf(leg_l_top.y - th_l, leg_r_top.y - th_r)
			if max_drop > 1.4:
				var brace_l_bot := Vector3(leg_l_top.x, th_l + 0.15, leg_l_top.z)
				var brace_r_bot := Vector3(leg_r_top.x, th_r + 0.15, leg_r_top.z)
				_append_beam(st_posts, brace_l_bot, leg_r_top + Vector3(0.0, -0.22, 0.0), 0.075, 0.075)
				_append_beam(st_posts, brace_r_bot, leg_l_top + Vector3(0.0, -0.22, 0.0), 0.075, 0.075)
			# Handrail uprights
			for sgn_v in sides:
				var sgn := float(sgn_v)
				var ro: Vector3 = right3 * (sgn * (half_w - 0.05))
				_append_beam(st_posts, pp + ro + Vector3(0.0, -0.14, 0.0), pp + ro + Vector3(0.0, 1.06, 0.0), 0.09, 0.09)

	var holder := Node3D.new()
	holder.name = "Boardwalk_" + id

	st_deck.generate_normals()
	var deck_mi := MeshInstance3D.new()
	deck_mi.mesh = st_deck.commit()
	deck_mi.material_override = _timber_mat
	deck_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	holder.add_child(deck_mi)

	st_posts.generate_normals()
	var posts_mi := MeshInstance3D.new()
	posts_mi.mesh = st_posts.commit()
	posts_mi.material_override = _dark_timber_mat
	posts_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	holder.add_child(posts_mi)

	st_cable.generate_normals()
	var cable_mi := MeshInstance3D.new()
	cable_mi.mesh = st_cable.commit()
	cable_mi.material_override = _cable_mat
	cable_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(cable_mi)

	var col_body: StaticBody3D = null
	if not col_faces.is_empty():
		var sb := StaticBody3D.new()
		sb.collision_layer = 0 if _day0_peek else 1
		sb.collision_mask = 0
		var cs := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(col_faces)
		cs.shape = shape
		sb.add_child(cs)
		holder.add_child(sb)
		col_body = sb

	add_child(holder)

	var bw := {
		"id": id,
		"name": title,
		"segs": segs,
		"width": width,
		"half_w": half_w,
		"total_len": total_len,
		"railing_both": railing_both,
		"min_x": min_x,
		"max_x": max_x,
		"min_z": min_z,
		"max_z": max_z,
		"node": holder,
		"col_body": col_body
	}
	add_deck(bw)
	return bw

# Makes a deck walkable; the footbridges of the gorges draw themselves elsewhere (GorgeWays) and only register here
func add_deck(bw: Dictionary) -> void:
	boardwalks.append(bw)
	for cz in range(floori((float(bw["min_z"]) - 1.5) / DECK_CELL), floori((float(bw["max_z"]) + 1.5) / DECK_CELL) + 1):
		for cx in range(floori((float(bw["min_x"]) - 1.5) / DECK_CELL), floori((float(bw["max_x"]) + 1.5) / DECK_CELL) + 1):
			(_deck_cells.get_or_add(Vector2i(cx, cz), []) as Array).append(bw)

func _decks_at(x: float, z: float) -> Array:
	return _deck_cells.get(Vector2i(floori(x / DECK_CELL), floori(z / DECK_CELL)), [])

func get_walkable_height(x: float, z: float) -> float:
	if _day0_peek:
		return -9999.0
	var best := -9999.0
	for bw in _decks_at(x, z):
		if x < float(bw["min_x"]) or x > float(bw["max_x"]) or z < float(bw["min_z"]) or z > float(bw["max_z"]):
			continue
		var segs: Array = bw["segs"]
		for seg_var in segs:
			var seg: Dictionary = seg_var
			var a: Vector3 = seg["a"]
			var b: Vector3 = seg["b"]
			var dir2: Vector2 = seg["dir2"]
			var right2: Vector2 = seg["right2"]
			var len2 := float(seg["len2"])
			var hw := float(seg["half_w"]) + 0.14
			var rel := Vector2(x - a.x, z - a.z)
			var along := rel.dot(dir2)
			var pad_a := 0.35 if bool(seg["is_first"]) else 0.18
			var pad_b := 0.35 if bool(seg["is_last"]) else 0.18
			if along < -pad_a or along > len2 + pad_b:
				continue
			var lat := absf(rel.dot(right2))
			if lat <= hw:
				var t := clampf(along / maxf(0.001, len2), 0.0, 1.0)
				best = maxf(best, lerpf(a.y, b.y, t))
	return best

# A ladder or a few staples in a gorge are no via ferrata
func is_plain(id: String) -> bool:
	return _ferrata_by_id[id]["plain"]

func climb_label(id: String) -> String:
	var route: Dictionary = _ferrata_by_id[id]
	return String(route["name"]) if is_plain(id) else "Via Ferrata • %s (%s)" % [route["name"], route["grade"]]

func deck_label(x: float, z: float) -> String:
	for bw in _decks_at(x, z):
		if x >= bw["min_x"] and x <= bw["max_x"] and z >= bw["min_z"] and z <= bw["max_z"]:
			return DECK_LABELS[bw.get("kind", "planks")]
	return DECK_LABELS["planks"]

func is_on_boardwalk(x: float, z: float) -> bool:
	return get_walkable_height(x, z) > -9000.0

func resolve_player_movement(pos: Vector2, feet_y: float, player_radius: float) -> Dictionary:
	var cur := pos
	var hit_kind := ""
	if _day0_peek:
		return {"pos": cur, "hit_kind": hit_kind}
	for bw in _decks_at(pos.x, pos.y):
		if int(bw.get("rails", 2)) == 0:
			continue
		if cur.x < float(bw["min_x"]) - player_radius - 0.6 or cur.x > float(bw["max_x"]) + player_radius + 0.6 or cur.y < float(bw["min_z"]) - player_radius - 0.6 or cur.y > float(bw["max_z"]) + player_radius + 0.6:
			continue
		if bw.has("rails"):
			var res := _keep_behind_railing(bw, cur, feet_y, player_radius)
			if res != cur:
				cur = res
				hit_kind = "railing"
			continue
		var railing_both := bool(bw["railing_both"])
		var segs: Array = bw["segs"]
		for seg_var in segs:
			var seg: Dictionary = seg_var
			var a: Vector3 = seg["a"]
			var b: Vector3 = seg["b"]
			var dir2: Vector2 = seg["dir2"]
			var right2: Vector2 = seg["right2"]
			var len2 := float(seg["len2"])
			var hw := float(seg["half_w"])
			var rel := Vector2(cur.x - a.x, cur.y - a.z)
			var along := rel.dot(dir2)
			if along < 0.0 or along > len2:
				continue
			var t := along / maxf(0.001, len2)
			var deck_y := lerpf(a.y, b.y, t)
			if feet_y < deck_y - 0.85 or feet_y > deck_y + 1.6:
				continue
			var lat := rel.dot(right2)
			var rail_limit := maxf(0.25, hw - 0.28)
			var on_deck := feet_y >= deck_y - 0.35 and absf(lat) <= hw - 0.04
			if on_deck:
				if lat > rail_limit:
					cur += right2 * (rail_limit - lat)
					hit_kind = "railing"
				elif railing_both and lat < -rail_limit:
					cur += right2 * (-rail_limit - lat)
					hit_kind = "railing"
			else:
				var out_limit := hw + maxf(0.18, player_radius * 0.6)
				if lat > hw - 0.04 and lat < out_limit:
					cur += right2 * (out_limit - lat)
					hit_kind = "railing"
				elif railing_both and lat < -(hw - 0.04) and lat > -out_limit:
					cur += right2 * (-out_limit - lat)
					hit_kind = "railing"
	return {"pos": cur, "hit_kind": hit_kind}

# The footbridges of the real maps have bends, so what counts is the distance to the nearest point of the whole deck
static func _keep_behind_railing(bw: Dictionary, p: Vector2, feet_y: float, player_radius: float) -> Vector2:
	var best := INF
	var foot := Vector2.ZERO
	var deck_y := 0.0
	var walked := 0.0
	for seg in bw["segs"]:
		var a: Vector3 = seg["a"]
		var b: Vector3 = seg["b"]
		var len2: float = seg["len2"]
		var along := clampf((p - Vector2(a.x, a.z)).dot(seg["dir2"]), 0.0, len2)
		var q := Vector2(a.x, a.z) + (seg["dir2"] as Vector2) * along
		var d := p.distance_to(q)
		if d < best:
			best = d
			foot = q
			deck_y = lerpf(a.y, b.y, along / maxf(0.001, len2))
			walked = float(seg["s0"]) + along
	var half: float = bw["half_w"]
	var outside := half + maxf(0.18, player_radius * 0.6)
	if best < 0.001 or best > outside or walked < RAIL_START or walked > float(bw["total_len"]) - RAIL_START or feet_y < deck_y - 0.85 or feet_y > deck_y + 1.6:
		return p
	var away := (p - foot) / best
	if feet_y >= deck_y - 0.35 and best <= half - 0.04:
		var free := maxf(0.25, half - 0.28)
		return p if best <= free else foot + away * free
	if feet_y > deck_y + RAIL_STEP_OVER:
		return p
	return foot + away * outside

func get_ferrata_summary() -> Dictionary:
	var total_rungs := 0
	for route in ferratas:
		total_rungs += (route["rungs"] as Array).size()
	var total_bw_m := 0.0
	for bw in boardwalks:
		total_bw_m += float(bw["total_len"])
	return {
		"ferrata_count": ferratas.size(),
		"total_rungs": total_rungs,
		"boardwalk_count": boardwalks.size(),
		"total_boardwalk_m": total_bw_m
	}
