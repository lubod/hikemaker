extends Node3D

const HUT_YARD := Vector2(18.0, 16.0) # where a hike from a hut begins, seen from the hut
const SAVE_PATH := "user://ahoypeaks_save.json"
const HIKER_SAVE_PATH := "user://ahoypeaks_hiker_progress.json"
const HIKER_ONLY_MODE := true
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
var lifts: LiftSystem = null # only on maps that have them
var streams: RealStreams # maps with gorges
var rivers: RealStreams
var gorge_ways: GorgeWays
var _oneway_last := Vector2.ZERO
var _oneway_wrong := 0.0
var _oneway_quiet := 0.0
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
var _verify_routes_wait := 0
var _shot_verifier: RefCounted = null
var _cli_map := "tatry"
var _cli_spawn := ""
var _cli_quality := ""
var _cli_fps_cap: int = 0
var _cli_perf_log: bool = false
var _cli_perf_exit: int = 0
var _perf_log_count: int = 0
var _perf_log_accum: float = 0.0
var _last_screen_sz := Vector2i.ZERO
var _screen_sync_accum := 0.0

func _is_verify_run() -> bool:
	return verify_dir != "" or verify_routes_path != "" or verify_velicka_dir != ""

func _active_hiker_save_path() -> String:
	return ("user://ahoypeaks_%s_progress.json" % _cli_map) if _cli_map != "wilderness" else HIKER_SAVE_PATH

## Settings and progress from the time when the game had another name; Godot names the folder by the game.
func _adopt_old_data() -> void:
	var is_data := func(file: String) -> bool: return file.get_extension() in ["cfg", "json"]
	if Array(DirAccess.get_files_at("user://")).any(is_data):
		return # already played under the new name
	for name_before: String in ["HikeAhead 3D", "HikeMaker 3D"]: # the newest one first
		var old := OS.get_user_data_dir().get_base_dir().path_join(name_before)
		var files := Array(DirAccess.get_files_at(old)).filter(is_data) if DirAccess.dir_exists_absolute(old) else []
		for file: String in files:
			DirAccess.copy_absolute(old.path_join(file), "user://" + file.replace("hikemaker_", "ahoypeaks_").replace("hikeahead_", "ahoypeaks_"))
		if not files.is_empty():
			return

func _ready() -> void:
	_adopt_old_data()
	get_viewport().physics_object_picking = false
	_parse_cli_args()
	if MapCatalog.chosen_map != "":
		_cli_map = MapCatalog.chosen_map
		_cli_spawn = MapCatalog.chosen_start
	elif not _is_verify_run() and not OS.get_cmdline_user_args().has("--map"):
		var last := MapCatalog.last_map()
		if TerrainSystem.has_map(last):
			_cli_map = last
	if not _is_verify_run():
		MapCatalog.remember(_cli_map)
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
		atmosphere.configure_for_map(_cli_map, terrain.real_map_data.has("walkways"), wf_p, tarn_p)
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
	cam_ctrl.flight_changed.connect(func(on: bool): hud.update_flight(on))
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
	hud.pace_toggle_requested.connect(_toggle_pace)
	# The tests cross the maps with the quick pace, the steps themselves are tested at the real one
	cam_ctrl.quick_pace = not OS.get_cmdline_user_args().has("--real-pace") if _is_verify_run() else bool(MapCatalog.setting("hiker", "quick_pace", false))
	hud.update_pace(cam_ctrl.quick_pace)
	hud.drone_toggle_requested.connect(_toggle_drone_cam)
	hud.flight_toggle_requested.connect(_toggle_flight)
	hud.day0_toggle_requested.connect(_toggle_day0)
	hud.wildlife_overlay_requested.connect(func(): wildlife.set_overlay_visible(not wildlife.is_overlay_visible()))
	hud.slope_overlay_requested.connect(_toggle_slope)
	hud.time_changed.connect(func(h: float): atmosphere.time_of_day = h)
	hud.weather_cycle_requested.connect(_cycle_weather)
	hud.map_toggle_requested.connect(_toggle_map)
	hud.minimap_toggle_requested.connect(_toggle_minimap)
	hud.instruments_toggle_requested.connect(_toggle_instruments)
	hud.labels_toggle_requested.connect(_toggle_labels)
	hud.set_instruments_visible(_is_verify_run() or bool(MapCatalog.setting("display", "instruments", true)))
	hud.set_labels_visible(not _is_verify_run() and bool(MapCatalog.setting("display", "labels", false)))
	hud.teleport_requested.connect(_on_teleport_requested)
	hud.map_change_requested.connect(_change_map)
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
				if m == "tatry_full":
					m = "tatry"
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
		elif ke_mm.keycode == KEY_I:
			_toggle_instruments()
			get_viewport().set_input_as_handled()
			return
		elif ke_mm.keycode == KEY_L:
			_toggle_labels()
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
		elif ke.keycode == KEY_T and cam_ctrl.mode == "first-person":
			_toggle_flight()
			get_viewport().set_input_as_handled()
		elif ke.keycode in [KEY_ENTER, KEY_KP_ENTER] and cam_ctrl.flight.active:
			_land_here()
			get_viewport().set_input_as_handled()
		elif ke.keycode == KEY_B and cam_ctrl.mode == "first-person" and not HIKER_ONLY_MODE:
			_toggle_blaze()
		elif ke.keycode == KEY_R and cam_ctrl.mode == "first-person":
			_toggle_run()
			get_viewport().set_input_as_handled()
		elif ke.keycode == KEY_X and cam_ctrl.mode == "first-person":
			_toggle_pace()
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

# Between the speed of real people and the quick crossing of a large map
func _toggle_pace() -> void:
	cam_ctrl.quick_pace = not cam_ctrl.quick_pace
	hud.update_pace(cam_ctrl.quick_pace)
	if not _is_verify_run():
		MapCatalog.save_setting("hiker", "quick_pace", cam_ctrl.quick_pace)
	if cam_ctrl.quick_pace:
		hud.push_toast("Rýchly presun", "Chôdza asi 30 km/h, beh asi 55 km/h • X vráti skutočné tempo", "discovery")
	else:
		hud.push_toast("Skutočné tempo", "Chôdza asi 6 km/h, beh asi 17 km/h • X zapne rýchly presun", "discovery")

# The drone flies up, or comes back to the hiker, who has not moved
func _toggle_flight() -> void:
	if cam_ctrl.flight.active:
		cam_ctrl.end_flight()
		_load_around(cam_ctrl.player_pos)
		return
	var why_not := cam_ctrl.start_flight()
	if why_not != "":
		hud.push_toast("Dron", why_not, "warning")
	elif cam_ctrl.flight.active:
		hud.push_toast("Dron letí", "WASD let • Space / C hore a dole • Shift rýchlo • koliesko mení rýchlosť • Enter pristáť tu • T späť k turistovi", "discovery")

# The hiker goes on from the place under the drone
func _land_here() -> void:
	var from := Vector2(cam_ctrl.flight.pos.x, cam_ctrl.flight.pos.z)
	var at := _find_landing(from)
	if at == Vector2.INF:
		hud.push_toast("Tu sa pristáť nedá", "Pod dronom je voda alebo príliš strmý svah.", "warning")
		return
	var ahead := at + Vector2(-sin(cam_ctrl.yaw), -cos(cam_ctrl.yaw)) * 50.0
	_place_fp_at(at.x, at.y, ahead, 0.0)
	hud.push_toast("Pristátie", "Nachádzate sa vo výške %d m n.m." % int(round(cam_ctrl.get_feet_elevation())), "discovery")

# The nearest dry place where one can stand
func _find_landing(from: Vector2) -> Vector2:
	for r in [0.0, 3.0, 6.0, 10.0, 15.0, 22.0, 30.0, 40.0]:
		for k in range(1 if r == 0.0 else 12):
			var p: Vector2 = from + Vector2.from_angle(TAU * k / 12.0) * r
			p = p.clamp(-terrain.play_limit, terrain.play_limit)
			if terrain.is_water_at(p.x, p.y) or terrain.get_terrain_slope_deg(p.x, p.y) > 30.0:
				continue
			var y := terrain.get_terrain_height(p.x, p.y)
			p = buildings.resolve_player_movement(p, y, 1.0)["pos"]
			return nature.resolve_player_movement(p, y, 0.6)["pos"]
	return Vector2.INF

func _toggle_drone_cam() -> void:
	if cam_ctrl.mode != "first-person" or cam_ctrl.flight.active:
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
	hud.update_map_player(cam_ctrl.view_pos(), cam_ctrl.yaw)

func _toggle_minimap() -> void:
	hud.toggle_minimap()
	hud.update_map_player(cam_ctrl.view_pos(), cam_ctrl.yaw)

func _toggle_instruments() -> void:
	hud.set_instruments_visible(not hud.instruments.visible)
	if not _is_verify_run():
		MapCatalog.save_setting("display", "instruments", hud.instruments.visible)

func _toggle_labels() -> void:
	hud.set_labels_visible(not hud.place_labels.visible)
	if not _is_verify_run():
		MapCatalog.save_setting("display", "labels", hud.place_labels.visible)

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
	if _cli_map == "tatry" and not FileAccess.file_exists(spath):
		spath = "user://ahoypeaks_tatry_full_progress.json" # the smaller map that this one replaced; its places have the same ids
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

	# Marked trails, their surface and markers, signposts beside them
	var raw_trails: Array = data.get("trails", [])
	var signposts: Array = []
	for sp_var in data.get("signposts", []):
		var sp: Dictionary = (sp_var as Dictionary).duplicate()
		var dry := _find_dry_pos(float(sp["x"]), float(sp["z"]))
		sp["x"] = dry.x
		sp["z"] = dry.y
		signposts.append(sp)
	var water: Array = data.get("streams", [])
	if not water.is_empty():
		streams = RealStreams.new()
		add_child(streams)
		streams.setup_water(terrain, water, false)
		rivers = RealStreams.new()
		add_child(rivers)
		rivers.setup_water(terrain, water, true)
		nature.real.streams = streams.index
	trails.add_real_network(raw_trails, signposts, streams.index if streams != null else null)
	nature.real.trails = trails.real_trails
	terrain.paint_real_trails(trails.real_trails.painted_lines())

	# Real buildings: Sliezsky dom, Slovak alpine chatas, & trailhead arches
	for bld_var in data.get("buildings", []):
		var bld: Dictionary = bld_var
		var bt := String(bld.get("type", ""))
		var bx := float(bld.get("x", 0.0))
		var bz := float(bld.get("z", 0.0))
		var byaw := float(bld.get("yaw", 0.0))
		if bt == "sliezsky_dom":
			buildings.place_sliezsky_dom(bx, bz, byaw)
			nature.clear_nature_in_radius(bx, bz, 24.0, "building")
		elif bt == "chata":
			buildings.place_alpine_chata(bx, bz, byaw, String(bld.get("name", "Chata")), int(bld.get("elev", 1800)), String(bld.get("style", "chata")))
			nature.clear_nature_in_radius(bx, bz, 15.0, "building")
			nature.clear_nature_in_radius(bx + HUT_YARD.x, bz + HUT_YARD.y, 10.0, "building")
		elif bt == "trailhead":
			buildings.place_building("trailhead", bx, bz, byaw)
		elif bt == "transmitter":
			buildings.place_transmitter(bx, bz, byaw, float(bld["height"]))
			nature.clear_nature_in_radius(bx, bz, 18.0, "building")

	if data.has("lifts"):
		lifts = LiftSystem.new()
		add_child(lifts)
		lifts.setup(terrain, trails.real_trails)
		for lift in data["lifts"]:
			lifts.add_lift(lift, nature.real)

	# Real iron chains (via ferrata); in the gorges ladders, iron steps and footbridges
	var gorges := data.has("walkways")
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
			}.merged({"straight": true, "sign": false, "view": 420.0} if gorges else {}))
	if gorges:
		gorge_ways = GorgeWays.new()
		add_child(gorge_ways)
		gorge_ways.setup_ways(terrain, ferrata, data["walkways"], data["handlines"])

	nature.end_batch_edit()
	terrain.end_batch_edit()
	print("REAL_WORLD map=%s trails=%d nodes=%d edges=%d ferratas=%d tarns=%d signposts=%d landmarks=%d" % [
		_cli_map, raw_trails.size(), trails.nodes.size(), trails.edges.size(),
		ferrata.ferratas.size(), terrain.real_tarns.size(), trails.signpost_count, terrain.landmarks.size()
	])

func _update_around(p: Vector3) -> void:
	for part: CellStreamer in [trails.real_trails, streams, rivers, gorge_ways]:
		if part != null:
			part.update(p)
	if streams != null and audio.river_player != null:
		# The nearest running water can be heard
		var at := Vector2(p.x, p.z)
		var near := streams.index.closest(at, 45.0)
		if near.is_empty():
			near = rivers.index.closest(at, 70.0)
		var q: Vector2 = near.get("point", Vector2(at.x, at.y + 5000.0))
		audio.water_pos = Vector3(q.x, terrain.get_terrain_height(q.x, q.y) + 0.5 if not near.is_empty() else p.y, q.y)

# The gorges are walked only upwards; whoever goes back is told so, but not stopped
func _check_oneway(dt: float) -> void:
	_oneway_quiet = maxf(0.0, _oneway_quiet - dt)
	var at := Vector2(cam_ctrl.player_pos.x, cam_ctrl.player_pos.z)
	var step := at - _oneway_last
	_oneway_last = at
	if _oneway_quiet > 0.0 or step.length() < 0.004 or step.length() > 2.0:
		return
	_oneway_wrong = _oneway_wrong + dt if trails.real_trails.is_against_oneway(at, step) else 0.0
	if _oneway_wrong > 1.5:
		_oneway_wrong = 0.0
		_oneway_quiet = 45.0
		hud.push_toast("Jednosmerná trasa", "Touto roklinou sa smie ísť len opačným smerom.", "warning")

func _spawn_at_real_landmark(lm_id: String) -> void:
	for lm in terrain.landmarks:
		if String(lm["id"]) == lm_id:
			var p: Vector3 = lm["pos"]
			var lk: Vector2 = lm.get("look_at", Vector2(p.x, p.z - 120.0))
			var arrive := _landmark_arrival_pos(p)
			_place_fp_at(arrive.x, arrive.y, lk, 0.04)
			return
	if not terrain.landmarks.is_empty():
		var lm0: Dictionary = terrain.landmarks[0]
		var p0: Vector3 = lm0["pos"]
		_place_fp_at(p0.x, p0.z, lm0.get("look_at", Vector2(p0.x, p0.z - 120.0)), 0.04)

func _landmark_arrival_pos(p: Vector3) -> Vector2:
	# Keep player cleanly outside hotel / chata walls, and on the shore of a tarn
	for b_var in terrain.real_map_data.get("buildings", []):
		var b: Dictionary = b_var
		if String(b["type"]) != "trailhead" and Vector2(float(b["x"]) - p.x, float(b["z"]) - p.z).length() < 18.0:
			return trails.real_trails.closest_point(_find_dry_pos(float(b["x"]) + HUT_YARD.x, float(b["z"]) + HUT_YARD.y), 25.0)
	# The sign of a trailhead or a saddle often stands among the trees, begin on the trail beside it
	for lm in terrain.landmarks:
		if lm["category"] in ["start", "pass"] and Vector2(lm["pos"].x - p.x, lm["pos"].z - p.z).length() < 1.0:
			return trails.real_trails.closest_point(Vector2(p.x, p.z), 25.0)
	return _find_dry_pos(p.x, p.z)

# Loads another map, or this one again from another place
func _change_map(map_id: String, start_id: String) -> void:
	if map_id == _cli_map and map_id != "wilderness":
		_spawn_at_real_landmark(start_id)
		hud.set_map_open(false)
		return
	if HIKER_ONLY_MODE:
		_save_hiker_progress()
	MapCatalog.chosen_map = map_id
	MapCatalog.chosen_start = start_id
	hud.set_map_open(false)
	hud.show_loading("%s\n\nNačítavam mapu…" % MapCatalog.get_map(map_id).get("name", map_id))
	for i in range(3):
		await get_tree().process_frame
	get_tree().reload_current_scene()

func _on_teleport_requested(pos: Vector2, label: String) -> void:
	var tx := pos.x
	var tz := pos.y
	if _cli_map != "wilderness":
		for lm in terrain.landmarks:
			var lp: Vector3 = lm["pos"]
			if Vector2(lp.x, lp.z).distance_to(pos) < 8.0:
				var arrive := _landmark_arrival_pos(lp)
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
	if _cli_map == "wilderness": # the asphalt trails of a real map bring no neon smog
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
		var d := Vector2(cam_ctrl.view_pos().x - p.x, cam_ctrl.view_pos().z - p.z).length()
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
	atmosphere.rise_above_haze(step_dt, cam_ctrl.flight.above_ground() if cam_ctrl.flight.active else 0.0)
	atmosphere.update_atmosphere(step_dt, vegas_i)
	atmosphere.sync_camera(cam_ctrl.camera, cam_ctrl.in_cave, cam_ctrl.get_camera_underwater())
	var w_state := atmosphere.get_weather_state()
	var night := atmosphere.is_night()

	terrain.update_weather(elapsed, w_state)
	if trails.real_trails != null:
		var seen_from := cam_ctrl.view_pos()
		_update_around(seen_from)
		if not cam_ctrl.flight.active:
			_check_oneway(step_dt)
		nature.real.update(seen_from)
		nature.set_camera_behind(cam_ctrl.view_mode == "drone" or cam_ctrl.flight.active)
		terrain.update_lake_probes(seen_from)
	if lifts != null:
		lifts.update(elapsed, cam_ctrl.view_pos())
	var u_swim := fposmod(cam_ctrl.swim_phase, TAU) / TAU
	var kick_pulse := exp(-pow((u_swim - 0.65) / 0.14, 2.0))
	terrain.update_swimmer_water(elapsed, cam_ctrl.player_pos, cam_ctrl.swim_vel_xz, cam_ctrl.loco_state == "swim", kick_pulse)
	nature.update_weather(elapsed, w_state, cam_ctrl._avatar_feet_pos())
	wildlife.update_animals(step_dt, elapsed, placed, cam_ctrl.player_pos)
	micro_fauna.update_fauna(step_dt, elapsed, cam_ctrl.player_pos, w_state, atmosphere.time_of_day)
	trails.update_atmosphere(night)
	trails.update_weather_ribbons(w_state)
	buildings.update_buildings(step_dt, elapsed, night)
	visitors.update_visitors(step_dt, elapsed, trails, placed, night, cam_ctrl.player_pos)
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

	hud.update_view(step_dt, cam_ctrl._avatar_feet_pos(), cam_ctrl.camera, cam_ctrl.in_cave or cam_ctrl.get_camera_underwater() or cam_ctrl.mode != "first-person", cam_ctrl.flight, cam_ctrl.loco_state == "walk" and not cam_ctrl.on_ground)
	hud_accum += step_dt
	if hud_accum >= 0.16:
		hud_accum = 0.0
		var at := cam_ctrl.view_pos()
		hud.update_map_player(at, cam_ctrl.yaw, cam_ctrl.in_cave)
		var r_info := trails.get_nearest_route_info(at.x, at.z)
		hud.update_tick(
			cam_ctrl.get_heading_cardinal(),
			int(round(at.y + terrain.elevation_offset_m if cam_ctrl.flight.active else cam_ctrl.get_feet_elevation())),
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

	if _is_verify_run():
		_step_verification()

func _step_verification() -> void:
	if verify_routes_path != "" and verify_dir == "" and verify_velicka_dir == "":
		_verify_routes_wait += 1
		if _verify_routes_wait == 4:
			var rv = _new_verifier("res://tools/route_verifier.gd")
			if rv != null:
				get_tree().quit(0 if bool(rv.run_all(self, verify_routes_path)) else 1)
		return
	if _shot_verifier == null:
		_shot_verifier = _new_verifier("res://tools/shot_verifier.gd", [self])
	if _shot_verifier == null:
		return
	if verify_dir != "":
		_shot_verifier.step_suite()
	else:
		_shot_verifier.step_real_map()

# Test code is loaded only for --verify-* runs
func _new_verifier(path: String, args: Array = []) -> RefCounted:
	var script := load(path) as GDScript
	if script == null or not script.can_instantiate():
		push_error("Failed to load %s" % path)
		get_tree().quit(2)
		return null
	return script.callv("new", args)

func _place_fp_at(px: float, pz: float, look_target: Vector2, p_pitch: float = -0.04) -> void:
	cam_ctrl.end_flight()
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
	_load_around(cam_ctrl.player_pos)

# After a jump to another place: everything near is there before the next frame
func _load_around(p: Vector3) -> void:
	if trails.real_trails == null:
		return
	trails.real_trails.load_now(p, 200.0)
	for part: CellStreamer in [streams, gorge_ways]:
		if part != null:
			part.load_now(p, 200.0)
	nature.real.load_now(p, verify_routes_path == "")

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
