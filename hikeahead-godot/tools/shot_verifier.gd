class_name ShotVerifier
extends RefCounted

# Screenshot runs, called once per frame by main.gd:
#   --verify-shots DIR   step_suite(), the 24-test suite on the wilderness map
#   --verify-real DIR    step_real_map(), landmark screenshots of a real map

const MainScript := preload("res://scripts/main.gd")
const TEST_COUNT := 25 # Update when adding or removing a VERIFY_ test in step_suite()

# Landmark, landmark to look at, offset from the first one in metres, pitch, with names. A place on a trail can stand
# instead of a landmark, given in metres on the map.
const REAL_SHOTS := {
	"tatry": [
		["sliezsky_dom", "velicke_pleso", Vector2(24, 34), 0.05],
		["polsky_hreben", "vychodna_vysoka", Vector2(0, 0), 0.06],
		["teryho_chata", "priecne_sedlo", Vector2(0, 0), 0.06],
		["hrebienok", "lomnicky_stit", Vector2(0, 0), 0.06],
		["velke_hincovo_pleso", "vysne_koprovske_sedlo", Vector2(0, 0), 0.02],
		["krivan", "strbske_pleso", Vector2(0, 0), -0.06],
		["strbske_pleso", "krivan", Vector2(0, 0), 0.05],
		["tatliakova_chata", "banikov", Vector2(20, 20), 0.08],
		["banikov", "sivy_vrch", Vector2(0, 0), -0.05],
		["ziarska_chata", "ziarske_sedlo", Vector2(0, 0), 0.06],
		["podbanske", "krivan", Vector2(0, 0), 0.05],
		["tatranska_kotlina", "zdiar", Vector2(0, 0), 0.05],
	],
	"nizke_tatry": [
		["kamenna_chata", "dumbier", Vector2(0, 0), 0.04],
		["chopok", "kamenna_chata", Vector2(0, 0), -0.05],
		["chopok", "rotunda_na_chopku", Vector2(-150, -40), 0.02],
		["chopok", "dumbier", Vector2(0, 0), -0.02, true],
		["chata_kosodrevina", "chopok", Vector2(0, 0), 0.08],
		["jasna", "chopok", Vector2(0, 0), 0.08],
		["dumbier", "stefanikova_chata", Vector2(0, 0), -0.08],
		["stefanikova_chata", "dumbier", Vector2(0, 0), 0.06],
		["donovaly", "nova_hola", Vector2(0, 0), 0.05],
		["durkova", "durkova", Vector2(20, 22), 0.05],
		["certovica", "lajstroch", Vector2(0, 0), 0.05],
		["andrejcova", "andrejcova", Vector2(20, 20), 0.05],
		["kralova_hola", "telgart", Vector2(0, 0), 0.10],
		["telgart", "kralova_hola", Vector2(0, 0), 0.06],
		["demanovska_jaskyna_slobody", "krakova_hola", Vector2(0, 0), 0.06],
	],
	"slovensky_raj": [
		["sucha_bela", "sucha_bela", Vector2(0, 0), 0.03],
		[Vector2(-1934.6, -4663.9), Vector2(-1935.4, -4640.0), Vector2(0, 0), 0.03],
		[Vector2(-1882.9, -3814.0), Vector2(-1895.0, -3796.0), Vector2(0, 0), 0.12],
		[Vector2(-1735.0, -3428.2), Vector2(-1737.0, -3412.0), Vector2(0, 0), 0.10],
		[Vector2(-980.6, 4666.0), Vector2(-984.8, 4650.0), Vector2(0, 0), 0.15],
		[Vector2(211.8, -1451.3), Vector2(203.0, -1451.0), Vector2(0, 0), 0.25],
		[Vector2(225.7, -2382.9), Vector2(262.0, -2366.0), Vector2(0, 0), 0.15],
		[Vector2(10.9, -4463.9), Vector2(40.0, -4476.0), Vector2(0, 0), 0.02],
		[Vector2(1025.8, -4000.3), Vector2(990.0, -3985.0), Vector2(0, 0), 0.02],
		[Vector2(388.3, -4581.1), Vector2(425.0, -4575.0), Vector2(0, 0), 0.02],
		["tomasovsky_vyhlad", "hrdlo_hornadu", Vector2(0, 0), -0.08],
		["klastorisko", "klastorisko", Vector2(20, 20), 0.05],
		["geravy", "havrania_skala", Vector2(0, 0), 0.03],
		["stratensky_kanon", "stratensky_kanon", Vector2(0, 0), 0.10],
	],
	"teryho": [
		["hrebienok", "hrebienok", Vector2(12, 20), 0.05],
		["vodopady", "vodopady", Vector2(10, 26), 0.12],
		["zamkovskeho", "zamkovskeho", Vector2(16, 22), 0.06],
		["teryho_chata", "teryho_chata", Vector2(22, 32), 0.06],
		["priecne_sedlo", "zbojnicka_chata", Vector2(16, 22), 0.08],
		["zbojnicka_chata", "zbojnicka_chata", Vector2(22, 22), 0.05],
	],
	"velicka": [
		["polianka", "sliezsky_dom", Vector2(0, 0), 0.06],
		["sliezsky_dom", "velicke_pleso", Vector2(24, 34), 0.05],
		["velicke_pleso", "gerlach", Vector2(68, 88), 0.06],
		["dlhe_pleso", "polsky_hreben", Vector2(24, 32), 0.06],
		["polsky_hreben", "vychodna_vysoka", Vector2(16, 22), 0.06],
		["vychodna_vysoka", "gerlach", Vector2(0, 0), -0.05],
	],
}
const SHOT_FRAMES := 45 # from the teleport to the picture; indirect light needs about 30 frames

var main: MainScript
var frame := 0
var _run_count := 0
var _ok_count := 0
var _run_start := Vector2(36.0, 92.0)
var _run_end := Vector2(18.0, 68.0)

func _init(p_main: MainScript) -> void:
	main = p_main

func step_real_map() -> void:
	frame += 1
	if DisplayServer.get_name() == "headless":
		push_error("--verify-real takes screenshots and needs a display; for a headless check use --map NAME --verify-routes FILE")
		main.get_tree().quit(1)
		return
	if frame == 1 and main.hud != null and main.hud.toast_box != null:
		for ch in main.hud.toast_box.get_children():
			ch.queue_free()
	var shots: Array = REAL_SHOTS.get(main._cli_map, REAL_SHOTS["velicka"])
	var k := (frame - 8) / SHOT_FRAMES
	var step := (frame - 8) % SHOT_FRAMES
	if frame >= 8 and k < shots.size():
		var sh: Array = shots[k]
		if step == 0:
			main.hud.set_labels_visible(sh.size() > 4) # with the names of the places
			_go_to_real_shot(sh[0], sh[1], sh[2], float(sh[3]))
		elif step == SHOT_FRAMES - 1:
			_save_real_shot("%02d_%s.png" % [k + 1, sh[0] if sh[0] is String else "trail"])
	elif k == shots.size() and step == 0: # the first place from the drone
		main.hud.set_labels_visible(true)
		_go_to_real_shot(shots[0][0], shots[0][1], shots[0][2], 0.0)
		main.cam_ctrl.start_flight()
		main.cam_ctrl.flight.pos.y += 220.0
		main.cam_ctrl.flight.pitch = -0.35
	elif k == shots.size() and step == SHOT_FRAMES - 1:
		_save_real_shot("%02d_drone.png" % (k + 1))
		main.cam_ctrl.end_flight()
	elif k == shots.size() + 1 and step == 0:
		main.hud.set_map_open(true)
	elif k == shots.size() + 1 and step == SHOT_FRAMES - 1:
		_save_real_shot("%02d_map.png" % (k + 1))
		main.hud.hiking_map.view_zoom = 1.0
		main.hud.hiking_map._clamp_view_center()
		main.hud.hiking_map._maps_popup.visible = true
	elif k == shots.size() + 2 and step == SHOT_FRAMES - 1:
		_save_real_shot("%02d_choice.png" % (k + 1))
		var all_ok := _far_view_ok() and _sun_ok() and _ok_count == shots.size() + 3
		print("REAL_VERIFY_DONE saved=%d expected=%d ok=%s" % [_ok_count, shots.size() + 3, str(all_ok)])
		main.get_tree().quit(0 if all_ok else 1)

# On a clear day more than half of the light of a mountain 40 km away arrives, and there is land to be seen that far
func _far_view_ok() -> bool:
	var light := exp(-main.atmosphere.env.fog_density * 40000.0)
	var reach := INF
	if main.terrain.real_map_data["meta"].has("horizon"):
		var land := AABB()
		for mi in main.terrain.get_children():
			if mi is MeshInstance3D and mi.material_override == main.terrain.horizon_material:
				land = land.merge(mi.mesh.get_aabb())
		reach = minf(land.end.x - main.terrain.half_world.x, land.end.z - main.terrain.half_world.y)
	var ok := light > 0.5 and reach > 40000.0 and main.cam_ctrl.camera.far > 9000.0
	print("REAL_FAR_VIEW light_from_40km=%.2f land_around_m=%.0f ok=%s" % [light, reach, str(ok)])
	return ok

# North is -z: the sun rises in the east, stands in the south at noon, sets in the west, and lights the slopes from there
func _sun_ok() -> bool:
	var atmo := main.atmosphere
	var now := atmo.time_of_day
	var lit: Array[String] = []
	var ok := true
	for want: Array in [[7.0, Vector2(1, 0)], [12.0, Vector2(0, 1)], [17.0, Vector2(-1, 0)]]:
		atmo.time_of_day = want[0]
		atmo.apply_lighting(0.0)
		var from := atmo.sun.global_basis.z # a light shines along -z
		var sky: Vector3 = atmo.sky_mat.get_shader_parameter("sun_dir")
		ok = ok and Vector2(from.x, from.z).normalized().dot(want[1]) > 0.9 and from.angle_to(sky) < 0.05
		lit.append("%d:00=%d/%d" % [int(want[0]), posmod(roundi(rad_to_deg(atan2(from.x, -from.z))), 360), roundi(rad_to_deg(asin(from.y)))])
	atmo.time_of_day = now
	atmo.apply_lighting(0.0)
	print("REAL_SUN azimuth/height %s ok=%s" % [" ".join(lit), str(ok)])
	return ok

func _go_to_real_shot(id: Variant, look_id: Variant, offset: Vector2, pitch: float) -> void:
	var at: Vector2 = id if id is Vector2 else Vector2.INF
	var look: Vector2 = look_id if look_id is Vector2 else Vector2.INF
	for lm in main.terrain.landmarks:
		var p := Vector2(lm["pos"].x, lm["pos"].z)
		if id is String and lm["id"] == id:
			at = p
			if look == Vector2.INF:
				look = lm["look_at"]
		if look_id is String and lm["id"] == look_id:
			look = p
	if at == Vector2.INF:
		push_error("REAL_SHOT: map %s has no landmark %s" % [main._cli_map, id])
		return
	var dry := main._find_dry_pos(at.x + offset.x, at.y + offset.y) if offset != Vector2.ZERO else (at if id is Vector2 else main._landmark_arrival_pos(Vector3(at.x, 0.0, at.y)))
	main._place_fp_at(dry.x, dry.y, look, pitch)
	main.cam_ctrl.set_view_mode("drone", true)
	main.cam_ctrl.drone_dist = 5.0 if id is Vector2 else 8.5
	main.cam_ctrl.drone_pitch = 0.20
	main.cam_ctrl._sync_immediate()
	main.terrain.snap_clipmap()
	print("REAL_SHOT map=%s prep=%s asl=%.0fm" % [main._cli_map, str(id), main.cam_ctrl.get_feet_elevation()])

func _save_real_shot(file: String) -> void:
	var img := main.get_viewport().get_texture().get_image()
	var ok := img != null and img.save_png(main.verify_velicka_dir.path_join(file)) == OK
	_result(ok)
	print("REAL_SHOT saved=%s ok=%s" % [file, str(ok)])

# Counts a test and returns its result as text for the log line. A test that a script error cuts short is never counted.
# Walks and runs along the trail as fast as people do: a foot on the ground must not slide or sink into it
func _check_steps(dir: Vector3) -> void:
	var cam: CameraController = main.cam_ctrl
	var av: PlayerAvatar = cam.avatar
	var dt := 1.0 / 60.0
	cam.quick_pace = false
	var said: Array[String] = []
	var all_ok := true
	for running in [false, true]:
		main._place_fp_at(_run_start.x, _run_start.y, _run_end, -0.04)
		cam.set_view_mode("drone", true)
		var slip := 0.0
		var sunk := 0.0
		var steps := 0
		var last := [Vector3.INF, Vector3.INF]
		var last_heel := [false, false]
		var was_down := [true, true]
		var from := Vector3.ZERO
		for n in range(150):
			cam.simulate_walk_step(dir, dt, running, false)
			cam._sync_avatar(dt, true, running)
			if n == 30:
				from = cam.player_pos
			for i in range(2):
				var ankle: Vector3 = av.skeleton.global_transform * av.skeleton.get_bone_global_pose(int(av._bones["l_foot" if i == 0 else "r_foot"])).origin
				var foot: Basis = av._foot_basis(av._foot_up[i], av._foot_yaw[i]) * Basis(Vector3.RIGHT, av._foot_pitch[i])
				var on_heel: bool = av._foot_pitch[i] >= 0.0
				var sole := ankle + foot * Vector3(0.0, -av._ankle_y, av.HEEL_BACK if on_heel else -av._ball)
				if av._planted[i] and n > 30:
					sunk = maxf(sunk, main.terrain.get_terrain_height(sole.x, sole.z) - sole.y)
					if was_down[i] and last_heel[i] == on_heel:
						slip = maxf(slip, sole.distance_to(last[i]))
					elif not was_down[i]:
						steps += 1
				last[i] = sole
				last_heel[i] = on_heel
				was_down[i] = av._planted[i]
		var kmh := Vector2(cam.player_pos.x - from.x, cam.player_pos.z - from.z).length() / (119.0 * dt) * 3.6
		var ok := slip < 0.01 and sunk < 0.04 and steps >= (5 if running else 3) and kmh > (11.0 if running else 4.0) and kmh < (20.0 if running else 7.5)
		all_ok = all_ok and ok
		said.append("%s=%.1fkm/h steps=%d slip=%.1fmm sunk=%.1fmm" % ["run" if running else "walk", kmh, steps, slip * 1000.0, sunk * 1000.0])
	cam.quick_pace = true
	print("VERIFY_STEPS %s ok=%s" % [" ".join(said), _result(all_ok)])

func _result(ok: bool) -> String:
	_run_count += 1
	if ok:
		_ok_count += 1
	return str(ok)

# The left hip has to be on the left (-X) side of the avatar; a badly posed rig walks backwards
func _hiker_faces_forward(av: PlayerAvatar) -> bool:
	var to_char := av.char_space_node.global_transform.affine_inverse() * av.skeleton.global_transform
	var left := to_char * av.skeleton.get_bone_global_pose(int(av._bones["l_upleg"])).origin
	var right := to_char * av.skeleton.get_bone_global_pose(int(av._bones["r_upleg"])).origin
	return left.x < right.x - 0.05

func step_suite() -> void:
	frame += 1
	if frame == 4:
		var rx := TerrainMath.river_center_x(64.0)
		var b_chk := main.buildings.can_place("bridge", rx, 64.0, 0.0, true)
		var bld := main.buildings.place_building("bridge", rx, 64.0, 0.0, {}, true)
		var ea: Array = bld["end_a"]
		var eb: Array = bld["end_b"]
		var va := Vector2(float(ea[0]), float(ea[1]))
		var vb := Vector2(float(eb[0]), float(eb[1]))
		var east_end := vb if vb.x > va.x else va
		var west_end := va if vb.x > va.x else vb
		main.trails.register_bridge_span(va, vb, String(bld["id"]))
		main.trails.add_path_segment(38.0, 96.0, east_end.x, east_end.y, "dirt", 5000)
		main.trails.add_path_segment(west_end.x, west_end.y, -6.0, 62.0, "dirt", 5000)
		_run_start = Vector2(38.0, 96.0).lerp(east_end, 0.16)
		_run_end = east_end
		main.buildings.place_building("trailhead", 38.0, 96.0, 0.4)
		main.buildings.place_building("viewpoint", -6.0, 62.0, 1.2)
		main.buildings.place_building("hut", 44.0, 82.0, -0.55)
		main._recompute_park()

		# 1) Tree blocking still enforced (never auto-climbs trees)
		var t_obs := main.nature.find_sample_obstacle("tree", 2.0, main.terrain)
		var tx := float(t_obs["x"])
		var tz := float(t_obs["z"])
		var tr := float(t_obs["r"])
		main._place_fp_at(tx + tr + 2.4, tz, Vector2(tx, tz))
		var tree_hit := ""
		for _s in range(38):
			main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
			if main.cam_ctrl.last_hit_kind != "":
				tree_hit = main.cam_ctrl.last_hit_kind
		var t_dist := Vector2(main.cam_ctrl.player_pos.x - tx, main.cam_ctrl.player_pos.z - tz).length()
		print("VERIFY_WALK_TREE dist=%.2f min_req=%.2f hit=%s state=%s ok=%s" % [t_dist, tr + 0.38, tree_hit, main.cam_ctrl.loco_state, _result(t_dist >= tr + 0.38 and tree_hit == "tree" and main.cam_ctrl.loco_state == "walk")])

		# 2) Jump takeoff, airborne footing, and landing
		main._place_fp_at(36.0, 92.0, Vector2(20.0, 74.0))
		var j_base_y := main.cam_ctrl.player_pos.y
		var j_peak := j_base_y
		var saw_air := false
		main.cam_ctrl.simulate_walk_step(Vector3(0.0, 0.0, -1.0), 0.05, false, true)
		for _s in range(28):
			main.cam_ctrl.simulate_walk_step(Vector3(0.0, 0.0, -1.0), 0.05, false, false)
			j_peak = maxf(j_peak, main.cam_ctrl.player_pos.y)
			if not main.cam_ctrl.on_ground and main.cam_ctrl.footing_label == "Airborne":
				saw_air = true
		var j_gain := j_peak - j_base_y
		print("VERIFY_JUMP gain=%.2f saw_air=%s landed=%s ok=%s" % [j_gain, str(saw_air), str(main.cam_ctrl.on_ground), _result(j_gain >= 1.30 and saw_air and main.cam_ctrl.on_ground)])

		# 3) Automatic boulder climb & mantle (walking into rock, NO F key)
		var r_obs := main.nature.find_sample_obstacle("rock", 1.05, main.terrain)
		var rrx := float(r_obs["x"])
		var rrz := float(r_obs["z"])
		var rr := float(r_obs["r"])
		var rtop := float(r_obs["top_y"])
		main._place_fp_at(rrx + rr + 1.4, rrz, Vector2(rrx, rrz))
		var rock_latched := false
		for _s in range(55):
			main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
			if main.cam_ctrl.loco_state == "climb":
				rock_latched = true
			elif rock_latched and main.cam_ctrl.loco_state == "walk":
				break
		var r_feet := main.cam_ctrl.player_pos.y - 1.85
		var r_state := main.cam_ctrl.loco_state
		# The same with the short steps of a smooth picture and as fast as people climb
		main._place_fp_at(rrx + rr + 1.4, rrz, Vector2(rrx, rrz))
		main.cam_ctrl.quick_pace = false
		var slow_latched := false
		for _s in range(240):
			main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 1.0 / 60.0, false, false)
			if main.cam_ctrl.loco_state == "climb":
				slow_latched = true
			elif slow_latched:
				break
		main.cam_ctrl.quick_pace = true
		var slow_feet := main.cam_ctrl.player_pos.y - 1.85
		print("VERIFY_AUTO_CLIMB_ROCK latched=%s top=%.2f feet=%.2f slow_feet=%.2f end=%s stam=%.1f ok=%s" % [
			str(rock_latched), rtop, r_feet, slow_feet, r_state, main.cam_ctrl.stamina,
			_result(rock_latched and r_state == "walk" and minf(r_feet, slow_feet) >= rtop - 0.15 and main.cam_ctrl.stamina == 100.0)
		])

		# 4) Automatic cliff climb (walking into Ironwall Buttress, NO F key, NO stamina drain)
		main._place_fp_at(-54.0, -20.0, Vector2(-66.0, -28.0))
		var dir_cliff := Vector3(-12.0, 0.0, -8.0).normalized()
		var cliff_latched := false
		var c_start_y := main.cam_ctrl.player_pos.y - 1.85
		for _s in range(95):
			main.cam_ctrl.simulate_walk_step(dir_cliff, 0.05, false, false)
			if main.cam_ctrl.loco_state == "climb":
				if not cliff_latched:
					cliff_latched = true
					c_start_y = main.cam_ctrl.player_pos.y - 1.85
		var c_gain := (main.cam_ctrl.player_pos.y - 1.85) - c_start_y
		print("VERIFY_AUTO_CLIMB_CLIFF latched=%s state=%s gain=%.2f stam=%.1f stam_vis=%s ok=%s" % [
			str(cliff_latched), main.cam_ctrl.loco_state, c_gain, main.cam_ctrl.stamina, str(main.hud.is_stamina_visible()),
			_result(cliff_latched and main.cam_ctrl.loco_state == "climb" and c_gain >= 5.0 and main.cam_ctrl.stamina == 100.0 and not main.hud.is_stamina_visible())
		])

		# 5) Wall-jump off cliff cleanly detaches & launches away from rock
		var pre_wj := Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z)
		var c_n := main.cam_ctrl.climb_normal
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, true)
		var wj_state := main.cam_ctrl.loco_state
		var wj_vel := main.cam_ctrl.vel_y
		for _s in range(4):
			main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		var post_wj := Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z)
		var push_away := (post_wj - pre_wj).dot(c_n)
		print("VERIFY_CLIMB_WALL_JUMP state=%s vy=%.2f push=%.2f ok=%s" % [
			wj_state, wj_vel, push_away,
			_result(wj_state == "walk" and not main.cam_ctrl.on_ground and wj_vel > 4.0 and push_away > 0.6)
		])

		# 6) Fluid Automatic Swim: smooth entry, glide inertia, surface look-down, pitch auto-dive/surface, shore exit
		var w_sx := 14.0
		var w_sz := 28.0
		while main.terrain.get_water_depth(w_sx, w_sz) > 0.02 and w_sx < 55.0:
			w_sx += 1.0
		while main.terrain.get_water_depth(w_sx, w_sz) <= 0.02 and w_sx > 4.0:
			w_sx -= 0.5
		main._place_fp_at(w_sx + 2.5, w_sz, Vector2(w_sx - 8.0, w_sz))
		var max_entry_jump := 0.0
		for _s in range(52):
			var prev_l := main.cam_ctrl.loco_state
			var prev_eye := main.cam_ctrl.visual_eye_y
			main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
			if prev_l == "walk" and main.cam_ctrl.loco_state == "swim":
				max_entry_jump = absf(main.cam_ctrl.visual_eye_y - prev_eye)
		var swim_wd := main.terrain.get_water_depth(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z)
		var entered_swim := main.cam_ctrl.loco_state == "swim" and swim_wd > 1.2 and main.cam_ctrl.stamina == 100.0 and not main.hud.is_stamina_visible() and max_entry_jump < 0.25
		# Test fluid water glide when releasing W
		var pre_glide := Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z)
		for _s in range(10):
			main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		var glide_dist := Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z).distance_to(pre_glide)
		# Surface look-down (-0.45) stays comfortably on surface without flickering underwater
		main.cam_ctrl.pitch = -0.45
		var surface_flicker := 0
		for _s in range(20):
			main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
			if main.cam_ctrl.is_underwater:
				surface_flicker += 1
		# Steep look-down (-0.75) auto-dives cleanly
		main.cam_ctrl.pitch = -0.75
		for _s in range(26):
			main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
		var auto_dived := main.cam_ctrl.is_underwater
		# Look up (0.50) surfaces smoothly
		main.cam_ctrl.pitch = 0.50
		for _s in range(28):
			main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
		var auto_surf := not main.cam_ctrl.is_underwater
		main.cam_ctrl.pitch = 0.0
		for _s in range(160):
			main.cam_ctrl.simulate_walk_step(Vector3(1.0, 0.0, 0.0), 0.05, false, false)
			if main.cam_ctrl.loco_state == "walk":
				break
		print("VERIFY_AUTO_SWIM swim=%s entry_dy=%.2f glide=%.2f flicker=%d dive=%s surf=%s exit=%s ok=%s" % [
			str(entered_swim), max_entry_jump, glide_dist, surface_flicker, str(auto_dived), str(auto_surf), main.cam_ctrl.loco_state,
			_result(entered_swim and glide_dist > 0.15 and surface_flicker == 0 and auto_dived and auto_surf and main.cam_ctrl.loco_state == "walk")
		])

		# 7) Bridge + Dirt trail check
		var br_dir := (vb - va).normalized()
		main._place_fp_at(va.x, va.y, vb)
		for _s in range(95):
			main.cam_ctrl.simulate_walk_step(Vector3(br_dir.x, 0.0, br_dir.y), 0.05, false, false)
			if Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z).distance_to(vb) < 1.2:
				break
		var end_dist := Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z).distance_to(vb)
		var t_mid := Vector2(38.0, 96.0).lerp(east_end, 0.35)
		main._place_fp_at(t_mid.x, t_mid.y, east_end)
		var tr_dir := (east_end - t_mid).normalized()
		var trail_clean := true
		for _s in range(20):
			main.cam_ctrl.simulate_walk_step(Vector3(tr_dir.x, 0.0, tr_dir.y), 0.05, false, false)
			if main.cam_ctrl.last_hit_kind != "":
				trail_clean = false
		print("VERIFY_BRIDGE_TRAIL ok=%s end_dist=%.2f footing=%s clean=%s" % [
			_result(b_chk["ok"] and end_dist < 1.6 and trail_clean and main.cam_ctrl.footing_label == "Dirt Trail"),
			end_dist, main.cam_ctrl.footing_label, str(trail_clean)
		])

		# 8) Aquatic Flora & Fish Population Assertions
		var flora_ok := (
			main.nature.aquatic_kelp_count >= 500
			and main.nature.aquatic_weed_count >= 600
			and main.nature.aquatic_lily_count >= 180
			and main.nature.aquatic_flower_count >= 35
			and main.nature.aquatic_stone_count >= 200
			and main.nature.aquatic_poked_above_count == 0
		)
		print("VERIFY_AQUATIC_FLORA kelp=%d weeds=%d lilies=%d flowers=%d stones=%d poked=%d ok=%s" % [
			main.nature.aquatic_kelp_count, main.nature.aquatic_weed_count, main.nature.aquatic_lily_count,
			main.nature.aquatic_flower_count, main.nature.aquatic_stone_count, main.nature.aquatic_poked_above_count, _result(flora_ok)
		])
		var f_sum := main.wildlife.get_fish_summary()
		var fish_ok := int(f_sum["total"]) >= 160 and int(f_sum["submerged_ok"]) == int(f_sum["total"]) and int(f_sum["dry_errors"]) == 0
		print("VERIFY_FISH total=%d trout=%d salmon=%d minnow=%d submerged=%d dry_err=%d ok=%s" % [
			int(f_sum["total"]), int(f_sum["trout"]), int(f_sum["salmon"]), int(f_sum["minnow"]),
			int(f_sum["submerged_ok"]), int(f_sum["dry_errors"]), _result(fish_ok)
		])

		# 9) Follow-Drone Camera Mode & Hiker Avatar Verification
		main._place_fp_at(38.0, 92.0, Vector2(0.0, 40.0), -0.04)
		main.cam_ctrl.set_view_mode("drone", true)
		var d_on_ok: bool = main.cam_ctrl.view_mode == "drone" and main.cam_ctrl.is_avatar_visible() and not main.hud.crosshair.visible
		main.cam_ctrl.adjust_drone_zoom(-15.0)
		var d_min := main.cam_ctrl.drone_dist
		main.cam_ctrl.adjust_drone_zoom(35.0)
		var d_max := main.cam_ctrl.drone_dist
		main.cam_ctrl.drone_dist = 4.6
		main.cam_ctrl._sync_immediate()
		var c_pos := main.cam_ctrl.camera.position
		var p_pos := main.cam_ctrl.player_pos
		var ch := main.terrain.get_terrain_height(c_pos.x, c_pos.z)
		var c_dist := Vector2(c_pos.x - p_pos.x, c_pos.z - p_pos.z).length()
		var d_geom_ok: bool = c_dist >= 2.2 and c_pos.y > (p_pos.y - 1.85) + 0.7 and c_pos.y >= ch + 0.55
		for _s in range(18):
			main.cam_ctrl.simulate_walk_step(Vector3(-0.7, 0.0, -0.7), 0.05, false, false)
		main.cam_ctrl.set_view_mode("first-person", true)
		var d_off_ok: bool = main.cam_ctrl.view_mode == "first-person" and not main.cam_ctrl.is_avatar_visible() and main.hud.crosshair.visible
		print("VERIFY_DRONE_MODE on=%s zmin=%.1f zmax=%.1f cdist=%.2f geom=%s off=%s ok=%s" % [
			str(d_on_ok), d_min, d_max, c_dist, str(d_geom_ok), str(d_off_ok),
			_result(d_on_ok and is_equal_approx(d_min, 2.4) and is_equal_approx(d_max, 18.0) and d_geom_ok and d_off_ok)
		])

		# 10) Micro-Wildlife Verification (daytime insects, critters, zero water errors, dusk fireflies)
		main.atmosphere.time_of_day = 10.2
		main.atmosphere.set_weather("clear", true)
		var w_clear := main.atmosphere.get_weather_state()
		main.micro_fauna.update_fauna(0.016, main.elapsed, Vector3(9999.0, 0.0, 9999.0), w_clear, 10.2)
		var mf_day: Dictionary = main.micro_fauna.get_fauna_summary()
		main.micro_fauna.update_fauna(0.016, main.elapsed, Vector3(9999.0, 0.0, 9999.0), w_clear, 21.0)
		var mf_night: Dictionary = main.micro_fauna.get_fauna_summary()
		main.micro_fauna.update_fauna(0.016, main.elapsed, Vector3(9999.0, 0.0, 9999.0), w_clear, 10.2)
		var mf_ok: bool = (
			int(mf_day["butterflies"]) >= 100
			and int(mf_day["dragonflies"]) >= 50
			and int(mf_day["lizards"]) >= 40
			and int(mf_day["squirrels"]) >= 35
			and int(mf_day["rabbits"]) >= 25
			and int(mf_day["fireflies"]) >= 60
			and int(mf_day["water_errors"]) == 0
			and bool(mf_day["butterflies_vis"])
			and bool(mf_day["dragonflies_vis"])
			and not bool(mf_day["fireflies_vis"])
			and bool(mf_night["fireflies_vis"])
			and not bool(mf_night["butterflies_vis"])
		)
		print("VERIFY_MICRO_FAUNA b=%d d=%d l=%d s=%d r=%d f=%d w_err=%d day_vis=%s night_ff=%s ok=%s" % [
			int(mf_day["butterflies"]), int(mf_day["dragonflies"]), int(mf_day["lizards"]),
			int(mf_day["squirrels"]), int(mf_day["rabbits"]), int(mf_day["fireflies"]),
			int(mf_day["water_errors"]), str(mf_day["butterflies_vis"]), str(mf_night["fireflies_vis"]), _result(mf_ok)
		])

		# 11) Solid Rock & Cliff Collision During Climbing (Terrain Slope + Protruding OBB Cliff + Boulder)
		var climb_max_pen := 0.0
		# Subtest A: Ironwall Buttress steep climb + lateral traverse
		main._place_fp_at(-54.0, -20.0, Vector2(-66.0, -28.0))
		var solid_dir := Vector3(-12.0, 0.0, -8.0).normalized()
		for _s in range(110):
			main.cam_ctrl.simulate_walk_step(solid_dir, 0.05, false, false)
			climb_max_pen = maxf(climb_max_pen, main.nature.max_rock_penetration(Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z), main.cam_ctrl.player_pos.y - 1.85, main.cam_ctrl.PLAYER_RADIUS))
		for _s in range(25):
			main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.2, 1.0)
			climb_max_pen = maxf(climb_max_pen, main.nature.max_rock_penetration(Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z), main.cam_ctrl.player_pos.y - 1.85, main.cam_ctrl.PLAYER_RADIUS))
		for _s in range(25):
			main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.2, -1.0)
			climb_max_pen = maxf(climb_max_pen, main.nature.max_rock_penetration(Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z), main.cam_ctrl.player_pos.y - 1.85, main.cam_ctrl.PLAYER_RADIUS))

		# Subtest B: Direct climb into protruding granite cliff wall OBB + lateral traverse
		var cw := main.nature.find_sample_cliff_wall(main.terrain)
		var obb_latched := false
		var obb_gain := 0.0
		if not cw.is_empty():
			var cwx := float(cw["cx"])
			var cwz := float(cw["cz"])
			var cwfx := float(cw["fx"])
			var cwfz := float(cw["fz"])
			var cwhz := float(cw["hz"])
			var start_p := Vector2(cwx + cwfx * (cwhz + 1.85), cwz + cwfz * (cwhz + 1.85))
			main._place_fp_at(start_p.x, start_p.y, Vector2(cwx, cwz))
			var obb_push := Vector3(-cwfx, 0.0, -cwfz).normalized()
			var obb_y0 := main.cam_ctrl.player_pos.y - 1.85
			for _s in range(70):
				main.cam_ctrl.simulate_walk_step(obb_push, 0.05, false, false)
				if main.cam_ctrl.loco_state == "climb":
					obb_latched = true
				climb_max_pen = maxf(climb_max_pen, main.nature.max_rock_penetration(Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z), main.cam_ctrl.player_pos.y - 1.85, main.cam_ctrl.PLAYER_RADIUS))
			for _s in range(20):
				main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.35, 0.8)
				climb_max_pen = maxf(climb_max_pen, main.nature.max_rock_penetration(Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z), main.cam_ctrl.player_pos.y - 1.85, main.cam_ctrl.PLAYER_RADIUS))
			obb_gain = (main.cam_ctrl.player_pos.y - 1.85) - obb_y0

		# Subtest C: Boulder climb, lateral sidestep & mantle
		main._place_fp_at(rrx + rr + 1.4, rrz, Vector2(rrx, rrz))
		for _s in range(60):
			var cside := 0.7 if (_s >= 10 and _s < 25) else 0.0
			main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false, 0.0, false, 0.0, 1.0 if main.cam_ctrl.loco_state == "climb" else 0.0, cside)
			climb_max_pen = maxf(climb_max_pen, main.nature.max_rock_penetration(Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z), main.cam_ctrl.player_pos.y - 1.85, main.cam_ctrl.PLAYER_RADIUS))
			if main.cam_ctrl.loco_state == "walk" and (main.cam_ctrl.player_pos.y - 1.85) >= rtop - 0.15:
				break
		print("VERIFY_CLIMB_SOLID_ROCKS max_pen=%.3f obb_latched=%s gain=%.2f ok=%s" % [
			climb_max_pen, str(obb_latched), obb_gain,
			_result(climb_max_pen <= 0.03 and obb_latched and obb_gain >= 1.2)
		])

		# 12) Detailed PlayerAvatar Multi-Joint Rig, Frog Breaststroke & Realistic Climb Verification
		var av := main.cam_ctrl.avatar
		var rig_ok := (
			av != null
			and av.get("body_pivot") != null
			and av.get("spine_piv") != null
			and av.get("head_piv") != null
			and av.get("l_arm_piv") != null
			and av.get("r_arm_piv") != null
			and av.get("l_elbow_piv") != null
			and av.get("r_elbow_piv") != null
			and av.get("l_leg_piv") != null
			and av.get("r_leg_piv") != null
			and av.get("l_knee_piv") != null
			and av.get("r_knee_piv") != null
			and av.get("l_ankle_piv") != null
			and av.get("r_ankle_piv") != null
		)
		var frog_sym_ok := false
		var frog_kick_ok := false
		var climb_pose_ok := false
		if rig_ok:
			# Test frog breaststroke outsweep symmetry (u = 0.36)
			for _i in range(12):
				av.call("update_pose", 0.1, Vector3.ZERO, 0.0, "swim", false, 0.0, true, 0.36 * TAU, 0.0, false, Vector2(0.0, 1.0), 0.0)
			var la: Node3D = av.get("l_arm_piv")
			var ra: Node3D = av.get("r_arm_piv")
			frog_sym_ok = absf(la.rotation.x - ra.rotation.x) < 0.06 and la.rotation.z < -0.60 and ra.rotation.z > 0.60
			# Test frog kick tuck/splay (u = 0.52)
			for _i in range(12):
				av.call("update_pose", 0.1, Vector3.ZERO, 0.0, "swim", false, 0.0, true, 0.52 * TAU, 0.0, false, Vector2(0.0, 1.0), 0.0)
			var ll: Node3D = av.get("l_leg_piv")
			var rl: Node3D = av.get("r_leg_piv")
			var lk: Node3D = av.get("l_knee_piv")
			var rk: Node3D = av.get("r_knee_piv")
			frog_kick_ok = lk.rotation.x < -1.0 and rk.rotation.x < -1.0 and ll.rotation.z < -0.30 and rl.rotation.z > 0.30 and ll.rotation.y > 0.30 and rl.rotation.y < -0.30
			# Test realistic climbing posture (flexed elbow, frog-turned high knee, upward gaze)
			for _i in range(12):
				av.call("update_pose", 0.1, Vector3.ZERO, 0.0, "climb", false, 0.0, true, 0.0, 1.35, false, Vector2(0.0, 1.0), 0.0, Vector2(0.0, 1.0), PI * 0.5, 0.0)
			var le: Node3D = av.get("l_elbow_piv")
			var re: Node3D = av.get("r_elbow_piv")
			var hp: Node3D = av.get("head_piv")
			climb_pose_ok = maxf(le.rotation.x, re.rotation.x) > 0.75 and minf(lk.rotation.x, rk.rotation.x) < -0.90 and ll.rotation.y > 0.15 and rl.rotation.y < -0.15 and hp.rotation.x > 0.25
		print("VERIFY_AVATAR_LOCO rig=%s frog_sym=%s frog_kick=%s climb=%s ok=%s" % [
			str(rig_ok), str(frog_sym_ok), str(frog_kick_ok), str(climb_pose_ok),
			_result(rig_ok and frog_sym_ok and frog_kick_ok and climb_pose_ok)
		])

		# 13) Next-Gen GLB Model, Analytical 2-Bone IK, Slope Foot-IK, Water Ripples & SSR Verification
		var glb_ok := av != null and bool(av.get("using_glb")) and av.get("skeleton") != null and (av.get("skeleton") as Skeleton3D).get_bone_count() >= 20
		# Slope Foot-IK check on hillside (Ironwall foothills ~20-30 deg slope)
		main._place_fp_at(-50.0, -16.0, Vector2(-66.0, -28.0), 0.0)
		main.cam_ctrl.set_view_mode("drone", true)
		for _i in range(6):
			main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
			main.cam_ctrl._sync_avatar(0.05, false, false)
		var slope_ik_ok := av != null and bool(av.get("slope_ik_active"))
		# 3-Points-of-Contact Climbing IK check on granite wall
		var climb_ik_holds := 0
		if not cw.is_empty():
			var ik_start := Vector2(float(cw["cx"]) + float(cw["fx"]) * (float(cw["hz"]) + 1.35), float(cw["cz"]) + float(cw["fz"]) * (float(cw["hz"]) + 1.35))
			main._place_fp_at(ik_start.x, ik_start.y, Vector2(float(cw["cx"]), float(cw["cz"])))
			var ik_push := Vector3(-float(cw["fx"]), 0.0, -float(cw["fz"])).normalized()
			for _i in range(18):
				main.cam_ctrl.simulate_walk_step(ik_push, 0.05, false, false)
			for _i in range(6):
				main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
				main.cam_ctrl._sync_avatar(0.05, true, false)
			climb_ik_holds = int(av.get("climb_ik_holds_valid"))
		# Live water ripples uniform check while swimming
		main._place_fp_at(w_sx - 5.0, w_sz, Vector2(w_sx - 12.0, w_sz), 0.0)
		for _i in range(10):
			main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, true, false)
		main.terrain.update_swimmer_water(main.elapsed, main.cam_ctrl.player_pos, main.cam_ctrl.swim_vel_xz, main.cam_ctrl.loco_state == "swim", 1.0)
		var water_rip_ok := float(main.terrain.water_material.get_shader_parameter("u_swimmer_active")) > 0.5
		var ssr_ok := main.atmosphere.env.ssr_enabled
		print("VERIFY_NEXTGEN_PHYSICS glb=%s slope_ik=%s climb_ik=%d water_rip=%s ssr=%s ok=%s" % [
			str(glb_ok), str(slope_ik_ok), climb_ik_holds, str(water_rip_ok), str(ssr_ok),
			_result(glb_ok and slope_ik_ok and climb_ik_holds == 4 and water_rip_ok and ssr_ok)
		])

		# 14) Multi-Scenario 3D Climb Alignment Verification (Cliff Wall + Boulder + Steep Terrain Slope)
		var space3d := main.get_world_3d().direct_space_state
		var wall_d := -1.0
		var wall_ik := 0
		var wall_ok := false
		if not cw.is_empty():
			var w_start := Vector2(float(cw["cx"]) + float(cw["fx"]) * (float(cw["hz"]) + 1.35), float(cw["cz"]) + float(cw["fz"]) * (float(cw["hz"]) + 1.35))
			main._place_fp_at(w_start.x, w_start.y, Vector2(float(cw["cx"]), float(cw["cz"])))
			var w_push := Vector3(-float(cw["fx"]), 0.0, -float(cw["fz"])).normalized()
			for _i in range(20):
				main.cam_ctrl.simulate_walk_step(w_push, 0.05, false, false)
			for _i in range(6):
				main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
				main.cam_ctrl._sync_avatar(0.05, true, false)
			if main.cam_ctrl.loco_state == "climb" and main.cam_ctrl.climb_has_surface:
				var wn3: Vector3 = main.cam_ctrl.climb_surface_normal_3d
				var w_up := (Vector3.UP - wn3 * wn3.y).normalized()
				var torso_w: Vector3 = main.cam_ctrl._avatar_feet_pos() + w_up * 1.12
				var wh := space3d.intersect_ray(PhysicsRayQueryParameters3D.create(torso_w + wn3 * 0.5, torso_w - wn3 * 1.4, 3))
				if not wh.is_empty():
					wall_d = (torso_w - (wh["position"] as Vector3)).dot(wn3)
				wall_ik = int(av.get("climb_ik_exact_hits"))
				wall_ok = wall_d >= 0.18 and wall_d <= 0.62 and wall_ik >= 3

		var bld_d := -1.0
		var bld_ik := 0
		var bld_ok := false
		var b_obs := main.nature.find_sample_obstacle("rock", 1.25, main.terrain)
		if b_obs.is_empty():
			b_obs = main.nature.find_sample_obstacle("rock", 1.05, main.terrain)
		if not b_obs.is_empty():
			var bx := float(b_obs["x"])
			var bz := float(b_obs["z"])
			var br := float(b_obs["r"])
			main._place_fp_at(bx + br + 1.35, bz, Vector2(bx, bz))
			for _i in range(30):
				main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
				main.cam_ctrl._sync_avatar(0.05, true, false)
				if main.cam_ctrl.loco_state == "climb":
					break
			for _i in range(2):
				main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.15, 0.0)
				main.cam_ctrl._sync_avatar(0.05, true, false)
			if main.cam_ctrl.loco_state == "climb" and main.cam_ctrl.climb_has_surface:
				var bn3: Vector3 = main.cam_ctrl.climb_surface_normal_3d
				var b_up := (Vector3.UP - bn3 * bn3.y).normalized()
				var torso_b: Vector3 = main.cam_ctrl._avatar_feet_pos() + b_up * 0.85
				var bh := space3d.intersect_ray(PhysicsRayQueryParameters3D.create(torso_b + bn3 * 0.5, torso_b - bn3 * 1.4, 3))
				if not bh.is_empty():
					bld_d = (torso_b - (bh["position"] as Vector3)).dot(bn3)
				bld_ik = int(av.get("climb_ik_exact_hits"))
				bld_ok = bld_d >= 0.18 and bld_d <= 0.65 and bld_ik >= 3
			if not bld_ok:
				var sp_b: Dictionary = main.cam_ctrl._probe_climb_surface_3d(Vector3(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.y - 1.85, main.cam_ctrl.player_pos.z), main.cam_ctrl.climb_normal)
				print("DEBUG_BLD empty=%s state=%s surf=%s obs=%s fy=%.2f top=%.2f b_gy=%.2f sp=%s bld_d=%.2f bld_ik=%d" % [
					str(b_obs.is_empty()), main.cam_ctrl.loco_state, str(main.cam_ctrl.climb_has_surface), str(main.cam_ctrl.climb_is_obs),
					main.cam_ctrl.player_pos.y - 1.85, main.cam_ctrl.climb_top_y,
					main.terrain.get_terrain_height(float(b_obs.get("x", 0.0)), float(b_obs.get("z", 0.0))),
					str(sp_b), bld_d, bld_ik
				])

		var slp_d := -1.0
		var slp_lean := 0.0
		var slp_ok := false
		main._place_fp_at(-54.0, -20.0, Vector2(-66.0, -28.0))
		var slp_dir := Vector3(-12.0, 0.0, -8.0).normalized()
		for _i in range(60):
			main.cam_ctrl.simulate_walk_step(slp_dir, 0.05, false, false)
			main.cam_ctrl._sync_avatar(0.05, true, false)
		if main.cam_ctrl.loco_state == "climb" and main.cam_ctrl.climb_has_surface:
			var sn3: Vector3 = main.cam_ctrl.climb_surface_normal_3d
			var up_w := (Vector3.UP - sn3 * sn3.y).normalized()
			var torso_s: Vector3 = main.cam_ctrl._avatar_feet_pos() + up_w * 1.12
			var sh := space3d.intersect_ray(PhysicsRayQueryParameters3D.create(torso_s + sn3 * 0.5, torso_s - sn3 * 1.2, 3))
			if not sh.is_empty():
				slp_d = (torso_s - (sh["position"] as Vector3)).dot(sn3)
			var bp: Node3D = av.get("body_pivot")
			slp_lean = bp.rotation.x
			slp_ok = slp_d >= 0.20 and slp_d <= 0.55 and slp_lean < -0.20

		print("VERIFY_CLIMB_ALIGNMENT wall_d=%.2f wall_ik=%d bld_d=%.2f bld_ik=%d slp_d=%.2f slp_lean=%.2f ok=%s" % [
			wall_d, wall_ik, bld_d, bld_ik, slp_d, slp_lean,
			_result(wall_ok and bld_ok and slp_ok)
		])
		if not (wall_ok and bld_ok and slp_ok):
			print("DEBUG_CLIMB_ALIGN wall_state=%s wall_surf=%s bld_tmpl=%d cliff_tmpl=%d" % [
				main.cam_ctrl.loco_state, str(main.cam_ctrl.climb_has_surface),
				(main.nature._rock_col_templates.get("boulder", PackedVector3Array()) as PackedVector3Array).size(),
				(main.nature._rock_col_templates.get("cliff_wall", PackedVector3Array()) as PackedVector3Array).size()
			])

		# 15) Athletic Trail Running Verification (Speed Boost, Toggle, Jump Boost, FOV & Gait)
		main._place_fp_at(_run_start.x, _run_start.y, _run_end, -0.04)
		var rt_v := (_run_end - _run_start).normalized()
		var run_dir := Vector3(rt_v.x, 0.0, rt_v.y)
		var walk_start := Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z)
		for _i in range(18):
			main.cam_ctrl.simulate_walk_step(run_dir, 0.05, false, false)
		var walk_d := Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z).distance_to(walk_start)

		main._place_fp_at(_run_start.x, _run_start.y, _run_end, -0.04)
		main.cam_ctrl.set_view_mode("drone", true)
		var run_start := Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z)
		var max_run_elb := 0.0
		var min_run_knee := 0.0
		var bp_run: Node3D = av.get("body_pivot")
		var le_run: Node3D = av.get("l_elbow_piv")
		var re_run: Node3D = av.get("r_elbow_piv")
		var lk_run: Node3D = av.get("l_knee_piv")
		var rk_run: Node3D = av.get("r_knee_piv")
		for _i in range(18):
			main.cam_ctrl.simulate_walk_step(run_dir, 0.05, true, false)
			main.cam_ctrl._sync_avatar(0.05, true, true)
			max_run_elb = maxf(max_run_elb, maxf(le_run.rotation.x, re_run.rotation.x))
			min_run_knee = minf(min_run_knee, minf(lk_run.rotation.x, rk_run.rotation.x))
		var run_d := Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z).distance_to(run_start)
		var run_fov := main.cam_ctrl.camera.fov
		var run_lean: float = bp_run.rotation.x + (av.get("spine_piv") as Node3D).rotation.x # hips and back
		var run_label_ok := main.cam_ctrl.is_running and main.cam_ctrl.run_blend > 0.60 and main.cam_ctrl.get_footing_label().begins_with("Running")

		main._place_fp_at(_run_start.x, _run_start.y, _run_end, -0.04)
		main.cam_ctrl.set_run_toggle(true)
		for _i in range(10):
			main.cam_ctrl.simulate_walk_step(run_dir, 0.05, false, false)
		var run_toggle_ok: bool = main.cam_ctrl.is_running and main.cam_ctrl.run_blend > 0.40
		main.cam_ctrl.set_run_toggle(false)

		main._place_fp_at(_run_start.x, _run_start.y, _run_end, -0.04)
		for _i in range(10):
			main.cam_ctrl.simulate_walk_step(run_dir, 0.05, true, false)
		var rj_base := main.cam_ctrl.player_pos.y
		var rj_peak := rj_base
		main.cam_ctrl.simulate_walk_step(run_dir, 0.05, true, true)
		for _i in range(16):
			main.cam_ctrl.simulate_walk_step(run_dir, 0.05, true, false)
			rj_peak = maxf(rj_peak, main.cam_ctrl.player_pos.y)
		var rjump_gain := rj_peak - rj_base
		var run_ok: bool = (
			run_d > walk_d * 1.45
			and run_label_ok
			and run_fov > 65.0
			and run_lean < -0.18
			and max_run_elb > 1.35
			and min_run_knee < -0.85
			and run_toggle_ok
			and rjump_gain >= 1.55
		)
		print("VERIFY_RUNNING walk_d=%.2f run_d=%.2f fov=%.1f lean=%.2f knee=%.2f toggle=%s rjump=%.2f ok=%s" % [
			walk_d, run_d, run_fov, run_lean, min_run_knee, str(run_toggle_ok), rjump_gain, _result(run_ok)
		])

		_check_steps(run_dir)

		# 16) Maximal Realism & Super Details Verification
		var t_rock_alb := load("res://assets/textures/rock_albedo.png") as Texture2D
		var t_rock_orm := load("res://assets/textures/rock_orm.png") as Texture2D
		var t_wood_alb := load("res://assets/textures/wood_planks_albedo.png") as Texture2D
		var t_stone_alb := load("res://assets/textures/stone_wall_albedo.png") as Texture2D
		var pbr_ok := (
			t_rock_alb != null and t_rock_alb.get_width() >= 1024
			and t_rock_orm != null
			and t_wood_alb != null and t_wood_alb.get_width() >= 1024
			and t_stone_alb != null and t_stone_alb.get_width() >= 1024
		)
		var atmo_ok := main.atmosphere.env.sdfgi_enabled and main.atmosphere.mist_volumes.size() >= 3
		var tb_overlaps := main.nature.count_tree_boulder_overlaps()
		var vis_glb_ok := main.visitors.using_glb and main.visitors.visitors.all(func(v): return v["anim_player"] != null)
		var hiker_tex_ok := av != null and bool(av.get("using_alpine_tex"))
		var fp_hands_ok := main.cam_ctrl.fp_hands_rig != null
		var audio_ok := main.audio.river_player != null
		var realism_ok := pbr_ok and atmo_ok and tb_overlaps == 0 and vis_glb_ok and hiker_tex_ok and fp_hands_ok and audio_ok
		print("VERIFY_REALISM_UPGRADE pbr=%s atmo=%s overlaps=%d vis_glb=%s hiker_tex=%s fp_hands=%s audio=%s ok=%s" % [
			str(pbr_ok), str(atmo_ok), tb_overlaps, str(vis_glb_ok), str(hiker_tex_ok), str(fp_hands_ok), str(audio_ok), _result(realism_ok)
		])

		# 17) Expanded 900m Country & 3 Explorable Caves Verification
		main._place_fp_at(84.0, 51.4, Vector2(140.0, 30.0), -0.02)
		var grotto_dir := Vector3(140.0 - 84.0, 0.0, 30.0 - 51.4).normalized()
		var cave_entered := false
		var deep_dark := 0.0
		var max_roof_clr := 0.0
		var deep_feet_y := 0.0
		for _s in range(95):
			main.cam_ctrl.simulate_walk_step(grotto_dir, 0.05, false, false)
			if main.cam_ctrl.in_cave:
				cave_entered = true
				deep_dark = maxf(deep_dark, main.cam_ctrl.cave_darkness)
				var fy := main.cam_ctrl.player_pos.y - 1.85
				var rh := main.terrain.get_terrain_height(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z)
				if rh - fy > max_roof_clr:
					max_roof_clr = rh - fy
					deep_feet_y = fy
		# Jump inside cavern to verify ceiling collision works cleanly
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, true)
		for _s in range(16):
			main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		# Walk back out through Crystal Grotto entrance
		for _s in range(110):
			main.cam_ctrl.simulate_walk_step(-grotto_dir, 0.05, false, false)
			if not main.cam_ctrl.in_cave and Vector2(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z).distance_to(Vector2(84.0, 51.4)) < 4.0:
				break
		var cave_exited := not main.cam_ctrl.in_cave
		var cave_walk_ok := cave_entered and cave_exited and deep_dark > 0.35 and max_roof_clr > 8.0 and absf(deep_feet_y - 13.8) < 2.2

		# Echo Through-Tunnel traverse test: West entrance (62, -34) -> East exit (152, -104)
		main._place_fp_at(55.0, -28.75, Vector2(152.0, -104.0), -0.02)
		var tun_dir := Vector3(152.0 - 55.0, 0.0, -104.0 + 28.75).normalized()
		var tun_in := false
		for _s in range(280):
			main.cam_ctrl.simulate_walk_step(tun_dir, 0.05, true, false)
			if main.cam_ctrl.in_cave:
				tun_in = true
			elif tun_in:
				break
		var tun_ok := tun_in and not main.cam_ctrl.in_cave and main.cam_ctrl.player_pos.x > 148.0

		var outer_water_ok := (
			main.terrain.get_water_depth(235.0, -225.0) > 1.0
			and main.terrain.get_water_depth(-155.0, 275.0) > 0.3
			and main.terrain.get_water_depth(TerrainMath.river_center_x(355.0) - 18.0, 355.0) > 0.4
		)
		var exp_ok := (
			TerrainMath.WORLD_SIZE >= 900.0
			and main.terrain.landmarks.size() >= 12
			and main.caves.caves.size() == 3
			and cave_walk_ok
			and tun_ok
			and outer_water_ok
			and main.world_features != null
			and main.nature.count_tree_boulder_overlaps() == 0
		)
		print("VERIFY_EXPANDED_WORLD_CAVES world=%d landmarks=%d caves=%d cave_walk=%s roof_clr=%.1f tunnel=%s outer_water=%s overlaps=%d ok=%s" % [
			int(TerrainMath.WORLD_SIZE), main.terrain.landmarks.size(), main.caves.caves.size(),
			str(cave_walk_ok), max_roof_clr, str(tun_ok), str(outer_water_ok),
			main.nature.count_tree_boulder_overlaps(), _result(exp_ok)
		])

		# 18) Photorealism Pipeline Pack A Verification
		var pack_a_ok := (
			main.nature.photoreal_loaded_count >= 7
			and main.nature.photoreal_lod_active
			and main.caves.voxel_gi_count == 3
			and main.caves.reflection_probe_count == 3
			and main.atmosphere.cam_attr != null and main.atmosphere.cam_attr.auto_exposure_enabled
			and main.terrain.lake_probes.size() >= 2
			and main.terrain.macro_normal_texture != null
			and main.nature.count_tree_boulder_overlaps() == 0
		)
		print("VERIFY_PHOTOREAL_PACK_A models=%d lod=%s vgi=%d probes=%d auto_exp=%s macro_nrm=%s overlaps=%d ok=%s" % [
			main.nature.photoreal_loaded_count, str(main.nature.photoreal_lod_active),
			main.caves.voxel_gi_count, main.caves.reflection_probe_count,
			str(main.atmosphere.cam_attr != null and main.atmosphere.cam_attr.auto_exposure_enabled),
			str(main.terrain.macro_normal_texture != null),
			main.nature.count_tree_boulder_overlaps(), _result(pack_a_ok)
		])

		# 19) Photorealism Pipeline Pack B Verification
		var hiker_real_ok := av != null and bool(av.get("using_glb")) and bool(av.get("using_alpine_tex")) and _hiker_faces_forward(av)
		var pack_b_ok := (
			hiker_real_ok
			and main.wildlife.fish_using_glb
			and main.wildlife.glb_species_count >= 4
			and main.wildlife.glb_agent_count >= 12
			and main.nature.micro_scatter_models >= 3
			and main.nature.micro_scatter_count >= 1500
			and main.nature.count_tree_boulder_overlaps() == 0
		)
		print("VERIFY_PHOTOREAL_PACK_B hiker_real=%s fish_glb=%s wild_sp=%d wild_cnt=%d micro_mod=%d micro_cnt=%d overlaps=%d ok=%s" % [
			str(hiker_real_ok), str(main.wildlife.fish_using_glb),
			main.wildlife.glb_species_count, main.wildlife.glb_agent_count,
			main.nature.micro_scatter_models, main.nature.micro_scatter_count,
			main.nature.count_tree_boulder_overlaps(), _result(pack_b_ok)
		])

		# 20) Photorealism Pipeline Pack C: Terrain3D GPU Clipmap + Vysoke Tatry DEM Verification
		var t3d_ok := (
			main.terrain.using_terrain3d
			and main.terrain.terrain3d_region_count >= 4
			and main.terrain.dem_loaded
			and main.terrain.dem_real_max_m > 2200.0
			and main.terrain.terrain3d_hole_count >= 30
			and main.terrain.terrain3d_asset_count >= 5
			and main.terrain.chunk_meshes.is_empty()
			and main.nature.count_tree_boulder_overlaps() == 0
		)
		print("VERIFY_TERRAIN3D_DEM t3d=%s regions=%d dem=%s max_asl=%.1f holes=%d assets=%d legacy_chunks=%d overlaps=%d ok=%s" % [
			str(main.terrain.using_terrain3d), main.terrain.terrain3d_region_count,
			str(main.terrain.dem_loaded), main.terrain.dem_real_max_m,
			main.terrain.terrain3d_hole_count, main.terrain.terrain3d_asset_count,
			main.terrain.chunk_meshes.size(), main.nature.count_tree_boulder_overlaps(), _result(t3d_ok)
		])
	elif frame == 5:
		# Build full pre-built Hiker World right AFTER Tests #1-#20 complete on pristine world
		main._build_prebuilt_hiking_world(true)
		main._recompute_park()

		# 22) Hiker-Only Mode, Pre-Built KST Trails, Wooden Signposts & Realistic NPCs Verification
		var hk_tstats := main.trails.get_stats()
		var bridges_cnt := main.buildings.get_placed().filter(func(b): return String(b.get("type", "")) == "bridge").size()
		var hud_clean := (
			main.hud.is_hiker_only_mode()
			and not main.hud.budget_lbl.visible
			and not main.hud.mode_btn.visible
			and not main.hud.blaze_btn.visible
			and not main.hud.arch_bar.visible
		)
		var hiker_world_ok := (
			main.HIKER_ONLY_MODE
			and hud_clean
			and int(hk_tstats["trail_meters"]) >= 800
			and main.trails.signpost_count >= 6
			and bridges_cnt >= 2
			and main.visitors.visitors.size() >= 6
		)
		print("VERIFY_HIKER_WORLD hiker_only=%s hud_clean=%s trail_m=%d signposts=%d bridges=%d vis=%d ok=%s" % [
			str(main.HIKER_ONLY_MODE), str(hud_clean), int(hk_tstats["trail_meters"]),
			main.trails.signpost_count, bridges_cnt, main.visitors.visitors.size(), _result(hiker_world_ok)
		])

		# 23) Interactive Mountain Via Ferrata & Wooden Boardwalk Verification
		var fsum: Dictionary = main.ferrata.get_ferrata_summary()
		var f_cnt := int(fsum["ferrata_count"])
		var f_rungs := int(fsum["total_rungs"])
		var bw_cnt := int(fsum["boardwalk_count"])
		var bw_m := float(fsum["total_boardwalk_m"])
		# Test Via Ferrata clip-in + rung-by-rung ascent on Ferrata Vodopadova
		main._place_fp_at(26.0, -16.0, Vector2(22.0, -28.0), 0.15)
		var f_dir := Vector3(-2.0, 0.0, -6.0).normalized()
		var f_clipped := false
		var f_y0 := main.cam_ctrl.player_pos.y - 1.85
		var f_ik := 0
		for _s in range(65):
			main.cam_ctrl.simulate_walk_step(f_dir, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
			main.cam_ctrl._sync_avatar(0.05, true, false)
			if main.cam_ctrl.loco_state == "climb" and main.cam_ctrl.climb_is_ferrata:
				f_clipped = true
				f_ik = maxi(f_ik, int(main.cam_ctrl.avatar.get("climb_ik_exact_hits")))
		var f_gain := (main.cam_ctrl.player_pos.y - 1.85) - f_y0
		# Test Wooden Boardwalk walking above Silverveil Waterfall lip
		main._place_fp_at(4.0, -47.0, Vector2(-6.0, -46.5), 0.0)
		var bw_dir := Vector3(-10.0, 0.0, 0.5).normalized()
		var bw_walk_ok := false
		for _s in range(14):
			main.cam_ctrl.simulate_walk_step(bw_dir, 0.05, false, false)
		var bw_feet := main.cam_ctrl.player_pos.y - 1.85
		var bw_th := main.terrain.get_terrain_height(main.cam_ctrl.player_pos.x, main.cam_ctrl.player_pos.z)
		bw_walk_ok = (main.cam_ctrl.current_surface == "bridge" and main.cam_ctrl.get_footing_label().contains("lávka") and bw_feet >= bw_th + 0.35)
		var ferrata_ok := (f_cnt >= 4 and f_rungs >= 140 and bw_cnt >= 7 and bw_m >= 180.0 and f_clipped and f_gain >= 5.0 and f_ik == 4 and bw_walk_ok)
		print("VERIFY_FERRATA_CLIMB ferratas=%d rungs=%d bws=%d bw_m=%.1f clipped=%s gain=%.2f ik=%d bw_walk=%s bw_surf=%s bw_dy=%.2f ok=%s" % [
			f_cnt, f_rungs, bw_cnt, bw_m, str(f_clipped), f_gain, f_ik, str(bw_walk_ok),
			main.cam_ctrl.current_surface, bw_feet - bw_th, _result(ferrata_ok)
		])

		# 24) Interactive Slovak Topographic Tourist Map & Minimap Verification
		main.hud.setup_map(main.terrain, main.trails, main.ferrata, main.buildings, main.caves)
		main._place_fp_at(33.2, 91.2, Vector2(14.0, 64.0), -0.02)
		main.hud.update_map_player(main.cam_ctrl.player_pos, main.cam_ctrl.yaw)
		var msum: Dictionary = main.hud.hiking_map.get_map_summary() if main.hud.hiking_map != null else {}
		main.hud.set_map_open(true)
		var m_opened := main.hud.is_map_open()
		main.hud.hiking_map.set_waypoint(Vector2(26.0, -16.0), "Ferrata Vodopádová (B/C)", "ferrata")
		var m_wp: Dictionary = main.hud.hiking_map.get_active_waypoint_info(main.cam_ctrl.player_pos)
		main.hud.set_map_open(false)
		var m_closed := not main.hud.is_map_open()
		var map_ok := (
			int(msum.get("tex_w", 0)) == HikingMapUI.TEX_SIZE
			and int(msum.get("tex_h", 0)) == HikingMapUI.TEX_SIZE
			and int(msum.get("entry_count", 0)) >= 26
			and int(msum.get("ferrata_count", 0)) >= 4
			and int(msum.get("boardwalk_count", 0)) >= 7
			and bool(msum.get("minimap_visible", false))
			and m_opened and m_closed
			and bool(m_wp.get("active", false))
			and int(m_wp.get("distance", 0)) > 0
			and String(m_wp.get("bearing_cardinal", "")) != ""
		)
		print("VERIFY_TOURIST_MAP tex=%dx%d entries=%d ferratas=%d bws=%d minimap=%s open=%s wp=%s wp_d=%dm wp_brg=%s ok=%s" % [
			int(msum.get("tex_w", 0)), int(msum.get("tex_h", 0)),
			int(msum.get("entry_count", 0)), int(msum.get("ferrata_count", 0)),
			int(msum.get("boardwalk_count", 0)), str(msum.get("minimap_visible", false)),
			str(m_opened and m_closed), str(m_wp.get("active", false)),
			int(m_wp.get("distance", 0)), String(m_wp.get("bearing_cardinal", "")),
			_result(map_ok)
		])
		if main.hud.hiking_map != null:
			main.hud.hiking_map.clear_waypoint()

		# Visual Shot 1: Granite cliff wall close-up
		main.atmosphere.time_of_day = 9.4
		main.atmosphere.set_weather("clear", true)
		var cw := main.nature.find_sample_cliff_wall(main.terrain)
		if not cw.is_empty():
			var sh_x := float(cw["cx"])
			var sh_z := float(cw["cz"])
			var sh_fx := float(cw["fx"])
			var sh_fz := float(cw["fz"])
			var sh_hz := float(cw["hz"])
			var sh_start := Vector2(sh_x + sh_fx * (sh_hz + 1.35), sh_z + sh_fz * (sh_hz + 1.35))
			main._place_fp_at(sh_start.x, sh_start.y, Vector2(sh_x, sh_z))
			var sh_push := Vector3(-sh_fx, 0.0, -sh_fz).normalized()
			for _s in range(22):
				main.cam_ctrl.simulate_walk_step(sh_push, 0.05, false, false)
				if main.cam_ctrl.loco_state == "climb":
					break
			main.cam_ctrl.yaw = atan2(-sh_fx, -sh_fz) + 0.72
			main.cam_ctrl.set_view_mode("drone", true)
			main.cam_ctrl.drone_dist = 4.8
			main.cam_ctrl.drone_pitch = 0.26
			main.cam_ctrl.camera.fov = 46.0
			main.cam_ctrl._sync_immediate()
	elif frame >= 6 and frame <= 13:
		var cu_val := 0.45 if frame <= 10 else 0.0
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, cu_val, 0.0)
		main.cam_ctrl._sync_immediate()
		main.cam_ctrl._sync_avatar(0.05, cu_val > 0.0, false)
	elif frame == 14:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_climb_cliff_wall.png"))
	elif frame == 16:
		# Visual Shot 2: Freestanding rounded boulder close-up (avoid tree canopy occlusion)
		var b_vis := main.nature.find_sample_obstacle("rock", 1.25, main.terrain)
		if b_vis.is_empty():
			b_vis = main.nature.find_sample_obstacle("rock", 1.05, main.terrain)
		if not b_vis.is_empty():
			var bx := float(b_vis["x"])
			var bz := float(b_vis["z"])
			var br := float(b_vis["r"])
			main._place_fp_at(bx + br + 1.35, bz, Vector2(bx, bz))
			for _s in range(30):
				main.cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
				if main.cam_ctrl.loco_state == "climb":
					break
			main.cam_ctrl.yaw = PI * 0.5 - 0.65
			main.cam_ctrl.set_view_mode("drone", true)
			main.cam_ctrl.drone_dist = 4.2
			main.cam_ctrl.drone_pitch = 0.34
			main.cam_ctrl.camera.fov = 44.0
			main.cam_ctrl._sync_immediate()
	elif frame >= 18 and frame <= 21:
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.15, 0.0)
		main.cam_ctrl._sync_immediate()
		main.cam_ctrl._sync_avatar(0.05, true, false)
	elif frame == 23:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_climb_boulder.png"))
	elif frame == 25:
		# Visual Shot 3: Steep alpine terrain cliff slope close-up
		main._place_fp_at(-54.0, -20.0, Vector2(-66.0, -28.0))
		var slp_dir2 := Vector3(-12.0, 0.0, -8.0).normalized()
		for _s in range(55):
			main.cam_ctrl.simulate_walk_step(slp_dir2, 0.05, false, false)
		main.cam_ctrl.yaw = atan2(-slp_dir2.x, -slp_dir2.z) + 0.85
		main.cam_ctrl.set_view_mode("drone", true)
		main.cam_ctrl.drone_dist = 4.6
		main.cam_ctrl.drone_pitch = 0.26
		main.cam_ctrl.camera.fov = 44.0
		main.cam_ctrl._sync_immediate()
	elif frame >= 27 and frame <= 34:
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
		main.cam_ctrl._sync_immediate()
		main.cam_ctrl._sync_avatar(0.05, true, false)
	elif frame == 35:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_climb_terrain_slope.png"))
		main.cam_ctrl.camera.fov = 62.0
	elif frame == 37:
		# Visual Shot 4: Follow-Drone shot mid-run stride along cleared dirt trail
		main._place_fp_at(_run_start.x, _run_start.y, _run_end, -0.04)
		main.cam_ctrl.set_run_toggle(true)
		main.hud.update_run_toggle(true)
		var st_v := (_run_end - _run_start).normalized()
		var shot_run_dir := Vector3(st_v.x, 0.0, st_v.y)
		for _s in range(10):
			main.cam_ctrl.simulate_walk_step(shot_run_dir, 0.05, true, false)
			main.cam_ctrl._sync_avatar(0.05, true, true)
		main.cam_ctrl.yaw = atan2(-shot_run_dir.x, -shot_run_dir.z) + 0.50
		main.cam_ctrl.set_view_mode("drone", true)
		main.cam_ctrl.drone_dist = 3.6
		main.cam_ctrl.drone_pitch = 0.20
		main.cam_ctrl.camera.fov = 52.0
		main.cam_ctrl._sync_immediate()
	elif frame >= 39 and frame <= 46:
		var st_v2 := (_run_end - _run_start).normalized()
		var shot_run_dir2 := Vector3(st_v2.x, 0.0, st_v2.y)
		main.cam_ctrl.simulate_walk_step(shot_run_dir2, 0.05, true, false)
		main.cam_ctrl._sync_immediate()
		main.cam_ctrl._sync_avatar(0.05, true, true)
		if frame == 44 and main.cam_ctrl.avatar != null:
			main.cam_ctrl.avatar.call("trigger_run_dust", "trail")
	elif frame == 47:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_running_detail.png"))
		main.cam_ctrl.set_run_toggle(false)
		main.hud.update_run_toggle(false)
		main.cam_ctrl.camera.fov = 62.0
		main.cam_ctrl.set_mode("architect")
		main.cam_ctrl.transitioning = false
		main.cam_ctrl.camera.position = Vector3(36.0, 22.0, 100.0)
		main.cam_ctrl.camera.look_at(Vector3(14.0, 11.0, 56.0), Vector3.UP)
	elif frame >= 48 and frame <= 51:
		main.cam_ctrl.camera.position = Vector3(36.0, 22.0, 100.0)
		main.cam_ctrl.camera.look_at(Vector3(14.0, 11.0, 56.0), Vector3.UP)
	elif frame == 52:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_valley_vista.png"))
		main.cam_ctrl.camera.position = Vector3(12.0, 16.5, 4.0)
		main.cam_ctrl.camera.look_at(Vector3(0.0, 18.0, -34.0), Vector3.UP)
	elif frame >= 53 and frame <= 56:
		main.cam_ctrl.camera.position = Vector3(12.0, 16.5, 4.0)
		main.cam_ctrl.camera.look_at(Vector3(0.0, 18.0, -34.0), Vector3.UP)
	elif frame == 57:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_waterfall_river.png"))
		# Showcase 1: Crystal Grotto Cave Exterior Portal Entrance
		main._place_fp_at(89.5, 49.0, Vector2(106.0, 42.0), -0.02)
		main.cam_ctrl.set_mode("architect")
		main.cam_ctrl.transitioning = false
		main.cam_ctrl.camera.position = Vector3(78.0, 17.6, 53.5)
		main.cam_ctrl.camera.look_at(Vector3(96.0, 17.2, 46.5), Vector3.UP)
	elif frame >= 58 and frame <= 60:
		main.cam_ctrl.camera.position = Vector3(78.0, 17.6, 53.5)
		main.cam_ctrl.camera.look_at(Vector3(96.0, 17.2, 46.5), Vector3.UP)
	elif frame == 61:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_cave_entrance.png"))
		# Showcase 2: Inside Crystal Grotto Cathedral Cavern
		main._place_fp_at(84.0, 51.4, Vector2(140.0, 30.0), -0.02)
		var g_dir := Vector3(140.0 - 84.0, 0.0, 30.0 - 51.4).normalized()
		for _s in range(74):
			main.cam_ctrl.simulate_walk_step(g_dir, 0.05, false, false)
		main.cam_ctrl.set_view_mode("drone", true)
		main.cam_ctrl.drone_dist = 4.2
		main.cam_ctrl.drone_pitch = 0.22
		main.cam_ctrl.yaw = atan2(-g_dir.x, -g_dir.z) + 0.40
		main.cam_ctrl._sync_immediate()
	elif frame >= 62 and frame <= 64:
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		main.cam_ctrl._sync_immediate()
	elif frame == 65:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_cave_interior.png"))
		# Showcase 3: Inside Frostfang Glacial Ice Cavern
		main._place_fp_at(-220.0, -212.0, Vector2(-252.0, -278.0), -0.02)
		var ic_dir := Vector3(-252.0 + 220.0, 0.0, -278.0 + 212.0).normalized()
		for _s in range(86):
			main.cam_ctrl.simulate_walk_step(ic_dir, 0.05, false, false)
		main.cam_ctrl.set_view_mode("drone", true)
		main.cam_ctrl.drone_dist = 4.2
		main.cam_ctrl.drone_pitch = 0.20
		main.cam_ctrl.yaw = atan2(-ic_dir.x, -ic_dir.z) - 0.35
		main.cam_ctrl._sync_immediate()
	elif frame >= 66 and frame <= 68:
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		main.cam_ctrl._sync_immediate()
	elif frame == 69:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_ice_cavern.png"))
		# Showcase 4: Skybridge Natural Stone Arch & Golden Larch Highlands
		main.cam_ctrl.set_mode("architect")
		main.cam_ctrl.transitioning = false
		main.cam_ctrl.camera.position = Vector3(317.8, 33.0, 99.8)
		main.cam_ctrl.camera.look_at(Vector3(295.0, 28.5, 72.0), Vector3.UP)
	elif frame >= 70 and frame <= 72:
		main.cam_ctrl.camera.position = Vector3(317.8, 33.0, 99.8)
		main.cam_ctrl.camera.look_at(Vector3(295.0, 28.5, 72.0), Vector3.UP)
	elif frame == 73:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_stone_arch_highlands.png"))
		# Showcase 5: Expanded 900m Country Panorama (NE Azure Tarn + Peaks + Forests)
		main.cam_ctrl.camera.position = Vector3(298.0, 76.0, -142.0)
		main.cam_ctrl.camera.look_at(Vector3(120.0, 28.0, -210.0), Vector3.UP)
	elif frame >= 74 and frame <= 76:
		main.cam_ctrl.camera.position = Vector3(298.0, 76.0, -142.0)
		main.cam_ctrl.camera.look_at(Vector3(120.0, 28.0, -210.0), Vector3.UP)
	elif frame == 77:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_expanded_country_vista.png"))
		# Showcase 6: Realistic Hiker Front-3/4 Close-Up on Sunlit Trail
		main._place_fp_at(_run_start.x, _run_start.y, _run_end, -0.02)
		var hk_v := (_run_end - _run_start).normalized()
		var hk_dir := Vector3(hk_v.x, 0.0, hk_v.y)
		for _s in range(4):
			main.cam_ctrl.simulate_walk_step(hk_dir, 0.05, false, false)
		main.cam_ctrl.set_view_mode("drone", true)
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		main.cam_ctrl._sync_avatar(0.05, false, false)
		main.cam_ctrl._sync_immediate()
	elif frame >= 78 and frame <= 82:
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		main.cam_ctrl._sync_avatar(0.05, false, false)
		main.cam_ctrl._sync_immediate()
		var h_feet := main.cam_ctrl._avatar_feet_pos()
		var h_fwd := (Vector3(_run_end.x - _run_start.x, 0.0, _run_end.y - _run_start.y)).normalized()
		var h_right := Vector3(-h_fwd.z, 0.0, h_fwd.x)
		main.cam_ctrl.camera.fov = 42.0
		main.cam_ctrl.camera.position = h_feet + h_fwd * 2.85 + h_right * 1.25 + Vector3(0.0, 1.18, 0.0)
		main.cam_ctrl.camera.look_at(h_feet + Vector3(0.0, 0.95, 0.0), Vector3.UP)
		if frame == 82:
			main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_hiker_closeup.png"))
			main.cam_ctrl.camera.fov = 44.0
	elif frame >= 83 and frame <= 87:
		# Showcase 7: Rigged Animated GLB Wildlife Close-Up (prefer Stag / Deer, fallback Fox)
		main.cam_ctrl.set_mode("architect")
		main.cam_ctrl.transitioning = false
		var target_ag := {}
		for ag_var in main.wildlife.agents:
			var ag: Dictionary = ag_var
			if bool(ag.get("is_glb", false)) and String(ag.get("species", "")) == "deer":
				target_ag = ag
				if String(ag.get("variant", "")) == "stag":
					break
		if target_ag.is_empty():
			for ag_var in main.wildlife.agents:
				var ag: Dictionary = ag_var
				if bool(ag.get("is_glb", false)) and String(ag.get("species", "")) != "eagle":
					target_ag = ag
					break
		if not target_ag.is_empty():
			var a_root := target_ag["root"] as Node3D
			var a_fwd := a_root.global_basis.z.normalized()
			var a_right := a_root.global_basis.x.normalized()
			var a_pos := a_root.global_position
			main.cam_ctrl.camera.fov = 42.0
			main.cam_ctrl.camera.position = a_pos + a_fwd * 4.2 + a_right * 2.8 + Vector3(0.0, 1.65, 0.0)
			main.cam_ctrl.camera.look_at(a_pos + Vector3(0.0, 0.95, 0.0), Vector3.UP)
		if frame == 87:
			main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_wildlife_closeup.png"))
	elif frame >= 88 and frame <= 92:
		# Showcase 8: Near-Field Ground Micro-Scatter & Shallow Bank Fish
		main.cam_ctrl.set_mode("architect")
		main.cam_ctrl.transitioning = false
		var gy_m := main.terrain.get_terrain_height(-22.0, 34.0)
		main.cam_ctrl.camera.fov = 52.0
		main.cam_ctrl.camera.position = Vector3(-22.0, gy_m + 1.20, 34.0)
		main.cam_ctrl.camera.look_at(Vector3(-12.0, gy_m - 0.15, 22.0), Vector3.UP)
		if frame == 92:
			main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_ground_microscatter.png"))
	elif frame >= 93 and frame <= 97:
		# Showcase 9: Terrain3D 2048m GPU Clipmap + Vysoke Tatry Real DEM Skyline Panorama
		main.cam_ctrl.set_mode("architect")
		main.cam_ctrl.transitioning = false
		main.cam_ctrl.camera.fov = 58.0
		main.cam_ctrl.camera.position = Vector3(55.0, 108.0, 295.0)
		main.cam_ctrl.camera.look_at(Vector3(-30.0, 56.0, -320.0), Vector3.UP)
		if frame == 93:
			main.terrain.snap_clipmap()
		if frame == 97:
			main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_tatry_dem_panorama.png"))
	elif frame >= 98 and frame <= 102:
		# Showcase 10: Crystal Grotto Native Terrain3D Cave Portal Hole
		main.cam_ctrl.set_mode("architect")
		main.cam_ctrl.transitioning = false
		main.cam_ctrl.camera.fov = 54.0
		main.cam_ctrl.camera.position = Vector3(77.0, 17.8, 53.8)
		main.cam_ctrl.camera.look_at(Vector3(96.0, 17.0, 46.5), Vector3.UP)
		if frame == 98:
			main.terrain.snap_clipmap()
		if frame == 102:
			main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_terrain3d_cave_hole.png"))
			# Showcase 11: Opening Hiker Mode Trailhead Vista (Signpost, Arch, Hut, Bridge & HUD)
			main._place_fp_at(33.2, 91.2, Vector2(14.0, 64.0), -0.02)
			main.cam_ctrl.set_view_mode("drone", true)
			main.cam_ctrl.drone_dist = 4.6
			main.cam_ctrl.drone_pitch = 0.24
			main.cam_ctrl.camera.fov = 58.0
			main.cam_ctrl._sync_avatar(0.05, false, false)
			main.cam_ctrl._sync_immediate()
	elif frame >= 103 and frame <= 106:
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		main.cam_ctrl._sync_avatar(0.05, false, false)
		main.cam_ctrl._sync_immediate()
	elif frame == 107:
		main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_hiker_trailhead.png"))
		# Showcase 12: Active Via Ferrata Climb on Ironwall Granite Buttress (rungs, cable, Y-lanyard)
		main._place_fp_at(-46.0, -6.0, Vector2(-58.0, -14.0), 0.12)
		var fc_dir := Vector3(-12.0, 0.0, -8.0).normalized()
		for _s in range(60):
			main.cam_ctrl.simulate_walk_step(fc_dir, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
			main.cam_ctrl._sync_avatar(0.05, true, false)
		main.cam_ctrl.set_view_mode("drone", true)
		main.cam_ctrl.camera.fov = 52.0
		main.cam_ctrl._sync_immediate()
	elif frame >= 108 and frame <= 112:
		main.cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.25, 0.0)
		main.cam_ctrl._sync_avatar(0.05, true, false)
		var fp := main.cam_ctrl._avatar_feet_pos()
		var fn := main.cam_ctrl.climb_surface_normal_3d.normalized()
		var fside := Vector3(-fn.z, 0.0, fn.x).normalized()
		main.cam_ctrl.camera.position = fp + fn * 3.1 + fside * 2.1 + Vector3(0.0, 1.65, 0.0)
		main.cam_ctrl.camera.look_at(fp + Vector3(0.0, 1.05, 0.0), Vector3.UP)
		if frame == 112:
			main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_ferrata_climb.png"))
	elif frame >= 113 and frame <= 117:
		# Showcase 13: Wooden Mountain Boardwalk above Silverveil Waterfall Lip & Upper Tarn
		main.cam_ctrl.set_mode("architect")
		main.cam_ctrl.transitioning = false
		main.cam_ctrl.camera.fov = 58.0
		var bwy := main.terrain.get_terrain_height(10.0, -48.0)
		main.cam_ctrl.camera.position = Vector3(22.5, bwy + 6.5, -36.5)
		main.cam_ctrl.camera.look_at(Vector3(4.0, bwy + 1.2, -47.5), Vector3.UP)
		if frame == 117:
			main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_mountain_boardwalk.png"))
			# Showcase 14: Full Interactive Slovak Topographic Tourist Map with Active Waypoint
			main._place_fp_at(33.2, 91.2, Vector2(14.0, 64.0), -0.02)
			main.hud.update_map_player(main.cam_ctrl.player_pos, main.cam_ctrl.yaw)
			main.hud.set_map_open(true)
			main.hud.hiking_map._sync_viewport_layout()
			main.hud.hiking_map.view_center = Vector2(20.0, -35.0)
			main.hud.hiking_map.view_zoom = 1.45
			main.hud.hiking_map.set_waypoint(Vector2(26.0, -16.0), "Ferrata Vodopádová (B/C)", "ferrata")
	elif frame >= 118 and frame <= 122:
		if frame == 122:
			var all_ok := _ok_count == TEST_COUNT and _run_count == TEST_COUNT
			print("VERIFY_SUMMARY passed=%d run=%d expected=%d ok=%s" % [_ok_count, _run_count, TEST_COUNT, str(all_ok)])
			main.get_tree().quit(0 if all_ok else 1)
			main.get_viewport().get_texture().get_image().save_png(main.verify_dir.path_join("shot_tourist_map.png"))
			main.hud.set_map_open(false)
