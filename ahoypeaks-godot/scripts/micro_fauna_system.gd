class_name MicroFaunaSystem
extends Node3D

var wing_mat: ShaderMaterial
var critter_mat: ShaderMaterial
var firefly_mat: ShaderMaterial

var mmi_butterfly: MultiMeshInstance3D
var mmi_dragonfly: MultiMeshInstance3D
var mmi_lizard: MultiMeshInstance3D
var mmi_squirrel: MultiMeshInstance3D
var mmi_rabbit: MultiMeshInstance3D
var mmi_firefly: MultiMeshInstance3D

var mm_butterfly: MultiMesh
var mm_dragonfly: MultiMesh
var mm_lizard: MultiMesh
var mm_squirrel: MultiMesh
var mm_rabbit: MultiMesh
var mm_firefly: MultiMesh

var butterflies: Array[Dictionary] = []
var dragonflies: Array[Dictionary] = []
var lizards: Array[Dictionary] = []
var squirrels: Array[Dictionary] = []
var rabbits: Array[Dictionary] = []
var fireflies: Array[Dictionary] = []

var terrain_ref: TerrainSystem
var water_error_count := 0

func setup(terrain: TerrainSystem, nature: NatureSystem) -> void:
	terrain_ref = terrain
	_init_materials()

	var rng := RandomNumberGenerator.new()
	rng.seed = 67419
	var world_aabb := AABB(Vector3(-TerrainMath.HALF_WORLD, -10.0, -TerrainMath.HALF_WORLD), Vector3(TerrainMath.WORLD_SIZE, 180.0, TerrainMath.WORLD_SIZE))

	# 1. Butterflies (180)
	var b_pair := _create_mm(180, _make_butterfly_mesh(), wing_mat, false, 58.0, world_aabb)
	mm_butterfly = b_pair["mm"]
	mmi_butterfly = b_pair["mmi"]
	_spawn_butterflies(rng, 180)

	# 2. Dragonflies (85)
	var d_pair := _create_mm(85, _make_dragonfly_mesh(), wing_mat, false, 56.0, world_aabb)
	mm_dragonfly = d_pair["mm"]
	mmi_dragonfly = d_pair["mmi"]
	_spawn_dragonflies(rng, 85)

	# 3. Alpine Lizards (80)
	var l_pair := _create_mm(80, _make_lizard_mesh(), critter_mat, true, 48.0, world_aabb)
	mm_lizard = l_pair["mm"]
	mmi_lizard = l_pair["mmi"]
	_spawn_lizards(rng, 80, nature)

	# 4. Red Squirrels (68)
	var s_pair := _create_mm(68, _make_squirrel_mesh(), critter_mat, true, 62.0, world_aabb)
	mm_squirrel = s_pair["mm"]
	mmi_squirrel = s_pair["mmi"]
	_spawn_squirrels(rng, 68)

	# 5. Alpine Rabbits (52)
	var r_pair := _create_mm(52, _make_rabbit_mesh(), critter_mat, true, 66.0, world_aabb)
	mm_rabbit = r_pair["mm"]
	mmi_rabbit = r_pair["mmi"]
	_spawn_rabbits(rng, 52)

	# 6. Twilight Fireflies (160)
	var f_pair := _create_mm(160, _make_firefly_mesh(), firefly_mat, false, 68.0, world_aabb)
	mm_firefly = f_pair["mm"]
	mmi_firefly = f_pair["mmi"]
	_spawn_fireflies(rng, 160)

	update_fauna(0.016, 0.0, Vector3(9999.0, 0.0, 9999.0), {"rain_amount": 0.0, "snow_amount": 0.0}, 10.2)

func _init_materials() -> void:
	wing_mat = ShaderMaterial.new()
	wing_mat.shader = load("res://shaders/insect_wing.gdshader")

	critter_mat = ShaderMaterial.new()
	critter_mat.shader = load("res://shaders/critter_motion.gdshader")

	firefly_mat = ShaderMaterial.new()
	firefly_mat.shader = load("res://shaders/firefly_glow.gdshader")

func _create_mm(count: int, mesh: Mesh, mat: Material, cast_shadow: bool, vis_end: float, aabb: AABB) -> Dictionary:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.instance_count = count
	mm.mesh = mesh
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if vis_end > 0.0:
		# Note: Godot measures visibility_range_end from node origin (0,0,0), not per-instance.
		# Keep world-spanning micro-fauna active across all trails/lakes without origin culling.
		mmi.visibility_range_end = 0.0
	mmi.custom_aabb = aabb
	add_child(mmi)
	return {"mm": mm, "mmi": mmi}

func _spawn_butterflies(rng: RandomNumberGenerator, target: int) -> void:
	var palettes := [
		Color(1.0, 0.52, 0.10), # Monarch orange
		Color(1.0, 0.90, 0.18), # Swallowtail gold
		Color(0.24, 0.78, 1.0) # Morpho alpine blue
	]
	var count := 0
	for _a in range(5000):
		var near_trail := count < 28
		var x := rng.randf_range(16.0, 46.0) if near_trail else rng.randf_range(-385.0, 385.0)
		var z := rng.randf_range(58.0, 108.0) if near_trail else rng.randf_range(-240.0, 365.0)
		if terrain_ref.is_water_at(x, z):
			continue
		var gy := terrain_ref.get_terrain_height(x, z)
		if gy < TerrainMath.WATER_Y + 0.5 or gy > 26.0 or terrain_ref.get_terrain_slope_deg(x, z) > 25.0:
			continue
		var home := Vector3(x, gy + rng.randf_range(0.75, 1.85), z)
		var phase := rng.randf_range(0.0, TAU)
		var rad := rng.randf_range(2.2, 5.2)
		var init_pos := Vector3(
			home.x + sin(phase) * rad * 0.65,
			home.y + sin(phase * 1.4) * 0.35,
			home.z + cos(phase * 1.2) * rad * 0.55
		)
		var gy_init := terrain_ref.get_terrain_height(init_pos.x, init_pos.z)
		init_pos.y = clampf(init_pos.y, gy_init + 0.45, maxf(gy_init + 0.55, home.y + 1.5))
		var pal: Color = palettes[count % palettes.size()]
		mm_butterfly.set_instance_color(count, pal.lerp(Color.WHITE, rng.randf_range(0.0, 0.10)))
		butterflies.append({
			"idx": count,
			"pos": init_pos,
			"home": home,
			"yaw": rng.randf_range(0.0, TAU),
			"phase": phase,
			"freq": rng.randf_range(11.0, 16.0),
			"scale": rng.randf_range(0.68, 0.96),
			"rad": rad,
			"speed": rng.randf_range(1.1, 1.9),
			"flee_t": 0.0
		})
		count += 1
		if count >= target:
			break
	mm_butterfly.visible_instance_count = count

func _spawn_dragonflies(rng: RandomNumberGenerator, target: int) -> void:
	var palettes := [
		Color(0.20, 0.90, 0.98),
		Color(0.28, 0.94, 0.54),
		Color(0.36, 0.68, 1.0)
	]
	var count := 0
	for _a in range(4500):
		var in_cove := count < 24
		var x: float
		var z: float
		if in_cove:
			x = rng.randf_range(-44.0, 44.0)
			z = rng.randf_range(-16.0, 42.0)
		elif count < 44:
			z = rng.randf_range(46.0, 82.0)
			x = TerrainMath.river_center_x(z) + rng.randf_range(-TerrainMath.river_half_width(z) * 0.9, TerrainMath.river_half_width(z) * 0.9)
		else:
			z = rng.randf_range(-20.0, 185.0)
			x = (TerrainMath.river_center_x(z) + rng.randf_range(-9.0, 9.0)) if z > 35.0 else rng.randf_range(-52.0, 52.0)
		if terrain_ref.get_water_depth(x, z) < 0.12:
			continue
		var wy := terrain_ref.get_water_surface_y(x, z)
		var home := Vector3(x, wy + rng.randf_range(0.35, 1.25), z)
		mm_dragonfly.set_instance_color(count, palettes[count % palettes.size()])
		dragonflies.append({
			"idx": count,
			"pos": home,
			"home": home,
			"target": home,
			"yaw": rng.randf_range(0.0, TAU),
			"phase": rng.randf_range(0.0, TAU),
			"freq": rng.randf_range(26.0, 34.0),
			"scale": rng.randf_range(1.15, 1.60),
			"timer": rng.randf_range(0.4, 2.2),
			"state": "hover"
		})
		count += 1
		if count >= target:
			break
	mm_dragonfly.visible_instance_count = count

func _spawn_lizards(rng: RandomNumberGenerator, target: int, nature: NatureSystem) -> void:
	var palettes := [
		Color(0.30, 0.92, 0.28), # Emerald alpine lizard
		Color(0.84, 0.66, 0.32), # Warm granite skink
		Color(0.42, 0.84, 0.36)
	]
	var spots: Array = nature.get_sunny_boulder_spots(terrain_ref, 45)
	var count := 0
	for s_var in spots:
		if count >= mini(40, target):
			break
		var sp: Dictionary = s_var
		var bx := float(sp["x"])
		var by := float(sp["y"]) - 0.015
		var bz := float(sp["z"])
		var br := float(sp["r"])
		var pos := Vector3(bx, by, bz)
		mm_lizard.set_instance_color(count, palettes[count % palettes.size()])
		lizards.append({
			"idx": count,
			"pos": pos,
			"home": Vector3(bx, by, bz),
			"target": pos,
			"on_boulder": true,
			"boulder_r": br,
			"yaw": rng.randf_range(0.0, TAU),
			"phase": rng.randf_range(0.0, TAU),
			"scale": rng.randf_range(1.05, 1.38),
			"state": "bask",
			"timer": rng.randf_range(4.0, 8.0),
			"spd": 0.0
		})
		count += 1

	for _a in range(3600):
		if count >= target:
			break
		var x := rng.randf_range(-140.0, 140.0)
		var z := rng.randf_range(-90.0, 145.0)
		if terrain_ref.is_water_at(x, z):
			continue
		var gy := terrain_ref.get_terrain_height(x, z)
		var sl := terrain_ref.get_terrain_slope_deg(x, z)
		if gy < TerrainMath.WATER_Y + 0.45 or gy > 32.0 or sl < 6.0 or sl > 32.0:
			continue
		var pos := Vector3(x, gy, z)
		mm_lizard.set_instance_color(count, palettes[count % palettes.size()])
		lizards.append({
			"idx": count,
			"pos": pos,
			"home": pos,
			"target": pos,
			"on_boulder": false,
			"boulder_r": 0.0,
			"yaw": rng.randf_range(0.0, TAU),
			"phase": rng.randf_range(0.0, TAU),
			"scale": rng.randf_range(0.90, 1.25),
			"state": "bask",
			"timer": rng.randf_range(2.0, 5.5),
			"spd": 0.0
		})
		count += 1
	mm_lizard.visible_instance_count = count

func _spawn_squirrels(rng: RandomNumberGenerator, target: int) -> void:
	var palettes := [
		Color(0.38, 0.22, 0.12),
		Color(0.32, 0.24, 0.17),
		Color(0.42, 0.26, 0.14)
	]
	var count := 0
	for _a in range(4200):
		var near_glade := count < 10
		var x := rng.randf_range(12.0, 48.0) if near_glade else rng.randf_range(-175.0, 175.0)
		var z := rng.randf_range(62.0, 88.0) if near_glade else rng.randf_range(-120.0, 175.0)
		if terrain_ref.is_water_at(x, z):
			continue
		var gy := terrain_ref.get_terrain_height(x, z)
		if gy < TerrainMath.WATER_Y + 1.2 or gy > 30.0 or terrain_ref.get_terrain_slope_deg(x, z) > 24.0:
			continue
		var pos := Vector3(x, gy, z)
		mm_squirrel.set_instance_color(count, palettes[count % palettes.size()])
		squirrels.append({
			"idx": count,
			"pos": pos,
			"home": pos,
			"target": pos,
			"yaw": rng.randf_range(0.0, TAU),
			"phase": rng.randf_range(0.0, TAU),
			"scale": rng.randf_range(0.55, 0.72),
			"state": "pause",
			"timer": rng.randf_range(0.6, 2.8),
			"spd": 0.0
		})
		count += 1
		if count >= target:
			break
	mm_squirrel.visible_instance_count = count

func _spawn_rabbits(rng: RandomNumberGenerator, target: int) -> void:
	var palettes := [
		Color(0.46, 0.42, 0.36),
		Color(0.38, 0.35, 0.30),
		Color(0.52, 0.47, 0.40)
	]
	var count := 0
	for _a in range(4200):
		var near_meadow := count < 10
		var x := rng.randf_range(8.0, 48.0) if near_meadow else rng.randf_range(-165.0, 165.0)
		var z := rng.randf_range(48.0, 88.0) if near_meadow else rng.randf_range(-90.0, 175.0)
		if terrain_ref.is_water_at(x, z):
			continue
		var gy := terrain_ref.get_terrain_height(x, z)
		if gy < TerrainMath.WATER_Y + 0.9 or gy > 24.0 or terrain_ref.get_terrain_slope_deg(x, z) > 18.0:
			continue
		var pos := Vector3(x, gy, z)
		mm_rabbit.set_instance_color(count, palettes[count % palettes.size()])
		rabbits.append({
			"idx": count,
			"pos": pos,
			"home": pos,
			"target": pos,
			"yaw": rng.randf_range(0.0, TAU),
			"phase": rng.randf_range(0.0, TAU),
			"hop_phase": 0.0,
			"scale": rng.randf_range(0.58, 0.76),
			"state": "graze",
			"timer": rng.randf_range(0.8, 3.4),
			"spd": 0.0
		})
		count += 1
		if count >= target:
			break
	mm_rabbit.visible_instance_count = count

func _spawn_fireflies(rng: RandomNumberGenerator, target: int) -> void:
	var count := 0
	for _a in range(3200):
		var near_glade := count < 50
		var x := rng.randf_range(-24.0, 28.0) if near_glade else rng.randf_range(-160.0, 160.0)
		var z := rng.randf_range(34.0, 68.0) if near_glade else rng.randf_range(-95.0, 175.0)
		var gy := terrain_ref.get_terrain_height(x, z)
		var base_y := maxf(gy, terrain_ref.get_water_surface_y(x, z) if terrain_ref.is_water_at(x, z) else gy)
		if base_y > 24.0:
			continue
		var home := Vector3(x, base_y + rng.randf_range(0.75, 2.2), z)
		mm_firefly.set_instance_color(count, Color(0.95, 1.0, 0.42))
		fireflies.append({
			"idx": count,
			"home": home,
			"phase": rng.randf_range(0.0, TAU),
			"scale": rng.randf_range(0.95, 1.45)
		})
		count += 1
		if count >= target:
			break
	mm_firefly.visible_instance_count = count

func _smooth_lin(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(edge1 - edge0, 0.001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

func update_fauna(dt: float, elapsed: float, player_pos: Vector3, weather_state: Dictionary, time_of_day: float) -> void:
	if terrain_ref == null:
		return
	var clamp_dt := minf(dt, 0.05)
	var rain_or_snow := float(weather_state.get("rain_amount", 0.0)) > 0.35 or float(weather_state.get("snow_amount", 0.0)) > 0.35
	var is_day := time_of_day >= 6.0 and time_of_day <= 18.2
	var dusk := _smooth_lin(17.6, 18.6, time_of_day)
	var dawn := 1.0 - _smooth_lin(5.4, 6.4, time_of_day)
	var night_glow := clampf(maxf(dusk, dawn), 0.0, 1.0) * (1.0 - float(weather_state.get("rain_amount", 0.0)) * 0.85)

	wing_mat.set_shader_parameter("u_time", elapsed)
	critter_mat.set_shader_parameter("u_time", elapsed)
	firefly_mat.set_shader_parameter("u_time", elapsed)
	firefly_mat.set_shader_parameter("u_night_glow", night_glow)

	var insects_vis := is_day and not rain_or_snow
	mmi_butterfly.visible = insects_vis
	mmi_dragonfly.visible = insects_vis
	mmi_firefly.visible = night_glow > 0.02

	water_error_count = 0

	if insects_vis:
		_update_butterflies(clamp_dt, elapsed, player_pos)
		_update_dragonflies(clamp_dt, player_pos)
	_update_lizards(clamp_dt, player_pos)
	_update_squirrels(clamp_dt, player_pos)
	_update_rabbits(clamp_dt, player_pos)
	if mmi_firefly.visible:
		_update_fireflies(elapsed)

func _update_butterflies(dt: float, elapsed: float, player_pos: Vector3) -> void:
	var init_pass := player_pos.x > 9000.0
	for b_var in butterflies:
		var b: Dictionary = b_var
		var idx := int(b["idx"])
		var home: Vector3 = b["home"]
		var pos: Vector3 = b["pos"]
		if not init_pass and Vector2(pos.x - player_pos.x, pos.z - player_pos.z).length_squared() > 68.0 * 68.0:
			continue
		var phase := float(b["phase"])
		var rad := float(b["rad"])
		var orbit := Vector3(
			home.x + sin(elapsed * 0.42 + phase) * rad * 0.65,
			home.y + sin(elapsed * 1.65 + phase * 1.4) * 0.35,
			home.z + cos(elapsed * 0.34 + phase * 1.2) * rad * 0.55
		)
		var to_p := Vector2(pos.x - player_pos.x, pos.z - player_pos.z)
		var flee_v := Vector3.ZERO
		var freq := float(b["freq"])
		if to_p.length() < 3.4 and absf(pos.y - player_pos.y) < 3.0:
			var away := Vector2(0.0, 1.0) if to_p.length_squared() < 0.001 else to_p.normalized()
			flee_v = Vector3(away.x, 0.55, away.y) * 2.8
			freq *= 1.35
		var desired := (orbit - pos) * 1.6 + flee_v
		var spd := minf(desired.length(), 3.6)
		if desired.length_squared() > 0.001:
			var dir := desired.normalized()
			pos += dir * spd * dt
			var tyaw := atan2(dir.x, dir.z)
			b["yaw"] = lerp_angle(float(b["yaw"]), tyaw, minf(1.0, dt * 6.5))
		var gy := terrain_ref.get_terrain_height(pos.x, pos.z)
		var floor_y := maxf(gy, terrain_ref.get_water_surface_y(pos.x, pos.z)) if terrain_ref.is_water_at(pos.x, pos.z) else gy
		pos.y = clampf(pos.y, floor_y + 0.35, floor_y + 3.2)
		b["pos"] = pos
		var yaw := float(b["yaw"])
		var fwd := Vector3(sin(yaw), 0.14, cos(yaw)).normalized()
		var xf := Transform3D(Basis.looking_at(-fwd, Vector3.UP).scaled(Vector3.ONE * float(b["scale"])), pos)
		mm_butterfly.set_instance_transform(idx, xf)
		mm_butterfly.set_instance_custom_data(idx, Color(phase, freq, 1.15, 0.0))

func _update_dragonflies(dt: float, player_pos: Vector3) -> void:
	var init_pass := player_pos.x > 9000.0
	for d_var in dragonflies:
		var d: Dictionary = d_var
		var idx := int(d["idx"])
		var pos: Vector3 = d["pos"]
		if not init_pass and Vector2(pos.x - player_pos.x, pos.z - player_pos.z).length_squared() > 68.0 * 68.0:
			continue
		var home: Vector3 = d["home"]
		var target: Vector3 = d["target"]
		var phase := float(d["phase"])
		var t_rem := float(d["timer"]) - dt

		var to_p := Vector2(pos.x - player_pos.x, pos.z - player_pos.z)
		if to_p.length() < 3.5:
			var away := Vector2(1.0, 0.0) if to_p.length_squared() < 0.001 else to_p.normalized()
			var cand := Vector2(home.x + away.x * 4.5, home.z + away.y * 4.5)
			if terrain_ref.is_water_at(cand.x, cand.y):
				target = Vector3(cand.x, terrain_ref.get_water_surface_y(cand.x, cand.y) + 0.75, cand.y)
				d["state"] = "dart"
				t_rem = 1.1

		if String(d["state"]) == "hover":
			if t_rem <= 0.0:
				var step_i := int(d.get("step_i", 0)) + 1
				d["step_i"] = step_i
				var ang := float(idx) * 2.39996 + float(step_i) * 1.61803 + phase
				var cx := home.x + cos(ang) * 4.8
				var cz := home.z + sin(ang) * 4.8
				if terrain_ref.is_water_at(cx, cz):
					target = Vector3(cx, terrain_ref.get_water_surface_y(cx, cz) + 0.55 + absf(sin(phase)) * 0.55, cz)
					d["state"] = "dart"
					t_rem = 1.4
				else:
					t_rem = 0.5
		else:
			var delta := target - pos
			if delta.length() < 0.25 or t_rem <= 0.0:
				d["state"] = "hover"
				t_rem = 1.4 + fmod(phase, 1.6)
			else:
				var dir := delta.normalized()
				pos += dir * 5.8 * dt
				d["yaw"] = lerp_angle(float(d["yaw"]), atan2(dir.x, dir.z), minf(1.0, dt * 10.0))

		d["pos"] = pos
		d["target"] = target
		d["timer"] = t_rem
		var yaw := float(d["yaw"])
		var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
		var xf := Transform3D(Basis.looking_at(-fwd, Vector3.UP).scaled(Vector3.ONE * float(d["scale"])), pos)
		mm_dragonfly.set_instance_transform(idx, xf)
		mm_dragonfly.set_instance_custom_data(idx, Color(phase, float(d["freq"]), 0.44, 0.0))

func _update_lizards(dt: float, player_pos: Vector3) -> void:
	var init_pass := player_pos.x > 9000.0
	for l_var in lizards:
		var l: Dictionary = l_var
		var idx := int(l["idx"])
		var pos: Vector3 = l["pos"]
		if not init_pass and Vector2(pos.x - player_pos.x, pos.z - player_pos.z).length_squared() > 60.0 * 60.0:
			continue
		var home: Vector3 = l["home"]
		var target: Vector3 = l["target"]
		var on_boulder := bool(l["on_boulder"])
		var br := float(l["boulder_r"])
		var phase := float(l["phase"])
		var t_rem := float(l["timer"]) - dt

		var rel_p := Vector2(pos.x - player_pos.x, pos.z - player_pos.z)
		var dp := rel_p.length()
		if dp < 5.2 and String(l["state"]) == "bask":
			l["state"] = "scurry"
			t_rem = 0.85
			var away := Vector2(1.0, 0.0) if dp < 0.001 else (rel_p / dp)
			if on_boulder:
				var cap := away * minf(br * 0.42, 0.45)
				var dome := minf((cap.length_squared() / maxf(br * br, 0.25)) * 0.06, 0.06)
				target = Vector3(home.x + cap.x, home.y - dome, home.z + cap.y)
			else:
				var nx := pos.x + away.x * 2.6
				var nz := pos.z + away.y * 2.6
				if not terrain_ref.is_water_at(nx, nz):
					target = Vector3(nx, terrain_ref.get_terrain_height(nx, nz), nz)

		var cur_spd := 0.0
		if String(l["state"]) == "bask":
			if t_rem <= 0.0:
				var step_i := int(l.get("step_i", 0)) + 1
				l["step_i"] = step_i
				l["state"] = "scurry"
				t_rem = 0.9
				var ang := phase + float(idx) * 2.39996 + float(step_i) * 1.61803
				if on_boulder:
					var cap := Vector2(cos(ang), sin(ang)) * minf(br * 0.35, 0.35)
					var dome := minf((cap.length_squared() / maxf(br * br, 0.25)) * 0.06, 0.06)
					target = Vector3(home.x + cap.x, home.y - dome, home.z + cap.y)
				else:
					var nx := home.x + cos(ang) * 2.2
					var nz := home.z + sin(ang) * 2.2
					if not terrain_ref.is_water_at(nx, nz):
						target = Vector3(nx, terrain_ref.get_terrain_height(nx, nz), nz)
		else:
			var d2 := Vector2(target.x - pos.x, target.z - pos.z)
			if d2.length() < 0.08 or t_rem <= 0.0:
				l["state"] = "bask"
				t_rem = 3.2 + fmod(phase, 3.5)
			else:
				cur_spd = 3.2
				var dir2 := d2.normalized()
				var step := minf(d2.length(), cur_spd * dt)
				var next_x := pos.x + dir2.x * step
				var next_z := pos.z + dir2.y * step
				if on_boulder:
					pos.x = next_x
					pos.z = next_z
					var rel := Vector2(pos.x - home.x, pos.z - home.z)
					var max_r := minf(br * 0.45, 0.48)
					if rel.length() > max_r:
						rel = rel.normalized() * max_r
						pos.x = home.x + rel.x
						pos.z = home.z + rel.y
					pos.y = home.y - minf((rel.length_squared() / maxf(br * br, 0.25)) * 0.06, 0.06)
					l["yaw"] = lerp_angle(float(l["yaw"]), atan2(dir2.x, dir2.y), minf(1.0, dt * 12.0))
				elif not terrain_ref.is_water_at(next_x, next_z):
					pos.x = next_x
					pos.z = next_z
					pos.y = terrain_ref.get_terrain_height(pos.x, pos.z)
					l["yaw"] = lerp_angle(float(l["yaw"]), atan2(dir2.x, dir2.y), minf(1.0, dt * 12.0))
				else:
					l["state"] = "bask"
					t_rem = 1.2

		if terrain_ref.is_water_at(pos.x, pos.z):
			water_error_count += 1
		l["pos"] = pos
		l["target"] = target
		l["timer"] = t_rem
		l["spd"] = cur_spd

		var yaw := float(l["yaw"])
		var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
		var basis := Basis.looking_at(-fwd, Vector3.UP)
		if not on_boulder:
			var nrm := terrain_ref.get_terrain_normal(pos.x, pos.z)
			var up_n := nrm.normalized() if nrm.length_squared() > 0.01 else Vector3.UP
			var up_cross := up_n.cross(fwd)
			var right := up_cross.normalized() if up_cross.length_squared() > 1e-6 else Vector3.RIGHT
			var aligned_fwd := right.cross(up_n).normalized()
			basis = Basis(right, up_n, aligned_fwd)
		var xf := Transform3D(basis.scaled(Vector3.ONE * float(l["scale"])), pos)
		mm_lizard.set_instance_transform(idx, xf)
		mm_lizard.set_instance_custom_data(idx, Color(phase, cur_spd, 0.0, 0.0))

func _update_squirrels(dt: float, player_pos: Vector3) -> void:
	var init_pass := player_pos.x > 9000.0
	for s_var in squirrels:
		var s: Dictionary = s_var
		var idx := int(s["idx"])
		var pos: Vector3 = s["pos"]
		if not init_pass and Vector2(pos.x - player_pos.x, pos.z - player_pos.z).length_squared() > 70.0 * 70.0:
			continue
		var home: Vector3 = s["home"]
		var target: Vector3 = s["target"]
		var phase := float(s["phase"])
		var t_rem := float(s["timer"]) - dt

		var to_p := Vector2(pos.x - player_pos.x, pos.z - player_pos.z)
		if to_p.length() < 6.5:
			var away := Vector2(1.0, 0.0) if to_p.length_squared() < 0.001 else to_p.normalized()
			var nx := clampf(pos.x + away.x * 5.0, -TerrainMath.PLAY_LIMIT, TerrainMath.PLAY_LIMIT)
			var nz := clampf(pos.z + away.y * 5.0, -TerrainMath.PLAY_LIMIT, TerrainMath.PLAY_LIMIT)
			if not terrain_ref.is_water_at(nx, nz) and terrain_ref.get_terrain_slope_deg(nx, nz) < 30.0:
				target = Vector3(nx, terrain_ref.get_terrain_height(nx, nz), nz)
				s["state"] = "scurry"
				t_rem = 1.2

		var cur_spd := 0.0
		if String(s["state"]) == "pause":
			if t_rem <= 0.0:
				var step_i := int(s.get("step_i", 0)) + 1
				s["step_i"] = step_i
				var ang := phase + float(idx) * 2.39996 + float(step_i) * 1.61803
				var nx := home.x + cos(ang) * 4.5
				var nz := home.z + sin(ang) * 4.5
				if not terrain_ref.is_water_at(nx, nz) and terrain_ref.get_terrain_slope_deg(nx, nz) < 28.0:
					target = Vector3(nx, terrain_ref.get_terrain_height(nx, nz), nz)
					s["state"] = "scurry"
					t_rem = 1.6
				else:
					t_rem = 0.5
		else:
			var d2 := Vector2(target.x - pos.x, target.z - pos.z)
			if d2.length() < 0.25 or t_rem <= 0.0:
				s["state"] = "pause"
				t_rem = 1.4 + fmod(phase, 2.0)
			else:
				cur_spd = 4.4
				var dir2 := d2.normalized()
				var step := minf(d2.length(), cur_spd * dt)
				var nx := pos.x + dir2.x * step
				var nz := pos.z + dir2.y * step
				if not terrain_ref.is_water_at(nx, nz) and terrain_ref.get_terrain_slope_deg(nx, nz) < 32.0:
					pos.x = nx
					pos.z = nz
					pos.y = terrain_ref.get_terrain_height(nx, nz)
					s["yaw"] = lerp_angle(float(s["yaw"]), atan2(dir2.x, dir2.y), minf(1.0, dt * 11.0))
				else:
					s["state"] = "pause"
					t_rem = 1.0

		if terrain_ref.is_water_at(pos.x, pos.z):
			water_error_count += 1
		s["pos"] = pos
		s["target"] = target
		s["timer"] = t_rem
		s["spd"] = cur_spd

		var yaw := float(s["yaw"])
		var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
		var xf := Transform3D(Basis.looking_at(-fwd, Vector3.UP).scaled(Vector3.ONE * float(s["scale"])), pos)
		mm_squirrel.set_instance_transform(idx, xf)
		mm_squirrel.set_instance_custom_data(idx, Color(phase, cur_spd, 1.0, 0.0))

func _update_rabbits(dt: float, player_pos: Vector3) -> void:
	var init_pass := player_pos.x > 9000.0
	for r_var in rabbits:
		var r: Dictionary = r_var
		var idx := int(r["idx"])
		var pos: Vector3 = r["pos"]
		if not init_pass and Vector2(pos.x - player_pos.x, pos.z - player_pos.z).length_squared() > 74.0 * 74.0:
			continue
		var home: Vector3 = r["home"]
		var target: Vector3 = r["target"]
		var phase := float(r["phase"])
		var hop_phase := float(r["hop_phase"])
		var t_rem := float(r["timer"]) - dt

		var to_p := Vector2(pos.x - player_pos.x, pos.z - player_pos.z)
		if to_p.length() < 8.0:
			var away := Vector2(0.0, 1.0) if to_p.length_squared() < 0.001 else to_p.normalized()
			var nx := clampf(pos.x + away.x * 7.5, -TerrainMath.PLAY_LIMIT, TerrainMath.PLAY_LIMIT)
			var nz := clampf(pos.z + away.y * 7.5, -TerrainMath.PLAY_LIMIT, TerrainMath.PLAY_LIMIT)
			if not terrain_ref.is_water_at(nx, nz) and terrain_ref.get_terrain_slope_deg(nx, nz) < 26.0:
				target = Vector3(nx, terrain_ref.get_terrain_height(nx, nz), nz)
				r["state"] = "hop"
				t_rem = 1.8

		var cur_spd := 0.0
		var hop_y := 0.0
		var pitch_tilt := 0.0
		if String(r["state"]) == "graze":
			hop_phase = 0.0
			if t_rem <= 0.0:
				var step_i := int(r.get("step_i", 0)) + 1
				r["step_i"] = step_i
				var ang := phase + float(idx) * 2.39996 + float(step_i) * 1.61803
				var nx := home.x + cos(ang) * 5.8
				var nz := home.z + sin(ang) * 5.8
				if not terrain_ref.is_water_at(nx, nz) and terrain_ref.get_terrain_slope_deg(nx, nz) < 24.0:
					target = Vector3(nx, terrain_ref.get_terrain_height(nx, nz), nz)
					r["state"] = "hop"
					t_rem = 1.9
				else:
					t_rem = 0.5
		else:
			var d2 := Vector2(target.x - pos.x, target.z - pos.z)
			if d2.length() < 0.30 or t_rem <= 0.0:
				r["state"] = "graze"
				t_rem = 2.2 + fmod(phase, 2.4)
			else:
				cur_spd = 4.2
				hop_phase += dt * 7.8
				hop_y = absf(sin(hop_phase)) * 0.34
				pitch_tilt = cos(hop_phase) * 0.28
				var dir2 := d2.normalized()
				var step := minf(d2.length(), cur_spd * dt)
				var nx := pos.x + dir2.x * step
				var nz := pos.z + dir2.y * step
				if not terrain_ref.is_water_at(nx, nz) and terrain_ref.get_terrain_slope_deg(nx, nz) < 28.0:
					pos.x = nx
					pos.z = nz
					pos.y = terrain_ref.get_terrain_height(nx, nz)
					r["yaw"] = lerp_angle(float(r["yaw"]), atan2(dir2.x, dir2.y), minf(1.0, dt * 9.0))
				else:
					r["state"] = "graze"
					t_rem = 1.2

		if terrain_ref.is_water_at(pos.x, pos.z):
			water_error_count += 1
		r["pos"] = pos
		r["target"] = target
		r["timer"] = t_rem
		r["hop_phase"] = hop_phase
		r["spd"] = cur_spd

		var yaw := float(r["yaw"])
		var safe_pitch := clampf(pitch_tilt, -0.85, 0.85)
		var fwd := Vector3(sin(yaw), safe_pitch, cos(yaw)).normalized()
		var xf := Transform3D(Basis.looking_at(-fwd, Vector3.UP).scaled(Vector3.ONE * float(r["scale"])), pos + Vector3(0.0, hop_y, 0.0))
		mm_rabbit.set_instance_transform(idx, xf)
		mm_rabbit.set_instance_custom_data(idx, Color(phase, cur_spd, 1.0, 0.0))

func _update_fireflies(elapsed: float) -> void:
	for f_var in fireflies:
		var f: Dictionary = f_var
		var idx := int(f["idx"])
		var home: Vector3 = f["home"]
		var phase := float(f["phase"])
		var p := Vector3(
			home.x + sin(elapsed * 0.72 + phase) * 1.4,
			home.y + cos(elapsed * 1.15 + phase * 1.3) * 0.45,
			home.z + sin(elapsed * 0.58 + phase * 2.1) * 1.4
		)
		var xf := Transform3D(Basis().scaled(Vector3.ONE * float(f["scale"])), p)
		mm_firefly.set_instance_transform(idx, xf)
		mm_firefly.set_instance_custom_data(idx, Color(phase, 0.0, 0.0, 0.0))

func get_fauna_summary() -> Dictionary:
	return {
		"butterflies": butterflies.size(),
		"dragonflies": dragonflies.size(),
		"lizards": lizards.size(),
		"squirrels": squirrels.size(),
		"rabbits": rabbits.size(),
		"fireflies": fireflies.size(),
		"total": butterflies.size() + dragonflies.size() + lizards.size() + squirrels.size() + rabbits.size() + fireflies.size(),
		"water_errors": water_error_count,
		"butterflies_vis": mmi_butterfly.visible if mmi_butterfly != null else false,
		"dragonflies_vis": mmi_dragonfly.visible if mmi_dragonfly != null else false,
		"fireflies_vis": mmi_firefly.visible if mmi_firefly != null else false
	}

func find_sample_critter_pos(kind: String) -> Vector3:
	if kind == "butterfly" and not butterflies.is_empty():
		return butterflies[0]["pos"]
	if kind == "dragonfly" and not dragonflies.is_empty():
		return dragonflies[0]["pos"]
	if kind == "lizard" and not lizards.is_empty():
		for l_var in lizards:
			var l: Dictionary = l_var
			if bool(l["on_boulder"]):
				return l["pos"]
		return lizards[0]["pos"]
	if kind == "squirrel" and not squirrels.is_empty():
		return squirrels[0]["pos"]
	if kind == "rabbit" and not rabbits.is_empty():
		return rabbits[0]["pos"]
	if kind == "firefly" and not fireflies.is_empty():
		return fireflies[0]["home"]
	return Vector3(28.0, 12.0, 96.0)

# --- Sculpted Procedural Micro-Fauna Meshes (+Z Forward) ---

func _emit_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col_a: Color, col_b: Color, col_c: Color) -> void:
	st.set_color(col_a)
	st.add_vertex(a)
	st.set_color(col_b)
	st.add_vertex(b)
	st.set_color(col_c)
	st.add_vertex(c)

func _emit_ds_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, ca: Color, cb: Color, cc: Color, cd: Color) -> void:
	_emit_tri(st, a, b, c, ca, cb, cc)
	_emit_tri(st, a, c, d, ca, cc, cd)
	_emit_tri(st, a, c, b, ca, cc, cb)
	_emit_tri(st, a, d, c, ca, cd, cc)

func _loft_rings(st: SurfaceTool, rings: Array, segs: int, top_col: Color, side_col: Color, belly_col: Color) -> void:
	var r_last := rings.size() - 1
	for r_i in range(r_last):
		var a: Dictionary = rings[r_i]
		var b: Dictionary = rings[r_i + 1]
		for s in range(segs):
			var t0 := float(s) / float(segs) * TAU
			var t1 := float((s + 1) % segs) / float(segs) * TAU
			var st0 := sin(t0)
			var st1 := sin(t1)
			var c0 := side_col.lerp(belly_col, clampf((-st0 - 0.15) / 0.85, 0.0, 1.0)) if st0 < -0.15 else (side_col.lerp(top_col, clampf((st0 - 0.30) / 0.70, 0.0, 1.0)) if st0 > 0.30 else side_col)
			var c1 := side_col.lerp(belly_col, clampf((-st1 - 0.15) / 0.85, 0.0, 1.0)) if st1 < -0.15 else (side_col.lerp(top_col, clampf((st1 - 0.30) / 0.70, 0.0, 1.0)) if st1 > 0.30 else side_col)
			var p00 := Vector3(cos(t0) * float(a["rx"]), float(a["y"]) + st0 * float(a["ry"]), float(a["z"]))
			var p01 := Vector3(cos(t1) * float(a["rx"]), float(a["y"]) + st1 * float(a["ry"]), float(a["z"]))
			var p10 := Vector3(cos(t0) * float(b["rx"]), float(b["y"]) + st0 * float(b["ry"]), float(b["z"]))
			var p11 := Vector3(cos(t1) * float(b["rx"]), float(b["y"]) + st1 * float(b["ry"]), float(b["z"]))
			_emit_tri(st, p00, p11, p01, c0, c1, c1)
			_emit_tri(st, p00, p10, p11, c0, c0, c1)

	# Caps (-Z start & +Z end)
	var first_r: Dictionary = rings[0]
	var cs := Vector3(0.0, float(first_r["y"]), float(first_r["z"]))
	for s in range(segs):
		var t0 := float(s) / float(segs) * TAU
		var t1 := float((s + 1) % segs) / float(segs) * TAU
		var p0 := Vector3(cos(t0) * float(first_r["rx"]), float(first_r["y"]) + sin(t0) * float(first_r["ry"]), float(first_r["z"]))
		var p1 := Vector3(cos(t1) * float(first_r["rx"]), float(first_r["y"]) + sin(t1) * float(first_r["ry"]), float(first_r["z"]))
		_emit_tri(st, cs, p0, p1, side_col, side_col, side_col)

	var last_r: Dictionary = rings[r_last]
	var ce := Vector3(0.0, float(last_r["y"]), float(last_r["z"]))
	for s in range(segs):
		var t0 := float(s) / float(segs) * TAU
		var t1 := float((s + 1) % segs) / float(segs) * TAU
		var p0 := Vector3(cos(t0) * float(last_r["rx"]), float(last_r["y"]) + sin(t0) * float(last_r["ry"]), float(last_r["z"]))
		var p1 := Vector3(cos(t1) * float(last_r["rx"]), float(last_r["y"]) + sin(t1) * float(last_r["ry"]), float(last_r["z"]))
		_emit_tri(st, ce, p1, p0, side_col, side_col, side_col)

func _add_limb(st: SurfaceTool, a: Vector3, b: Vector3, r_a: float, r_b: float, col: Color, segs: int = 6) -> void:
	var dir := (b - a)
	if dir.length_squared() < 0.00001:
		return
	var ax := dir.normalized()
	var ref := Vector3.RIGHT if absf(ax.x) < 0.9 else Vector3.FORWARD
	var u := ax.cross(ref).normalized()
	var v := ax.cross(u).normalized()
	for s in range(segs):
		var t0 := float(s) / float(segs) * TAU
		var t1 := float((s + 1) % segs) / float(segs) * TAU
		var n0 := u * cos(t0) + v * sin(t0)
		var n1 := u * cos(t1) + v * sin(t1)
		var p00 := a + n0 * r_a
		var p01 := a + n1 * r_a
		var p10 := b + n0 * r_b
		var p11 := b + n1 * r_b
		_emit_tri(st, p00, p01, p11, col, col, col)
		_emit_tri(st, p00, p11, p10, col, col, col)

func _make_butterfly_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var body_c := Color(0.14, 0.12, 0.10)
	_loft_rings(st, [
		{"z": -0.075, "y": 0.0, "rx": 0.005, "ry": 0.005},
		{"z": -0.02, "y": 0.0, "rx": 0.011, "ry": 0.011},
		{"z": 0.04, "y": 0.004, "rx": 0.012, "ry": 0.013},
		{"z": 0.072, "y": 0.006, "rx": 0.008, "ry": 0.008}
	], 8, body_c, body_c, body_c)

	var inner := Color(1.0, 0.98, 0.92)
	var border := Color(0.32, 0.24, 0.18)
	for sx in [-1.0, 1.0]:
		# Forewing
		_emit_ds_quad(
			st,
			Vector3(0.013 * sx, 0.0, 0.03),
			Vector3(0.013 * sx, 0.0, -0.015),
			Vector3(0.165 * sx, 0.025, -0.005),
			Vector3(0.145 * sx, 0.030, 0.115),
			inner, inner, border, border
		)
		# Hindwing
		_emit_ds_quad(
			st,
			Vector3(0.013 * sx, 0.0, -0.01),
			Vector3(0.013 * sx, 0.0, -0.065),
			Vector3(0.115 * sx, 0.012, -0.115),
			Vector3(0.130 * sx, 0.015, -0.015),
			inner, inner, border, border
		)
		# Slender antenna inside non-flapping zone (|x| <= 0.012)
		_add_limb(st, Vector3(0.004 * sx, 0.008, 0.07), Vector3(0.010 * sx, 0.032, 0.115), 0.002, 0.001, body_c, 4)

	st.generate_normals()
	return st.commit()

func _make_dragonfly_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var tail_c := Color(0.92, 0.98, 1.0)
	var head_c := Color(0.24, 0.30, 0.32)
	_loft_rings(st, [
		{"z": -0.17, "y": 0.0, "rx": 0.004, "ry": 0.004},
		{"z": -0.04, "y": 0.0, "rx": 0.008, "ry": 0.008},
		{"z": 0.025, "y": 0.004, "rx": 0.014, "ry": 0.015},
		{"z": 0.06, "y": 0.006, "rx": 0.011, "ry": 0.011}
	], 8, tail_c, head_c, tail_c)

	var wing_c := Color(0.82, 0.96, 1.0)
	var tip_c := Color(0.95, 1.0, 1.0)
	for sx in [-1.0, 1.0]:
		_emit_ds_quad(
			st,
			Vector3(0.014 * sx, 0.008, 0.025),
			Vector3(0.014 * sx, 0.008, 0.005),
			Vector3(0.155 * sx, 0.020, 0.020),
			Vector3(0.150 * sx, 0.022, 0.052),
			wing_c, wing_c, tip_c, tip_c
		)
		_emit_ds_quad(
			st,
			Vector3(0.014 * sx, 0.006, 0.0),
			Vector3(0.014 * sx, 0.006, -0.020),
			Vector3(0.145 * sx, 0.016, -0.032),
			Vector3(0.140 * sx, 0.018, -0.004),
			wing_c, wing_c, tip_c, tip_c
		)
	st.generate_normals()
	return st.commit()

func _make_lizard_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var top_c := Color(0.86, 0.98, 0.78)
	var side_c := Color(0.70, 0.80, 0.56)
	var belly_c := Color(0.92, 0.90, 0.72)
	_loft_rings(st, [
		{"z": -0.34, "y": 0.014, "rx": 0.004, "ry": 0.004},
		{"z": -0.18, "y": 0.022, "rx": 0.014, "ry": 0.012},
		{"z": -0.06, "y": 0.032, "rx": 0.026, "ry": 0.020},
		{"z": 0.04, "y": 0.038, "rx": 0.036, "ry": 0.026},
		{"z": 0.11, "y": 0.038, "rx": 0.024, "ry": 0.020},
		{"z": 0.16, "y": 0.042, "rx": 0.026, "ry": 0.021},
		{"z": 0.21, "y": 0.036, "rx": 0.009, "ry": 0.009}
	], 10, top_c, side_c, belly_c)

	# Four splayed agile legs
	for z_leg in [0.08, -0.04]:
		for sx in [-1.0, 1.0]:
			var hip := Vector3(0.024 * sx, 0.030, z_leg)
			var knee := Vector3(0.065 * sx, 0.038, z_leg + (0.01 if z_leg > 0 else -0.01))
			var foot := Vector3(0.072 * sx, 0.002, z_leg + (0.024 if z_leg > 0 else 0.012))
			_add_limb(st, hip, knee, 0.011, 0.009, side_c, 6)
			_add_limb(st, knee, foot, 0.009, 0.006, belly_c, 6)

	st.generate_normals()
	return st.commit()

func _make_squirrel_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var top_c := Color(1.0, 0.88, 0.72)
	var side_c := Color(0.92, 0.72, 0.50)
	var belly_c := Color(0.98, 0.94, 0.86)
	_loft_rings(st, [
		{"z": -0.12, "y": 0.09, "rx": 0.036, "ry": 0.038},
		{"z": -0.02, "y": 0.11, "rx": 0.068, "ry": 0.072},
		{"z": 0.08, "y": 0.12, "rx": 0.060, "ry": 0.064},
		{"z": 0.14, "y": 0.15, "rx": 0.046, "ry": 0.048},
		{"z": 0.19, "y": 0.14, "rx": 0.024, "ry": 0.024}
	], 10, top_c, side_c, belly_c)

	# Bushy S-curve upright tail
	_loft_rings(st, [
		{"z": -0.11, "y": 0.10, "rx": 0.024, "ry": 0.024},
		{"z": -0.18, "y": 0.16, "rx": 0.046, "ry": 0.052},
		{"z": -0.21, "y": 0.25, "rx": 0.054, "ry": 0.058},
		{"z": -0.17, "y": 0.33, "rx": 0.042, "ry": 0.044},
		{"z": -0.12, "y": 0.36, "rx": 0.014, "ry": 0.014}
	], 8, top_c, top_c, side_c)

	# Ears & limbs
	for sx in [-1.0, 1.0]:
		_add_limb(st, Vector3(0.024 * sx, 0.18, 0.13), Vector3(0.032 * sx, 0.24, 0.115), 0.013, 0.003, top_c, 5)
		_add_limb(st, Vector3(0.042 * sx, 0.08, 0.06), Vector3(0.045 * sx, 0.0, 0.08), 0.018, 0.012, side_c, 6)
		_add_limb(st, Vector3(0.046 * sx, 0.09, -0.07), Vector3(0.048 * sx, 0.0, -0.06), 0.024, 0.014, side_c, 6)

	st.generate_normals()
	return st.commit()

func _make_rabbit_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var top_c := Color(0.94, 0.88, 0.78)
	var side_c := Color(0.86, 0.78, 0.66)
	var belly_c := Color(0.98, 0.96, 0.92)
	_loft_rings(st, [
		{"z": -0.15, "y": 0.11, "rx": 0.050, "ry": 0.052},
		{"z": -0.04, "y": 0.13, "rx": 0.092, "ry": 0.095},
		{"z": 0.08, "y": 0.13, "rx": 0.076, "ry": 0.080},
		{"z": 0.15, "y": 0.18, "rx": 0.062, "ry": 0.064},
		{"z": 0.22, "y": 0.16, "rx": 0.028, "ry": 0.028}
	], 10, top_c, side_c, belly_c)

	# White cotton puff tail at rear (-Z)
	var puff_c := Color(1.0, 1.0, 1.0)
	_loft_rings(st, [
		{"z": -0.14, "y": 0.12, "rx": 0.026, "ry": 0.026},
		{"z": -0.18, "y": 0.13, "rx": 0.042, "ry": 0.042},
		{"z": -0.22, "y": 0.12, "rx": 0.018, "ry": 0.018}
	], 8, puff_c, puff_c, puff_c)

	# Long alpine ears & legs
	for sx in [-1.0, 1.0]:
		_add_limb(st, Vector3(0.028 * sx, 0.22, 0.14), Vector3(0.046 * sx, 0.39, 0.10), 0.018, 0.008, top_c, 6)
		_add_limb(st, Vector3(0.048 * sx, 0.09, 0.08), Vector3(0.050 * sx, 0.0, 0.10), 0.020, 0.014, side_c, 6)
		_add_limb(st, Vector3(0.066 * sx, 0.10, -0.08), Vector3(0.072 * sx, 0.0, -0.02), 0.034, 0.018, side_c, 6)

	st.generate_normals()
	return st.commit()

func _make_firefly_mesh() -> Mesh:
	var sph := SphereMesh.new()
	sph.radius = 0.105
	sph.height = 0.21
	sph.radial_segments = 6
	sph.rings = 4
	return sph
