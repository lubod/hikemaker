extends Node3D

const SAVE_PATH := "user://hikemaker_save.json"
const HIKER_SAVE_PATH := "user://hikemaker_hiker_progress.json"
const HIKER_ONLY_MODE := true
const VERIFY_TEST_COUNT := 24 # Update when adding or removing a VERIFY_ test in _step_verify()
const MicroFaunaScript := preload("res://scripts/micro_fauna_system.gd")
const FerrataSystemScript := preload("res://scripts/ferrata_system.gd")

var atmosphere: AtmosphereSystem
var terrain: TerrainSystem
var caves: CaveSystem
var world_features: WorldFeaturesSystem
var wildlife: WildlifeSystem
var nature: NatureSystem
var micro_fauna: MicroFaunaSystem
var trails: TrailSystem
var ferrata: FerrataSystem
var buildings: BuildingSystem
var visitors: VisitorSystem
var cam_ctrl: CameraController
var audio: AudioSystem
var hud: GameHUD

var budget := 1200
var active_tool := "trail-dirt"
var bld_rotation := 0.0
var bld_manual_rot := false
var steep_toast_cd := 0.0
var blaze_walking := false
var last_blaze_pos := Vector2(24.0, 114.0)
var day0_peek := false
var slope_overlay := false

var painting_trail := false
var last_paint_pt = null
var hover_pt = null

var elapsed := 0.0
var income_accum := 0.0
var hud_accum := 0.0
var _did_initial_discovery := false
var latest_metrics := {}

# Optional automated screenshot verification & quality override
var verify_dir := ""
var verify_routes_path := ""
var verify_velicka_dir := ""
var verify_frame := 0
var _verify_run_count := 0
var _verify_ok_count := 0
var _cli_map := "tatry_full"
var _cli_spawn := ""
var _cli_quality := ""
var _cli_fps_cap: int = 0
var _cli_perf_log: bool = false
var _cli_perf_exit: int = 0
var _perf_log_count: int = 0
var _perf_log_accum: float = 0.0
var _last_screen_sz := Vector2i.ZERO
var _screen_sync_accum := 0.0
var _verify_run_start := Vector2(36.0, 92.0)
var _verify_run_end := Vector2(18.0, 68.0)

func _is_verify_run() -> bool:
	return verify_dir != "" or verify_routes_path != "" or verify_velicka_dir != ""

func _active_hiker_save_path() -> String:
	return ("user://hikemaker_%s_progress.json" % _cli_map) if _cli_map != "wilderness" else HIKER_SAVE_PATH

func _ready() -> void:
	get_viewport().physics_object_picking = false
	_parse_cli_args()
	atmosphere = AtmosphereSystem.new()
	terrain = TerrainSystem.new()
	terrain.map_mode = _cli_map
	caves = CaveSystem.new()
	world_features = WorldFeaturesSystem.new()
	wildlife = WildlifeSystem.new()
	nature = NatureSystem.new()
	micro_fauna = MicroFaunaScript.new()
	trails = TrailSystem.new()
	ferrata = FerrataSystemScript.new()
	buildings = BuildingSystem.new()
	visitors = VisitorSystem.new()
	cam_ctrl = CameraController.new()
	audio = AudioSystem.new()
	hud = GameHUD.new()

	add_child(atmosphere)
	add_child(terrain)
	_cli_map = terrain.map_mode # wilderness when the map's data turned out to be invalid
	add_child(caves)
	add_child(world_features)
	add_child(wildlife)
	add_child(nature)
	add_child(micro_fauna)
	add_child(trails)
	add_child(ferrata)
	add_child(buildings)
	add_child(visitors)
	add_child(cam_ctrl)
	add_child(audio)
	add_child(hud)

	if _cli_map != "wilderness":
		var wf_p := Vector3(0.0, 810.0, -1100.0)
		var wfs: Array = terrain.real_map_data.get("waterfalls", [])
		if not wfs.is_empty():
			var ba: Array = (wfs[0] as Dictionary).get("bottom", [0.0, 810.0, -1100.0])
			wf_p = Vector3(float(ba[0]), float(ba[1]), float(ba[2]))
		var tarn_p := Vector3(0.0, 745.0, -820.0)
		if not terrain.real_tarns.is_empty():
			var t0: Dictionary = terrain.real_tarns[0]
			var tc: Vector2 = t0["center"]
			tarn_p = Vector3(tc.x, float(t0["water_y"]), tc.y)
		atmosphere.configure_for_map(_cli_map, wf_p, tarn_p)
		terrain.finalize_startup_collision()
		nature.setup(terrain, [], null)
		trails.setup(terrain, nature, buildings)
		ferrata.setup(terrain, nature)
		trails.ferrata_ref = ferrata
		buildings.setup(terrain, nature, null)
		visitors.setup(terrain, buildings)
		cam_ctrl.setup(terrain, buildings, nature, null, null)
		cam_ctrl.set_ferrata_ref(ferrata)
		cam_ctrl.set_trails_ref(trails)
		terrain.sync_camera(cam_ctrl.camera)
	else:
		caves.setup()
		world_features.setup(terrain)
		wildlife.setup(terrain)
		terrain.finalize_startup_collision()
		nature.setup(terrain, wildlife.get_corridor_polylines(), caves)
		micro_fauna.setup(terrain, nature)
		trails.setup(terrain, nature, buildings)
		ferrata.setup(terrain, nature)
		trails.ferrata_ref = ferrata
		buildings.setup(terrain, nature, caves)
		visitors.setup(terrain, buildings)
		cam_ctrl.setup(terrain, buildings, nature, caves, world_features)
		cam_ctrl.set_ferrata_ref(ferrata)
		cam_ctrl.set_trails_ref(trails)
		terrain.sync_camera(cam_ctrl.camera)

	cam_ctrl.mode_changed.connect(func(m: String): hud.update_mode(m))
	cam_ctrl.view_mode_changed.connect(func(vm: String): hud.update_view_mode(vm))
	cam_ctrl.pointer_lock_changed.connect(func(l: bool): hud.update_pointer_lock(l))
	cam_ctrl.footstep_triggered.connect(func(surf: String):
		audio.play_footstep(surf, cam_ctrl.is_running)
		if cam_ctrl.is_running and cam_ctrl.avatar != null:
			cam_ctrl.avatar.call("trigger_run_dust", surf)
		terrain.stamp_footprint(elapsed, Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), cam_ctrl.avatar_yaw, surf)
	)
	cam_ctrl.swim_stroke_triggered.connect(func(uw: bool):
		audio.play_swim_stroke(uw)
		terrain.trigger_water_ripple(elapsed, Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), 0.7 if uw else 1.25)
	)
	cam_ctrl.water_splash_triggered.connect(func(entering: bool):
		audio.play_water_splash(entering)
		terrain.trigger_water_ripple(elapsed, Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), 1.45)
	)
	cam_ctrl.climb_grip_triggered.connect(func(m: bool): audio.play_climb_grip(m))
	cam_ctrl.jump_triggered.connect(func(kind: String): audio.play_jump(kind))

	hud.mode_toggle_requested.connect(_toggle_mode)
	hud.tool_selected.connect(_set_tool)
	hud.rotate_requested.connect(_rotate_bld)
	hud.blaze_toggle_requested.connect(_toggle_blaze)
	hud.run_toggle_requested.connect(_toggle_run)
	hud.drone_toggle_requested.connect(_toggle_drone_cam)
	hud.day0_toggle_requested.connect(_toggle_day0)
	hud.wildlife_overlay_requested.connect(func(): wildlife.set_overlay_visible(not wildlife.is_overlay_visible()))
	hud.slope_overlay_requested.connect(_toggle_slope)
	hud.time_changed.connect(func(h: float): atmosphere.time_of_day = h)
	hud.weather_cycle_requested.connect(_cycle_weather)
	hud.map_toggle_requested.connect(_toggle_map)
	hud.minimap_toggle_requested.connect(_toggle_minimap)
	hud.teleport_requested.connect(_on_teleport_requested)
	if hud.hiking_map != null:
		hud.hiking_map.map_open_changed.connect(func(is_open: bool):
			if is_open and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				hud.update_pointer_lock(false)
		)
		hud.hiking_map.waypoint_arrived.connect(func(lbl: String):
			hud.push_toast("Dorazili ste do cieľa!", lbl, "discovery")
		)
	hud.quality_cycle_requested.connect(_cycle_quality)
	hud.mute_toggle_requested.connect(func(): audio.toggle_mute())
	atmosphere.thunder_triggered.connect(func(inten: float): audio.play_thunder(inten))
	hud.save_requested.connect(_save_game)
	hud.reset_confirmed.connect(_reset_valley)

	if _cli_quality != "":
		_apply_quality(_cli_quality, false)
	elif verify_dir != "" or verify_velicka_dir != "":
		_apply_quality("high", false)
	else:
		_apply_quality("high", false)
	if _cli_map != "wilderness":
		_build_real_tatry_world()
		if verify_velicka_dir == "":
			_load_hiker_progress()
	elif verify_dir == "" and verify_routes_path == "":
		if HIKER_ONLY_MODE:
			_build_prebuilt_hiking_world(false)
			_load_hiker_progress()
		else:
			_load_saved()
	elif verify_routes_path != "":
		_build_prebuilt_hiking_world(false)

	hud.set_hiker_only_mode(HIKER_ONLY_MODE)
	if _cli_map != "wilderness":
		hud.set_world_title(terrain.dem_source_name, "%s — Sprievodca" % terrain.dem_source_name)
	hud.update_mode("first-person")
	hud.update_tool(active_tool)
	hud.setup_map(terrain, trails, ferrata, buildings, caves if _cli_map == "wilderness" else null)
	_recompute_park()
	if _cli_map != "wilderness":
		var def_sp := String(terrain.real_map_data.get("meta", {}).get("default_spawn", ""))
		var sp_id := _cli_spawn if _cli_spawn != "" else def_sp
		_spawn_at_real_landmark(sp_id)
		cam_ctrl.set_view_mode("drone", true)
		cam_ctrl.drone_dist = 6.2
		cam_ctrl.drone_pitch = 0.20
		cam_ctrl._sync_immediate()
	elif verify_dir == "" and verify_routes_path == "" and HIKER_ONLY_MODE:
		_place_fp_at(33.2, 91.2, Vector2(14.0, 64.0), -0.02)
		cam_ctrl.set_view_mode("drone", true)
		cam_ctrl.drone_dist = 4.6
		cam_ctrl.drone_pitch = 0.24
		cam_ctrl._sync_immediate()
	_sync_window_to_screen()

func _sync_window_to_screen() -> void:
	if DisplayServer.get_name() == "headless" or verify_dir != "" or verify_velicka_dir != "":
		return
	var scr := DisplayServer.screen_get_size()
	if scr.x < 640 or scr.y < 400:
		return
	if scr != _last_screen_sz:
		_last_screen_sz = scr
		var win := DisplayServer.window_get_size()
		if absi(win.x - scr.x) > 4 or absi(win.y - scr.y) > 4:
			var wmode := DisplayServer.window_get_mode()
			if wmode == DisplayServer.WINDOW_MODE_FULLSCREEN or wmode == DisplayServer.WINDOW_MODE_MAXIMIZED:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
				DisplayServer.window_set_size(scr)
				DisplayServer.window_set_mode(wmode)
			else:
				DisplayServer.window_set_size(scr)
		if hud != null and hud.hiking_map != null:
			hud.hiking_map._sync_viewport_layout()

func _parse_cli_args() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.has("--map") and (args.has("--verify-shots") or args.has("--verify-routes")):
		_cli_map = "wilderness" # these two suites test the hand-made wilderness map
	for i in range(args.size()):
		if args[i] == "--perf-log":
			_cli_perf_log = true
		elif i + 1 < args.size():
			if args[i] == "--verify-shots":
				verify_dir = args[i + 1]
				DirAccess.make_dir_recursive_absolute(verify_dir)
			elif args[i] == "--verify-routes":
				verify_routes_path = args[i + 1]
			elif args[i] == "--verify-velicka" or args[i] == "--verify-real":
				verify_velicka_dir = args[i + 1]
				DirAccess.make_dir_recursive_absolute(verify_velicka_dir)
			elif args[i] == "--map":
				var m := String(args[i + 1]).to_lower()
				if m == "tatry":
					m = "tatry_full"
				if TerrainSystem.has_map(m):
					_cli_map = m
				else:
					push_error("--map %s: no such map in assets/terrain; using %s" % [m, _cli_map])
			elif args[i] == "--spawn":
				_cli_spawn = String(args[i + 1]).to_lower()
			elif args[i] == "--quality":
				_cli_quality = String(args[i + 1]).to_lower()
			elif args[i] == "--fps-cap":
				_cli_fps_cap = clampi(int(args[i + 1]), 0, 240)
				if _cli_fps_cap > 0:
					Engine.max_fps = _cli_fps_cap
			elif args[i] == "--perf-exit":
				_cli_perf_exit = clampi(int(args[i + 1]), 1, 100)

func _unhandled_input(event: InputEvent) -> void:
	if hud.guide_dialog.visible or hud.reset_dialog.visible:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		var ke_map := event as InputEventKey
		if ke_map.keycode == KEY_M:
			_toggle_map()
			get_viewport().set_input_as_handled()
			return
		elif ke_map.keycode == KEY_ESCAPE and hud.is_map_open():
			hud.set_map_open(false)
			get_viewport().set_input_as_handled()
			return

	if hud.is_map_open():
		return

	if event is InputEventKey and event.pressed and not event.echo:
		var ke_mm := event as InputEventKey
		if ke_mm.keycode == KEY_N:
			_toggle_minimap()
			get_viewport().set_input_as_handled()
			return

	cam_ctrl.handle_unhandled_input(event)

	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.keycode == KEY_TAB and not HIKER_ONLY_MODE:
			_toggle_mode()
			get_viewport().set_input_as_handled()
		elif ke.keycode == KEY_V:
			_cycle_weather()
			get_viewport().set_input_as_handled()
		elif ke.keycode == KEY_G:
			_cycle_quality()
			get_viewport().set_input_as_handled()
		elif ke.keycode == KEY_F and cam_ctrl.mode == "first-person":
			_toggle_drone_cam()
			get_viewport().set_input_as_handled()
		elif ke.keycode == KEY_B and cam_ctrl.mode == "first-person" and not HIKER_ONLY_MODE:
			_toggle_blaze()
		elif ke.keycode == KEY_R and cam_ctrl.mode == "first-person":
			_toggle_run()
			get_viewport().set_input_as_handled()
		elif ke.keycode == KEY_R and cam_ctrl.mode == "architect":
			_rotate_bld(-PI / 12.0 if ke.shift_pressed else PI / 12.0)
		elif ke.keycode == KEY_X and cam_ctrl.mode == "architect":
			_set_tool("demolish")
		elif ke.keycode == KEY_ESCAPE and cam_ctrl.mode == "architect":
			_set_tool("explore")

	if cam_ctrl.mode != "architect" or (HIKER_ONLY_MODE and verify_dir == ""):
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and Input.is_key_pressed(KEY_SHIFT) and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_rotate_bld(PI / 12.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -PI / 12.0)
			get_viewport().set_input_as_handled()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var hit = cam_ctrl.raycast_terrain(mb.position)
				if hit == null:
					return
				if day0_peek:
					hud.push_toast("Day 0 Peek Active", "Turn off Day 0 Peek before editing.", "warning")
					return
				var p: Vector3 = hit
				if active_tool in ["trail-dirt", "trail-asphalt"]:
					painting_trail = true
					last_paint_pt = Vector2(p.x, p.z)
				elif active_tool == "demolish":
					var b_rem := buildings.demolish_near(p.x, p.z)
					if b_rem.get("type", "") == "bridge":
						trails.remove_bridge_span(String(b_rem["id"]))
					var t_rem := trails.demolish_near(p.x, p.z) if b_rem.is_empty() else false
					if not b_rem.is_empty() or t_rem:
						audio.play_demolish()
						_recompute_park()
						hud.push_toast("Cleared", "Removed structure or trail.", "eco")
				elif BuildingSystem.CATALOG.has(active_tool):
					_try_place(active_tool, p.x, p.z)
			else:
				painting_trail = false
				last_paint_pt = null

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		var hit = cam_ctrl.raycast_terrain(mm.position)
		hover_pt = hit
		var auto_br := active_tool == "bridge" and not bld_manual_rot
		var prev_res := buildings.update_preview(active_tool, hit, bld_rotation, budget, auto_br)
		_sync_preview_hud(prev_res)
		if painting_trail and hit != null and last_paint_pt != null and not day0_peek:
			var p: Vector3 = hit
			var lp: Vector2 = last_paint_pt
			if Vector2(p.x - lp.x, p.z - lp.y).length() >= 4.5:
				var surf := "asphalt" if active_tool == "trail-asphalt" else "dirt"
				var unit := TrailSystem.ASPHALT_COST if surf == "asphalt" else TrailSystem.DIRT_COST
				if budget < unit:
					hud.push_toast("Insufficient Funds", "Need $%d for more %s." % [unit, surf], "warning")
					painting_trail = false
					return
				var res := trails.add_path_segment(lp.x, lp.y, p.x, p.z, surf, budget)
				if int(res["spent"]) > 0:
					budget -= int(res["spent"])
					last_paint_pt = Vector2(p.x, p.z)
					if surf == "asphalt":
						audio.play_build_vegas()
					else:
						audio.play_build_eco()
					_recompute_park()
				elif bool(res.get("blocked_steep", false)):
					if steep_toast_cd <= 0.0:
						steep_toast_cd = 2.5
						var cap := "20°" if surf == "asphalt" else "34°"
						hud.push_toast("Slope Too Steep", "%s paths cannot exceed %s grade — switchback instead!" % [surf.capitalize(), cap], "warning")
				elif bool(res["blocked_water"]):
					if steep_toast_cd <= 0.0:
						steep_toast_cd = 2.5
						hud.push_toast("River Crossing", "Place a Bridge to cross water, then link trails to both banks.", "warning")

func _try_place(id: String, x: float, z: float) -> void:
	var def: Dictionary = BuildingSystem.CATALOG[id]
	if budget < int(def["cost"]):
		hud.push_toast("Insufficient Funds", "%s costs $%d." % [def["name"], def["cost"]], "warning")
		return
	var auto_br := id == "bridge" and not bld_manual_rot
	var chk := buildings.can_place(id, x, z, bld_rotation, auto_br)
	if not bool(chk["ok"]):
		hud.push_toast("Cannot Build Here", chk.get("reason", "Invalid spot"), "warning")
		return
	var placed := buildings.place_building(id, x, z, bld_rotation, {}, auto_br)
	if id == "bridge" and placed.has("end_a") and placed.has("end_b"):
		var ea: Array = placed["end_a"]
		var eb: Array = placed["end_b"]
		trails.register_bridge_span(Vector2(float(ea[0]), float(ea[1])), Vector2(float(eb[0]), float(eb[1])), String(placed["id"]))
	budget -= int(def["cost"])
	if def["cat"] == "eco":
		audio.play_build_eco()
		var extra := (" Scenic Score: %d/100." % int(placed["scenic_score"])) if id == "viewpoint" else ""
		hud.push_toast("Built %s" % def["short"], "%s%s" % [def["desc"], extra], "eco")
	else:
		audio.play_build_vegas()
		hud.push_toast("Built %s!" % def["short"], "Vegas neon spreads across the valley.", "vegas")
	_recompute_park()

func _toggle_mode() -> void:
	if HIKER_ONLY_MODE and verify_dir == "":
		return
	var next := "architect" if cam_ctrl.mode == "first-person" else "first-person"
	cam_ctrl.set_mode(next)
	if next == "first-person":
		buildings.update_preview("explore", null, 0.0, budget)

func _set_tool(t: String) -> void:
	active_tool = t
	if t == "bridge":
		bld_manual_rot = false
	hud.update_tool(t)
	if cam_ctrl.mode == "architect":
		var auto_br := active_tool == "bridge" and not bld_manual_rot
		var res := buildings.update_preview(t, hover_pt, bld_rotation, budget, auto_br)
		_sync_preview_hud(res)

func _rotate_bld(delta: float = PI / 12.0) -> void:
	bld_manual_rot = true
	bld_rotation = fmod(fmod(bld_rotation + delta, TAU) + TAU, TAU)
	if cam_ctrl.mode == "architect":
		var res := buildings.update_preview(active_tool, hover_pt, bld_rotation, budget, false)
		_sync_preview_hud(res)

func _sync_preview_hud(res: Dictionary) -> void:
	var deg := int(round(rad_to_deg(float(res.get("eff_rot", bld_rotation))))) % 360
	if deg < 0:
		deg += 360
	hud.update_build_hint(deg, bool(res.get("auto_aligned", false)), String(res.get("reason", "")))

func _toggle_blaze() -> void:
	if HIKER_ONLY_MODE and verify_dir == "":
		return
	blaze_walking = not blaze_walking
	last_blaze_pos = Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
	hud.update_blaze(blaze_walking)
	hud.push_toast(
		"Trail Blazing ON" if blaze_walking else "Trail Blazing OFF",
		"Walk across the mountain to carve a dirt trail ($15/step)." if blaze_walking else "Back to pure exploration.",
		"eco"
	)

func _toggle_run() -> void:
	if cam_ctrl.mode != "first-person":
		return
	var on := cam_ctrl.toggle_run()
	hud.update_run_toggle(on)

func _toggle_drone_cam() -> void:
	if cam_ctrl.mode != "first-person":
		return
	var next_vm := cam_ctrl.toggle_view_mode()
	hud.push_toast(
		"Drone Follow Camera" if next_vm == "drone" else "First-Person Camera",
		"Angled 3rd-person chase drone • Scroll to zoom, Mouse/Drag to orbit." if next_vm == "drone" else "Back to direct first-person explorer view.",
		"discovery" if next_vm == "drone" else "eco"
	)

func _toggle_map() -> void:
	var open := hud.toggle_full_map()
	if open and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		hud.update_pointer_lock(false)
	hud.update_map_player(cam_ctrl.player_pos, cam_ctrl.yaw)

func _toggle_minimap() -> void:
	hud.toggle_minimap()
	hud.update_map_player(cam_ctrl.player_pos, cam_ctrl.yaw)

func _toggle_day0() -> void:
	if HIKER_ONLY_MODE and verify_dir == "":
		return
	day0_peek = not day0_peek
	terrain.set_day0_peek(day0_peek)
	nature.set_day0_peek(day0_peek)
	trails.set_day0_peek(day0_peek)
	ferrata.set_day0_peek(day0_peek)
	buildings.set_day0_peek(day0_peek)
	visitors.set_day0_peek(day0_peek)

func _toggle_slope() -> void:
	slope_overlay = not slope_overlay
	terrain.set_slope_overlay(slope_overlay)

func _cycle_weather() -> void:
	var mode := atmosphere.cycle_weather()
	var desc_map := {
		"clear": "Crisp alpine sun & drifting cumulus clouds.",
		"mist": "Low mountain mist drifting through the pines.",
		"rain": "Steady mountain rain with wet slick stone and puddles.",
		"storm": "Thunderstorm gusts, heavy rain, and lightning flashes.",
		"snow": "Alpine snowfall dusting the valley and pine boughs.",
		"auto": "Weather will now shift naturally across the mountain."
	}
	hud.push_toast("Weather: %s" % atmosphere.get_weather_label(), String(desc_map.get(mode, "")), "discovery")

func _apply_quality(preset: String, notify: bool = true) -> void:
	var applied := atmosphere.set_quality_preset(preset, get_viewport())
	var scale_map := {
		"ultra": [1.20, 1.15],
		"high": [1.0, 1.0],
		"laptop": [0.72, 0.78],
		"low": [0.55, 0.62]
	}
	var pair: Array = scale_map.get(applied, [1.0, 1.0])
	terrain.apply_quality_preset(applied)
	nature.apply_quality_scale(float(pair[0]), float(pair[1]), applied)
	hud.update_quality(atmosphere.get_quality_label(), 0)
	if notify:
		var qdesc := {
			"high": "Native M3 Pro balance (SDFGI + SSR + TAA).",
			"laptop": "60 FPS Laptop mode (FSR2 78% + lighter shadows).",
			"low": "Max FPS mode (FSR2 67% + minimal post-FX).",
			"ultra": "Cinema Ultra (4-cascade SDFGI + SSIL + full LOD)."
		}
		hud.push_toast("Graphics: %s" % atmosphere.get_quality_label(), String(qdesc.get(applied, "")), "discovery")

func _cycle_quality() -> void:
	var next_p := atmosphere.get_next_quality_preset()
	_apply_quality(next_p, true)

func _save_hiker_progress() -> void:
	var disc := []
	for lm in terrain.landmarks:
		if lm["discovered"]:
			disc.append(lm["id"])
	var data := {"version": 1, "discovered_ids": disc}
	var spath := _active_hiker_save_path()
	var f := FileAccess.open(spath, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data))
	else:
		push_warning("Failed to save hiker progress to %s" % spath)

func _load_hiker_progress() -> void:
	var spath := _active_hiker_save_path()
	if not FileAccess.file_exists(spath):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(spath))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var disc_set := {}
	for id in (parsed as Dictionary).get("discovered_ids", []):
		disc_set[id] = true
	for lm in terrain.landmarks:
		lm["discovered"] = disc_set.has(lm["id"])

func _build_real_tatry_world() -> void:
	var data := terrain.real_map_data
	terrain.begin_batch_edit()
	nature.begin_batch_edit()

	# Real OSM KST hiking routes & asphalt roads
	var raw_trails: Array = data.get("trails", [])
	for tr_var in raw_trails:
		var tr: Dictionary = tr_var
		var pts: Array = tr.get("points", [])
		if pts.size() < 2:
			continue
		var surf := String(tr.get("surface", "dirt"))
		var rcol := String(tr.get("color", "green"))
		if rcol == "asphalt":
			rcol = ""
		var rname := String(tr.get("name", ""))
		for i in range(pts.size() - 1):
			var a: Array = pts[i]
			var b: Array = pts[i + 1]
			trails.add_path_segment(float(a[0]), float(a[1]), float(b[0]), float(b[1]), surf, 1000000, rcol, rname, 65.0)

	# 3D sculpted terrain-hugging trail ribbons + authentic Slovak KST markers (posts, painted boulders, alpine poles)
	trails.build_real_trail_ribbons(raw_trails)
	trails.build_real_kst_markers(raw_trails)

	# Real buildings: Sliezsky dom, Slovak alpine chatas, & trailhead arches
	for bld_var in data.get("buildings", []):
		var bld: Dictionary = bld_var
		var bt := String(bld.get("type", ""))
		var bx := float(bld.get("x", 0.0))
		var bz := float(bld.get("z", 0.0))
		var byaw := float(bld.get("yaw", 0.0))
		if bt == "sliezsky_dom":
			buildings.place_sliezsky_dom(bx, bz, byaw)
		elif bt == "chata":
			buildings.place_alpine_chata(bx, bz, byaw, String(bld.get("name", "Chata")), int(bld.get("elev", 1800)), String(bld.get("style", "chata")))
		elif bt == "trailhead":
			buildings.place_building("trailhead", bx, bz, byaw)

	# Real iron chains (via ferrata)
	for fr_var in data.get("ferratas", []):
		var fr: Dictionary = fr_var
		var pts2: Array = []
		for p_var in fr.get("points", []):
			var p: Array = p_var
			pts2.append(Vector2(float(p[0]), float(p[1])))
		if pts2.size() >= 2:
			ferrata.add_ferrata_route({
				"id": String(fr.get("id", "tatry_chains")),
				"name": String(fr.get("name", "Reťaze")),
				"grade": String(fr.get("grade", "B")),
				"style": String(fr.get("style", "chains")),
				"summit_cross": bool(fr.get("summit_cross", false)),
				"points": pts2
			})

	# Curated Slovak KST directional signposts with yellow location header plaques
	for sp_var in data.get("signposts", []):
		var sp: Dictionary = sp_var
		var dry_sp := _find_dry_pos(float(sp.get("x", 0.0)), float(sp.get("z", 0.0)))
		var sx := dry_sp.x
		var sz := dry_sp.y
		var arrows_out: Array = []
		for ar_var in sp.get("arrows", []):
			var ar: Dictionary = ar_var
			var ta: Array = ar.get("target", [sx, sz - 100.0])
			arrows_out.append({
				"text": String(ar.get("text", "")),
				"color": String(ar.get("color", "green")),
				"target": Vector2(float(ta[0]), float(ta[1]))
			})
		trails.add_signpost(sx, sz, float(sp.get("yaw", 0.25)), arrows_out, String(sp.get("title", "")))

	nature.end_batch_edit()
	terrain.end_batch_edit()
	print("REAL_WORLD map=%s trails=%d nodes=%d edges=%d ferratas=%d tarns=%d signposts=%d landmarks=%d" % [
		_cli_map, raw_trails.size(), trails.nodes.size(), trails.edges.size(),
		ferrata.ferratas.size(), terrain.real_tarns.size(), trails.signpost_count, terrain.landmarks.size()
	])

func _spawn_at_real_landmark(lm_id: String) -> void:
	for lm in terrain.landmarks:
		if String(lm["id"]) == lm_id:
			var p: Vector3 = lm["pos"]
			var lk: Vector2 = lm.get("look_at", Vector2(p.x, p.z - 120.0))
			var arrive := _landmark_arrival_pos(lm_id, p)
			_place_fp_at(arrive.x, arrive.y, lk, 0.04)
			return
	if not terrain.landmarks.is_empty():
		var lm0: Dictionary = terrain.landmarks[0]
		var p0: Vector3 = lm0["pos"]
		_place_fp_at(p0.x, p0.z, lm0.get("look_at", Vector2(p0.x, p0.z - 120.0)), 0.04)

func _landmark_arrival_pos(lm_id: String, p: Vector3) -> Vector2:
	# Keep player cleanly outside hotel / chata walls, and on the shore of a tarn
	var off := Vector2(18.0, 16.0) if lm_id in ["sliezsky_dom", "teryho_chata", "zbojnicka_chata", "zamkovskeho", "hrebienok", "rainerova_chata"] else Vector2.ZERO
	return _find_dry_pos(p.x + off.x, p.z + off.y)

func _on_teleport_requested(pos: Vector2, label: String) -> void:
	var tx := pos.x
	var tz := pos.y
	if _cli_map != "wilderness":
		for lm in terrain.landmarks:
			var lp: Vector3 = lm["pos"]
			if Vector2(lp.x, lp.z).distance_to(pos) < 8.0:
				var arrive := _landmark_arrival_pos(String(lm["id"]), lp)
				tx = arrive.x
				tz = arrive.y
				break
	_place_fp_at(tx, tz, Vector2(tx, tz - 150.0), 0.02)
	hud.set_map_open(false)
	hud.push_toast("Presun: %s" % label, "Nachádzate sa vo výške %d m n.m." % int(round(cam_ctrl.get_feet_elevation())), "discovery")

func _build_meandering_route(waypoints: Array, route_color: String, route_name: String, max_grade_override: float = -1.0) -> void:
	if waypoints.size() < 2:
		return
	var prev: Vector2 = waypoints[0]
	for i in range(1, waypoints.size()):
		var nxt: Vector2 = waypoints[i]
		var seg := nxt - prev
		var seg_len := seg.length()
		if seg_len > 22.0:
			var mid := prev.lerp(nxt, 0.5)
			var perp := Vector2(-seg.y, seg.x).normalized()
			var offset := sin(float(i) * 1.9 + prev.x * 0.03) * 1.5
			var cand := mid + perp * offset
			if not terrain.is_water_at(cand.x, cand.y):
				trails.add_path_segment(prev.x, prev.y, cand.x, cand.y, "dirt", 99999, route_color, route_name, max_grade_override)
				trails.add_path_segment(cand.x, cand.y, nxt.x, nxt.y, "dirt", 99999, route_color, route_name, max_grade_override)
			else:
				trails.add_path_segment(prev.x, prev.y, nxt.x, nxt.y, "dirt", 99999, route_color, route_name, max_grade_override)
		else:
			trails.add_path_segment(prev.x, prev.y, nxt.x, nxt.y, "dirt", 99999, route_color, route_name, max_grade_override)
		prev = nxt

func _build_prebuilt_hiking_world(skip_core_hub: bool = false) -> void:
	terrain.begin_batch_edit()
	nature.begin_batch_edit()

	var rx1 := TerrainMath.river_center_x(64.0)
	var east_end1 := Vector2(rx1 + 10.0, 64.0)
	var west_end1 := Vector2(rx1 - 10.0, 64.0)
	var br1_dir := Vector2(1.0, 0.0)

	if not skip_core_hub:
		var b1 := buildings.place_building("bridge", rx1, 64.0, 0.0, {}, true)
		if b1.has("end_a") and b1.has("end_b"):
			var ea1: Array = b1["end_a"]
			var eb1: Array = b1["end_b"]
			var va1 := Vector2(float(ea1[0]), float(ea1[1]))
			var vb1 := Vector2(float(eb1[0]), float(eb1[1]))
			east_end1 = vb1 if vb1.x > va1.x else va1
			west_end1 = va1 if vb1.x > va1.x else vb1
			br1_dir = (east_end1 - west_end1).normalized()
			trails.register_bridge_span(va1, vb1, String(b1["id"]))
		var e1_app := east_end1 + br1_dir * 4.5
		var w1_app := west_end1 - br1_dir * 4.5
		trails.add_path_segment(38.0, 96.0, 34.5, 92.0, "dirt", 99999, "red", "Červená magistrála")
		trails.add_path_segment(34.5, 92.0, e1_app.x, e1_app.y, "dirt", 99999, "red", "Červená magistrála")
		trails.add_path_segment(e1_app.x, e1_app.y, east_end1.x, east_end1.y, "dirt", 99999, "red", "Červená magistrála")
		trails.add_path_segment(west_end1.x, west_end1.y, w1_app.x, w1_app.y, "dirt", 99999, "red", "Červená magistrála")
		trails.add_path_segment(w1_app.x, w1_app.y, -1.5, 65.5, "dirt", 99999, "red", "Červená magistrála")
		buildings.place_building("trailhead", 38.0, 96.0, 0.4)
		buildings.place_building("viewpoint", -6.0, 62.0, 1.2)
		buildings.place_building("hut", 44.0, 82.0, -0.55)
	else:
		for b_var in buildings.get_placed():
			var b: Dictionary = b_var
			if String(b.get("type", "")) == "bridge" and absf(float(b.get("z", 0.0)) - 64.0) < 6.0:
				var ea1: Array = b["end_a"]
				var eb1: Array = b["end_b"]
				var va1 := Vector2(float(ea1[0]), float(ea1[1]))
				var vb1 := Vector2(float(eb1[0]), float(eb1[1]))
				east_end1 = vb1 if vb1.x > va1.x else va1
				west_end1 = va1 if vb1.x > va1.x else vb1
				br1_dir = (east_end1 - west_end1).normalized()
				break

	# Additional scenic world buildings & second southern crossing
	var rx2 := TerrainMath.river_center_x(168.0)
	var east_end2 := Vector2(rx2 + 10.0, 168.0)
	var west_end2 := Vector2(rx2 - 10.0, 168.0)
	var br2_dir := Vector2(1.0, 0.0)
	var b2_chk := buildings.can_place("bridge", rx2, 168.0, 0.0, true)
	if bool(b2_chk.get("ok", false)):
		var b2 := buildings.place_building("bridge", rx2, 168.0, 0.0, {}, true)
		if b2.has("end_a") and b2.has("end_b"):
			var ea2: Array = b2["end_a"]
			var eb2: Array = b2["end_b"]
			var va2 := Vector2(float(ea2[0]), float(ea2[1]))
			var vb2 := Vector2(float(eb2[0]), float(eb2[1]))
			east_end2 = vb2 if vb2.x > va2.x else va2
			west_end2 = va2 if vb2.x > va2.x else vb2
			br2_dir = (east_end2 - west_end2).normalized()
			trails.register_bridge_span(va2, vb2, String(b2["id"]))

	for spec in [
		{"id": "viewpoint", "x": 28.0, "z": -16.0, "rot": -2.35},
		{"id": "hut", "x": 252.0, "z": 62.0, "rot": -1.2},
		{"id": "viewpoint", "x": -244.0, "z": 118.0, "rot": 0.9}
	]:
		if bool(buildings.can_place(spec["id"], float(spec["x"]), float(spec["z"]), float(spec["rot"])).get("ok", false)):
			buildings.place_building(spec["id"], float(spec["x"]), float(spec["z"]), float(spec["rot"]))

	# 1. Red KST Trail (Cervena magistrala): Trailhead -> Bridge 1 -> Lake -> Whispering Cedars -> Elderstone Ruins
	_build_meandering_route([
		Vector2(-1.5, 65.5),
		Vector2(-10.0, 68.0),
		Vector2(-36.0, 60.0),
		Vector2(-78.0, 62.0),
		Vector2(-128.0, 74.0),
		Vector2(-188.0, 90.0),
		Vector2(-244.0, 106.0),
		Vector2(-254.0, 116.0),
		Vector2(-262.0, 126.0),
		Vector2(-268.0, 118.0),
		Vector2(-268.0, 114.0)
	], "red", "Červená magistrála", 48.0)

	# 2. Blue KST Trail (Modra vodopadova): Trailhead -> East Valley -> Silverveil Waterfall -> Echo Cavern -> Azure Tarn
	_build_meandering_route([
		Vector2(34.5, 92.0),
		Vector2(37.0, 79.0),
		Vector2(42.0, 68.0),
		Vector2(50.0, 48.0),
		Vector2(50.0, 20.0),
		Vector2(44.0, -6.0),
		Vector2(52.0, -26.0)
	], "blue", "Modrá vodopádová", 40.0)
	_build_meandering_route([
		Vector2(162.0, -112.0),
		Vector2(188.0, -142.0),
		Vector2(210.0, -178.0)
	], "blue", "Modrá vodopádová", 40.0)

	# 3. Green KST Trail (Zeleny jaskynny okruh): Trailhead -> Crystal Grotto -> Golden Larch -> Skybridge Stone Arch
	_build_meandering_route([
		Vector2(34.5, 92.0),
		Vector2(58.0, 82.0),
		Vector2(72.0, 64.0),
		Vector2(81.0, 53.0)
	], "green", "Zelený jaskynný okruh")
	_build_meandering_route([
		Vector2(72.0, 64.0),
		Vector2(94.0, 66.0),
		Vector2(142.0, 78.0),
		Vector2(196.0, 78.0),
		Vector2(248.0, 74.0),
		Vector2(262.0, 74.0),
		Vector2(282.0, 72.0)
	], "green", "Zelený jaskynný okruh")

	# 4. Yellow KST Trail (Zlta dolinova trasa): Trailhead -> South Meadow -> Bridge 2 -> Solstice Hot Springs
	var e2_app := east_end2 + br2_dir * 4.5
	var w2_app := west_end2 - br2_dir * 4.5
	_build_meandering_route([
		Vector2(34.5, 92.0),
		Vector2(33.5, 106.0),
		Vector2(40.0, 128.0),
		Vector2(32.0, 158.0),
		e2_app,
		east_end2
	], "yellow", "Žltá dolinová trasa")
	_build_meandering_route([
		west_end2,
		w2_app,
		Vector2(-28.0, 182.0),
		Vector2(-76.0, 212.0),
		Vector2(-120.0, 244.0),
		Vector2(-142.0, 266.0)
	], "yellow", "Žltá dolinová trasa")

	# Wooden KST Directional Signposts ("razcestniky")
	trails.add_signpost(32.2, 91.2, 0.35, [
		{"text": "Emerald Lake  15'", "color": "red", "target": west_end1},
		{"text": "Silverveil Falls  25'", "color": "blue", "target": Vector2(46.0, 74.0)},
		{"text": "Crystal Grotto  15'", "color": "green", "target": Vector2(72.0, 64.0)},
		{"text": "Hot Springs  45'", "color": "yellow", "target": Vector2(40.0, 128.0)}
	])
	trails.add_signpost(-1.5, 62.5, 0.85, [
		{"text": "Cedar Grove  20'", "color": "red", "target": Vector2(-78.0, 62.0)},
		{"text": "Trailhead Hut  10'", "color": "red", "target": Vector2(38.0, 96.0)}
	])
	trails.add_signpost(32.0, -14.5, -0.45, [
		{"text": "Echo Cavern  10'", "color": "blue", "target": Vector2(52.0, -26.0)},
		{"text": "Valley Meadow  25'", "color": "blue", "target": Vector2(44.0, -6.0)}
	])
	trails.add_signpost(76.0, 58.0, -0.60, [
		{"text": "Crystal Grotto  5'", "color": "green", "target": Vector2(88.0, 50.0)},
		{"text": "Skybridge Arch  40'", "color": "green", "target": Vector2(252.0, 70.0)}
	])
	trails.add_signpost(-75.0, 60.5, 0.25, [
		{"text": "Elderstone Ruins  35'", "color": "red", "target": Vector2(-268.0, 114.0)},
		{"text": "Emerald Lake  20'", "color": "red", "target": Vector2(-6.0, 62.0)}
	])
	trails.add_signpost(west_end2.x - 3.0, west_end2.y + 3.0, 0.50, [
		{"text": "Hot Springs  30'", "color": "yellow", "target": Vector2(-142.0, 266.0)},
		{"text": "Trailhead Meadow  20'", "color": "yellow", "target": Vector2(38.0, 96.0)}
	])
	trails.add_signpost(258.0, 72.5, -0.25, [
		{"text": "Skybridge Arch  10'", "color": "green", "target": Vector2(295.0, 72.0)},
		{"text": "Crystal Grotto  35'", "color": "green", "target": Vector2(94.0, 66.0)}
	])

	# Rustic weathered wooden split-rail fences at trailhead meadow & refuge hut (clear of jump lane)
	trails.add_split_rail_fence(Vector2(44.0, 102.0), Vector2(54.0, 96.0))
	trails.add_split_rail_fence(Vector2(28.0, 99.0), Vector2(20.0, 93.0))
	trails.add_split_rail_fence(Vector2(48.0, 86.0), Vector2(52.0, 76.0))

	# 5. High-Mountain Via Ferratas (Iron Ladders, Steel U-Rungs & Safety Cables)
	ferrata.add_ferrata_route({
		"id": "ferrata_vodopad",
		"name": "Ferrata Vodopádová",
		"grade": "B/C",
		"style": "ladder",
		"points": [Vector2(26.0, -16.0), Vector2(24.0, -22.0), Vector2(22.0, -28.0), Vector2(20.0, -35.0), Vector2(18.0, -42.0), Vector2(16.0, -48.0)]
	})
	ferrata.add_ferrata_route({
		"id": "ferrata_ironwall",
		"name": "Ferrata Železná stena",
		"grade": "C/D",
		"style": "rungs",
		"points": [Vector2(-46.0, -6.0), Vector2(-52.0, -10.0), Vector2(-58.0, -14.0), Vector2(-64.0, -18.0), Vector2(-71.0, -22.0)]
	})
	ferrata.add_ferrata_route({
		"id": "ferrata_sunridge",
		"name": "Ferrata Slnečný hrebeň",
		"grade": "B/C",
		"style": "traverse",
		"points": [Vector2(88.0, -54.0), Vector2(96.0, -60.0), Vector2(90.0, -72.0), Vector2(84.0, -86.0), Vector2(78.0, -102.0), Vector2(70.0, -116.0)]
	})
	ferrata.add_ferrata_route({
		"id": "ferrata_eaglecrest",
		"name": "Ferrata Orlí štít",
		"grade": "D",
		"style": "rungs",
		"summit_cross": true,
		"points": [Vector2(-35.0, -248.0), Vector2(-37.0, -260.0), Vector2(-38.0, -270.0), Vector2(-39.0, -279.0), Vector2(-40.0, -285.0)]
	})

	# 6. Wooden Mountain Boardwalks & Cliffside Catwalks ("drevene lavky")
	ferrata.add_boardwalk({
		"id": "bw_waterfall_approach",
		"name": "Lávka pri vodopáde",
		"points": [Vector2(36.0, -10.0), Vector2(31.0, -13.0), Vector2(26.0, -16.0)],
		"width": 1.65, "lift": 0.55, "bridge_mode": true
	})
	ferrata.add_boardwalk({
		"id": "bw_waterfall_lip",
		"name": "Lávka nad Vodopádom",
		"points": [Vector2(16.0, -48.0), Vector2(10.0, -48.0), Vector2(4.0, -47.0), Vector2(-3.0, -46.0), Vector2(-10.0, -47.0), Vector2(-16.0, -49.0)],
		"width": 1.75, "lift": 0.75, "bridge_mode": true
	})
	ferrata.add_boardwalk({
		"id": "bw_ironwall_gully",
		"name": "Lávka pod Železnou stenou",
		"points": [Vector2(-36.0, 12.0), Vector2(-40.0, 4.0), Vector2(-43.0, -2.0), Vector2(-46.0, -6.0)],
		"width": 1.65, "lift": 0.55, "bridge_mode": true
	})
	ferrata.add_boardwalk({
		"id": "bw_ironwall_crest",
		"name": "Hrebeňová lávka Železnej steny",
		"points": [Vector2(-71.0, -22.0), Vector2(-80.0, -28.0), Vector2(-90.0, -36.0), Vector2(-100.0, -45.0), Vector2(-110.0, -54.0)],
		"width": 1.55, "lift": 0.65, "bridge_mode": false
	})
	ferrata.add_boardwalk({
		"id": "bw_eagle_pass",
		"name": "Lávka Orlieho sedla",
		"points": [Vector2(-27.0, -196.0), Vector2(-30.0, -210.0), Vector2(-32.0, -224.0), Vector2(-34.0, -238.0), Vector2(-35.0, -248.0)],
		"width": 1.60, "lift": 0.55, "bridge_mode": false
	})
	ferrata.add_boardwalk({
		"id": "bw_azure_tarn",
		"name": "Lávka pri Azúrovom plese",
		"points": [Vector2(185.0, -190.0), Vector2(192.0, -198.0), Vector2(200.0, -206.0), Vector2(208.0, -212.0)],
		"width": 1.75, "lift": 0.50, "bridge_mode": false
	})
	ferrata.add_boardwalk({
		"id": "bw_skybridge_arch",
		"name": "Lávka pod Skalným mostom",
		"points": [Vector2(282.0, 62.0), Vector2(290.0, 68.0), Vector2(298.0, 74.0), Vector2(306.0, 80.0)],
		"width": 1.65, "lift": 0.45, "bridge_mode": false
	})

	# 7. Extended High-Mountain KST Trails Connecting Ferratas, Boardwalks & Peaks
	_build_meandering_route([
		Vector2(44.0, -6.0), Vector2(36.0, -10.0)
	], "blue", "Modrá vodopádová", 40.0)
	_build_meandering_route([
		Vector2(16.0, -48.0), Vector2(19.5, -48.0), Vector2(22.0, -56.0),
		Vector2(23.5, -68.0), Vector2(22.0, -80.0), Vector2(16.0, -88.0),
		Vector2(14.0, -94.0), Vector2(18.0, -104.0), Vector2(8.0, -110.0),
		Vector2(-4.0, -112.0), Vector2(-12.0, -140.0), Vector2(-20.0, -168.0), Vector2(-27.0, -196.0)
	], "blue", "Vysokohorská orlia trasa", 54.0)
	_build_meandering_route([
		Vector2(-1.5, 65.5), Vector2(-10.0, 68.0), Vector2(-18.0, 48.0),
		Vector2(-34.0, 42.0), Vector2(-52.0, 32.0), Vector2(-52.0, 16.0),
		Vector2(-48.0, 8.0), Vector2(-46.0, -6.0)
	], "red", "Ferratový prístup Železná stena", 44.0)
	_build_meandering_route([
		Vector2(-16.0, -49.0), Vector2(-34.0, -58.0), Vector2(-54.0, -60.0), Vector2(-76.0, -68.0),
		Vector2(-104.0, -86.0), Vector2(-134.0, -108.0), Vector2(-160.0, -138.0), Vector2(-182.0, -172.0), Vector2(-205.0, -206.0)
	], "red", "Západná hrebeňovka", 48.0)
	_build_meandering_route([
		Vector2(50.0, 20.0), Vector2(64.0, 12.0), Vector2(76.0, -2.0),
		Vector2(86.0, -16.0), Vector2(94.0, -32.0), Vector2(92.0, -46.0), Vector2(88.0, -54.0)
	], "yellow", "Slnečný hrebeň", 44.0)
	_build_meandering_route([
		Vector2(70.0, -116.0), Vector2(68.0, -126.0), Vector2(76.0, -134.0),
		Vector2(86.0, -136.0), Vector2(110.0, -152.0),
		Vector2(138.0, -166.0), Vector2(164.0, -178.0), Vector2(185.0, -190.0)
	], "blue", "Trasa k Azúrovému plesu", 48.0)
	_build_meandering_route([
		Vector2(70.0, -116.0), Vector2(62.0, -130.0), Vector2(52.0, -138.0),
		Vector2(42.0, -128.0), Vector2(12.0, -136.0), Vector2(-12.0, -140.0)
	], "yellow", "Hrebeňová spojka", 52.0)

	# 8. Alpine Stone Cairns ("muziky") & Mountain Ferrata Junction Signposts
	for cp in [
		Vector2(8.0, -56.0), Vector2(-2.0, -96.0), Vector2(-14.0, -150.0),
		Vector2(-30.0, -204.0), Vector2(-82.0, -32.0), Vector2(-102.0, -48.0),
		Vector2(-128.0, -104.0), Vector2(-176.0, -162.0), Vector2(92.0, -40.0),
		Vector2(80.0, -96.0), Vector2(132.0, -162.0), Vector2(174.0, -184.0)
	]:
		trails.add_alpine_cairn((cp as Vector2).x, (cp as Vector2).y)

	trails.add_signpost(34.5, -11.5, -0.80, [
		{"text": "Ferrata Vodopádová B/C  5'", "color": "blue", "target": Vector2(26.0, -16.0)},
		{"text": "Valley Meadow  25'", "color": "blue", "target": Vector2(44.0, -6.0)}
	])
	trails.add_signpost(-48.5, 6.5, -0.45, [
		{"text": "Ferrata Železná stena C/D  10'", "color": "red", "target": Vector2(-46.0, -6.0)},
		{"text": "Emerald Lake  15'", "color": "red", "target": Vector2(-1.5, 65.5)}
	])
	trails.add_signpost(86.0, -50.5, 0.40, [
		{"text": "Ferrata Slnečný hrebeň B/C  5'", "color": "yellow", "target": Vector2(88.0, -54.0)},
		{"text": "Azure Tarn  40'", "color": "blue", "target": Vector2(185.0, -190.0)}
	])
	trails.add_signpost(-29.0, -198.0, -0.20, [
		{"text": "Ferrata Orlí štít D  25'", "color": "red", "target": Vector2(-35.0, -248.0)},
		{"text": "Upper Tarn  30'", "color": "blue", "target": Vector2(10.0, -48.0)}
	])

	nature.end_batch_edit()
	terrain.end_batch_edit()
	if hud.hiking_map != null:
		hud.hiking_map.refresh_catalog()

func _save_game() -> void:
	if HIKER_ONLY_MODE and verify_dir == "":
		_save_hiker_progress()
		return
	var disc := []
	for lm in terrain.landmarks:
		if lm["discovered"]:
			disc.append(lm["id"])
	var t_exp := trails.export_data()
	var data := {
		"version": 1,
		"budget": budget,
		"time_of_day": atmosphere.time_of_day,
		"weather_mode": atmosphere.weather_mode,
		"discovered_ids": disc,
		"nodes": t_exp["nodes"],
		"edges": t_exp["edges"],
		"buildings": buildings.export_data()
	}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data))
		hud.push_toast("Park Saved", "Saved locally.", "eco")
	else:
		push_warning("Failed to save game to %s" % SAVE_PATH)
		hud.push_toast("Save Failed", "Could not write save file.", "warning")

func _load_saved() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var txt := FileAccess.get_file_as_string(SAVE_PATH)
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var data: Dictionary = parsed
	if int(data.get("version", 0)) != 1:
		return
	budget = int(data.get("budget", 1200))
	atmosphere.time_of_day = float(data.get("time_of_day", 9.5))
	atmosphere.set_weather(String(data.get("weather_mode", "clear")), true)
	var disc_raw = data.get("discovered_ids", [])
	var disc_set := {}
	if typeof(disc_raw) == TYPE_ARRAY:
		for id in disc_raw:
			disc_set[id] = true
	for lm in terrain.landmarks:
		lm["discovered"] = disc_set.has(lm["id"])
	var b_raw = data.get("buildings", [])
	var n_raw = data.get("nodes", [])
	var e_raw = data.get("edges", [])
	terrain.begin_batch_edit()
	nature.begin_batch_edit()
	if typeof(b_raw) == TYPE_ARRAY:
		buildings.import_data(b_raw)
	for b_var in buildings.get_placed():
		var b: Dictionary = b_var
		if String(b.get("type", "")) == "bridge" and b.has("end_a") and b.has("end_b"):
			var ea: Array = b["end_a"]
			var eb: Array = b["end_b"]
			trails.register_bridge_span(Vector2(float(ea[0]), float(ea[1])), Vector2(float(eb[0]), float(eb[1])), String(b["id"]))
	if typeof(n_raw) == TYPE_ARRAY and typeof(e_raw) == TYPE_ARRAY:
		trails.import_data(n_raw, e_raw)
	nature.end_batch_edit()
	terrain.end_batch_edit()

func _reset_valley() -> void:
	if HIKER_ONLY_MODE and verify_dir == "":
		return
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	if day0_peek:
		_toggle_day0()
	blaze_walking = false
	hud.update_blaze(false)
	hud.update_run_toggle(false)
	painting_trail = false
	last_paint_pt = null
	budget = 1200
	atmosphere.time_of_day = 9.5
	atmosphere.set_weather("clear", true)
	trails.clear_all()
	ferrata.clear_all()
	buildings.clear_all()
	visitors.clear_all()
	nature.clear_all_reasons()
	terrain.clear_player_surfaces()
	for lm in terrain.landmarks:
		lm["discovered"] = false
	if cam_ctrl.mode != "first-person":
		cam_ctrl.set_mode("first-person")
		buildings.update_preview("explore", null, 0.0, budget)
	cam_ctrl.reset_player_spawn()
	if hud.hiking_map != null:
		hud.hiking_map.clear_waypoint()
		hud.hiking_map.refresh_catalog()
	_recompute_park()
	hud.push_toast("Untouched Wilderness Restored", "Ready for a new vision.", "discovery")

func _recompute_park() -> void:
	var placed := buildings.get_placed()
	var t_stats := trails.get_stats()
	var eco_res := {"average_integrity": 100.0, "dumpster_bear": false} if _cli_map != "wilderness" else wildlife.evaluate_ecology(trails.nodes, trails.edges, placed)

	if bool(eco_res["dumpster_bear"]):
		hud.push_toast("Dumpster Bear Alert!", "A bear wandered out of its forest path to raid Neon Peak Casino!", "warning")

	var eco_score := 84.0
	var vegas_score := 0.0
	var bld_inc := 0
	for b in placed:
		var def: Dictionary = BuildingSystem.CATALOG[b["type"]]
		eco_score += float(def["nat"])
		vegas_score += float(def["veg"])
		bld_inc += int(def["inc"])

	eco_score += minf(14.0, float(t_stats["trail_meters"]) / 35.0)
	eco_score -= minf(28.0, float(t_stats["road_meters"]) / 22.0)
	vegas_score += minf(35.0, float(t_stats["road_meters"]) / 16.0)
	eco_score += (float(eco_res["average_integrity"]) - 75.0) * 0.25

	var nat_h := clampi(int(round(eco_score)), 0, 100)
	var veg_i := clampi(int(round(vegas_score)), 0, 100)
	var vis := visitors.sync_population(trails.nodes, trails.edges, placed, veg_i, t_stats)

	var grant := int(round(float(nat_h) * float(eco_res["average_integrity"]) / 280.0)) if (nat_h >= 70 and veg_i < 25) else 0
	var vis_inc := int(vis["hikers"]) * 4 + int(vis["climbers"]) * 7 + int(vis["runners"]) * 9 + int(vis["tourists"]) * 6
	var inc_rate := bld_inc + vis_inc + grant

	var disc_count := 0
	for lm in terrain.landmarks:
		if lm["discovered"]:
			disc_count += 1

	var title := "Untouched Wilderness"
	var has_act := not placed.is_empty() or int(t_stats["trail_meters"]) > 10 or int(t_stats["road_meters"]) > 10
	if has_act:
		if veg_i >= 62:
			title = "Mount Vegas Neon Monster!"
		elif veg_i >= 32 and nat_h >= 48:
			title = "Alpine-Vegas Hybrid Resort"
		elif veg_i >= 32:
			title = "Neon Tourist Strip"
		elif nat_h >= 88 and disc_count >= 3 and int(t_stats["trail_meters"]) >= 55:
			title = "UNESCO Alpine Sanctuary"
		elif nat_h >= 68:
			title = "Alpine Trail National Park"
		else:
			title = "Developing Mountain Reserve"

	latest_metrics = {
		"budget": budget,
		"income_rate": inc_rate,
		"nature_health": nat_h,
		"vegas_index": veg_i,
		"wildlife_integrity": eco_res["average_integrity"],
		"park_title": title,
		"discovered_count": disc_count,
		"total_landmarks": terrain.landmarks.size(),
		"visitors": vis
	}
	hud.update_metrics(latest_metrics)

func _check_discoveries() -> void:
	if cam_ctrl.mode != "first-person":
		return
	var found := false
	for lm in terrain.landmarks:
		if lm["discovered"]:
			continue
		var id := String(lm["id"])
		if id in ["crystal_grotto", "echo_tunnel", "frostfang_ice"]:
			if not cam_ctrl.in_cave or cam_ctrl.current_cave_id != id:
				continue
		var p: Vector3 = lm["pos"]
		if Vector2(cam_ctrl.player_pos.x - p.x, cam_ctrl.player_pos.z - p.z).length() <= float(lm["radius"]):
			lm["discovered"] = true
			budget += int(lm["reward"])
			audio.play_discovery()
			var t_title := ("Discovered: %s" % lm["name"]) if HIKER_ONLY_MODE else ("Discovered: %s (+$%d)" % [lm["name"], lm["reward"]])
			hud.push_toast(t_title, lm["subtitle"], "discovery")
			found = true
	if found:
		# Verification runs teleport around the map, so they must never overwrite the player's progress
		if HIKER_ONLY_MODE and not _is_verify_run():
			_save_hiker_progress()
		if hud.hiking_map != null:
			hud.hiking_map.refresh_catalog()
		_recompute_park()

func _nearest_landmark() -> Variant:
	var best = null
	var best_d := 999999.0
	for lm in terrain.landmarks:
		if lm["discovered"]:
			continue
		var p: Vector3 = lm["pos"]
		var d := Vector2(cam_ctrl.player_pos.x - p.x, cam_ctrl.player_pos.z - p.z).length()
		if d < best_d:
			best_d = d
			best = {"name": lm["name"], "distance": int(round(d))}
	return best

func _compute_ambient_look_target() -> Vector3:
	var p := cam_ctrl.player_pos
	var fwd := Vector3(-sin(cam_ctrl.avatar_yaw), 0.0, -cos(cam_ctrl.avatar_yaw))
	var best_pt := Vector3.INF
	var best_d := 9999.0
	for ag_var in wildlife.agents:
		var ag: Dictionary = ag_var
		var root: Node3D = ag.get("root")
		if root == null:
			continue
		var tgt := root.global_position + Vector3(0.0, 1.1, 0.0)
		var d := p.distance_to(tgt)
		if d > 0.01 and d < 28.0 and d < best_d and (tgt - p).normalized().dot(fwd) > 0.20:
			best_d = d
			best_pt = tgt
	if best_pt == Vector3.INF:
		for lm in terrain.landmarks:
			var lpos: Vector3 = lm["pos"]
			var d := p.distance_to(lpos)
			if d > 0.01 and d < 35.0 and d < best_d and (lpos - p).normalized().dot(fwd) > 0.25:
				best_d = d
				best_pt = lpos
	return best_pt

func _process(dt: float) -> void:
	var step_dt := minf(0.05, dt)
	elapsed += step_dt
	steep_toast_cd = maxf(0.0, steep_toast_cd - step_dt)
	_screen_sync_accum += step_dt
	if _screen_sync_accum >= 0.5:
		_screen_sync_accum = 0.0
		_sync_window_to_screen()

	var ui_blocking := hud.guide_dialog.visible or hud.reset_dialog.visible or hud.is_map_open()
	if ui_blocking:
		painting_trail = false
		last_paint_pt = null
		cam_ctrl.clear_input_drags()

	cam_ctrl.look_target_world = _compute_ambient_look_target() if (not ui_blocking and cam_ctrl.is_avatar_visible()) else Vector3.INF
	var moved := 0.0 if ui_blocking else cam_ctrl.update_camera(step_dt, atmosphere.snow_cover, atmosphere.wetness)
	if cam_ctrl.mode == "first-person" and cam_ctrl.loco_state == "walk" and blaze_walking and not day0_peek and moved > 0.0:
		var px := cam_ctrl.player_pos.x
		var pz := cam_ctrl.player_pos.z
		if Vector2(px - last_blaze_pos.x, pz - last_blaze_pos.y).length() >= 5.0:
			if budget >= TrailSystem.DIRT_COST:
				var res := trails.add_path_segment(last_blaze_pos.x, last_blaze_pos.y, px, pz, "dirt", budget)
				if int(res["spent"]) > 0:
					budget -= int(res["spent"])
					last_blaze_pos = Vector2(px, pz)
					_recompute_park()
			else:
				blaze_walking = false
				hud.update_blaze(false)

	if moved > 0.0 or not _did_initial_discovery:
		_did_initial_discovery = true
		_check_discoveries()

	var vegas_i := float(latest_metrics.get("vegas_index", 0))
	var placed := buildings.get_placed()
	atmosphere.update_atmosphere(step_dt, vegas_i)
	atmosphere.sync_camera(cam_ctrl.camera, cam_ctrl.in_cave, cam_ctrl.get_camera_underwater())
	var w_state := atmosphere.get_weather_state()
	var night := atmosphere.is_night()

	terrain.update_weather(elapsed, w_state)
	var u_swim := fposmod(cam_ctrl.swim_phase, TAU) / TAU
	var kick_pulse := exp(-pow((u_swim - 0.65) / 0.14, 2.0))
	terrain.update_swimmer_water(elapsed, cam_ctrl.player_pos, cam_ctrl.swim_vel_xz, cam_ctrl.loco_state == "swim", kick_pulse)
	nature.update_weather(elapsed, w_state, cam_ctrl._avatar_feet_pos())
	wildlife.update_animals(step_dt, elapsed, placed, cam_ctrl.player_pos)
	micro_fauna.update_fauna(step_dt, elapsed, cam_ctrl.player_pos, w_state, atmosphere.time_of_day)
	trails.update_atmosphere(night)
	trails.update_weather_ribbons(w_state)
	buildings.update_buildings(step_dt, elapsed, night)
	visitors.update_visitors(step_dt, elapsed, trails.nodes, trails.edges, trails.graph_rev, placed, night)
	caves.update_caves(elapsed)
	caves.update_weather(elapsed, w_state)
	world_features.update_features(elapsed)
	world_features.update_weather(elapsed, w_state)
	var exert := 0.0 if ui_blocking else (1.0 if (cam_ctrl.is_running or (cam_ctrl.loco_state == "climb" and cam_ctrl._last_climb_input.length() > 0.1)) else 0.0)
	audio.update_audio(step_dt, cam_ctrl.camera.position.y, w_state, cam_ctrl.get_camera_underwater(), cam_ctrl.camera.position, atmosphere.time_of_day, exert, cam_ctrl.cave_darkness)

	income_accum += step_dt
	if income_accum >= 5.0:
		income_accum = 0.0
		var ir := int(latest_metrics.get("income_rate", 0))
		if ir > 0 and not day0_peek and not HIKER_ONLY_MODE:
			budget += ir
			latest_metrics["budget"] = budget
			hud.update_metrics(latest_metrics)

	hud_accum += step_dt
	if hud_accum >= 0.16:
		hud_accum = 0.0
		hud.update_map_player(cam_ctrl.player_pos, cam_ctrl.yaw, cam_ctrl.in_cave)
		var r_info := trails.get_nearest_route_info(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		hud.update_tick(
			cam_ctrl.get_heading_cardinal(),
			int(round(cam_ctrl.get_feet_elevation())),
			_nearest_landmark(),
			atmosphere.time_of_day,
			day0_peek,
			wildlife.is_overlay_visible(),
			slope_overlay,
			audio.muted,
			atmosphere.get_weather_label(),
			atmosphere.active_weather,
			cam_ctrl.get_footing_label(),
			cam_ctrl.get_stamina(),
			cam_ctrl.get_loco_state(),
			cam_ctrl.get_camera_underwater(),
			String(r_info.get("name", "")),
			String(r_info.get("color", ""))
		)
		hud.update_quality(atmosphere.get_quality_label(), int(Engine.get_frames_per_second()))

	if _cli_perf_log:
		_perf_log_accum += step_dt
		if _perf_log_accum >= 3.0:
			_perf_log_accum = 0.0
			var win_sz := DisplayServer.window_get_size()
			var vp_sz := Vector2i(win_sz.x, win_sz.y)
			if vp_sz.x <= 0 or vp_sz.y <= 0:
				var vr := get_viewport().get_visible_rect().size
				vp_sz = Vector2i(int(vr.x), int(vr.y))
			print("PERF fps=%d draw_calls=%d prims=%d vram_mb=%.0f res=%dx%d scale=%.2f quality=%s" % [
				int(Engine.get_frames_per_second()),
				int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
				int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
				float(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) / 1048576.0,
				vp_sz.x,
				vp_sz.y,
				get_viewport().scaling_3d_scale,
				atmosphere.quality_preset
			])
			_perf_log_count += 1
			if _cli_perf_exit > 0 and _perf_log_count >= _cli_perf_exit:
				get_tree().quit(0)
				return

	if verify_dir != "":
		_step_verify()
	elif verify_velicka_dir != "":
		_step_verify_velicka()
	elif verify_routes_path != "":
		verify_frame += 1
		if verify_frame == 4:
			var rv_script := load("res://tools/route_verifier.gd")
			if rv_script == null:
				push_error("Failed to load res://tools/route_verifier.gd")
				get_tree().quit(2)
				return
			var rv = rv_script.new()
			if rv == null:
				push_error("Failed to instantiate RouteVerifier")
				get_tree().quit(2)
				return
			var ok: bool = bool(rv.run_all(self, verify_routes_path))
			get_tree().quit(0 if ok else 1)

func _place_fp_at(px: float, pz: float, look_target: Vector2, p_pitch: float = -0.04) -> void:
	cam_ctrl.set_mode("first-person")
	cam_ctrl.transitioning = false
	cam_ctrl.reset_motion_state()
	var deck_y := maxf(buildings.get_walkable_height(px, pz), float(ferrata.get_walkable_height(px, pz)) if ferrata != null else -9999.0)
	var gy := maxf(terrain.get_terrain_height(px, pz), deck_y)
	if terrain.is_water_at(px, pz):
		gy = maxf(gy, terrain.get_water_surface_y(px, pz) - 0.62)
	cam_ctrl.player_pos = Vector3(px, gy + 1.85, pz)
	cam_ctrl.visual_eye_y = cam_ctrl.player_pos.y
	var d := Vector2(look_target.x - px, look_target.y - pz).normalized()
	cam_ctrl.yaw = atan2(-d.x, -d.y)
	cam_ctrl.avatar_yaw = cam_ctrl.yaw
	cam_ctrl.pitch = p_pitch
	cam_ctrl._sync_immediate()

func _find_dry_pos(sx: float, sz: float) -> Vector2:
	if not terrain.is_water_at(sx, sz):
		return Vector2(sx, sz)
	for r in [8.0, 14.0, 22.0, 32.0, 44.0, 60.0, 80.0, 110.0]:
		for k in range(12):
			var ang := TAU * float(k) / 12.0
			var cx := sx + cos(ang) * float(r)
			var cz := sz + sin(ang) * float(r)
			if not terrain.is_water_at(cx, cz):
				return Vector2(cx, cz)
	return Vector2(sx, sz)

func _step_verify_velicka() -> void:
	verify_frame += 1
	if verify_frame == 1 and hud != null and hud.toast_box != null:
		for ch in hud.toast_box.get_children():
			ch.queue_free()
	var shots: Array = []
	if _cli_map == "tatry_full":
		shots = [
			{"f": 8, "id": "sliezsky_dom", "file": "01_sliezsky.png", "dx": 24.0, "dz": 34.0, "pitch": 0.05, "look_id": "velicke_pleso"},
			{"f": 22, "id": "polsky_hreben", "file": "02_polsky_hreben.png", "dx": 16.0, "dz": 22.0, "pitch": 0.06, "look_id": "vychodna_vysoka"},
			{"f": 36, "id": "zbojnicka_chata", "file": "03_zbojnicka.png", "dx": 22.0, "dz": 22.0, "pitch": 0.05, "look_id": "zbojnicka_chata"},
			{"f": 50, "id": "teryho_chata", "file": "04_teryho.png", "dx": 22.0, "dz": 32.0, "pitch": 0.06, "look_id": "teryho_chata"},
			{"f": 64, "id": "zamkovskeho", "file": "05_zamkovskeho.png", "dx": 16.0, "dz": 22.0, "pitch": 0.06, "look_id": "zamkovskeho"},
			{"f": 78, "id": "vodopady", "file": "06_vodopady.png", "dx": 10.0, "dz": 26.0, "pitch": 0.12, "look_id": "vodopady"},
		]
	elif _cli_map == "teryho":
		shots = [
			{"f": 8, "id": "hrebienok", "file": "01_hrebienok.png", "dx": 12.0, "dz": 20.0, "pitch": 0.05, "look_id": "hrebienok"},
			{"f": 22, "id": "vodopady", "file": "02_vodopady.png", "dx": 10.0, "dz": 26.0, "pitch": 0.12, "look_id": "vodopady"},
			{"f": 36, "id": "zamkovskeho", "file": "03_zamkovskeho.png", "dx": 16.0, "dz": 22.0, "pitch": 0.06, "look_id": "zamkovskeho"},
			{"f": 50, "id": "teryho_chata", "file": "04_teryho_plesa.png", "dx": 22.0, "dz": 32.0, "pitch": 0.06, "look_id": "teryho_chata"},
			{"f": 64, "id": "priecne_sedlo", "file": "05_priecne_sedlo.png", "dx": 16.0, "dz": 22.0, "pitch": 0.08, "look_id": "zbojnicka_chata"},
			{"f": 78, "id": "zbojnicka_chata", "file": "06_zbojnicka.png", "dx": 22.0, "dz": 22.0, "pitch": 0.05, "look_id": "zbojnicka_chata"},
		]
	else:
		shots = [
			{"f": 8, "id": "polianka", "file": "01_polianka.png", "dx": 10.0, "dz": 14.0, "pitch": 0.06, "look_id": "sliezsky_dom"},
			{"f": 22, "id": "sliezsky_dom", "file": "02_sliezsky_razcestnik.png", "dx": 24.0, "dz": 34.0, "pitch": 0.05, "look_id": "velicke_pleso"},
			{"f": 36, "id": "velicke_pleso", "file": "03_velicke_pleso.png", "dx": 68.0, "dz": 88.0, "pitch": 0.06, "look_id": "gerlach"},
			{"f": 50, "id": "dlhe_pleso", "file": "04_dlhe_pleso.png", "dx": 24.0, "dz": 32.0, "pitch": 0.06, "look_id": "polsky_hreben"},
			{"f": 64, "id": "polsky_hreben", "file": "05_polsky_hreben.png", "dx": 16.0, "dz": 22.0, "pitch": 0.06, "look_id": "vychodna_vysoka"},
			{"f": 78, "id": "vychodna_vysoka", "file": "06_vychodna_vysoka.png", "dx": 0.0, "dz": 0.0, "pitch": -0.05, "look_id": "gerlach"},
		]
	for sh in shots:
		if verify_frame == int(sh["f"]):
			var lm_id := String(sh["id"])
			var look_id := String(sh["look_id"])
			var look_pt := Vector2.ZERO
			var has_lk := false
			for lm2 in terrain.landmarks:
				if String(lm2["id"]) == look_id:
					var lp2: Vector3 = lm2["pos"]
					look_pt = Vector2(lp2.x, lp2.z)
					has_lk = true
					break
			for lm in terrain.landmarks:
				if String(lm["id"]) == lm_id:
					var p: Vector3 = lm["pos"]
					var lk: Vector2 = look_pt if has_lk else lm.get("look_at", Vector2(p.x, p.z - 120.0))
					var dry_p := _find_dry_pos(p.x + float(sh["dx"]), p.z + float(sh["dz"]))
					_place_fp_at(dry_p.x, dry_p.y, lk, float(sh["pitch"]))
					cam_ctrl.set_view_mode("drone", true)
					cam_ctrl.drone_dist = 8.5
					cam_ctrl.drone_pitch = 0.20
					cam_ctrl._sync_immediate()
					terrain.snap_clipmap()
					print("REAL_SHOT map=%s prep=%s asl=%.0fm" % [_cli_map, lm_id, cam_ctrl.get_feet_elevation()])
		if verify_frame == int(sh["f"]) + 10:
			var img := get_viewport().get_texture().get_image()
			var out_p := verify_velicka_dir + "/" + String(sh["file"])
			img.save_png(out_p)
			print("REAL_SHOT saved=%s size=%dx%d" % [String(sh["file"]), img.get_width(), img.get_height()])
	if verify_frame == 94:
		hud.set_map_open(true)
	if verify_frame == 102:
		var m_img := get_viewport().get_texture().get_image()
		m_img.save_png(verify_velicka_dir + "/07_map.png")
		print("REAL_SHOT saved=07_map.png")
		print("REAL_VERIFY_DONE")
		get_tree().quit(0)

# Counts a test and returns its result as text for the log line. A test that a script error cuts short is never counted.
func _verify_result(ok: bool) -> String:
	_verify_run_count += 1
	if ok:
		_verify_ok_count += 1
	return str(ok)

func _step_verify() -> void:
	verify_frame += 1
	if verify_frame == 4:
		var rx := TerrainMath.river_center_x(64.0)
		var b_chk := buildings.can_place("bridge", rx, 64.0, 0.0, true)
		var bld := buildings.place_building("bridge", rx, 64.0, 0.0, {}, true)
		var ea: Array = bld["end_a"]
		var eb: Array = bld["end_b"]
		var va := Vector2(float(ea[0]), float(ea[1]))
		var vb := Vector2(float(eb[0]), float(eb[1]))
		var east_end := vb if vb.x > va.x else va
		var west_end := va if vb.x > va.x else vb
		trails.register_bridge_span(va, vb, String(bld["id"]))
		trails.add_path_segment(38.0, 96.0, east_end.x, east_end.y, "dirt", 5000)
		trails.add_path_segment(west_end.x, west_end.y, -6.0, 62.0, "dirt", 5000)
		_verify_run_start = Vector2(38.0, 96.0).lerp(east_end, 0.16)
		_verify_run_end = east_end
		buildings.place_building("trailhead", 38.0, 96.0, 0.4)
		buildings.place_building("viewpoint", -6.0, 62.0, 1.2)
		buildings.place_building("hut", 44.0, 82.0, -0.55)
		_recompute_park()

		# 1) Tree blocking still enforced (never auto-climbs trees)
		var t_obs := nature.find_sample_obstacle("tree", 2.0, terrain)
		var tx := float(t_obs["x"])
		var tz := float(t_obs["z"])
		var tr := float(t_obs["r"])
		_place_fp_at(tx + tr + 2.4, tz, Vector2(tx, tz))
		var tree_hit := ""
		for _s in range(38):
			cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
			if cam_ctrl.last_hit_kind != "":
				tree_hit = cam_ctrl.last_hit_kind
		var t_dist := Vector2(cam_ctrl.player_pos.x - tx, cam_ctrl.player_pos.z - tz).length()
		print("VERIFY_WALK_TREE dist=%.2f min_req=%.2f hit=%s state=%s ok=%s" % [t_dist, tr + 0.38, tree_hit, cam_ctrl.loco_state, _verify_result(t_dist >= tr + 0.38 and tree_hit == "tree" and cam_ctrl.loco_state == "walk")])

		# 2) Jump takeoff, airborne footing, and landing
		_place_fp_at(36.0, 92.0, Vector2(20.0, 74.0))
		var j_base_y := cam_ctrl.player_pos.y
		var j_peak := j_base_y
		var saw_air := false
		cam_ctrl.simulate_walk_step(Vector3(0.0, 0.0, -1.0), 0.05, false, true)
		for _s in range(28):
			cam_ctrl.simulate_walk_step(Vector3(0.0, 0.0, -1.0), 0.05, false, false)
			j_peak = maxf(j_peak, cam_ctrl.player_pos.y)
			if not cam_ctrl.on_ground and cam_ctrl.footing_label == "Airborne":
				saw_air = true
		var j_gain := j_peak - j_base_y
		print("VERIFY_JUMP gain=%.2f saw_air=%s landed=%s ok=%s" % [j_gain, str(saw_air), str(cam_ctrl.on_ground), _verify_result(j_gain >= 1.30 and saw_air and cam_ctrl.on_ground)])

		# 3) Automatic boulder climb & mantle (walking into rock, NO F key)
		var r_obs := nature.find_sample_obstacle("rock", 1.05, terrain)
		var rrx := float(r_obs["x"])
		var rrz := float(r_obs["z"])
		var rr := float(r_obs["r"])
		var rtop := float(r_obs["top_y"])
		_place_fp_at(rrx + rr + 1.4, rrz, Vector2(rrx, rrz))
		var rock_latched := false
		for _s in range(55):
			cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
			if cam_ctrl.loco_state == "climb":
				rock_latched = true
			elif rock_latched and cam_ctrl.loco_state == "walk":
				break
		var r_feet := cam_ctrl.player_pos.y - 1.85
		print("VERIFY_AUTO_CLIMB_ROCK latched=%s top=%.2f feet=%.2f end=%s stam=%.1f ok=%s" % [
			str(rock_latched), rtop, r_feet, cam_ctrl.loco_state, cam_ctrl.stamina,
			_verify_result(rock_latched and cam_ctrl.loco_state == "walk" and r_feet >= rtop - 0.15 and cam_ctrl.stamina == 100.0)
		])

		# 4) Automatic cliff climb (walking into Ironwall Buttress, NO F key, NO stamina drain)
		_place_fp_at(-54.0, -20.0, Vector2(-66.0, -28.0))
		var dir_cliff := Vector3(-12.0, 0.0, -8.0).normalized()
		var cliff_latched := false
		var c_start_y := cam_ctrl.player_pos.y - 1.85
		for _s in range(95):
			cam_ctrl.simulate_walk_step(dir_cliff, 0.05, false, false)
			if cam_ctrl.loco_state == "climb":
				if not cliff_latched:
					cliff_latched = true
					c_start_y = cam_ctrl.player_pos.y - 1.85
		var c_gain := (cam_ctrl.player_pos.y - 1.85) - c_start_y
		print("VERIFY_AUTO_CLIMB_CLIFF latched=%s state=%s gain=%.2f stam=%.1f stam_vis=%s ok=%s" % [
			str(cliff_latched), cam_ctrl.loco_state, c_gain, cam_ctrl.stamina, str(hud.is_stamina_visible()),
			_verify_result(cliff_latched and cam_ctrl.loco_state == "climb" and c_gain >= 5.0 and cam_ctrl.stamina == 100.0 and not hud.is_stamina_visible())
		])

		# 5) Wall-jump off cliff cleanly detaches & launches away from rock
		var pre_wj := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		var c_n := cam_ctrl.climb_normal
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, true)
		var wj_state := cam_ctrl.loco_state
		var wj_vel := cam_ctrl.vel_y
		for _s in range(4):
			cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		var post_wj := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		var push_away := (post_wj - pre_wj).dot(c_n)
		print("VERIFY_CLIMB_WALL_JUMP state=%s vy=%.2f push=%.2f ok=%s" % [
			wj_state, wj_vel, push_away,
			_verify_result(wj_state == "walk" and not cam_ctrl.on_ground and wj_vel > 4.0 and push_away > 0.6)
		])

		# 6) Fluid Automatic Swim: smooth entry, glide inertia, surface look-down, pitch auto-dive/surface, shore exit
		var w_sx := 14.0
		var w_sz := 28.0
		while terrain.get_water_depth(w_sx, w_sz) > 0.02 and w_sx < 55.0:
			w_sx += 1.0
		while terrain.get_water_depth(w_sx, w_sz) <= 0.02 and w_sx > 4.0:
			w_sx -= 0.5
		_place_fp_at(w_sx + 2.5, w_sz, Vector2(w_sx - 8.0, w_sz))
		var max_entry_jump := 0.0
		for _s in range(52):
			var prev_l := cam_ctrl.loco_state
			var prev_eye := cam_ctrl.visual_eye_y
			cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
			if prev_l == "walk" and cam_ctrl.loco_state == "swim":
				max_entry_jump = absf(cam_ctrl.visual_eye_y - prev_eye)
		var swim_wd := terrain.get_water_depth(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		var entered_swim := cam_ctrl.loco_state == "swim" and swim_wd > 1.2 and cam_ctrl.stamina == 100.0 and not hud.is_stamina_visible() and max_entry_jump < 0.25
		# Test fluid water glide when releasing W
		var pre_glide := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		for _s in range(10):
			cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		var glide_dist := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(pre_glide)
		# Surface look-down (-0.45) stays comfortably on surface without flickering underwater
		cam_ctrl.pitch = -0.45
		var surface_flicker := 0
		for _s in range(20):
			cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
			if cam_ctrl.is_underwater:
				surface_flicker += 1
		# Steep look-down (-0.75) auto-dives cleanly
		cam_ctrl.pitch = -0.75
		for _s in range(26):
			cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
		var auto_dived := cam_ctrl.is_underwater
		# Look up (0.50) surfaces smoothly
		cam_ctrl.pitch = 0.50
		for _s in range(28):
			cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
		var auto_surf := not cam_ctrl.is_underwater
		cam_ctrl.pitch = 0.0
		for _s in range(160):
			cam_ctrl.simulate_walk_step(Vector3(1.0, 0.0, 0.0), 0.05, false, false)
			if cam_ctrl.loco_state == "walk":
				break
		print("VERIFY_AUTO_SWIM swim=%s entry_dy=%.2f glide=%.2f flicker=%d dive=%s surf=%s exit=%s ok=%s" % [
			str(entered_swim), max_entry_jump, glide_dist, surface_flicker, str(auto_dived), str(auto_surf), cam_ctrl.loco_state,
			_verify_result(entered_swim and glide_dist > 0.15 and surface_flicker == 0 and auto_dived and auto_surf and cam_ctrl.loco_state == "walk")
		])

		# 7) Bridge + Dirt trail check
		var br_dir := (vb - va).normalized()
		_place_fp_at(va.x, va.y, vb)
		for _s in range(95):
			cam_ctrl.simulate_walk_step(Vector3(br_dir.x, 0.0, br_dir.y), 0.05, false, false)
			if Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(vb) < 1.2:
				break
		var end_dist := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(vb)
		var t_mid := Vector2(38.0, 96.0).lerp(east_end, 0.35)
		_place_fp_at(t_mid.x, t_mid.y, east_end)
		var tr_dir := (east_end - t_mid).normalized()
		var trail_clean := true
		for _s in range(20):
			cam_ctrl.simulate_walk_step(Vector3(tr_dir.x, 0.0, tr_dir.y), 0.05, false, false)
			if cam_ctrl.last_hit_kind != "":
				trail_clean = false
		print("VERIFY_BRIDGE_TRAIL ok=%s end_dist=%.2f footing=%s clean=%s" % [
			_verify_result(b_chk["ok"] and end_dist < 1.6 and trail_clean and cam_ctrl.footing_label == "Dirt Trail"),
			end_dist, cam_ctrl.footing_label, str(trail_clean)
		])

		# 8) Aquatic Flora & Fish Population Assertions
		var flora_ok := (
			nature.aquatic_kelp_count >= 500
			and nature.aquatic_weed_count >= 600
			and nature.aquatic_lily_count >= 180
			and nature.aquatic_flower_count >= 35
			and nature.aquatic_stone_count >= 200
			and nature.aquatic_poked_above_count == 0
		)
		print("VERIFY_AQUATIC_FLORA kelp=%d weeds=%d lilies=%d flowers=%d stones=%d poked=%d ok=%s" % [
			nature.aquatic_kelp_count, nature.aquatic_weed_count, nature.aquatic_lily_count,
			nature.aquatic_flower_count, nature.aquatic_stone_count, nature.aquatic_poked_above_count, _verify_result(flora_ok)
		])
		var f_sum := wildlife.get_fish_summary()
		var fish_ok := int(f_sum["total"]) >= 160 and int(f_sum["submerged_ok"]) == int(f_sum["total"]) and int(f_sum["dry_errors"]) == 0
		print("VERIFY_FISH total=%d trout=%d salmon=%d minnow=%d submerged=%d dry_err=%d ok=%s" % [
			int(f_sum["total"]), int(f_sum["trout"]), int(f_sum["salmon"]), int(f_sum["minnow"]),
			int(f_sum["submerged_ok"]), int(f_sum["dry_errors"]), _verify_result(fish_ok)
		])

		# 9) Follow-Drone Camera Mode & Hiker Avatar Verification
		_place_fp_at(38.0, 92.0, Vector2(0.0, 40.0), -0.04)
		cam_ctrl.set_view_mode("drone", true)
		var d_on_ok: bool = cam_ctrl.view_mode == "drone" and cam_ctrl.is_avatar_visible() and not hud.crosshair.visible
		cam_ctrl.adjust_drone_zoom(-15.0)
		var d_min := cam_ctrl.drone_dist
		cam_ctrl.adjust_drone_zoom(35.0)
		var d_max := cam_ctrl.drone_dist
		cam_ctrl.drone_dist = 4.6
		cam_ctrl._sync_immediate()
		var c_pos := cam_ctrl.camera.position
		var p_pos := cam_ctrl.player_pos
		var ch := terrain.get_terrain_height(c_pos.x, c_pos.z)
		var c_dist := Vector2(c_pos.x - p_pos.x, c_pos.z - p_pos.z).length()
		var d_geom_ok: bool = c_dist >= 2.2 and c_pos.y > (p_pos.y - 1.85) + 0.7 and c_pos.y >= ch + 0.55
		for _s in range(18):
			cam_ctrl.simulate_walk_step(Vector3(-0.7, 0.0, -0.7), 0.05, false, false)
		cam_ctrl.set_view_mode("first-person", true)
		var d_off_ok: bool = cam_ctrl.view_mode == "first-person" and not cam_ctrl.is_avatar_visible() and hud.crosshair.visible
		print("VERIFY_DRONE_MODE on=%s zmin=%.1f zmax=%.1f cdist=%.2f geom=%s off=%s ok=%s" % [
			str(d_on_ok), d_min, d_max, c_dist, str(d_geom_ok), str(d_off_ok),
			_verify_result(d_on_ok and is_equal_approx(d_min, 2.4) and is_equal_approx(d_max, 18.0) and d_geom_ok and d_off_ok)
		])

		# 10) Micro-Wildlife Verification (daytime insects, critters, zero water errors, dusk fireflies)
		atmosphere.time_of_day = 10.2
		atmosphere.set_weather("clear", true)
		var w_clear := atmosphere.get_weather_state()
		micro_fauna.update_fauna(0.016, elapsed, Vector3(9999.0, 0.0, 9999.0), w_clear, 10.2)
		var mf_day: Dictionary = micro_fauna.get_fauna_summary()
		micro_fauna.update_fauna(0.016, elapsed, Vector3(9999.0, 0.0, 9999.0), w_clear, 21.0)
		var mf_night: Dictionary = micro_fauna.get_fauna_summary()
		micro_fauna.update_fauna(0.016, elapsed, Vector3(9999.0, 0.0, 9999.0), w_clear, 10.2)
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
			int(mf_day["water_errors"]), str(mf_day["butterflies_vis"]), str(mf_night["fireflies_vis"]), _verify_result(mf_ok)
		])

		# 11) Solid Rock & Cliff Collision During Climbing (Terrain Slope + Protruding OBB Cliff + Boulder)
		var climb_max_pen := 0.0
		# Subtest A: Ironwall Buttress steep climb + lateral traverse
		_place_fp_at(-54.0, -20.0, Vector2(-66.0, -28.0))
		var solid_dir := Vector3(-12.0, 0.0, -8.0).normalized()
		for _s in range(110):
			cam_ctrl.simulate_walk_step(solid_dir, 0.05, false, false)
			climb_max_pen = maxf(climb_max_pen, nature.max_rock_penetration(Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), cam_ctrl.player_pos.y - 1.85, cam_ctrl.PLAYER_RADIUS))
		for _s in range(25):
			cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.2, 1.0)
			climb_max_pen = maxf(climb_max_pen, nature.max_rock_penetration(Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), cam_ctrl.player_pos.y - 1.85, cam_ctrl.PLAYER_RADIUS))
		for _s in range(25):
			cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.2, -1.0)
			climb_max_pen = maxf(climb_max_pen, nature.max_rock_penetration(Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), cam_ctrl.player_pos.y - 1.85, cam_ctrl.PLAYER_RADIUS))

		# Subtest B: Direct climb into protruding granite cliff wall OBB + lateral traverse
		var cw := nature.find_sample_cliff_wall(terrain)
		var obb_latched := false
		var obb_gain := 0.0
		if not cw.is_empty():
			var cwx := float(cw["cx"])
			var cwz := float(cw["cz"])
			var cwfx := float(cw["fx"])
			var cwfz := float(cw["fz"])
			var cwhz := float(cw["hz"])
			var start_p := Vector2(cwx + cwfx * (cwhz + 1.85), cwz + cwfz * (cwhz + 1.85))
			_place_fp_at(start_p.x, start_p.y, Vector2(cwx, cwz))
			var obb_push := Vector3(-cwfx, 0.0, -cwfz).normalized()
			var obb_y0 := cam_ctrl.player_pos.y - 1.85
			for _s in range(70):
				cam_ctrl.simulate_walk_step(obb_push, 0.05, false, false)
				if cam_ctrl.loco_state == "climb":
					obb_latched = true
				climb_max_pen = maxf(climb_max_pen, nature.max_rock_penetration(Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), cam_ctrl.player_pos.y - 1.85, cam_ctrl.PLAYER_RADIUS))
			for _s in range(20):
				cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.35, 0.8)
				climb_max_pen = maxf(climb_max_pen, nature.max_rock_penetration(Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), cam_ctrl.player_pos.y - 1.85, cam_ctrl.PLAYER_RADIUS))
			obb_gain = (cam_ctrl.player_pos.y - 1.85) - obb_y0

		# Subtest C: Boulder climb, lateral sidestep & mantle
		_place_fp_at(rrx + rr + 1.4, rrz, Vector2(rrx, rrz))
		for _s in range(60):
			var cside := 0.7 if (_s >= 10 and _s < 25) else 0.0
			cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false, 0.0, false, 0.0, 1.0 if cam_ctrl.loco_state == "climb" else 0.0, cside)
			climb_max_pen = maxf(climb_max_pen, nature.max_rock_penetration(Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z), cam_ctrl.player_pos.y - 1.85, cam_ctrl.PLAYER_RADIUS))
			if cam_ctrl.loco_state == "walk" and (cam_ctrl.player_pos.y - 1.85) >= rtop - 0.15:
				break
		print("VERIFY_CLIMB_SOLID_ROCKS max_pen=%.3f obb_latched=%s gain=%.2f ok=%s" % [
			climb_max_pen, str(obb_latched), obb_gain,
			_verify_result(climb_max_pen <= 0.03 and obb_latched and obb_gain >= 1.2)
		])

		# 12) Detailed PlayerAvatar Multi-Joint Rig, Frog Breaststroke & Realistic Climb Verification
		var av := cam_ctrl.avatar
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
				av.call("update_pose", 0.1, Vector3.ZERO, 0.0, "swim", false, 0.0, true, false, 0.0, 0.36 * TAU, 0.0, false, Vector2(0.0, 1.0), 0.0)
			var la: Node3D = av.get("l_arm_piv")
			var ra: Node3D = av.get("r_arm_piv")
			frog_sym_ok = absf(la.rotation.x - ra.rotation.x) < 0.06 and la.rotation.z < -0.60 and ra.rotation.z > 0.60
			# Test frog kick tuck/splay (u = 0.52)
			for _i in range(12):
				av.call("update_pose", 0.1, Vector3.ZERO, 0.0, "swim", false, 0.0, true, false, 0.0, 0.52 * TAU, 0.0, false, Vector2(0.0, 1.0), 0.0)
			var ll: Node3D = av.get("l_leg_piv")
			var rl: Node3D = av.get("r_leg_piv")
			var lk: Node3D = av.get("l_knee_piv")
			var rk: Node3D = av.get("r_knee_piv")
			frog_kick_ok = lk.rotation.x < -1.0 and rk.rotation.x < -1.0 and ll.rotation.z < -0.30 and rl.rotation.z > 0.30 and ll.rotation.y > 0.30 and rl.rotation.y < -0.30
			# Test realistic climbing posture (flexed elbow, frog-turned high knee, upward gaze)
			for _i in range(12):
				av.call("update_pose", 0.1, Vector3.ZERO, 0.0, "climb", false, 0.0, true, false, 0.0, 0.0, 1.35, false, Vector2(0.0, 1.0), 0.0, Vector2(0.0, 1.0), PI * 0.5, 0.0)
			var le: Node3D = av.get("l_elbow_piv")
			var re: Node3D = av.get("r_elbow_piv")
			var hp: Node3D = av.get("head_piv")
			climb_pose_ok = maxf(le.rotation.x, re.rotation.x) > 0.75 and minf(lk.rotation.x, rk.rotation.x) < -0.90 and ll.rotation.y > 0.15 and rl.rotation.y < -0.15 and hp.rotation.x > 0.25
		print("VERIFY_AVATAR_LOCO rig=%s frog_sym=%s frog_kick=%s climb=%s ok=%s" % [
			str(rig_ok), str(frog_sym_ok), str(frog_kick_ok), str(climb_pose_ok),
			_verify_result(rig_ok and frog_sym_ok and frog_kick_ok and climb_pose_ok)
		])

		# 13) Next-Gen GLB Model, Analytical 2-Bone IK, Slope Foot-IK, Water Ripples & SSR Verification
		var glb_ok := av != null and bool(av.get("using_glb")) and av.get("skeleton") != null and (av.get("skeleton") as Skeleton3D).get_bone_count() >= 20
		# Slope Foot-IK check on hillside (Ironwall foothills ~20-30 deg slope)
		_place_fp_at(-50.0, -16.0, Vector2(-66.0, -28.0), 0.0)
		cam_ctrl.set_view_mode("drone", true)
		for _i in range(6):
			cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
			cam_ctrl._sync_avatar(0.05, false, false)
		var slope_ik_ok := av != null and bool(av.get("slope_ik_active"))
		# 3-Points-of-Contact Climbing IK check on granite wall
		var climb_ik_holds := 0
		if not cw.is_empty():
			var ik_start := Vector2(float(cw["cx"]) + float(cw["fx"]) * (float(cw["hz"]) + 1.35), float(cw["cz"]) + float(cw["fz"]) * (float(cw["hz"]) + 1.35))
			_place_fp_at(ik_start.x, ik_start.y, Vector2(float(cw["cx"]), float(cw["cz"])))
			var ik_push := Vector3(-float(cw["fx"]), 0.0, -float(cw["fz"])).normalized()
			for _i in range(18):
				cam_ctrl.simulate_walk_step(ik_push, 0.05, false, false)
			for _i in range(6):
				cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
				cam_ctrl._sync_avatar(0.05, true, false)
			climb_ik_holds = int(av.get("climb_ik_holds_valid"))
		# Live water ripples uniform check while swimming
		_place_fp_at(w_sx - 5.0, w_sz, Vector2(w_sx - 12.0, w_sz), 0.0)
		for _i in range(10):
			cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, true, false)
		terrain.update_swimmer_water(elapsed, cam_ctrl.player_pos, cam_ctrl.swim_vel_xz, cam_ctrl.loco_state == "swim", 1.0)
		var water_rip_ok := float(terrain.water_material.get_shader_parameter("u_swimmer_active")) > 0.5
		var ssr_ok := atmosphere.env.ssr_enabled
		print("VERIFY_NEXTGEN_PHYSICS glb=%s slope_ik=%s climb_ik=%d water_rip=%s ssr=%s ok=%s" % [
			str(glb_ok), str(slope_ik_ok), climb_ik_holds, str(water_rip_ok), str(ssr_ok),
			_verify_result(glb_ok and slope_ik_ok and climb_ik_holds == 4 and water_rip_ok and ssr_ok)
		])

		# 14) Multi-Scenario 3D Climb Alignment Verification (Cliff Wall + Boulder + Steep Terrain Slope)
		var space3d := get_world_3d().direct_space_state
		var wall_d := -1.0
		var wall_ik := 0
		var wall_ok := false
		if not cw.is_empty():
			var w_start := Vector2(float(cw["cx"]) + float(cw["fx"]) * (float(cw["hz"]) + 1.35), float(cw["cz"]) + float(cw["fz"]) * (float(cw["hz"]) + 1.35))
			_place_fp_at(w_start.x, w_start.y, Vector2(float(cw["cx"]), float(cw["cz"])))
			var w_push := Vector3(-float(cw["fx"]), 0.0, -float(cw["fz"])).normalized()
			for _i in range(20):
				cam_ctrl.simulate_walk_step(w_push, 0.05, false, false)
			for _i in range(6):
				cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
				cam_ctrl._sync_avatar(0.05, true, false)
			if cam_ctrl.loco_state == "climb" and cam_ctrl.climb_has_surface:
				var wn3: Vector3 = cam_ctrl.climb_surface_normal_3d
				var w_up := (Vector3.UP - wn3 * wn3.y).normalized()
				var torso_w: Vector3 = cam_ctrl._avatar_feet_pos() + w_up * 1.12
				var wh := space3d.intersect_ray(PhysicsRayQueryParameters3D.create(torso_w + wn3 * 0.5, torso_w - wn3 * 1.4, 3))
				if not wh.is_empty():
					wall_d = (torso_w - (wh["position"] as Vector3)).dot(wn3)
				wall_ik = int(av.get("climb_ik_exact_hits"))
				wall_ok = wall_d >= 0.18 and wall_d <= 0.62 and wall_ik >= 3

		var bld_d := -1.0
		var bld_ik := 0
		var bld_ok := false
		var b_obs := nature.find_sample_obstacle("rock", 1.25, terrain)
		if b_obs.is_empty():
			b_obs = nature.find_sample_obstacle("rock", 1.05, terrain)
		if not b_obs.is_empty():
			var bx := float(b_obs["x"])
			var bz := float(b_obs["z"])
			var br := float(b_obs["r"])
			_place_fp_at(bx + br + 1.35, bz, Vector2(bx, bz))
			for _i in range(30):
				cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
				cam_ctrl._sync_avatar(0.05, true, false)
				if cam_ctrl.loco_state == "climb":
					break
			for _i in range(2):
				cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.15, 0.0)
				cam_ctrl._sync_avatar(0.05, true, false)
			if cam_ctrl.loco_state == "climb" and cam_ctrl.climb_has_surface:
				var bn3: Vector3 = cam_ctrl.climb_surface_normal_3d
				var b_up := (Vector3.UP - bn3 * bn3.y).normalized()
				var torso_b: Vector3 = cam_ctrl._avatar_feet_pos() + b_up * 0.85
				var bh := space3d.intersect_ray(PhysicsRayQueryParameters3D.create(torso_b + bn3 * 0.5, torso_b - bn3 * 1.4, 3))
				if not bh.is_empty():
					bld_d = (torso_b - (bh["position"] as Vector3)).dot(bn3)
				bld_ik = int(av.get("climb_ik_exact_hits"))
				bld_ok = bld_d >= 0.18 and bld_d <= 0.65 and bld_ik >= 3
			if not bld_ok:
				var sp_b: Dictionary = cam_ctrl._probe_climb_surface_3d(Vector3(cam_ctrl.player_pos.x, cam_ctrl.player_pos.y - 1.85, cam_ctrl.player_pos.z), cam_ctrl.climb_normal)
				print("DEBUG_BLD empty=%s state=%s surf=%s obs=%s fy=%.2f top=%.2f b_gy=%.2f sp=%s bld_d=%.2f bld_ik=%d" % [
					str(b_obs.is_empty()), cam_ctrl.loco_state, str(cam_ctrl.climb_has_surface), str(cam_ctrl.climb_is_obs),
					cam_ctrl.player_pos.y - 1.85, cam_ctrl.climb_top_y,
					terrain.get_terrain_height(float(b_obs.get("x", 0.0)), float(b_obs.get("z", 0.0))),
					str(sp_b), bld_d, bld_ik
				])

		var slp_d := -1.0
		var slp_lean := 0.0
		var slp_ok := false
		_place_fp_at(-54.0, -20.0, Vector2(-66.0, -28.0))
		var slp_dir := Vector3(-12.0, 0.0, -8.0).normalized()
		for _i in range(60):
			cam_ctrl.simulate_walk_step(slp_dir, 0.05, false, false)
			cam_ctrl._sync_avatar(0.05, true, false)
		if cam_ctrl.loco_state == "climb" and cam_ctrl.climb_has_surface:
			var sn3: Vector3 = cam_ctrl.climb_surface_normal_3d
			var up_w := (Vector3.UP - sn3 * sn3.y).normalized()
			var torso_s: Vector3 = cam_ctrl._avatar_feet_pos() + up_w * 1.12
			var sh := space3d.intersect_ray(PhysicsRayQueryParameters3D.create(torso_s + sn3 * 0.5, torso_s - sn3 * 1.2, 3))
			if not sh.is_empty():
				slp_d = (torso_s - (sh["position"] as Vector3)).dot(sn3)
			var bp: Node3D = av.get("body_pivot")
			slp_lean = bp.rotation.x
			slp_ok = slp_d >= 0.20 and slp_d <= 0.55 and slp_lean < -0.20

		print("VERIFY_CLIMB_ALIGNMENT wall_d=%.2f wall_ik=%d bld_d=%.2f bld_ik=%d slp_d=%.2f slp_lean=%.2f ok=%s" % [
			wall_d, wall_ik, bld_d, bld_ik, slp_d, slp_lean,
			_verify_result(wall_ok and bld_ok and slp_ok)
		])
		if not (wall_ok and bld_ok and slp_ok):
			print("DEBUG_CLIMB_ALIGN wall_state=%s wall_surf=%s bld_tmpl=%d cliff_tmpl=%d" % [
				cam_ctrl.loco_state, str(cam_ctrl.climb_has_surface),
				(nature._rock_col_templates.get("boulder", PackedVector3Array()) as PackedVector3Array).size(),
				(nature._rock_col_templates.get("cliff_wall", PackedVector3Array()) as PackedVector3Array).size()
			])

		# 15) Athletic Trail Running Verification (Speed Boost, Toggle, Jump Boost, FOV & Gait)
		_place_fp_at(_verify_run_start.x, _verify_run_start.y, _verify_run_end, -0.04)
		var rt_v := (_verify_run_end - _verify_run_start).normalized()
		var run_dir := Vector3(rt_v.x, 0.0, rt_v.y)
		var walk_start := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		for _i in range(18):
			cam_ctrl.simulate_walk_step(run_dir, 0.05, false, false)
		var walk_d := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(walk_start)

		_place_fp_at(_verify_run_start.x, _verify_run_start.y, _verify_run_end, -0.04)
		cam_ctrl.set_view_mode("drone", true)
		var run_start := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		var max_run_elb := 0.0
		var min_run_knee := 0.0
		var bp_run: Node3D = av.get("body_pivot")
		var le_run: Node3D = av.get("l_elbow_piv")
		var re_run: Node3D = av.get("r_elbow_piv")
		var lk_run: Node3D = av.get("l_knee_piv")
		var rk_run: Node3D = av.get("r_knee_piv")
		for _i in range(18):
			cam_ctrl.simulate_walk_step(run_dir, 0.05, true, false)
			cam_ctrl._sync_avatar(0.05, true, true)
			max_run_elb = maxf(max_run_elb, maxf(le_run.rotation.x, re_run.rotation.x))
			min_run_knee = minf(min_run_knee, minf(lk_run.rotation.x, rk_run.rotation.x))
		var run_d := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(run_start)
		var run_fov := cam_ctrl.camera.fov
		var run_lean := bp_run.rotation.x
		var run_label_ok := cam_ctrl.is_running and cam_ctrl.run_blend > 0.60 and cam_ctrl.get_footing_label().begins_with("Running")

		_place_fp_at(_verify_run_start.x, _verify_run_start.y, _verify_run_end, -0.04)
		cam_ctrl.set_run_toggle(true)
		for _i in range(10):
			cam_ctrl.simulate_walk_step(run_dir, 0.05, false, false)
		var run_toggle_ok: bool = cam_ctrl.is_running and cam_ctrl.run_blend > 0.40
		cam_ctrl.set_run_toggle(false)

		_place_fp_at(_verify_run_start.x, _verify_run_start.y, _verify_run_end, -0.04)
		for _i in range(10):
			cam_ctrl.simulate_walk_step(run_dir, 0.05, true, false)
		var rj_base := cam_ctrl.player_pos.y
		var rj_peak := rj_base
		cam_ctrl.simulate_walk_step(run_dir, 0.05, true, true)
		for _i in range(16):
			cam_ctrl.simulate_walk_step(run_dir, 0.05, true, false)
			rj_peak = maxf(rj_peak, cam_ctrl.player_pos.y)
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
			walk_d, run_d, run_fov, run_lean, min_run_knee, str(run_toggle_ok), rjump_gain, _verify_result(run_ok)
		])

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
		var atmo_ok := atmosphere.env.sdfgi_enabled and atmosphere.mist_volumes.size() >= 3
		var tb_overlaps := nature.count_tree_boulder_overlaps()
		var vis_glb_ok := visitors.using_glb
		var hiker_tex_ok := av != null and bool(av.get("using_alpine_tex"))
		var fp_hands_ok := cam_ctrl.fp_hands_rig != null
		var audio_ok := audio.river_player != null
		var realism_ok := pbr_ok and atmo_ok and tb_overlaps == 0 and vis_glb_ok and hiker_tex_ok and fp_hands_ok and audio_ok
		print("VERIFY_REALISM_UPGRADE pbr=%s atmo=%s overlaps=%d vis_glb=%s hiker_tex=%s fp_hands=%s audio=%s ok=%s" % [
			str(pbr_ok), str(atmo_ok), tb_overlaps, str(vis_glb_ok), str(hiker_tex_ok), str(fp_hands_ok), str(audio_ok), _verify_result(realism_ok)
		])

		# 17) Expanded 900m Country & 3 Explorable Caves Verification
		_place_fp_at(84.0, 51.4, Vector2(140.0, 30.0), -0.02)
		var grotto_dir := Vector3(140.0 - 84.0, 0.0, 30.0 - 51.4).normalized()
		var cave_entered := false
		var deep_dark := 0.0
		var max_roof_clr := 0.0
		var deep_feet_y := 0.0
		for _s in range(95):
			cam_ctrl.simulate_walk_step(grotto_dir, 0.05, false, false)
			if cam_ctrl.in_cave:
				cave_entered = true
				deep_dark = maxf(deep_dark, cam_ctrl.cave_darkness)
				var fy := cam_ctrl.player_pos.y - 1.85
				var rh := terrain.get_terrain_height(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
				if rh - fy > max_roof_clr:
					max_roof_clr = rh - fy
					deep_feet_y = fy
		# Jump inside cavern to verify ceiling collision works cleanly
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, true)
		for _s in range(16):
			cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		# Walk back out through Crystal Grotto entrance
		for _s in range(110):
			cam_ctrl.simulate_walk_step(-grotto_dir, 0.05, false, false)
			if not cam_ctrl.in_cave and Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z).distance_to(Vector2(84.0, 51.4)) < 4.0:
				break
		var cave_exited := not cam_ctrl.in_cave
		var cave_walk_ok := cave_entered and cave_exited and deep_dark > 0.35 and max_roof_clr > 8.0 and absf(deep_feet_y - 13.8) < 2.2

		# Echo Through-Tunnel traverse test: West entrance (62, -34) -> East exit (152, -104)
		_place_fp_at(55.0, -28.75, Vector2(152.0, -104.0), -0.02)
		var tun_dir := Vector3(152.0 - 55.0, 0.0, -104.0 + 28.75).normalized()
		var tun_in := false
		for _s in range(280):
			cam_ctrl.simulate_walk_step(tun_dir, 0.05, true, false)
			if cam_ctrl.in_cave:
				tun_in = true
			elif tun_in:
				break
		var tun_ok := tun_in and not cam_ctrl.in_cave and cam_ctrl.player_pos.x > 148.0

		var outer_water_ok := (
			terrain.get_water_depth(235.0, -225.0) > 1.0
			and terrain.get_water_depth(-155.0, 275.0) > 0.3
			and terrain.get_water_depth(TerrainMath.river_center_x(355.0) - 18.0, 355.0) > 0.4
		)
		var exp_ok := (
			TerrainMath.WORLD_SIZE >= 900.0
			and terrain.landmarks.size() >= 12
			and caves.caves.size() == 3
			and cave_walk_ok
			and tun_ok
			and outer_water_ok
			and world_features != null
			and nature.count_tree_boulder_overlaps() == 0
		)
		print("VERIFY_EXPANDED_WORLD_CAVES world=%d landmarks=%d caves=%d cave_walk=%s roof_clr=%.1f tunnel=%s outer_water=%s overlaps=%d ok=%s" % [
			int(TerrainMath.WORLD_SIZE), terrain.landmarks.size(), caves.caves.size(),
			str(cave_walk_ok), max_roof_clr, str(tun_ok), str(outer_water_ok),
			nature.count_tree_boulder_overlaps(), _verify_result(exp_ok)
		])

		# 18) Photorealism Pipeline Pack A Verification
		var pack_a_ok := (
			nature.photoreal_loaded_count >= 7
			and nature.photoreal_lod_active
			and caves.voxel_gi_count == 3
			and caves.reflection_probe_count == 3
			and atmosphere.cam_attr != null and atmosphere.cam_attr.auto_exposure_enabled
			and terrain.lake_probes.size() >= 2
			and terrain.macro_normal_texture != null
			and nature.count_tree_boulder_overlaps() == 0
		)
		print("VERIFY_PHOTOREAL_PACK_A models=%d lod=%s vgi=%d probes=%d auto_exp=%s macro_nrm=%s overlaps=%d ok=%s" % [
			nature.photoreal_loaded_count, str(nature.photoreal_lod_active),
			caves.voxel_gi_count, caves.reflection_probe_count,
			str(atmosphere.cam_attr != null and atmosphere.cam_attr.auto_exposure_enabled),
			str(terrain.macro_normal_texture != null),
			nature.count_tree_boulder_overlaps(), _verify_result(pack_a_ok)
		])

		# 19) Photorealism Pipeline Pack B Verification
		var hiker_real_ok := av != null and bool(av.get("using_realistic_hiker")) and bool(av.get("using_glb")) and bool(av.get("using_alpine_tex"))
		var pack_b_ok := (
			hiker_real_ok
			and wildlife.fish_using_glb
			and wildlife.glb_species_count >= 4
			and wildlife.glb_agent_count >= 12
			and nature.micro_scatter_models >= 3
			and nature.micro_scatter_count >= 1500
			and nature.count_tree_boulder_overlaps() == 0
		)
		print("VERIFY_PHOTOREAL_PACK_B hiker_real=%s fish_glb=%s wild_sp=%d wild_cnt=%d micro_mod=%d micro_cnt=%d overlaps=%d ok=%s" % [
			str(hiker_real_ok), str(wildlife.fish_using_glb),
			wildlife.glb_species_count, wildlife.glb_agent_count,
			nature.micro_scatter_models, nature.micro_scatter_count,
			nature.count_tree_boulder_overlaps(), _verify_result(pack_b_ok)
		])

		# 20) Photorealism Pipeline Pack C: Terrain3D GPU Clipmap + Vysoke Tatry DEM Verification
		var t3d_ok := (
			terrain.using_terrain3d
			and terrain.terrain3d_region_count >= 4
			and terrain.dem_loaded
			and terrain.dem_real_max_m > 2200.0
			and terrain.terrain3d_hole_count >= 30
			and terrain.terrain3d_asset_count >= 5
			and terrain.chunk_meshes.is_empty()
			and nature.count_tree_boulder_overlaps() == 0
		)
		print("VERIFY_TERRAIN3D_DEM t3d=%s regions=%d dem=%s max_asl=%.1f holes=%d assets=%d legacy_chunks=%d overlaps=%d ok=%s" % [
			str(terrain.using_terrain3d), terrain.terrain3d_region_count,
			str(terrain.dem_loaded), terrain.dem_real_max_m,
			terrain.terrain3d_hole_count, terrain.terrain3d_asset_count,
			terrain.chunk_meshes.size(), nature.count_tree_boulder_overlaps(), _verify_result(t3d_ok)
		])
	elif verify_frame == 5:
		# Build full pre-built Hiker World right AFTER Tests #1-#20 complete on pristine world
		_build_prebuilt_hiking_world(true)
		_recompute_park()

		# 22) Hiker-Only Mode, Pre-Built KST Trails, Wooden Signposts & Realistic NPCs Verification
		var hk_tstats := trails.get_stats()
		var bridges_cnt := buildings.get_placed().filter(func(b): return String(b.get("type", "")) == "bridge").size()
		var hud_clean := (
			hud.is_hiker_only_mode()
			and not hud.budget_lbl.visible
			and not hud.mode_btn.visible
			and not hud.blaze_btn.visible
			and not hud.arch_bar.visible
		)
		var hiker_world_ok := (
			HIKER_ONLY_MODE
			and hud_clean
			and int(hk_tstats["trail_meters"]) >= 800
			and trails.signpost_count >= 6
			and bridges_cnt >= 2
			and visitors.visitors.size() >= 6
		)
		print("VERIFY_HIKER_WORLD hiker_only=%s hud_clean=%s trail_m=%d signposts=%d bridges=%d vis=%d ok=%s" % [
			str(HIKER_ONLY_MODE), str(hud_clean), int(hk_tstats["trail_meters"]),
			trails.signpost_count, bridges_cnt, visitors.visitors.size(), _verify_result(hiker_world_ok)
		])

		# 23) Interactive Mountain Via Ferrata & Wooden Boardwalk Verification
		var fsum: Dictionary = ferrata.get_ferrata_summary()
		var f_cnt := int(fsum["ferrata_count"])
		var f_rungs := int(fsum["total_rungs"])
		var bw_cnt := int(fsum["boardwalk_count"])
		var bw_m := float(fsum["total_boardwalk_m"])
		# Test Via Ferrata clip-in + rung-by-rung ascent on Ferrata Vodopadova
		_place_fp_at(26.0, -16.0, Vector2(22.0, -28.0), 0.15)
		var f_dir := Vector3(-2.0, 0.0, -6.0).normalized()
		var f_clipped := false
		var f_y0 := cam_ctrl.player_pos.y - 1.85
		var f_ik := 0
		for _s in range(65):
			cam_ctrl.simulate_walk_step(f_dir, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
			cam_ctrl._sync_avatar(0.05, true, false)
			if cam_ctrl.loco_state == "climb" and cam_ctrl.climb_is_ferrata:
				f_clipped = true
				f_ik = maxi(f_ik, int(cam_ctrl.avatar.get("climb_ik_exact_hits")))
		var f_gain := (cam_ctrl.player_pos.y - 1.85) - f_y0
		# Test Wooden Boardwalk walking above Silverveil Waterfall lip
		_place_fp_at(4.0, -47.0, Vector2(-6.0, -46.5), 0.0)
		var bw_dir := Vector3(-10.0, 0.0, 0.5).normalized()
		var bw_walk_ok := false
		for _s in range(14):
			cam_ctrl.simulate_walk_step(bw_dir, 0.05, false, false)
		var bw_feet := cam_ctrl.player_pos.y - 1.85
		var bw_th := terrain.get_terrain_height(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
		bw_walk_ok = (cam_ctrl.current_surface == "bridge" and cam_ctrl.get_footing_label().contains("lávka") and bw_feet >= bw_th + 0.35)
		var ferrata_ok := (f_cnt >= 4 and f_rungs >= 140 and bw_cnt >= 7 and bw_m >= 180.0 and f_clipped and f_gain >= 5.0 and f_ik == 4 and bw_walk_ok)
		print("VERIFY_FERRATA_CLIMB ferratas=%d rungs=%d bws=%d bw_m=%.1f clipped=%s gain=%.2f ik=%d bw_walk=%s bw_surf=%s bw_dy=%.2f ok=%s" % [
			f_cnt, f_rungs, bw_cnt, bw_m, str(f_clipped), f_gain, f_ik, str(bw_walk_ok),
			cam_ctrl.current_surface, bw_feet - bw_th, _verify_result(ferrata_ok)
		])

		# 24) Interactive Slovak Topographic Tourist Map & Minimap Verification
		hud.setup_map(terrain, trails, ferrata, buildings, caves)
		_place_fp_at(33.2, 91.2, Vector2(14.0, 64.0), -0.02)
		hud.update_map_player(cam_ctrl.player_pos, cam_ctrl.yaw)
		var msum: Dictionary = hud.hiking_map.get_map_summary() if hud.hiking_map != null else {}
		hud.set_map_open(true)
		var m_opened := hud.is_map_open()
		hud.hiking_map.set_waypoint(Vector2(26.0, -16.0), "Ferrata Vodopádová (B/C)", "ferrata")
		var m_wp: Dictionary = hud.hiking_map.get_active_waypoint_info(cam_ctrl.player_pos)
		hud.set_map_open(false)
		var m_closed := not hud.is_map_open()
		var map_ok := (
			int(msum.get("tex_w", 0)) == 512
			and int(msum.get("tex_h", 0)) == 512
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
			_verify_result(map_ok)
		])
		if hud.hiking_map != null:
			hud.hiking_map.clear_waypoint()

		# Visual Shot 1: Granite cliff wall close-up
		atmosphere.time_of_day = 9.4
		atmosphere.set_weather("clear", true)
		var cw := nature.find_sample_cliff_wall(terrain)
		if not cw.is_empty():
			var sh_x := float(cw["cx"])
			var sh_z := float(cw["cz"])
			var sh_fx := float(cw["fx"])
			var sh_fz := float(cw["fz"])
			var sh_hz := float(cw["hz"])
			var sh_start := Vector2(sh_x + sh_fx * (sh_hz + 1.35), sh_z + sh_fz * (sh_hz + 1.35))
			_place_fp_at(sh_start.x, sh_start.y, Vector2(sh_x, sh_z))
			var sh_push := Vector3(-sh_fx, 0.0, -sh_fz).normalized()
			for _s in range(22):
				cam_ctrl.simulate_walk_step(sh_push, 0.05, false, false)
				if cam_ctrl.loco_state == "climb":
					break
			cam_ctrl.yaw = atan2(-sh_fx, -sh_fz) + 0.72
			cam_ctrl.set_view_mode("drone", true)
			cam_ctrl.drone_dist = 4.8
			cam_ctrl.drone_pitch = 0.26
			cam_ctrl.camera.fov = 46.0
			cam_ctrl._sync_immediate()
	elif verify_frame >= 6 and verify_frame <= 13:
		var cu_val := 0.45 if verify_frame <= 10 else 0.0
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, cu_val, 0.0)
		cam_ctrl._sync_immediate()
		cam_ctrl._sync_avatar(0.05, cu_val > 0.0, false)
	elif verify_frame == 14:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_climb_cliff_wall.png"))
	elif verify_frame == 16:
		# Visual Shot 2: Freestanding rounded boulder close-up (avoid tree canopy occlusion)
		var b_vis := nature.find_sample_obstacle("rock", 1.25, terrain)
		if b_vis.is_empty():
			b_vis = nature.find_sample_obstacle("rock", 1.05, terrain)
		if not b_vis.is_empty():
			var bx := float(b_vis["x"])
			var bz := float(b_vis["z"])
			var br := float(b_vis["r"])
			_place_fp_at(bx + br + 1.35, bz, Vector2(bx, bz))
			for _s in range(30):
				cam_ctrl.simulate_walk_step(Vector3(-1.0, 0.0, 0.0), 0.05, false, false)
				if cam_ctrl.loco_state == "climb":
					break
			cam_ctrl.yaw = PI * 0.5 - 0.65
			cam_ctrl.set_view_mode("drone", true)
			cam_ctrl.drone_dist = 4.2
			cam_ctrl.drone_pitch = 0.34
			cam_ctrl.camera.fov = 44.0
			cam_ctrl._sync_immediate()
	elif verify_frame >= 18 and verify_frame <= 21:
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.15, 0.0)
		cam_ctrl._sync_immediate()
		cam_ctrl._sync_avatar(0.05, true, false)
	elif verify_frame == 23:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_climb_boulder.png"))
	elif verify_frame == 25:
		# Visual Shot 3: Steep alpine terrain cliff slope close-up
		_place_fp_at(-54.0, -20.0, Vector2(-66.0, -28.0))
		var slp_dir2 := Vector3(-12.0, 0.0, -8.0).normalized()
		for _s in range(55):
			cam_ctrl.simulate_walk_step(slp_dir2, 0.05, false, false)
		cam_ctrl.yaw = atan2(-slp_dir2.x, -slp_dir2.z) + 0.85
		cam_ctrl.set_view_mode("drone", true)
		cam_ctrl.drone_dist = 4.6
		cam_ctrl.drone_pitch = 0.26
		cam_ctrl.camera.fov = 44.0
		cam_ctrl._sync_immediate()
	elif verify_frame >= 27 and verify_frame <= 34:
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
		cam_ctrl._sync_immediate()
		cam_ctrl._sync_avatar(0.05, true, false)
	elif verify_frame == 35:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_climb_terrain_slope.png"))
		cam_ctrl.camera.fov = 62.0
	elif verify_frame == 37:
		# Visual Shot 4: Follow-Drone shot mid-run stride along cleared dirt trail
		_place_fp_at(_verify_run_start.x, _verify_run_start.y, _verify_run_end, -0.04)
		cam_ctrl.set_run_toggle(true)
		hud.update_run_toggle(true)
		var st_v := (_verify_run_end - _verify_run_start).normalized()
		var shot_run_dir := Vector3(st_v.x, 0.0, st_v.y)
		for _s in range(10):
			cam_ctrl.simulate_walk_step(shot_run_dir, 0.05, true, false)
			cam_ctrl._sync_avatar(0.05, true, true)
		cam_ctrl.yaw = atan2(-shot_run_dir.x, -shot_run_dir.z) + 0.50
		cam_ctrl.set_view_mode("drone", true)
		cam_ctrl.drone_dist = 3.6
		cam_ctrl.drone_pitch = 0.20
		cam_ctrl.camera.fov = 52.0
		cam_ctrl._sync_immediate()
	elif verify_frame >= 39 and verify_frame <= 46:
		var st_v2 := (_verify_run_end - _verify_run_start).normalized()
		var shot_run_dir2 := Vector3(st_v2.x, 0.0, st_v2.y)
		cam_ctrl.simulate_walk_step(shot_run_dir2, 0.05, true, false)
		cam_ctrl._sync_immediate()
		cam_ctrl._sync_avatar(0.05, true, true)
		if verify_frame == 44 and cam_ctrl.avatar != null:
			cam_ctrl.avatar.call("trigger_run_dust", "trail")
	elif verify_frame == 47:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_running_detail.png"))
		cam_ctrl.set_run_toggle(false)
		hud.update_run_toggle(false)
		cam_ctrl.camera.fov = 62.0
		cam_ctrl.set_mode("architect")
		cam_ctrl.transitioning = false
		cam_ctrl.camera.position = Vector3(36.0, 22.0, 100.0)
		cam_ctrl.camera.look_at(Vector3(14.0, 11.0, 56.0), Vector3.UP)
	elif verify_frame >= 48 and verify_frame <= 51:
		cam_ctrl.camera.position = Vector3(36.0, 22.0, 100.0)
		cam_ctrl.camera.look_at(Vector3(14.0, 11.0, 56.0), Vector3.UP)
	elif verify_frame == 52:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_valley_vista.png"))
		cam_ctrl.camera.position = Vector3(12.0, 16.5, 4.0)
		cam_ctrl.camera.look_at(Vector3(0.0, 18.0, -34.0), Vector3.UP)
	elif verify_frame >= 53 and verify_frame <= 56:
		cam_ctrl.camera.position = Vector3(12.0, 16.5, 4.0)
		cam_ctrl.camera.look_at(Vector3(0.0, 18.0, -34.0), Vector3.UP)
	elif verify_frame == 57:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_waterfall_river.png"))
		# Showcase 1: Crystal Grotto Cave Exterior Portal Entrance
		_place_fp_at(89.5, 49.0, Vector2(106.0, 42.0), -0.02)
		cam_ctrl.set_mode("architect")
		cam_ctrl.transitioning = false
		cam_ctrl.camera.position = Vector3(78.0, 17.6, 53.5)
		cam_ctrl.camera.look_at(Vector3(96.0, 17.2, 46.5), Vector3.UP)
	elif verify_frame >= 58 and verify_frame <= 60:
		cam_ctrl.camera.position = Vector3(78.0, 17.6, 53.5)
		cam_ctrl.camera.look_at(Vector3(96.0, 17.2, 46.5), Vector3.UP)
	elif verify_frame == 61:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_cave_entrance.png"))
		# Showcase 2: Inside Crystal Grotto Cathedral Cavern
		_place_fp_at(84.0, 51.4, Vector2(140.0, 30.0), -0.02)
		var g_dir := Vector3(140.0 - 84.0, 0.0, 30.0 - 51.4).normalized()
		for _s in range(74):
			cam_ctrl.simulate_walk_step(g_dir, 0.05, false, false)
		cam_ctrl.set_view_mode("drone", true)
		cam_ctrl.drone_dist = 4.2
		cam_ctrl.drone_pitch = 0.22
		cam_ctrl.yaw = atan2(-g_dir.x, -g_dir.z) + 0.40
		cam_ctrl._sync_immediate()
	elif verify_frame >= 62 and verify_frame <= 64:
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		cam_ctrl._sync_immediate()
	elif verify_frame == 65:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_cave_interior.png"))
		# Showcase 3: Inside Frostfang Glacial Ice Cavern
		_place_fp_at(-220.0, -212.0, Vector2(-252.0, -278.0), -0.02)
		var ic_dir := Vector3(-252.0 + 220.0, 0.0, -278.0 + 212.0).normalized()
		for _s in range(86):
			cam_ctrl.simulate_walk_step(ic_dir, 0.05, false, false)
		cam_ctrl.set_view_mode("drone", true)
		cam_ctrl.drone_dist = 4.2
		cam_ctrl.drone_pitch = 0.20
		cam_ctrl.yaw = atan2(-ic_dir.x, -ic_dir.z) - 0.35
		cam_ctrl._sync_immediate()
	elif verify_frame >= 66 and verify_frame <= 68:
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		cam_ctrl._sync_immediate()
	elif verify_frame == 69:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_ice_cavern.png"))
		# Showcase 4: Skybridge Natural Stone Arch & Golden Larch Highlands
		cam_ctrl.set_mode("architect")
		cam_ctrl.transitioning = false
		cam_ctrl.camera.position = Vector3(317.8, 33.0, 99.8)
		cam_ctrl.camera.look_at(Vector3(295.0, 28.5, 72.0), Vector3.UP)
	elif verify_frame >= 70 and verify_frame <= 72:
		cam_ctrl.camera.position = Vector3(317.8, 33.0, 99.8)
		cam_ctrl.camera.look_at(Vector3(295.0, 28.5, 72.0), Vector3.UP)
	elif verify_frame == 73:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_stone_arch_highlands.png"))
		# Showcase 5: Expanded 900m Country Panorama (NE Azure Tarn + Peaks + Forests)
		cam_ctrl.camera.position = Vector3(298.0, 76.0, -142.0)
		cam_ctrl.camera.look_at(Vector3(120.0, 28.0, -210.0), Vector3.UP)
	elif verify_frame >= 74 and verify_frame <= 76:
		cam_ctrl.camera.position = Vector3(298.0, 76.0, -142.0)
		cam_ctrl.camera.look_at(Vector3(120.0, 28.0, -210.0), Vector3.UP)
	elif verify_frame == 77:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_expanded_country_vista.png"))
		# Showcase 6: Realistic Hiker Front-3/4 Close-Up on Sunlit Trail
		_place_fp_at(_verify_run_start.x, _verify_run_start.y, _verify_run_end, -0.02)
		var hk_v := (_verify_run_end - _verify_run_start).normalized()
		var hk_dir := Vector3(hk_v.x, 0.0, hk_v.y)
		for _s in range(4):
			cam_ctrl.simulate_walk_step(hk_dir, 0.05, false, false)
		cam_ctrl.set_view_mode("drone", true)
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		cam_ctrl._sync_avatar(0.05, false, false)
		cam_ctrl._sync_immediate()
	elif verify_frame >= 78 and verify_frame <= 82:
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		cam_ctrl._sync_avatar(0.05, false, false)
		cam_ctrl._sync_immediate()
		var h_feet := cam_ctrl._avatar_feet_pos()
		var h_fwd := (Vector3(_verify_run_end.x - _verify_run_start.x, 0.0, _verify_run_end.y - _verify_run_start.y)).normalized()
		var h_right := Vector3(-h_fwd.z, 0.0, h_fwd.x)
		cam_ctrl.camera.fov = 42.0
		cam_ctrl.camera.position = h_feet + h_fwd * 2.85 + h_right * 1.25 + Vector3(0.0, 1.18, 0.0)
		cam_ctrl.camera.look_at(h_feet + Vector3(0.0, 0.95, 0.0), Vector3.UP)
		if verify_frame == 82:
			get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_hiker_closeup.png"))
			cam_ctrl.camera.fov = 44.0
	elif verify_frame >= 83 and verify_frame <= 87:
		# Showcase 7: Rigged Animated GLB Wildlife Close-Up (prefer Stag / Deer, fallback Fox)
		cam_ctrl.set_mode("architect")
		cam_ctrl.transitioning = false
		var target_ag := {}
		for ag_var in wildlife.agents:
			var ag: Dictionary = ag_var
			if bool(ag.get("is_glb", false)) and String(ag.get("species", "")) == "deer":
				target_ag = ag
				if String(ag.get("variant", "")) == "stag":
					break
		if target_ag.is_empty():
			for ag_var in wildlife.agents:
				var ag: Dictionary = ag_var
				if bool(ag.get("is_glb", false)) and String(ag.get("species", "")) != "eagle":
					target_ag = ag
					break
		if not target_ag.is_empty():
			var a_root := target_ag["root"] as Node3D
			var a_fwd := a_root.global_basis.z.normalized()
			var a_right := a_root.global_basis.x.normalized()
			var a_pos := a_root.global_position
			cam_ctrl.camera.fov = 42.0
			cam_ctrl.camera.position = a_pos + a_fwd * 4.2 + a_right * 2.8 + Vector3(0.0, 1.65, 0.0)
			cam_ctrl.camera.look_at(a_pos + Vector3(0.0, 0.95, 0.0), Vector3.UP)
		if verify_frame == 87:
			get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_wildlife_closeup.png"))
	elif verify_frame >= 88 and verify_frame <= 92:
		# Showcase 8: Near-Field Ground Micro-Scatter & Shallow Bank Fish
		cam_ctrl.set_mode("architect")
		cam_ctrl.transitioning = false
		var gy_m := terrain.get_terrain_height(-22.0, 34.0)
		cam_ctrl.camera.fov = 52.0
		cam_ctrl.camera.position = Vector3(-22.0, gy_m + 1.20, 34.0)
		cam_ctrl.camera.look_at(Vector3(-12.0, gy_m - 0.15, 22.0), Vector3.UP)
		if verify_frame == 92:
			get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_ground_microscatter.png"))
	elif verify_frame >= 93 and verify_frame <= 97:
		# Showcase 9: Terrain3D 2048m GPU Clipmap + Vysoke Tatry Real DEM Skyline Panorama
		cam_ctrl.set_mode("architect")
		cam_ctrl.transitioning = false
		cam_ctrl.camera.fov = 58.0
		cam_ctrl.camera.position = Vector3(55.0, 108.0, 295.0)
		cam_ctrl.camera.look_at(Vector3(-30.0, 56.0, -320.0), Vector3.UP)
		if verify_frame == 93:
			terrain.snap_clipmap()
		if verify_frame == 97:
			get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_tatry_dem_panorama.png"))
	elif verify_frame >= 98 and verify_frame <= 102:
		# Showcase 10: Crystal Grotto Native Terrain3D Cave Portal Hole
		cam_ctrl.set_mode("architect")
		cam_ctrl.transitioning = false
		cam_ctrl.camera.fov = 54.0
		cam_ctrl.camera.position = Vector3(77.0, 17.8, 53.8)
		cam_ctrl.camera.look_at(Vector3(96.0, 17.0, 46.5), Vector3.UP)
		if verify_frame == 98:
			terrain.snap_clipmap()
		if verify_frame == 102:
			get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_terrain3d_cave_hole.png"))
			# Showcase 11: Opening Hiker Mode Trailhead Vista (Signpost, Arch, Hut, Bridge & HUD)
			_place_fp_at(33.2, 91.2, Vector2(14.0, 64.0), -0.02)
			cam_ctrl.set_view_mode("drone", true)
			cam_ctrl.drone_dist = 4.6
			cam_ctrl.drone_pitch = 0.24
			cam_ctrl.camera.fov = 58.0
			cam_ctrl._sync_avatar(0.05, false, false)
			cam_ctrl._sync_immediate()
	elif verify_frame >= 103 and verify_frame <= 106:
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false)
		cam_ctrl._sync_avatar(0.05, false, false)
		cam_ctrl._sync_immediate()
	elif verify_frame == 107:
		get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_hiker_trailhead.png"))
		# Showcase 12: Active Via Ferrata Climb on Ironwall Granite Buttress (rungs, cable, Y-lanyard)
		_place_fp_at(-46.0, -6.0, Vector2(-58.0, -14.0), 0.12)
		var fc_dir := Vector3(-12.0, 0.0, -8.0).normalized()
		for _s in range(60):
			cam_ctrl.simulate_walk_step(fc_dir, 0.05, false, false, 0.0, false, 0.0, 1.0, 0.0)
			cam_ctrl._sync_avatar(0.05, true, false)
		cam_ctrl.set_view_mode("drone", true)
		cam_ctrl.camera.fov = 52.0
		cam_ctrl._sync_immediate()
	elif verify_frame >= 108 and verify_frame <= 112:
		cam_ctrl.simulate_walk_step(Vector3.ZERO, 0.05, false, false, 0.0, false, 0.0, 0.25, 0.0)
		cam_ctrl._sync_avatar(0.05, true, false)
		var fp := cam_ctrl._avatar_feet_pos()
		var fn := cam_ctrl.climb_surface_normal_3d.normalized()
		var fside := Vector3(-fn.z, 0.0, fn.x).normalized()
		cam_ctrl.camera.position = fp + fn * 3.1 + fside * 2.1 + Vector3(0.0, 1.65, 0.0)
		cam_ctrl.camera.look_at(fp + Vector3(0.0, 1.05, 0.0), Vector3.UP)
		if verify_frame == 112:
			get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_ferrata_climb.png"))
	elif verify_frame >= 113 and verify_frame <= 117:
		# Showcase 13: Wooden Mountain Boardwalk above Silverveil Waterfall Lip & Upper Tarn
		cam_ctrl.set_mode("architect")
		cam_ctrl.transitioning = false
		cam_ctrl.camera.fov = 58.0
		var bwy := terrain.get_terrain_height(10.0, -48.0)
		cam_ctrl.camera.position = Vector3(22.5, bwy + 6.5, -36.5)
		cam_ctrl.camera.look_at(Vector3(4.0, bwy + 1.2, -47.5), Vector3.UP)
		if verify_frame == 117:
			get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_mountain_boardwalk.png"))
			# Showcase 14: Full Interactive Slovak Topographic Tourist Map with Active Waypoint
			_place_fp_at(33.2, 91.2, Vector2(14.0, 64.0), -0.02)
			hud.update_map_player(cam_ctrl.player_pos, cam_ctrl.yaw)
			hud.set_map_open(true)
			hud.hiking_map._sync_viewport_layout()
			hud.hiking_map.view_center = Vector2(20.0, -35.0)
			hud.hiking_map.view_zoom = 1.45
			hud.hiking_map.set_waypoint(Vector2(26.0, -16.0), "Ferrata Vodopádová (B/C)", "ferrata")
	elif verify_frame >= 118 and verify_frame <= 122:
		if verify_frame == 122:
			var all_ok := _verify_ok_count == VERIFY_TEST_COUNT and _verify_run_count == VERIFY_TEST_COUNT
			print("VERIFY_SUMMARY passed=%d run=%d expected=%d ok=%s" % [_verify_ok_count, _verify_run_count, VERIFY_TEST_COUNT, str(all_ok)])
			get_tree().quit(0 if all_ok else 1)
			get_viewport().get_texture().get_image().save_png(verify_dir.path_join("shot_tourist_map.png"))
			hud.set_map_open(false)
