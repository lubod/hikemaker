class_name WorldFeaturesSystem
extends Node3D

var _colliders: Array[Dictionary] = []
var _fire_light: OmniLight3D = null
var _shared_rock_mat: ShaderMaterial = null
var _elderstone_center := Vector2(-285.0, 115.0)
var _elderstone_floor_y := -9999.0
var terrain_ref: TerrainSystem

func setup(terrain: TerrainSystem) -> void:
	terrain_ref = terrain
	_build_skybridge_arch()
	_build_elderstone_ruins()
	_build_hotspring_terraces()
	_build_trail_cairns()

func _stone_mat(col: Color = Color(0.68, 0.66, 0.64), rough: float = 0.88) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = load("res://assets/textures/stone_wall_albedo.png")
	m.normal_enabled = true
	m.normal_texture = load("res://assets/textures/stone_wall_normal.png")
	var orm := load("res://assets/textures/stone_wall_orm.png")
	m.ao_enabled = true
	m.ao_texture = orm
	m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.roughness_texture = orm
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	m.albedo_color = col
	m.roughness = rough
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.24, 0.24, 0.24)
	return m

func _rock_shader_mat() -> ShaderMaterial:
	if _shared_rock_mat != null:
		return _shared_rock_mat
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/mossy_rock.gdshader")
	m.set_shader_parameter("rock_albedo", load("res://assets/textures/rock_albedo.png"))
	m.set_shader_parameter("rock_normal", load("res://assets/textures/rock_normal.png"))
	m.set_shader_parameter("rock_orm", load("res://assets/textures/rock_orm.png"))
	m.set_shader_parameter("moss_albedo", load("res://assets/textures/forest_albedo.png"))
	m.set_shader_parameter("moss_normal", load("res://assets/textures/forest_normal.png"))
	m.set_shader_parameter("moss_orm", load("res://assets/textures/forest_orm.png"))
	_shared_rock_mat = m
	return _shared_rock_mat

func _add_solid_mesh(mesh: Mesh, mat: Material, pos: Vector3, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)

	var body := StaticBody3D.new()
	body.collision_layer = 2
	body.collision_mask = 0
	body.position = pos
	body.rotation = rot
	var cs := CollisionShape3D.new()
	cs.shape = mesh.create_trimesh_shape()
	body.add_child(cs)
	add_child(body)
	return mi

func _build_skybridge_arch() -> void:
	# Monumental 22m-span natural sculpted granite arch at (295, y, 72) spanning the ravine
	var cx := 295.0
	var cz := 72.0
	var floor_y := terrain_ref.get_terrain_height(cx, cz)
	var span_dir := Vector2(1.0, -0.82).normalized()
	var right_dir := Vector2(-span_dir.y, span_dir.x)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var arch_steps := 18
	var ring_steps := 10
	var rgt3 := Vector3(right_dir.x, 0.0, right_dir.y)
	var rings: Array = []
	for i in range(arch_steps + 1):
		var u := float(i) / float(arch_steps)
		var ang := lerpf(-0.15, PI + 0.15, u)
		var spine_r := 11.2
		var sx := cos(ang) * spine_r
		var sy := sin(ang) * 13.8 + 1.5
		var thick_r := lerpf(3.2, 1.55, sin(clampf(u, 0.0, 1.0) * PI))
		var n_out := Vector3(span_dir.x * cos(ang), sin(ang), span_dir.y * cos(ang)).normalized()
		var spine_p := Vector3(cx + span_dir.x * sx, floor_y + sy - 2.0, cz + span_dir.y * sx)
		var ring: Array[Vector3] = []
		for k in range(ring_steps):
			var p_ang := float(k) / float(ring_steps) * TAU
			var radial_dir := rgt3 * (cos(p_ang) * 1.15) + n_out * (sin(p_ang) * 0.85)
			var wp := spine_p + radial_dir * thick_r
			var disp := (TerrainMath.fbm(wp.x * 0.16, wp.z * 0.16 + wp.y * 0.12, 2) - 0.5) * 1.1
			ring.append(spine_p + radial_dir * (thick_r + disp * 0.35))
		rings.append(ring)

	for i in range(arch_steps):
		var r0: Array = rings[i]
		var r1: Array = rings[i + 1]
		for k in range(ring_steps):
			var kn := (k + 1) % ring_steps
			var a: Vector3 = r0[k]
			var b: Vector3 = r0[kn]
			var c: Vector3 = r1[kn]
			var d: Vector3 = r1[k]
			for tri in [[a, c, b], [a, d, c]]:
				st.set_color(Color(0.55, 0.55, 0.56))
				st.add_vertex(tri[0])
				st.set_color(Color(0.55, 0.55, 0.56))
				st.add_vertex(tri[1])
				st.set_color(Color(0.55, 0.55, 0.56))
				st.add_vertex(tri[2])
	st.index()
	st.generate_normals()
	_add_solid_mesh(st.commit(), _rock_shader_mat(), Vector3.ZERO)

	# Solid pier colliders under arch spring points (center underneath arch remains wide open!)
	for ss in [-1.0, 1.0]:
		var s_sign := float(ss)
		var px := cx + span_dir.x * (11.2 * s_sign)
		var pz := cz + span_dir.y * (11.2 * s_sign)
		_colliders.append({"x": px, "z": pz, "r": 3.2})

func _build_elderstone_ruins() -> void:
	# Ancient stone watchtower ruins at (-285, y, 115)
	var cx := -285.0
	var cz := 115.0
	var y := terrain_ref.get_terrain_height(cx, cz)
	var stone := _stone_mat(Color(0.76, 0.74, 0.70), 0.90)

	# Paving flagstones
	_elderstone_floor_y = y + 0.325
	var flag := CylinderMesh.new()
	flag.top_radius = 6.2
	flag.bottom_radius = 6.6
	flag.height = 0.45
	flag.radial_segments = 16
	_add_solid_mesh(flag, stone, Vector3(cx, y + 0.10, cz))

	# Circular segmented watchtower wall (leave South doorway open!)
	var tower_r := 4.4
	var segs := 12
	for i in range(segs):
		if i == 3 or i == 4:
			continue # open doorway to walk right inside!
		var ang := float(i) / float(segs) * TAU
		var px := cx + cos(ang) * tower_r
		var pz := cz + sin(ang) * tower_r
		var h := 4.8 + float((i * 3) % 4) * 0.85
		var wall := BoxMesh.new()
		wall.size = Vector3(2.35, h, 0.82)
		_add_solid_mesh(wall, stone, Vector3(px, y + h * 0.5 - 0.2, pz), Vector3(0.0, -ang + PI * 0.5, 0.0))
		_colliders.append({"x": px, "z": pz, "r": 1.15, "top_y": y + h - 0.2})

	# Standing monolith stones around outer forecourt
	for k in range(5):
		var a := float(k) * TAU / 5.0 + 0.6
		var mx := cx + cos(a) * 10.5
		var mz := cz + sin(a) * 10.5
		var my := terrain_ref.get_terrain_height(mx, mz)
		var mh := 2.8 + float(k % 2) * 0.7
		var mon := BoxMesh.new()
		mon.size = Vector3(0.85, mh, 0.65)
		_add_solid_mesh(mon, stone, Vector3(mx, my + 1.1, mz), Vector3(0.04 * float(k % 2), a, 0.0))
		_colliders.append({"x": mx, "z": mz, "r": 0.65, "top_y": my + 1.1 + mh * 0.5})

	# Warm hearth ring inside watchtower
	var ember_mat := StandardMaterial3D.new()
	ember_mat.albedo_color = Color(0.95, 0.35, 0.08)
	ember_mat.emission_enabled = true
	ember_mat.emission = Color(1.0, 0.42, 0.10)
	ember_mat.emission_energy_multiplier = 2.8
	var hearth := SphereMesh.new()
	hearth.radius = 0.52
	hearth.height = 0.24
	var hmi := MeshInstance3D.new()
	hmi.mesh = hearth
	hmi.material_override = ember_mat
	hmi.position = Vector3(cx, y + 0.35, cz)
	add_child(hmi)

	_fire_light = OmniLight3D.new()
	_fire_light.light_color = Color(1.0, 0.62, 0.26)
	_fire_light.omni_range = 18.0
	_fire_light.light_energy = 2.1
	_fire_light.position = Vector3(cx, y + 1.4, cz)
	add_child(_fire_light)

func _build_hotspring_terraces() -> void:
	var cx := -155.0
	var cz := 275.0
	var trav := _stone_mat(Color(0.88, 0.84, 0.74), 0.76)
	var bench_wood := StandardMaterial3D.new()
	bench_wood.albedo_texture = load("res://assets/textures/wood_planks_albedo.png")
	bench_wood.roughness = 0.84
	for i in range(10):
		var a := float(i) / 10.0 * TAU + 0.2
		var dist := 17.5 + sin(float(i) * 1.9) * 1.8
		var rx := cx + cos(a) * dist
		var rz := cz + sin(a) * dist
		var ry := terrain_ref.get_terrain_height(rx, rz)
		var ledge := BoxMesh.new()
		ledge.size = Vector3(4.2, 0.85, 1.9)
		var ly := maxf(ry, TerrainMath.HOTSPRING_Y - 0.15)
		_add_solid_mesh(ledge, trav, Vector3(rx, ly, rz), Vector3(0.0, -a + PI * 0.5, 0.0))
		_colliders.append({"x": rx, "z": rz, "r": 1.25, "top_y": ly + 0.425})

	# Wooden soaking boardwalk bench on east bank
	var bx := cx + 19.5
	var bz := cz - 2.0
	var by := terrain_ref.get_terrain_height(bx, bz)
	var seat := BoxMesh.new()
	seat.size = Vector3(3.6, 0.48, 0.95)
	_add_solid_mesh(seat, bench_wood, Vector3(bx, by + 0.25, bz), Vector3(0.0, -0.25, 0.0))
	_colliders.append({"x": bx, "z": bz, "r": 0.75, "top_y": by + 0.49})

func _build_trail_cairns() -> void:
	var waystones := [
		Vector2(180.0, -155.0),
		Vector2(220.0, 12.0),
		Vector2(268.0, 52.0),
		Vector2(-190.0, -172.0),
		Vector2(-240.0, 82.0),
		Vector2(-128.0, 240.0)
	]
	var cmat := _stone_mat(Color(0.72, 0.70, 0.68), 0.90)
	for ws_var in waystones:
		var ws: Vector2 = ws_var
		var y := terrain_ref.get_terrain_height(ws.x, ws.y)
		if y < TerrainMath.WATER_Y + 0.3:
			continue
		for tier in range(3):
			var cm := CylinderMesh.new()
			cm.top_radius = 0.42 - float(tier) * 0.10
			cm.bottom_radius = 0.48 - float(tier) * 0.10
			cm.height = 0.34
			cm.radial_segments = 8
			_add_solid_mesh(cm, cmat, Vector3(ws.x, y + 0.15 + float(tier) * 0.31, ws.y))
		_colliders.append({"x": ws.x, "z": ws.y, "r": 0.50, "top_y": y + 1.05})

func get_walkable_height(x: float, z: float) -> float:
	if _elderstone_floor_y > -9000.0 and Vector2(x - _elderstone_center.x, z - _elderstone_center.y).length() <= 6.2:
		return _elderstone_floor_y
	return -9999.0

func resolve_player_movement(pos_xz: Vector2, player_radius: float, feet_y: float = -9999.0) -> Vector2:
	var cur := pos_xz
	for col_var in _colliders:
		var col: Dictionary = col_var
		if feet_y > -9000.0 and col.has("top_y") and feet_y >= float(col["top_y"]) - 0.18:
			continue
		var cpos := Vector2(float(col["x"]), float(col["z"]))
		var min_d := float(col["r"]) + player_radius
		var dv := cur - cpos
		var d2 := dv.length_squared()
		if d2 < min_d * min_d:
			var d := sqrt(d2)
			cur = cpos + (Vector2(1.0, 0.0) if d < 0.001 else dv / d) * min_d
	return cur

func update_weather(_elapsed: float, weather_state: Dictionary) -> void:
	if _shared_rock_mat == null:
		return
	_shared_rock_mat.set_shader_parameter("u_wetness", float(weather_state.get("wetness", 0.0)))
	_shared_rock_mat.set_shader_parameter("u_snow_cover", float(weather_state.get("snow_cover", 0.0)))

func update_features(elapsed: float) -> void:
	if _fire_light != null:
		_fire_light.light_energy = 1.9 + 0.45 * sin(elapsed * 7.2) + 0.25 * cos(elapsed * 13.1)
