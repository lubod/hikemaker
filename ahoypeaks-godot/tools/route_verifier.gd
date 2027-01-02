class_name RouteVerifier
extends RefCounted

const DT := 0.05
# With --real-pace the hiker walks as fast as people do and not with the quick pace, so everything takes more steps
var _tempo := 6 if OS.get_cmdline_user_args().has("--real-pace") else 1
const VALID_BEARINGS := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

func run_all(main_node: Node, report_path: String) -> bool:
	var terrain: TerrainSystem = main_node.terrain
	var trails: TrailSystem = main_node.trails
	var ferrata: FerrataSystem = main_node.ferrata
	var buildings: BuildingSystem = main_node.buildings
	var caves: CaveSystem = main_node.caves
	var cam_ctrl: CameraController = main_node.cam_ctrl
	var hud: GameHUD = main_node.hud
	if terrain.is_real_tatry_map():
		return _run_real_map(main_node, report_path)

	print("=== ROUTE_VERIFIER START ===")
	var report := {
		"timestamp": Time.get_datetime_string_from_system(true),
		"graph_audit": {},
		"kst_trails": [],
		"bridges": [],
		"boardwalks": [],
		"ferratas": [],
		"caves": [],
		"signposts": {},
		"map_audit": {},
		"overall_ok": false
	}

	# Locate Bridge 1 (z~64) and Bridge 2 (z~168) endpoints
	var b1_info := _find_bridge_near_z(buildings, 64.0)
	var b2_info := _find_bridge_near_z(buildings, 168.0)

	# A. Trail Graph Continuity Audit
	var graph_audit := _audit_trail_graph(trails)
	report["graph_audit"] = graph_audit
	print("ROUTE_GRAPH nodes=%d edges=%d trail_m=%d road_m=%d components=%d route_groups=%d" % [
		int(graph_audit["node_count"]),
		int(graph_audit["edge_count"]),
		int(graph_audit["trail_meters"]),
		int(graph_audit["road_meters"]),
		int(graph_audit["components"]),
		(graph_audit["routes"] as Dictionary).size()
	])
	for rn in (graph_audit["routes"] as Dictionary).keys():
		var rs: Dictionary = graph_audit["routes"][rn]
		print("  ROUTE_GROUP \"%s\" color=%s edges=%d len=%.1fm comps=%d" % [
			String(rn), String(rs["color"]), int(rs["edges"]), float(rs["length_m"]), int(rs["components"])
		])

	var adj := _build_adjacency(trails)

	# B. Walk ALL 14 Pre-Built KST Trail Segments end-to-end
	var east1: Vector2 = b1_info.get("east", Vector2(TerrainMath.river_center_x(64.0) + 10.0, 64.0))
	var west1: Vector2 = b1_info.get("west", Vector2(TerrainMath.river_center_x(64.0) - 10.0, 64.0))
	var east2: Vector2 = b2_info.get("east", Vector2(TerrainMath.river_center_x(168.0) + 10.0, 168.0))
	var west2: Vector2 = b2_info.get("west", Vector2(TerrainMath.river_center_x(168.0) - 10.0, 168.0))

	var e1_app := east1 + (east1 - west1).normalized() * 4.5
	var w1_app := west1 - (east1 - west1).normalized() * 4.5
	var e2_app := east2 + (east2 - west2).normalized() * 4.5
	var w2_app := west2 - (east2 - west2).normalized() * 4.5

	var kst_defs := [
		{"name": "Červená magistrála (Trailhead -> Bridge 1 -> Emerald Lake)", "waypoints": [Vector2(34.5, 92.0), e1_app, east1, west1, w1_app, Vector2(-1.5, 65.5)]},
		{"name": "Červená magistrála (Emerald Lake -> Cedars -> Elderstone Ruins)", "waypoints": [Vector2(-1.5, 65.5), Vector2(-10.0, 68.0), Vector2(-36.0, 60.0), Vector2(-78.0, 62.0), Vector2(-128.0, 74.0), Vector2(-188.0, 90.0), Vector2(-244.0, 106.0), Vector2(-254.0, 116.0), Vector2(-262.0, 126.0), Vector2(-268.0, 118.0), Vector2(-268.0, 114.0)]},
		{"name": "Modrá vodopádová (Trailhead -> Silverveil -> Echo Cavern Portal)", "waypoints": [Vector2(34.5, 92.0), Vector2(37.0, 79.0), Vector2(42.0, 68.0), Vector2(50.0, 48.0), Vector2(50.0, 20.0), Vector2(44.0, -6.0), Vector2(52.0, -26.0)]},
		{"name": "Modrá vodopádová (Echo Cavern Exit -> Azure Tarn)", "waypoints": [Vector2(162.0, -112.0), Vector2(188.0, -142.0), Vector2(210.0, -178.0)]},
		{"name": "Zelený jaskynný okruh (Trailhead -> Crystal Grotto Portal)", "waypoints": [Vector2(34.5, 92.0), Vector2(58.0, 82.0), Vector2(72.0, 64.0), Vector2(81.0, 53.0)]},
		{"name": "Zelený jaskynný okruh (Grotto Junction -> Skybridge Arch)", "waypoints": [Vector2(72.0, 64.0), Vector2(94.0, 66.0), Vector2(142.0, 78.0), Vector2(196.0, 78.0), Vector2(248.0, 74.0), Vector2(262.0, 74.0), Vector2(282.0, 72.0)]},
		{"name": "Žltá dolinová trasa (Trailhead -> Bridge 2 -> Hot Springs)", "waypoints": [Vector2(34.5, 92.0), Vector2(33.5, 106.0), Vector2(40.0, 128.0), Vector2(32.0, 158.0), e2_app, east2, west2, w2_app, Vector2(-28.0, 182.0), Vector2(-76.0, 212.0), Vector2(-120.0, 244.0), Vector2(-142.0, 266.0)]},
		{"name": "Modrá vodopádová spojka (Valley -> Waterfall Boardwalk)", "waypoints": [Vector2(44.0, -6.0), Vector2(36.0, -10.0)]},
		{"name": "Vysokohorská orlia trasa (Waterfall Lip -> Eagle Pass)", "waypoints": [Vector2(16.0, -48.0), Vector2(19.5, -48.0), Vector2(22.0, -56.0), Vector2(23.5, -68.0), Vector2(22.0, -80.0), Vector2(16.0, -88.0), Vector2(14.0, -94.0), Vector2(18.0, -104.0), Vector2(8.0, -110.0), Vector2(-4.0, -112.0), Vector2(-12.0, -140.0), Vector2(-20.0, -168.0), Vector2(-27.0, -196.0)]},
		{"name": "Ferratový prístup Železná stena (Emerald Lake -> Ironwall Gully)", "waypoints": [Vector2(-1.5, 65.5), Vector2(-10.0, 68.0), Vector2(-18.0, 48.0), Vector2(-34.0, 42.0), Vector2(-52.0, 32.0), Vector2(-52.0, 16.0), Vector2(-48.0, 8.0), Vector2(-46.0, -6.0)]},
		{"name": "Západná hrebeňovka (Waterfall Lip -> Frostfang Approach)", "waypoints": [Vector2(-16.0, -49.0), Vector2(-34.0, -58.0), Vector2(-54.0, -60.0), Vector2(-76.0, -68.0), Vector2(-104.0, -86.0), Vector2(-134.0, -108.0), Vector2(-160.0, -138.0), Vector2(-182.0, -172.0), Vector2(-205.0, -206.0)]},
		{"name": "Slnečný hrebeň (East Valley -> Sunridge Ferrata Start)", "waypoints": [Vector2(50.0, 20.0), Vector2(64.0, 12.0), Vector2(76.0, -2.0), Vector2(86.0, -16.0), Vector2(94.0, -32.0), Vector2(92.0, -46.0), Vector2(88.0, -54.0)]},
		{"name": "Trasa k Azúrovému plesu (Sunridge Top -> Azure Tarn Boardwalk)", "waypoints": [Vector2(70.0, -116.0), Vector2(68.0, -126.0), Vector2(76.0, -134.0), Vector2(86.0, -136.0), Vector2(110.0, -152.0), Vector2(138.0, -166.0), Vector2(164.0, -178.0), Vector2(185.0, -190.0)]},
		{"name": "Hrebeňová spojka (Sunridge Top -> Eagle Ridge Junction)", "waypoints": [Vector2(70.0, -116.0), Vector2(62.0, -130.0), Vector2(52.0, -138.0), Vector2(42.0, -128.0), Vector2(12.0, -136.0), Vector2(-12.0, -140.0)]}
	]

	var trails_ok := true
	for td_var in kst_defs:
		var td: Dictionary = td_var
		var res := _walk_kst_trail(main_node, trails, adj, String(td["name"]), td["waypoints"] as Array)
		(report["kst_trails"] as Array).append(res)
		var ok := bool(res["ok"])
		if not ok:
			trails_ok = false
		print("ROUTE_KST ok=%s conn=%s reached=%s trail=%.0f%% dist=%.1fm hits=%d swim=%d climb=%d max_dy=%.2f nan=%d name=\"%s\"%s" % [
			str(ok), str(res["graph_connected"]), str(res["reached"]), float(res["pct_on_trail"]),
			float(res["dist_m"]), (res["obstacle_hits"] as Array).size(),
			int(res["swim_entries"]), int(res["unwanted_climbs"]),
			float(res["max_step_jump"]), int(res["nan_count"]), String(res["name"]),
			(" stuck=" + String(res["stuck_at"])) if String(res["stuck_at"]) != "" else ""
		])
		if not (res["obstacle_hits"] as Array).is_empty():
			for h in (res["obstacle_hits"] as Array).slice(0, 5):
				print("    HIT: %s" % String(h))
		if not (res["gap_notes"] as Array).is_empty():
			for g in (res["gap_notes"] as Array).slice(0, 5):
				print("    GAP: %s" % String(g))

	# C. Walk BOTH Timber Bridges in both directions
	var bridges_ok := true
	for bi_pair in [["Bridge_1_z64", b1_info], ["Bridge_2_z168", b2_info]]:
		var b_label: String = bi_pair[0]
		var bi: Dictionary = bi_pair[1]
		if bi.is_empty():
			var miss := {"name": b_label, "ok": false, "error": "bridge_not_found"}
			(report["bridges"] as Array).append(miss)
			bridges_ok = false
			print("ROUTE_BRIDGE ok=false name=%s err=bridge_not_found" % b_label)
			continue
		for dir_pair in [["E->W", bi["east"], bi["west"]], ["W->E", bi["west"], bi["east"]]]:
			var res_b := _walk_bridge(main_node, b_label + "_" + String(dir_pair[0]), dir_pair[1] as Vector2, dir_pair[2] as Vector2)
			(report["bridges"] as Array).append(res_b)
			if not bool(res_b["ok"]):
				bridges_ok = false
			print("ROUTE_BRIDGE ok=%s reached=%s on_br=%.0f%% swim=%d hits=%d max_dy=%.2f name=%s" % [
				str(res_b["ok"]), str(res_b["reached"]), float(res_b["pct_on_bridge"]),
				int(res_b["swim_entries"]), (res_b["obstacle_hits"] as Array).size(),
				float(res_b["max_step_jump"]), String(res_b["name"])
			])

	# D. Walk ALL 7 Boardwalks end-to-end
	var boardwalks_ok := true
	for bw_var in ferrata.boardwalks:
		var bw: Dictionary = bw_var
		var res_bw := _walk_boardwalk(main_node, bw)
		(report["boardwalks"] as Array).append(res_bw)
		if not bool(res_bw["ok"]):
			boardwalks_ok = false
		print("ROUTE_BOARDWALK ok=%s reached=%s lavka=%.0f%% swim=%d hits=%d max_dy=%.2f end_dist=%.2f name=\"%s\"" % [
			str(res_bw["ok"]), str(res_bw["reached"]), float(res_bw["pct_on_boardwalk"]),
			int(res_bw["swim_entries"]), (res_bw["obstacle_hits"] as Array).size(),
			float(res_bw["max_step_jump"]), float(res_bw["end_dist"]), String(res_bw["name"])
		])

	# E. Climb ALL 4 Via Ferratas
	var ferratas_ok := true
	for fr_var in ferrata.ferratas:
		var fr: Dictionary = fr_var
		var res_fr := _climb_ferrata(main_node, fr)
		(report["ferratas"] as Array).append(res_fr)
		if not bool(res_fr["ok"]):
			ferratas_ok = false
		print("ROUTE_FERRATA ok=%s clipped=%s reached_top=%s gain=%.2f ik=%d end_dist=%.2f exited=%s name=\"%s\" (%s)" % [
			str(res_fr["ok"]), str(res_fr["clipped"]), str(res_fr["reached_top"]),
			float(res_fr["gain_m"]), int(res_fr["max_ik"]), float(res_fr["end_dist"]),
			str(res_fr["clean_exit"]), String(res_fr["name"]), String(res_fr["grade"])
		])

	# F. Traverse ALL 3 Caves (including roof non-discovery check on crystal_grotto)
	var caves_ok := true
	for cave_var in TerrainMath.CAVE_DEFS:
		var cdef: Dictionary = cave_var
		var res_c := _traverse_cave(main_node, terrain, caves, cdef)
		(report["caves"] as Array).append(res_c)
		if not bool(res_c["ok"]):
			caves_ok = false
		print("ROUTE_CAVE ok=%s id=%s roof_safe=%s entered=%s discovered=%s exit_ok=%s min_clr=%.2f swims=%d nan=%d" % [
			str(res_c["ok"]), String(res_c["id"]), str(res_c["roof_safe"]),
			str(res_c["entered_cave"]), str(res_c["discovered_inside"]),
			str(res_c["clean_exit"]), float(res_c["min_roof_clr"]),
			int(res_c["swim_entries"]), int(res_c["nan_count"])
		])

	# G. Signpost & Map Audit
	var sp_audit := _audit_signposts(trails, terrain)
	report["signposts"] = sp_audit
	print("ROUTE_SIGNPOSTS count=%d dry_ok=%s issues=%d" % [
		int(sp_audit["count"]), str(sp_audit["ok"]), (sp_audit["issues"] as Array).size()
	])

	var map_audit := _audit_map(hud, cam_ctrl)
	report["map_audit"] = map_audit
	print("ROUTE_MAP ok=%s entries=%d ferratas=%d bws=%d bad_bearings=%d" % [
		str(map_audit["ok"]), int(map_audit["entry_count"]),
		int(map_audit["ferrata_count"]), int(map_audit["boardwalk_count"]),
		(map_audit["bad_bearings"] as Array).size()
	])

	var overall := trails_ok and bridges_ok and boardwalks_ok and ferratas_ok and caves_ok and bool(sp_audit["ok"]) and bool(map_audit["ok"])
	report["overall_ok"] = overall
	print("=== ROUTE_VERIFIER DONE overall_ok=%s (trails=%s bridges=%s bws=%s ferratas=%s caves=%s signposts=%s map=%s) ===" % [
		str(overall), str(trails_ok), str(bridges_ok), str(boardwalks_ok),
		str(ferratas_ok), str(caves_ok), str(sp_audit["ok"]), str(map_audit["ok"])
	])

	_write_report(report, report_path)
	return overall

func _write_report(report: Dictionary, report_path: String) -> void:
	var f := FileAccess.open(report_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "\t"))
	else:
		push_warning("RouteVerifier failed to write report to %s" % report_path)

func _find_bridge_near_z(buildings: BuildingSystem, target_z: float) -> Dictionary:
	for b_var in buildings.get_placed():
		var b: Dictionary = b_var
		if String(b.get("type", "")) == "bridge" and absf(float(b.get("z", 0.0)) - target_z) < 10.0:
			var ea: Array = b.get("end_a", [])
			var eb: Array = b.get("end_b", [])
			if ea.size() >= 2 and eb.size() >= 2:
				var va := Vector2(float(ea[0]), float(ea[1]))
				var vb := Vector2(float(eb[0]), float(eb[1]))
				return {
					"id": String(b.get("id", "")),
					"east": vb if vb.x > va.x else va,
					"west": va if vb.x > va.x else vb
				}
	return {}

func _audit_trail_graph(trails: TrailSystem) -> Dictionary:
	var nm := {}
	for n in trails.nodes:
		nm[String(n["id"])] = n
	var full_adj := {}
	for nid in nm.keys():
		full_adj[nid] = []
	var route_edges := {}
	var route_len := {}
	var route_color := {}
	var route_adj := {}
	for e in trails.edges:
		var a_id := String(e["a"])
		var b_id := String(e["b"])
		if not nm.has(a_id) or not nm.has(b_id):
			continue
		(full_adj[a_id] as Array).append(b_id)
		(full_adj[b_id] as Array).append(a_id)
		var na: Dictionary = nm[a_id]
		var nb: Dictionary = nm[b_id]
		var d := Vector2(float(na["x"]) - float(nb["x"]), float(na["z"]) - float(nb["z"])).length()
		var rn := String(e.get("route_name", ""))
		if rn == "":
			rn = "(unnamed)"
		route_edges[rn] = int(route_edges.get(rn, 0)) + 1
		route_len[rn] = float(route_len.get(rn, 0.0)) + d
		route_color[rn] = String(e.get("route_color", ""))
		if not route_adj.has(rn):
			route_adj[rn] = {}
		var ra: Dictionary = route_adj[rn]
		if not ra.has(a_id): ra[a_id] = []
		if not ra.has(b_id): ra[b_id] = []
		(ra[a_id] as Array).append(b_id)
		(ra[b_id] as Array).append(a_id)

	var stats := trails.get_stats()
	var routes_out := {}
	for rn in route_edges.keys():
		routes_out[rn] = {
			"color": route_color[rn],
			"edges": route_edges[rn],
			"length_m": snappedf(float(route_len[rn]), 0.1),
			"components": _count_components(route_adj[rn])
		}
	return {
		"node_count": trails.nodes.size(),
		"edge_count": trails.edges.size(),
		"trail_meters": int(stats["trail_meters"]),
		"road_meters": int(stats["road_meters"]),
		"components": _count_components(full_adj),
		"routes": routes_out
	}

func _count_components(adj: Dictionary) -> int:
	var seen := {}
	var comps := 0
	for k in adj.keys():
		if seen.has(k):
			continue
		comps += 1
		var stack := [k]
		seen[k] = true
		while not stack.is_empty():
			var cur = stack.pop_back()
			for nxt in adj.get(cur, []):
				if not seen.has(nxt):
					seen[nxt] = true
					stack.append(nxt)
	return comps

func _build_adjacency(trails: TrailSystem) -> Dictionary:
	var nm := {}
	for n in trails.nodes:
		nm[String(n["id"])] = n
	var adj := {}
	for nid in nm.keys():
		adj[nid] = []
	for e in trails.edges:
		var a := String(e["a"])
		var b := String(e["b"])
		if nm.has(a) and nm.has(b):
			(adj[a] as Array).append(b)
			(adj[b] as Array).append(a)
	return {"nm": nm, "adj": adj}

func _nearest_node_id(nm: Dictionary, pt: Vector2, max_d: float = 12.0) -> String:
	var best_id := ""
	var best_d := max_d
	for nid in nm.keys():
		var n: Dictionary = nm[nid]
		var d := pt.distance_to(Vector2(float(n["x"]), float(n["z"])))
		if d < best_d:
			best_d = d
			best_id = String(nid)
	return best_id

func _bfs_path(nm: Dictionary, adj: Dictionary, start_id: String, goal_id: String) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if start_id == "" or goal_id == "":
		return out
	if start_id == goal_id:
		var n0: Dictionary = nm[start_id]
		out.append(Vector2(float(n0["x"]), float(n0["z"])))
		return out
	var prev := {start_id: ""}
	var queue: Array[String] = [start_id]
	var head := 0
	var found := false
	while head < queue.size():
		var cur := queue[head]
		head += 1
		if cur == goal_id:
			found = true
			break
		for nxt_v in adj.get(cur, []):
			var nxt := String(nxt_v)
			if not prev.has(nxt):
				prev[nxt] = cur
				queue.append(nxt)
	if not found:
		return out
	var chain: Array[Vector2] = []
	var c := goal_id
	while c != "":
		var nd: Dictionary = nm[c]
		chain.append(Vector2(float(nd["x"]), float(nd["z"])))
		c = String(prev.get(c, ""))
	chain.reverse()
	return chain

func _build_steered_path(graph: Dictionary, waypoints: Array) -> Dictionary:
	var nm: Dictionary = graph["nm"]
	var adj: Dictionary = graph["adj"]
	var path: Array[Vector2] = []
	var all_connected := true
	var gaps: Array[String] = []
	for i in range(waypoints.size() - 1):
		var a: Vector2 = waypoints[i]
		var b: Vector2 = waypoints[i + 1]
		var na := _nearest_node_id(nm, a, 12.0)
		var nb := _nearest_node_id(nm, b, 12.0)
		var seg_path := _bfs_path(nm, adj, na, nb)
		if seg_path.is_empty():
			all_connected = false
			gaps.append("(%.1f,%.1f)->(%.1f,%.1f) na=%s nb=%s" % [a.x, a.y, b.x, b.y, na, nb])
			if path.is_empty():
				path.append(a)
			var steps := maxi(1, int(ceil(a.distance_to(b) / 6.0)))
			for s in range(1, steps + 1):
				path.append(a.lerp(b, float(s) / float(steps)))
		else:
			for p in seg_path:
				if path.is_empty() or path[path.size() - 1].distance_to(p) > 0.5:
					path.append(p)
			if path[path.size() - 1].distance_to(b) > 2.5:
				path.append(b)
	return {"path": path, "connected": all_connected, "gaps": gaps}

func _check_nan(v: Vector3) -> bool:
	return is_nan(v.x) or is_nan(v.y) or is_nan(v.z) or is_inf(v.x) or is_inf(v.y) or is_inf(v.z)

func _walk_kst_trail(main_node: Node, trails: TrailSystem, graph: Dictionary, name: String, waypoints: Array) -> Dictionary:
	var sp := _build_steered_path(graph, waypoints)
	var res := _walk_path(main_node, trails, name, sp["path"], waypoints[0], waypoints[waypoints.size() - 1])
	res["graph_connected"] = bool(sp["connected"])
	res["gap_notes"] = sp["gaps"]
	res["ok"] = bool(res["ok"]) and bool(sp["connected"])
	return res

func _walk_path(main_node: Node, trails: TrailSystem, name: String, path: Array[Vector2], start: Vector2, goal: Vector2, sprint: bool = false) -> Dictionary:
	var cam_ctrl: CameraController = main_node.cam_ctrl
	var look_pt: Vector2 = path[mini(1, path.size() - 1)]
	main_node._place_fp_at(start.x, start.y, look_pt, -0.02)

	var wp_i := 1 if path.size() > 1 else 0
	var path_m := 0.0
	for i in range(1, path.size()):
		path_m += path[i - 1].distance_to(path[i])
	var max_steps := maxi(maxi(350, path.size() * 40), int(path_m * 5.0)) * _tempo
	var dist_m := 0.0
	var on_trail_steps := 0
	var total_steps := 0
	var swim_entries := 0
	var unwanted_climbs := 0
	var max_step_jump := 0.0
	var nan_count := 0
	var hits: Array[String] = []
	var last_hit_pos := Vector2(99999, 99999)
	var last_pos := cam_ctrl.player_pos
	var stuck_steps := 0
	var stuck_at := ""
	var sidestep_sign := 1.0
	var sidestep_steps := 0
	var best_wp_dist := 99999.0
	var no_prog_steps := 0

	for _step in range(max_steps):
		var p2 := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		while wp_i < path.size() - 1 and p2.distance_to(path[wp_i]) < 1.4:
			wp_i += 1
			best_wp_dist = 99999.0
			no_prog_steps = 0
		if wp_i >= path.size() - 1 and p2.distance_to(goal) < 3.2:
			break
		var target := path[mini(wp_i, path.size() - 1)]
		var to_t := target - p2
		var wp_dist := to_t.length()
		if wp_dist < best_wp_dist - 0.12:
			best_wp_dist = wp_dist
			no_prog_steps = 0
		else:
			no_prog_steps += 1
		if no_prog_steps > 45 * _tempo:
			stuck_at = "(%.1f,%.1f)" % [cam_ctrl.player_pos.x, cam_ctrl.player_pos.z]
			break
		if wp_dist < 0.1:
			continue
		var dir2 := to_t / wp_dist
		if sidestep_steps > 0:
			var perp := Vector2(-dir2.y, dir2.x) * sidestep_sign
			dir2 = (dir2 * 0.55 + perp * 0.85).normalized()
			sidestep_steps -= 1
		var prev_y := cam_ctrl.player_pos.y
		var prev_loco := cam_ctrl.loco_state
		cam_ctrl.simulate_walk_step(Vector3(dir2.x, 0.0, dir2.y), DT, sprint, false)
		total_steps += 1
		if _check_nan(cam_ctrl.player_pos):
			nan_count += 1
			break
		var moved := Vector2(cam_ctrl.player_pos.x - last_pos.x, cam_ctrl.player_pos.z - last_pos.z).length()
		dist_m += moved
		var dy := absf(cam_ctrl.player_pos.y - prev_y)
		if dy > max_step_jump:
			max_step_jump = dy
		if cam_ctrl.loco_state == "swim" and prev_loco != "swim":
			swim_entries += 1
		if cam_ctrl.loco_state == "climb" and prev_loco != "climb":
			unwanted_climbs += 1
			# Drop off unintended climb so probe keeps walking & reports it
			cam_ctrl.simulate_walk_step(Vector3.ZERO, DT, false, false, 0.0, true)
		var foot := cam_ctrl.get_footing_label()
		var r_info := trails.get_nearest_route_info(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		if foot in ["Dirt Trail", "Bridge", "Road", "Drevená lávka"] or not r_info.is_empty():
			on_trail_steps += 1
		# On the narrow footbridges of the gorges the hiker slides along the railing, and a side step would only lead
		# to the other one; getting stuck is what counts there
		if cam_ctrl.last_hit_kind != "" and not (_gorges and cam_ctrl.last_hit_kind == "railing"):
			if p2.distance_to(last_hit_pos) > 2.5:
				hits.append("%s@(%.1f,%.1f)" % [cam_ctrl.last_hit_kind, p2.x, p2.y])
				last_hit_pos = p2
			sidestep_steps = 8 * _tempo
			sidestep_sign = -sidestep_sign
		if moved < 0.03 / _tempo:
			stuck_steps += 1
			if stuck_steps == 18:
				sidestep_steps = 16 * _tempo
				sidestep_sign = -sidestep_sign
			elif stuck_steps > 70:
				stuck_at = "(%.1f,%.1f)" % [cam_ctrl.player_pos.x, cam_ctrl.player_pos.z]
				break
		else:
			stuck_steps = 0
		last_pos = cam_ctrl.player_pos

	var end_dist := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(goal)
	var reached := end_dist < 4.5
	var pct := (float(on_trail_steps) / float(maxi(1, total_steps))) * 100.0
	var ok := reached and swim_entries == 0 and unwanted_climbs == 0 and hits.is_empty() and nan_count == 0
	return {
		"name": name,
		"ok": ok,
		"reached": reached,
		"end_dist": snappedf(end_dist, 0.01),
		"dist_m": snappedf(dist_m, 0.1),
		"pct_on_trail": snappedf(pct, 0.1),
		"obstacle_hits": hits,
		"swim_entries": swim_entries,
		"unwanted_climbs": unwanted_climbs,
		"max_step_jump": snappedf(max_step_jump, 0.01),
		"nan_count": nan_count,
		"stuck_at": stuck_at
	}

func _walk_bridge(main_node: Node, name: String, start: Vector2, goal: Vector2) -> Dictionary:
	var cam_ctrl: CameraController = main_node.cam_ctrl
	var buildings: BuildingSystem = main_node.buildings
	main_node._place_fp_at(start.x, start.y, goal, 0.0)
	var dir2 := (goal - start).normalized()
	var total := 0
	var on_br := 0
	var swim := 0
	var hits: Array[String] = []
	var max_dy := 0.0
	var last_y := cam_ctrl.player_pos.y
	for _s in range(180 * _tempo):
		var p2 := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		if p2.distance_to(goal) < 1.5:
			break
		dir2 = (goal - p2).normalized()
		cam_ctrl.simulate_walk_step(Vector3(dir2.x, 0.0, dir2.y), DT, false, false)
		total += 1
		max_dy = maxf(max_dy, absf(cam_ctrl.player_pos.y - last_y))
		last_y = cam_ctrl.player_pos.y
		if buildings.is_on_bridge(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z):
			on_br += 1
		if cam_ctrl.loco_state == "swim":
			swim += 1
		if cam_ctrl.last_hit_kind != "":
			hits.append("%s@(%.1f,%.1f)" % [cam_ctrl.last_hit_kind, cam_ctrl.player_pos.x, cam_ctrl.player_pos.z])
	var end_d := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(goal)
	var reached := end_d < 2.2
	var pct := (float(on_br) / float(maxi(1, total))) * 100.0
	var ok := reached and swim == 0 and hits.is_empty() and pct >= 55.0
	return {
		"name": name, "ok": ok, "reached": reached,
		"end_dist": snappedf(end_d, 0.01), "pct_on_bridge": snappedf(pct, 0.1),
		"swim_entries": swim, "obstacle_hits": hits, "max_step_jump": snappedf(max_dy, 0.01)
	}

func _walk_boardwalk(main_node: Node, bw: Dictionary) -> Dictionary:
	var cam_ctrl: CameraController = main_node.cam_ctrl
	var segs: Array = bw.get("segs", [])
	if segs.is_empty():
		return {"name": String(bw.get("name", "")), "ok": false, "reached": false, "pct_on_boardwalk": 0.0, "swim_entries": 0, "obstacle_hits": ["no_segs"], "max_step_jump": 0.0, "end_dist": 999.0}
	var pts: Array[Vector2] = []
	var s0: Dictionary = segs[0]
	var p0: Vector3 = s0["a"]
	pts.append(Vector2(p0.x, p0.z))
	for sv in segs:
		var pb: Vector3 = (sv as Dictionary)["b"]
		pts.append(Vector2(pb.x, pb.z))
	var start := pts[0]
	var goal := pts[pts.size() - 1]
	main_node._place_fp_at(start.x, start.y, pts[1], 0.0)
	var pi := 1
	var total := 0
	var on_bw := 0
	var swim := 0
	var hits: Array[String] = []
	var max_dy := 0.0
	var last_y := cam_ctrl.player_pos.y
	for _s in range(maxi(160, pts.size() * 60) * _tempo):
		var p2 := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		while pi < pts.size() - 1 and p2.distance_to(pts[pi]) < 1.3:
			pi += 1
		if pi >= pts.size() - 1 and p2.distance_to(goal) < 1.6:
			break
		var dir2 := (pts[pi] - p2).normalized()
		cam_ctrl.simulate_walk_step(Vector3(dir2.x, 0.0, dir2.y), DT, false, false)
		total += 1
		max_dy = maxf(max_dy, absf(cam_ctrl.player_pos.y - last_y))
		last_y = cam_ctrl.player_pos.y
		if cam_ctrl.get_footing_label().contains("lávka") or (main_node.ferrata as FerrataSystem).is_on_boardwalk(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z):
			on_bw += 1
		if cam_ctrl.loco_state == "swim":
			swim += 1
		if cam_ctrl.last_hit_kind != "":
			hits.append("%s@(%.1f,%.1f)" % [cam_ctrl.last_hit_kind, cam_ctrl.player_pos.x, cam_ctrl.player_pos.z])
	var end_d := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(goal)
	var reached := end_d < 2.6
	var pct := (float(on_bw) / float(maxi(1, total))) * 100.0
	var ok := reached and swim == 0 and hits.is_empty() and pct >= 50.0
	return {
		"name": String(bw.get("name", "")), "id": String(bw.get("id", "")),
		"ok": ok, "reached": reached, "end_dist": snappedf(end_d, 0.01),
		"pct_on_boardwalk": snappedf(pct, 0.1), "swim_entries": swim,
		"obstacle_hits": hits, "max_step_jump": snappedf(max_dy, 0.01)
	}

func _climb_ferrata(main_node: Node, fr: Dictionary) -> Dictionary:
	var cam_ctrl: CameraController = main_node.cam_ctrl
	var samples: Array = fr.get("samples", [])
	if samples.size() < 2:
		return {"name": String(fr.get("name", "")), "grade": String(fr.get("grade", "")), "ok": false, "clipped": false, "reached_top": false, "gain_m": 0.0, "max_ik": 0, "end_dist": 999.0, "clean_exit": false}
	var p_start: Vector3 = (samples[0] as Dictionary)["pos"]
	var p_next: Vector3 = (samples[mini(3, samples.size() - 1)] as Dictionary)["pos"]
	var p_end: Vector3 = (samples[samples.size() - 1] as Dictionary)["pos"]
	var total_len := float(fr.get("total_len", 30.0))
	var approach := Vector2(p_start.x, p_start.z)
	var next2 := Vector2(p_next.x, p_next.z)
	var f_dir := (next2 - approach).normalized()
	# Start just before the bottom rung in drone mode so avatar & real 4-point IK run
	main_node._place_fp_at(approach.x, approach.y, next2, 0.12)
	cam_ctrl.set_view_mode("drone", true)
	var y0 := cam_ctrl.player_pos.y - 1.85
	var clipped := false
	var max_ik := 0
	var clean_exit := false
	var style := String(fr.get("style", ""))
	var is_traverse := style == "traverse"
	var max_f_steps := maxi(350, int(ceil(total_len / (3.0 * DT))) + 140) * _tempo
	for _s in range(max_f_steps):
		var p3 := cam_ctrl.player_pos - Vector3(0.0, 1.85, 0.0)
		if p3.distance_to(p_end) < 2.8:
			if cam_ctrl.loco_state != "climb":
				clean_exit = true
				break
		if cam_ctrl.loco_state == "climb" and cam_ctrl.climb_is_ferrata:
			clipped = true
			cam_ctrl._sync_avatar(DT, true, false)
			if cam_ctrl.avatar != null:
				max_ik = maxi(max_ik, int(cam_ctrl.avatar.get("climb_ik_exact_hits")))
			cam_ctrl.simulate_walk_step(Vector3(f_dir.x, 0.0, f_dir.y), DT, false, false, 0.0, false, 0.0, 1.0, 0.0)
		else:
			if clipped:
				clean_exit = true
				break
			var cur2 := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
			var to_end := (Vector2(p_end.x, p_end.z) - cur2).normalized()
			cam_ctrl.simulate_walk_step(Vector3(to_end.x, 0.0, to_end.y), DT, false, false, 0.0, false, 0.0, 1.0, 0.0)
			cam_ctrl._sync_avatar(DT, true, false)
	var end_p := cam_ctrl.player_pos - Vector3(0.0, 1.85, 0.0)
	var end_dist := end_p.distance_to(p_end)
	var gain := end_p.y - y0
	if clipped and end_dist < 4.5 and cam_ctrl.loco_state == "climb":
		cam_ctrl.simulate_walk_step(Vector3(f_dir.x, 0.0, f_dir.y), DT, false, false, 0.0, false, 0.0, 1.0, 0.0)
		if cam_ctrl.loco_state != "climb":
			clean_exit = true
	var reached_top := (end_dist < 4.5 and clean_exit) if is_traverse else (end_dist < 5.0 or gain >= maxf(4.0, (p_end.y - p_start.y) * 0.72))
	var ok := clipped and reached_top and max_ik >= 4
	return {
		"name": String(fr.get("name", "")), "id": String(fr.get("id", "")),
		"grade": String(fr.get("grade", "")), "style": style,
		"ok": ok, "clipped": clipped, "reached_top": reached_top,
		"gain_m": snappedf(gain, 0.01), "max_ik": max_ik,
		"end_dist": snappedf(end_dist, 0.01), "clean_exit": clean_exit
	}

func _traverse_cave(main_node: Node, terrain: TerrainSystem, _caves: CaveSystem, cdef: Dictionary) -> Dictionary:
	var cam_ctrl: CameraController = main_node.cam_ctrl
	var cid := String(cdef["id"])
	var pts: Array = cdef["points"]
	var portals: Array = cdef["portals"]
	var p0_info: Dictionary = portals[0]
	var portal_pos: Vector3 = p0_info["pos"]
	var in_dir: Vector2 = (p0_info["in_dir"] as Vector2).normalized()

	# Save discovery state for this cave
	var lm_ref: Dictionary = {}
	for lm in terrain.landmarks:
		if String(lm["id"]) == cid:
			lm_ref = lm
			break
	var prev_disc := bool(lm_ref.get("discovered", false))
	if not lm_ref.is_empty():
		lm_ref["discovered"] = false

	# 1. Roof non-discovery check: walk above the deepest chamber on the surface
	var roof_safe := true
	var mid_pt: Vector3 = (pts[int(pts.size() >> 1)] as Dictionary)["pos"]
	var surf_y := terrain.get_terrain_height(mid_pt.x, mid_pt.z)
	if surf_y > mid_pt.y + 6.0:
		main_node._place_fp_at(mid_pt.x, mid_pt.z, Vector2(mid_pt.x + 1.0, mid_pt.z), 0.0)
		cam_ctrl.in_cave = false
		cam_ctrl.current_cave_id = ""
		main_node._check_discoveries()
		if not lm_ref.is_empty() and bool(lm_ref.get("discovered", false)):
			roof_safe = false
			lm_ref["discovered"] = false

	# 2. Walk from 6m outside portal straight into the cave following spine points
	var outside := Vector2(portal_pos.x, portal_pos.z) - in_dir * 6.0
	var first_spine: Vector3 = (pts[0] as Dictionary)["pos"]
	main_node._place_fp_at(outside.x, outside.y, Vector2(first_spine.x, first_spine.z), 0.0)
	var entered := false
	var discovered_inside := false
	var min_roof_clr := 999.0
	var swims := 0
	var nans := 0

	var spine_2d: Array[Vector2] = []
	for pt_v in pts:
		var pv: Vector3 = (pt_v as Dictionary)["pos"]
		spine_2d.append(Vector2(pv.x, pv.z))

	var si := 0
	for _step in range(360 * _tempo):
		var p2 := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		while si < spine_2d.size() - 1 and p2.distance_to(spine_2d[si]) < 2.5:
			si += 1
		if si >= spine_2d.size() - 1 and p2.distance_to(spine_2d[spine_2d.size() - 1]) < 3.5:
			break
		var dir2 := (spine_2d[si] - p2).normalized()
		cam_ctrl.simulate_walk_step(Vector3(dir2.x, 0.0, dir2.y), DT, false, false)
		if _check_nan(cam_ctrl.player_pos):
			nans += 1
			break
		if cam_ctrl.in_cave and cam_ctrl.current_cave_id == cid:
			entered = true
			var c_data := _caves.query_cave(cam_ctrl.player_pos)
			if bool(c_data.get("inside", false)):
				var clr := float(c_data["ceil_y"]) - cam_ctrl.player_pos.y
				min_roof_clr = minf(min_roof_clr, clr)
			main_node._check_discoveries()
			if not lm_ref.is_empty() and bool(lm_ref.get("discovered", false)):
				discovered_inside = true
		if cam_ctrl.loco_state == "swim":
			swims += 1

	# 3. Exit check (walk out through second portal for through-cave, else back out portal 0)
	var clean_exit := false
	var exit_pt: Vector2
	if bool(cdef.get("is_through", false)) and portals.size() >= 2:
		var p1_info: Dictionary = portals[1]
		var p1_pos: Vector3 = p1_info["pos"]
		var p1_in: Vector2 = (p1_info["in_dir"] as Vector2).normalized()
		exit_pt = Vector2(p1_pos.x, p1_pos.z) - p1_in * 8.0
		for _step in range(180):
			var p2 := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
			if p2.distance_to(exit_pt) < 2.2:
				break
			var dir2 := (exit_pt - p2).normalized()
			cam_ctrl.simulate_walk_step(Vector3(dir2.x, 0.0, dir2.y), DT, false, false)
		clean_exit = not cam_ctrl.in_cave
	else:
		# Walk back out along reversed spine to outside
		var rev: Array[Vector2] = spine_2d.duplicate()
		rev.reverse()
		rev.append(outside - in_dir * 3.0)
		var ri := 0
		for _step in range(360 * _tempo):
			var p2 := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
			while ri < rev.size() - 1 and p2.distance_to(rev[ri]) < 2.5:
				ri += 1
			if ri >= rev.size() - 1 and p2.distance_to(rev[rev.size() - 1]) < 2.8:
				break
			var dir2: Vector2 = (rev[ri] - p2).normalized()
			cam_ctrl.simulate_walk_step(Vector3(dir2.x, 0.0, dir2.y), DT, false, false)
		clean_exit = not cam_ctrl.in_cave

	if not lm_ref.is_empty():
		lm_ref["discovered"] = prev_disc
	var ok := roof_safe and entered and clean_exit and nans == 0 and (lm_ref.is_empty() or discovered_inside) and min_roof_clr > 0.3
	return {
		"id": cid, "ok": ok, "roof_safe": roof_safe,
		"entered_cave": entered, "discovered_inside": discovered_inside,
		"clean_exit": clean_exit, "min_roof_clr": snappedf(min_roof_clr if min_roof_clr < 900.0 else 0.0, 0.01),
		"swim_entries": swims, "nan_count": nans
	}

func _audit_signposts(trails: TrailSystem, terrain: TerrainSystem, min_count: int = 11) -> Dictionary:
	var issues: Array[String] = []
	var checked := 0
	for ch in trails.get_children():
		if ch is Node3D:
			var n3 := ch as Node3D
			if n3.name.begins_with("Signpost") or (n3.get_child_count() > 2 and n3.position.length() > 1.0):
				var p := n3.position
				if terrain.is_water_at(p.x, p.z):
					issues.append("signpost_in_water@(%.1f,%.1f)" % [p.x, p.z])
				var gy := terrain.get_terrain_height(p.x, p.z)
				if p.y < gy - 0.5:
					issues.append("signpost_below_terrain@(%.1f,%.1f) y=%.2f gy=%.2f" % [p.x, p.z, p.y, gy])
				checked += 1
	return {"count": trails.signpost_count, "checked_nodes": checked, "ok": trails.signpost_count >= min_count and issues.is_empty(), "issues": issues}

func _audit_map(hud: GameHUD, cam_ctrl: CameraController) -> Dictionary:
	if hud.hiking_map == null:
		return {"ok": false, "entry_count": 0, "ferrata_count": 0, "boardwalk_count": 0, "bad_bearings": ["missing_map"]}
	hud.hiking_map.refresh_catalog()
	var msum := hud.hiking_map.get_map_summary()
	var bad: Array[String] = []
	for e in hud.hiking_map.entries:
		var brg := hud.hiking_map._bearing_cardinal(Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), e["pos"] as Vector2)
		if not (brg in VALID_BEARINGS):
			bad.append("%s:%s" % [String(e["id"]), brg])
	var ok := int(msum.get("entry_count", 0)) >= 26 and int(msum.get("ferrata_count", 0)) >= 4 and int(msum.get("boardwalk_count", 0)) >= 7 and bad.is_empty()
	return {
		"ok": ok,
		"entry_count": int(msum.get("entry_count", 0)),
		"ferrata_count": int(msum.get("ferrata_count", 0)),
		"boardwalk_count": int(msum.get("boardwalk_count", 0)),
		"bad_bearings": bad
	}

# Real 1:1 maps: everything is read from the map's own data, so a rebuilt map needs no changes here

const LEG_RESUME_M := 30.0 # after a problem, continue this far down the trail
var _part := Vector2i(0, 1) # --verify-part K/N: walk only every N-th leg, so that N runs can share a large map
var _gorges := false # a map with ladders and footbridges on its trails
var _leg_count := 0
var _rock_blocks := {} # blocks whose rocks were compared with the trails
var _ferrata_cells := {} # 12 m squares near iron chains

func _run_real_map(main_node: Node, report_path: String) -> bool:
	var terrain: TerrainSystem = main_node.terrain
	var trails: TrailSystem = main_node.trails
	var ferrata: FerrataSystem = main_node.ferrata
	var data := terrain.real_map_data
	var args := OS.get_cmdline_user_args()
	var arg_i := args.find("--verify-part")
	if arg_i >= 0 and arg_i + 1 < args.size():
		var kn := args[arg_i + 1].split("/")
		_part = Vector2i(int(kn[0]), maxi(1, int(kn[1])))
	for fr in ferrata.ferratas:
		for smp in fr["samples"]:
			var c := Vector2i((Vector2(smp["pos"].x, smp["pos"].z) / 12.0).floor())
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					(_ferrata_cells.get_or_add(c + Vector2i(dx, dz), []) as Array).append(Vector2(smp["pos"].x, smp["pos"].z))
	print("=== ROUTE_VERIFIER START map=%s part=%d/%d ===" % [terrain.map_mode, _part.x, _part.y])
	var report := {
		"timestamp": Time.get_datetime_string_from_system(true),
		"map": terrain.map_mode, "trails": [], "ferratas": [], "waterfalls": [], "landmarks": [], "signposts": {}, "overall_ok": false
	}

	# A. Walk every trail inside the play area; ways shared by several routes are walked once
	var trails_ok := true
	var total_m := 0.0
	var seen := {}
	_gorges = data.has("walkways")
	for tr_var in data.get("trails", []):
		var tr: Dictionary = tr_var
		var in_gorge := _gorges and (tr["points"] as Array).any(func(p: Array) -> bool: return _near_ferrata(Vector2(p[0], p[1]), 3.0))
		var res := _walk_gorge(main_node, tr) if in_gorge else _walk_real_trail(main_node, trails, tr, seen)
		total_m += float(res["walked_m"])
		(report["trails"] as Array).append(res)
		trails_ok = trails_ok and bool(res["ok"])
		if int(res["legs"]) == 0:
			continue
		print("ROUTE_KST ok=%s walked=%.0fm legs=%d%s problems=%d name=\"%s\"" % [
			str(res["ok"]), float(res["walked_m"]), int(res["legs"]), " ladders=%d" % res["ladders"] if res.has("ladders") else "", (res["problems"] as Array).size(), String(res["name"])
		])
		for pr in (res["problems"] as Array).slice(0, 8):
			print("    PROBLEM: %s" % String(pr))

	if _part.x > 0:
		print("=== ROUTE_VERIFIER DONE map=%s part=%d/%d overall_ok=%s km=%.1f ===" % [terrain.map_mode, _part.x, _part.y, str(trails_ok), total_m / 1000.0])
		report["overall_ok"] = trails_ok
		_write_report(report, report_path)
		return trails_ok

	# B. Climb the iron chains
	var ferratas_ok := ferrata.ferratas.size() == (data.get("ferratas", []) as Array).size()
	for fr_var in ferrata.ferratas:
		var res_fr := _climb_ferrata(main_node, fr_var)
		(report["ferratas"] as Array).append(res_fr)
		ferratas_ok = ferratas_ok and bool(res_fr["ok"])
		print("ROUTE_FERRATA ok=%s clipped=%s reached_top=%s gain=%.2f ik=%d end_dist=%.2f name=\"%s\"" % [
			str(res_fr["ok"]), str(res_fr["clipped"]), str(res_fr["reached_top"]), float(res_fr["gain_m"]),
			int(res_fr["max_ik"]), float(res_fr["end_dist"]), String(res_fr["name"])
		])

	# C. Waterfalls must start and end on the ground
	var falls_ok := true
	for wf_var in data.get("waterfalls", []):
		var wf: Dictionary = wf_var
		var gaps := []
		for key in ["top", "bottom"]:
			var p: Array = wf[key]
			gaps.append(snappedf(float(p[1]) - terrain.get_terrain_height(float(p[0]), float(p[2])), 0.01))
		var drop := float(wf["top"][1]) - float(wf["bottom"][1])
		var ok_wf: bool = absf(gaps[0]) < 1.0 and absf(gaps[1]) < 1.0 and drop > (2.5 if _gorges else 5.0)
		falls_ok = falls_ok and ok_wf
		(report["waterfalls"] as Array).append({"name": wf["name"], "ok": ok_wf, "drop_m": snappedf(drop, 0.1), "ground_gap_m": gaps})
		print("ROUTE_WATERFALL ok=%s drop=%.1fm ground_gap=%s name=\"%s\"" % [str(ok_wf), drop, str(gaps), String(wf["name"])])

	# D. Starting at a landmark must leave the hiker on dry ground
	var landmarks_ok := true
	for lm_var in terrain.landmarks:
		var lm: Dictionary = lm_var
		main_node._spawn_at_real_landmark(String(lm["id"]))
		var pp: Vector3 = main_node.cam_ctrl.player_pos
		var off := Vector2(pp.x, pp.z).distance_to(Vector2(lm["pos"].x, lm["pos"].z))
		var ok_lm := not _check_nan(pp) and not terrain.is_water_at(pp.x, pp.z) and off < 60.0
		landmarks_ok = landmarks_ok and ok_lm
		(report["landmarks"] as Array).append({"id": lm["id"], "ok": ok_lm, "spawn_offset_m": snappedf(off, 0.1)})
		if not ok_lm:
			print("ROUTE_LANDMARK ok=false id=%s offset=%.1f" % [String(lm["id"]), off])
	# The places offered in the choice of maps must exist, and the search must find them without accents
	var ids := terrain.landmarks.map(func(l: Dictionary) -> String: return l["id"])
	for start in MapCatalog.get_map(terrain.map_mode)["starts"]:
		if not ids.has(start[0]):
			landmarks_ok = false
			print("ROUTE_LANDMARK ok=false id=%s missing, but offered as a start" % start[0])
	if HikingMapUI._plain(" Ťatliakova CHATA") != "tatliakova chata":
		landmarks_ok = false
		print("ROUTE_LANDMARK ok=false search does not ignore accents")
	print("ROUTE_LANDMARKS ok=%s count=%d" % [str(landmarks_ok), terrain.landmarks.size()])

	# E. Signposts
	var sp_issues: Array[String] = []
	for sp in trails.real_trails.all_signposts():
		if terrain.is_water_at(float(sp["x"]), float(sp["z"])):
			sp_issues.append("signpost_in_water@(%.1f,%.1f)" % [sp["x"], sp["z"]])
		if not trails.real_trails.is_near(Vector2(sp["x"], sp["z"]), 60.0):
			sp_issues.append("signpost_far_from_trails@(%.1f,%.1f)" % [sp["x"], sp["z"]])
	var sp_count := trails.real_trails.all_signposts().size()
	var sp_audit := {"count": sp_count, "ok": sp_issues.is_empty() and sp_count == (data.get("signposts", []) as Array).size(), "issues": sp_issues}
	report["signposts"] = sp_audit
	print("ROUTE_SIGNPOSTS count=%d ok=%s issues=%s" % [int(sp_audit["count"]), str(sp_audit["ok"]), str(sp_audit["issues"])])

	# F. Lifts: the cabins stay above the ground and no tower stands in a trail
	var lifts_ok := true
	var lift_count := 0
	for lift in (main_node.lifts.lifts if main_node.lifts != null else []):
		var path: PackedVector3Array = lift["path"]
		var low := INF
		for i in range(8, path.size() - 8): # they come down to the platforms at both ends
			low = minf(low, path[i].y - terrain.get_terrain_height(path[i].x, path[i].z))
		var blocked := 0
		for i in range(1, lift["points"].size() - 1):
			blocked += int(trails.real_trails.is_near(lift["points"][i], 1.6))
		var ok_lift: bool = low > LiftSystem.KINDS[lift["kind"]]["hang"] + 1.0 and blocked == 0
		lifts_ok = lifts_ok and ok_lift
		lift_count += 1
		print("ROUTE_LIFT ok=%s rope_above_ground=%.1fm towers_in_trails=%d name=\"%s\"" % [str(ok_lift), low, blocked, lift["name"]])
	lifts_ok = lifts_ok and lift_count == (data.get("lifts", []) as Array).size()

	# G. Huts, gates and masts stand on the ground
	var buildings_ok := true
	for inst in main_node.buildings.instances:
		var b: Dictionary = inst["data"]
		var above: float = float(b["y"]) - terrain.get_terrain_height(float(b["x"]), float(b["z"]))
		if absf(above) > 1.5:
			buildings_ok = false
			print("ROUTE_BUILDING ok=false type=%s above_ground=%.1fm at=(%.0f, %.0f)" % [b["type"], above, b["x"], b["z"]])
	print("ROUTE_BUILDINGS ok=%s count=%d" % [str(buildings_ok), main_node.buildings.instances.size()])

	var display_ok := _check_display(main_node, terrain)
	var flight_ok := _check_flight(main_node, terrain)

	var overall: bool = trails_ok and ferratas_ok and falls_ok and landmarks_ok and bool(sp_audit["ok"]) and lifts_ok and buildings_ok and display_ok and flight_ok
	report["overall_ok"] = overall
	print("=== ROUTE_VERIFIER DONE map=%s overall_ok=%s km=%.1f (trails=%s ferratas=%s waterfalls=%s landmarks=%s signposts=%s lifts=%s buildings=%s display=%s flight=%s) ===" % [
		terrain.map_mode, str(overall), total_m / 1000.0, str(trails_ok), str(ferratas_ok), str(falls_ok), str(landmarks_ok), str(sp_audit["ok"]), str(lifts_ok), str(buildings_ok), str(display_ok), str(flight_ok)
	])
	_write_report(report, report_path)
	return overall

func _walk_real_trail(main_node: Node, trails: TrailSystem, tr: Dictionary, seen: Dictionary) -> Dictionary:
	var legs: Array = []
	var leg: Array[Vector2] = []
	var leg_from_shared := false
	var limit: Vector2 = main_node.terrain.play_limit - Vector2(5.0, 5.0)
	for p_var in tr.get("points", []):
		var p := Vector2(float(p_var[0]), float(p_var[1]))
		var cell := Vector2i((p / 4.0).round())
		var skip := absf(p.x) > limit.x or absf(p.y) > limit.y or _near_ferrata(p)
		var shared := not skip and seen.has(cell)
		seen[cell] = true
		if not skip:
			leg.append(p)
		if skip or shared or leg.size() >= 120:
			# Between two shared points the way was walked with the other route
			if leg.size() >= (3 if shared and leg_from_shared else 2):
				legs.append(leg)
			leg = [] as Array[Vector2]
			leg_from_shared = shared
			if not skip:
				leg.append(p)
	if leg.size() >= 2:
		legs.append(leg)

	var walked := 0.0
	var problems: Array[String] = []
	var mine: Array = []
	for l_var in legs:
		if _leg_count % _part.y == _part.x:
			mine.append(l_var)
		_leg_count += 1
	legs = mine
	for l_var in legs:
		var path: Array[Vector2] = l_var
		for p in path:
			var block := Vector2i((p / RealNature.BLOCK).floor())
			if not _rock_blocks.has(block):
				_rock_blocks[block] = true
				for rock in main_node.nature.real.rocks_on_trails(block):
					problems.append("rock with reach %.1f m stands in the trail at %s" % [rock[1], str(rock[0])])
		while path.size() >= 2:
			var res := _walk_path(main_node, trails, String(tr["name"]), path, path[0], path[path.size() - 1], true)
			walked += float(res["dist_m"])
			for h in res["obstacle_hits"]:
				problems.append("hit " + String(h))
			if int(res["swim_entries"]) > 0:
				problems.append("swims %dx between %s and %s" % [int(res["swim_entries"]), str(path[0]), str(path[path.size() - 1])])
			if int(res["unwanted_climbs"]) > 0:
				problems.append("climbs %dx between %s and %s" % [int(res["unwanted_climbs"]), str(path[0]), str(path[path.size() - 1])])
			if bool(res["reached"]):
				break
			var at := Vector2(main_node.cam_ctrl.player_pos.x, main_node.cam_ctrl.player_pos.z)
			problems.append("stuck at (%.1f,%.1f)" % [at.x, at.y])
			var near := 0
			for i in range(path.size()):
				if at.distance_to(path[i]) < at.distance_to(path[near]):
					near = i
			var next := near + 1
			while next < path.size() and path[next].distance_to(at) < LEG_RESUME_M:
				next += 1
			path = path.slice(next)
	return {"name": tr["name"], "id": tr["id"], "ok": problems.is_empty(), "legs": legs.size(), "walked_m": snappedf(walked, 1.0), "problems": problems}

# Walks a trail with ladders and iron steps from its start to its end and climbs whatever is in the way
func _walk_gorge(main_node: Node, tr: Dictionary) -> Dictionary:
	var cam: CameraController = main_node.cam_ctrl
	var path := PackedVector2Array()
	for p in tr["points"]:
		path.append(Vector2(p[0], p[1]))
	var res := {"name": tr["name"], "id": tr["id"], "ok": true, "legs": 1, "walked_m": 0.0, "problems": [] as Array[String], "ladders": 0}
	_leg_count += 1
	if (_leg_count - 1) % _part.y != _part.x:
		res["legs"] = 0
		return res
	main_node._place_fp_at(path[0].x, path[0].y, path[1], 0.0)
	var at := 1
	var problems: Array[String] = res["problems"]
	var climbing := false
	var corner := 1.0 if _tempo == 1 else 0.6 # with short steps it would cut the bends of the footbridges into the railing
	var best := INF
	var idle := 0
	var steps := 0
	while at < path.size() and steps < 60000 * _tempo:
		steps += 1
		var here := Vector2(cam.player_pos.x, cam.player_pos.z)
		if cam.loco_state == "climb" and cam.climb_is_ferrata:
			if not climbing:
				climbing = true
				idle = 0
				res["ladders"] += 1
			idle += 1
			cam.simulate_walk_step(Vector3.ZERO, DT, false, false, 0.0, false, 0.0, 1.0, 0.0)
			if idle < 400 * _tempo:
				continue
		elif climbing:
			# On at the nearest point of the way above the ladder
			climbing = false
			var near := at
			for k in range(at, mini(path.size(), at + 40)):
				if here.distance_to(path[k]) < here.distance_to(path[near]):
					near = k
			at = near
			best = INF
			idle = 0
		if here.distance_to(path[at]) < (corner if at < path.size() - 1 else 2.0):
			at += 1
			best = INF
			idle = 0
			continue
		var d := here.distance_to(path[at])
		idle = 0 if d < best - 0.05 / _tempo else idle + 1
		best = minf(best, d)
		if idle >= 60 * _tempo:
			problems.append("stuck at (%.1f,%.1f) on %s, target (%.1f,%.1f), %s" % [here.x, here.y, cam.get_footing_label(), path[at].x, path[at].y, cam.last_hit_kind])
			while at < path.size() and path[at].distance_to(here) < LEG_RESUME_M:
				at += 1
			if at < path.size():
				main_node._place_fp_at(path[at].x, path[at].y, path[mini(at + 1, path.size() - 1)], 0.0)
			best = INF
			idle = 0
			climbing = false
			continue
		var dir := (path[at] - here).normalized()
		var before := cam.loco_state
		cam.simulate_walk_step(Vector3(dir.x, 0.0, dir.y), DT, false, false)
		res["walked_m"] += here.distance_to(Vector2(cam.player_pos.x, cam.player_pos.z))
		if cam.loco_state == "swim" and before != "swim":
			problems.append("swims at (%.1f,%.1f)" % [here.x, here.y])
		if cam.loco_state == "climb" and not cam.climb_is_ferrata:
			problems.append("climbs the rock at (%.1f,%.1f)" % [here.x, here.y])
			cam.simulate_walk_step(Vector3.ZERO, DT, false, false, 0.0, true)
	res["walked_m"] = snappedf(res["walked_m"], 1.0)
	res["ok"] = problems.is_empty()
	return res

func _near_ferrata(p: Vector2, reach: float = 12.0) -> bool:
	for q in _ferrata_cells.get(Vector2i((p / 12.0).floor()), []):
		if p.distance_to(q) < reach:
			return true
	return false

# G. The instruments must measure a known walk, and the names must not show places behind a mountain
# The drone crosses the map low and fast without touching the ground, keeps inside the map, and the hiker waits or lands
static func _check_flight(main_node: Node, terrain: TerrainSystem) -> bool:
	var cam_ctrl: CameraController = main_node.cam_ctrl
	var start: Vector3 = terrain.landmarks[0]["pos"]
	main_node._place_fp_at(start.x, start.z, Vector2(start.x, start.z - 100.0))
	for _i in range(20):
		cam_ctrl.simulate_walk_step(Vector3.ZERO, DT, false, false)
	var hiker := cam_ctrl.player_pos
	var look := cam_ctrl.yaw
	cam_ctrl.start_flight()
	var flight := cam_ctrl.flight
	var ok := flight.active and cam_ctrl.is_avatar_visible()
	var closest := INF
	var jolts := 0 # steps in which only the last safeguard kept the drone above the ground
	var flown := 0.0
	flight.change_speed(9)
	for corner in [Vector2(-1.0, -1.0), Vector2(1.0, 1.0), Vector2(1.0, -1.0), Vector2(-1.0, 1.0)]:
		var goal: Vector2 = corner * (terrain.play_limit + Vector2(500.0, 500.0))
		for i in range(int(60.0 / DT)):
			var way := (goal - Vector2(flight.pos.x, flight.pos.z)).normalized()
			var before := flight.pos
			flight.step(DT, Vector3(way.x, -0.5, way.y), i % 400 > 200, cam_ctrl.yaw)
			flown += before.distance_to(flight.pos)
			closest = minf(closest, flight.pos.y - flight.lowest(flight.pos.x, flight.pos.z))
			if flight.pos.y - before.y > flight.climb_limit * DT + 0.5:
				jolts += 1
	ok = ok and closest > -0.01 and absf(flight.pos.x) <= terrain.play_limit.x and absf(flight.pos.z) <= terrain.play_limit.y
	for i in range(int(90.0 / DT)):
		flight.step(DT, Vector3.UP, true, 0.0)
	var top := flight.pos.y + terrain.elevation_offset_m
	ok = ok and top < 5000.0 and cam_ctrl.player_pos == hiker
	cam_ctrl.end_flight()
	var back := cam_ctrl.camera.global_position.distance_to(hiker)
	ok = ok and not flight.active and cam_ctrl.player_pos == hiker and is_equal_approx(cam_ctrl.yaw, look) and back < 25.0

	# Landing beside other places: the hiker stands there on dry ground
	var landed := 0
	var tried := 0
	for i in range(0, terrain.landmarks.size(), maxi(1, terrain.landmarks.size() / 12)):
		var p: Vector3 = terrain.landmarks[i]["pos"]
		cam_ctrl.start_flight()
		flight.pos = p + Vector3(12.0, 80.0, 9.0)
		var at: Vector2 = main_node._find_landing(Vector2(flight.pos.x, flight.pos.z))
		main_node._land_here()
		if at == Vector2.INF: # too steep or water, the drone flies on
			ok = ok and flight.active
			cam_ctrl.end_flight()
			continue
		tried += 1
		for _i in range(20):
			cam_ctrl.simulate_walk_step(Vector3.ZERO, DT, false, false)
		var off := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(Vector2(p.x + 12.0, p.z + 9.0))
		if not flight.active and cam_ctrl.on_ground and cam_ctrl.loco_state == "walk" and off < 60.0:
			landed += 1
		else:
			print("  LANDING PROBLEM %s off=%.1f state=%s ground=%s" % [terrain.landmarks[i]["id"], off, cam_ctrl.loco_state, str(cam_ctrl.on_ground)])
	ok = ok and landed == tried and tried > 0
	flight.gear = 3
	print("ROUTE_FLIGHT ok=%s flown=%.1fkm closest=%.2fm jolts=%d ceiling=%.0fm back=%.1fm landed=%d/%d" % [str(ok), flown / 1000.0, closest, jolts, top, back, landed, tried])
	return ok

static func _check_display(main_node: Node, terrain: TerrainSystem) -> bool:
	var tools := HikeInstruments.new()
	main_node.add_child(tools)
	tools.setup(terrain)
	var cam := Camera3D.new()
	main_node.add_child(cam)
	var headings := []
	for look in [Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(-1, 0, 0), Vector3(1, -0.4, -1)]: # N, E, S, W, NE
		cam.look_at_from_position(Vector3.ZERO, look)
		tools.track(0.1, Vector3.ZERO, cam, null)
		headings.append("%s%d" % [HikeInstruments.point_name(tools.heading), roundi(tools.heading) % 360])
	# 400 m over the terrain at 5 km/h, ten steps a second
	var at := Vector2(terrain.landmarks[0]["pos"].x, terrain.landmarks[0]["pos"].z)
	var step := 5.0 / 3.6 * 0.1
	var length := 0.0
	var up := 0.0
	var last := Vector3.INF
	var first := Vector3.INF
	for i in range(int(400.0 / step)):
		var p := at + Vector2(0.6, 0.8) * step * i
		var feet := Vector3(p.x, terrain.get_terrain_height(p.x, p.y), p.y)
		tools.track(0.1, feet, cam, at)
		if last != Vector3.INF:
			length += feet.distance_to(last)
			up += feet.y - last.y
		else:
			first = feet
			tools.walked_m = 0.0
			tools.climbed_m = 0.0
			tools.descended_m = 0.0
		last = feet
	var ok := headings == ["N0", "E90", "S180", "W270", "NE45"]
	ok = ok and absf(tools.walked_m - length) < 1.0 and tools.speed_kmh >= 4.9 and tools.speed_kmh < 9.0
	ok = ok and absf(tools.climbed_m - tools.descended_m - up) <= 2.1 and absf(tools.altitude - last.y - terrain.elevation_offset_m) < 0.1
	ok = ok and absf(wrapf(tools.target_bearing - 323.0, -180.0, 180.0)) < 1.0 # back to the start, against (0.6, 0.8)
	ok = ok and HikeInstruments.number(12345.6, 1) == "12\u00a0345,6" and HikeInstruments.distance(950.0) == "950 m"

	var names := PlaceLabels.new()
	main_node.add_child(names)
	names.setup(terrain)
	var seen := 0
	var wrong := 0
	for p in names._places.slice(0, 40):
		for q in names._places.slice(0, 40):
			var from: Vector3 = p["at"]
			var to: Vector3 = q["at"]
			var d := from.distance_to(to)
			if d < 300.0 or d > 12000.0 or not names.sees(from, to):
				continue
			seen += 1
			# Every 5 m, without the last part that belongs to the place itself
			var end := 1.0 - maxf(60.0, d * 0.02) / d
			var t := 20.0 / d
			while t < end:
				var r := from.lerp(to, t)
				if terrain.get_terrain_height(r.x, r.z) > r.y + 12.0:
					wrong += 1
					break
				t += 5.0 / d
	ok = ok and seen > 0 and wrong * 50 <= seen
	print("ROUTE_DISPLAY ok=%s headings=%s walked=%.1f/%.1fm speed=%.1fkm/h up=%.1f down=%.1f real=%.1f back=%.0f seen=%d hidden_but_seen=%d" % [
		str(ok), str(headings), tools.walked_m, length, tools.speed_kmh, tools.climbed_m, tools.descended_m, up, tools.target_bearing, seen, wrong])
	for n in [tools, cam, names]:
		n.queue_free()
	return ok
