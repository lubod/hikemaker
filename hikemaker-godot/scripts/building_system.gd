class_name BuildingSystem
extends Node3D

const CATALOG := {
	"trailhead": {"name": "Trailhead Arch", "short": "Trailhead", "cat": "eco", "cost": 150, "rad": 3.6, "clear": 5.0, "inc": 12, "nat": 6, "veg": 0, "desc": "Timber arch & trail map. Spawns Hikers."},
	"bridge": {"name": "Timber & Wildlife Bridge", "short": "Bridge", "cat": "eco", "cost": 200, "rad": 4.5, "clear": 4.0, "inc": 10, "nat": 10, "veg": 0, "desc": "Spans rivers & shields wildlife corridors."},
	"viewpoint": {"name": "Scenic Viewpoint", "short": "Viewpoint", "cat": "eco", "cost": 220, "rad": 3.5, "clear": 4.5, "inc": 18, "nat": 8, "veg": 0, "desc": "Overlook deck scored live by visible vistas."},
	"crag": {"name": "Climbing Crag Base", "short": "Climb Crag", "cat": "eco", "cost": 300, "rad": 3.8, "clear": 4.6, "inc": 24, "nat": 8, "veg": 0, "desc": "Bolted ropes up rock faces. Spawns Rock Climbers!"},
	"hut": {"name": "Alpine Refuge Hut", "short": "Alpine Hut", "cat": "eco", "cost": 450, "rad": 5.0, "clear": 6.5, "inc": 32, "nat": 12, "veg": 0, "desc": "Warm stone refuge. Unlocks night Ultra-Runners!"},
	"casino": {"name": "Neon Peak Casino", "short": "Casino", "cat": "vegas", "cost": 650, "rad": 8.5, "clear": 11.5, "inc": 78, "nat": -18, "veg": 26, "desc": "Flashing neon tower & sky searchlights."},
	"billboard": {"name": "Cliffside Neon Billboard", "short": "Billboard", "cat": "vegas", "cost": 280, "rad": 3.6, "clear": 5.2, "inc": 30, "nat": -8, "veg": 12, "desc": "Giant glowing buffet ad. Ruins vistas."},
	"parking": {"name": "Parking Garage & Helipad", "short": "Garage+Heli", "cat": "vegas", "cost": 550, "rad": 7.8, "clear": 10.0, "inc": 52, "nat": -14, "veg": 20, "desc": "Concrete garage & circling tour helicopter."},
	"gondola": {"name": "Summit Gondola Lift", "short": "Gondola", "cat": "vegas", "cost": 750, "rad": 5.5, "clear": 7.0, "inc": 64, "nat": -12, "veg": 18, "desc": "Auto-links uphill with moving neon cabins."},
	"skywalk": {"name": "Neon Waterfall Skywalk", "short": "Skywalk", "cat": "vegas", "cost": 500, "rad": 4.8, "clear": 6.0, "inc": 48, "nat": -11, "veg": 16, "desc": "Glass selfie deck with pulsing LED floods."}
}

var instances: Array[Dictionary] = [] # {data, root, anim_cb}
var preview_root: Node3D
var preview_ring: MeshInstance3D
var preview_model: Node3D
var preview_anchors: Array[MeshInstance3D] = []
var preview_tool := ""
var preview_span := -1.0
var preview_mat: StandardMaterial3D
var preview_anchor_mat: StandardMaterial3D
var next_id := 1

var terrain_ref: TerrainSystem
var nature_ref: NatureSystem
var caves_ref: CaveSystem = null

func setup(terrain: TerrainSystem, nature: NatureSystem, caves: CaveSystem = null) -> void:
	terrain_ref = terrain
	nature_ref = nature
	caves_ref = caves

	preview_root = Node3D.new()
	preview_mat = StandardMaterial3D.new()
	preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	preview_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	preview_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	preview_mat.albedo_color = Color(0.2, 0.9, 0.4, 0.36)

	preview_anchor_mat = StandardMaterial3D.new()
	preview_anchor_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	preview_anchor_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	preview_anchor_mat.albedo_color = Color(0.22, 0.95, 0.45, 0.72)

	var torus := TorusMesh.new()
	torus.inner_radius = 2.9
	torus.outer_radius = 3.3
	preview_ring = MeshInstance3D.new()
	preview_ring.mesh = torus
	preview_ring.material_override = preview_mat
	preview_ring.scale = Vector3(1.0, 0.15, 1.0)

	preview_model = Node3D.new()
	preview_root.add_child(preview_ring)
	preview_root.add_child(preview_model)

	for _i in range(2):
		var atorus := TorusMesh.new()
		atorus.inner_radius = 1.25
		atorus.outer_radius = 1.65
		var ami := MeshInstance3D.new()
		ami.mesh = atorus
		ami.material_override = preview_anchor_mat
		ami.scale = Vector3(1.0, 0.25, 1.0)
		ami.visible = false
		add_child(ami)
		preview_anchors.append(ami)

	preview_root.visible = false
	add_child(preview_root)

func get_placed() -> Array:
	return instances.map(func(i): return i["data"])

func compute_bridge_plan(x: float, z: float, manual_rot: float, auto_align: bool) -> Dictionary:
	var eff_rot := manual_rot
	var did_auto := false
	if auto_align and z > 18.0 and absf(x - TerrainMath.river_center_x(z)) < TerrainMath.river_half_width(z) * 1.9:
		var r_dx := TerrainMath.river_center_x(z + 2.5) - TerrainMath.river_center_x(z - 2.5)
		var r_dz := 5.0
		eff_rot = atan2(r_dz, -r_dx)
		did_auto = true

	var dir := Vector2(sin(eff_rot), cos(eff_rot))
	var in_water := terrain_ref.is_water_at(x, z)
	var d_pos := 6.0
	var d_neg := 6.0

	if in_water:
		var found_pos := false
		for step in range(1, 26):
			var px := x + dir.x * float(step)
			var pz := z + dir.y * float(step)
			if not terrain_ref.is_water_at(px, pz) and terrain_ref.get_terrain_height(px, pz) >= TerrainMath.WATER_Y + 0.14:
				d_pos = float(step) + 2.6
				found_pos = true
				break
		var found_neg := false
		for step in range(1, 26):
			var nx := x - dir.x * float(step)
			var nz := z - dir.y * float(step)
			if not terrain_ref.is_water_at(nx, nz) and terrain_ref.get_terrain_height(nx, nz) >= TerrainMath.WATER_Y + 0.14:
				d_neg = float(step) + 2.6
				found_neg = true
				break
		if not found_pos or not found_neg or (d_pos + d_neg) > 48.0:
			var fallback_a := Vector2(x, z) - dir * 8.0
			var fallback_b := Vector2(x, z) + dir * 8.0
			return {
				"ok": false,
				"reason": "Span too wide — rotate (R) or pick a narrower crossing",
				"eff_rot": eff_rot,
				"mid": Vector2(x, z),
				"end_a": fallback_a,
				"end_b": fallback_b,
				"y_a": TerrainMath.WATER_Y + 0.6,
				"y_b": TerrainMath.WATER_Y + 0.6,
				"span_len": 16.0,
				"arch_rise": 1.3,
				"over_water": true,
				"auto_aligned": did_auto
			}

	var end_a := Vector2(x, z) - dir * d_neg
	var end_b := Vector2(x, z) + dir * d_pos
	var span_len := clampf(end_a.distance_to(end_b), 12.0, 48.0)
	var mid := (end_a + end_b) * 0.5
	var y_a := maxf(terrain_ref.get_terrain_height(end_a.x, end_a.y), TerrainMath.WATER_Y + 0.15)
	var y_b := maxf(terrain_ref.get_terrain_height(end_b.x, end_b.y), TerrainMath.WATER_Y + 0.15)
	var arch_rise := clampf(span_len * 0.055, 0.55, 2.1)
	var mid_deck_y := maxf((y_a + y_b) * 0.5 + arch_rise, TerrainMath.WATER_Y + 1.65)
	arch_rise = maxf(arch_rise, mid_deck_y - (y_a + y_b) * 0.5)

	var max_b := TerrainMath.PLAY_LIMIT - 16.0
	if absf(end_a.x) > max_b or absf(end_a.y) > max_b or absf(end_b.x) > max_b or absf(end_b.y) > max_b:
		return {
			"ok": false,
			"reason": "Bridge ends too close to valley boundary",
			"eff_rot": eff_rot,
			"mid": mid,
			"end_a": end_a,
			"end_b": end_b,
			"y_a": y_a,
			"y_b": y_b,
			"span_len": span_len,
			"arch_rise": arch_rise,
			"over_water": in_water,
			"auto_aligned": did_auto
		}

	if terrain_ref.get_terrain_slope_deg(end_a.x, end_a.y) > 38.0 or terrain_ref.get_terrain_slope_deg(end_b.x, end_b.y) > 38.0:
		return {
			"ok": false,
			"reason": "Bridge bank too steep",
			"eff_rot": eff_rot,
			"mid": mid,
			"end_a": end_a,
			"end_b": end_b,
			"y_a": y_a,
			"y_b": y_b,
			"span_len": span_len,
			"arch_rise": arch_rise,
			"over_water": in_water,
			"auto_aligned": did_auto
		}

	return {
		"ok": true,
		"reason": "",
		"eff_rot": eff_rot,
		"mid": mid,
		"end_a": end_a,
		"end_b": end_b,
		"y_a": y_a,
		"y_b": y_b,
		"span_len": span_len,
		"arch_rise": arch_rise,
		"over_water": in_water,
		"auto_aligned": did_auto
	}

func can_place(id: String, x: float, z: float, rotation_y: float = 0.0, auto_align: bool = false) -> Dictionary:
	if not CATALOG.has(id):
		return {"ok": false, "reason": "Unknown structure"}
	var max_b := (terrain_ref.play_limit if terrain_ref != null else Vector2.ONE * TerrainMath.PLAY_LIMIT) - Vector2(16.0, 16.0)
	if absf(x) > max_b.x or absf(z) > max_b.y:
		return {"ok": false, "reason": "Too close to valley boundary"}
	if caves_ref != null and caves_ref.is_near_portal(x, z, 10.0):
		return {"ok": false, "reason": "Too close to cave entrance"}
	var def: Dictionary = CATALOG[id]

	if id == "bridge":
		var plan := compute_bridge_plan(x, z, rotation_y, auto_align)
		if not bool(plan["ok"]):
			return {"ok": false, "reason": plan["reason"]}
		var mid: Vector2 = plan["mid"]
		var end_a: Vector2 = plan["end_a"]
		var end_b: Vector2 = plan["end_b"]
		if caves_ref != null and (caves_ref.is_near_portal(end_a.x, end_a.y, 8.0) or caves_ref.is_near_portal(end_b.x, end_b.y, 8.0)):
			return {"ok": false, "reason": "Bridge end too close to cave entrance"}
		if terrain_ref.is_water_at(end_a.x, end_a.y) or terrain_ref.is_water_at(end_b.x, end_b.y):
			return {"ok": false, "reason": "Bridge end sits in water"}
		var ab := end_b - end_a
		var ab_l2 := maxf(0.001, ab.length_squared())
		for inst in instances:
			var od: Dictionary = CATALOG[inst["data"]["type"]]
			var min_gap := float(def["rad"]) + float(od["rad"]) + 1.8
			var ip := Vector2(float(inst["data"]["x"]), float(inst["data"]["z"]))
			var t_seg := clampf((ip - end_a).dot(ab) / ab_l2, 0.0, 1.0)
			if ip.distance_to(end_a + ab * t_seg) < min_gap or ip.distance_to(mid) < min_gap:
				return {"ok": false, "reason": "Overlaps existing structure"}
		return {"ok": true}

	var y := terrain_ref.get_terrain_height(x, z)
	var in_water := terrain_ref.is_water_at(x, z)

	if id == "skywalk":
		if y < TerrainMath.WATER_Y - 3.5:
			return {"ok": false, "reason": "Too deep for pilings"}
	elif in_water:
		return {"ok": false, "reason": "Cannot build directly in water"}

	var slope := terrain_ref.get_terrain_slope_deg(x, z)
	if id in ["casino", "parking"] and slope > 28.0:
		return {"ok": false, "reason": "Too steep for mega-structure"}
	elif not (id in ["crag", "skywalk"]) and slope > 42.0:
		return {"ok": false, "reason": "Cliff too steep"}

	for inst in instances:
		var od: Dictionary = CATALOG[inst["data"]["type"]]
		var min_gap := float(def["rad"]) + float(od["rad"]) + 1.8
		if Vector2(float(inst["data"]["x"]) - x, float(inst["data"]["z"]) - z).length() < min_gap:
			return {"ok": false, "reason": "Overlaps existing structure"}

	return {"ok": true}

func _rebuild_preview_model(tool: String, span_len: float = 14.0, arch_rise: float = 1.2) -> void:
	for ch in preview_model.get_children():
		ch.queue_free()
	preview_tool = tool
	preview_span = span_len

	# Front / crossing direction arrow (+Z local)
	var stem := MeshInstance3D.new()
	var sm := BoxMesh.new()
	sm.size = Vector3(0.45, 0.16, 2.2)
	stem.mesh = sm
	stem.material_override = preview_mat
	stem.position = Vector3(0.0, 0.25, float(CATALOG[tool]["rad"]) + 1.4)
	preview_model.add_child(stem)

	var tip := MeshInstance3D.new()
	var tm := PrismMesh.new()
	tm.size = Vector3(1.25, 0.18, 1.25)
	tip.mesh = tm
	tip.material_override = preview_mat
	tip.rotation.x = PI * 0.5
	tip.position = Vector3(0.0, 0.25, float(CATALOG[tool]["rad"]) + 2.8)
	preview_model.add_child(tip)

	if tool == "bridge":
		var segs := clampi(int(round(span_len / 3.0)), 5, 14)
		for i in range(segs):
			var t := (float(i) + 0.5) / float(segs)
			var lz := -span_len * 0.5 + t * span_len
			var ly := sin(t * PI) * arch_rise
			_box_or_cyl(preview_model, "box", Vector3(3.4, 0.35, span_len / float(segs) + 0.15), preview_mat, Vector3(0.0, ly + 0.4, lz))
			for sx in [-1.5, 1.5]:
				_box_or_cyl(preview_model, "box", Vector3(0.14, 0.9, span_len / float(segs)), preview_mat, Vector3(sx, ly + 0.95, lz))
	elif tool == "trailhead":
		for sx in [-1.8, 1.8]:
			_box_or_cyl(preview_model, "cyl", Vector3(0.22, 3.8, 0.22), preview_mat, Vector3(sx, 1.9, 0.0))
		_box_or_cyl(preview_model, "box", Vector3(4.6, 0.9, 0.5), preview_mat, Vector3(0.0, 4.0, 0.0))
	elif tool == "viewpoint":
		_box_or_cyl(preview_model, "box", Vector3(4.8, 0.4, 4.8), preview_mat, Vector3(0.0, 1.35, 0.0))
		_box_or_cyl(preview_model, "cyl", Vector3(0.16, 1.4, 0.16), preview_mat, Vector3(1.1, 2.0, -1.3))
	elif tool == "crag":
		_box_or_cyl(preview_model, "box", Vector3(3.4, 0.35, 2.2), preview_mat, Vector3(0.0, 0.25, 0.3))
		_box_or_cyl(preview_model, "box", Vector3(2.2, 1.5, 0.25), preview_mat, Vector3(0.0, 0.75, -1.2))
	elif tool == "hut":
		_box_or_cyl(preview_model, "box", Vector3(5.8, 1.4, 6.4), preview_mat, Vector3(0.0, 0.7, 0.0))
		var roof := MeshInstance3D.new()
		var pm := PrismMesh.new()
		pm.size = Vector3(6.6, 3.8, 7.2)
		roof.mesh = pm
		roof.material_override = preview_mat
		roof.position = Vector3(0.0, 3.2, 0.0)
		preview_model.add_child(roof)
	elif tool == "casino":
		_box_or_cyl(preview_model, "box", Vector3(12.8, 4.4, 10.8), preview_mat, Vector3(0.0, 2.2, 0.0))
		_box_or_cyl(preview_model, "box", Vector3(8.0, 13.0, 6.4), preview_mat, Vector3(0.0, 10.5, -1.0))
	elif tool == "billboard":
		for sx in [-2.2, 2.2]:
			_box_or_cyl(preview_model, "cyl", Vector3(0.22, 6.6, 0.22), preview_mat, Vector3(sx, 3.3, 0.0))
		_box_or_cyl(preview_model, "box", Vector3(6.8, 3.2, 0.4), preview_mat, Vector3(0.0, 6.8, 0.0))
	elif tool == "parking":
		for tier in range(3):
			_box_or_cyl(preview_model, "box", Vector3(11.8, 0.5, 9.4), preview_mat, Vector3(0.0, 0.4 + float(tier) * 2.8, 0.0))
	elif tool == "gondola":
		_box_or_cyl(preview_model, "box", Vector3(5.4, 4.2, 5.4), preview_mat, Vector3(0.0, 2.1, 0.0))
	elif tool == "skywalk":
		_box_or_cyl(preview_model, "box", Vector3(4.4, 2.3, 4.4), preview_mat, Vector3(0.0, 1.15, 0.0))
		_box_or_cyl(preview_model, "box", Vector3(4.2, 0.35, 11.0), preview_mat, Vector3(0.0, 2.3, -4.8))

func update_preview(tool: String, hit_pos: Variant, rotation_y: float, budget: int, auto_align: bool = false) -> Dictionary:
	if hit_pos == null or not CATALOG.has(tool):
		preview_root.visible = false
		for ami in preview_anchors:
			ami.visible = false
		return {"valid": true, "reason": "", "eff_rot": rotation_y, "auto_aligned": false}

	var pos: Vector3 = hit_pos
	var def: Dictionary = CATALOG[tool]
	var eff_rot := rotation_y
	var did_auto := false
	var check := can_place(tool, pos.x, pos.z, rotation_y, auto_align)
	var valid := bool(check["ok"]) and budget >= int(def["cost"])
	var reason := "" if bool(check["ok"]) else String(check.get("reason", ""))
	if bool(check["ok"]) and budget < int(def["cost"]):
		reason = "Need $%d" % int(def["cost"])

	if tool == "bridge":
		var plan := compute_bridge_plan(pos.x, pos.z, rotation_y, auto_align)
		eff_rot = float(plan["eff_rot"])
		did_auto = bool(plan["auto_aligned"])
		var mid: Vector2 = plan["mid"]
		var span_len: float = float(plan["span_len"])
		var arch_rise: float = float(plan["arch_rise"])
		var mid_y := (float(plan["y_a"]) + float(plan["y_b"])) * 0.5
		if preview_tool != tool or absf(preview_span - span_len) > 0.4:
			_rebuild_preview_model(tool, span_len, arch_rise)
		preview_root.position = Vector3(mid.x, mid_y, mid.y)
		preview_root.rotation.y = eff_rot
		preview_ring.scale = Vector3(1.4, 0.15, 1.4)
		var ends: Array = [plan["end_a"], plan["end_b"]]
		var ys: Array = [plan["y_a"], plan["y_b"]]
		for i in range(2):
			var e2: Vector2 = ends[i]
			preview_anchors[i].position = Vector3(e2.x, float(ys[i]) + 0.18, e2.y)
			preview_anchors[i].visible = true
	else:
		for ami in preview_anchors:
			ami.visible = false
		if preview_tool != tool:
			_rebuild_preview_model(tool)
		var y := maxf(terrain_ref.get_terrain_height(pos.x, pos.z), TerrainMath.WATER_Y + 0.1)
		preview_root.position = Vector3(pos.x, y + 0.08, pos.z)
		preview_root.rotation.y = eff_rot
		var sc := float(def["rad"]) / 3.2
		preview_ring.scale = Vector3(sc, 0.15, sc)

	if valid:
		preview_mat.albedo_color = Color(0.95, 0.25, 0.62, 0.38) if def["cat"] == "vegas" else Color(0.18, 0.90, 0.44, 0.38)
		preview_anchor_mat.albedo_color = Color(0.22, 0.95, 0.45, 0.78)
	else:
		preview_mat.albedo_color = Color(0.95, 0.22, 0.22, 0.44)
		preview_anchor_mat.albedo_color = Color(0.95, 0.22, 0.22, 0.78)
	preview_root.visible = true
	return {"valid": valid, "reason": reason, "eff_rot": eff_rot, "auto_aligned": did_auto}

func place_building(id: String, x: float, z: float, rot: float, existing: Dictionary = {}, auto_align: bool = false) -> Dictionary:
	var def: Dictionary = CATALOG[id]
	var data: Dictionary

	if not existing.is_empty():
		data = existing.duplicate(true)
	elif id == "bridge":
		var plan := compute_bridge_plan(x, z, rot, auto_align)
		var mid: Vector2 = plan["mid"]
		var end_a: Vector2 = plan["end_a"]
		var end_b: Vector2 = plan["end_b"]
		var y_a: float = float(plan["y_a"])
		var y_b: float = float(plan["y_b"])
		next_id += 1
		data = {
			"id": "bld-%d" % next_id,
			"type": id,
			"x": mid.x,
			"y": (y_a + y_b) * 0.5,
			"z": mid.y,
			"rotation": float(plan["eff_rot"]),
			"end_a": [end_a.x, end_a.y],
			"end_b": [end_b.x, end_b.y],
			"y_a": y_a,
			"y_b": y_b,
			"span_len": float(plan["span_len"]),
			"arch_rise": float(plan["arch_rise"])
		}
	else:
		var y := terrain_ref.get_terrain_height(x, z)
		if not terrain_ref.is_real_tatry_map(): # there the valleys may lie lower than the river of the hand-made one
			y = maxf(y, TerrainMath.WATER_Y + 0.05)
		next_id += 1
		data = {"id": "bld-%d" % next_id, "type": id, "x": x, "y": y, "z": z, "rotation": rot}

	var px := float(data["x"])
	var pz := float(data["z"])
	var py := float(data["y"])
	nature_ref.clear_nature_in_radius(px, pz, float(def["clear"]), data["id"])

	if id == "bridge" and data.has("end_a") and data.has("end_b"):
		var ea: Array = data["end_a"]
		var eb: Array = data["end_b"]
		nature_ref.clear_nature_in_radius(float(ea[0]), float(ea[1]), 3.5, data["id"])
		nature_ref.clear_nature_in_radius(float(eb[0]), float(eb[1]), 3.5, data["id"])
		terrain_ref.paint_surface(float(ea[0]), float(ea[1]), 2.8, 2, float(data["y_a"]), 0.72)
		terrain_ref.paint_surface(float(eb[0]), float(eb[1]), 2.8, 2, float(data["y_b"]), 0.72)
	elif def["cat"] == "vegas" and id in ["casino", "parking"]:
		terrain_ref.paint_surface(px, pz, float(def["rad"]) * 1.15, 4, py, 0.85)
	elif id in ["hut", "trailhead", "gondola"]:
		var surf := 4 if id == "gondola" else 2
		terrain_ref.paint_surface(px, pz, float(def["rad"]) * 1.1, surf, py, 0.85)

	if id == "crag" and not data.has("cliff_anchor"):
		data["cliff_anchor"] = _find_nearest_cliff_top(px, pz)
	if id == "gondola" and not data.has("upper_point"):
		data["upper_point"] = _find_gondola_upper(px, pz)

	var built := _create_building_mesh(data)
	add_child(built["root"])
	instances.append({"data": data, "root": built["root"], "anim": built.get("anim", Callable())})
	_recalc_scenic_scores()
	return data

func get_walkable_height(x: float, z: float) -> float:
	var best := -9999.0
	for inst in instances:
		var d: Dictionary = inst["data"]
		var bt: String = d["type"]
		var rot := float(d["rotation"])
		var dx := x - float(d["x"])
		var dz := z - float(d["z"])
		var lx := dx * cos(rot) - dz * sin(rot)
		var lz := dx * sin(rot) + dz * cos(rot)
		if bt == "bridge":
			var span_len := float(d.get("span_len", 10.6))
			if absf(lx) <= 2.1 and absf(lz) <= span_len * 0.5 + 0.8:
				var y_a := float(d.get("y_a", d["y"]))
				var y_b := float(d.get("y_b", d["y"]))
				var arch := float(d.get("arch_rise", 0.5))
				var t := clampf((lz + span_len * 0.5) / span_len, 0.0, 1.0)
				var deck_y := lerpf(y_a, y_b, t) + sin(t * PI) * arch + 0.18
				best = maxf(best, deck_y)
		elif bt == "viewpoint":
			var vy := float(d["y"])
			if absf(lx) <= 2.45 and absf(lz) <= 2.45:
				best = maxf(best, vy + 1.52)
			elif absf(lx) <= 1.35 and lz > 2.35 and lz <= 4.30:
				var st_t := clampf((lz - 2.35) / 1.95, 0.0, 1.0)
				var ground_y := terrain_ref.get_terrain_height(x, z)
				best = maxf(best, lerpf(vy + 1.52, ground_y, st_t))
		elif bt == "hut":
			if absf(lx) <= 2.25 and lz >= 3.15 and lz <= 4.95:
				best = maxf(best, float(d["y"]) + 0.68)
		elif bt == "skywalk":
			if absf(lx) <= 2.05 and lz >= -10.3 and lz <= -0.4:
				best = maxf(best, float(d["y"]) + 2.55)
	return best

func is_near_crag(x: float, z: float, rad: float = 16.0) -> bool:
	var r2 := rad * rad
	for inst in instances:
		var d: Dictionary = inst["data"]
		if String(d["type"]) != "crag":
			continue
		var dx := x - float(d["x"])
		var dz := z - float(d["z"])
		if dx * dx + dz * dz <= r2:
			return true
	return false

func _local_to_world_2d(cx: float, cz: float, rot: float, lx: float, lz: float) -> Vector2:
	return Vector2(cx + lx * cos(rot) + lz * sin(rot), cz - lx * sin(rot) + lz * cos(rot))

func _push_local_circle(lx: float, lz: float, clx: float, clz: float, rad: float) -> Dictionary:
	var dv := Vector2(lx - clx, lz - clz)
	var d2 := dv.length_squared()
	if d2 >= rad * rad:
		return {"hit": false, "lx": lx, "lz": lz}
	var d := sqrt(d2)
	var dir := Vector2(0.0, 1.0) if d < 0.001 else (dv / d)
	return {"hit": true, "lx": clx + dir.x * rad, "lz": clz + dir.y * rad}

func _push_local_box(lx: float, lz: float, cx: float, cz: float, hx: float, hz: float, pr: float) -> Dictionary:
	var dlx := lx - cx
	var dlz := lz - cz
	var clx := clampf(dlx, -hx, hx)
	var clz := clampf(dlz, -hz, hz)
	var rx := dlx - clx
	var rz := dlz - clz
	var d2 := rx * rx + rz * rz
	var inside := absf(dlx) <= hx and absf(dlz) <= hz
	if d2 >= pr * pr and not inside:
		return {"hit": false, "lx": lx, "lz": lz}
	if not inside and d2 > 0.00001:
		var d := sqrt(d2)
		var push := pr - d
		return {"hit": true, "lx": lx + (rx / d) * push, "lz": lz + (rz / d) * push}
	var pen_x := (hx + pr) - absf(dlx)
	var pen_z := (hz + pr) - absf(dlz)
	if pen_x < pen_z:
		return {"hit": true, "lx": cx + (1.0 if dlx >= 0.0 else -1.0) * (hx + pr), "lz": lz}
	return {"hit": true, "lx": lx, "lz": cz + (1.0 if dlz >= 0.0 else -1.0) * (hz + pr)}

func resolve_player_movement(pos: Vector2, feet_y: float, player_radius: float) -> Dictionary:
	var cur := pos
	var hit_kind := ""
	for inst in instances:
		var d: Dictionary = inst["data"]
		var bt := String(d["type"])
		var bx := float(d["x"])
		var by := float(d["y"])
		var bz := float(d["z"])
		var rot := float(d["rotation"])
		var dx := cur.x - bx
		var dz := cur.y - bz
		var lx := dx * cos(rot) - dz * sin(rot)
		var lz := dx * sin(rot) + dz * cos(rot)
		var changed := false

		if bt == "bridge":
			var span_len := float(d.get("span_len", 10.6))
			var y_a := float(d.get("y_a", by))
			var y_b := float(d.get("y_b", by))
			var arch := float(d.get("arch_rise", 0.5))
			var t := clampf((lz + span_len * 0.5) / span_len, 0.0, 1.0)
			var deck_y := lerpf(y_a, y_b, t) + sin(t * PI) * arch + 0.18
			if absf(lz) <= span_len * 0.5 - 0.35 and absf(lx) <= 2.35 and feet_y >= deck_y - 0.9:
				if absf(lx) <= 1.52 and feet_y >= deck_y - 0.35:
					if lx > 1.25:
						lx = 1.25
						changed = true
						hit_kind = "railing"
					elif lx < -1.25:
						lx = -1.25
						changed = true
						hit_kind = "railing"
				elif lx > 1.52 and lx < 1.88:
					lx = 1.88
					changed = true
					hit_kind = "railing"
				elif lx < -1.52 and lx > -1.88:
					lx = -1.88
					changed = true
					hit_kind = "railing"
			elif absf(lz) <= span_len * 0.5 + 0.4 and absf(lx) <= 2.3:
				for sx in [-1.52, 1.52]:
					var r_res := _push_local_box(lx, lz, sx, 0.0, 0.18, span_len * 0.5, player_radius)
					if bool(r_res["hit"]):
						lx = float(r_res["lx"])
						lz = float(r_res["lz"])
						changed = true
						hit_kind = "railing"
		elif bt == "viewpoint":
			if feet_y >= by + 0.95 and absf(lx) <= 2.15 and absf(lz) <= 2.15:
				if lx > 1.80:
					lx = 1.80
					changed = true
					hit_kind = "railing"
				elif lx < -1.80:
					lx = -1.80
					changed = true
					hit_kind = "railing"
				if lz < -1.80:
					lz = -1.80
					changed = true
					hit_kind = "railing"
			else:
				for px in [-2.1, 2.1]:
					for pz in [-2.1, 2.1]:
						var p_res := _push_local_circle(lx, lz, px, pz, 0.28 + player_radius)
						if bool(p_res["hit"]):
							lx = float(p_res["lx"])
							lz = float(p_res["lz"])
							changed = true
							hit_kind = "building"
		elif bt == "trailhead":
			for sx in [-1.8, 1.8]:
				var t_res := _push_local_circle(lx, lz, sx, 0.0, 0.46 + player_radius)
				if bool(t_res["hit"]):
					lx = float(t_res["lx"])
					lz = float(t_res["lz"])
					changed = true
					hit_kind = "building"
		elif bt == "billboard":
			for sx in [-2.2, 2.2]:
				var b_res := _push_local_circle(lx, lz, sx, 0.0, 0.30 + player_radius)
				if bool(b_res["hit"]):
					lx = float(b_res["lx"])
					lz = float(b_res["lz"])
					changed = true
					hit_kind = "building"
		elif bt == "crag":
			var c_res := _push_local_box(lx, lz, 0.0, -1.2, 1.15, 0.25, player_radius)
			if bool(c_res["hit"]):
				lx = float(c_res["lx"])
				lz = float(c_res["lz"])
				changed = true
				hit_kind = "building"
		elif bt == "hut":
			var h_res := _push_local_box(lx, lz, 0.0, 0.0, 3.05, 3.35, player_radius)
			if bool(h_res["hit"]):
				lx = float(h_res["lx"])
				lz = float(h_res["lz"])
				changed = true
				hit_kind = "building"
		elif bt == "casino":
			var ca_res := _push_local_box(lx, lz, 0.0, 0.0, 6.45, 5.45, player_radius)
			if bool(ca_res["hit"]):
				lx = float(ca_res["lx"])
				lz = float(ca_res["lz"])
				changed = true
				hit_kind = "building"
		elif bt == "parking":
			var pk_res := _push_local_box(lx, lz, 0.0, 0.0, 5.95, 4.75, player_radius)
			if bool(pk_res["hit"]):
				lx = float(pk_res["lx"])
				lz = float(pk_res["lz"])
				changed = true
				hit_kind = "building"
		elif bt == "gondola":
			var go_res := _push_local_box(lx, lz, 0.0, 0.0, 2.75, 2.75, player_radius)
			if bool(go_res["hit"]):
				lx = float(go_res["lx"])
				lz = float(go_res["lz"])
				changed = true
				hit_kind = "building"
		elif bt == "skywalk" and feet_y < by + 2.0:
			var sk_res := _push_local_box(lx, lz, 0.0, 0.0, 2.25, 2.25, player_radius)
			if bool(sk_res["hit"]):
				lx = float(sk_res["lx"])
				lz = float(sk_res["lz"])
				changed = true
				hit_kind = "building"

		if changed:
			cur = _local_to_world_2d(bx, bz, rot, lx, lz)

	return {"pos": cur, "hit_kind": hit_kind}

func is_on_bridge(x: float, z: float) -> bool:
	for inst in instances:
		var d: Dictionary = inst["data"]
		if d["type"] != "bridge":
			continue
		var rot := float(d["rotation"])
		var dx := x - float(d["x"])
		var dz := z - float(d["z"])
		var lx := dx * cos(rot) - dz * sin(rot)
		var lz := dx * sin(rot) + dz * cos(rot)
		var span_len := float(d.get("span_len", 10.6))
		if absf(lx) <= 2.6 and absf(lz) <= span_len * 0.5 + 1.4:
			return true
	return false

func _find_nearest_cliff_top(x: float, z: float) -> Array:
	var base_y := terrain_ref.get_terrain_height(x, z)
	var best := [x, base_y + 14.0, z]
	var best_gain := 0.0
	for r in range(10, 42, 4):
		for a_idx in range(12):
			var a := float(a_idx) * TAU / 12.0
			var tx := x + cos(a) * float(r)
			var tz := z + sin(a) * float(r)
			var ty := terrain_ref.get_terrain_height(tx, tz)
			var gain := ty - base_y
			if gain > best_gain and gain >= 8.0:
				best_gain = gain
				best = [tx, ty, tz]
	return best

func _find_gondola_upper(x: float, z: float) -> Array:
	var base_y := terrain_ref.get_terrain_height(x, z)
	var best := [x, base_y + 22.0, z - 55.0]
	var best_score := -999.0
	for dist in range(44, 96, 12):
		for a_idx in range(16):
			var a := float(a_idx) * TAU / 16.0
			var tx := x + cos(a) * float(dist)
			var tz := z + sin(a) * float(dist)
			if absf(tx) > TerrainMath.PLAY_LIMIT - 20.0 or absf(tz) > TerrainMath.PLAY_LIMIT - 20.0 or terrain_ref.is_water_at(tx, tz):
				continue
			var ty := terrain_ref.get_terrain_height(tx, tz)
			if ty - base_y > best_score:
				best_score = ty - base_y
				best = [tx, ty, tz]
	return best

func _recalc_scenic_scores() -> void:
	var all := get_placed()
	for inst in instances:
		var d: Dictionary = inst["data"]
		if d["type"] == "viewpoint":
			d["scenic_score"] = _compute_scenic_score(float(d["x"]), float(d["z"]), all)

func _compute_scenic_score(x: float, z: float, all: Array) -> int:
	var score := 40.0
	var y := terrain_ref.get_terrain_height(x, z)
	score += clampf((y - 10.0) * 0.75, 0.0, 24.0)
	for lm in TerrainMath.LANDMARKS:
		var p: Vector3 = lm["pos"]
		var d := Vector2(p.x - x, p.z - z).length()
		if d < 85.0:
			score += (1.0 - d / 85.0) * 26.0
	for b in all:
		var d := Vector2(float(b["x"]) - x, float(b["z"]) - z).length()
		if b["type"] == "casino" and d < 95.0:
			score -= 32.0
		elif b["type"] == "billboard" and d < 75.0:
			score -= 22.0
		elif b["type"] in ["parking", "skywalk"] and d < 70.0:
			score -= 14.0
	return clampi(int(round(score)), 5, 100)

func _create_building_mesh(data: Dictionary) -> Dictionary:
	var root := Node3D.new()
	root.position = Vector3(data["x"], data["y"], data["z"])
	root.rotation.y = float(data["rotation"])

	var plank_alb: Texture2D = load("res://assets/textures/wood_planks_albedo.png")
	var plank_nrm: Texture2D = load("res://assets/textures/wood_planks_normal.png")
	var plank_orm: Texture2D = load("res://assets/textures/wood_planks_orm.png")
	var stone_alb: Texture2D = load("res://assets/textures/stone_wall_albedo.png")
	var stone_nrm: Texture2D = load("res://assets/textures/stone_wall_normal.png")
	var stone_orm: Texture2D = load("res://assets/textures/stone_wall_orm.png")

	var wood := StandardMaterial3D.new()
	wood.albedo_texture = plank_alb
	wood.normal_enabled = true
	wood.normal_texture = plank_nrm
	wood.normal_scale = 1.15
	wood.ao_enabled = true
	wood.ao_texture = plank_orm
	wood.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	wood.roughness_texture = plank_orm
	wood.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	wood.albedo_color = Color(1.08, 0.96, 0.84)
	wood.uv1_triplanar = true
	wood.uv1_scale = Vector3(0.42, 0.42, 0.42)
	wood.roughness = 0.88

	var dark_wood := StandardMaterial3D.new()
	dark_wood.albedo_texture = plank_alb
	dark_wood.normal_enabled = true
	dark_wood.normal_texture = plank_nrm
	dark_wood.normal_scale = 1.2
	dark_wood.ao_enabled = true
	dark_wood.ao_texture = plank_orm
	dark_wood.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	dark_wood.roughness_texture = plank_orm
	dark_wood.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	dark_wood.albedo_color = Color(0.68, 0.56, 0.46)
	dark_wood.uv1_triplanar = true
	dark_wood.uv1_scale = Vector3(0.42, 0.42, 0.42)
	dark_wood.roughness = 0.90

	var stone := StandardMaterial3D.new()
	stone.albedo_texture = stone_alb
	stone.normal_enabled = true
	stone.normal_texture = stone_nrm
	stone.normal_scale = 1.25
	stone.ao_enabled = true
	stone.ao_texture = stone_orm
	stone.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	stone.roughness_texture = stone_orm
	stone.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	stone.albedo_color = Color(1.02, 1.02, 1.04)
	stone.uv1_triplanar = true
	stone.uv1_scale = Vector3(0.32, 0.32, 0.32)
	stone.roughness = 0.92

	var forged_iron := StandardMaterial3D.new()
	forged_iron.albedo_color = Color(0.22, 0.23, 0.25)
	forged_iron.metallic = 0.84
	forged_iron.roughness = 0.44

	var lantern_glass := StandardMaterial3D.new()
	lantern_glass.albedo_color = Color(1.0, 0.90, 0.58)
	lantern_glass.emission_enabled = true
	lantern_glass.emission = Color(1.0, 0.68, 0.22)
	lantern_glass.emission_energy_multiplier = 0.65

	var btype: String = data["type"]

	if btype == "trailhead":
		var th_lights: Array[OmniLight3D] = []
		for sx in [-1.8, 1.8]:
			_box_or_cyl(root, "box", Vector3(0.68, 1.5, 0.68), stone, Vector3(sx, -0.25, 0))
			_box_or_cyl(root, "cyl", Vector3(0.20, 4.4, 0.20), wood, Vector3(sx, 2.0, 0))
			_box_or_cyl(root, "box", Vector3(0.46, 0.14, 0.46), forged_iron, Vector3(sx, 0.52, 0))
			_box_or_cyl(root, "box", Vector3(0.44, 0.14, 0.44), forged_iron, Vector3(sx, 3.62, 0))
			_add_line_seg(root, Vector3(sx, 2.7, 0.0), Vector3(sx * 0.45, 3.65, 0.0), 0.11, dark_wood)
		_box_or_cyl(root, "box", Vector3(4.8, 0.42, 0.45), wood, Vector3(0, 3.8, 0))
		var sroof := MeshInstance3D.new()
		var spm := PrismMesh.new()
		spm.size = Vector3(5.2, 1.15, 1.8)
		sroof.mesh = spm
		sroof.material_override = dark_wood
		sroof.position = Vector3(0.0, 5.15, 0.0)
		root.add_child(sroof)
		var lbl := Label3D.new()
		lbl.text = "TRAILHEAD\nWELCOME HIKERS"
		lbl.font_size = 42
		lbl.modulate = Color(1.0, 0.94, 0.72)
		lbl.position = Vector3(0, 4.35, 0.18)
		root.add_child(lbl)
		_box_or_cyl(root, "box", Vector3(2.8, 1.05, 0.20), dark_wood, Vector3(0, 4.35, 0))
		_add_cairn(root, Vector3(-2.6, 0.0, 0.85), stone)
		th_lights.append(_add_lantern(root, Vector3(1.8, 3.25, 0.34), forged_iron, lantern_glass))
		return {"root": root, "anim": func(_dt: float, _el: float, night: bool):
			lantern_glass.emission_energy_multiplier = 2.6 if night else 0.55
			for l in th_lights:
				l.light_energy = 3.2 if night else 0.35}

	if btype == "bridge":
		var span_len := float(data.get("span_len", 10.6))
		var y_a := float(data.get("y_a", data["y"]))
		var y_b := float(data.get("y_b", data["y"]))
		var arch_rise := float(data.get("arch_rise", 0.55))
		var base_y := float(data["y"])
		var segs := clampi(int(round(span_len / 2.6)), 5, 16)
		var half_span := span_len * 0.5

		# Individual transverse wooden deck planks (~0.42m spacing)
		var plank_count := maxi(16, int(round(span_len / 0.42)))
		for p_i in range(plank_count):
			var pt := (float(p_i) + 0.5) / float(plank_count)
			var pz := -half_span + pt * span_len
			var pt_n := clampf(pt + 0.01, 0.0, 1.0)
			var py := lerpf(y_a, y_b, pt) + sin(pt * PI) * arch_rise - base_y
			var py_n := lerpf(y_a, y_b, pt_n) + sin(pt_n * PI) * arch_rise - base_y
			var p_pitch := -atan2(py_n - py, 0.01 * span_len)
			var plank := MeshInstance3D.new()
			var pbm := BoxMesh.new()
			pbm.size = Vector3(3.45, 0.14, 0.36)
			plank.mesh = pbm
			plank.material_override = wood
			plank.position = Vector3(0.0, py + 0.10, pz)
			plank.rotation.x = p_pitch
			root.add_child(plank)

		for i in range(segs):
			var t0 := float(i) / float(segs)
			var t1 := float(i + 1) / float(segs)
			var tm := (t0 + t1) * 0.5
			var z0 := -half_span + t0 * span_len
			var z1 := -half_span + t1 * span_len
			var y0 := lerpf(y_a, y_b, t0) + sin(t0 * PI) * arch_rise - base_y
			var y1 := lerpf(y_a, y_b, t1) + sin(t1 * PI) * arch_rise - base_y
			var ym := (y0 + y1) * 0.5
			var zm := (z0 + z1) * 0.5
			var seg_len := Vector2(z1 - z0, y1 - y0).length()
			var seg_pitch := -atan2(y1 - y0, z1 - z0)

			# Twin curved structural timber stringers beneath planks
			for bx in [-1.15, 1.15]:
				var beam := MeshInstance3D.new()
				var bm := BoxMesh.new()
				bm.size = Vector3(0.28, 0.28, seg_len + 0.14)
				beam.mesh = bm
				beam.material_override = dark_wood
				beam.position = Vector3(bx, ym - 0.10, zm)
				beam.rotation.x = seg_pitch
				root.add_child(beam)

			for sx in [-1.52, 1.52]:
				# Top & mid timber handrails
				var rail := MeshInstance3D.new()
				var rm := BoxMesh.new()
				rm.size = Vector3(0.20, 0.14, seg_len + 0.12)
				rail.mesh = rm
				rail.material_override = wood
				rail.position = Vector3(sx, ym + 0.98, zm)
				rail.rotation.x = seg_pitch
				root.add_child(rail)

				var post_y := y0
				_box_or_cyl(root, "box", Vector3(0.16, 1.12, 0.16), dark_wood, Vector3(sx, post_y + 0.54, z0))
				# Diagonal truss X-bracing between guardrail posts
				var p0_bot := Vector3(sx, y0 + 0.18, z0)
				var p0_top := Vector3(sx, y0 + 0.92, z0)
				var p1_bot := Vector3(sx, y1 + 0.18, z1)
				var p1_top := Vector3(sx, y1 + 0.92, z1)
				_add_line_seg(root, p0_bot, p1_top, 0.045, dark_wood)
				_add_line_seg(root, p0_top, p1_bot, 0.045, dark_wood)

			# Cross-tie beams below stringers
			_box_or_cyl(root, "box", Vector3(3.65, 0.20, 0.28), dark_wood, Vector3(0.0, y0 - 0.28, z0))

			# Riverbed timber pilings on wider crossings
			if span_len > 16.0 and (i == segs / 3 or i == (2 * segs) / 3):
				var pile_top := lerpf(y_a, y_b, tm) + sin(tm * PI) * arch_rise - base_y - 0.18
				var pile_bot := (TerrainMath.WATER_Y - 4.2) - base_y
				var pile_h := maxf(2.0, pile_top - pile_bot)
				for sx in [-1.25, 1.25]:
					_box_or_cyl(root, "cyl", Vector3(0.20, pile_h, 0.22), dark_wood, Vector3(sx, pile_bot + pile_h * 0.5, zm))

		# Final right-end rail posts & stepped 2-tier stone masonry abutments
		var y_end := y_b - base_y
		for sx in [-1.52, 1.52]:
			_box_or_cyl(root, "box", Vector3(0.16, 1.12, 0.16), dark_wood, Vector3(sx, y_end + 0.54, half_span))
			_box_or_cyl(root, "box", Vector3(0.22, 0.12, 0.22), forged_iron, Vector3(sx, (y_a - base_y) + 0.18, -half_span))
			_box_or_cyl(root, "box", Vector3(0.22, 0.12, 0.22), forged_iron, Vector3(sx, y_end + 0.18, half_span))
		for end_pair in [[y_a - base_y, -half_span + 0.65], [y_b - base_y, half_span - 0.65]]:
			var ey: float = end_pair[0]
			var ez: float = end_pair[1]
			_box_or_cyl(root, "box", Vector3(4.2, 1.1, 1.8), stone, Vector3(0.0, ey - 0.45, ez))
			_box_or_cyl(root, "box", Vector3(4.6, 3.2, 2.2), stone, Vector3(0.0, ey - 2.35, ez))
		var br_lights: Array[OmniLight3D] = []
		br_lights.append(_add_lantern(root, Vector3(1.52, (y_a - base_y) + 1.05, -half_span + 0.15), forged_iron, lantern_glass))
		br_lights.append(_add_lantern(root, Vector3(-1.52, y_end + 1.05, half_span - 0.15), forged_iron, lantern_glass))
		return {"root": root, "anim": func(_dt: float, _el: float, night: bool):
			lantern_glass.emission_energy_multiplier = 2.6 if night else 0.55
			for l in br_lights:
				l.light_energy = 3.0 if night else 0.30}

	if btype == "viewpoint":
		# Individual planked wooden deck boards on timber joists
		for b_i in range(8):
			var pz := -2.1 + float(b_i) * 0.60
			_box_or_cyl(root, "box", Vector3(4.8, 0.16, 0.54), wood, Vector3(0, 1.42, pz))
		for jx in [-1.9, 0.0, 1.9]:
			_box_or_cyl(root, "box", Vector3(0.24, 0.24, 4.7), dark_wood, Vector3(jx, 1.22, 0))
		for px in [-2.1, 2.1]:
			for pz in [-2.1, 2.1]:
				_box_or_cyl(root, "cyl", Vector3(0.15, 4.8, 0.15), dark_wood, Vector3(px, -0.85, pz))
				_box_or_cyl(root, "box", Vector3(0.14, 1.05, 0.14), dark_wood, Vector3(px, 1.95, pz))
				_box_or_cyl(root, "box", Vector3(0.20, 0.12, 0.20), forged_iron, Vector3(px, 1.48, pz))
		# 3-sided log perimeter guardrails
		for sx in [-2.1, 2.1]:
			_box_or_cyl(root, "box", Vector3(0.14, 0.12, 4.3), wood, Vector3(sx, 2.42, 0.0))
			_box_or_cyl(root, "box", Vector3(0.10, 0.10, 4.3), dark_wood, Vector3(sx, 1.95, 0.0))
		_box_or_cyl(root, "box", Vector3(4.3, 0.14, 0.14), wood, Vector3(0.0, 2.42, -2.1))
		# Planked wooden entrance steps descending the open +Z front
		for st_i in range(4):
			var st_t := float(st_i) / 3.0
			var st_z := lerpf(2.55, 4.05, st_t)
			var st_y := lerpf(1.16, 0.20, st_t)
			_box_or_cyl(root, "box", Vector3(2.35, 0.14, 0.48), wood, Vector3(0.0, st_y, st_z))
		for sx in [-1.12, 1.12]:
			_add_line_seg(root, Vector3(sx, 1.32, 2.25), Vector3(sx, 0.10, 4.25), 0.10, dark_wood)
		# Planked park bench with backrest
		_box_or_cyl(root, "box", Vector3(2.0, 0.12, 0.55), wood, Vector3(-0.9, 1.82, 1.1))
		_box_or_cyl(root, "box", Vector3(2.0, 0.42, 0.10), dark_wood, Vector3(-0.9, 2.15, 1.35))
		var brass := StandardMaterial3D.new()
		brass.albedo_color = Color(0.88, 0.70, 0.14)
		brass.metallic = 0.85
		brass.roughness = 0.22
		_box_or_cyl(root, "cyl", Vector3(0.10, 1.20, 0.12), brass, Vector3(1.1, 2.02, -1.3))
		for bx in [-0.08, 0.08]:
			var btube := MeshInstance3D.new()
			var btm := CylinderMesh.new()
			btm.top_radius = 0.06
			btm.bottom_radius = 0.08
			btm.height = 0.52
			btube.mesh = btm
			btube.material_override = brass
			btube.position = Vector3(1.1 + bx, 2.66, -1.32)
			btube.rotation.x = PI * 0.45
			root.add_child(btube)
		_add_cairn(root, Vector3(2.5, 0.0, 2.65), stone)
		var vp_lamp := _add_lantern(root, Vector3(-2.1, 2.52, 2.05), forged_iron, lantern_glass)
		return {"root": root, "anim": func(_dt: float, _el: float, night: bool):
			lantern_glass.emission_energy_multiplier = 2.6 if night else 0.55
			vp_lamp.light_energy = 2.8 if night else 0.30}

	if btype == "crag":
		var p1 := StandardMaterial3D.new()
		p1.albedo_color = Color(0.92, 0.36, 0.08)
		var p2 := StandardMaterial3D.new()
		p2.albedo_color = Color(0.06, 0.54, 0.82)
		_box_or_cyl(root, "box", Vector3(1.7, 0.28, 1.3), p1, Vector3(-0.8, 0.18, 0.6))
		_box_or_cyl(root, "box", Vector3(1.5, 0.28, 1.3), p2, Vector3(0.9, 0.18, 0.2))
		_box_or_cyl(root, "box", Vector3(2.2, 1.4, 0.22), wood, Vector3(0, 0.7, -1.2))
		if data.has("cliff_anchor"):
			var ca: Array = data["cliff_anchor"]
			var target := (Vector3(ca[0], ca[1], ca[2]) - root.position).rotated(Vector3.UP, -root.rotation.y)
			var rope_mat := StandardMaterial3D.new()
			rope_mat.albedo_color = Color(0.98, 0.82, 0.12)
			rope_mat.emission_enabled = true
			rope_mat.emission = Color(0.85, 0.65, 0.08)
			rope_mat.emission_energy_multiplier = 0.35
			var mid := target * 0.5 + Vector3(0, 2.0, 0)
			_add_line_seg(root, Vector3(0, 0.6, 0), mid, 0.08, rope_mat)
			_add_line_seg(root, mid, target, 0.08, rope_mat)
		return {"root": root}

	if btype == "hut":
		# Textured masonry stone plinth & timber cabin walls
		_box_or_cyl(root, "box", Vector3(6.0, 2.7, 6.6), stone, Vector3(0, -0.55, 0))
		_box_or_cyl(root, "box", Vector3(5.6, 1.5, 6.2), wood, Vector3(0, 1.50, 0))
		for cx in [-2.85, 2.85]:
			for cz in [-3.15, 3.15]:
				_box_or_cyl(root, "box", Vector3(0.28, 2.4, 0.28), dark_wood, Vector3(cx, 1.25, cz))
		# Stone chimney stack with forged iron rain cap
		_box_or_cyl(root, "box", Vector3(1.05, 5.2, 1.05), stone, Vector3(-1.85, 2.9, -1.65))
		_box_or_cyl(root, "box", Vector3(1.25, 0.25, 1.25), stone, Vector3(-1.85, 5.55, -1.65))
		_box_or_cyl(root, "box", Vector3(1.05, 0.08, 1.05), forged_iron, Vector3(-1.85, 5.90, -1.65))
		_add_cairn(root, Vector3(2.75, 0.0, 4.10), stone)
		# Overhanging gable roof + exposed wooden rafters
		var roof := MeshInstance3D.new()
		var pm := PrismMesh.new()
		pm.size = Vector3(7.0, 3.8, 7.8)
		roof.mesh = pm
		roof.material_override = dark_wood
		roof.position = Vector3(0, 3.7, 0)
		root.add_child(roof)
		for rz in [-3.4, -1.7, 0.0, 1.7, 3.4]:
			_add_line_seg(root, Vector3(0.0, 5.45, rz), Vector3(-3.55, 1.85, rz), 0.10, wood)
			_add_line_seg(root, Vector3(0.0, 5.45, rz), Vector3(3.55, 1.85, rz), 0.10, wood)
		# Front timber porch deck & rail
		_box_or_cyl(root, "box", Vector3(4.6, 0.22, 1.9), wood, Vector3(0.0, 0.55, 4.05))
		for px in [-2.1, 2.1]:
			_box_or_cyl(root, "cyl", Vector3(0.12, 2.2, 0.12), dark_wood, Vector3(px, 1.4, 4.85))
		_box_or_cyl(root, "box", Vector3(4.4, 0.14, 0.14), wood, Vector3(0.0, 1.45, 4.85))
		# Recessed glowing timber-framed window panes
		var win_mat := StandardMaterial3D.new()
		win_mat.albedo_color = Color(1.0, 0.92, 0.55)
		win_mat.emission_enabled = true
		win_mat.emission = Color(0.98, 0.62, 0.12)
		win_mat.emission_energy_multiplier = 1.4
		for wx in [-1.5, 1.5]:
			_box_or_cyl(root, "box", Vector3(1.3, 1.0, 0.22), dark_wood, Vector3(wx, 1.75, 3.12))
			_box_or_cyl(root, "box", Vector3(1.05, 0.78, 0.25), win_mat, Vector3(wx, 1.75, 3.14))
		_box_or_cyl(root, "box", Vector3(1.1, 1.8, 0.22), dark_wood, Vector3(0.0, 1.35, 3.12))
		var lamp := OmniLight3D.new()
		lamp.light_color = Color(1.0, 0.75, 0.32)
		lamp.omni_range = 18.0
		lamp.light_energy = 1.2
		lamp.position = Vector3(0, 2.6, 4.3)
		root.add_child(lamp)
		return {"root": root, "anim": func(_dt: float, _el: float, night: bool):
			win_mat.emission_energy_multiplier = 3.2 if night else 0.5
			lamp.light_energy = 4.5 if night else 0.6}

	if btype == "casino":
		var purple := StandardMaterial3D.new()
		purple.albedo_color = Color(0.22, 0.08, 0.42)
		purple.metallic = 0.4
		purple.roughness = 0.32
		_box_or_cyl(root, "box", Vector3(12.8, 6.9, 10.8), purple, Vector3(0, 0.95, 0))
		_box_or_cyl(root, "box", Vector3(8.0, 13.0, 6.4), purple, Vector3(0, 10.5, -1.0))

		var pink_neon := StandardMaterial3D.new()
		pink_neon.albedo_color = Color(0.96, 0.25, 0.58)
		pink_neon.emission_enabled = true
		pink_neon.emission = Color(0.95, 0.20, 0.60)
		pink_neon.emission_energy_multiplier = 2.6
		var cyan_neon := StandardMaterial3D.new()
		cyan_neon.albedo_color = Color(0.14, 0.84, 0.94)
		cyan_neon.emission_enabled = true
		cyan_neon.emission = Color(0.06, 0.74, 0.90)
		cyan_neon.emission_energy_multiplier = 2.4

		_box_or_cyl(root, "box", Vector3(8.6, 0.7, 7.0), pink_neon, Vector3(0, 17.2, -1.0))
		_box_or_cyl(root, "box", Vector3(13.2, 0.55, 11.2), cyan_neon, Vector3(0, 4.4, 0))

		var marquee := Label3D.new()
		marquee.text = "MT. VEGAS\nCASINO & BUFFET"
		marquee.font_size = 64
		marquee.modulate = Color(1.0, 0.88, 0.22)
		marquee.position = Vector3(0, 6.6, 5.55)
		root.add_child(marquee)

		var beam_mat := StandardMaterial3D.new()
		beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		beam_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		beam_mat.albedo_color = Color(1.0, 0.90, 0.45, 0.22)
		var beams: Array[Node3D] = []
		for bx in [-2.6, 2.6]:
			var pivot := Node3D.new()
			pivot.position = Vector3(bx, 17.4, -1.0)
			var cone := CylinderMesh.new()
			cone.top_radius = 4.6
			cone.bottom_radius = 0.2
			cone.height = 46.0
			var bmi := MeshInstance3D.new()
			bmi.mesh = cone
			bmi.material_override = beam_mat
			bmi.position.y = 23.0
			pivot.add_child(bmi)
			root.add_child(pivot)
			beams.append(pivot)

		var glow := OmniLight3D.new()
		glow.light_color = Color(0.95, 0.28, 0.65)
		glow.omni_range = 42.0
		glow.light_energy = 4.0
		glow.position = Vector3(0, 7.8, 6.8)
		root.add_child(glow)

		return {"root": root, "anim": func(_dt: float, el: float, night: bool):
			pink_neon.emission_energy_multiplier = 1.8 + sin(el * 6.0) * 0.9
			cyan_neon.emission_energy_multiplier = 1.8 + cos(el * 5.0) * 0.8
			beams[0].rotation = Vector3(cos(el * 0.7) * 0.25, 0, sin(el * 1.1) * 0.45)
			beams[1].rotation = Vector3(-cos(el * 0.7) * 0.25, 0, -sin(el * 1.1) * 0.45)
			beam_mat.albedo_color.a = 0.32 if night else 0.08
			glow.light_energy = 8.0 if night else 2.2}

	if btype == "billboard":
		var steel := StandardMaterial3D.new()
		steel.albedo_color = Color(0.32, 0.36, 0.42)
		steel.metallic = 0.6
		for sx in [-2.2, 2.2]:
			_box_or_cyl(root, "cyl", Vector3(0.2, 8.4, 0.2), steel, Vector3(sx, 2.4, 0))
		var panel_mat := StandardMaterial3D.new()
		panel_mat.albedo_color = Color(0.36, 0.06, 0.40)
		panel_mat.emission_enabled = true
		panel_mat.emission = Color(0.85, 0.16, 0.65)
		panel_mat.emission_energy_multiplier = 1.2
		_box_or_cyl(root, "box", Vector3(6.8, 3.2, 0.35), panel_mat, Vector3(0, 6.8, 0))
		var ad := Label3D.new()
		ad.text = "ALL-YOU-CAN-EAT\nBUFFET $9.99!"
		ad.font_size = 54
		ad.modulate = Color(1.0, 0.92, 0.28)
		ad.position = Vector3(0, 6.8, 0.25)
		root.add_child(ad)
		return {"root": root, "anim": func(_dt: float, el: float, night: bool):
			ad.text = "SLOTS OPEN 24/7\nNO HIKING NEEDED!" if int(floor(el * 0.4)) % 2 == 1 else "ALL-YOU-CAN-EAT\nBUFFET $9.99!"
			panel_mat.emission_energy_multiplier = 2.0 if night else 0.8}

	if btype == "parking":
		var conc := StandardMaterial3D.new()
		conc.albedo_color = Color(0.42, 0.46, 0.50)
		_box_or_cyl(root, "box", Vector3(11.8, 2.8, 9.4), conc, Vector3(0, -0.9, 0))
		for tier in range(3):
			_box_or_cyl(root, "box", Vector3(11.8, 0.5, 9.4), conc, Vector3(0, 0.4 + float(tier) * 2.8, 0))
		var heli := Node3D.new()
		var hmat := StandardMaterial3D.new()
		hmat.albedo_color = Color(0.95, 0.22, 0.38)
		_box_or_cyl(heli, "box", Vector3(1.1, 0.9, 2.6), hmat, Vector3.ZERO)
		var rotor := MeshInstance3D.new()
		var rm := BoxMesh.new()
		rm.size = Vector3(4.0, 0.08, 0.25)
		rotor.mesh = rm
		rotor.position.y = 0.62
		heli.add_child(rotor)
		root.add_child(heli)
		return {"root": root, "anim": func(dt: float, el: float, _night: bool):
			rotor.rotation.y += dt * 24.0
			var a := el * 0.55
			heli.position = Vector3(cos(a) * 18.0, 22.0 + sin(el * 1.4) * 1.5, sin(a) * 18.0)
			heli.rotation.y = -a}

	if btype == "gondola":
		var steel := StandardMaterial3D.new()
		steel.albedo_color = Color(0.22, 0.26, 0.32)
		steel.metallic = 0.65
		var neon := StandardMaterial3D.new()
		neon.albedo_color = Color(0.95, 0.28, 0.65)
		neon.emission_enabled = true
		neon.emission = Color(0.95, 0.22, 0.62)
		neon.emission_energy_multiplier = 2.0
		_box_or_cyl(root, "box", Vector3(5.4, 6.2, 5.4), steel, Vector3(0, 0.7, 0))
		_box_or_cyl(root, "box", Vector3(5.8, 0.4, 5.8), neon, Vector3(0, 4.0, 0))

		var up: Array = data["upper_point"]
		var local_up := (Vector3(up[0], up[1], up[2]) - root.position).rotated(Vector3.UP, -root.rotation.y)
		_box_or_cyl(root, "box", Vector3(3.8, 8.0, 3.8), steel, local_up + Vector3(0, 1.6, 0))
		_box_or_cyl(root, "box", Vector3(4.2, 0.38, 4.2), neon, local_up + Vector3(0, 5.7, 0))

		var p_start := Vector3(0, 4.9, 0)
		var p_end := local_up + Vector3(0, 5.3, 0)
		_add_line_seg(root, p_start, p_end, 0.09, steel)

		var cabins: Array[Node3D] = []
		for i in range(3):
			var cab := Node3D.new()
			var cmat := StandardMaterial3D.new()
			var col := Color(0.06, 0.74, 0.90) if i % 2 == 0 else Color(0.95, 0.25, 0.62)
			cmat.albedo_color = col
			cmat.emission_enabled = true
			cmat.emission = col
			cmat.emission_energy_multiplier = 1.6
			_box_or_cyl(cab, "box", Vector3(1.5, 1.5, 1.5), cmat, Vector3(0, -1.1, 0))
			root.add_child(cab)
			cabins.append(cab)

		return {"root": root, "anim": func(_dt: float, el: float, _night: bool):
			for i in range(cabins.size()):
				var raw := fmod(el * 0.14 + float(i) / float(cabins.size()), 2.0)
				var t := raw if raw <= 1.0 else 2.0 - raw
				cabins[i].position = p_start.lerp(p_end, t)}

	# Neon Waterfall Skywalk
	var steel_s := StandardMaterial3D.new()
	steel_s.albedo_color = Color(0.14, 0.18, 0.24)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.45, 0.92, 0.98, 0.55)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var led := StandardMaterial3D.new()
	led.albedo_color = Color(0.96, 0.30, 0.68)
	led.emission_enabled = true
	led.emission = Color(0.95, 0.20, 0.62)
	led.emission_energy_multiplier = 2.4
	_box_or_cyl(root, "box", Vector3(4.4, 4.9, 4.4), steel_s, Vector3(0, -0.15, 0))
	_box_or_cyl(root, "box", Vector3(4.2, 0.28, 11.0), glass, Vector3(0, 2.4, -4.8))
	_box_or_cyl(root, "box", Vector3(4.4, 0.25, 11.2), led, Vector3(0, 2.2, -4.8))
	var flood := OmniLight3D.new()
	flood.light_color = Color(0.14, 0.85, 0.96)
	flood.omni_range = 32.0
	flood.light_energy = 3.5
	flood.position = Vector3(0, 2.8, -8.8)
	root.add_child(flood)
	return {"root": root, "anim": func(_dt: float, el: float, night: bool):
		led.emission_energy_multiplier = 1.6 + sin(el * 4.5) * 0.8
		flood.light_energy = 8.5 if night else 2.8}

func _box_or_cyl(parent: Node3D, kind: String, sz: Vector3, mat: Material, pos: Vector3) -> void:
	var mi := MeshInstance3D.new()
	if kind == "cyl":
		var cm := CylinderMesh.new()
		cm.top_radius = sz.x
		cm.bottom_radius = sz.z
		cm.height = sz.y
		cm.radial_segments = 12
		mi.mesh = cm
	else:
		var bm := BoxMesh.new()
		bm.size = sz
		mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)

func _add_line_seg(parent: Node3D, a: Vector3, b: Vector3, radius: float, mat: Material) -> void:
	var diff := b - a
	var len_v := diff.length()
	if len_v < 0.05:
		return
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = len_v
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.material_override = mat
	var dir := diff / len_v
	var up_v := Vector3.UP if absf(dir.y) < 0.98 else Vector3.FORWARD
	mi.transform.basis = Basis.looking_at(dir, up_v)
	mi.rotate_object_local(Vector3.RIGHT, PI * 0.5)
	mi.position = (a + b) * 0.5
	parent.add_child(mi)

func _add_lantern(parent: Node3D, pos: Vector3, iron_mat: Material, glass_mat: Material) -> OmniLight3D:
	_box_or_cyl(parent, "box", Vector3(0.06, 0.06, 0.26), iron_mat, pos + Vector3(0.0, 0.20, 0.10))
	_box_or_cyl(parent, "cyl", Vector3(0.11, 0.06, 0.14), iron_mat, pos + Vector3(0.0, 0.14, 0.18))
	_box_or_cyl(parent, "cyl", Vector3(0.08, 0.18, 0.08), glass_mat, pos + Vector3(0.0, 0.02, 0.18))
	_box_or_cyl(parent, "cyl", Vector3(0.10, 0.04, 0.10), iron_mat, pos + Vector3(0.0, -0.09, 0.18))
	var lamp := OmniLight3D.new()
	lamp.light_color = Color(1.0, 0.74, 0.34)
	lamp.omni_range = 13.0
	lamp.light_energy = 0.35
	lamp.position = pos + Vector3(0.0, 0.02, 0.22)
	parent.add_child(lamp)
	return lamp

func _add_cairn(parent: Node3D, pos: Vector3, stone_mat: Material) -> void:
	var stones := [
		{"sz": Vector3(0.54, 0.24, 0.48), "y": 0.12, "rot": 0.15},
		{"sz": Vector3(0.42, 0.20, 0.38), "y": 0.33, "rot": -0.35},
		{"sz": Vector3(0.32, 0.17, 0.29), "y": 0.50, "rot": 0.55},
		{"sz": Vector3(0.22, 0.14, 0.20), "y": 0.64, "rot": -0.20},
		{"sz": Vector3(0.14, 0.12, 0.13), "y": 0.76, "rot": 0.40}
	]
	for s_var in stones:
		var s: Dictionary = s_var
		var mi := MeshInstance3D.new()
		var sph := SphereMesh.new()
		sph.radius = 0.5
		sph.height = 1.0
		sph.radial_segments = 10
		sph.rings = 6
		mi.mesh = sph
		mi.material_override = stone_mat
		mi.position = pos + Vector3(0.0, float(s["y"]), 0.0)
		mi.rotation.y = float(s["rot"])
		mi.scale = s["sz"]
		parent.add_child(mi)

func reapply_terrain_pads() -> void:
	for inst in instances:
		var d: Dictionary = inst["data"]
		var bt := String(d["type"])
		if bt == "bridge":
			continue
		var bx := float(d["x"])
		var bz := float(d["z"])
		var by := float(d["y"])
		var def: Dictionary = CATALOG.get(bt, {})
		var rad := float(def.get("rad", 4.0))
		if bt in ["casino", "parking"]:
			terrain_ref.paint_surface(bx, bz, rad + 1.8, 4, by)
		elif bt in ["hut", "trailhead", "viewpoint"]:
			terrain_ref.paint_surface(bx, bz, rad + 1.0, 2, by, 0.72)

func demolish_near(x: float, z: float, radius: float = 10.0) -> Dictionary:
	var best_idx := -1
	var best_d := radius
	var p := Vector2(x, z)
	for i in range(instances.size()):
		var d_data: Dictionary = instances[i]["data"]
		var d: float
		if String(d_data["type"]) == "bridge" and d_data.has("end_a") and d_data.has("end_b"):
			var ea_arr: Array = d_data["end_a"]
			var eb_arr: Array = d_data["end_b"]
			var va := Vector2(float(ea_arr[0]), float(ea_arr[1]))
			var vb := Vector2(float(eb_arr[0]), float(eb_arr[1]))
			var ab := vb - va
			var t := clampf((p - va).dot(ab) / maxf(0.001, ab.length_squared()), 0.0, 1.0)
			d = p.distance_to(va + ab * t)
		else:
			d = Vector2(float(d_data["x"]) - x, float(d_data["z"]) - z).length()
		if d < best_d:
			best_d = d
			best_idx = i
	if best_idx == -1:
		return {}
	var removed: Dictionary = instances[best_idx]
	instances.remove_at(best_idx)
	(removed["root"] as Node).queue_free()
	nature_ref.restore_nature_for_reason(removed["data"]["id"])
	_recalc_scenic_scores()
	return removed["data"]

func set_day0_peek(enabled: bool) -> void:
	visible = not enabled

func update_buildings(dt: float, elapsed: float, is_night: bool) -> void:
	for inst in instances:
		var cb: Callable = inst["anim"]
		if cb.is_valid():
			cb.call(dt, elapsed, is_night)

func clear_all() -> void:
	for inst in instances:
		(inst["root"] as Node).queue_free()
	instances.clear()

func export_data() -> Array:
	return get_placed().duplicate(true)

func import_data(list: Array) -> void:
	clear_all()
	var max_id_num := 0
	for b in list:
		if not (b is Dictionary):
			continue
		var d: Dictionary = b
		if not CATALOG.has(String(d.get("type", ""))):
			continue
		var id_s := String(d.get("id", ""))
		var dash := id_s.rfind("-")
		if dash >= 0 and dash + 1 < id_s.length() and id_s.substr(dash + 1).is_valid_int():
			max_id_num = maxi(max_id_num, int(id_s.substr(dash + 1)))
		place_building(d["type"], float(d["x"]), float(d["z"]), float(d.get("rotation", 0.0)), d)
	next_id = maxi(next_id, max_id_num + 1)

func place_sliezsky_dom(x: float, z: float, yaw: float) -> Dictionary:
	var y := terrain_ref.get_terrain_height(x, z)
	var root := Node3D.new()
	root.position = Vector3(x, y, z)
	root.rotation.y = yaw

	var stone_mat := StandardMaterial3D.new()
	stone_mat.albedo_color = Color(0.56, 0.56, 0.55)
	stone_mat.roughness = 0.88
	var plaster_mat := StandardMaterial3D.new()
	plaster_mat.albedo_color = Color(0.86, 0.84, 0.79)
	plaster_mat.roughness = 0.82
	var roof_mat := StandardMaterial3D.new()
	roof_mat.albedo_color = Color(0.24, 0.25, 0.27)
	roof_mat.roughness = 0.55
	roof_mat.metallic = 0.35
	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.36, 0.24, 0.14)
	wood_mat.roughness = 0.86
	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.10, 0.16, 0.22)
	glass_mat.roughness = 0.08
	glass_mat.metallic = 0.72
	glass_mat.emission_enabled = true
	glass_mat.emission = Color(1.0, 0.76, 0.42)
	glass_mat.emission_energy_multiplier = 0.14

	# Stone foundation terrace overlooking Velické pleso (sunk deep into slope)
	var base := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(36.0, 10.0, 18.0)
	base.mesh = bm
	base.material_override = stone_mat
	base.position = Vector3(0.0, -3.6, 0.0)
	root.add_child(base)

	# Main hotel body (3 stories)
	var body := MeshInstance3D.new()
	var bdm := BoxMesh.new()
	bdm.size = Vector3(32.0, 10.5, 13.0)
	body.mesh = bdm
	body.material_override = plaster_mat
	body.position = Vector3(0.0, 6.4, -0.5)
	root.add_child(body)

	# Timber balcony strips facing the tarn (+Z)
	for floor_i in range(2):
		var bal := MeshInstance3D.new()
		var bal_m := BoxMesh.new()
		bal_m.size = Vector3(30.0, 1.1, 1.4)
		bal.mesh = bal_m
		bal.material_override = wood_mat
		bal.position = Vector3(0.0, 4.4 + float(floor_i) * 3.4, 6.4)
		root.add_child(bal)

	# Framed alpine hotel windows facing front & back
	for side_z in [-7.05, 6.05]:
		for row in range(3):
			for col in range(-5, 6):
				var frame := MeshInstance3D.new()
				var fm := BoxMesh.new()
				fm.size = Vector3(1.55, 1.48, 0.16)
				frame.mesh = fm
				frame.material_override = wood_mat
				frame.position = Vector3(float(col) * 2.6, 3.2 + float(row) * 3.1, side_z)
				root.add_child(frame)
				var win := MeshInstance3D.new()
				var wm := BoxMesh.new()
				wm.size = Vector3(1.30, 1.24, 0.20)
				win.mesh = wm
				win.material_override = glass_mat
				win.position = Vector3(float(col) * 2.6, 3.2 + float(row) * 3.1, side_z)
				root.add_child(win)

	# Iconic dark pitched alpine roof (two sloped slabs)
	for side in [-1.0, 1.0]:
		var rf := MeshInstance3D.new()
		var rm := BoxMesh.new()
		rm.size = Vector3(34.5, 0.65, 9.6)
		rf.mesh = rm
		rf.material_override = roof_mat
		rf.position = Vector3(0.0, 13.5, -0.5 + side * 3.6)
		rf.rotation.x = side * 0.44
		root.add_child(rf)

	# Wooden terrace railing
	var rail := MeshInstance3D.new()
	var rlm := BoxMesh.new()
	rlm.size = Vector3(35.6, 1.0, 0.25)
	rail.mesh = rlm
	rail.material_override = wood_mat
	rail.position = Vector3(0.0, 1.9, 8.7)
	root.add_child(rail)

	# Solid physics collision box
	var sb := StaticBody3D.new()
	sb.collision_layer = 2
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(33.0, 12.0, 14.0)
	cs.shape = bx
	cs.position = Vector3(0.0, 6.0, -0.5)
	sb.add_child(cs)
	root.add_child(sb)

	# Title sign facing trail
	var lbl := Label3D.new()
	lbl.text = "HORSKÝ HOTEL SLIEZSKY DOM  •  1670 m"
	lbl.font_size = 42
	lbl.pixel_size = 0.012
	lbl.modulate = Color(1.0, 0.94, 0.78)
	lbl.outline_size = 8
	lbl.outline_modulate = Color(0.08, 0.08, 0.08)
	lbl.position = Vector3(0.0, 11.2, 6.3)
	root.add_child(lbl)

	add_child(root)
	var data := {
		"id": "sliezsky_dom",
		"type": "hut",
		"name": "Sliezsky dom",
		"x": x, "y": y, "z": z,
		"rotation": yaw,
		"scenic_score": 100
	}
	instances.append({"data": data, "root": root, "anim": Callable()})
	return data

# A television mast in red and white bands over its technical building; only scenery, not one of the park's buildings
func place_transmitter(x: float, z: float, yaw: float, height: float) -> void:
	var root := Node3D.new()
	root.position = Vector3(x, terrain_ref.get_terrain_height(x, z), z)
	root.rotation.y = yaw
	var concrete := Color(0.66, 0.66, 0.63)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	LiftSystem._box(st, Vector3(0.0, 1.5, 0.0), Vector3(24.0, 13.0, 11.0), concrete)
	for floor_y in [2.4, 5.6]:
		LiftSystem._box(st, Vector3(0.0, floor_y, 0.0), Vector3(22.0, 1.1, 11.12), Color(0.12, 0.16, 0.19))
	LiftSystem._box(st, Vector3(0.0, 8.3, 0.0), Vector3(24.8, 0.6, 11.8), Color(0.25, 0.26, 0.28))
	for y in [30.0, 38.0, 46.0]: # galleries with aerials
		LiftSystem._box(st, Vector3(0.0, y, 0.0), Vector3(9.0, 0.5, 9.0), Color(0.50, 0.50, 0.50))
		for k in range(4):
			var a := k * PI * 0.5
			LiftSystem._box(st, Vector3(cos(a) * 4.0, y + 1.5, sin(a) * 4.0), Vector3(1.6, 2.2, 1.6), Color(0.88, 0.88, 0.86))
	var box := MeshInstance3D.new()
	box.mesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.8
	box.material_override = mat
	root.add_child(box)
	var parts := [[8.0, 50.0, 2.6, concrete]]
	var bands := 9
	for k in range(bands):
		var y0 := 50.0 + (height - 50.0) * k / bands
		parts.append([y0, 50.0 + (height - 50.0) * (k + 1) / bands, lerpf(1.7, 0.5, k / float(bands)), Color(0.74, 0.12, 0.10) if k % 2 == 0 else Color(0.92, 0.92, 0.90)])
	for part in parts:
		var tube := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = part[2]
		cyl.bottom_radius = part[2]
		cyl.height = part[1] - part[0]
		cyl.radial_segments = 16
		cyl.rings = 1
		tube.mesh = cyl
		var paint := StandardMaterial3D.new()
		paint.albedo_color = part[3]
		paint.roughness = 0.6
		tube.material_override = paint
		tube.position.y = (part[0] + part[1]) * 0.5
		root.add_child(tube)
	var sb := StaticBody3D.new()
	sb.collision_layer = 2
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(24.0, 13.0, 11.0)
	cs.shape = bx
	cs.position.y = 1.5
	sb.add_child(cs)
	root.add_child(sb)
	add_child(root)

func place_alpine_chata(x: float, z: float, yaw: float, title: String, elev_m: int, style: String = "chata") -> Dictionary:
	var y := terrain_ref.get_terrain_height(x, z)
	var root := Node3D.new()
	root.position = Vector3(x, y, z)
	root.rotation.y = yaw

	var stone_mat := StandardMaterial3D.new()
	stone_mat.albedo_color = Color(0.50, 0.50, 0.49)
	stone_mat.roughness = 0.90
	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.38, 0.24, 0.14) if style != "teryho" else Color(0.32, 0.20, 0.12)
	wood_mat.roughness = 0.86
	var plaster_mat := StandardMaterial3D.new()
	plaster_mat.albedo_color = Color(0.84, 0.80, 0.72) if style != "teryho" else Color(0.60, 0.58, 0.55)
	plaster_mat.roughness = 0.85
	var roof_mat := StandardMaterial3D.new()
	roof_mat.albedo_color = Color(0.48, 0.16, 0.14) if style in ["teryho", "zamkovskeho", "zbojnicka"] else Color(0.24, 0.25, 0.27)
	roof_mat.roughness = 0.55
	roof_mat.metallic = 0.25
	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.10, 0.15, 0.20)
	glass_mat.roughness = 0.10
	glass_mat.metallic = 0.65
	glass_mat.emission_enabled = true
	glass_mat.emission = Color(1.0, 0.78, 0.42)
	glass_mat.emission_energy_multiplier = 0.22
	var shutter_mat := StandardMaterial3D.new()
	shutter_mat.albedo_color = Color(0.62, 0.18, 0.14)
	shutter_mat.roughness = 0.75

	var w := 18.0 if style == "hrebienok" else (10.5 if style == "rainer" else 14.5)
	var d := 11.0 if style == "hrebienok" else (7.5 if style == "rainer" else 9.5)
	var h := 7.2 if style == "hrebienok" else (4.2 if style == "rainer" else 6.0)
	var small := style in ["rainer", "utulna"]
	if style == "utulna": # a log shelter
		w = 7.0
		d = 5.4
		h = 3.4

	# Foundation stone plinth sunk deep into alpine slope
	var base := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(w + 2.8, 6.0, d + 3.2)
	base.mesh = bm
	base.material_override = stone_mat
	base.position = Vector3(0.0, -2.1, 0.0)
	root.add_child(base)

	# Main cabin body
	var body := MeshInstance3D.new()
	var bdm := BoxMesh.new()
	bdm.size = Vector3(w, h, d)
	body.mesh = bdm
	body.material_override = stone_mat if style in ["teryho", "rainer"] else (wood_mat if style == "utulna" else plaster_mat)
	body.position = Vector3(0.0, 0.9 + h * 0.5, 0.0)
	root.add_child(body)

	# Timber upper band
	var band := MeshInstance3D.new()
	var bndm := BoxMesh.new()
	bndm.size = Vector3(w + 0.25, h * 0.34, d + 0.25)
	band.mesh = bndm
	band.material_override = wood_mat
	band.position = Vector3(0.0, 0.9 + h * 0.80, 0.0)
	root.add_child(band)

	# Steep pitched Tatras gable roof
	var rf_h := 3.6 if not small else 2.2
	var rf_len := sqrt((d * 0.5 + 1.1) * (d * 0.5 + 1.1) + rf_h * rf_h)
	var rf_ang := atan2(rf_h, d * 0.5 + 1.1)
	for side in [-1.0, 1.0]:
		var rf := MeshInstance3D.new()
		var rm := BoxMesh.new()
		rm.size = Vector3(w + 2.4, 0.45, rf_len)
		rf.mesh = rm
		rf.material_override = roof_mat
		rf.position = Vector3(0.0, 0.9 + h + rf_h * 0.45, side * (d * 0.26 + 0.35))
		rf.rotation.x = side * rf_ang
		root.add_child(rf)

	# Boarded gables under the two slabs
	var pitch := tan(rf_ang)
	var peak := rf_h * 0.45 + pitch * (d * 0.26 + 0.35) - 0.23 / cos(rf_ang)
	var gable := MeshInstance3D.new()
	var gm := PrismMesh.new()
	gm.size = Vector3(2.0 * peak / pitch, peak, w + 0.1)
	gable.mesh = gm
	gable.material_override = wood_mat
	gable.position = Vector3(0.0, 0.9 + h + peak * 0.5, 0.0)
	gable.rotation.y = PI * 0.5
	root.add_child(gable)

	# Windows with iconic Tatras red shutters
	var cols := maxi(2, int(w / 3.4))
	for side_z in [-(d * 0.5 + 0.08), d * 0.5 + 0.08]:
		for ci in range(cols):
			var wx := (float(ci) - float(cols - 1) * 0.5) * 3.0
			for wy_r in range(1 if small else 2):
				var wy := 2.6 + float(wy_r) * 2.4
				var frame := MeshInstance3D.new()
				var fm := BoxMesh.new()
				fm.size = Vector3(1.65, 1.35, 0.14)
				frame.mesh = fm
				frame.material_override = shutter_mat if style in ["teryho", "zbojnicka"] else wood_mat
				frame.position = Vector3(wx, wy, side_z)
				root.add_child(frame)
				var win := MeshInstance3D.new()
				var wm := BoxMesh.new()
				wm.size = Vector3(1.15, 1.05, 0.18)
				win.mesh = wm
				win.material_override = glass_mat
				win.position = Vector3(wx, wy, side_z)
				root.add_child(win)

	# Solid physics box
	var sb := StaticBody3D.new()
	sb.collision_layer = 2
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(w + 0.6, h + 3.0, d + 0.6)
	cs.shape = bx
	cs.position = Vector3(0.0, 0.9 + h * 0.5, 0.0)
	sb.add_child(cs)
	root.add_child(sb)

	# Hut nameboard facing front (+Z)
	var lbl := Label3D.new()
	lbl.text = "%s  •  %d m" % [title.to_upper(), elev_m]
	lbl.font_size = 38
	lbl.pixel_size = 0.009
	lbl.modulate = Color(1.0, 0.95, 0.80)
	lbl.outline_size = 7
	lbl.outline_modulate = Color(0.10, 0.08, 0.06)
	lbl.position = Vector3(0.0, 1.2 + h + 0.4, d * 0.5 + 0.85)
	root.add_child(lbl)

	add_child(root)
	var data := {
		"id": "chata_" + style,
		"type": "hut",
		"name": title,
		"x": x, "y": y, "z": z,
		"rotation": yaw,
		"scenic_score": 100
	}
	instances.append({"data": data, "root": root, "anim": Callable()})
	return data
