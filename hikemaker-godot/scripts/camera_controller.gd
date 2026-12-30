class_name CameraController
extends Node3D

signal mode_changed(mode: String)
signal view_mode_changed(view_mode: String)
signal pointer_lock_changed(locked: bool)
signal footstep_triggered(surface: String)
signal swim_stroke_triggered(underwater: bool)
signal water_splash_triggered(entering: bool)
signal climb_grip_triggered(mantle: bool)
signal jump_triggered(kind: String)
signal flight_changed(on: bool)

const PLAYER_RADIUS := 0.44
const CLIMB_MASK := 3
const CLIMB_BODY_OFFSET := 0.27
const PlayerAvatarScript := preload("res://scripts/player_avatar.gd")
const FerrataSystemScript := preload("res://scripts/ferrata_system.gd")

var camera: Camera3D
var mode := "first-person"
var view_mode := "first-person" # "first-person" or "drone"
var avatar: Node3D = null
var avatar_yaw := 0.22
var player_pos := Vector3(24.0, 14.0, 114.0)
var visual_eye_y := 14.0
var yaw := 0.14
var pitch := 0.04
var vel_y := 0.0
var on_ground := true
# m/s on firm ground: as people do it, and with the quick pace, which crosses a large map in a reasonable time
const WALK: Array[float] = [1.5, 8.0]
const RUN: Array[float] = [4.2, 14.2]
const SWIM: Array[float] = [1.0, 3.8]
const SWIM_FAST: Array[float] = [1.5, 5.6]
const CLIMB: Array[float] = [0.6, 2.8]
const CLIMB_FAST: Array[float] = [0.9, 4.1]
const CLIMB_RHYTHM: Array[float] = [2.6, 4.8] # radians per second
const CLIMB_RHYTHM_FAST: Array[float] = [3.6, 6.8]
const LADDER: Array[float] = [0.7, 3.0]
const LADDER_FAST: Array[float] = [1.0, 4.4]
var quick_pace := false
var gait := Gait.new()
var current_surface := "forest"
var footing_label := "Meadow"
var blocked_msg := ""
var blocked_timer := 0.0
var last_hit_kind := ""

var loco_state := "walk" # "walk", "swim", "climb"
var stamina := 100.0
var is_underwater := false
var climb_normal := Vector2(0.0, 1.0)
var climb_is_obs := false
var climb_obs_col := {}
var climb_top_y := -9999.0
var swim_phase := 0.0
var climb_phase := 0.0
var stroke_accum := 0.0
var climb_accum := 0.0
var climb_cooldown := 0.0
var coyote_timer := 0.0
var jump_buffer := 0.0
var land_dip := 0.0
var air_push_vel := Vector2.ZERO
var _prev_jump_held := false
var swim_vel_xz := Vector2.ZERO
var swim_vel_y := 0.0
var swim_idle_t := 0.0
var _last_stroke_idx := 0
var _last_climb_input := Vector2.ZERO
var _climb_wall_slope_rad := PI * 0.5
var _mantle_timer := 0.0
var climb_surface_point := Vector3.ZERO
var climb_surface_normal_3d := Vector3(0.0, 0.0, 1.0)
var climb_has_surface := false
var _climb_visual_feet := Vector3.ZERO
var _climb_air_m := 0.0 # climbed since the rock was last in reach
var climb_is_ferrata := false
var ferrata_id := ""
var ferrata_s := 0.0
var ferrata_name := ""
var ferrata_grade := ""
var ferrata_forward := 1.0
var ferrata_ik_data := {}
var walk_vel_xz := Vector2.ZERO
var _turn_bank := 0.0
var _last_env_wetness := 0.0

# Follow-Drone state
var drone_dist := 4.6
var drone_pitch := 0.24
var drone_pos := Vector3.ZERO
var drone_look := Vector3.ZERO
var drone_roll := 0.0
var drone_hover_t := 0.0
var _prev_drone_yaw := 0.22
var _last_move_vec := Vector3.ZERO
var flight := FlyingDrone.new() # free flight, the hiker waits
var _look_before_flight := Vector2.ZERO
var _last_sprinting := false
var run_toggle := false
var is_running := false
var run_blend := 0.0
var _fov_boost := 0.0
var look_target_world := Vector3.INF
var fp_hands_rig: Node3D = null
var _fp_l_arm: Node3D = null
var _fp_r_arm: Node3D = null

# Architect orbit state
var orbit_target := Vector3(0.0, 14.0, 18.0)
var orbit_yaw := 0.24
var orbit_pitch := 0.64
var orbit_dist := 115.0

# Smooth transition state
var transitioning := false
var trans_t := 0.0
var trans_start_xform := Transform3D.IDENTITY
var trans_end_xform := Transform3D.IDENTITY

var dragging_look := false
var dragging_orbit := false
var terrain_ref: TerrainSystem
var buildings_ref: BuildingSystem = null
var nature_ref: NatureSystem = null
var caves_ref: CaveSystem = null
var world_features_ref: WorldFeaturesSystem = null
var ferrata_ref: FerrataSystem = null
var trails_ref: TrailSystem = null
var in_cave := false
var current_cave_id := ""
var current_cave_name := ""
var cave_darkness := 0.0
var headlamp: SpotLight3D = null
var cave_fill_light: OmniLight3D = null

func _ready() -> void:
	camera = Camera3D.new()
	camera.fov = 62.0
	camera.far = 3600.0
	camera.near = 0.2
	add_child(camera)

	headlamp = SpotLight3D.new()
	headlamp.light_color = Color(1.0, 0.96, 0.88)
	headlamp.spot_range = 38.0
	headlamp.spot_angle = 46.0
	headlamp.spot_attenuation = 0.85
	headlamp.light_energy = 0.0
	camera.add_child(headlamp)

	cave_fill_light = OmniLight3D.new()
	cave_fill_light.light_color = Color(0.86, 0.92, 1.0)
	cave_fill_light.omni_range = 12.0
	cave_fill_light.light_energy = 0.0
	camera.add_child(cave_fill_light)

	avatar = PlayerAvatarScript.new()
	avatar.set("gait", gait)
	avatar.visible = false
	add_child(avatar)
	_build_fp_hands_rig()

func _build_fp_hands_rig() -> void:
	fp_hands_rig = Node3D.new()
	fp_hands_rig.visible = false
	camera.add_child(fp_hands_rig)

	var sleeve_mat := StandardMaterial3D.new()
	sleeve_mat.albedo_color = Color(0.56, 0.22, 0.11)
	sleeve_mat.roughness = 0.86
	var cuff_mat := StandardMaterial3D.new()
	cuff_mat.albedo_color = Color(0.18, 0.20, 0.23)
	cuff_mat.roughness = 0.84
	var glove_mat := StandardMaterial3D.new()
	glove_mat.albedo_color = Color(0.14, 0.14, 0.16)
	glove_mat.roughness = 0.78

	var sleeve_m := CapsuleMesh.new()
	sleeve_m.radius = 0.042
	sleeve_m.height = 0.34
	var cuff_m := CylinderMesh.new()
	cuff_m.top_radius = 0.040
	cuff_m.bottom_radius = 0.042
	cuff_m.height = 0.045
	var palm_m := BoxMesh.new()
	palm_m.size = Vector3(0.068, 0.032, 0.095)
	var thumb_m := CapsuleMesh.new()
	thumb_m.radius = 0.013
	thumb_m.height = 0.052

	for side in [-1.0, 1.0]:
		var arm_piv := Node3D.new()
		arm_piv.position = Vector3(side * 0.25, -0.22, -0.44)
		fp_hands_rig.add_child(arm_piv)

		var sl := MeshInstance3D.new()
		sl.mesh = sleeve_m
		sl.material_override = sleeve_mat
		sl.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		sl.position = Vector3(0.0, 0.0, 0.18)
		sl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arm_piv.add_child(sl)

		var cf := MeshInstance3D.new()
		cf.mesh = cuff_m
		cf.material_override = cuff_mat
		cf.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		cf.position = Vector3(0.0, 0.0, 0.02)
		cf.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arm_piv.add_child(cf)

		var plm := MeshInstance3D.new()
		plm.mesh = palm_m
		plm.material_override = glove_mat
		plm.position = Vector3(0.0, 0.0, -0.055)
		plm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arm_piv.add_child(plm)

		var thm := MeshInstance3D.new()
		thm.mesh = thumb_m
		thm.material_override = glove_mat
		thm.rotation = Vector3(PI * 0.5, -side * 0.45, 0.0)
		thm.position = Vector3(-side * 0.038, 0.008, -0.042)
		thm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arm_piv.add_child(thm)

		if side < 0.0:
			_fp_l_arm = arm_piv
		else:
			_fp_r_arm = arm_piv

func _update_fp_hands(dt: float, moving: bool) -> void:
	if fp_hands_rig == null or _fp_l_arm == null or _fp_r_arm == null:
		return
	var show_fp := (mode == "first-person" and view_mode == "first-person" and not flight.active and (loco_state == "climb" or loco_state == "swim"))
	fp_hands_rig.visible = show_fp
	if not show_fp:
		return
	var sm := minf(1.0, dt * 14.0)
	if loco_state == "climb":
		var cy := sin(climb_phase) * 0.13 if moving else 0.02
		var cz := cos(climb_phase) * 0.05 if moving else 0.0
		_fp_l_arm.position = _fp_l_arm.position.lerp(Vector3(-0.25, -0.14 + cy, -0.45 - cz), sm)
		_fp_r_arm.position = _fp_r_arm.position.lerp(Vector3(0.25, -0.14 - cy, -0.45 + cz), sm)
		_fp_l_arm.rotation = _fp_l_arm.rotation.lerp(Vector3(0.55 + cy * 0.9, -0.10, 0.14), sm)
		_fp_r_arm.rotation = _fp_r_arm.rotation.lerp(Vector3(0.55 - cy * 0.9, 0.10, -0.14), sm)
	elif loco_state == "swim":
		var u := fposmod(swim_phase, TAU) / TAU
		var spread := sin(clampf(u, 0.0, 0.65) / 0.65 * PI) if moving else (0.5 + 0.3 * sin(swim_idle_t * 2.0))
		var sx := lerpf(0.14, 0.40, spread)
		var sz := lerpf(-0.58, -0.36, spread)
		_fp_l_arm.position = _fp_l_arm.position.lerp(Vector3(-sx, -0.22, sz), sm)
		_fp_r_arm.position = _fp_r_arm.position.lerp(Vector3(sx, -0.22, sz), sm)
		_fp_l_arm.rotation = _fp_l_arm.rotation.lerp(Vector3(-0.18, 0.35 * spread, 0.18), sm)
		_fp_r_arm.rotation = _fp_r_arm.rotation.lerp(Vector3(-0.18, -0.35 * spread, -0.18), sm)

func set_ferrata_ref(f: FerrataSystem) -> void:
	ferrata_ref = f

func set_trails_ref(t: TrailSystem) -> void:
	trails_ref = t

func _clear_climb_state() -> void:
	climb_is_ferrata = false
	ferrata_id = ""
	ferrata_s = 0.0
	ferrata_ik_data = {}
	climb_has_surface = false
	climb_is_obs = false
	climb_obs_col = {}

func clear_input_drags() -> void:
	dragging_look = false
	dragging_orbit = false

func _play_limit() -> Vector2:
	return terrain_ref.play_limit if terrain_ref != null else Vector2.ONE * TerrainMath.PLAY_LIMIT

# Where the scene is seen from: the drone when it flies, otherwise the hiker
func view_pos() -> Vector3:
	return flight.pos if flight.active else player_pos

func get_feet_elevation() -> float:
	return _avatar_feet_pos().y + (terrain_ref.elevation_offset_m if terrain_ref != null else 0.0)

func _safe_look_at(cam_node: Node3D, target: Vector3) -> void:
	var diff := target - cam_node.position
	if diff.length_squared() < 1e-6:
		return
	var dir := diff.normalized()
	var up := Vector3.RIGHT if absf(dir.y) > 0.98 else Vector3.UP
	cam_node.look_at(target, up)

func _safe_looking_at_basis(from_p: Vector3, to_p: Vector3) -> Basis:
	var diff := to_p - from_p
	if diff.length_squared() < 1e-6:
		return Basis.IDENTITY
	var dir := diff.normalized()
	var up := Vector3.RIGHT if absf(dir.y) > 0.98 else Vector3.UP
	return Basis.looking_at(dir, up)

func _get_combined_deck_y(x: float, z: float) -> float:
	var d := buildings_ref.get_walkable_height(x, z) if buildings_ref != null else -9999.0
	if ferrata_ref != null:
		d = maxf(d, ferrata_ref.get_walkable_height(x, z))
	if world_features_ref != null:
		d = maxf(d, world_features_ref.get_walkable_height(x, z))
	return d

func _resolve_boardwalks(p2: Vector2, fy: float) -> Dictionary:
	if ferrata_ref == null:
		return {"pos": p2, "hit_kind": ""}
	return ferrata_ref.resolve_player_movement(p2, fy, PLAYER_RADIUS)

func _try_clip_ferrata(push_dir_2d: Vector2, max_dist: float = 2.35) -> bool:
	if ferrata_ref == null or climb_cooldown > 0.0:
		return false
	var feet_3d := Vector3(player_pos.x, player_pos.y - 1.85, player_pos.z)
	var fh: Dictionary = ferrata_ref.find_ferrata_near(feet_3d, push_dir_2d, max_dist)
	if not bool(fh.get("ok", false)):
		return false
	var fid := String(fh["id"])
	var fs := clampf(float(fh["s"]), 0.15, maxf(0.15, float(fh["total_len"]) - 1.65))
	var sp: Dictionary = ferrata_ref.sample_ferrata_at(fid, fs, climb_phase)
	if not bool(sp.get("ok", false)):
		return false
	loco_state = "climb"
	gait.reset()
	climb_is_ferrata = true
	climb_is_obs = false
	climb_obs_col = {}
	climb_top_y = -9999.0
	ferrata_id = fid
	ferrata_s = fs
	# Forward on a ladder of a trail means the way the hiker was walking, so from its top down
	ferrata_forward = -1.0 if bool(ferrata_ref.is_plain(fid)) and float(fh["s"]) > float(fh["total_len"]) * 0.5 else 1.0
	ferrata_name = String(sp["name"])
	ferrata_grade = String(sp["grade"])
	is_underwater = false
	on_ground = false
	vel_y = 0.0
	air_push_vel = Vector2.ZERO
	_climb_air_m = 0.0
	var fn: Vector3 = sp["normal"]
	climb_surface_point = sp["pos"]
	climb_surface_normal_3d = fn
	climb_has_surface = true
	var n2 := Vector2(fn.x, fn.z)
	climb_normal = Vector2(0.0, 1.0) if n2.length_squared() < 0.001 else n2.normalized()
	_climb_wall_slope_rad = acos(clampf(fn.y, -0.2, 0.99))
	_climb_visual_feet = (sp["pos"] as Vector3) + fn * CLIMB_BODY_OFFSET
	player_pos = Vector3(_climb_visual_feet.x, _climb_visual_feet.y + 1.85, _climb_visual_feet.z)
	visual_eye_y = player_pos.y
	ferrata_ik_data = {
		"active": true,
		"l_hand": sp["l_hand"],
		"r_hand": sp["r_hand"],
		"l_foot": sp["l_foot"],
		"r_foot": sp["r_foot"],
		"cable_pos": sp["cable_pos"]
	}
	climb_accum = 0.0
	current_surface = "rock"
	footing_label = ferrata_ref.climb_label(ferrata_id)
	climb_grip_triggered.emit(true)
	return true

func setup(terrain: TerrainSystem, buildings: BuildingSystem = null, nature: NatureSystem = null, caves: CaveSystem = null, world_features: WorldFeaturesSystem = null) -> void:
	terrain_ref = terrain
	buildings_ref = buildings
	nature_ref = nature
	caves_ref = caves
	world_features_ref = world_features
	if camera != null and terrain_ref != null and terrain_ref.is_real_tatry_map():
		camera.far = TerrainSystem.HORIZON_VIEW if terrain_ref.horizon_material != null else 9500.0
	if avatar != null:
		avatar.call("setup_world", terrain_ref, nature_ref)
	reset_player_spawn()

func reset_player_spawn() -> void:
	var sy := terrain_ref.get_terrain_height(28.0, 108.0)
	player_pos = Vector3(28.0, sy + 1.85, 108.0)
	visual_eye_y = player_pos.y
	yaw = 0.22
	pitch = 0.02
	avatar_yaw = yaw
	view_mode = "first-person"
	vel_y = 0.0
	on_ground = true
	blocked_msg = ""
	blocked_timer = 0.0
	last_hit_kind = ""
	loco_state = "walk"
	stamina = 100.0
	is_underwater = false
	climb_cooldown = 0.0
	swim_phase = 0.0
	climb_phase = 0.0
	stroke_accum = 0.0
	climb_accum = 0.0
	coyote_timer = 0.0
	jump_buffer = 0.0
	land_dip = 0.0
	air_push_vel = Vector2.ZERO
	_prev_jump_held = false
	swim_vel_xz = Vector2.ZERO
	swim_vel_y = 0.0
	swim_idle_t = 0.0
	_last_stroke_idx = 0
	_last_climb_input = Vector2.ZERO
	_climb_wall_slope_rad = PI * 0.5
	_mantle_timer = 0.0
	climb_surface_point = Vector3.ZERO
	climb_surface_normal_3d = Vector3(0.0, 0.0, 1.0)
	climb_has_surface = false
	_climb_visual_feet = Vector3.ZERO
	_clear_climb_state()
	in_cave = false
	current_cave_id = ""
	current_cave_name = ""
	cave_darkness = 0.0
	_climb_air_m = 0.0
	climb_is_ferrata = false
	ferrata_id = ""
	ferrata_s = 0.0
	ferrata_name = ""
	ferrata_grade = ""
	ferrata_ik_data = {}
	walk_vel_xz = Vector2.ZERO
	_turn_bank = 0.0
	run_toggle = false
	is_running = false
	run_blend = 0.0
	_fov_boost = 0.0
	in_cave = false
	current_cave_name = ""
	cave_darkness = 0.0
	if headlamp != null:
		headlamp.light_energy = 0.0
	if cave_fill_light != null:
		cave_fill_light.light_energy = 0.0
	if camera != null:
		camera.fov = 62.0
	drone_dist = 4.6
	drone_pitch = 0.24
	drone_roll = 0.0
	drone_hover_t = 0.0
	_prev_drone_yaw = yaw
	_last_move_vec = Vector3.ZERO
	_last_sprinting = false
	orbit_target = Vector3(4.0, 11.0, 18.0)
	orbit_yaw = 0.24
	orbit_pitch = 0.64
	orbit_dist = 115.0
	if avatar != null:
		avatar.visible = false
	_sync_immediate()
	view_mode_changed.emit(view_mode)

func _avatar_feet_pos() -> Vector3:
	if loco_state == "swim":
		var wy := terrain_ref.get_water_surface_y(player_pos.x, player_pos.z)
		var swim_y := (player_pos.y - 0.24) if is_underwater else ((wy - 0.30) if swim_vel_xz.length() > 0.45 else (wy - 0.60))
		return Vector3(player_pos.x, swim_y, player_pos.z)
	if loco_state == "climb" and climb_has_surface:
		return _climb_visual_feet
	return Vector3(player_pos.x, visual_eye_y - 1.85, player_pos.z)

func is_avatar_visible() -> bool:
	return avatar != null and avatar.visible

func _sync_avatar(dt: float, moving: bool, sprinting: bool, immediate: bool = false) -> void:
	if avatar == null or terrain_ref == null:
		return
	avatar.visible = (mode == "architect" or view_mode == "drone" or flight.active)
	_update_fp_hands(dt, moving)
	if not avatar.visible and not immediate:
		avatar.position = _avatar_feet_pos()
		gait.feet_home = true
		return
	var vis_wall_n := climb_normal
	if loco_state == "climb" and climb_has_surface:
		var sn2 := Vector2(climb_surface_normal_3d.x, climb_surface_normal_3d.z)
		if sn2.length() > 0.25:
			vis_wall_n = sn2.normalized()
	var fwd_x := -sin(avatar_yaw)
	var fwd_z := -cos(avatar_yaw)
	var hf := terrain_ref.get_terrain_height(player_pos.x + fwd_x * 0.9, player_pos.z + fwd_z * 0.9)
	var hb := terrain_ref.get_terrain_height(player_pos.x - fwd_x * 0.9, player_pos.z - fwd_z * 0.9)
	var slope_grade := clampf(atan2(hf - hb, 1.8), -0.55, 0.55)
	var on_struct := (not in_cave) and (_get_combined_deck_y(player_pos.x, player_pos.z) > -9000.0)
	avatar.call(
		"update_pose",
		dt,
		_avatar_feet_pos(),
		avatar_yaw,
		loco_state,
		on_ground,
		vel_y,
		moving,
		swim_phase,
		climb_phase,
		is_underwater,
		vis_wall_n,
		swim_idle_t,
		_last_climb_input,
		_climb_wall_slope_rad,
		_mantle_timer,
		_last_env_wetness,
		_turn_bank,
		climb_surface_normal_3d,
		slope_grade,
		look_target_world,
		climb_surface_point,
		ferrata_ik_data if (loco_state == "climb" and climb_is_ferrata) else {},
		on_struct,
		in_cave,
		immediate
	)

func _compute_drone_target(focus: Vector3) -> Dictionary:
	var eff_dist := minf(drone_dist, 3.2) if in_cave else (drone_dist + run_blend * 0.55)
	var horiz_d := cos(drone_pitch) * eff_dist
	var vert_d := sin(drone_pitch) * (minf(drone_dist, 3.2) if in_cave else drone_dist)
	var raw_xz := Vector2(sin(yaw), cos(yaw))
	if loco_state == "climb":
		var nd := raw_xz.dot(climb_normal)
		if nd < 0.25:
			raw_xz = (raw_xz - climb_normal * minf(0.0, nd) + climb_normal * 0.55).normalized()
	var shoulder_t := clampf((6.2 - eff_dist) / 3.8, 0.0, 1.0)
	var shoulder_off := Vector3(cos(yaw), 0.0, -sin(yaw)) * (0.30 * shoulder_t)
	var raw_offset := Vector3(raw_xz.x * horiz_d, vert_d, raw_xz.y * horiz_d) + shoulder_off

	if in_cave and caves_ref != null:
		var pos := focus + raw_offset
		var cres := caves_ref.resolve_player_movement(Vector2(pos.x, pos.z), pos.y - 0.5, 0.45, current_cave_id)
		if bool(cres["inside"]):
			pos.x = (cres["pos"] as Vector2).x
			pos.z = (cres["pos"] as Vector2).y
			pos.y = clampf(pos.y, float(cres["floor_y"]) + 0.85, maxf(float(cres["floor_y"]) + 0.86, float(cres["ceil_y"]) - 0.45))
			return {"pos": pos, "look": focus + Vector3(0.0, 0.14, 0.0)}

	var eff_t := 1.0
	for frac in [0.25, 0.45, 0.65, 0.82, 1.0]:
		var t := float(frac)
		var p := focus + raw_offset * t
		var th := terrain_ref.get_terrain_height(p.x, p.z) + 0.65
		if p.y < th:
			var sl := terrain_ref.get_terrain_slope_deg(p.x, p.z)
			if sl > 40.0 and p.y < th + 0.5:
				eff_t = minf(eff_t, maxf(0.32, t - 0.14))

	var pos := focus + raw_offset * eff_t
	if nature_ref != null:
		var dn := nature_ref.resolve_player_movement(Vector2(pos.x, pos.z), pos.y - 0.6, 0.55)
		pos.x = (dn["pos"] as Vector2).x
		pos.z = (dn["pos"] as Vector2).y
	var ground_clr := terrain_ref.get_terrain_height(pos.x, pos.z) + 0.65
	if pos.y < ground_clr:
		pos.y = ground_clr

	if terrain_ref.is_water_at(pos.x, pos.z):
		var wy := terrain_ref.get_water_surface_y(pos.x, pos.z)
		if is_underwater and drone_dist < 10.0:
			var min_wy := terrain_ref.get_terrain_height(pos.x, pos.z) + 0.65
			var max_wy := maxf(min_wy, wy - 0.25)
			pos.y = clampf(pos.y, min_wy, max_wy)
		else:
			pos.y = maxf(pos.y, wy + 0.95)

	return {"pos": pos, "look": focus + shoulder_off * 0.7 + Vector3(0.0, 0.20, 0.0)}

func _snap_drone_immediate() -> void:
	if terrain_ref == null:
		return
	var focus := Vector3(player_pos.x, visual_eye_y - 0.28, player_pos.z)
	var tgt := _compute_drone_target(focus)
	drone_pos = tgt["pos"]
	drone_look = tgt["look"]
	drone_roll = 0.0
	_prev_drone_yaw = yaw

func set_view_mode(next_view: String, immediate: bool = false) -> void:
	if next_view != "first-person" and next_view != "drone":
		return
	if view_mode == next_view:
		if immediate:
			_sync_immediate()
		return
	view_mode = next_view
	if mode == "first-person":
		if view_mode == "drone":
			_snap_drone_immediate()
		if immediate:
			transitioning = false
			_sync_immediate()
		else:
			trans_start_xform = camera.global_transform
			if view_mode == "drone":
				var b := _safe_looking_at_basis(drone_pos, drone_look)
				trans_end_xform = Transform3D(b, drone_pos)
			else:
				var b := Basis.from_euler(Vector3(pitch, yaw, 0.0))
				trans_end_xform = Transform3D(b, player_pos)
			trans_t = 0.0
			transitioning = true
	_sync_avatar(0.016, false, false, true)
	view_mode_changed.emit(view_mode)

func toggle_view_mode() -> String:
	var nxt := "drone" if view_mode == "first-person" else "first-person"
	set_view_mode(nxt, false)
	return nxt

# Returns why the drone cannot take off, empty when it flies
func start_flight() -> String:
	if flight.active or mode != "first-person" or terrain_ref == null:
		return ""
	if in_cave:
		return "V jaskyni dron nevzlietne, najprv vyjdi von."
	if is_underwater:
		return "Pod vodou dron nevzlietne, najprv sa vynor."
	_look_before_flight = Vector2(yaw, pitch)
	is_running = false
	var back := Vector3(sin(yaw), 0.0, cos(yaw))
	trans_start_xform = camera.global_transform
	# Behind the hiker, in a narrow gorge closer or straight above
	for away in [5.0, 3.0, 1.5, 0.0]:
		flight.start(terrain_ref, buildings_ref, nature_ref, _play_limit(), player_pos + back * away + Vector3.UP * 4.0)
		if flight.pos.y < player_pos.y + 5.0:
			break
	trans_end_xform = _flight_xform()
	trans_t = 0.0
	transitioning = true
	_sync_avatar(0.016, false, false, true)
	flight_changed.emit(true)
	return ""

# Back to the hiker, who has not moved
func end_flight() -> void:
	if not flight.active:
		return
	flight.active = false
	yaw = _look_before_flight.x
	pitch = _look_before_flight.y
	transitioning = false
	_sync_immediate()
	flight_changed.emit(false)

func _flight_xform() -> Transform3D:
	return Transform3D(Basis.from_euler(Vector3(flight.pitch, yaw, -flight.roll)), flight.pos)

func _look_in_flight(turn: float, up: float) -> void:
	yaw += turn
	flight.pitch = clampf(flight.pitch + up, -1.5, 1.2)

func _update_flight(dt: float) -> void:
	_look_in_flight(
		(float(_key_held(KEY_Q) or _key_held(KEY_LEFT)) - float(_key_held(KEY_E) or _key_held(KEY_RIGHT))) * dt * 1.6,
		(float(_key_held(KEY_PAGEUP) or _key_held(KEY_UP)) - float(_key_held(KEY_PAGEDOWN) or _key_held(KEY_DOWN))) * dt * 1.0
	)
	var ahead := float(_key_held(KEY_W)) - float(_key_held(KEY_S))
	var side := float(_key_held(KEY_D)) - float(_key_held(KEY_A))
	var up := float(_key_held(KEY_SPACE)) - float(_key_held(KEY_C)) # without Ctrl, Ctrl+W closes the tab of a remote player
	flight.step(dt, Vector3(cos(yaw) * side - sin(yaw) * ahead, up, -sin(yaw) * side - cos(yaw) * ahead), _key_held(KEY_SHIFT) or run_toggle, yaw)
	camera.global_transform = _flight_xform()
	# Whoever sent the drone up in the middle of a jump still lands
	if loco_state == "walk" and not on_ground:
		simulate_walk_step(Vector3.ZERO, dt, false, false)
	elif loco_state == "walk":
		gait.advance(dt, 0.0) # and in the middle of a step brings the foot down
	_update_run_fov(dt, false)
	_sync_avatar(dt, false, false)

func adjust_drone_zoom(delta: float) -> void:
	drone_dist = clampf(drone_dist + delta, 2.4, 18.0)

func get_camera_underwater() -> bool:
	if mode != "first-person" or terrain_ref == null or flight.active:
		return false
	if view_mode == "first-person":
		return is_underwater
	return terrain_ref.is_water_at(camera.position.x, camera.position.z) and camera.position.y < terrain_ref.get_water_surface_y(camera.position.x, camera.position.z) - 0.06

func _sync_immediate() -> void:
	visual_eye_y = player_pos.y
	if flight.active:
		camera.global_transform = _flight_xform()
	elif mode == "first-person":
		if view_mode == "drone":
			_snap_drone_immediate()
			camera.position = drone_pos
			_safe_look_at(camera, drone_look)
		else:
			camera.position = player_pos
			camera.rotation = Vector3(pitch, yaw, 0.0)
	else:
		camera.position = _compute_orbit_pos()
		_safe_look_at(camera, orbit_target)
	_sync_avatar(0.016, _last_move_vec.length_squared() > 0.0001, _last_sprinting, true)

func _compute_orbit_pos() -> Vector3:
	var horiz := cos(orbit_pitch) * orbit_dist
	var vert := sin(orbit_pitch) * orbit_dist
	var x := orbit_target.x + sin(orbit_yaw) * horiz
	var z := orbit_target.z + cos(orbit_yaw) * horiz
	var y := maxf(orbit_target.y + vert, terrain_ref.get_terrain_height(x, z) + 6.0)
	return Vector3(x, y, z)

func set_mode(next: String) -> void:
	if mode == next:
		return
	end_flight()
	clear_input_drags()
	mode = next
	if next == "architect":
		if loco_state == "climb":
			loco_state = "walk"
		_clear_climb_state()
		is_underwater = false
		is_running = false
		run_blend = 0.0
		_fov_boost = 0.0
		if headlamp != null:
			headlamp.light_energy = 0.0
		if cave_fill_light != null:
			cave_fill_light.light_energy = 0.0
		if camera != null:
			camera.fov = 62.0
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			pointer_lock_changed.emit(false)
		var look_dir := Vector3(-sin(yaw), 0.0, -cos(yaw))
		orbit_target = Vector3(
			clampf(player_pos.x + look_dir.x * 34.0, -_play_limit().x + 20.0, _play_limit().x - 20.0),
			terrain_ref.get_terrain_height(player_pos.x, player_pos.z) + 5.0,
			clampf(player_pos.z + look_dir.z * 34.0, -_play_limit().y + 20.0, _play_limit().y - 20.0)
		)
		orbit_yaw = yaw
		orbit_pitch = 0.62
		orbit_dist = 105.0

	trans_start_xform = camera.global_transform
	if next == "first-person":
		if not in_cave:
			# Keep player safely clear of newly placed structures or obstacles
			var p2 := Vector2(player_pos.x, player_pos.z)
			var feet_y := player_pos.y - 1.85
			if nature_ref != null:
				p2 = (nature_ref.resolve_player_movement(p2, feet_y, PLAYER_RADIUS))["pos"]
			if buildings_ref != null:
				p2 = (buildings_ref.resolve_player_movement(p2, feet_y, PLAYER_RADIUS))["pos"]
			player_pos.x = p2.x
			player_pos.z = p2.y
			var deck_y := _get_combined_deck_y(player_pos.x, player_pos.z)
			var w_floor := (terrain_ref.get_water_surface_y(player_pos.x, player_pos.z) - 0.62) if terrain_ref.is_water_at(player_pos.x, player_pos.z) else -9999.0
			var gy := maxf(maxf(terrain_ref.get_terrain_height(player_pos.x, player_pos.z), deck_y), w_floor)
			player_pos.y = maxf(player_pos.y, gy + 1.85)
		visual_eye_y = player_pos.y
		if view_mode == "drone":
			_snap_drone_immediate()
			var eb := _safe_looking_at_basis(drone_pos, drone_look)
			trans_end_xform = Transform3D(eb, drone_pos)
		else:
			var b := Basis.from_euler(Vector3(pitch, yaw, 0.0))
			trans_end_xform = Transform3D(b, player_pos)
	else:
		var ep := _compute_orbit_pos()
		var eb := _safe_looking_at_basis(ep, orbit_target)
		trans_end_xform = Transform3D(eb, ep)
	_sync_avatar(0.016, false, false, true)
	trans_t = 0.0
	transitioning = true
	mode_changed.emit(mode)

func handle_unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mode == "first-person":
			if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
				if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
					Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
					pointer_lock_changed.emit(true)
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				dragging_look = mb.pressed
			elif flight.active and mb.pressed:
				if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
					flight.change_speed(1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1)
			elif view_mode == "drone" and mb.pressed:
				if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
					adjust_drone_zoom(-0.9)
				elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
					adjust_drone_zoom(0.9)
		else:
			if mb.button_index == MOUSE_BUTTON_RIGHT or mb.button_index == MOUSE_BUTTON_MIDDLE:
				dragging_orbit = mb.pressed
			elif not Input.is_key_pressed(KEY_SHIFT):
				if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
					orbit_dist = clampf(orbit_dist - 14.0, 26.0, 760.0)
				elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
					orbit_dist = clampf(orbit_dist + 14.0, 26.0, 760.0)

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if flight.active:
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or dragging_look:
				var rate := 0.0024 if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else 0.004
				_look_in_flight(-mm.relative.x * rate, -mm.relative.y * rate)
		elif mode == "first-person":
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				yaw -= mm.relative.x * 0.0024
				if view_mode == "drone":
					drone_pitch = clampf(drone_pitch + mm.relative.y * 0.0024, 0.06, 1.15)
				else:
					pitch = clampf(pitch - mm.relative.y * 0.0022, -1.28, 1.28)
			elif dragging_look:
				yaw -= mm.relative.x * 0.004
				if view_mode == "drone":
					drone_pitch = clampf(drone_pitch + mm.relative.y * 0.004, 0.06, 1.15)
				else:
					pitch = clampf(pitch - mm.relative.y * 0.004, -1.28, 1.28)
		elif dragging_orbit:
			orbit_yaw -= mm.relative.x * 0.0055
			orbit_pitch = clampf(orbit_pitch + mm.relative.y * 0.0045, 0.22, 1.38)

	elif event is InputEventKey and event.pressed:
		var ke := event as InputEventKey
		if ke.keycode == KEY_ESCAPE and mode == "first-person" and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			pointer_lock_changed.emit(false)

func raycast_terrain(screen_pos: Vector2) -> Variant:
	if terrain_ref == null or camera == null:
		return null
	var origin := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * 2400.0, 1)
	var hit := space.intersect_ray(q)
	var water_hit: Variant = null
	if absf(dir.y) > 0.001:
		for wy_cand in [TerrainMath.UPPER_TARN_Y, TerrainMath.AZURE_TARN_Y, TerrainMath.FROST_POND_Y, TerrainMath.HOTSPRING_Y, TerrainMath.WATER_Y]:
			var t_w := (float(wy_cand) - origin.y) / dir.y
			if t_w > 0.5 and t_w < 2400.0:
				var wp := origin + dir * t_w
				if terrain_ref.is_water_at(wp.x, wp.z) and absf(terrain_ref.get_water_surface_y(wp.x, wp.z) - float(wy_cand)) < 0.5:
					if water_hit == null or wp.distance_squared_to(origin) < (water_hit as Vector3).distance_squared_to(origin):
						water_hit = wp
	if hit.is_empty():
		return water_hit
	var hp: Vector3 = hit["position"]
	if water_hit != null and (water_hit as Vector3).distance_squared_to(origin) < hp.distance_squared_to(origin):
		return water_hit
	return hp

func get_heading_cardinal() -> String:
	var deg := fmod(fmod(rad_to_deg(-yaw), 360.0) + 360.0, 360.0)
	var dirs := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	return dirs[int(round(deg / 45.0)) % 8]

func _pace(by: Array[float]) -> float:
	return by[1 if quick_pace else 0]

func toggle_run() -> bool:
	run_toggle = not run_toggle
	return run_toggle

func set_run_toggle(on: bool) -> void:
	run_toggle = on

func _update_run_fov(dt: float, running_now: bool) -> void:
	run_blend = lerpf(run_blend, 1.0 if running_now else 0.0, minf(1.0, dt * (7.5 if running_now else 9.0)))
	if camera != null:
		var new_boost := run_blend * (8.0 if quick_pace else 4.0)
		camera.fov += (new_boost - _fov_boost)
		_fov_boost = new_boost

func reset_motion_state() -> void:
	vel_y = 0.0
	on_ground = true
	blocked_msg = ""
	blocked_timer = 0.0
	last_hit_kind = ""
	gait.reset()
	loco_state = "walk"
	stamina = 100.0
	is_underwater = false
	climb_cooldown = 0.0
	swim_phase = 0.0
	climb_phase = 0.0
	stroke_accum = 0.0
	climb_accum = 0.0
	coyote_timer = 0.0
	jump_buffer = 0.0
	land_dip = 0.0
	air_push_vel = Vector2.ZERO
	_prev_jump_held = false
	swim_vel_xz = Vector2.ZERO
	swim_vel_y = 0.0
	swim_idle_t = 0.0
	_last_stroke_idx = 0
	_last_climb_input = Vector2.ZERO
	_climb_wall_slope_rad = PI * 0.5
	_mantle_timer = 0.0
	climb_surface_point = Vector3.ZERO
	climb_surface_normal_3d = Vector3(0.0, 0.0, 1.0)
	climb_has_surface = false
	_climb_visual_feet = Vector3.ZERO
	_clear_climb_state()
	in_cave = false
	current_cave_id = ""
	current_cave_name = ""
	cave_darkness = 0.0
	_climb_air_m = 0.0
	climb_is_ferrata = false
	ferrata_id = ""
	ferrata_s = 0.0
	ferrata_name = ""
	ferrata_grade = ""
	ferrata_ik_data = {}
	walk_vel_xz = Vector2.ZERO
	_turn_bank = 0.0
	run_toggle = false
	is_running = false
	run_blend = 0.0
	_fov_boost = 0.0
	in_cave = false
	current_cave_name = ""
	cave_darkness = 0.0
	if headlamp != null:
		headlamp.light_energy = 0.0
	if cave_fill_light != null:
		cave_fill_light.light_energy = 0.0
	if camera != null:
		camera.fov = 62.0

func get_stamina() -> float:
	return stamina

func get_loco_state() -> String:
	return loco_state

func get_is_underwater() -> bool:
	return is_underwater

func get_footing_label() -> String:
	if flight.active:
		return "Dron"
	if loco_state == "walk" and blocked_timer > 0.0 and blocked_msg != "":
		return blocked_msg
	return footing_label

func update_camera(dt: float, snow_cover: float = 0.0, wetness: float = 0.0) -> float:
	if transitioning:
		trans_t = minf(1.0, trans_t + dt * 2.1)
		var ease_v := 1.0 - pow(1.0 - trans_t, 3.0)
		camera.global_transform = trans_start_xform.interpolate_with(trans_end_xform, ease_v)
		if trans_t >= 1.0:
			transitioning = false
			_sync_immediate()
		return 0.0

	if flight.active:
		_update_flight(dt)
		return 0.0
	if mode == "first-person":
		return _update_first_person(dt, snow_cover, wetness)
	_update_architect(dt)
	return 0.0

func _set_blocked(msg: String, hit: String) -> void:
	blocked_msg = msg
	blocked_timer = 0.55
	last_hit_kind = hit

func _can_step_onto(px: float, pz: float, next_x: float, next_z: float, on_trail: bool, feet_y: float = -9999.0) -> Dictionary:
	var on_br := buildings_ref != null and buildings_ref.is_on_bridge(next_x, next_z)
	var deck_y := _get_combined_deck_y(next_x, next_z)
	if on_br or deck_y > -9000.0 or (on_trail and terrain_ref.is_real_tatry_map()):
		return {"ok": true, "reason": ""}

	var h_cur := terrain_ref.get_terrain_height(px, pz)
	var h_next := terrain_ref.get_terrain_height(next_x, next_z)
	if feet_y > -9000.0 and h_next <= feet_y + 0.35:
		return {"ok": true, "reason": ""}

	var d := maxf(0.05, Vector2(next_x - px, next_z - pz).length())
	if d < 0.2: # a short step is judged by the slope that follows
		h_next = maxf(h_next, terrain_ref.get_terrain_height(px + (next_x - px) / d * 0.2, pz + (next_z - pz) / d * 0.2))
		d = 0.2
	var grade := rad_to_deg(atan2(h_next - h_cur, d))
	var slope := terrain_ref.get_terrain_slope_deg(next_x, next_z)
	var max_grade := 50.0 if on_trail else 35.0
	if grade > max_grade or (not on_trail and slope > 43.0 and h_next >= h_cur - 0.02):
		return {"ok": false, "reason": "cliff", "slope": slope}
	return {"ok": true, "reason": ""}

func _project_outside_obs(p2: Vector2, col: Dictionary, margin: float = 0.08) -> Dictionary:
	var kind := String(col.get("kind", ""))
	var pad := PLAYER_RADIUS + margin
	if kind == "cyl":
		var ccenter := Vector2(float(col["x"]), float(col["z"]))
		var rel := p2 - ccenter
		var n := Vector2(1.0, 0.0) if rel.length_squared() < 0.0001 else rel.normalized()
		return {"pos": ccenter + n * (float(col["r"]) + pad), "normal": n}
	elif kind == "obb":
		var cx := float(col["cx"])
		var cz := float(col["cz"])
		var rx := float(col["rx"])
		var rz := float(col["rz"])
		var fx := float(col["fx"])
		var fz := float(col["fz"])
		var hx := float(col["hx"])
		var hz := float(col["hz"])
		var dx := p2.x - cx
		var dz := p2.y - cz
		var lx := dx * rx + dz * rz
		var lz := dx * fx + dz * fz
		var clx := clampf(lx, -hx, hx)
		var clz := clampf(lz, -hz, hz)
		var dlx := lx - clx
		var dlz := lz - clz
		var d2 := dlx * dlx + dlz * dlz
		var n_local := Vector2.ZERO
		var out_lx := lx
		var out_lz := lz
		if d2 > 0.00001:
			var d := sqrt(d2)
			n_local = Vector2(dlx / d, dlz / d)
			out_lx = clx + n_local.x * pad
			out_lz = clz + n_local.y * pad
		else:
			var pen_x := hx - absf(lx)
			var pen_z := hz - absf(lz)
			if pen_x < pen_z:
				var sx := 1.0 if lx >= 0.0 else -1.0
				n_local = Vector2(sx, 0.0)
				out_lx = sx * (hx + pad)
			else:
				var sz := 1.0 if lz >= 0.0 else -1.0
				n_local = Vector2(0.0, sz)
				out_lz = sz * (hz + pad)
		var out_pos := Vector2(cx + rx * out_lx + fx * out_lz, cz + rz * out_lx + fz * out_lz)
		var out_n := Vector2(rx * n_local.x + fx * n_local.y, rz * n_local.x + fz * n_local.y)
		out_n = Vector2(0.0, 1.0) if out_n.length_squared() < 0.0001 else out_n.normalized()
		return {"pos": out_pos, "normal": out_n}
	return {"pos": p2, "normal": climb_normal}

func find_climbable_surface(fwd_2d: Vector2) -> Dictionary:
	var pos2 := Vector2(player_pos.x, player_pos.z)
	var feet_y := player_pos.y - 1.85
	var f2 := Vector2(0.0, -1.0) if fwd_2d.length_squared() < 0.001 else fwd_2d.normalized()

	var h_here := terrain_ref.get_terrain_height(pos2.x, pos2.y)
	var terrain_cliff := {"ok": false}
	for dist in [0.75, 1.45, 2.1]:
		var px := pos2.x + f2.x * float(dist)
		var pz := pos2.y + f2.y * float(dist)
		var sl := terrain_ref.get_terrain_slope_deg(px, pz)
		var ph := terrain_ref.get_terrain_height(px, pz)
		if sl >= 34.0 and ph > h_here + 0.25:
			var tn := terrain_ref.get_terrain_normal(px, pz)
			var n2 := Vector2(tn.x, tn.z)
			n2 = -f2 if n2.length_squared() < 0.001 else n2.normalized()
			terrain_cliff = {"ok": true, "is_obs": false, "normal": n2, "top_y": -9999.0, "col": {}}
			break

	if nature_ref != null:
		var rock_res := nature_ref.find_climbable_rock_ahead(pos2, feet_y, f2, 1.75)
		if bool(rock_res.get("ok", false)):
			var col_dict: Dictionary = rock_res.get("col", {})
			var is_freestanding_boulder := String(col_dict.get("hit", "")) == "rock" and not bool(terrain_cliff.get("ok", false))
			if is_freestanding_boulder or not bool(terrain_cliff.get("ok", false)) or float(rock_res.get("dist", 99.0)) <= 1.15:
				return rock_res

	return terrain_cliff

func _probe_climb_surface_3d(feet_pos: Vector3, wall_n2: Vector2) -> Dictionary:
	if not feet_pos.is_finite() or not wall_n2.is_finite():
		return {"ok": false}
	var n2 := Vector2(0.0, 1.0) if wall_n2.length_squared() < 0.001 else wall_n2.normalized()
	var n3 := Vector3(n2.x, 0.0, n2.y)
	var tang := Vector3(-n3.z, 0.0, n3.x)
	var space := get_world_3d().direct_space_state if (is_inside_tree() and get_world_3d() != null) else null
	if space == null:
		return {"ok": false}

	var reach_in := 3.10 if climb_is_obs else 1.45
	var probes := [
		{"off": Vector3.UP * 1.05, "h": 1.05, "is_upper": false, "is_lower": false, "is_chest": true},
		{"off": Vector3.UP * 0.78, "h": 0.78, "is_upper": false, "is_lower": true, "is_chest": false},
		{"off": Vector3.UP * 1.38 - tang * 0.24, "h": 1.38, "is_upper": true, "is_lower": false, "is_chest": false},
		{"off": Vector3.UP * 1.38 + tang * 0.24, "h": 1.38, "is_upper": true, "is_lower": false, "is_chest": false},
		{"off": Vector3.UP * 0.46 - tang * 0.18, "h": 0.46, "is_upper": false, "is_lower": true, "is_chest": false},
		{"off": Vector3.UP * 0.46 + tang * 0.18, "h": 0.46, "is_upper": false, "is_lower": true, "is_chest": false}
	]
	var sum_p := Vector3.ZERO
	var sum_n := Vector3.ZERO
	var sum_h := 0.0
	var sum_dist := 0.0
	var hits := 0
	var upper_hits := 0
	var lower_hit := false
	var chest_hit := false
	var chest_dist := 99.0

	for pr_var in probes:
		var pr: Dictionary = pr_var
		var base_p: Vector3 = feet_pos + (pr["off"] as Vector3)
		var ray_from := base_p + n3 * 0.55
		var ray_to := base_p - n3 * reach_in
		if not ray_from.is_finite() or not ray_to.is_finite() or ray_from.is_equal_approx(ray_to):
			continue
		var q := PhysicsRayQueryParameters3D.create(ray_from, ray_to, CLIMB_MASK)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		var hn: Vector3 = hit["normal"]
		var hp: Vector3 = hit["position"]
		if not hn.is_finite() or not hp.is_finite():
			continue
		if hn.dot(n3) < -0.15:
			hn = -hn
		var is_boulder := climb_is_obs and String(climb_obs_col.get("hit", "")) == "rock"
		var max_ny := 0.95 if is_boulder else (0.90 if climb_is_obs else 0.91)
		if hn.dot(n3) <= 0.04 or hn.y >= max_ny:
			continue
		var f_dist := (hp - base_p).dot(-n3)
		sum_p += hp
		sum_n += hn
		sum_h += float(pr["h"])
		sum_dist += f_dist
		hits += 1
		if bool(pr["is_upper"]):
			upper_hits += 1
		if bool(pr["is_lower"]):
			lower_hit = true
		if bool(pr["is_chest"]):
			chest_hit = true
			chest_dist = f_dist

	if hits < 2:
		return {"ok": false, "upper_hit": upper_hits > 0, "lower_hit": lower_hit}
	var tall_wall := (not climb_is_obs) or (climb_top_y - feet_pos.y > 1.65)
	if tall_wall and not chest_hit and upper_hits == 0:
		return {"ok": false, "upper_hit": upper_hits > 0, "lower_hit": lower_hit}
	if not climb_is_obs and (sum_dist / float(hits)) > 1.25:
		return {"ok": false, "upper_hit": upper_hits > 0, "lower_hit": lower_hit}
	var avg_p := sum_p / float(hits)
	var avg_n := sum_n.normalized()
	if avg_n.length_squared() < 0.01:
		avg_n = n3
	return {
		"ok": true,
		"pos": avg_p,
		"normal": avg_n,
		"avg_h": sum_h / float(hits),
		"upper_hit": upper_hits > 0,
		"lower_hit": lower_hit,
		"chest_dist": chest_dist
	}

func _probe_mantle_top_3d(feet_pos: Vector3, wall_n2: Vector2) -> Dictionary:
	var n2 := Vector2(0.0, 1.0) if wall_n2.length_squared() < 0.001 else wall_n2.normalized()
	var n3 := Vector3(n2.x, 0.0, n2.y)
	var space := get_world_3d().direct_space_state if (is_inside_tree() and get_world_3d() != null) else null
	if space == null:
		return {"ok": false}
	for in_d in [0.55, 0.95]:
		var top_xz := feet_pos - n3 * float(in_d)
		var q := PhysicsRayQueryParameters3D.create(top_xz + Vector3.UP * 1.85, top_xz - Vector3.UP * 0.40, CLIMB_MASK)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		var hn: Vector3 = hit["normal"]
		var hp: Vector3 = hit["position"]
		if not hn.is_finite() or not hp.is_finite():
			continue
		if hn.y >= 0.62:
			return {"ok": true, "pos": hp, "normal": hn}
	return {"ok": false}

func _align_climb_to_3d_surface(dt: float, immediate: bool = false, pre_probe: Dictionary = {}) -> Dictionary:
	var feet := Vector3(player_pos.x, player_pos.y - 1.85, player_pos.z)
	var sp := pre_probe if not pre_probe.is_empty() else _probe_climb_surface_3d(feet, climb_normal)
	if not bool(sp.get("ok", false)):
		return sp

	var hp: Vector3 = sp["pos"]
	var hn: Vector3 = sp["normal"]
	var blend := 1.0 if immediate else minf(1.0, dt * 16.0)
	if not climb_has_surface or immediate:
		climb_surface_point = hp
		climb_surface_normal_3d = hn
	else:
		climb_surface_point = climb_surface_point.lerp(hp, blend)
		climb_surface_normal_3d = climb_surface_normal_3d.lerp(hn, blend).normalized()
	climb_has_surface = true
	_climb_air_m = 0.0

	if not climb_is_obs:
		var n2_raw := Vector2(climb_surface_normal_3d.x, climb_surface_normal_3d.z)
		if n2_raw.length() > 0.25:
			climb_normal = n2_raw.normalized() if immediate else climb_normal.lerp(n2_raw.normalized(), minf(1.0, dt * 5.5)).normalized()
	_climb_wall_slope_rad = acos(clampf(climb_surface_normal_3d.y, -0.2, 0.99))

	var up_wall := Vector3.UP - climb_surface_normal_3d * climb_surface_normal_3d.y
	up_wall = Vector3.UP if up_wall.length_squared() < 0.01 else up_wall.normalized()
	var avg_h := float(sp.get("avg_h", 0.96))
	var tgt_feet := climb_surface_point + climb_surface_normal_3d * CLIMB_BODY_OFFSET - up_wall * avg_h
	var max_pull := 2.60 if climb_is_obs else 1.45
	var delta_xz := Vector2(tgt_feet.x - feet.x, tgt_feet.z - feet.z)
	if delta_xz.length() > max_pull:
		delta_xz = delta_xz.normalized() * max_pull
		tgt_feet.x = feet.x + delta_xz.x
		tgt_feet.z = feet.z + delta_xz.y
	tgt_feet.y = clampf(tgt_feet.y, feet.y - 0.55, feet.y + 0.55)
	var gh_min := terrain_ref.get_terrain_height(tgt_feet.x, tgt_feet.z) - 0.15
	if tgt_feet.y < gh_min:
		tgt_feet.y = gh_min
	if _climb_visual_feet == Vector3.ZERO or immediate:
		_climb_visual_feet = tgt_feet
	else:
		_climb_visual_feet = _climb_visual_feet.lerp(tgt_feet, minf(1.0, dt * 16.0))
	return sp

func _try_auto_climb(push_dir_2d: Vector2, min_dot: float = 0.55) -> bool:
	if climb_cooldown > 0.0 or push_dir_2d.length_squared() < 0.001:
		return false
	if _try_clip_ferrata(push_dir_2d, 2.5):
		return true
	var pdir := push_dir_2d.normalized()
	var surf := find_climbable_surface(pdir)
	if not bool(surf.get("ok", false)):
		return false
	var n2: Vector2 = surf["normal"]
	if pdir.dot(-n2) < min_dot:
		return false

	_clear_climb_state()
	loco_state = "climb"
	gait.reset()
	is_underwater = false
	on_ground = false
	vel_y = 0.0
	air_push_vel = Vector2.ZERO
	climb_normal = n2
	climb_is_obs = bool(surf["is_obs"])
	climb_obs_col = surf.get("col", {})
	climb_top_y = float(surf.get("top_y", -9999.0))
	if climb_is_obs:
		var proj := _project_outside_obs(Vector2(player_pos.x, player_pos.z), climb_obs_col, 0.08)
		var snapped: Vector2 = proj["pos"]
		climb_normal = proj["normal"]
		if nature_ref != null:
			snapped = (nature_ref.resolve_player_movement(snapped, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
		if buildings_ref != null:
			snapped = (buildings_ref.resolve_player_movement(snapped, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
		player_pos.x = clampf(snapped.x, -_play_limit().x, _play_limit().x)
		player_pos.z = clampf(snapped.y, -_play_limit().y, _play_limit().y)
	_climb_air_m = 0.0
	climb_has_surface = false
	_climb_visual_feet = Vector3(player_pos.x, player_pos.y - 1.85, player_pos.z)
	_align_climb_to_3d_surface(0.05, true)
	climb_accum = 0.0
	footing_label = "Climbing"
	climb_grip_triggered.emit(false)
	return true

func try_toggle_climb() -> bool:
	if loco_state == "climb":
		loco_state = "walk"
		_clear_climb_state()
		climb_cooldown = 0.40
		vel_y = 0.0
		player_pos.x += climb_normal.x * 0.40
		player_pos.z += climb_normal.y * 0.40
		return false
	return _try_auto_climb(Vector2(-sin(yaw), -cos(yaw)), 0.15)

func _simulate_swim_step(move_dir: Vector3, dt: float, sprinting: bool, jump_pressed: bool, jump_held: bool, dive_pressed: bool) -> float:
	stamina = 100.0
	var surf_y := terrain_ref.get_water_surface_y(player_pos.x, player_pos.z)
	var wave_bob := sin(swim_idle_t * 2.4 + player_pos.x * 0.45) * 0.035
	var target_surf_eye := surf_y + 0.38 + wave_bob
	var moving := move_dir.length_squared() > 0.0001
	swim_idle_t += dt

	# Water-hop onto shallow shores / banks when tapping Space at the surface
	if jump_pressed and not is_underwater and terrain_ref.get_water_depth(player_pos.x, player_pos.z) <= 1.40:
		loco_state = "walk"
		on_ground = false
		vel_y = 7.4
		swim_vel_xz = Vector2.ZERO
		swim_vel_y = 0.0
		climb_cooldown = 0.18
		player_pos.y = maxf(player_pos.y, surf_y + 0.55)
		visual_eye_y = lerpf(visual_eye_y, player_pos.y, minf(1.0, dt * 12.0))
		footing_label = "Airborne"
		water_splash_triggered.emit(false)
		jump_triggered.emit("takeoff")
		return 0.0

	var max_spd := _pace(SWIM_FAST if sprinting else SWIM)
	var u_swim := fposmod(swim_phase, TAU) / TAU
	var pull_surge := exp(-pow((u_swim - 0.35) / 0.11, 2.0)) * 0.10
	var kick_surge := exp(-pow((u_swim - 0.68) / 0.12, 2.0)) * 0.24
	var surge := (0.88 + pull_surge + kick_surge) if moving else 1.0
	var desired_v := Vector2(move_dir.x, move_dir.z).normalized() * (max_spd * surge) if moving else Vector2.ZERO
	swim_vel_xz = swim_vel_xz.lerp(desired_v, minf(1.0, dt * (6.8 if moving else 3.4)))

	var r_flow := Vector2.ZERO
	if player_pos.z > 24.0 and absf(player_pos.x - TerrainMath.river_center_x(player_pos.z)) < TerrainMath.river_half_width(player_pos.z):
		var rc_a := TerrainMath.river_center_x(player_pos.z - 2.0)
		var rc_b := TerrainMath.river_center_x(player_pos.z + 2.0)
		r_flow = Vector2(rc_b - rc_a, 4.0).normalized() * 0.72

	var horiz_v := swim_vel_xz + r_flow
	var step_total := horiz_v.length() * dt
	var px0 := player_pos.x
	var pz0 := player_pos.z
	if step_total > 0.0001:
		var step_dir := horiz_v / horiz_v.length()
		var substeps := clampi(int(ceil(step_total / 0.25)), 1, 6)
		var sub_len := step_total / float(substeps)
		for _s in range(substeps):
			var prev2 := Vector2(player_pos.x, player_pos.z)
			var cand2 := Vector2(
				clampf(prev2.x + step_dir.x * sub_len, -_play_limit().x, _play_limit().x),
				clampf(prev2.y + step_dir.y * sub_len, -_play_limit().y, _play_limit().y)
			)
			var ch := terrain_ref.get_terrain_height(cand2.x, cand2.y)
			var csl := terrain_ref.get_terrain_slope_deg(cand2.x, cand2.y)
			var on_br := buildings_ref != null and buildings_ref.is_on_bridge(cand2.x, cand2.y)
			if not on_br and ch > surf_y + 0.20 and csl > 38.0:
				if moving and climb_cooldown <= 0.0 and _try_auto_climb(Vector2(move_dir.x, move_dir.z), 0.55):
					swim_vel_xz = Vector2.ZERO
					swim_vel_y = 0.0
					return Vector2(player_pos.x - px0, player_pos.z - pz0).length()
				var tn := terrain_ref.get_terrain_normal(cand2.x, cand2.y)
				var wn := Vector2(tn.x, tn.z)
				if wn.length_squared() > 0.001:
					wn = wn.normalized()
					var tangent := step_dir - wn * step_dir.dot(wn)
					if tangent.length_squared() > 0.04:
						tangent = tangent.normalized() * sub_len * 0.72
						cand2 = Vector2(clampf(prev2.x + tangent.x, -_play_limit().x, _play_limit().x), clampf(prev2.y + tangent.y, -_play_limit().y, _play_limit().y))
						if terrain_ref.get_terrain_height(cand2.x, cand2.y) > surf_y + 0.20 and terrain_ref.get_terrain_slope_deg(cand2.x, cand2.y) > 40.0:
							swim_vel_xz *= 0.4
							break
					else:
						swim_vel_xz *= 0.4
						break
			var resolved := cand2
			var hit_k := ""
			if nature_ref != null:
				var nres := nature_ref.resolve_player_movement(resolved, surf_y - 1.2, PLAYER_RADIUS)
				resolved = nres["pos"]
				if String(nres["hit_kind"]) != "":
					hit_k = String(nres["hit_kind"])
			if buildings_ref != null:
				resolved = (buildings_ref.resolve_player_movement(resolved, surf_y - 1.2, PLAYER_RADIUS))["pos"]
			if moving and (hit_k == "rock" or hit_k == "cliff") and climb_cooldown <= 0.0:
				if _try_auto_climb(Vector2(move_dir.x, move_dir.z), 0.55):
					swim_vel_xz = Vector2.ZERO
					swim_vel_y = 0.0
					return Vector2(player_pos.x - px0, player_pos.z - pz0).length()
			player_pos.x = resolved.x
			player_pos.z = resolved.y

	var want_dive := dive_pressed or (view_mode == "first-person" and moving and pitch < -0.62)
	var want_rise := jump_held or jump_pressed or (view_mode == "first-person" and moving and pitch > 0.38 and is_underwater)
	var target_vy := 0.0
	if want_dive:
		target_vy = -2.6
	elif want_rise:
		target_vy = minf(3.0, maxf(0.0, (target_surf_eye - player_pos.y) * 5.0))
	elif is_underwater:
		target_vy = 0.38
	else:
		target_vy = clampf((target_surf_eye - player_pos.y) * 4.2, -1.8, 1.8)

	swim_vel_y = lerpf(swim_vel_y, target_vy, minf(1.0, dt * 6.5))
	var ground_h := terrain_ref.get_terrain_height(player_pos.x, player_pos.z)
	player_pos.y = clampf(player_pos.y + swim_vel_y * dt, ground_h + 0.45, target_surf_eye + 0.10)
	visual_eye_y = lerpf(visual_eye_y, player_pos.y, minf(1.0, dt * 8.5))

	surf_y = terrain_ref.get_water_surface_y(player_pos.x, player_pos.z)
	if not is_underwater and player_pos.y < surf_y - 0.10:
		is_underwater = true
	elif is_underwater and player_pos.y > surf_y - 0.02:
		is_underwater = false
	current_surface = "water"
	footing_label = "Underwater" if is_underwater else "Swimming"

	var moved := Vector2(player_pos.x - px0, player_pos.z - pz0).length()
	if moving and swim_vel_xz.length() > 0.35 and moved > 0.002:
		swim_phase += dt * (4.6 if sprinting else 3.2)
		var stroke_idx := int(floor((swim_phase - 0.30 * TAU) / TAU))
		if stroke_idx != _last_stroke_idx:
			_last_stroke_idx = stroke_idx
			swim_stroke_triggered.emit(is_underwater)

	var wd := terrain_ref.get_water_depth(player_pos.x, player_pos.z)
	if wd <= 0.90 and terrain_ref.get_terrain_slope_deg(player_pos.x, player_pos.z) <= 38.0 and not want_dive:
		loco_state = "walk"
		is_underwater = false
		on_ground = true
		swim_vel_xz = Vector2.ZERO
		swim_vel_y = 0.0
		player_pos.y = maxf(player_pos.y, ground_h + 1.85)
		water_splash_triggered.emit(false)
	return moved

func _finish_obs_mantle(cand_xz: Vector2, surface_y: float, moved: float) -> float:
	var base_xz := Vector2(player_pos.x, player_pos.z)
	var in_proj := (cand_xz - base_xz).dot(-climb_normal)
	var vault_xz := cand_xz if in_proj >= 0.78 else (base_xz - climb_normal * 0.90)
	vault_xz = Vector2(clampf(vault_xz.x, -_play_limit().x, _play_limit().x), clampf(vault_xz.y, -_play_limit().y, _play_limit().y))
	var hit_tag := String(climb_obs_col.get("hit", ""))
	var is_rock_or_cliff := (hit_tag == "rock" or hit_tag == "cliff")
	var land_feet := maxf(maxf(surface_y, climb_top_y), terrain_ref.get_terrain_height(vault_xz.x, vault_xz.y))
	var vnr := {"pos": vault_xz, "support_y": -9999.0, "hit_kind": ""}
	if nature_ref != null:
		vnr = nature_ref.resolve_player_movement(vault_xz, land_feet, PLAYER_RADIUS)
		vault_xz = vnr["pos"]
	if buildings_ref != null:
		vault_xz = (buildings_ref.resolve_player_movement(vault_xz, land_feet, PLAYER_RADIUS))["pos"]
	var v_th := terrain_ref.get_terrain_height(vault_xz.x, vault_xz.y)
	var v_sup := float(vnr.get("support_y", -9999.0))
	var final_feet := maxf(v_th, v_sup)
	if is_rock_or_cliff and (v_sup > -9000.0 or hit_tag == "rock"):
		final_feet = maxf(final_feet, climb_top_y)
	if nature_ref != null:
		var post_v := nature_ref.resolve_player_movement(vault_xz, final_feet, PLAYER_RADIUS)
		vault_xz = post_v["pos"]
		var pv_sup := float(post_v.get("support_y", -9999.0))
		final_feet = maxf(final_feet, maxf(terrain_ref.get_terrain_height(vault_xz.x, vault_xz.y), pv_sup))
	var v_hit := String(vnr.get("hit_kind", ""))
	if (v_hit == "rock" or v_hit == "cliff") and nature_ref != null:
		var next_rock := nature_ref.find_climbable_rock_ahead(vault_xz, final_feet, -climb_normal, 1.35)
		if bool(next_rock.get("ok", false)):
			climb_is_obs = true
			climb_obs_col = next_rock["col"]
			climb_top_y = float(next_rock["top_y"])
			var nproj := _project_outside_obs(vault_xz, climb_obs_col, 0.08)
			var spos: Vector2 = nproj["pos"]
			climb_normal = nproj["normal"]
			spos = (nature_ref.resolve_player_movement(spos, final_feet, PLAYER_RADIUS))["pos"]
			player_pos.x = clampf(spos.x, -_play_limit().x, _play_limit().x)
			player_pos.z = clampf(spos.y, -_play_limit().y, _play_limit().y)
			player_pos.y = maxf(final_feet, terrain_ref.get_terrain_height(player_pos.x, player_pos.z)) + 1.85
			visual_eye_y = lerpf(visual_eye_y, player_pos.y, 0.8)
			_mantle_timer = 0.42
			climb_grip_triggered.emit(true)
			return maxf(moved, 0.5)

	player_pos.x = clampf(vault_xz.x, -_play_limit().x, _play_limit().x)
	player_pos.z = clampf(vault_xz.y, -_play_limit().y, _play_limit().y)
	player_pos.y = final_feet + 1.85
	visual_eye_y = player_pos.y
	var v_sl := terrain_ref.get_terrain_slope_deg(player_pos.x, player_pos.z)
	if v_sl >= 32.0 and v_sup < v_th + 0.15:
		climb_is_obs = false
		climb_obs_col = {}
		climb_top_y = -9999.0
		var tn_v := terrain_ref.get_terrain_normal(player_pos.x, player_pos.z)
		var wn_v := Vector2(tn_v.x, tn_v.z)
		if wn_v.length_squared() > 0.001:
			climb_normal = wn_v.normalized()
		climb_cooldown = 0.0
		_mantle_timer = 0.42
		climb_grip_triggered.emit(true)
		return maxf(moved, 0.5)

	loco_state = "walk"
	on_ground = true
	climb_has_surface = false
	climb_cooldown = 0.45
	_mantle_timer = 0.42
	climb_grip_triggered.emit(true)
	return maxf(moved, 0.5)

func _simulate_climb_step(move_dir: Vector3, climb_up: float, climb_side: float, dt: float, sprinting: bool, jump_pressed: bool, drop_pressed: bool, wetness: float) -> float:
	stamina = 100.0
	if jump_pressed:
		loco_state = "walk"
		climb_is_ferrata = false
		ferrata_ik_data = {}
		on_ground = false
		vel_y = 7.6
		air_push_vel = climb_normal * 4.5
		climb_cooldown = 0.50
		var j_xz := Vector2(clampf(player_pos.x + climb_normal.x * 0.45, -_play_limit().x, _play_limit().x), clampf(player_pos.z + climb_normal.y * 0.45, -_play_limit().y, _play_limit().y))
		if nature_ref != null:
			j_xz = (nature_ref.resolve_player_movement(j_xz, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
		if buildings_ref != null:
			j_xz = (buildings_ref.resolve_player_movement(j_xz, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
		player_pos.x = clampf(j_xz.x, -_play_limit().x, _play_limit().x)
		player_pos.z = clampf(j_xz.y, -_play_limit().y, _play_limit().y)
		footing_label = "Airborne"
		jump_triggered.emit("wall_jump")
		return 0.0

	if drop_pressed:
		loco_state = "walk"
		climb_is_ferrata = false
		ferrata_ik_data = {}
		climb_cooldown = 0.50
		var d_xz := Vector2(clampf(player_pos.x + climb_normal.x * 0.45, -_play_limit().x, _play_limit().x), clampf(player_pos.z + climb_normal.y * 0.45, -_play_limit().y, _play_limit().y))
		if nature_ref != null:
			d_xz = (nature_ref.resolve_player_movement(d_xz, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
		if buildings_ref != null:
			d_xz = (buildings_ref.resolve_player_movement(d_xz, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
		player_pos.x = clampf(d_xz.x, -_play_limit().x, _play_limit().x)
		player_pos.z = clampf(d_xz.y, -_play_limit().y, _play_limit().y)
		return 0.0

	if climb_is_ferrata and ferrata_ref != null:
		var drive := climb_up * ferrata_forward
		if absf(drive) < 0.05 and move_dir.length_squared() > 0.0001:
			var fm2 := Vector2(move_dir.x, move_dir.z).normalized()
			var f_cur: Dictionary = ferrata_ref.sample_ferrata_at(ferrata_id, ferrata_s, climb_phase)
			if bool(f_cur.get("ok", false)):
				var ft3: Vector3 = f_cur["tangent"]
				var fn3: Vector3 = f_cur["normal"]
				var ft2 := Vector2(ft3.x, ft3.z)
				var fn2 := Vector2(fn3.x, fn3.z)
				if ft2.length_squared() > 0.01:
					drive = clampf(fm2.dot(ft2.normalized()) * 1.15, -1.0, 1.0)
				if absf(drive) < 0.25 and fn2.length_squared() > 0.01:
					drive = clampf(fm2.dot(-fn2.normalized()), -1.0, 1.0)
		if absf(drive) < 0.05 and absf(climb_side) > 0.05:
			drive = climb_side * 0.85

		var f_spd := _pace(LADDER_FAST if sprinting else LADDER)
		var old_s := ferrata_s
		ferrata_s += drive * f_spd * dt
		var sp: Dictionary = ferrata_ref.sample_ferrata_at(ferrata_id, ferrata_s, climb_phase)
		if not bool(sp.get("ok", false)):
			loco_state = "walk"
			climb_is_ferrata = false
			ferrata_ik_data = {}
			climb_has_surface = false
			climb_cooldown = 0.45
			return 0.0
		var total_len := float(sp["total_len"])
		ferrata_s = clampf(ferrata_s, 0.0, total_len)

		if (drive > 0.1 and ferrata_s >= total_len - 0.15) or (drive < -0.1 and ferrata_s <= 0.15):
			var exit_p: Vector3 = sp["pos"]
			var exit_dir: Vector3 = sp["tangent"] if drive > 0.0 else -(sp["tangent"] as Vector3)
			var ed2 := Vector2(exit_dir.x, exit_dir.z)
			if ed2.length_squared() < 0.04:
				var en3: Vector3 = sp["normal"]
				ed2 = Vector2(en3.x, en3.z)
			ed2 = ed2.normalized() if ed2.length_squared() > 0.001 else Vector2.UP
			var out2 := Vector2(
				clampf(exit_p.x + ed2.x * 1.15, -_play_limit().x, _play_limit().x),
				clampf(exit_p.z + ed2.y * 1.15, -_play_limit().y, _play_limit().y)
			)
			var deck_exit := _get_combined_deck_y(out2.x, out2.y)
			var exit_y := maxf(terrain_ref.get_terrain_height(out2.x, out2.y), deck_exit)
			if nature_ref != null:
				out2 = (nature_ref.resolve_player_movement(out2, exit_y, PLAYER_RADIUS))["pos"]
			if buildings_ref != null:
				out2 = (buildings_ref.resolve_player_movement(out2, exit_y, PLAYER_RADIUS))["pos"]
			if ferrata_ref != null:
				out2 = (_resolve_boardwalks(out2, exit_y))["pos"]
			player_pos = Vector3(out2.x, exit_y + 1.85, out2.y)
			visual_eye_y = player_pos.y
			loco_state = "walk"
			on_ground = true
			_clear_climb_state()
			climb_cooldown = 0.65
			_mantle_timer = 0.35
			climb_grip_triggered.emit(true)
			return absf(ferrata_s - old_s)

		var fn: Vector3 = sp["normal"]
		climb_surface_point = sp["pos"]
		climb_surface_normal_3d = fn
		climb_has_surface = true
		var n2 := Vector2(fn.x, fn.z)
		if n2.length_squared() > 0.01:
			climb_normal = n2.normalized()
		_climb_wall_slope_rad = acos(clampf(fn.y, -0.2, 0.99))
		_climb_visual_feet = (sp["pos"] as Vector3) + fn * CLIMB_BODY_OFFSET
		player_pos = Vector3(_climb_visual_feet.x, _climb_visual_feet.y + 1.85, _climb_visual_feet.z)
		visual_eye_y = lerpf(visual_eye_y, player_pos.y, minf(1.0, dt * 16.0))
		ferrata_ik_data = {
			"active": true,
			"l_hand": sp["l_hand"],
			"r_hand": sp["r_hand"],
			"l_foot": sp["l_foot"],
			"r_foot": sp["r_foot"],
			"cable_pos": sp["cable_pos"]
		}
		_last_climb_input = Vector2(0.0, drive)
		current_surface = "rock"
		footing_label = ferrata_ref.climb_label(ferrata_id)
		var f_moved := absf(ferrata_s - old_s)
		if absf(drive) > 0.05 and f_moved > 0.002:
			climb_phase += dt * _pace(CLIMB_RHYTHM_FAST if sprinting else CLIMB_RHYTHM) * (1.0 if drive >= 0.0 else -1.0)
			climb_accum += f_moved
			if climb_accum >= 0.50:
				climb_accum = 0.0
				climb_grip_triggered.emit(false)
		return f_moved

	if absf(climb_up) < 0.01 and absf(climb_side) < 0.01 and move_dir.length_squared() > 0.0001:
		var m2 := Vector2(move_dir.x, move_dir.z).normalized()
		var tang := Vector2(-climb_normal.y, climb_normal.x)
		climb_up = clampf(m2.dot(-climb_normal), -1.0, 1.0)
		climb_side = clampf(m2.dot(tang), -1.0, 1.0)

	var near_crag := buildings_ref != null and buildings_ref.is_near_crag(player_pos.x, player_pos.z, 16.0)
	_last_climb_input = Vector2(climb_side, climb_up)
	_climb_wall_slope_rad = PI * 0.5 if climb_is_obs else deg_to_rad(clampf(terrain_ref.get_terrain_slope_deg(player_pos.x, player_pos.z), 34.0, 88.0))
	var moving_climb := absf(climb_up) > 0.05 or absf(climb_side) > 0.05
	var climb_rhythm := (0.85 + 0.20 * absf(sin(climb_phase))) if moving_climb else 1.0
	var climb_spd := _pace(CLIMB_FAST if sprinting else CLIMB) * (1.35 if near_crag else 1.0) * climb_rhythm
	var tangent := Vector2(-climb_normal.y, climb_normal.x)
	var moved := 0.0

	if climb_is_obs:
		var old_y := player_pos.y
		player_pos.y += climb_up * climb_spd * dt
		if not bool(climb_obs_col.get("climbable", true)) and (player_pos.y - 1.85) > climb_top_y - 0.48:
			player_pos.y = climb_top_y - 0.48 + 1.85

		var next_xz := Vector2(player_pos.x, player_pos.z) + (tangent * (climb_side * 2.4 * dt) if absf(climb_side) > 0.05 else Vector2.ZERO)
		if String(climb_obs_col.get("kind", "")) == "obb" and absf(climb_side) > 0.05:
			var dx := next_xz.x - float(climb_obs_col["cx"])
			var dz := next_xz.y - float(climb_obs_col["cz"])
			var lx := dx * float(climb_obs_col["rx"]) + dz * float(climb_obs_col["rz"])
			var lz := dx * float(climb_obs_col["fx"]) + dz * float(climb_obs_col["fz"])
			if absf(lx) > float(climb_obs_col["hx"]) + PLAYER_RADIUS + 0.35 or absf(lz) > float(climb_obs_col["hz"]) + PLAYER_RADIUS + 0.35:
				if nature_ref != null:
					next_xz = (nature_ref.resolve_player_movement(next_xz, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
				if buildings_ref != null:
					next_xz = (buildings_ref.resolve_player_movement(next_xz, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
				player_pos.x = clampf(next_xz.x, -_play_limit().x, _play_limit().x)
				player_pos.z = clampf(next_xz.y, -_play_limit().y, _play_limit().y)
				var edge_sl := terrain_ref.get_terrain_slope_deg(player_pos.x, player_pos.z)
				if edge_sl >= 34.0:
					climb_is_obs = false
					climb_obs_col = {}
					climb_top_y = -9999.0
					var tn_e := terrain_ref.get_terrain_normal(player_pos.x, player_pos.z)
					var wn_e := Vector2(tn_e.x, tn_e.z)
					if wn_e.length_squared() > 0.001:
						climb_normal = wn_e.normalized()
					player_pos.y = maxf(player_pos.y, terrain_ref.get_terrain_height(player_pos.x, player_pos.z) + 1.85)
					visual_eye_y = lerpf(visual_eye_y, player_pos.y, minf(1.0, dt * 16.0))
					return absf(player_pos.y - old_y) + absf(climb_side) * 2.4 * dt
				loco_state = "walk"
				climb_has_surface = false
				climb_cooldown = 0.35
				return absf(player_pos.y - old_y)

		var proj := _project_outside_obs(next_xz, climb_obs_col, 0.08)
		next_xz = proj["pos"]
		climb_normal = proj["normal"]
		if nature_ref != null:
			next_xz = (nature_ref.resolve_player_movement(next_xz, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
		if buildings_ref != null:
			next_xz = (buildings_ref.resolve_player_movement(next_xz, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
		player_pos.x = clampf(next_xz.x, -_play_limit().x, _play_limit().x)
		player_pos.z = clampf(next_xz.y, -_play_limit().y, _play_limit().y)
		if climb_up >= 0.0:
			player_pos.y = maxf(player_pos.y, terrain_ref.get_terrain_height(player_pos.x, player_pos.z) + 1.85)
		moved = absf(player_pos.y - old_y) + absf(climb_side) * 2.4 * dt

		if bool(climb_obs_col.get("climbable", true)) and climb_up > 0.0 and (player_pos.y - 1.85) >= climb_top_y - 0.48:
			return _finish_obs_mantle(Vector2(player_pos.x - climb_normal.x * 0.90, player_pos.z - climb_normal.y * 0.90), climb_top_y, moved)

		var gh := terrain_ref.get_terrain_height(player_pos.x, player_pos.z)
		if climb_up < 0.0 and (player_pos.y - 1.85) <= gh + 0.22:
			player_pos.y = gh + 1.85
			visual_eye_y = player_pos.y
			loco_state = "walk"
			on_ground = true
			climb_has_surface = false
			climb_cooldown = 0.40
			return moved
	else:
		var sl := terrain_ref.get_terrain_slope_deg(player_pos.x, player_pos.z)
		var horiz_per_vert := clampf(1.0 / maxf(0.45, tan(deg_to_rad(clampf(sl, 28.0, 76.0)))), 0.35, 1.35)
		var step2 := (-climb_normal * (climb_up * climb_spd * horiz_per_vert) + tangent * (climb_side * _pace(CLIMB) * 0.86)) * dt
		var px0 := player_pos.x
		var pz0 := player_pos.z
		var cand2 := Vector2(clampf(px0 + step2.x, -_play_limit().x, _play_limit().x), clampf(pz0 + step2.y, -_play_limit().y, _play_limit().y))
		var sup_y := -9999.0
		var hit_k := ""
		if nature_ref != null:
			var nr := nature_ref.resolve_player_movement(cand2, player_pos.y - 1.85, PLAYER_RADIUS)
			cand2 = nr["pos"]
			sup_y = float(nr.get("support_y", -9999.0))
			hit_k = String(nr.get("hit_kind", ""))
		if buildings_ref != null:
			cand2 = (buildings_ref.resolve_player_movement(cand2, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]

		if climb_up > 0.0 and (hit_k == "rock" or hit_k == "cliff") and nature_ref != null:
			var ahead_rock := nature_ref.find_climbable_rock_ahead(cand2, player_pos.y - 1.85, -climb_normal, 1.50)
			if bool(ahead_rock.get("ok", false)):
				climb_is_obs = true
				climb_obs_col = ahead_rock["col"]
				climb_top_y = float(ahead_rock["top_y"])
				var aproj := _project_outside_obs(cand2, climb_obs_col, 0.08)
				cand2 = aproj["pos"]
				climb_normal = aproj["normal"]
				cand2 = (nature_ref.resolve_player_movement(cand2, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
				if buildings_ref != null:
					cand2 = (buildings_ref.resolve_player_movement(cand2, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
				player_pos.x = clampf(cand2.x, -_play_limit().x, _play_limit().x)
				player_pos.z = clampf(cand2.y, -_play_limit().y, _play_limit().y)
				player_pos.y = maxf(player_pos.y + climb_up * climb_spd * dt, terrain_ref.get_terrain_height(player_pos.x, player_pos.z) + 1.85)
				visual_eye_y = lerpf(visual_eye_y, player_pos.y, minf(1.0, dt * 16.0))
				_align_climb_to_3d_surface(dt, true)
				current_surface = "rock"
				footing_label = "Bolted Climb" if near_crag else ("Wet Climb" if wetness > 0.45 else "Climbing")
				return maxf(climb_spd * dt, 0.05)

		player_pos.x = clampf(cand2.x, -_play_limit().x, _play_limit().x)
		player_pos.z = clampf(cand2.y, -_play_limit().y, _play_limit().y)
		var h_new := maxf(terrain_ref.get_terrain_height(player_pos.x, player_pos.z), sup_y)
		var dy := h_new + 1.85 - player_pos.y
		player_pos.y = h_new + 1.85
		if nature_ref != null and dy < -0.005:
			var down_r := nature_ref.resolve_player_movement(Vector2(player_pos.x, player_pos.z), h_new, PLAYER_RADIUS)
			var dp: Vector2 = down_r["pos"]
			player_pos.x = clampf(dp.x, -_play_limit().x, _play_limit().x)
			player_pos.z = clampf(dp.y, -_play_limit().y, _play_limit().y)
			h_new = maxf(terrain_ref.get_terrain_height(player_pos.x, player_pos.z), float(down_r.get("support_y", -9999.0)))
			player_pos.y = maxf(player_pos.y, h_new + 1.85)
		moved = sqrt((player_pos.x - px0) * (player_pos.x - px0) + (player_pos.z - pz0) * (player_pos.z - pz0) + dy * dy)

		var tn := terrain_ref.get_terrain_normal(player_pos.x, player_pos.z)
		var wn := Vector2(tn.x, tn.z)
		if wn.length_squared() > 0.001:
			climb_normal = climb_normal.lerp(wn.normalized(), minf(1.0, dt * 8.0)).normalized()

		var new_sl := terrain_ref.get_terrain_slope_deg(player_pos.x, player_pos.z)
		var crest_sl := terrain_ref.get_terrain_slope_deg(player_pos.x - climb_normal.x * 1.5, player_pos.z - climb_normal.y * 1.5)
		if climb_up > 0.0 and new_sl < 26.0 and crest_sl < 28.0:
			var crest_xz := Vector2(clampf(player_pos.x - climb_normal.x * 0.65, -_play_limit().x, _play_limit().x), clampf(player_pos.z - climb_normal.y * 0.65, -_play_limit().y, _play_limit().y))
			var crest_sup := -9999.0
			if nature_ref != null:
				var cnr := nature_ref.resolve_player_movement(crest_xz, player_pos.y - 1.85, PLAYER_RADIUS)
				crest_xz = cnr["pos"]
				crest_sup = float(cnr.get("support_y", -9999.0))
			if buildings_ref != null:
				crest_xz = (buildings_ref.resolve_player_movement(crest_xz, player_pos.y - 1.85, PLAYER_RADIUS))["pos"]
			player_pos.x = clampf(crest_xz.x, -_play_limit().x, _play_limit().x)
			player_pos.z = clampf(crest_xz.y, -_play_limit().y, _play_limit().y)
			player_pos.y = maxf(terrain_ref.get_terrain_height(player_pos.x, player_pos.z), crest_sup) + 1.85
			visual_eye_y = player_pos.y
			loco_state = "walk"
			on_ground = true
			climb_has_surface = false
			climb_cooldown = 0.45
			_mantle_timer = 0.42
			climb_grip_triggered.emit(true)
			return maxf(moved, 0.4)
		if (climb_up < 0.0 and new_sl < 27.0) or (absf(climb_side) > 0.05 and new_sl < 24.0):
			loco_state = "walk"
			on_ground = true
			climb_has_surface = false
			climb_cooldown = 0.35
			return moved

	var sp_pre_cache := {}
	if climb_is_obs and bool(climb_obs_col.get("climbable", true)):
		sp_pre_cache = _probe_climb_surface_3d(Vector3(player_pos.x, player_pos.y - 1.85, player_pos.z), climb_normal)
		if bool(sp_pre_cache.get("ok", false)) and climb_up > 0.25 and not bool(sp_pre_cache.get("upper_hit", true)) and bool(sp_pre_cache.get("lower_hit", false)):
			var m_top := _probe_mantle_top_3d(Vector3(player_pos.x, player_pos.y - 1.85, player_pos.z), climb_normal)
			if bool(m_top.get("ok", false)):
				var top_p: Vector3 = m_top["pos"]
				var cur_feet_y := player_pos.y - 1.85
				if cur_feet_y >= climb_top_y - 0.88 and top_p.y >= cur_feet_y - 0.10:
					return _finish_obs_mantle(Vector2(top_p.x, top_p.z), top_p.y, moved)

	var sp_align := _align_climb_to_3d_surface(dt, false, sp_pre_cache)
	if not bool(sp_align.get("ok", false)):
		_climb_air_m += maxf(climb_spd, 0.6) * dt
		if climb_up > 0.1 and climb_is_obs and bool(climb_obs_col.get("climbable", true)):
			var cur_fy := player_pos.y - 1.85
			var air_top := _probe_mantle_top_3d(Vector3(player_pos.x, cur_fy, player_pos.z), climb_normal)
			if bool(air_top.get("ok", false)):
				var tp: Vector3 = air_top["pos"]
				if cur_fy >= climb_top_y - 0.88 and tp.y >= cur_fy - 0.15:
					return _finish_obs_mantle(Vector2(tp.x, tp.z), tp.y, moved)
			elif cur_fy >= climb_top_y - 0.88 and _climb_air_m >= 0.25:
				return _finish_obs_mantle(Vector2(player_pos.x - climb_normal.x * 0.90, player_pos.z - climb_normal.y * 0.90), climb_top_y, moved)
		var max_air := 0.25 if (not climb_is_obs or absf(climb_side) > 0.1) else 0.5
		if _climb_air_m >= max_air:
			loco_state = "walk"
			climb_has_surface = false
			climb_cooldown = 0.35
			return moved

	visual_eye_y = lerpf(visual_eye_y, player_pos.y, minf(1.0, dt * 16.0))
	current_surface = "rock"
	footing_label = "Bolted Climb" if near_crag else ("Wet Climb" if wetness > 0.45 else "Climbing")

	if moving_climb and moved > 0.002:
		var phase_dir := -1.0 if (climb_up < -0.15 and absf(climb_side) < 0.4) else 1.0
		climb_phase += dt * _pace(CLIMB_RHYTHM_FAST if sprinting else CLIMB_RHYTHM) * phase_dir
		climb_accum += moved
		if climb_accum >= 0.65:
			climb_accum = 0.0
			climb_grip_triggered.emit(false)
	return moved

func simulate_walk_step(move_dir: Vector3, dt: float, sprinting: bool, jump_pressed: bool, snow_cover: float = 0.0, dive_pressed: bool = false, wetness: float = 0.0, climb_up: float = 0.0, climb_side: float = 0.0, jump_held: bool = false) -> float:
	blocked_timer = maxf(0.0, blocked_timer - dt)
	climb_cooldown = maxf(0.0, climb_cooldown - dt)
	land_dip = maxf(0.0, land_dip - dt * 1.4)
	_mantle_timer = maxf(0.0, _mantle_timer - dt)
	_last_env_wetness = wetness
	last_hit_kind = ""
	stamina = 100.0
	if jump_pressed:
		jump_buffer = 0.14
	else:
		jump_buffer = maxf(0.0, jump_buffer - dt)

	var eff_sprint := sprinting or run_toggle
	if loco_state == "swim":
		climb_has_surface = false
		_last_climb_input = Vector2.ZERO
		is_running = false
		_update_run_fov(dt, false)
		return _simulate_swim_step(move_dir, dt, eff_sprint, jump_pressed, jump_held or jump_pressed, dive_pressed)
	if loco_state == "climb":
		is_running = false
		_update_run_fov(dt, false)
		return _simulate_climb_step(move_dir, climb_up, climb_side, dt, eff_sprint, jump_pressed, dive_pressed, wetness)
	climb_has_surface = false
	_last_climb_input = Vector2.ZERO

	var feet_y := player_pos.y - 1.85
	var sinfo := terrain_ref.get_surface_info(player_pos.x, player_pos.z)
	var on_br := buildings_ref != null and buildings_ref.is_on_bridge(player_pos.x, player_pos.z)
	var on_bw: bool = ferrata_ref != null and bool(ferrata_ref.is_on_boardwalk(player_pos.x, player_pos.z))
	var on_deck: bool = on_br or on_bw or (buildings_ref != null and buildings_ref.get_walkable_height(player_pos.x, player_pos.z) > -9000.0)
	var has_road := float(sinfo["asphalt"]) > 0.35 or float(sinfo["concrete"]) > 0.35
	var has_dirt := float(sinfo["dirt"]) > 0.35
	var has_animal := float(sinfo["animal"]) > 0.32
	var on_trail: bool = on_deck or has_road or has_dirt or has_animal
	# The real maps keep the raw terrain under trails, so a marked trail may cross very steep spots.
	# Surface pixels are up to 5 m wide there and leave gaps, so ask the trail graph too.
	if not on_trail and trails_ref != null and terrain_ref.is_real_tatry_map():
		on_trail = not trails_ref.get_nearest_route_info(player_pos.x, player_pos.z, 3.0).is_empty()
	var on_real_trail: bool = on_trail and terrain_ref.is_real_tatry_map()
	var wd := float(sinfo["water_depth"])
	var slope_here := float(sinfo["slope_deg"])
	var h_here := float(sinfo["height"])

	var nat_probe := nature_ref.resolve_player_movement(Vector2(player_pos.x, player_pos.z), feet_y, PLAYER_RADIUS) if nature_ref != null else {"brush_drag": 0.0, "support_y": -9999.0}
	var brush_drag := float(nat_probe.get("brush_drag", 0.0))

	var surf_mult := 0.88
	if on_br:
		current_surface = "bridge"
		footing_label = "Bridge"
		surf_mult = 1.16
	elif on_bw:
		current_surface = "bridge"
		footing_label = ferrata_ref.deck_label(player_pos.x, player_pos.z)
		surf_mult = 1.14
	elif on_deck:
		current_surface = "bridge"
		footing_label = "Timber Deck"
		surf_mult = 1.12
	elif has_road:
		current_surface = "road"
		footing_label = "Road"
		surf_mult = 1.20
	elif has_dirt:
		current_surface = "trail"
		footing_label = "Dirt Trail"
		surf_mult = 1.12
	elif has_animal:
		current_surface = "trail"
		footing_label = "Animal Path"
		surf_mult = 1.04
	elif wd > 0.06:
		current_surface = "water"
		footing_label = "Shallows"
		surf_mult = 0.60
	elif snow_cover > 0.45 or (h_here > 48.0 and not (terrain_ref != null and terrain_ref.is_real_tatry_map())):
		current_surface = "snow"
		footing_label = "Snow"
		surf_mult = 0.84
	elif slope_here > 24.0:
		current_surface = "rock"
		footing_label = "Rocky Slope"
		surf_mult = 0.78
	elif brush_drag > 0.25:
		current_surface = "forest"
		footing_label = "Thick Brush"
		surf_mult = 0.64
	else:
		current_surface = "forest"
		footing_label = "Meadow"
		surf_mult = 0.88

	if not on_ground and air_push_vel.length_squared() > 0.01:
		var push_cand := Vector2(
			clampf(player_pos.x + air_push_vel.x * dt, -_play_limit().x, _play_limit().x),
			clampf(player_pos.z + air_push_vel.y * dt, -_play_limit().y, _play_limit().y)
		)
		if in_cave and caves_ref != null:
			var cpush := caves_ref.resolve_player_movement(push_cand, feet_y, PLAYER_RADIUS, current_cave_id)
			push_cand = cpush["pos"]
		else:
			if nature_ref != null:
				push_cand = (nature_ref.resolve_player_movement(push_cand, feet_y, PLAYER_RADIUS))["pos"]
			if buildings_ref != null:
				push_cand = (buildings_ref.resolve_player_movement(push_cand, feet_y, PLAYER_RADIUS))["pos"]
			if ferrata_ref != null:
				push_cand = (_resolve_boardwalks(push_cand, feet_y))["pos"]
			if world_features_ref != null:
				push_cand = world_features_ref.resolve_player_movement(push_cand, PLAYER_RADIUS, feet_y)
		player_pos.x = push_cand.x
		player_pos.z = push_cand.y
		air_push_vel = air_push_vel.lerp(Vector2.ZERO, minf(1.0, dt * 4.5))

	var cave_floor_y := -9999.0
	var cave_ceil_y := 9999.0
	var cave_in_pool := false
	var cave_is_ice := false
	if not in_cave and caves_ref != null:
		var q_init := caves_ref.query_cave(Vector3(player_pos.x, feet_y, player_pos.z))
		if bool(q_init.get("inside", false)) and absf(feet_y - float(q_init["floor_y"])) < 3.4:
			in_cave = true
			current_cave_id = String(q_init.get("cave_id", ""))
			current_cave_name = String(q_init["cave_name"])
			cave_darkness = float(q_init["darkness"])
			cave_floor_y = float(q_init["floor_y"])
			cave_ceil_y = float(q_init["ceil_y"])
			cave_in_pool = bool(q_init["in_pool"])
			cave_is_ice = bool(q_init["is_ice"])
	elif in_cave and caves_ref != null:
		var q_pre := caves_ref.resolve_player_movement(Vector2(player_pos.x, player_pos.z), feet_y, PLAYER_RADIUS, current_cave_id)
		if bool(q_pre["inside"]):
			cave_floor_y = float(q_pre["floor_y"])
			cave_ceil_y = float(q_pre["ceil_y"])
			cave_darkness = float(q_pre["darkness"])
			current_cave_id = String(q_pre.get("cave_id", current_cave_id))
			current_cave_name = String(q_pre["cave_name"])
			cave_in_pool = bool(q_pre["in_pool"])
			cave_is_ice = bool(q_pre["is_ice"])
		else:
			in_cave = false
			current_cave_id = ""
			cave_darkness = 0.0
			current_cave_name = ""

	if in_cave:
		current_surface = "water" if cave_in_pool else ("snow" if cave_is_ice else "rock")
		footing_label = current_cave_name
		surf_mult = 0.78 if cave_in_pool else (0.90 if cave_is_ice else 1.02)

	var moved := 0.0
	var px0 := player_pos.x
	var pz0 := player_pos.z
	if move_dir.length_squared() > 0.0001:
		var m2 := Vector2(move_dir.x, move_dir.z).normalized()
		if not in_cave and climb_cooldown <= 0.0 and ferrata_ref != null:
			if _try_clip_ferrata(m2, 2.15):
				return 0.0
		var ahead_h := cave_floor_y if in_cave else terrain_ref.get_terrain_height(player_pos.x + m2.x * 0.7, player_pos.z + m2.y * 0.7)
		var dir_grade := rad_to_deg(atan2(maxf(0.0, ahead_h - h_here), 0.7)) if not in_cave else 0.0
		var grade_mult := lerpf(1.0, 0.44, clampf((dir_grade - 12.0) / 23.0, 0.0, 1.0)) if (not on_deck and not in_cave) else 1.0
		var base_spd := _pace(RUN if eff_sprint else WALK)
		var spd := base_spd * surf_mult * grade_mult
		var desired_v := m2 * spd
		var traction := 9.5 if (current_surface == "snow" or (current_surface == "rock" and wetness > 0.45)) else 18.0
		walk_vel_xz = walk_vel_xz.lerp(desired_v, minf(1.0, dt * traction))
		var cur_ang := atan2(-walk_vel_xz.x, -walk_vel_xz.y) if walk_vel_xz.length_squared() > 0.1 else avatar_yaw
		var tgt_ang := atan2(-m2.x, -m2.y)
		_turn_bank = lerpf(_turn_bank, clampf(angle_difference(cur_ang, tgt_ang) * 0.55, -0.18, 0.18), minf(1.0, dt * 10.0))
		var eff_spd := maxf(spd * 0.45, walk_vel_xz.length())
		var step_total := eff_spd * dt
		var substeps := clampi(int(ceil(step_total / 0.26)), 1, 6)
		var sub_len := step_total / float(substeps)

		for _s in range(substeps):
			var prev2 := Vector2(player_pos.x, player_pos.z)
			var cand2 := Vector2(
				clampf(prev2.x + m2.x * sub_len, -_play_limit().x, _play_limit().x),
				clampf(prev2.y + m2.y * sub_len, -_play_limit().y, _play_limit().y)
			)
			if not in_cave:
				var chk := _can_step_onto(prev2.x, prev2.y, cand2.x, cand2.y, on_trail, feet_y)
				if not bool(chk["ok"]):
					var tn := terrain_ref.get_terrain_normal(cand2.x, cand2.y)
					var wall_n := Vector2(tn.x, tn.z)
					if wall_n.length_squared() > 0.001:
						wall_n = wall_n.normalized()
						if climb_cooldown <= 0.0 and m2.dot(-wall_n) > 0.58:
							if _try_auto_climb(m2, 0.55):
								return Vector2(player_pos.x - px0, player_pos.z - pz0).length()
						var tangent := m2 - wall_n * m2.dot(wall_n)
						if tangent.length_squared() > 0.04:
							tangent = tangent.normalized() * sub_len * 0.78
							var slide2 := Vector2(clampf(prev2.x + tangent.x, -_play_limit().x, _play_limit().x), clampf(prev2.y + tangent.y, -_play_limit().y, _play_limit().y))
							var slide_chk := _can_step_onto(prev2.x, prev2.y, slide2.x, slide2.y, on_trail, feet_y)
							if bool(slide_chk["ok"]):
								cand2 = slide2
								chk["ok"] = true
					if not bool(chk["ok"]):
						if climb_cooldown <= 0.0 and _try_auto_climb(m2, 0.35):
							return Vector2(player_pos.x - px0, player_pos.z - pz0).length()
						_set_blocked("Steep Cliff", "cliff")
						break

			var resolved := cand2
			var hit_k := ""
			if in_cave and caves_ref != null:
				var cres := caves_ref.resolve_player_movement(resolved, feet_y, PLAYER_RADIUS, current_cave_id)
				resolved = cres["pos"]
				if bool(cres["inside"]):
					cave_floor_y = float(cres["floor_y"])
					cave_ceil_y = float(cres["ceil_y"])
					cave_darkness = float(cres["darkness"])
					current_cave_id = String(cres.get("cave_id", current_cave_id))
					current_cave_name = String(cres["cave_name"])
					cave_in_pool = bool(cres["in_pool"])
					cave_is_ice = bool(cres["is_ice"])
				else:
					in_cave = false
					current_cave_id = ""
					cave_darkness = 0.0
					current_cave_name = ""
			else:
				if caves_ref != null:
					var q_enter := caves_ref.query_cave(Vector3(resolved.x, feet_y, resolved.y))
					if bool(q_enter["inside"]) and absf(feet_y - float(q_enter["floor_y"])) < 3.4:
						in_cave = true
						cave_floor_y = float(q_enter["floor_y"])
						cave_ceil_y = float(q_enter["ceil_y"])
						cave_darkness = float(q_enter["darkness"])
						current_cave_id = String(q_enter.get("cave_id", ""))
						current_cave_name = String(q_enter["cave_name"])
						cave_in_pool = bool(q_enter["in_pool"])
						cave_is_ice = bool(q_enter["is_ice"])
				if not in_cave:
					if nature_ref != null:
						var nres := nature_ref.resolve_player_movement(resolved, feet_y, PLAYER_RADIUS)
						resolved = nres["pos"]
						if String(nres["hit_kind"]) != "":
							hit_k = String(nres["hit_kind"])
					if buildings_ref != null:
						var bres := buildings_ref.resolve_player_movement(resolved, feet_y, PLAYER_RADIUS)
						resolved = bres["pos"]
						if String(bres["hit_kind"]) != "":
							hit_k = String(bres["hit_kind"])
					if ferrata_ref != null:
						var bwres := _resolve_boardwalks(resolved, feet_y)
						resolved = bwres["pos"]
						if String(bwres["hit_kind"]) != "":
							hit_k = String(bwres["hit_kind"])
					if world_features_ref != null:
						resolved = world_features_ref.resolve_player_movement(resolved, PLAYER_RADIUS, feet_y)

					# Reject obstacle push-outs into sheer walls
					var res_br := (buildings_ref != null and buildings_ref.is_on_bridge(resolved.x, resolved.y)) or _get_combined_deck_y(resolved.x, resolved.y) > -9000.0
					if not res_br and not on_trail and not TerrainMath.is_cave_portal_hole(resolved.x, resolved.y) and terrain_ref.get_terrain_slope_deg(resolved.x, resolved.y) > 48.0:
						resolved = prev2
						if hit_k == "":
							hit_k = "cliff"

					if hit_k != "":
						walk_vel_xz = Vector2.ZERO
						if (hit_k == "rock" or hit_k == "cliff") and climb_cooldown <= 0.0:
							if _try_auto_climb(m2, 0.55):
								return Vector2(player_pos.x - px0, player_pos.z - pz0).length()
						var msg_map := {
							"tree": "Blocked: Tree",
							"rock": "Boulder",
							"cliff": "Steep Cliff",
							"log": "Fallen Log (Space Jump)",
							"building": "Blocked: Structure",
							"railing": "Bridge Railing"
						}
						_set_blocked(String(msg_map.get(hit_k, "Blocked")), hit_k)

			player_pos.x = resolved.x
			player_pos.z = resolved.y

		moved = Vector2(player_pos.x - px0, player_pos.z - pz0).length()
	else:
		walk_vel_xz = walk_vel_xz.lerp(Vector2.ZERO, minf(1.0, dt * 14.0))
		_turn_bank = lerpf(_turn_bank, 0.0, minf(1.0, dt * 10.0))
		if not in_cave and on_ground and not on_deck and not on_real_trail and slope_here > 46.0:
			var tn := terrain_ref.get_terrain_normal(player_pos.x, player_pos.z)
			var down2 := Vector2(tn.x, tn.z)
			if down2.length_squared() > 0.001:
				var slide := down2.normalized() * ((slope_here - 44.0) * 0.35 * dt)
				var sp2 := Vector2(clampf(player_pos.x + slide.x, -_play_limit().x, _play_limit().x), clampf(player_pos.z + slide.y, -_play_limit().y, _play_limit().y))
				if nature_ref != null:
					sp2 = (nature_ref.resolve_player_movement(sp2, feet_y, PLAYER_RADIUS))["pos"]
				if buildings_ref != null:
					sp2 = (buildings_ref.resolve_player_movement(sp2, feet_y, PLAYER_RADIUS))["pos"]
				player_pos.x = sp2.x
				player_pos.z = sp2.y
				_set_blocked("Too Steep — Sliding!", "cliff")

	if on_ground:
		var grade := 0.0
		if moved > 0.002 and not in_cave and absf(terrain_ref.get_terrain_height(player_pos.x, player_pos.z) - (player_pos.y - 1.85)) < 0.4:
			var on := walk_vel_xz.normalized() * 0.6
			grade = (terrain_ref.get_terrain_height(player_pos.x + on.x, player_pos.z + on.y) - terrain_ref.get_terrain_height(player_pos.x - on.x, player_pos.z - on.y)) / 1.2
		if gait.advance(dt, moved, grade) > 0:
			footstep_triggered.emit(current_surface)

	var post_nat := nature_ref.resolve_player_movement(Vector2(player_pos.x, player_pos.z), player_pos.y - 1.85, PLAYER_RADIUS) if (not in_cave and nature_ref != null) else {"support_y": -9999.0}
	var deck_y := _get_combined_deck_y(player_pos.x, player_pos.z) if not in_cave else -9999.0
	var gy := cave_floor_y if in_cave else maxf(maxf(terrain_ref.get_terrain_height(player_pos.x, player_pos.z), deck_y), float(post_nat.get("support_y", -9999.0)))
	if not in_cave and terrain_ref.is_water_at(player_pos.x, player_pos.z):
		gy = maxf(gy, terrain_ref.get_water_surface_y(player_pos.x, player_pos.z) - 1.55)
	var eye_min := gy + 1.85

	var was_on_ground := on_ground
	if on_ground:
		coyote_timer = 0.12
	else:
		coyote_timer = maxf(0.0, coyote_timer - dt)

	if jump_buffer > 0.0 and (on_ground or coyote_timer > 0.0):
		var run_jumping := eff_sprint and walk_vel_xz.length() > (8.5 if quick_pace else 2.5)
		vel_y = 9.0 if run_jumping else 8.4
		if run_jumping:
			air_push_vel = walk_vel_xz.normalized() * 1.4
		on_ground = false
		coyote_timer = 0.0
		jump_buffer = 0.0
		jump_triggered.emit("takeoff")

	vel_y -= 21.0 * dt
	player_pos.y += vel_y * dt
	if in_cave and player_pos.y > cave_ceil_y - 0.35:
		player_pos.y = cave_ceil_y - 0.35
		if vel_y > 0.0:
			vel_y = 0.0
	if player_pos.y <= eye_min:
		var impact_v := -vel_y
		player_pos.y = eye_min
		vel_y = 0.0
		on_ground = true
		air_push_vel = Vector2.ZERO
		if not was_on_ground and impact_v > 3.6:
			land_dip = clampf(impact_v * 0.018, 0.04, 0.20)
			jump_triggered.emit("land")
	elif player_pos.y > eye_min + 0.15:
		on_ground = false

	var post_feet := player_pos.y - 1.85
	if not in_cave and nature_ref != null and post_feet < feet_y - 0.005:
		var drop_res := nature_ref.resolve_player_movement(Vector2(player_pos.x, player_pos.z), post_feet, PLAYER_RADIUS)
		var drop_p: Vector2 = drop_res["pos"]
		player_pos.x = clampf(drop_p.x, -_play_limit().x, _play_limit().x)
		player_pos.z = clampf(drop_p.y, -_play_limit().y, _play_limit().y)
		var drop_gy := maxf(terrain_ref.get_terrain_height(player_pos.x, player_pos.z), float(drop_res.get("support_y", -9999.0)))
		if player_pos.y < drop_gy + 1.85:
			player_pos.y = drop_gy + 1.85
			vel_y = 0.0
			on_ground = true

	if headlamp != null:
		headlamp.light_energy = lerpf(headlamp.light_energy, 3.2 * cave_darkness, minf(1.0, dt * 8.0))
	if cave_fill_light != null:
		cave_fill_light.light_energy = lerpf(cave_fill_light.light_energy, 0.85 * cave_darkness, minf(1.0, dt * 8.0))

	if not on_ground:
		footing_label = "Airborne"

	if on_ground:
		visual_eye_y = lerpf(visual_eye_y, player_pos.y, minf(1.0, dt * 18.0))
	else:
		visual_eye_y = player_pos.y

	# Seamless transition from Shallows wading into Deep Water Swimming (only when actually near water surface & not on boulder/deck)
	var wd_post := terrain_ref.get_water_depth(player_pos.x, player_pos.z) if not in_cave else 0.0
	var post_br := (buildings_ref != null and buildings_ref.is_on_bridge(player_pos.x, player_pos.z)) or deck_y > -9000.0
	var post_on_rock := float(post_nat.get("support_y", -9999.0)) > -9000.0
	if not in_cave and not post_br and not post_on_rock and wd_post > 1.15:
		var surf_y := terrain_ref.get_water_surface_y(player_pos.x, player_pos.z)
		if (player_pos.y - 1.85) <= surf_y - 0.85 and vel_y <= 0.5:
			loco_state = "swim"
			gait.reset()
			on_ground = false
			if move_dir.length_squared() > 0.0001:
				swim_vel_xz = Vector2(move_dir.x, move_dir.z).normalized() * _pace(SWIM_FAST if eff_sprint else SWIM) * 0.65
			else:
				swim_vel_xz = Vector2.ZERO
			swim_vel_y = clampf(vel_y * 0.35, -2.2, 0.0)
			vel_y = 0.0
			air_push_vel = Vector2.ZERO
			current_surface = "water"
			footing_label = "Swimming"
			player_pos.y = minf(player_pos.y, surf_y + 0.38)
			_last_stroke_idx = int(floor((swim_phase - 0.30 * TAU) / TAU))
			is_underwater = player_pos.y < surf_y - 0.10
			water_splash_triggered.emit(true)
	is_running = (loco_state == "walk" and on_ground and eff_sprint and move_dir.length_squared() > 0.0001 and moved > 0.002)
	if is_running and blocked_timer <= 0.0:
		footing_label = "Running • " + footing_label
	_update_run_fov(dt, is_running)
	return moved

func _key_held(k: Key) -> bool:
	return Input.is_key_pressed(k) or Input.is_physical_key_pressed(k)

func _update_first_person(dt: float, snow_cover: float = 0.0, wetness: float = 0.0) -> float:
	if _key_held(KEY_Q) or _key_held(KEY_LEFT):
		yaw += dt * 1.9
	if _key_held(KEY_E) or _key_held(KEY_RIGHT):
		yaw -= dt * 1.9
	if _key_held(KEY_PAGEUP) or _key_held(KEY_UP):
		if view_mode == "drone":
			drone_pitch = clampf(drone_pitch - dt * 0.85, 0.06, 1.15)
		else:
			pitch = clampf(pitch + dt * 1.2, -1.28, 1.28)
	if _key_held(KEY_PAGEDOWN) or _key_held(KEY_DOWN):
		if view_mode == "drone":
			drone_pitch = clampf(drone_pitch + dt * 0.85, 0.06, 1.15)
		else:
			pitch = clampf(pitch - dt * 1.2, -1.28, 1.28)

	var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var move := Vector3.ZERO
	var climb_up := 0.0
	var climb_side := 0.0
	if _key_held(KEY_W):
		move += fwd
		climb_up += 1.0
	if _key_held(KEY_S):
		move -= fwd
		climb_up -= 1.0
	if _key_held(KEY_D):
		move += right
		climb_side += 1.0
	if _key_held(KEY_A):
		move -= right
		climb_side -= 1.0

	var sprinting := _key_held(KEY_SHIFT) or run_toggle
	var jump_held := _key_held(KEY_SPACE)
	var jump_just_pressed := jump_held and not _prev_jump_held
	_prev_jump_held = jump_held
	var diving := _key_held(KEY_C) or _key_held(KEY_CTRL)
	var moved := simulate_walk_step(move, dt, sprinting, jump_just_pressed, snow_cover, diving, wetness, climb_up, climb_side, jump_held)

	_last_move_vec = move
	_last_sprinting = sprinting
	var is_moving := move.length_squared() > 0.0001
	var swim_active := swim_vel_xz.length() > 0.45
	if loco_state == "swim":
		if swim_active:
			avatar_yaw = lerp_angle(avatar_yaw, atan2(-swim_vel_xz.x, -swim_vel_xz.y), minf(1.0, dt * 7.5))
	elif loco_state != "climb" and is_moving:
		avatar_yaw = atan2(-move.x, -move.z)

	_sync_avatar(dt, swim_active if loco_state == "swim" else is_moving, sprinting)

	if view_mode == "drone":
		var focus := (_climb_visual_feet + Vector3(0.0, 1.35, 0.0)) if (loco_state == "climb" and climb_has_surface) else Vector3(player_pos.x, visual_eye_y - 0.28, player_pos.z)
		if is_moving and loco_state != "climb":
			focus += move.normalized() * 0.45
		var tgt := _compute_drone_target(focus)
		drone_pos = drone_pos.lerp(tgt["pos"], minf(1.0, dt * 6.5))
		drone_look = drone_look.lerp(tgt["look"], minf(1.0, dt * 9.5))
		# Re-clamp interpolated drone position so fast turns never clip through ridges or cave ceilings
		if in_cave and caves_ref != null:
			var dc := caves_ref.resolve_player_movement(Vector2(drone_pos.x, drone_pos.z), drone_pos.y - 0.5, 0.35, current_cave_id)
			if bool(dc["inside"]):
				drone_pos.x = (dc["pos"] as Vector2).x
				drone_pos.z = (dc["pos"] as Vector2).y
				drone_pos.y = clampf(drone_pos.y, float(dc["floor_y"]) + 0.70, maxf(float(dc["floor_y"]) + 0.71, float(dc["ceil_y"]) - 0.35))
		else:
			drone_pos.y = maxf(drone_pos.y, terrain_ref.get_terrain_height(drone_pos.x, drone_pos.z) + 0.55)
		drone_hover_t += dt
		var hover_y := sin(drone_hover_t * 1.6) * 0.06 if not is_moving else 0.0
		var dyaw := angle_difference(_prev_drone_yaw, yaw)
		_prev_drone_yaw = yaw
		var target_roll := clampf(-dyaw / maxf(dt, 0.01) * 0.04, -0.08, 0.08)
		drone_roll = lerpf(drone_roll, target_roll, minf(1.0, dt * 6.0))
		camera.position = drone_pos + Vector3(0.0, hover_y, 0.0)
		if drone_look.distance_squared_to(camera.position) > 0.001:
			_safe_look_at(camera, drone_look)
			camera.rotate_object_local(Vector3.FORWARD, drone_roll)
	else:
		var cam_off := Vector3.ZERO
		if loco_state == "swim":
			cam_off.y = sin(swim_phase - 0.8) * 0.055 if swim_active else sin(swim_idle_t * 2.0) * 0.028
		elif loco_state == "climb":
			var out_push := 0.18 if climb_is_obs else 0.56
			var c_tang := Vector2(-climb_normal.y, climb_normal.x)
			var sway_amt := cos(climb_phase) * 0.022 if moved > 0.002 else 0.0
			if climb_has_surface:
				var eye_base := _climb_visual_feet + Vector3(0.0, 1.72, 0.0) + climb_surface_normal_3d * 0.14
				camera.position = eye_base + Vector3(c_tang.x * sway_amt, sin(climb_phase) * 0.042 if moved > 0.002 else 0.0, c_tang.y * sway_amt)
				camera.rotation = Vector3(pitch, yaw, 0.0)
				return moved
			cam_off = Vector3(
				climb_normal.x * out_push + c_tang.x * sway_amt,
				sin(climb_phase) * 0.042 if moved > 0.002 else 0.0,
				climb_normal.y * out_push + c_tang.y * sway_amt
			)
		else:
			cam_off.y = -land_dip
			if on_ground: # the head goes up and down once in every step, lowest just after a foot has come down
				cam_off.y -= cos((gait.phase - 0.06) * 2.0 * TAU) * lerpf(0.018, 0.034, gait.run) * gait.weight

		var run_roll := cos(gait.phase * TAU) * 0.008 * gait.run * gait.weight if on_ground else 0.0
		camera.position = Vector3(player_pos.x, visual_eye_y, player_pos.z) + cam_off
		camera.rotation = Vector3(pitch, yaw, run_roll)
	return moved

func _update_architect(dt: float) -> void:
	var fwd := Vector3(-sin(orbit_yaw), 0.0, -cos(orbit_yaw))
	var right := Vector3(cos(orbit_yaw), 0.0, -sin(orbit_yaw))
	var pan := Vector3.ZERO
	if _key_held(KEY_W):
		pan += fwd
	if _key_held(KEY_S):
		pan -= fwd
	if _key_held(KEY_D):
		pan += right
	if _key_held(KEY_A):
		pan -= right
	if _key_held(KEY_Q) or _key_held(KEY_LEFT):
		orbit_yaw += dt * 1.5
	if _key_held(KEY_E) or _key_held(KEY_RIGHT):
		orbit_yaw -= dt * 1.5
	if _key_held(KEY_UP):
		orbit_pitch = clampf(orbit_pitch - dt * 0.9, 0.18, 1.35)
	if _key_held(KEY_DOWN):
		orbit_pitch = clampf(orbit_pitch + dt * 0.9, 0.18, 1.35)

	if pan.length_squared() > 0.0:
		pan = pan.normalized()
		var spd := maxf(28.0, orbit_dist * 0.65)
		var max_pan := _play_limit() - Vector2(20.0, 20.0)
		orbit_target.x = clampf(orbit_target.x + pan.x * spd * dt, -max_pan.x, max_pan.x)
		orbit_target.z = clampf(orbit_target.z + pan.z * spd * dt, -max_pan.y, max_pan.y)

	var tg := terrain_ref.get_terrain_height(orbit_target.x, orbit_target.z)
	orbit_target.y = lerpf(orbit_target.y, tg + 3.0, minf(1.0, dt * 6.0))
	camera.position = _compute_orbit_pos()
	_safe_look_at(camera, orbit_target)
