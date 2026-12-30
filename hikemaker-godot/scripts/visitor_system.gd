class_name VisitorSystem
extends Node3D

const CHARACTER_DIR := "res://assets/models/characters/"
const KIND_MODELS := {
	"hiker": ["visitor_hiker_m", "visitor_hiker_f"],
	"climber": ["visitor_climber"],
	"runner": ["visitor_casual"],
	"tourist": ["visitor_casual", "visitor_hiker_f"]
}

var visitors: Array[Dictionary] = []
var litter_nodes: Array[MeshInstance3D] = []
var terrain_ref: TerrainSystem
var buildings_ref: BuildingSystem = null
var day0_peek := false
var using_glb := false
var _visitor_scenes := {}
var _graph_rev := -1
var _node_map := {}
var _dirt_adj := {}

const REAL_RANGE := 420.0 # metres around the player where hikers walk on the real maps

func setup(terrain: TerrainSystem, buildings: BuildingSystem = null) -> void:
	terrain_ref = terrain
	buildings_ref = buildings
	for kind in KIND_MODELS:
		for model in KIND_MODELS[kind]:
			var path: String = CHARACTER_DIR + model + ".glb"
			if not _visitor_scenes.has(model) and ResourceLoader.exists(path):
				_visitor_scenes[model] = load(path) as PackedScene

func _v_mat(col: Color, rough: float = 0.80) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	return m

func _v_part(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, rot: Vector3 = Vector3.ZERO, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.scale = scl
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mi)
	return mi

func _create_visitor_node(kind: String) -> Dictionary:
	var root := Node3D.new()
	var palettes := {
		"hiker": [Color(0.32, 0.48, 0.30), Color(0.74, 0.36, 0.22), Color(0.28, 0.44, 0.58), Color(0.68, 0.52, 0.28), Color(0.62, 0.26, 0.26)],
		"climber": [Color(0.78, 0.38, 0.20), Color(0.76, 0.62, 0.24), Color(0.60, 0.24, 0.30)],
		"runner": [Color(0.28, 0.52, 0.56), Color(0.44, 0.56, 0.32), Color(0.68, 0.32, 0.36)],
		"tourist": [Color(0.64, 0.30, 0.36), Color(0.42, 0.38, 0.58), Color(0.76, 0.60, 0.28)]
	}
	var pal: Array = palettes[kind]
	var col: Color = pal[randi() % pal.size()]

	var yoke_mat := _v_mat(Color(0.18, 0.20, 0.24), 0.82)
	var strap_mat := _v_mat(Color(0.12, 0.14, 0.17), 0.86)
	var headlamp_light: OmniLight3D = null
	var headlamp_mat: StandardMaterial3D = null

	var models: Array = KIND_MODELS[kind].filter(func(m): return _visitor_scenes.get(m) != null)
	if not models.is_empty():
		var inst := (_visitor_scenes[models[randi() % models.size()]] as PackedScene).instantiate() as Node3D
		using_glb = true
		inst.scale = Vector3.ONE * randf_range(0.95, 1.03)
		root.add_child(inst)
		_dress_visitor(inst, col)
		var anim_p := _find_anim_player(inst)
		if anim_p != null:
			var aname := "Run" if kind == "runner" else "Walk"
			var anim := anim_p.get_animation(aname)
			anim.loop_mode = Animation.LOOP_LINEAR
			anim_p.play(aname)
			anim_p.seek(randf_range(0.0, anim.length), true)

		# Extra gear follows the bones; positions are in metres from the bone (Y up, Z forward)
		if kind == "climber":
			var hips := _bone_mount(inst, "Hips")
			var cb := CylinderMesh.new()
			cb.top_radius = 0.042
			cb.bottom_radius = 0.038
			cb.height = 0.10
			_v_part(hips, cb, yoke_mat, Vector3(0.10, 0.04, -0.14))
		elif kind == "tourist":
			var head := _bone_mount(inst, "Head")
			var straw := _v_mat(Color(0.84, 0.72, 0.48), 0.88)
			var brim := CylinderMesh.new()
			brim.top_radius = 0.20
			brim.bottom_radius = 0.21
			brim.height = 0.014
			_v_part(head, brim, straw, Vector3(0.0, 0.185, 0.0))
			var crown := CylinderMesh.new()
			crown.top_radius = 0.105
			crown.bottom_radius = 0.130
			crown.height = 0.10
			_v_part(head, crown, straw, Vector3(0.0, 0.235, 0.0))
		elif kind == "runner":
			var head := _bone_mount(inst, "Head")
			headlamp_mat = StandardMaterial3D.new()
			headlamp_mat.albedo_color = Color(0.24, 0.24, 0.26)
			headlamp_mat.emission_enabled = true
			headlamp_mat.emission = Color(1.0, 0.94, 0.54)
			headlamp_mat.emission_energy_multiplier = 0.0
			var band := CylinderMesh.new()
			band.top_radius = 0.126
			band.bottom_radius = 0.128
			band.height = 0.022
			_v_part(head, band, strap_mat, Vector3(0.0, 0.185, 0.0))
			var lm := SphereMesh.new()
			lm.radius = 0.022
			lm.height = 0.036
			_v_part(head, lm, headlamp_mat, Vector3(0.0, 0.185, 0.135))
			headlamp_light = OmniLight3D.new()
			headlamp_light.light_color = Color(1.0, 0.95, 0.65)
			headlamp_light.omni_range = 10.0
			headlamp_light.light_energy = 0.0
			headlamp_light.position = Vector3(0.0, 0.185, 0.32)
			head.add_child(headlamp_light)

		return {
			"root": root,
			"l_leg": null,
			"r_leg": null,
			"l_arm": null,
			"r_arm": null,
			"anim_player": anim_p,
			"lamp_mat": headlamp_mat,
			"lamp_light": headlamp_light
		}

	var jacket := _v_mat(col, 0.72)
	var skin := _v_mat(Color(0.92, 0.75, 0.62), 0.64)
	var hair_mat := _v_mat(Color(0.22, 0.15, 0.11), 0.85)
	var pants := _v_mat(Color(0.20, 0.25, 0.33), 0.86)
	var boot_mat := _v_mat(Color(0.32, 0.20, 0.12), 0.86)
	if kind == "tourist":
		jacket.emission_enabled = true
		jacket.emission = col
		jacket.emission_energy_multiplier = 0.20

	# Torso + shoulder yoke + belt (+Z is forward for visitors)
	var tm := CapsuleMesh.new()
	tm.radius = 0.165
	tm.height = 0.56
	_v_part(root, tm, jacket, Vector3(0.0, 1.02, 0.0), Vector3.ZERO, Vector3(1.12, 1.0, 0.74))
	var ym := CapsuleMesh.new()
	ym.radius = 0.16
	ym.height = 0.34
	_v_part(root, ym, yoke_mat, Vector3(0.0, 1.22, 0.0), Vector3(0.0, 0.0, PI * 0.5), Vector3(0.55, 1.15, 0.68))
	var bm := CylinderMesh.new()
	bm.top_radius = 0.16
	bm.bottom_radius = 0.165
	bm.height = 0.05
	_v_part(root, bm, strap_mat, Vector3(0.0, 0.78, 0.0), Vector3.ZERO, Vector3(1.06, 1.0, 0.76))

	# Neck, sculpted head, hair & headwear
	var nm := CylinderMesh.new()
	nm.top_radius = 0.055
	nm.bottom_radius = 0.065
	nm.height = 0.10
	_v_part(root, nm, skin, Vector3(0.0, 1.32, 0.0))

	var hm := SphereMesh.new()
	hm.radius = 0.125
	hm.height = 0.26
	_v_part(root, hm, skin, Vector3(0.0, 1.46, 0.0), Vector3.ZERO, Vector3(0.92, 1.04, 1.0))
	var hrm := SphereMesh.new()
	hrm.radius = 0.122
	hrm.height = 0.18
	_v_part(root, hrm, hair_mat, Vector3(0.0, 1.47, -0.025), Vector3.ZERO, Vector3(0.95, 0.95, 0.90))

	if kind == "hiker":
		var cap_m := SphereMesh.new()
		cap_m.radius = 0.128
		cap_m.height = 0.16
		_v_part(root, cap_m, yoke_mat, Vector3(0.0, 1.52, -0.01), Vector3.ZERO, Vector3(0.96, 0.92, 1.02))
		var brim_m := BoxMesh.new()
		brim_m.size = Vector3(0.18, 0.018, 0.11)
		_v_part(root, brim_m, yoke_mat, Vector3(0.0, 1.50, 0.13))
		var pm := BoxMesh.new()
		pm.size = Vector3(0.28, 0.40, 0.16)
		_v_part(root, pm, _v_mat(Color(0.26, 0.37, 0.23), 0.84), Vector3(0.0, 1.04, -0.20))
		var rm := CylinderMesh.new()
		rm.top_radius = 0.055
		rm.bottom_radius = 0.055
		rm.height = 0.30
		_v_part(root, rm, _v_mat(Color(0.64, 0.49, 0.28), 0.88), Vector3(0.0, 1.27, -0.20), Vector3(0.0, 0.0, PI * 0.5))
	elif kind == "climber":
		var sm := SphereMesh.new()
		sm.radius = 0.14
		sm.height = 0.18
		_v_part(root, sm, _v_mat(Color(0.98, 0.80, 0.08), 0.45), Vector3(0.0, 1.52, 0.0))
		var cb := CylinderMesh.new()
		cb.top_radius = 0.045
		cb.bottom_radius = 0.04
		cb.height = 0.11
		_v_part(root, cb, yoke_mat, Vector3(0.15, 0.72, -0.08))
	elif kind == "tourist":
		var hat_m := CylinderMesh.new()
		hat_m.top_radius = 0.21
		hat_m.bottom_radius = 0.21
		hat_m.height = 0.018
		_v_part(root, hat_m, _v_mat(Color(0.84, 0.72, 0.48), 0.88), Vector3(0.0, 1.52, 0.0))
		var gl_m := BoxMesh.new()
		gl_m.size = Vector3(0.14, 0.032, 0.03)
		_v_part(root, gl_m, strap_mat, Vector3(0.0, 1.47, 0.115))

	if kind == "runner":
		headlamp_mat = StandardMaterial3D.new()
		headlamp_mat.albedo_color = Color(1.0, 0.97, 0.76)
		headlamp_mat.emission_enabled = true
		headlamp_mat.emission = Color(1.0, 0.94, 0.54)
		headlamp_mat.emission_energy_multiplier = 0.0
		var lm := SphereMesh.new()
		lm.radius = 0.045
		lm.height = 0.08
		_v_part(root, lm, headlamp_mat, Vector3(0.0, 1.52, 0.125))
		headlamp_light = OmniLight3D.new()
		headlamp_light.light_color = Color(1.0, 0.95, 0.65)
		headlamp_light.omni_range = 10.0
		headlamp_light.light_energy = 0.0
		headlamp_light.position = Vector3(0.0, 1.52, 0.35)
		root.add_child(headlamp_light)

	# Articulated arms
	var arms: Array[Node3D] = []
	var arm_m := CapsuleMesh.new()
	arm_m.radius = 0.048
	arm_m.height = 0.46
	var hand_m := SphereMesh.new()
	hand_m.radius = 0.042
	hand_m.height = 0.084
	for sx in [-0.21, 0.21]:
		var apiv := Node3D.new()
		apiv.position = Vector3(sx, 1.24, 0.0)
		_v_part(apiv, arm_m, jacket, Vector3(0.0, -0.22, 0.0))
		_v_part(apiv, hand_m, skin, Vector3(0.0, -0.45, 0.0))
		root.add_child(apiv)
		arms.append(apiv)

	# Articulated legs + hiking boots (+Z forward)
	var legs: Array[Node3D] = []
	var cm := CapsuleMesh.new()
	cm.radius = 0.068
	cm.height = 0.68
	var boot_m := BoxMesh.new()
	boot_m.size = Vector3(0.11, 0.085, 0.21)
	for sx in [-0.095, 0.095]:
		var piv := Node3D.new()
		piv.position = Vector3(sx, 0.74, 0.0)
		_v_part(piv, cm, pants, Vector3(0.0, -0.34, 0.0))
		_v_part(piv, boot_m, boot_mat, Vector3(0.0, -0.695, 0.035))
		root.add_child(piv)
		legs.append(piv)

	return {
		"root": root,
		"l_leg": legs[0],
		"r_leg": legs[1],
		"l_arm": arms[0],
		"r_arm": arms[1],
		"anim_player": null,
		"lamp_mat": headlamp_mat,
		"lamp_light": headlamp_light
	}

func _find_anim_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for c in node.get_children():
		var found := _find_anim_player(c)
		if found != null:
			return found
	return null

# Node that follows a bone and measures in metres (the character skeletons are scaled 100x)
func _bone_mount(inst: Node, bone: String) -> Node3D:
	var skeleton := inst.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var attach := BoneAttachment3D.new()
	skeleton.add_child(attach)
	attach.bone_name = bone
	var mount := Node3D.new()
	mount.scale = Vector3.ONE * 0.01
	attach.add_child(mount)
	return mount

# Random skin, hair and clothes. The surfaces are named by role, see tools/fetch_character_models.py
func _dress_visitor(inst: Node, jacket: Color) -> void:
	var pants: Array[Color] = [Color(0.28, 0.31, 0.36), Color(0.40, 0.35, 0.28), Color(0.28, 0.34, 0.27), Color(0.44, 0.39, 0.31), Color(0.34, 0.30, 0.26)]
	var hair: Array[Color] = [Color(0.24, 0.16, 0.11), Color(0.38, 0.25, 0.15), Color(0.16, 0.13, 0.11), Color(0.50, 0.36, 0.20), Color(0.44, 0.22, 0.13)]
	var skin: Array[Color] = [Color(0.76, 0.58, 0.46), Color(0.70, 0.52, 0.40), Color(0.82, 0.64, 0.52), Color(0.73, 0.55, 0.43)]
	var colors := {"Top": jacket, "Pants": pants.pick_random(), "Hair": hair.pick_random(), "Skin": skin.pick_random()}
	for node in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for si in range(mi.mesh.get_surface_count()):
			var src := mi.mesh.surface_get_material(si) as StandardMaterial3D
			if src != null and colors.has(src.resource_name):
				var dup := src.duplicate() as StandardMaterial3D
				dup.albedo_color = colors[src.resource_name]
				mi.set_surface_override_material(si, dup)

func sync_population(nodes: Array, edges: Array, buildings: Array, vegas_index: int, trail_stats: Dictionary) -> Dictionary:
	var dirt_edges := edges.filter(func(e): return e["surface"] == "dirt")
	var trailheads := buildings.filter(func(b): return b["type"] == "trailhead")
	var viewpoints := buildings.filter(func(b): return b["type"] == "viewpoint")
	var crags := buildings.filter(func(b): return b["type"] == "crag")
	var huts := buildings.filter(func(b): return b["type"] == "hut")
	var vegas_blds := buildings.filter(func(b): return b["type"] in ["casino", "billboard", "parking", "gondola", "skywalk"])

	var t_hikers := mini(14, 3 + trailheads.size() * 3 + viewpoints.size() * 2 + dirt_edges.size() / 18) if not dirt_edges.is_empty() else 0
	var t_climbers := mini(10, crags.size() * 3)
	var runner_ok := not huts.is_empty() or int(trail_stats["high_meters"]) > 60 or bool(trail_stats["has_loop"])
	var t_runners := mini(4, 1 + huts.size() + (1 if bool(trail_stats["has_loop"]) else 0)) if (runner_ok and dirt_edges.size() > 2) else 0
	var t_tourists := mini(26, vegas_blds.size() * 4 + vegas_index / 10)

	_adjust_count("hiker", t_hikers, nodes, buildings)
	_adjust_count("climber", t_climbers, nodes, crags)
	_adjust_count("runner", t_runners, nodes, buildings)
	_adjust_count("tourist", t_tourists, nodes, vegas_blds)
	_sync_litter(vegas_blds, vegas_index)

	return {
		"hikers": t_hikers,
		"climbers": t_climbers,
		"runners": t_runners,
		"tourists": t_tourists,
		"total": t_hikers + t_climbers + t_runners + t_tourists
	}

func _sync_litter(vegas_blds: Array, vegas_index: int) -> void:
	var target := mini(24, (vegas_index - 20) / 4) if vegas_index > 22 else 0
	while litter_nodes.size() > target:
		var m: MeshInstance3D = litter_nodes.pop_back()
		m.queue_free()
	if vegas_blds.is_empty():
		return
	while litter_nodes.size() < target:
		var b: Dictionary = vegas_blds[litter_nodes.size() % vegas_blds.size()]
		var ang := randf_range(0.0, TAU)
		var dist := randf_range(6.0, 18.0)
		var lx := float(b["x"]) + cos(ang) * dist
		var lz := float(b["z"]) + sin(ang) * dist
		var ly := terrain_ref.get_terrain_height(lx, lz)
		var cup := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.12
		cm.bottom_radius = 0.08
		cm.height = 0.25
		cup.mesh = cm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.95, 0.25, 0.37)
		cup.material_override = mat
		cup.position = Vector3(lx, ly + 0.12, lz)
		cup.rotation.z = randf_range(0.0, 1.4)
		add_child(cup)
		litter_nodes.append(cup)

func _adjust_count(kind: String, target: int, nodes: Array, anchors: Array) -> void:
	var cur := visitors.filter(func(v): return v["kind"] == kind)
	if cur.size() > target:
		var rem := cur.size() - target
		for i in range(visitors.size() - 1, -1, -1):
			if rem <= 0:
				break
			if visitors[i]["kind"] == kind:
				(visitors[i]["root"] as Node).queue_free()
				visitors.remove_at(i)
				rem -= 1
		return

	while visitors.filter(func(v): return v["kind"] == kind).size() < target:
		var built := _create_visitor_node(kind)
		var anchor = anchors[visitors.size() % anchors.size()] if not anchors.is_empty() else null
		var start_n = nodes[(visitors.size() * 7) % nodes.size()] if not nodes.is_empty() else null
		var root: Node3D = built["root"]
		if start_n != null and (kind == "hiker" or kind == "runner"):
			root.position = Vector3(start_n["x"], start_n["y"], start_n["z"])
		elif anchor != null:
			root.position = Vector3(anchor["x"], anchor["y"], anchor["z"])
		elif start_n != null:
			root.position = Vector3(start_n["x"], start_n["y"], start_n["z"])
		add_child(root)
		visitors.append({
			"kind": kind,
			"root": root,
			"l_leg": built["l_leg"],
			"r_leg": built["r_leg"],
			"l_arm": built["l_arm"],
			"r_arm": built["r_arm"],
			"anim_player": built.get("anim_player", null),
			"lamp_mat": built["lamp_mat"],
			"lamp_light": built["lamp_light"],
			"from_id": start_n["id"] if start_n != null else "",
			"to_id": start_n["id"] if start_n != null else "",
			"prog": randf(),
			"speed": 6.0 if kind == "runner" else (2.6 if kind == "tourist" else 3.4),
			"phase": randf_range(0.0, TAU),
			"anchor": anchor,
			"climb_prog": randf(),
			"climb_dir": 1.0
		})

# Rebuilding this takes ~50 ms on the real Tatras maps (~20k nodes), so only do it when the trails change
func _sync_trail_graph(nodes: Array, edges: Array, graph_rev: int) -> void:
	if graph_rev == _graph_rev:
		return
	_graph_rev = graph_rev
	_node_map = {}
	_dirt_adj = {}
	for n in nodes:
		_node_map[n["id"]] = n
	for e in edges:
		if e["surface"] != "dirt":
			continue
		if not _node_map.has(e["a"]) or not _node_map.has(e["b"]):
			continue
		if not _dirt_adj.has(e["a"]):
			_dirt_adj[e["a"]] = []
		if not _dirt_adj.has(e["b"]):
			_dirt_adj[e["b"]] = []
		(_dirt_adj[e["a"]] as Array).append(e["b"])
		(_dirt_adj[e["b"]] as Array).append(e["a"])

func _move_near(v: Dictionary, trails: TrailSystem, player: Vector2) -> bool:
	if Time.get_ticks_msec() < int(v.get("next_try", 0)):
		return false
	v["next_try"] = Time.get_ticks_msec() + 1000
	var near := trails.get_edges_near_rect(Rect2(player, Vector2.ZERO).grow(REAL_RANGE * 0.7))
	for _i in range(12):
		if near.is_empty():
			return false
		var e: Dictionary = near[randi() % near.size()]
		if e["surface"] != "dirt" or not _node_map.has(e["a"]):
			continue
		var a: Dictionary = _node_map[e["a"]]
		var d := Vector2(a["x"], a["z"]).distance_to(player)
		if d > 60.0 and d < REAL_RANGE * 0.8:
			v["from_id"] = e["a"]
			v["to_id"] = e["b"]
			v["prog"] = 0.0
			return true
	return false

func update_visitors(dt: float, elapsed: float, trails: TrailSystem, buildings: Array, is_night: bool, player_pos: Vector3) -> void:
	if day0_peek:
		return

	_sync_trail_graph(trails.nodes, trails.edges, trails.graph_rev)
	var nm := _node_map
	var dirt_adj := _dirt_adj

	var crags := buildings.filter(func(b): return b["type"] == "crag")
	var vegas_blds := buildings.filter(func(b): return b["type"] in ["casino", "billboard", "parking", "gondola", "skywalk"])

	for v in visitors:
		var root: Node3D = v["root"]
		var kind: String = v["kind"]
		var phase := float(v["phase"])

		if kind == "climber":
			var crag = v["anchor"] if (v["anchor"] != null and crags.has(v["anchor"])) else (crags[0] if not crags.is_empty() else null)
			if crag != null and crag.has("cliff_anchor"):
				var cp := float(v["climb_prog"]) + dt * 0.16 * float(v["climb_dir"])
				if cp > 1.0:
					cp = 1.0
					v["climb_dir"] = -1.0
				elif cp < 0.0:
					cp = 0.0
					v["climb_dir"] = 1.0
				v["climb_prog"] = cp
				var ca: Array = crag["cliff_anchor"]
				var p0 := Vector3(crag["x"], crag["y"], crag["z"])
				var p1 := Vector3(ca[0], ca[1], ca[2])
				root.position = p0.lerp(p1, cp)
				var cdiff := p1 - root.position
				if cdiff.length_squared() > 0.002 and absf(cdiff.normalized().y) < 0.96:
					root.look_at(p1, Vector3.UP, true)
				elif Vector2(p1.x - p0.x, p1.z - p0.z).length_squared() > 0.002:
					root.look_at(Vector3(p1.x, root.position.y, p1.z), Vector3.UP, true)
				var sw := sin(elapsed * 7.0 + phase) * 0.55
				if v["l_leg"] != null:
					(v["l_leg"] as Node3D).rotation.x = sw
					(v["r_leg"] as Node3D).rotation.x = -sw
					(v["l_arm"] as Node3D).rotation.x = -2.2 - sw * 0.6
					(v["r_arm"] as Node3D).rotation.x = -2.2 + sw * 0.6
				if v.get("anim_player") != null:
					(v["anim_player"] as AnimationPlayer).speed_scale = 0.80
			continue

		if kind == "tourist":
			var hub = v["anchor"] if (v["anchor"] != null and vegas_blds.has(v["anchor"])) else (vegas_blds[0] if not vegas_blds.is_empty() else null)
			if hub != null:
				var ang := elapsed * 0.45 + phase
				var rad := 11.2 + fmod(phase, 1.0) * 6.0
				var tx := float(hub["x"]) + cos(ang) * rad
				var tz := float(hub["z"]) + sin(ang) * rad
				var ty := maxf(terrain_ref.get_terrain_height(tx, tz), terrain_ref.get_water_surface_y(tx, tz) + 0.15 if terrain_ref.is_water_at(tx, tz) else -9999.0)
				root.position = Vector3(tx, ty, tz)
				var look_t := Vector3(float(hub["x"]) + cos(ang + 0.1) * rad, ty, float(hub["z"]) + sin(ang + 0.1) * rad)
				if Vector2(look_t.x - tx, look_t.z - tz).length_squared() > 0.001:
					root.look_at(look_t, Vector3.UP, true)
				var stride := sin(elapsed * 7.0 + phase) * 0.45
				if v["l_leg"] != null:
					(v["l_leg"] as Node3D).rotation.x = stride
					(v["r_leg"] as Node3D).rotation.x = -stride
					(v["l_arm"] as Node3D).rotation.x = -stride * 0.8
					(v["r_arm"] as Node3D).rotation.x = stride * 0.8
				if v.get("anim_player") != null:
					(v["anim_player"] as AnimationPlayer).speed_scale = 1.70
			continue

		if dirt_adj.is_empty():
			continue

		# On a real map the hikers stay on the trails around the player
		if terrain_ref.is_real_tatry_map() and Vector2(root.position.x - player_pos.x, root.position.z - player_pos.z).length() > REAL_RANGE:
			root.visible = _move_near(v, trails, Vector2(player_pos.x, player_pos.z))
			if not root.visible:
				continue
		else:
			root.visible = true

		var fid: String = v["from_id"]
		var tid: String = v["to_id"]
		if not nm.has(fid) or not nm.has(tid) or not dirt_adj.has(fid) or not (tid in dirt_adj[fid]):
			var keys := dirt_adj.keys()
			var pick: String = keys[randi() % keys.size()]
			var choices: Array = dirt_adj[pick]
			if choices.is_empty():
				continue
			v["from_id"] = pick
			v["to_id"] = choices[randi() % choices.size()]
			v["prog"] = 0.0
			fid = v["from_id"]
			tid = v["to_id"]

		var na: Dictionary = nm[fid]
		var nb: Dictionary = nm[tid]
		var seg_len := maxf(1.0, Vector2(float(nb["x"]) - float(na["x"]), float(nb["z"]) - float(na["z"])).length())
		var slope_pen := 0.65 if absf(float(nb["y"]) - float(na["y"])) / seg_len > 0.35 else 1.0

		var prog := float(v["prog"]) + ((float(v["speed"]) * slope_pen) / seg_len) * dt
		if prog >= 1.0:
			var next_choices: Array = dirt_adj.get(tid, [])
			var prev_id := fid
			v["from_id"] = tid
			var fwd := next_choices.filter(func(c): return c != prev_id)
			var chosen: Array = fwd if not fwd.is_empty() else next_choices
			if not chosen.is_empty():
				v["to_id"] = chosen[randi() % chosen.size()]
			prog = 0.0
		v["prog"] = prog

		na = nm[v["from_id"]]
		nb = nm[v["to_id"]]
		var px := lerpf(float(na["x"]), float(nb["x"]), prog)
		var pz := lerpf(float(na["z"]), float(nb["z"]), prog)
		var deck_y := buildings_ref.get_walkable_height(px, pz) if buildings_ref != null else -9999.0
		var py := maxf(maxf(terrain_ref.get_terrain_height(px, pz), deck_y), TerrainMath.WATER_Y + 0.15)
		root.position = Vector3(px, py, pz)
		# Not look_at(): 30 km from the origin it treats points 0.3 m apart as equal
		var ahead := Vector2(float(nb["x"]) - px, float(nb["z"]) - pz)
		if ahead.length_squared() > 0.01:
			root.rotation = Vector3(0.0, atan2(ahead.x, ahead.y), 0.0)

		var freq := 14.0 if kind == "runner" else 7.5
		var amp := 0.72 if kind == "runner" else 0.45
		var s_ang := sin(elapsed * freq + phase) * amp
		if v["l_leg"] != null:
			(v["l_leg"] as Node3D).rotation.x = s_ang
			(v["r_leg"] as Node3D).rotation.x = -s_ang
			(v["l_arm"] as Node3D).rotation.x = -s_ang * 0.85
			(v["r_arm"] as Node3D).rotation.x = s_ang * 0.85
		if v.get("anim_player") != null:
			(v["anim_player"] as AnimationPlayer).speed_scale = 1.65 if kind == "runner" else 1.70

		if v["lamp_mat"] != null:
			(v["lamp_mat"] as StandardMaterial3D).emission_energy_multiplier = 3.5 if is_night else 0.0
			(v["lamp_light"] as OmniLight3D).light_energy = 2.6 if is_night else 0.0

func set_day0_peek(enabled: bool) -> void:
	day0_peek = enabled
	visible = not enabled

func clear_all() -> void:
	for v in visitors:
		(v["root"] as Node).queue_free()
	visitors.clear()
	for m in litter_nodes:
		m.queue_free()
	litter_nodes.clear()
