class_name TerrainSystem
extends Node3D

const CHUNKS_PER_AXIS := 12
const CHUNK_QUADS := 80
const GRID_SEGMENTS := CHUNKS_PER_AXIS * CHUNK_QUADS # 960
const GRID_N := GRID_SEGMENTS + 1
const GRID_STEP := TerrainMath.WORLD_SIZE / float(GRID_SEGMENTS) # 1.5625m
const SPLAT_SIZE := 1024
const DEM_SIZE := 2048
const DEM_HALF := 1024.0
const STARTUP_CACHE_DIR := "user://terrain_cache_v2"
const RES_CACHE_DIR := "res://assets/terrain/cache_v2"
const STARTUP_CACHE_VER := 7
const REAL_CACHE_VER := 2

var base_heights := PackedFloat32Array()
var live_heights := PackedFloat32Array()
var tatry_dem_heights := PackedFloat32Array()
var dem_loaded := false
var dem_source_name := ""
var dem_real_min_m := 0.0
var dem_real_max_m := 0.0

var map_mode := "wilderness" # or the name of a real map in assets/terrain
var world_size := Vector2.ONE * TerrainMath.WORLD_SIZE # x = west-east, y = north-south
var half_world := world_size * 0.5
var play_limit := Vector2.ONE * TerrainMath.PLAY_LIMIT
var elevation_offset_m := 0.0
var vertex_spacing := 1.0
var _splat_dim := Vector2i(SPLAT_SIZE, SPLAT_SIZE)
var _dem_dim := Vector2i(DEM_SIZE, DEM_SIZE)
# The heights of a real map in square regions, row by row; Terrain3D uses the same memory
var _region_n := RangeTerrain.TILE_N
var _region_images: Array[Image] = [] # only until Terrain3D has them
var _region_heights: Array[PackedByteArray] = []
var real_map_data: Dictionary = {}
var real_tarns: Array[Dictionary] = []
var real_water_meshes: Array[MeshInstance3D] = []
var horizon_material: ShaderMaterial = null # also of the map itself, seen from afar
var _far_land: Array[MeshInstance3D] = []
var _tarn_cells := {} # Vector2i of TARN_CELL squares -> Array of indices to real_tarns

const TARN_CELL := 256.0
const PROBE_RANGE := 1600.0
const HORIZON_VIEW := 90000.0
const FAR_LODS := 5 # detail levels of the terrain around the camera at 5 m spacing; farther away the distant land is drawn
const FAR_COVER := 40.0 # metres per pixel of the land cover for the distant land

# Classes of tools/range_cover.py
const COVER_FOREST := 1
const COVER_SCRUB := 2
const COVER_GRASS := 3
const COVER_SCREE := 4
const COVER_ROCK := 5
const COVER_FIELD := 6
const COVER_BUILT := 7
const COVER_VERTICES := 2 # terrain vertices per cover cell
var _cover := PackedByteArray()
var _cover_dim := Vector2i.ZERO

static func has_map(mode: String) -> bool:
	return mode == "wilderness" or (FileAccess.file_exists(_real_json_path(mode)) and FileAccess.file_exists(_real_dem_path(mode)))

# Ranges built by tools/build_range_map.py have their own folder with terrain tiles, the small maps of
# tools/build_tatry_route.py have two files
static func _real_json_path(mode: String) -> String:
	var tiled := "res://assets/terrain/%s/map.json" % mode
	return tiled if FileAccess.file_exists(tiled) else "res://assets/terrain/%s_real.json" % mode

static func _real_dem_path(mode: String) -> String:
	var tiled := "res://assets/terrain/%s/dem_0_0.bin" % mode
	return tiled if FileAccess.file_exists(tiled) else "res://assets/terrain/%s_dem_2048.r32" % mode

func is_real_tatry_map() -> bool:
	return map_mode != "wilderness"

var using_terrain3d := false
var terrain3d_node: Node3D = null
var terrain3d_data: Object = null
var terrain3d_material: Object = null
var terrain3d_assets: Object = null
var terrain3d_collision: Object = null
var terrain3d_region_count := 0
var terrain3d_hole_count := 0
var terrain3d_asset_count := 0
var _terrain3d_shader: Shader = null
var _terrain_textures: Dictionary = {}
var _has_player_height_edits := false
var _has_live_height_changes := false
var _rebuilt_base_cache := false
var _batch_editing := false
var _batch_splat_dirty := false
var _batch_h_dirty := false
var _batch_dirty_px := {}
var _batch_dirty_chunks := {}

var splat_image: Image
var splat_texture: ImageTexture
var macro_normal_texture: ImageTexture
var lake_probes: Array[ReflectionProbe] = []
var terrain_material: ShaderMaterial
var water_material: ShaderMaterial
var waterfall_material: ShaderMaterial
var waterfall_veil_material: ShaderMaterial

var chunk_meshes: Array[MeshInstance3D] = []
var chunk_colliders: Array[CollisionShape3D] = []
var horizon_mesh: MeshInstance3D = null
var water_mesh: MeshInstance3D
var tarn_mesh: MeshInstance3D
var azure_tarn_mesh: MeshInstance3D
var frost_pond_mesh: MeshInstance3D
var hotspring_mesh: MeshInstance3D
var hotspring_steam: GPUParticles3D
var waterfall_mesh: MeshInstance3D
var waterfall_veil_mesh: MeshInstance3D
var east_waterfall_mesh: MeshInstance3D
var east_mist_particles: GPUParticles3D
var mist_particles: GPUParticles3D
var splash_particles: GPUParticles3D

var day0_peek := false
var slope_overlay := false
var landmarks: Array[Dictionary] = []

var _ripple_ring: Array[Vector4] = [
	Vector4(0.0, 0.0, -99.0, 0.0),
	Vector4(0.0, 0.0, -99.0, 0.0),
	Vector4(0.0, 0.0, -99.0, 0.0),
	Vector4(0.0, 0.0, -99.0, 0.0)
]
var _ripple_idx := 0
var _footprint_pool: Array[Dictionary] = []
var _footprint_idx := 0
var _footprint_side := 1.0
var _footprint_mat: StandardMaterial3D = null
var _footprint_mesh: QuadMesh = null
var _boot_alb_tex: ImageTexture = null
var _boot_nrm_tex: ImageTexture = null
var _last_swimmer_active := false
var _edit_min_x := 999999
var _edit_max_x := -999999
var _edit_min_z := 999999
var _edit_max_z := -999999

func _ready() -> void:
	if is_real_tatry_map():
		_init_real_tatry_terrain()
		return
	for lm in TerrainMath.LANDMARKS:
		var copy := (lm as Dictionary).duplicate()
		copy["discovered"] = false
		landmarks.append(copy)

	_load_tatry_dem()
	_init_heights_and_splat()
	_init_materials()
	if ClassDB.class_exists("Terrain3D"):
		_build_terrain3d()
	if not using_terrain3d:
		if terrain3d_node != null:
			terrain3d_node.queue_free()
			terrain3d_node = null
		_ensure_fallback_terrain_material()
		_build_all_chunks()
		_build_horizon_skirt()
	_build_water_and_waterfall()

func _init_real_tatry_terrain() -> void:
	# Check all files before changing any state, so the wilderness fallback starts clean
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(_real_json_path(map_mode)))
	var md: Dictionary = (parsed as Dictionary).get("meta", {}) if typeof(parsed) == TYPE_DICTIONARY else {}
	var dim := Vector2i(DEM_SIZE, DEM_SIZE)
	_region_images.clear()
	_region_heights.clear()
	_region_n = RangeTerrain.TILE_N
	if md.has("tiles"):
		var tiles := Vector2i(int(md["tiles"][0]), int(md["tiles"][1]))
		dim = tiles * RangeTerrain.TILE_N
		# Terrain3D lays regions on a grid that starts in the middle of the map; half-size ones fit an odd number of tiles too
		if tiles % 2 != Vector2i.ZERO:
			_region_n /= 2
		_region_images = RangeTerrain.load_regions(_real_json_path(map_mode).get_base_dir(), tiles, _region_n, float(md["height_base"]), float(md["height_step"]))
	else:
		var raw := FileAccess.get_file_as_bytes(_real_dem_path(map_mode))
		if raw.size() == dim.x * dim.y * 4:
			_region_images = RangeTerrain.cut(Image.create_from_data(dim.x, dim.y, false, Image.FORMAT_RF, raw), _region_n)
	if md.is_empty() or _region_images.is_empty():
		push_error("TerrainSystem: missing or invalid data for map '%s'; falling back to wilderness" % map_mode)
		map_mode = "wilderness"
		_ready()
		return
	real_map_data = parsed
	for img in _region_images:
		_region_heights.append(img.get_data())
	dem_loaded = true
	_dem_dim = dim
	vertex_spacing = float(md.get("vertex_spacing", 3.5))
	world_size = Vector2(dim) * vertex_spacing
	half_world = world_size * 0.5
	play_limit = half_world - Vector2.ONE * 160.0
	elevation_offset_m = float(md.get("elevation_offset_m", 920.0))
	dem_source_name = String(md.get("region_name", map_mode))
	dem_real_min_m = float(md.get("real_min_m", 900.0))
	dem_real_max_m = float(md.get("real_max_m", 2655.0))

	# Parse real tarn polygons
	real_tarns.clear()
	for wb_var in real_map_data.get("water_bodies", []):
		var wb: Dictionary = wb_var
		var c_arr: Array = wb.get("center", [0.0, 0.0])
		var poly := PackedVector2Array()
		for pt_var in wb.get("polygon", []):
			var pt: Array = pt_var
			poly.append(Vector2(float(pt[0]), float(pt[1])))
		if poly.size() >= 3:
			real_tarns.append({
				"id": String(wb.get("id", "")),
				"name": String(wb.get("name", "Pleso")),
				"center": Vector2(float(c_arr[0]), float(c_arr[1])),
				"radius": float(wb.get("radius", 30.0)),
				"water_y": float(wb.get("water_y", 745.0)),
				"elev_asl": float(wb.get("elev_asl", 1665.0)),
				"polygon": poly
			})
			_register_tarn(real_tarns.size() - 1)

	# Populate real High Tatras landmarks
	landmarks.clear()
	for lm_var in real_map_data.get("landmarks", []):
		var lm: Dictionary = lm_var
		var lx := float(lm.get("x", 0.0))
		var lz := float(lm.get("z", 0.0))
		var ly := get_terrain_height(lx, lz)
		var look_arr: Array = lm.get("look_at", [lx, lz - 100.0])
		landmarks.append({
			"id": String(lm.get("id", "")),
			"name": String(lm.get("name", "")),
			"subtitle": String(lm.get("subtitle", "")),
			"category": String(lm.get("category", "sight")),
			"pos": Vector3(lx, ly, lz),
			"ele": float(lm.get("ele_ref", ly + elevation_offset_m)),
			"look_at": Vector2(float(look_arr[0]), float(look_arr[1])),
			"radius": 55.0 if String(lm.get("category", "")) == "peak" else 34.0,
			"reward": 0,
			"discovered": false
		})

	_load_cover()

	# One splat pixel per terrain vertex; real maps only have dirt (R) and asphalt (G)
	_splat_dim = _dem_dim
	splat_image = Image.create(_splat_dim.x, _splat_dim.y, false, Image.FORMAT_RG8)
	# Without a display the texture would only be another copy in the main memory
	splat_texture = ImageTexture.create_from_image(splat_image if DisplayServer.get_name() != "headless" else Image.create(4, 4, false, Image.FORMAT_RG8))
	_init_macro_normals()

	_init_materials()
	_build_velicka_terrain3d()
	_build_velicka_water_and_waterfall()
	if md.has("horizon") and DisplayServer.get_name() != "headless":
		_build_real_horizon(md["horizon"])

# Land cover from OpenStreetMap; maps without the file get it from altitude and slope
func _load_cover() -> void:
	var md: Dictionary = real_map_data.get("meta", {})
	_cover_dim = _dem_dim / COVER_VERTICES
	var packed := FileAccess.get_file_as_bytes(_real_json_path(map_mode).get_base_dir() + "/cover.bin") if md.has("tiles") else PackedByteArray()
	if not packed.is_empty():
		_cover = packed.decompress(_cover_dim.x * _cover_dim.y, FileAccess.COMPRESSION_DEFLATE)
	if _cover.size() == _cover_dim.x * _cover_dim.y:
		return
	var rows: Array = []
	rows.resize(_cover_dim.y)
	var task := WorkerThreadPool.add_group_task(func(z: int) -> void: rows[z] = _guess_cover_row(z), _cover_dim.y, -1, true, "Land cover")
	WorkerThreadPool.wait_for_group_task_completion(task)
	_cover.clear()
	for r in rows:
		_cover.append_array(r)

func _guess_cover_row(z: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(_cover_dim.x)
	var cell := vertex_spacing * COVER_VERTICES
	var wz := (z + 0.5) * cell - half_world.y
	for x in range(_cover_dim.x):
		var wx := (x + 0.5) * cell - half_world.x
		var asl := get_terrain_height(wx, wz) + elevation_offset_m
		# The belts end at a different altitude in every valley
		asl += (TerrainMath.fbm(wx * 0.012, wz * 0.012, 2) - 0.5) * 110.0
		var slope := get_terrain_slope_deg(wx, wz)
		var c := COVER_GRASS
		if slope > 42.0 or asl > 2150.0:
			c = COVER_ROCK
		elif asl < 1530.0:
			c = COVER_FOREST
		elif asl < 1840.0:
			c = COVER_SCRUB
		elif slope > 31.0:
			c = COVER_SCREE
		out[x] = c
	return out

func get_cover(x: float, z: float) -> int:
	var cell := vertex_spacing * COVER_VERTICES
	var cx := clampi(int((x + half_world.x) / cell), 0, _cover_dim.x - 1)
	var cz := clampi(int((z + half_world.y) / cell), 0, _cover_dim.y - 1)
	return _cover[cz * _cover_dim.x + cx]

func _register_tarn(index: int) -> void:
	var trn := real_tarns[index]
	var c: Vector2 = trn["center"]
	var reach := Vector2.ONE * (float(trn["radius"]) + 4.0)
	var lo := Vector2i(((c - reach) / TARN_CELL).floor())
	var hi := Vector2i(((c + reach) / TARN_CELL).floor())
	for cz in range(lo.y, hi.y + 1):
		for cx in range(lo.x, hi.x + 1):
			(_tarn_cells.get_or_add(Vector2i(cx, cz), []) as Array).append(index)

# Large-scale relief for the shader, one pixel per 4 x 4 vertices, computed once per map
func _init_macro_normals() -> void:
	var dim := _dem_dim / 4
	var row_bytes := dim.x * 3
	var cache_dir := "user://terrain_cache_%s" % map_mode
	var cache_path := cache_dir + "/macro_normal.rgb8"
	var meta_path := cache_dir + "/cache_meta.json"
	var md: Dictionary = real_map_data.get("meta", {})
	var dem_id := _tiles_md5(Vector2i(int(md["tiles"][0]), int(md["tiles"][1]))) if md.has("tiles") else FileAccess.get_md5(_real_dem_path(map_mode))
	var meta := JSON.stringify({"version": REAL_CACHE_VER, "dem_md5": dem_id})
	var raw := PackedByteArray()
	if FileAccess.file_exists(cache_path) and FileAccess.get_file_as_string(meta_path) == meta:
		raw = FileAccess.get_file_as_bytes(cache_path)
	if raw.size() != row_bytes * dim.y:
		var rows: Array = []
		rows.resize(dim.y)
		var task := WorkerThreadPool.add_group_task(func(pz: int) -> void:
			rows[pz] = _macro_normal_row(pz, dim)
		, dim.y, -1, true, "Macro normals")
		WorkerThreadPool.wait_for_group_task_completion(task)
		raw.clear()
		for r in rows:
			raw.append_array(r)
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(cache_dir))
		var fw := FileAccess.open(cache_path, FileAccess.WRITE)
		if fw != null:
			fw.store_buffer(raw)
			fw.close()
			var mf := FileAccess.open(meta_path, FileAccess.WRITE)
			if mf != null:
				mf.store_string(meta)
				mf.close()
		print("REAL_CACHE map=%s macro normals rebuilt" % map_mode)
	var img := Image.create_from_data(dim.x, dim.y, false, Image.FORMAT_RGB8, raw)
	img.generate_mipmaps() # for the distant land
	macro_normal_texture = ImageTexture.create_from_image(img)

func _tiles_md5(tiles: Vector2i) -> String:
	var all := ""
	for i in range(tiles.x * tiles.y):
		all += FileAccess.get_md5("%s/dem_%d_%d.bin" % [_real_dem_path(map_mode).get_base_dir(), i % tiles.x, i / tiles.x])
	return all.md5_text()

func _macro_normal_row(pz: int, dim: Vector2i) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(dim.x * 3)
	var run := vertex_spacing * 4.0 # between the vertices left and right of the pixel centre
	var iz := pz * 4 + 2
	var down := 2 if pz < dim.y - 1 else 1
	for px in range(dim.x):
		var ix := px * 4 + 2
		var hc := _vertex_height(ix, iz)
		var hl := _vertex_height(ix - 2, iz)
		var hr := _vertex_height(ix + (2 if px < dim.x - 1 else 1), iz)
		var hd := _vertex_height(ix, iz - 2)
		var hu := _vertex_height(ix, iz + down)
		var n := Vector3(hl - hr, run, hd - hu).normalized()
		out[px * 3] = int(clampf(n.x * 0.5 + 0.5, 0.0, 1.0) * 255.0)
		out[px * 3 + 1] = int(clampf(n.z * 0.5 + 0.5, 0.0, 1.0) * 255.0)
		out[px * 3 + 2] = int(clampf(0.5 + (hc - (hl + hr + hd + hu) * 0.25) * 0.08, 0.05, 0.95) * 255.0)
	return out

# Water level around every tarn for the shader (wet shore, lake bed), -9999 elsewhere
func _make_water_level_texture() -> ImageTexture:
	var dim := _dem_dim / 4
	var px := vertex_spacing * 4.0
	var reach := px * 0.75 + 8.0
	var img := Image.create(dim.x, dim.y, false, Image.FORMAT_RF)
	img.fill(Color(-9999.0, 0.0, 0.0))
	for trn in real_tarns:
		var c: Vector2 = trn["center"]
		var poly: PackedVector2Array = trn["polygon"]
		var grow := Vector2.ONE * (float(trn["radius"]) + reach)
		var lo := Vector2i(((c - grow + half_world) / px).floor()).clamp(Vector2i.ZERO, dim - Vector2i.ONE)
		var hi := Vector2i(((c + grow + half_world) / px).floor()).clamp(Vector2i.ZERO, dim - Vector2i.ONE)
		for z in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				var p := (Vector2(x, z) + Vector2(0.5, 0.5)) * px - half_world
				var near := Geometry2D.is_point_in_polygon(p, poly)
				var i := 0
				while not near and i < poly.size():
					near = Geometry2D.get_closest_point_to_segment(p, poly[i], poly[(i + 1) % poly.size()]).distance_to(p) < reach
					i += 1
				if near:
					img.set_pixel(x, z, Color(float(trn["water_y"]), 0.0, 0.0))
	return ImageTexture.create_from_image(img)

func _build_real_horizon(rings: Array) -> void:
	horizon_material = ShaderMaterial.new()
	horizon_material.shader = load("res://shaders/horizon.gdshader")
	horizon_material.set_shader_parameter("base_asl", elevation_offset_m)
	horizon_material.set_shader_parameter("world_size", world_size)
	horizon_material.set_shader_parameter("macro_normal_tex", macro_normal_texture)
	horizon_material.set_shader_parameter("cover_tex", _make_far_cover_texture())
	var land := RangeTerrain.build_horizon(_real_json_path(map_mode).get_base_dir(), rings, half_world, vertex_spacing, elevation_offset_m, get_terrain_height, _far_height)
	for over_map in [false, true]:
		for mesh: ArrayMesh in land[1 if over_map else 0]:
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.material_override = horizon_material
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			mi.set_instance_shader_parameter("over_map", over_map)
			add_child(mi)
			if over_map:
				_far_land.append(mi)
	terrain3d_node.set("mesh_lods", FAR_LODS + roundi(log(5.0 / vertex_spacing) / log(2.0)))
	_fit_far_land()

# The distant land begins a little before the detailed terrain around the camera ends
func _fit_far_land() -> void:
	if _far_land.is_empty():
		return
	var coarsest := vertex_spacing * pow(2.0, int(terrain3d_node.get("mesh_lods")) - 1)
	var from := coarsest * (2.0 * int(terrain3d_node.get("mesh_size")) - 5.0)
	horizon_material.set_shader_parameter("u_from", from)
	for mi in _far_land:
		mi.visibility_range_begin = maxf(0.0, from - mi.mesh.get_aabb().size.length() * 0.5 - 200.0)

# One point of the coarse land: the ridges keep their height and the lakes stay open
func _far_height(x: float, z: float, step: float) -> float:
	var h := get_terrain_height(x, z)
	var top := h
	var low := h
	var water := is_water_at(x, z)
	for o: Vector2 in [Vector2(-0.35, -0.35), Vector2(0.35, -0.35), Vector2(-0.35, 0.35), Vector2(0.35, 0.35)]:
		var px := x + o.x * step
		var pz := z + o.y * step
		var ph := get_terrain_height(px, pz)
		top = maxf(top, ph)
		low = minf(low, ph)
		water = water or is_water_at(px, pz)
	return low if water else lerpf(h, top, 0.6)

# Shares of forest, dwarf pines, bare rock and open land, small enough to be filtered at a distance
func _make_far_cover_texture() -> ImageTexture:
	var k := roundi(FAR_COVER / (vertex_spacing * COVER_VERTICES))
	var dim := _cover_dim / k
	var rows: Array = []
	rows.resize(dim.y)
	var task := WorkerThreadPool.add_group_task(func(pz: int) -> void:
		var row := PackedByteArray()
		row.resize(dim.x * 4)
		for px in range(dim.x):
			var share := [0, 0, 0, 0]
			for s in range(16):
				var c := _cover[(pz * k + (s / 4) * k / 4) * _cover_dim.x + px * k + (s % 4) * k / 4]
				if c == COVER_FOREST:
					share[0] += 16
				elif c == COVER_SCRUB:
					share[1] += 16
				elif c == COVER_ROCK:
					share[2] += 16
				elif c == COVER_SCREE:
					share[2] += 12
				elif c == COVER_FIELD or c == COVER_BUILT:
					share[3] += 16
			for i in range(4):
				row[px * 4 + i] = mini(255, share[i])
		rows[pz] = row
	, dim.y, -1, true, "Land cover of the distant land")
	WorkerThreadPool.wait_for_group_task_completion(task)
	var raw := PackedByteArray()
	for row in rows:
		raw.append_array(row)
	var img := Image.create_from_data(dim.x, dim.y, false, Image.FORMAT_RGBA8, raw)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _build_velicka_terrain3d() -> void:
	if not ClassDB.class_exists("Terrain3D"):
		push_error("TerrainSystem: Terrain3D GDExtension unavailable for velicka mode")
		return
	terrain3d_node = ClassDB.instantiate("Terrain3D") as Node3D
	if terrain3d_node == null:
		return
	terrain3d_node.name = "Terrain3DVelicka"
	terrain3d_node.set("free_editor_textures", false)
	add_child(terrain3d_node)

	terrain3d_data = terrain3d_node.get("data")
	terrain3d_material = terrain3d_node.get("material")
	terrain3d_assets = terrain3d_node.get("assets")
	terrain3d_collision = terrain3d_node.get("collision")
	if terrain3d_data == null or terrain3d_material == null or terrain3d_assets == null:
		terrain3d_node.queue_free()
		terrain3d_node = null
		return

	var region_n := _region_n
	var first_region := -_dem_dim / region_n / 2
	terrain3d_node.call("change_region_size", region_n)
	terrain3d_node.set("vertex_spacing", vertex_spacing)
	terrain3d_node.set("mesh_lods", 8)
	terrain3d_node.set("mesh_size", 48)
	terrain3d_node.set("cull_margin", 220.0)
	terrain3d_node.set("cast_shadows", RenderingServer.SHADOW_CASTING_SETTING_ON)
	terrain3d_node.set("gi_mode", GeometryInstance3D.GI_MODE_STATIC)
	terrain3d_node.set("collision_mode", 0)
	terrain3d_node.set("collision_layer", 1)
	terrain3d_node.set("collision_mask", 0)

	# Not import_images(): it uploads all regions again after every tile
	var control_maps: Array[Image] = []
	var blank_control: Image = null
	var regions_x := _dem_dim.x / region_n
	for i in range(_region_images.size()):
		var region: Resource = ClassDB.instantiate("Terrain3DRegion")
		region.set("region_size", region_n)
		region.set("vertex_spacing", vertex_spacing)
		region.set("location", Vector2i(i % regions_x, i / regions_x) + first_region)
		region.set("height_map", _region_images[i])
		terrain3d_data.call("add_region", region, false)
		# Our shader paints real maps without these two; at full size they would take 470 MB of video memory on the largest map
		var control: Image = region.get("control_map")
		if blank_control == null:
			blank_control = control.duplicate()
		for unused: Image in [control, region.get("color_map")]:
			unused.clear_mipmaps()
			unused.crop(1, 1)
		control_maps.append(control)
	_region_images.clear()
	terrain3d_hole_count = 0
	terrain3d_data.call("update_maps", 3, true, false)
	terrain3d_data.call("calc_height_range", true)
	for control in control_maps:
		control.copy_from(blank_control) # the collision reads it from the main memory

	# Quick sanity check on Terrain3D world-coordinate mapping with vertex_spacing > 1
	terrain3d_region_count = int(terrain3d_data.call("get_region_count"))
	var test_x := 48.0
	var test_z := -649.0
	var h_dem := get_terrain_height(test_x, test_z)
	var test_px := Vector2i(((Vector2(test_x, test_z) + half_world) / vertex_spacing).floor())
	var test_region: Resource = terrain3d_data.call("get_region", test_px / region_n + first_region)
	var h_t3d := (test_region.get("height_map") as Image).get_pixelv(test_px % region_n).r
	print("REAL_T3D map=%s regions=%d spacing=%.2f h_dem=%.1f h_t3d=%.1f delta=%.2f" % [map_mode, terrain3d_region_count, vertex_spacing, h_dem, h_t3d, h_t3d - h_dem])

	var prefixes: Array[String] = ["rock", "forest", "meadow", "cobble", "snow", "dirt", "asphalt"]
	for i in range(prefixes.size()):
		var pref := prefixes[i]
		var ta: Resource = ClassDB.instantiate("Terrain3DTextureAsset") as Resource
		if ta != null:
			ta.set("name", pref)
			ta.set("id", i)
			ta.set("albedo_texture", _create_asset_texture_copy(_terrain_textures.get(pref + "_albedo"), Color(0.5, 0.5, 0.5, 1.0)))
			ta.set("normal_texture", _create_asset_texture_copy(_terrain_textures.get(pref + "_normal"), Color(0.5, 0.5, 1.0, 1.0)))
			ta.set("uv_scale", 0.11)
			ta.set("roughness", 0.85)
			terrain3d_assets.call("set_texture_asset", i, ta)
	terrain3d_assets.call("update_texture_list")
	terrain3d_asset_count = int(terrain3d_assets.call("get_texture_count"))

	_terrain3d_shader = load("res://shaders/terrain3d_alpine.gdshader") as Shader
	terrain3d_material.call("set_world_background", 0)
	terrain3d_material.call("set_shader_override_enabled", true)
	terrain3d_material.call("set_shader_override", _terrain3d_shader)
	terrain3d_material.call("update", 7)

	_set_terrain_param("splat_tex", splat_texture)
	_set_terrain_param("macro_normal_tex", macro_normal_texture)
	_set_terrain_param("world_size", world_size)
	_set_terrain_param("water_y", -9999.0)
	_set_terrain_param("real_tatry_mode", true)
	_set_terrain_param("real_base_asl", elevation_offset_m)
	_set_terrain_param("water_level_tex", _make_water_level_texture())
	_set_terrain_param("cover_tex", ImageTexture.create_from_image(Image.create_from_data(_cover_dim.x, _cover_dim.y, false, Image.FORMAT_R8, _cover)))
	_set_terrain_param("slope_overlay", slope_overlay)
	for key_var in _terrain_textures.keys():
		var key := String(key_var)
		_set_terrain_param(key, _terrain_textures[key])

	using_terrain3d = terrain3d_region_count >= 4

func _build_velicka_water_and_waterfall() -> void:
	# Build exact OSM polygon meshes for real tarns (Velické pleso, Dlhé pleso, etc.)
	real_water_meshes.clear()
	for trn in real_tarns:
		var poly: PackedVector2Array = trn["polygon"]
		var wy := float(trn["water_y"])
		var tris := Geometry2D.triangulate_polygon(poly)
		if tris.is_empty():
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for idx_i in range(0, tris.size(), 3):
			# Ensure upward (+Y) winding
			var p0: Vector2 = poly[tris[idx_i]]
			var p1: Vector2 = poly[tris[idx_i + 1]]
			var p2: Vector2 = poly[tris[idx_i + 2]]
			var v0 := Vector3(p0.x, wy, p0.y)
			var v1 := Vector3(p1.x, wy, p1.y)
			var v2 := Vector3(p2.x, wy, p2.y)
			var nrm := (v1 - v0).cross(v2 - v0)
			if nrm.y < 0.0:
				var tmp := v1
				v1 = v2
				v2 = tmp
			for v in [v0, v1, v2]:
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(v.x * 0.04, v.z * 0.04))
				st.add_vertex(v)
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = water_material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		real_water_meshes.append(mi)

	# Two reflection probes follow the player to the nearest tarns
	for i in range(mini(2, real_tarns.size())):
		var lp := ReflectionProbe.new()
		lp.interior = false
		lp.enable_shadows = false
		lp.intensity = 0.90
		lp.update_mode = ReflectionProbe.UPDATE_ONCE
		lp.ambient_mode = ReflectionProbe.AMBIENT_DISABLED # the shore does not keep the light of the hour when it was taken
		add_child(lp)
		lake_probes.append(lp)
		_place_probe(lp, i)

	# Build all real waterfall cascade chutes + soft mist (Velický vodopád, Obrovský vodopád, etc.)
	var wfs: Array = real_map_data.get("waterfalls", [])
	if not wfs.is_empty():
		# Shared by all waterfalls, so update_weather() animates every veil
		waterfall_veil_material = waterfall_material.duplicate() as ShaderMaterial
		waterfall_veil_material.set_shader_parameter("u_veil", 1.0)
	for wf_i in range(wfs.size()):
		var wf: Dictionary = wfs[wf_i]
		var ta: Array = wf.get("top", [0.0, 820.0, -1100.0])
		var ba: Array = wf.get("bottom", [0.0, 805.0, -1080.0])
		var p_top := Vector3(float(ta[0]), float(ta[1]), float(ta[2]))
		var p_bot := Vector3(float(ba[0]), float(ba[1]), float(ba[2]))
		var wf_w := float(wf.get("width", 8.0))
		var small := wf_w < 4.0 # in the gorges
		var fall_dir := Vector2(p_bot.x - p_top.x, p_bot.z - p_top.z)
		var yaw := atan2(fall_dir.x, fall_dir.y)
		var fall_len := fall_dir.length() + 6.0
		fall_dir = fall_dir.normalized()
		var side_dir := Vector2(fall_dir.y, -fall_dir.x)
		var start := Vector2(p_top.x, p_top.z) - fall_dir * 3.0

		# Lay the cascade over the real terrain, so it neither floats above it nor sinks into it
		var wf_plane := PlaneMesh.new()
		wf_plane.size = Vector2(wf_w, fall_len)
		wf_plane.subdivide_width = 16
		wf_plane.subdivide_depth = 32
		var wf_surf := wf_plane.get_mesh_arrays()
		var wf_verts: PackedVector3Array = wf_surf[Mesh.ARRAY_VERTEX]
		for i in range(wf_verts.size()):
			var v := wf_verts[i]
			var along := v.z + fall_len * 0.5
			var mid := start + fall_dir * along
			var pt := mid + side_dir * v.x
			var ground := minf(get_terrain_height(mid.x, mid.y), get_terrain_height(pt.x, pt.y))
			var bulge := (0.45 + 0.35 * cos(v.x / wf_w * PI)) * (0.35 if small else 1.0)
			wf_verts[i] = Vector3(v.x, ground - p_bot.y + bulge, along)
		wf_surf[Mesh.ARRAY_VERTEX] = wf_verts
		var wf_raw := ArrayMesh.new()
		wf_raw.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, wf_surf)
		var wf_st := SurfaceTool.new()
		wf_st.create_from(wf_raw, 0)
		wf_st.generate_normals()
		var wf_mesh := wf_st.commit()

		var w_mi := MeshInstance3D.new()
		w_mi.mesh = wf_mesh
		w_mi.material_override = waterfall_material
		w_mi.position = Vector3(start.x, p_bot.y, start.y)
		w_mi.rotation.y = yaw
		w_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(w_mi)

		var v_mi := MeshInstance3D.new()
		v_mi.mesh = wf_mesh
		v_mi.material_override = waterfall_veil_material
		v_mi.position = w_mi.position + Vector3(0.0, 0.18 if small else 0.5, 0.0)
		v_mi.rotation.y = yaw
		v_mi.scale = Vector3(1.12, 1.0, 1.0)
		v_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(v_mi)

		var m_part := GPUParticles3D.new()
		m_part.amount = 60 if small else 220
		m_part.lifetime = 2.6
		m_part.position = p_bot + Vector3(0.0, 0.4 if small else 1.2, 0.0)
		m_part.visibility_aabb = AABB(Vector3(-18.0, -4.0, -18.0), Vector3(36.0, 26.0, 36.0))
		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		pm.emission_box_extents = Vector3(wf_w * 0.7, 0.5, 0.8) if small else Vector3(wf_w * 0.7, 1.0, 3.5)
		pm.direction = Vector3(0.0, 1.0, 0.25)
		pm.spread = 36.0
		pm.initial_velocity_min = 1.6
		pm.initial_velocity_max = 3.5
		pm.gravity = Vector3(0.0, -0.7, 0.0)
		pm.scale_min = 1.4 if small else 3.2
		pm.scale_max = 3.0 if small else 6.5
		m_part.process_material = pm
		var quad := QuadMesh.new()
		quad.size = Vector2(1.0, 1.0)
		var mist_mat := StandardMaterial3D.new()
		mist_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mist_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mist_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mist_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		mist_mat.albedo_texture = _create_soft_mist_texture()
		mist_mat.albedo_color = Color(0.90, 0.95, 0.98, 0.07 if small else 0.18)
		if small: # one can stand right in it
			mist_mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
			mist_mat.distance_fade_min_distance = 1.5
			mist_mat.distance_fade_max_distance = 7.0
			m_part.visibility_range_end = 150.0
		quad.material = mist_mat
		m_part.draw_pass_1 = quad
		add_child(m_part)
		if wf_i == 0:
			waterfall_mesh = w_mi
			waterfall_veil_mesh = v_mi
			mist_particles = m_part

func _place_probe(probe: ReflectionProbe, tarn_index: int) -> void:
	var trn := real_tarns[tarn_index]
	var c: Vector2 = trn["center"]
	var span := float(trn["radius"]) * 2.8
	probe.size = Vector3(span, 80.0, span)
	probe.position = Vector3(c.x, float(trn["water_y"]) + 16.0, c.y) # moving it renders the reflection again
	probe.set_meta("tarn", tarn_index)

func update_lake_probes(player_pos: Vector3) -> void:
	if not is_real_tatry_map() or lake_probes.is_empty():
		return
	var p := Vector2(player_pos.x, player_pos.z)
	var near: Array = []
	for i in range(real_tarns.size()):
		var trn := real_tarns[i]
		var d := p.distance_to(trn["center"]) - float(trn["radius"])
		if d < PROBE_RANGE and float(trn["radius"]) > 20.0:
			near.append([d, i])
	near.sort()
	near.resize(mini(near.size(), lake_probes.size()))
	var wanted := near.map(func(e): return e[1])
	var idle := lake_probes.filter(func(lp): return not wanted.has(lp.get_meta("tarn")))
	for lp in lake_probes:
		wanted.erase(lp.get_meta("tarn"))
	for i in range(wanted.size()):
		_place_probe(idle[i], wanted[i])

func _load_tatry_dem() -> void:
	var meta_path := "res://assets/terrain/tatry_dem_meta.json"
	if FileAccess.file_exists(meta_path):
		var meta_txt := FileAccess.get_file_as_string(meta_path)
		var parsed: Variant = JSON.parse_string(meta_txt)
		if typeof(parsed) == TYPE_DICTIONARY:
			var md: Dictionary = parsed
			dem_source_name = String(md.get("region_name", ""))
			dem_real_min_m = float(md.get("real_min_m", 0.0))
			dem_real_max_m = float(md.get("real_max_m", 0.0))

	var r32_path := "res://assets/terrain/tatry_dem_2048.r32"
	if FileAccess.file_exists(r32_path):
		var f: FileAccess = FileAccess.open(r32_path, FileAccess.READ)
		if f != null:
			var expected_bytes := DEM_SIZE * DEM_SIZE * 4
			var raw: PackedByteArray = f.get_buffer(expected_bytes)
			f.close()
			if raw.size() == expected_bytes:
				tatry_dem_heights = raw.to_float32_array()
	dem_loaded = tatry_dem_heights.size() == DEM_SIZE * DEM_SIZE and dem_real_max_m > 2200.0

func _active_read_cache_dir() -> String:
	if _is_startup_cache_valid_in(STARTUP_CACHE_DIR):
		return STARTUP_CACHE_DIR
	if _is_startup_cache_valid_in(RES_CACHE_DIR):
		return RES_CACHE_DIR
	return ""

func _is_startup_cache_valid() -> bool:
	return _active_read_cache_dir() != ""

func _is_startup_cache_valid_in(cache_dir: String) -> bool:
	var meta_path := cache_dir + "/cache_meta.json"
	var base_path := cache_dir + "/base_heights_961.r32"
	var macro_path := cache_dir + "/macro_normal_512.rgb8"
	var blended_path := cache_dir + "/blended_dem_2048.r32"
	if not FileAccess.file_exists(meta_path) or not FileAccess.file_exists(base_path) or not FileAccess.file_exists(macro_path) or not FileAccess.file_exists(blended_path):
		return false
	var txt := FileAccess.get_file_as_string(meta_path)
	var parsed: Variant = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
	var md: Dictionary = parsed
	return (
		int(md.get("version", 0)) == STARTUP_CACHE_VER
		and int(md.get("grid_n", 0)) == GRID_N
		and int(md.get("dem_size", 0)) == DEM_SIZE
		and absf(float(md.get("world_size", 0.0)) - TerrainMath.WORLD_SIZE) < 0.01
		and bool(md.get("dem_loaded", false)) == dem_loaded
		and absf(float(md.get("dem_real_max_m", 0.0)) - dem_real_max_m) < 0.1
	)

func _write_startup_cache_meta() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(STARTUP_CACHE_DIR))
	var meta := {
		"version": STARTUP_CACHE_VER,
		"grid_n": GRID_N,
		"dem_size": DEM_SIZE,
		"world_size": TerrainMath.WORLD_SIZE,
		"dem_loaded": dem_loaded,
		"dem_real_max_m": dem_real_max_m
	}
	var mf: FileAccess = FileAccess.open(STARTUP_CACHE_DIR + "/cache_meta.json", FileAccess.WRITE)
	if mf != null:
		mf.store_string(JSON.stringify(meta))
		mf.close()

func _init_heights_and_splat() -> void:
	splat_image = Image.create(SPLAT_SIZE, SPLAT_SIZE, false, Image.FORMAT_RGBA8)
	splat_image.fill(Color(0.0, 0.0, 0.0, 0.0))
	splat_texture = ImageTexture.create_from_image(splat_image)

	var macro_n := 512
	var read_dir := _active_read_cache_dir()
	var base_path := STARTUP_CACHE_DIR + "/base_heights_961.r32"
	var macro_path := STARTUP_CACHE_DIR + "/macro_normal_512.rgb8"
	if read_dir != "":
		var fb: FileAccess = FileAccess.open(read_dir + "/base_heights_961.r32", FileAccess.READ)
		var fm: FileAccess = FileAccess.open(read_dir + "/macro_normal_512.rgb8", FileAccess.READ)
		if fb != null and fm != null:
			var b_raw: PackedByteArray = fb.get_buffer(GRID_N * GRID_N * 4)
			var m_raw: PackedByteArray = fm.get_buffer(macro_n * macro_n * 3)
			fb.close()
			fm.close()
			if b_raw.size() == GRID_N * GRID_N * 4 and m_raw.size() == macro_n * macro_n * 3:
				base_heights = b_raw.to_float32_array()
				live_heights = base_heights.duplicate()
				var m_cached := Image.create_from_data(macro_n, macro_n, false, Image.FORMAT_RGB8, m_raw)
				macro_normal_texture = ImageTexture.create_from_image(m_cached)
				return

	_rebuilt_base_cache = true
	base_heights.resize(GRID_N * GRID_N)
	live_heights.resize(GRID_N * GRID_N)
	for iz in range(GRID_N):
		var z := -TerrainMath.HALF_WORLD + float(iz) * GRID_STEP
		for ix in range(GRID_N):
			var x := -TerrainMath.HALF_WORLD + float(ix) * GRID_STEP
			var h := TerrainMath.get_base_height(x, z)
			var idx := iz * GRID_N + ix
			base_heights[idx] = h
			live_heights[idx] = h

	var m_img := Image.create(macro_n, macro_n, false, Image.FORMAT_RGB8)
	var d_step := 1.8
	for pz in range(macro_n):
		var wz := -TerrainMath.HALF_WORLD + (float(pz) + 0.5) / float(macro_n) * TerrainMath.WORLD_SIZE
		for px in range(macro_n):
			var wx := -TerrainMath.HALF_WORLD + (float(px) + 0.5) / float(macro_n) * TerrainMath.WORLD_SIZE
			var hc := get_terrain_height(wx, wz)
			var hl := get_terrain_height(wx - d_step, wz)
			var hr := get_terrain_height(wx + d_step, wz)
			var hd := get_terrain_height(wx, wz - d_step)
			var hu := get_terrain_height(wx, wz + d_step)
			var n := Vector3(hl - hr, 2.0 * d_step, hd - hu).normalized()
			var curv := clampf(0.5 + (hc - (hl + hr + hd + hu) * 0.25) * 0.22, 0.05, 0.95)
			m_img.set_pixel(px, pz, Color(clampf(n.x * 0.5 + 0.5, 0.0, 1.0), clampf(n.z * 0.5 + 0.5, 0.0, 1.0), curv, 1.0))
	macro_normal_texture = ImageTexture.create_from_image(m_img)

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(STARTUP_CACHE_DIR))
	if not ClassDB.class_exists("Terrain3D"):
		_write_startup_cache_meta()
	var wf_b: FileAccess = FileAccess.open(base_path, FileAccess.WRITE)
	if wf_b != null:
		wf_b.store_buffer(base_heights.to_byte_array())
		wf_b.close()
	else:
		push_warning("TerrainSystem: failed to write cache file: " + base_path)
	var wf_m: FileAccess = FileAccess.open(macro_path, FileAccess.WRITE)
	if wf_m != null:
		wf_m.store_buffer(m_img.get_data())
		wf_m.close()
	else:
		push_warning("TerrainSystem: failed to write cache file: " + macro_path)

func _init_materials() -> void:
	_terrain_textures.clear()
	for prefix in ["rock", "forest", "meadow", "cobble", "snow", "dirt", "asphalt"]:
		_terrain_textures[prefix + "_albedo"] = load("res://assets/textures/" + prefix + "_albedo.png")
		_terrain_textures[prefix + "_normal"] = load("res://assets/textures/" + prefix + "_normal.png")
		_terrain_textures[prefix + "_orm"] = load("res://assets/textures/" + prefix + "_orm.png")

	if not ClassDB.class_exists("Terrain3D"):
		_ensure_fallback_terrain_material()

	water_material = ShaderMaterial.new()
	water_material.shader = load("res://shaders/water_alpine.gdshader")

	waterfall_material = ShaderMaterial.new()
	waterfall_material.shader = load("res://shaders/waterfall.gdshader")

func _ensure_fallback_terrain_material() -> void:
	if terrain_material != null:
		return
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = load("res://shaders/terrain_alpine.gdshader")
	terrain_material.set_shader_parameter("splat_tex", splat_texture)
	terrain_material.set_shader_parameter("macro_normal_tex", macro_normal_texture)
	terrain_material.set_shader_parameter("world_size", TerrainMath.WORLD_SIZE)
	terrain_material.set_shader_parameter("water_y", TerrainMath.WATER_Y)
	terrain_material.set_shader_parameter("slope_overlay", slope_overlay)
	for key_var in _terrain_textures.keys():
		var key := String(key_var)
		terrain_material.set_shader_parameter(key, _terrain_textures[key])

func _set_terrain_param(param_name: String, val: Variant) -> void:
	var sn := StringName(param_name)
	if terrain3d_material != null:
		terrain3d_material.call("set_shader_param", sn, val)
		var m_rid: RID = terrain3d_material.call("get_material_rid")
		if m_rid.is_valid():
			var rs_val: Variant = (val as Texture2D).get_rid() if val is Texture2D else val
			RenderingServer.material_set_param(m_rid, sn, rs_val)
	if terrain_material != null:
		terrain_material.set_shader_parameter(param_name, val)

func _create_asset_texture_copy(_tex: Texture2D, fallback_col: Color) -> ImageTexture:
	# terrain3d_alpine.gdshader binds full-res textures directly via shader override;
	# use tiny placeholder textures here to avoid 14x 2K CPU decompress/resize stalls on startup.
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(fallback_col)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _is_terrain3d_portal_hole(wx: float, wz: float) -> bool:
	for cave_var in TerrainMath.CAVE_DEFS:
		var cave: Dictionary = cave_var
		var portals: Array = cave["portals"]
		for pt_var in portals:
			var pt: Dictionary = pt_var
			var ppos: Vector3 = pt["pos"]
			var in_dir: Vector2 = pt["in_dir"]
			var side_dir := Vector2(-in_dir.y, in_dir.x)
			var rel := Vector2(wx - ppos.x, wz - ppos.z)
			var along := rel.dot(in_dir)
			var across := absf(rel.dot(side_dir))
			if along >= -0.2 and along <= 4.4 and across <= float(pt["rx"]) * 0.84:
				# Only punch vertices below the cave arch ceiling so upper cliff overburden stays rock-solid
				if _sample_grid_height(wx, wz, day0_peek) <= ppos.y + float(pt["ry"]) - 0.5:
					return true
	return false

func _build_all_region_height_images(region_origins: Array[Vector2i], use_base: bool) -> Array[Image]:
	var read_dir := _active_read_cache_dir()
	var blended_cache_path := STARTUP_CACHE_DIR + "/blended_dem_2048.r32"
	var expected_bytes := DEM_SIZE * DEM_SIZE * 4
	if (use_base or not _has_live_height_changes) and not _rebuilt_base_cache and read_dir != "":
		var fc: FileAccess = FileAccess.open(read_dir + "/blended_dem_2048.r32", FileAccess.READ)
		if fc != null:
			var raw: PackedByteArray = fc.get_buffer(expected_bytes)
			fc.close()
			if raw.size() == expected_bytes:
				var cached_img := Image.create_from_data(DEM_SIZE, DEM_SIZE, false, Image.FORMAT_RF, raw)
				var cached_out: Array[Image] = []
				for org in region_origins:
					cached_out.append(cached_img.get_region(Rect2i(org.x + 1024, org.y + 1024, 1024, 1024)))
				return cached_out

	var full_floats := PackedFloat32Array()
	if dem_loaded and tatry_dem_heights.size() == DEM_SIZE * DEM_SIZE:
		full_floats = tatry_dem_heights.duplicate()
	else:
		full_floats.resize(DEM_SIZE * DEM_SIZE)
		full_floats.fill(14.0)

	var heights := base_heights if use_base else live_heights
	var half_w := TerrainMath.HALF_WORLD
	var inv_step := 1.0 / GRID_STEP
	var max_seg := GRID_SEGMENTS - 1
	var inv_blend := 1.0 / 280.0

	for wz_i in range(-1024, 1024):
		var wz := float(wz_i)
		var abs_z := absf(wz)
		if abs_z >= 1012.0:
			continue
		var cz := wz if abs_z <= half_w else (-half_w if wz < 0.0 else half_w)
		var fz := clampf((cz + half_w) * inv_step, 0.0, float(GRID_SEGMENTS))
		var iz := mini(int(floor(fz)), max_seg)
		var tz := fz - float(iz)
		var row0 := iz * GRID_N
		var row1 := (iz + 1) * GRID_N
		var out_row := (wz_i + 1024) * DEM_SIZE

		for wx_i in range(-1024, 1024):
			var wx := float(wx_i)
			var abs_x := absf(wx)
			var r_box := abs_x if abs_x >= abs_z else abs_z
			if r_box >= 1012.0:
				continue
			var out_idx := out_row + (wx_i + 1024)
			var cx := wx if abs_x <= half_w else (-half_w if wx < 0.0 else half_w)
			var fx := clampf((cx + half_w) * inv_step, 0.0, float(GRID_SEGMENTS))
			var ix := mini(int(floor(fx)), max_seg)
			var tx := fx - float(ix)
			var h00 := heights[row0 + ix]
			var h10 := heights[row0 + ix + 1]
			var h01 := heights[row1 + ix]
			var h11 := heights[row1 + ix + 1]
			var h0 := h00 + (h10 - h00) * tx
			var h1 := h01 + (h11 - h01) * tx
			var edge_h := h0 + (h1 - h0) * tz
			if r_box <= 730.0:
				full_floats[out_idx] = edge_h
			else:
				var ox_d := maxf(abs_x - 730.0, 0.0)
				var oz_d := maxf(abs_z - 730.0, 0.0)
				var r_rad := sqrt(ox_d * ox_d + oz_d * oz_d)
				var t := clampf(r_rad * inv_blend, 0.0, 1.0)
				t = t * t * (3.0 - 2.0 * t)
				full_floats[out_idx] = edge_h + (full_floats[out_idx] - edge_h) * t

	if (use_base or not _has_live_height_changes) and full_floats.size() == DEM_SIZE * DEM_SIZE:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(STARTUP_CACHE_DIR))
		var wf_c: FileAccess = FileAccess.open(blended_cache_path, FileAccess.WRITE)
		if wf_c != null:
			wf_c.store_buffer(full_floats.to_byte_array())
			wf_c.close()
			_write_startup_cache_meta()
			_rebuilt_base_cache = false
		else:
			push_warning("TerrainSystem: failed to write cache file: " + blended_cache_path)

	var full_img := Image.create_from_data(DEM_SIZE, DEM_SIZE, false, Image.FORMAT_RF, full_floats.to_byte_array())
	var out: Array[Image] = []
	for org in region_origins:
		out.append(full_img.get_region(Rect2i(org.x + 1024, org.y + 1024, 1024, 1024)))
	return out

func _build_terrain3d() -> void:
	terrain3d_node = ClassDB.instantiate("Terrain3D") as Node3D
	if terrain3d_node == null:
		return
	terrain3d_node.name = "Terrain3DWorld"
	terrain3d_node.set("free_editor_textures", false)
	add_child(terrain3d_node)

	terrain3d_data = terrain3d_node.get("data")
	terrain3d_material = terrain3d_node.get("material")
	terrain3d_assets = terrain3d_node.get("assets")
	terrain3d_collision = terrain3d_node.get("collision")
	if terrain3d_data == null or terrain3d_material == null or terrain3d_assets == null:
		terrain3d_node.queue_free()
		terrain3d_node = null
		return

	terrain3d_node.call("change_region_size", 1024)
	terrain3d_node.set("vertex_spacing", 1.0)
	terrain3d_node.set("mesh_lods", 7)
	terrain3d_node.set("mesh_size", 48)
	terrain3d_node.set("cull_margin", 90.0)
	terrain3d_node.set("cast_shadows", RenderingServer.SHADOW_CASTING_SETTING_ON)
	terrain3d_node.set("gi_mode", GeometryInstance3D.GI_MODE_STATIC)
	terrain3d_node.set("collision_mode", 0) # Built once in finalize_startup_collision() after wildlife trails carve
	terrain3d_node.set("collision_layer", 1)
	terrain3d_node.set("collision_mask", 0)

	var region_origins: Array[Vector2i] = [
		Vector2i(-1024, -1024),
		Vector2i(0, -1024),
		Vector2i(-1024, 0),
		Vector2i(0, 0)
	]
	var region_imgs := _build_all_region_height_images(region_origins, day0_peek)
	for i in range(region_origins.size()):
		var org := region_origins[i]
		terrain3d_data.call("import_images", [region_imgs[i], null, null], Vector3(float(org.x), 0.0, float(org.y)), 0.0, 1.0)

	# Punch native Terrain3D holes at all cave portal openings
	terrain3d_hole_count = 0
	var checked_holes := {}
	for cave_var in TerrainMath.CAVE_DEFS:
		var cave: Dictionary = cave_var
		var portals: Array = cave["portals"]
		for pt_var in portals:
			var pt: Dictionary = pt_var
			var ppos: Vector3 = pt["pos"]
			var min_x := int(floor(ppos.x)) - 14
			var max_x := int(ceil(ppos.x)) + 14
			var min_z := int(floor(ppos.z)) - 14
			var max_z := int(ceil(ppos.z)) + 14
			for wz in range(min_z, max_z + 1):
				for wx in range(min_x, max_x + 1):
					var key := Vector2i(wx, wz)
					if checked_holes.has(key):
						continue
					checked_holes[key] = true
					if _is_terrain3d_portal_hole(float(wx), float(wz)):
						terrain3d_data.call("set_control_hole", Vector3(float(wx), 0.0, float(wz)), true)
						terrain3d_hole_count += 1

	terrain3d_data.call("update_maps", 3, true, false) # TYPE_MAX = 3
	terrain3d_data.call("calc_height_range", true)

	# Populate Terrain3DAssets with normalized 256x256 asset entries
	var prefixes: Array[String] = ["rock", "forest", "meadow", "cobble", "snow", "dirt", "asphalt"]
	for i in range(prefixes.size()):
		var pref := prefixes[i]
		var ta: Resource = ClassDB.instantiate("Terrain3DTextureAsset") as Resource
		if ta != null:
			ta.set("name", pref)
			ta.set("id", i)
			ta.set("albedo_texture", _create_asset_texture_copy(_terrain_textures.get(pref + "_albedo"), Color(0.5, 0.5, 0.5, 1.0)))
			ta.set("normal_texture", _create_asset_texture_copy(_terrain_textures.get(pref + "_normal"), Color(0.5, 0.5, 1.0, 1.0)))
			ta.set("uv_scale", 0.11)
			ta.set("roughness", 0.85)
			terrain3d_assets.call("set_texture_asset", i, ta)
	terrain3d_assets.call("update_texture_list")
	terrain3d_asset_count = int(terrain3d_assets.call("get_texture_count"))

	_terrain3d_shader = load("res://shaders/terrain3d_alpine.gdshader") as Shader
	terrain3d_material.call("set_world_background", 0) # NONE
	terrain3d_material.call("set_shader_override_enabled", true)
	terrain3d_material.call("set_shader_override", _terrain3d_shader)
	terrain3d_material.call("update", 7) # FULL_REBUILD

	_set_terrain_param("splat_tex", splat_texture)
	_set_terrain_param("macro_normal_tex", macro_normal_texture)
	_set_terrain_param("world_size", world_size)
	_set_terrain_param("water_y", TerrainMath.WATER_Y)
	_set_terrain_param("slope_overlay", slope_overlay)
	for key_var in _terrain_textures.keys():
		var key := String(key_var)
		_set_terrain_param(key, _terrain_textures[key])

	terrain3d_region_count = int(terrain3d_data.call("get_region_count"))
	using_terrain3d = terrain3d_region_count >= 4
	if not using_terrain3d:
		push_warning("TerrainSystem: Terrain3D loaded fewer than 4 regions (%d); falling back to chunk meshes." % terrain3d_region_count)
		terrain3d_node.queue_free()
		terrain3d_node = null
		terrain3d_data = null
		terrain3d_material = null
		terrain3d_assets = null
		terrain3d_collision = null

func finalize_startup_collision() -> void:
	if not using_terrain3d or terrain3d_node == null:
		return
	# FullGame builds the whole map at once; a map of dozens of regions only needs the ground around the player
	terrain3d_node.set("collision_mode", 1 if terrain3d_region_count > 4 else 3)
	terrain3d_node.set("collision_layer", 1)
	terrain3d_node.set("collision_mask", 0)

func sync_camera(cam: Camera3D) -> void:
	if using_terrain3d and terrain3d_node != null and cam != null:
		terrain3d_node.call("set_camera", cam)
		terrain3d_node.call("set_clipmap_target", cam)
		terrain3d_node.call("set_collision_target", cam)

func snap_clipmap() -> void:
	if using_terrain3d and terrain3d_node != null:
		terrain3d_node.call("snap")

func _build_all_chunks() -> void:
	for cz in range(CHUNKS_PER_AXIS):
		for cx in range(CHUNKS_PER_AXIS):
			var mi := MeshInstance3D.new()
			mi.material_override = terrain_material
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			add_child(mi)
			chunk_meshes.append(mi)

			var body := StaticBody3D.new()
			body.collision_layer = 1
			var col := CollisionShape3D.new()
			body.add_child(col)
			add_child(body)
			chunk_colliders.append(col)

			_rebuild_chunk(cx, cz)

func _rebuild_chunk(cx: int, cz: int) -> void:
	var chunk_idx := cz * CHUNKS_PER_AXIS + cx
	var start_x := cx * CHUNK_QUADS
	var start_z := cz * CHUNK_QUADS
	var verts_per_side := CHUNK_QUADS + 1
	var v_count := verts_per_side * verts_per_side

	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	positions.resize(v_count)
	normals.resize(v_count)
	colors.resize(v_count)

	var heights := base_heights if day0_peek else live_heights

	for lz in range(verts_per_side):
		var gz := start_z + lz
		var z := -TerrainMath.HALF_WORLD + float(gz) * GRID_STEP
		for lx in range(verts_per_side):
			var gx := start_x + lx
			var x := -TerrainMath.HALF_WORLD + float(gx) * GRID_STEP
			var idx := gz * GRID_N + gx
			var h := heights[idx]

			var h_l := heights[gz * GRID_N + maxi(0, gx - 1)]
			var h_r := heights[gz * GRID_N + mini(GRID_SEGMENTS, gx + 1)]
			var h_d := heights[maxi(0, gz - 1) * GRID_N + gx]
			var h_u := heights[mini(GRID_SEGMENTS, gz + 1) * GRID_N + gx]

			var h_l3 := heights[gz * GRID_N + maxi(0, gx - 3)]
			var h_r3 := heights[gz * GRID_N + mini(GRID_SEGMENTS, gx + 3)]
			var h_d3 := heights[maxi(0, gz - 3) * GRID_N + gx]
			var h_u3 := heights[mini(GRID_SEGMENTS, gz + 3) * GRID_N + gx]

			var n := Vector3(h_l - h_r, 2.0 * GRID_STEP, h_d - h_u).normalized()
			var avg_1 := (h_l + h_r + h_d + h_u) * 0.25
			var avg_3 := (h_l3 + h_r3 + h_d3 + h_u3) * 0.25
			var concavity := clampf((avg_1 - h) * 0.42 + (avg_3 - h) * 0.16, 0.0, 0.62)
			var ao := 1.0 - concavity

			var v_idx := lz * verts_per_side + lx
			positions[v_idx] = Vector3(x, h, z)
			normals[v_idx] = n
			colors[v_idx] = Color(ao, ao, ao, 1.0)

	var indices := PackedInt32Array()
	for lz in range(CHUNK_QUADS):
		var gz := start_z + lz
		var qz := -TerrainMath.HALF_WORLD + (float(gz) + 0.5) * GRID_STEP
		for lx in range(CHUNK_QUADS):
			var gx := start_x + lx
			var qx := -TerrainMath.HALF_WORLD + (float(gx) + 0.5) * GRID_STEP
			if TerrainMath.is_cave_portal_hole(qx, qz):
				continue
			var a := lz * verts_per_side + lx
			var b := a + 1
			var c := (lz + 1) * verts_per_side + lx
			var d := c + 1
			indices.append(a)
			indices.append(b)
			indices.append(c)
			indices.append(b)
			indices.append(d)
			indices.append(c)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	chunk_meshes[chunk_idx].mesh = mesh
	chunk_colliders[chunk_idx].shape = mesh.create_trimesh_shape()

func _build_horizon_skirt() -> void:
	var ang_segs := 320
	var rad_segs := 56
	var v_count := (rad_segs + 1) * (ang_segs + 1)

	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	positions.resize(v_count)
	normals.resize(v_count)
	colors.resize(v_count)

	for ir in range(rad_segs + 1):
		var t := float(ir) / float(rad_segs)
		var t_ease := pow(t, 1.28)
		for ia in range(ang_segs + 1):
			var theta := (float(ia) / float(ang_segs)) * TAU
			var c := cos(theta)
			var s := sin(theta)
			var square_r := TerrainMath.HALF_WORLD / maxf(absf(c), absf(s))
			var outer_r := 2200.0
			var r := lerpf(square_r, outer_r, t_ease)
			var x := c * r
			var z := s * r

			var h: float
			if ir == 0:
				h = TerrainMath.get_base_height(
					clampf(x, -TerrainMath.HALF_WORLD, TerrainMath.HALF_WORLD),
					clampf(z, -TerrainMath.HALF_WORLD, TerrainMath.HALF_WORLD)
				)
			else:
				var base := TerrainMath.get_base_height(x, z)
				var ridge := TerrainMath.ridged_fbm(x * 0.0072 + 8.3, z * 0.0072 + 14.2, 5)
				var sub_peaks := TerrainMath.ridged_fbm(x * 0.019 + 3.1, z * 0.019 + 6.4, 3)
				var crags := TerrainMath.voronoi_crag(x * 0.012, z * 0.012)
				var south_cut := 1.0 - TerrainMath._smoothstep(0.25, 0.95, s) * 0.72
				var spire_profile := pow(ridge, 1.55) * 165.0 + pow(sub_peaks, 1.45) * 48.0 + (crags - 0.35) * 34.0
				var climb := TerrainMath._smoothstep(0.02, 0.80, t) * (32.0 + spire_profile) * south_cut
				h = base + climb

			var idx := ir * (ang_segs + 1) + ia
			positions[idx] = Vector3(x, h, z)

	# Compute smooth normals & neighbor concavity AO
	for ir in range(rad_segs + 1):
		for ia in range(ang_segs + 1):
			var idx := ir * (ang_segs + 1) + ia
			var ia_l := (ia - 1 + ang_segs) % ang_segs
			var ia_r := (ia + 1) % ang_segs
			var ir_d := maxi(0, ir - 1)
			var ir_u := mini(rad_segs, ir + 1)
			var p_l := positions[ir * (ang_segs + 1) + ia_l]
			var p_r := positions[ir * (ang_segs + 1) + ia_r]
			var p_d := positions[ir_d * (ang_segs + 1) + ia]
			var p_u := positions[ir_u * (ang_segs + 1) + ia]
			var n := (p_r - p_l).cross(p_u - p_d).normalized()
			if n.y < 0.0:
				n = -n
			normals[idx] = n
			var avg_nb := (p_l.y + p_r.y + p_d.y + p_u.y) * 0.25
			var concavity := clampf((avg_nb - positions[idx].y) * 0.12, 0.0, 0.58)
			var ao := 1.0 - concavity
			colors[idx] = Color(ao, ao, ao, 1.0)

	var indices := PackedInt32Array()
	indices.resize(rad_segs * ang_segs * 6)
	var k := 0
	for ir in range(rad_segs):
		for ia in range(ang_segs):
			var a := ir * (ang_segs + 1) + ia
			var b := a + 1
			var c := (ir + 1) * (ang_segs + 1) + ia
			var d := c + 1
			indices[k] = a
			indices[k + 1] = c
			indices[k + 2] = b
			indices[k + 3] = b
			indices[k + 4] = c
			indices[k + 5] = d
			k += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	horizon_mesh = MeshInstance3D.new()
	horizon_mesh.mesh = mesh
	horizon_mesh.material_override = terrain_material
	horizon_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(horizon_mesh)

func _make_water_disc_mesh(radius: float, rings: int = 10, segs: int = 48) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r in range(rings):
		var r0 := radius * (float(r) / float(rings))
		var r1 := radius * (float(r + 1) / float(rings))
		for s in range(segs):
			var a0 := float(s) / float(segs) * TAU
			var a1 := float(s + 1) / float(segs) * TAU
			var p00 := Vector3(cos(a0) * r0, 0.0, sin(a0) * r0)
			var p01 := Vector3(cos(a1) * r0, 0.0, sin(a1) * r0)
			var p10 := Vector3(cos(a0) * r1, 0.0, sin(a0) * r1)
			var p11 := Vector3(cos(a1) * r1, 0.0, sin(a1) * r1)
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(p00.x / radius * 0.5 + 0.5, p00.z / radius * 0.5 + 0.5))
			st.add_vertex(p00)
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(p11.x / radius * 0.5 + 0.5, p11.z / radius * 0.5 + 0.5))
			st.add_vertex(p11)
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(p10.x / radius * 0.5 + 0.5, p10.z / radius * 0.5 + 0.5))
			st.add_vertex(p10)
			if r > 0:
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(p00.x / radius * 0.5 + 0.5, p00.z / radius * 0.5 + 0.5))
				st.add_vertex(p00)
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(p01.x / radius * 0.5 + 0.5, p01.z / radius * 0.5 + 0.5))
				st.add_vertex(p01)
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(p11.x / radius * 0.5 + 0.5, p11.z / radius * 0.5 + 0.5))
				st.add_vertex(p11)
	st.index()
	return st.commit()

func _build_water_and_waterfall() -> void:
	# Main Lake + Extended Southern River & Delta Water Plane
	var plane := PlaneMesh.new()
	plane.size = Vector2(420.0, 820.0)
	plane.subdivide_width = 140
	plane.subdivide_depth = 200
	water_mesh = MeshInstance3D.new()
	water_mesh.mesh = plane
	water_mesh.material_override = water_material
	water_mesh.position = Vector3(10.0, TerrainMath.WATER_Y, 360.0)
	water_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water_mesh)

	# Upper Tarn Pool (subdivided top disc tucked cleanly into banks)
	tarn_mesh = MeshInstance3D.new()
	tarn_mesh.mesh = _make_water_disc_mesh(21.5, 8, 48)
	tarn_mesh.material_override = water_material
	tarn_mesh.position = Vector3(0.0, TerrainMath.UPPER_TARN_Y, -68.0)
	tarn_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(tarn_mesh)

	# NE Azure Mirror Tarn Pool
	azure_tarn_mesh = MeshInstance3D.new()
	azure_tarn_mesh.mesh = _make_water_disc_mesh(51.0, 12, 64)
	azure_tarn_mesh.material_override = water_material
	azure_tarn_mesh.position = Vector3(235.0, TerrainMath.AZURE_TARN_Y, -225.0)
	azure_tarn_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(azure_tarn_mesh)

	# NW Frostfang Glacial Pond
	frost_pond_mesh = MeshInstance3D.new()
	frost_pond_mesh.mesh = _make_water_disc_mesh(25.5, 8, 48)
	frost_pond_mesh.material_override = water_material
	frost_pond_mesh.position = Vector3(-195.0, TerrainMath.FROST_POND_Y, -205.0)
	frost_pond_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(frost_pond_mesh)

	# Outdoor lake ReflectionProbes for crisp distant mountain & sky reflections
	for p_spec_var in [
		{"pos": Vector3(4.0, 14.0, 12.0), "size": Vector3(135.0, 48.0, 135.0)},
		{"pos": Vector3(235.0, 34.0, -225.0), "size": Vector3(145.0, 52.0, 145.0)}
	]:
		var ps: Dictionary = p_spec_var
		var lp := ReflectionProbe.new()
		lp.position = ps["pos"]
		lp.size = ps["size"]
		lp.interior = false
		lp.box_projection = false
		lp.enable_shadows = false
		lp.intensity = 0.92
		lp.update_mode = ReflectionProbe.UPDATE_ONCE
		add_child(lp)
		lake_probes.append(lp)

	# SW Solstice Mineral Hot Springs Pool + Steam
	var hs_mat := StandardMaterial3D.new()
	hs_mat.albedo_color = Color(0.24, 0.78, 0.80, 0.86)
	hs_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	hs_mat.roughness = 0.12
	hs_mat.emission_enabled = true
	hs_mat.emission = Color(0.14, 0.56, 0.62)
	hs_mat.emission_energy_multiplier = 0.35
	hotspring_mesh = MeshInstance3D.new()
	hotspring_mesh.mesh = _make_water_disc_mesh(21.0, 8, 48)
	hotspring_mesh.material_override = hs_mat
	hotspring_mesh.position = Vector3(-155.0, TerrainMath.HOTSPRING_Y, 275.0)
	hotspring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(hotspring_mesh)

	hotspring_steam = GPUParticles3D.new()
	hotspring_steam.amount = 140
	hotspring_steam.lifetime = 3.4
	hotspring_steam.position = Vector3(-155.0, TerrainMath.HOTSPRING_Y + 0.35, 275.0)
	hotspring_steam.visibility_aabb = AABB(Vector3(-22.0, -4.0, -22.0), Vector3(44.0, 26.0, 44.0))
	var hsp := ParticleProcessMaterial.new()
	hsp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	hsp.emission_box_extents = Vector3(11.0, 0.4, 11.0)
	hsp.direction = Vector3(0.08, 1.0, 0.04)
	hsp.spread = 22.0
	hsp.initial_velocity_min = 0.5
	hsp.initial_velocity_max = 1.4
	hsp.gravity = Vector3(0.0, 0.25, 0.0)
	hsp.scale_min = 2.4
	hsp.scale_max = 5.2
	hotspring_steam.process_material = hsp
	var hs_quad := QuadMesh.new()
	hs_quad.size = Vector2(1.0, 1.0)
	var hs_mist_mat := StandardMaterial3D.new()
	hs_mist_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	hs_mist_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	hs_mist_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	hs_mist_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	hs_mist_mat.albedo_texture = _create_soft_mist_texture()
	hs_mist_mat.albedo_color = Color(0.94, 0.99, 1.0, 0.22)
	hs_quad.material = hs_mist_mat
	hotspring_steam.draw_pass_1 = hs_quad
	add_child(hotspring_steam)

	# Sculpted Silverveil Waterfall Chute plunging cleanly below WATER_Y
	var wf_plane := PlaneMesh.new()
	wf_plane.size = Vector2(14.5, 36.0)
	wf_plane.subdivide_width = 24
	wf_plane.subdivide_depth = 48
	var wf_surf := wf_plane.get_mesh_arrays()
	var wf_verts: PackedVector3Array = wf_surf[Mesh.ARRAY_VERTEX]
	for i in range(wf_verts.size()):
		var v := wf_verts[i]
		# PlaneMesh lies in XZ by default; map Z -> vertical drop, Y -> curve out
		var t := (v.z + 18.0) / 36.0
		var arch := sin(t * PI * 0.5) * 4.5
		var chute := cos(v.x * 0.55) * 0.45
		wf_verts[i] = Vector3(v.x, (1.0 - t) * 27.5 - 2.0, t * 23.0 + arch + chute)
	wf_surf[Mesh.ARRAY_VERTEX] = wf_verts
	var wf_raw := ArrayMesh.new()
	wf_raw.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, wf_surf)
	var wf_st := SurfaceTool.new()
	wf_st.create_from(wf_raw, 0)
	wf_st.generate_normals()
	var wf_mesh := wf_st.commit()

	waterfall_mesh = MeshInstance3D.new()
	waterfall_mesh.mesh = wf_mesh
	waterfall_mesh.material_override = waterfall_material
	waterfall_mesh.position = Vector3(0.0, TerrainMath.WATER_Y - 0.6, -45.5)
	waterfall_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(waterfall_mesh)

	waterfall_veil_material = waterfall_material.duplicate() as ShaderMaterial
	waterfall_veil_material.set_shader_parameter("u_veil", 1.0)
	waterfall_veil_mesh = MeshInstance3D.new()
	waterfall_veil_mesh.mesh = wf_mesh
	waterfall_veil_mesh.material_override = waterfall_veil_material
	waterfall_veil_mesh.position = Vector3(0.0, TerrainMath.WATER_Y - 0.4, -44.95)
	waterfall_veil_mesh.scale = Vector3(1.08, 1.0, 1.0)
	waterfall_veil_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(waterfall_veil_mesh)

	# Soft Circular Mist GPUParticles3D
	mist_particles = GPUParticles3D.new()
	mist_particles.amount = 320
	mist_particles.lifetime = 2.6
	mist_particles.position = Vector3(0.0, TerrainMath.WATER_Y + 0.8, -22.5)
	mist_particles.visibility_aabb = AABB(Vector3(-18.0, -4.0, -14.0), Vector3(36.0, 24.0, 28.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(7.5, 0.8, 3.5)
	pm.direction = Vector3(0.0, 1.0, 0.25)
	pm.spread = 35.0
	pm.initial_velocity_min = 1.8
	pm.initial_velocity_max = 3.8
	pm.gravity = Vector3(0.0, -0.8, 0.0)
	pm.scale_min = 3.5
	pm.scale_max = 7.0
	mist_particles.process_material = pm

	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	var mist_mat := StandardMaterial3D.new()
	mist_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mist_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mist_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mist_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mist_mat.albedo_texture = _create_soft_mist_texture()
	mist_mat.albedo_color = Color(0.90, 0.95, 0.98, 0.18)
	quad.material = mist_mat
	mist_particles.draw_pass_1 = quad
	add_child(mist_particles)

	# Upward plunge splash droplets at Silverveil waterfall basin
	splash_particles = GPUParticles3D.new()
	splash_particles.amount = 140
	splash_particles.lifetime = 1.15
	splash_particles.position = Vector3(0.0, TerrainMath.WATER_Y + 0.5, -22.5)
	splash_particles.visibility_aabb = AABB(Vector3(-14.0, -4.0, -10.0), Vector3(28.0, 14.0, 22.0))
	var sp_proc := ParticleProcessMaterial.new()
	sp_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	sp_proc.emission_box_extents = Vector3(6.8, 0.3, 2.2)
	sp_proc.direction = Vector3(0.0, 1.0, 0.42)
	sp_proc.spread = 48.0
	sp_proc.initial_velocity_min = 3.2
	sp_proc.initial_velocity_max = 6.2
	sp_proc.gravity = Vector3(0.0, -9.8, 0.0)
	sp_proc.scale_min = 0.04
	sp_proc.scale_max = 0.11
	splash_particles.process_material = sp_proc
	var sp_mesh := SphereMesh.new()
	sp_mesh.radius = 0.5
	sp_mesh.height = 1.0
	var sp_mat := StandardMaterial3D.new()
	sp_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sp_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sp_mat.albedo_color = Color(0.94, 0.98, 1.0, 0.68)
	sp_mesh.material = sp_mat
	splash_particles.draw_pass_1 = sp_mesh
	add_child(splash_particles)

	# Eastcrest Cascade Waterfall (Azure Mirror Tarn spillway)
	var ec_plane := PlaneMesh.new()
	ec_plane.size = Vector2(9.2, 29.0)
	ec_plane.subdivide_width = 16
	ec_plane.subdivide_depth = 32
	var ec_surf := ec_plane.get_mesh_arrays()
	var ec_verts: PackedVector3Array = ec_surf[Mesh.ARRAY_VERTEX]
	for i in range(ec_verts.size()):
		var v := ec_verts[i]
		var t := (v.z + 14.5) / 29.0
		var arch := sin(t * PI) * 1.4
		ec_verts[i] = Vector3(v.x, (1.0 - t) * 14.0 - 0.5 + arch * 0.35, t * 29.0)
	ec_surf[Mesh.ARRAY_VERTEX] = ec_verts
	var ec_raw := ArrayMesh.new()
	ec_raw.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ec_surf)
	var ec_st := SurfaceTool.new()
	ec_st.create_from(ec_raw, 0)
	ec_st.generate_normals()
	var ec_mesh := ec_st.commit()
	east_waterfall_mesh = MeshInstance3D.new()
	east_waterfall_mesh.mesh = ec_mesh
	east_waterfall_mesh.material_override = waterfall_material
	east_waterfall_mesh.position = Vector3(198.0, 14.8, -192.0)
	east_waterfall_mesh.rotation.y = atan2(-20.0, 24.0)
	east_waterfall_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(east_waterfall_mesh)

	east_mist_particles = GPUParticles3D.new()
	east_mist_particles.amount = 90
	east_mist_particles.lifetime = 2.2
	east_mist_particles.position = Vector3(178.0, 15.8, -168.0)
	east_mist_particles.visibility_aabb = AABB(Vector3(-14.0, -4.0, -14.0), Vector3(28.0, 18.0, 28.0))
	var ec_pm := ParticleProcessMaterial.new()
	ec_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	ec_pm.emission_box_extents = Vector3(4.8, 0.7, 3.0)
	ec_pm.direction = Vector3(0.0, 1.0, 0.25)
	ec_pm.spread = 32.0
	ec_pm.initial_velocity_min = 1.4
	ec_pm.initial_velocity_max = 3.0
	ec_pm.gravity = Vector3(0.0, -0.6, 0.0)
	ec_pm.scale_min = 2.6
	ec_pm.scale_max = 5.4
	east_mist_particles.process_material = ec_pm
	east_mist_particles.draw_pass_1 = quad
	add_child(east_mist_particles)

func _create_soft_mist_texture() -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in range(64):
		for x in range(64):
			var d := Vector2((float(x) - 31.5) / 31.5, (float(y) - 31.5) / 31.5).length()
			var a := clampf(1.0 - d, 0.0, 1.0)
			a = a * a
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)

func update_time(elapsed: float) -> void:
	update_weather(elapsed, {"cloud_cover": 0.30, "wetness": 0.0, "snow_cover": 0.0, "wind_level": 1.0, "rain_amount": 0.0})

func update_weather(elapsed: float, weather_state: Dictionary) -> void:
	var cloud_cover := float(weather_state.get("cloud_cover", 0.30))
	var wetness := float(weather_state.get("wetness", 0.0))
	var snow_cover := float(weather_state.get("snow_cover", 0.0))
	var wind_level := float(weather_state.get("wind_level", 1.0))
	var rain_amount := float(weather_state.get("rain_amount", 0.0))

	_set_terrain_param("u_time", elapsed)
	_set_terrain_param("u_cloud_strength", clampf(0.32 + cloud_cover * 0.54, 0.25, 0.88))
	_set_terrain_param("u_wetness", wetness)
	_set_terrain_param("u_rain_amount", rain_amount)
	_set_terrain_param("u_snow_cover", snow_cover)
	if horizon_material != null:
		horizon_material.set_shader_parameter("u_snow_cover", snow_cover)
		horizon_material.set_shader_parameter("u_time", elapsed)
		horizon_material.set_shader_parameter("u_cloud_strength", clampf(0.32 + cloud_cover * 0.54, 0.25, 0.88))

	water_material.set_shader_parameter("u_time", elapsed)
	water_material.set_shader_parameter("u_wind_strength", wind_level)
	water_material.set_shader_parameter("u_rain_amount", rain_amount)

	waterfall_material.set_shader_parameter("u_time", elapsed)
	if waterfall_veil_material != null:
		waterfall_veil_material.set_shader_parameter("u_time", elapsed)
	_fade_footprints(elapsed)

func update_swimmer_water(_elapsed: float, pos: Vector3, vel_xz: Vector2, active: bool, kick_pulse: float) -> void:
	if water_material == null:
		return
	if not active and not _last_swimmer_active:
		return
	_last_swimmer_active = active
	water_material.set_shader_parameter("u_swimmer_pos", pos)
	water_material.set_shader_parameter("u_swimmer_vel", vel_xz)
	water_material.set_shader_parameter("u_swimmer_active", 1.0 if active else 0.0)
	water_material.set_shader_parameter("u_kick_pulse", kick_pulse)

func apply_quality_preset(preset: String) -> void:
	if terrain3d_node == null:
		return
	var margin_scale := 2.4 if is_real_tatry_map() else 1.0
	if preset == "low":
		terrain3d_node.set("mesh_size", 24)
		terrain3d_node.set("cull_margin", 45.0 * margin_scale)
	elif preset == "laptop":
		terrain3d_node.set("mesh_size", 32)
		terrain3d_node.set("cull_margin", 60.0 * margin_scale)
	else:
		terrain3d_node.set("mesh_size", 48)
		terrain3d_node.set("cull_margin", 90.0 * margin_scale)
	_fit_far_land()

func trigger_water_ripple(elapsed: float, pos_xz: Vector2, intensity: float = 1.0) -> void:
	_ripple_ring[_ripple_idx] = Vector4(pos_xz.x, pos_xz.y, elapsed, clampf(intensity, 0.2, 1.5))
	_ripple_idx = (_ripple_idx + 1) % 4
	if water_material != null:
		for i in range(4):
			water_material.set_shader_parameter("u_ripple_" + str(i), _ripple_ring[i])

func _create_boot_print_textures() -> void:
	if _boot_alb_tex != null:
		return
	var w := 64
	var h := 128
	var alb := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var h_bytes := PackedByteArray()
	h_bytes.resize(w * h)
	for py in range(h):
		var v := (float(py) / float(h - 1)) * 2.0 - 1.0 # -1 toe to +1 heel
		for px in range(w):
			var u := (float(px) / float(w - 1)) * 2.0 - 1.0
			# Tapered alpine boot sole silhouette (wider forefoot, narrow arch, heel)
			var half_w := lerpf(0.68, 0.50, clampf((v + 0.5) * 0.7, 0.0, 1.0))
			if absf(v - 0.18) < 0.20:
				half_w *= 0.78
			var ud := absf(u) / half_w
			var vd := absf(v)
			var d_sole := maxf(ud * ud * 0.7 + vd * vd * 0.3, sqrt(ud * ud * 0.82 + vd * vd * 0.92))
			var rim := exp(-pow((d_sole - 0.94) / 0.14, 2.0))
			var in_sole := 1.0 - smoothstep(0.78, 1.02, d_sole)
			var arch_gap := 1.0 - smoothstep(0.08, 0.22, absf(v - 0.18))
			var tread := sin(v * 26.0) * sin(u * 14.0) * 0.5 + 0.5
			var depth_depress := clampf(in_sole * (1.0 - arch_gap * 0.72) * (0.45 + 0.55 * tread), 0.0, 1.0)
			var ht := clampf(0.52 + rim * 0.36 - depth_depress * 0.44, 0.0, 1.0)
			h_bytes[py * w + px] = int(ht * 255.0)
			var a := clampf(depth_depress * 0.82 + rim * 0.25, 0.0, 1.0) * (1.0 - smoothstep(0.88, 1.15, d_sole))
			var shade := lerpf(1.0, 0.52, depth_depress) + rim * 0.16
			alb.set_pixel(px, py, Color(shade, shade, shade, a))
	_boot_alb_tex = ImageTexture.create_from_image(alb)
	var nimg := Image.create_from_data(w, h, false, Image.FORMAT_L8, h_bytes)
	nimg.bump_map_to_normal_map(3.5)
	_boot_nrm_tex = ImageTexture.create_from_image(nimg)

func stamp_footprint(elapsed: float, pos_xz: Vector2, yaw: float, surface: String) -> void:
	if surface != "snow" and surface != "trail" and surface != "forest":
		return
	if _footprint_mat == null:
		_create_boot_print_textures()
		_footprint_mat = StandardMaterial3D.new()
		_footprint_mat.albedo_texture = _boot_alb_tex
		_footprint_mat.normal_enabled = true
		_footprint_mat.normal_texture = _boot_nrm_tex
		_footprint_mat.normal_scale = 1.6
		_footprint_mat.albedo_color = Color(0.14, 0.12, 0.10, 0.52)
		_footprint_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_footprint_mat.roughness = 0.88
		_footprint_mesh = QuadMesh.new()
		_footprint_mesh.size = Vector2(0.16, 0.31)
		_footprint_mesh.orientation = PlaneMesh.FACE_Y
	if _footprint_pool.size() < 36:
		var mi := MeshInstance3D.new()
		mi.mesh = _footprint_mesh
		var mat := _footprint_mat.duplicate() as StandardMaterial3D
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_footprint_pool.append({"mi": mi, "mat": mat, "t": -99.0, "base_a": 0.42})
	var slot: Dictionary = _footprint_pool[_footprint_idx]
	_footprint_idx = (_footprint_idx + 1) % _footprint_pool.size()
	_footprint_side = -_footprint_side
	var right_v := Vector2(cos(yaw), -sin(yaw)) * (0.11 * _footprint_side)
	var fx := pos_xz.x + right_v.x
	var fz := pos_xz.y + right_v.y
	var fy := get_terrain_height(fx, fz) + 0.025
	var n := get_terrain_normal(fx, fz)
	var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var rt_raw := fwd.cross(n)
	var rt := Vector3.RIGHT if rt_raw.length_squared() < 1e-4 else rt_raw.normalized()
	var fwd_aligned := n.cross(rt).normalized()
	var mi: MeshInstance3D = slot["mi"]
	mi.global_position = Vector3(fx, fy, fz)
	mi.basis = Basis(rt, n, -fwd_aligned)
	mi.visible = true
	var mat: StandardMaterial3D = slot["mat"]
	var base_a := 0.48 if surface == "snow" else 0.34
	mat.albedo_color = Color(0.26, 0.30, 0.36, base_a) if surface == "snow" else Color(0.12, 0.09, 0.06, base_a)
	slot["base_a"] = base_a
	slot["t"] = elapsed

func _fade_footprints(elapsed: float) -> void:
	for slot in _footprint_pool:
		var age := elapsed - float(slot["t"])
		var mi: MeshInstance3D = slot["mi"]
		if age < 0.0 or age > 18.0:
			mi.visible = false
		else:
			var mat: StandardMaterial3D = slot["mat"]
			var c := mat.albedo_color
			c.a = (1.0 - age / 18.0) * float(slot.get("base_a", 0.42))
			mat.albedo_color = c

func _sample_grid_height(x: float, z: float, use_base: bool = false) -> float:
	var fx := clampf((x + TerrainMath.HALF_WORLD) / GRID_STEP, 0.0, float(GRID_SEGMENTS))
	var fz := clampf((z + TerrainMath.HALF_WORLD) / GRID_STEP, 0.0, float(GRID_SEGMENTS))
	var ix := mini(int(floor(fx)), GRID_SEGMENTS - 1)
	var iz := mini(int(floor(fz)), GRID_SEGMENTS - 1)
	var tx := fx - float(ix)
	var tz := fz - float(iz)

	var heights := base_heights if use_base else live_heights
	var h00 := heights[iz * GRID_N + ix]
	var h10 := heights[iz * GRID_N + ix + 1]
	var h01 := heights[(iz + 1) * GRID_N + ix]
	var h11 := heights[(iz + 1) * GRID_N + ix + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)

func _sample_fused_height(wx: float, wz: float, use_base: bool = false) -> float:
	var r_box := maxf(absf(wx), absf(wz))
	if r_box <= 730.0:
		return _sample_grid_height(wx, wz, use_base)

	var edge_h := _sample_grid_height(
		clampf(wx, -TerrainMath.HALF_WORLD, TerrainMath.HALF_WORLD),
		clampf(wz, -TerrainMath.HALF_WORLD, TerrainMath.HALF_WORLD),
		use_base
	)
	var ox_d := maxf(absf(wx) - 730.0, 0.0)
	var oz_d := maxf(absf(wz) - 730.0, 0.0)
	var t_blend := TerrainMath._smoothstep(0.0, 280.0, sqrt(ox_d * ox_d + oz_d * oz_d))
	var dem_h := 14.0
	if dem_loaded and tatry_dem_heights.size() == DEM_SIZE * DEM_SIZE:
		var fx := clampf(wx + DEM_HALF, 0.0, float(DEM_SIZE - 1))
		var fz := clampf(wz + DEM_HALF, 0.0, float(DEM_SIZE - 1))
		var x0 := mini(int(floor(fx)), DEM_SIZE - 2)
		var z0 := mini(int(floor(fz)), DEM_SIZE - 2)
		var tx := fx - float(x0)
		var tz := fz - float(z0)
		var h00 := tatry_dem_heights[z0 * DEM_SIZE + x0]
		var h10 := tatry_dem_heights[z0 * DEM_SIZE + x0 + 1]
		var h01 := tatry_dem_heights[(z0 + 1) * DEM_SIZE + x0]
		var h11 := tatry_dem_heights[(z0 + 1) * DEM_SIZE + x0 + 1]
		dem_h = lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)
	else:
		dem_h = TerrainMath.get_base_height(wx, wz)
	return lerpf(edge_h, dem_h, t_blend)

func _sync_terrain3d_rect(min_wx: int, max_wx: int, min_wz: int, max_wz: int, use_base: bool = false, rebuild_col: bool = true) -> void:
	if not using_terrain3d or terrain3d_data == null:
		return
	var x0 := clampi(min_wx, -1024, 1023)
	var x1 := clampi(max_wx, -1024, 1023)
	var z0 := clampi(min_wz, -1024, 1023)
	var z1 := clampi(max_wz, -1024, 1023)
	var touched_regions := {}
	for wz in range(z0, z1 + 1):
		var rz := -1 if wz < 0 else 0
		for wx in range(x0, x1 + 1):
			var rx := -1 if wx < 0 else 0
			touched_regions[Vector2i(rx, rz)] = true
			var h := _sample_fused_height(float(wx), float(wz), use_base)
			terrain3d_data.call("set_height", Vector3(float(wx), 0.0, float(wz)), h)
	terrain3d_data.call("update_maps", 0, true, false)
	if rebuild_col and terrain3d_collision != null:
		for reg_var in touched_regions.keys():
			var reg: Vector2i = reg_var
			terrain3d_collision.call("update", reg, true)

func _vertex_height(ix: int, iz: int) -> float:
	var n := _region_n
	return _region_heights[iz / n * (_dem_dim.x / n) + ix / n].decode_float((iz % n * n + ix % n) * 4)

func get_terrain_height(x: float, z: float) -> float:
	if is_real_tatry_map():
		var w := _dem_dim.x
		var fx := clampf((x + half_world.x) / vertex_spacing, 0.0, w - 1.0)
		var fz := clampf((z + half_world.y) / vertex_spacing, 0.0, _dem_dim.y - 1.0)
		var x0 := mini(int(fx), w - 2)
		var z0 := mini(int(fz), _dem_dim.y - 2)
		var tx := fx - x0
		var tz := fz - z0
		var n := _region_n
		var rx := x0 % n
		var rz := z0 % n
		var h00: float
		var h10: float
		var h01: float
		var h11: float
		if rx < n - 1 and rz < n - 1:
			var heights := _region_heights[z0 / n * (w / n) + x0 / n]
			var at := (rz * n + rx) * 4
			h00 = heights.decode_float(at)
			h10 = heights.decode_float(at + 4)
			h01 = heights.decode_float(at + n * 4)
			h11 = heights.decode_float(at + n * 4 + 4)
		else:
			h00 = _vertex_height(x0, z0)
			h10 = _vertex_height(x0 + 1, z0)
			h01 = _vertex_height(x0, z0 + 1)
			h11 = _vertex_height(x0 + 1, z0 + 1)
		# The same two triangles as the nearest level of Terrain3D: the diagonal runs from (0, 0) to (1, 1)
		if tx >= tz:
			return h00 + (h10 - h00) * tx + (h11 - h10) * tz
		return h00 + (h01 - h00) * tz + (h11 - h01) * tx
	if maxf(absf(x), absf(z)) <= 730.0:
		return _sample_grid_height(x, z, day0_peek)
	return _sample_fused_height(x, z, day0_peek)

func get_terrain_normal(x: float, z: float) -> Vector3:
	var eps := 2.0 if is_real_tatry_map() else 1.0
	var h_l := get_terrain_height(x - eps, z)
	var h_r := get_terrain_height(x + eps, z)
	var h_d := get_terrain_height(x, z - eps)
	var h_u := get_terrain_height(x, z + eps)
	return Vector3(h_l - h_r, 2.0 * eps, h_d - h_u).normalized()

func get_terrain_slope_deg(x: float, z: float) -> float:
	var n := get_terrain_normal(x, z)
	return rad_to_deg(acos(clampf(n.y, 0.0, 1.0)))

func get_water_surface_y(x: float, z: float) -> float:
	if is_real_tatry_map():
		var p2 := Vector2(x, z)
		for ti in _tarn_cells.get(Vector2i((p2 / TARN_CELL).floor()), []):
			var trn := real_tarns[ti]
			var c: Vector2 = trn["center"]
			if p2.distance_squared_to(c) <= pow(float(trn["radius"]) + 4.0, 2.0):
				if Geometry2D.is_point_in_polygon(p2, trn["polygon"] as PackedVector2Array):
					return float(trn["water_y"])
		return -9999.0
	if Vector2(x, z + 68.0).length() < 18.0:
		return TerrainMath.UPPER_TARN_Y
	if Vector2(x - 235.0, z + 225.0).length() < 48.0:
		return TerrainMath.AZURE_TARN_Y
	if Vector2(x + 195.0, z + 205.0).length() < 24.0:
		return TerrainMath.FROST_POND_Y
	if Vector2(x + 155.0, z - 275.0).length() < 20.0:
		return TerrainMath.HOTSPRING_Y
	return TerrainMath.WATER_Y

func get_water_depth(x: float, z: float) -> float:
	var h := get_terrain_height(x, z)
	if is_real_tatry_map():
		var wy := get_water_surface_y(x, z)
		if wy > -900.0 and h < wy:
			return wy - h
		return 0.0
	if z > -32.0 and h < TerrainMath.WATER_Y:
		return TerrainMath.WATER_Y - h
	if Vector2(x, z + 68.0).length() < 18.0 and h < TerrainMath.UPPER_TARN_Y:
		return TerrainMath.UPPER_TARN_Y - h
	if Vector2(x - 235.0, z + 225.0).length() < 48.0 and h < TerrainMath.AZURE_TARN_Y:
		return TerrainMath.AZURE_TARN_Y - h
	if Vector2(x + 195.0, z + 205.0).length() < 24.0 and h < TerrainMath.FROST_POND_Y:
		return TerrainMath.FROST_POND_Y - h
	if Vector2(x + 155.0, z - 275.0).length() < 20.0 and h < TerrainMath.HOTSPRING_Y:
		return TerrainMath.HOTSPRING_Y - h
	return 0.0

func is_water_at(x: float, z: float) -> bool:
	var h := get_terrain_height(x, z)
	if is_real_tatry_map():
		var wy := get_water_surface_y(x, z)
		return wy > -900.0 and h < wy + 0.15
	if h < TerrainMath.WATER_Y + 0.15 and z > -32.0:
		return true
	if Vector2(x, z + 68.0).length() < 18.0 and h < TerrainMath.UPPER_TARN_Y + 0.15:
		return true
	if Vector2(x - 235.0, z + 225.0).length() < 48.0 and h < TerrainMath.AZURE_TARN_Y + 0.15:
		return true
	if Vector2(x + 195.0, z + 205.0).length() < 24.0 and h < TerrainMath.FROST_POND_Y + 0.15:
		return true
	if Vector2(x + 155.0, z - 275.0).length() < 20.0 and h < TerrainMath.HOTSPRING_Y + 0.15:
		return true
	return false

func get_surface_info(x: float, z: float) -> Dictionary:
	var px := Vector2i(((Vector2(x, z) + half_world) / world_size * Vector2(_splat_dim)).floor()).clamp(Vector2i.ZERO, _splat_dim - Vector2i.ONE)
	var c := splat_image.get_pixelv(px)
	if is_real_tatry_map():
		c = Color(0.0, c.r, c.g, 0.0)
	return {
		"animal": c.r,
		"dirt": 0.0 if day0_peek else c.g,
		"asphalt": 0.0 if day0_peek else c.b,
		"concrete": 0.0 if day0_peek else c.a,
		"height": get_terrain_height(x, z),
		"slope_deg": get_terrain_slope_deg(x, z),
		"water_depth": get_water_depth(x, z)
	}

func begin_batch_edit() -> void:
	_batch_editing = true
	_batch_splat_dirty = false
	_batch_h_dirty = false
	_batch_dirty_px.clear()
	_batch_dirty_chunks.clear()

func end_batch_edit() -> void:
	_batch_editing = false
	if _batch_splat_dirty and not day0_peek:
		_upload_splat()
	if _batch_h_dirty:
		if using_terrain3d and terrain3d_data != null and not _batch_dirty_px.is_empty():
			var touched_regions := {}
			for k_var in _batch_dirty_px.keys():
				var k: Vector2i = k_var
				var h := _sample_fused_height(float(k.x), float(k.y), day0_peek)
				terrain3d_data.call("set_height", Vector3(float(k.x), 0.0, float(k.y)), h)
				var rx := -1 if k.x < 0 else 0
				var rz := -1 if k.y < 0 else 0
				touched_regions[Vector2i(rx, rz)] = true
			terrain3d_data.call("update_maps", 0, true, false)
			if terrain3d_collision != null:
				for reg_var in touched_regions.keys():
					var reg: Vector2i = reg_var
					terrain3d_collision.call("update", reg, true)
		elif not _batch_dirty_chunks.is_empty():
			for ck_var in _batch_dirty_chunks.keys():
				var ck: Vector2i = ck_var
				_rebuild_chunk(ck.x, ck.y)
	_batch_splat_dirty = false
	_batch_h_dirty = false
	_batch_dirty_px.clear()
	_batch_dirty_chunks.clear()

func _upload_splat() -> void:
	if splat_texture.get_size() == Vector2(splat_image.get_size()): # not without a display
		splat_texture.update(splat_image)

# Paints all trails of a real map at once: lines = [[PackedVector2Array points, bool asphalt], ...]
func paint_real_trails(lines: Array) -> void:
	var band_h := 128
	var bands := ceili(float(_splat_dim.y) / band_h)
	var per_px := world_size.x / _splat_dim.x
	var segs: Array = []
	for i in range(bands):
		segs.append(PackedFloat32Array())
	for line in lines:
		var pts: PackedVector2Array = line[0]
		var reach := (4.8 if line[1] else 3.6) / per_px
		for i in range(pts.size() - 1):
			var a := (pts[i] + half_world) / per_px - Vector2(0.5, 0.5)
			var b := (pts[i + 1] + half_world) / per_px - Vector2(0.5, 0.5)
			for k in range(clampi(int((minf(a.y, b.y) - reach) / band_h), 0, bands - 1), clampi(int((maxf(a.y, b.y) + reach) / band_h), 0, bands - 1) + 1):
				(segs[k] as PackedFloat32Array).append_array([a.x, a.y, b.x, b.y, reach, 1.0 if line[1] else 0.0])
	var parts: Array = []
	parts.resize(bands)
	var task := WorkerThreadPool.add_group_task(func(k: int) -> void:
		if not (segs[k] as PackedFloat32Array).is_empty():
			parts[k] = _paint_band(segs[k], k * band_h, mini(band_h, _splat_dim.y - k * band_h))
	, bands, -1, true, "Paint trails")
	WorkerThreadPool.wait_for_group_task_completion(task)
	# Band by band into the image that exists already, a second one would take 150 MB
	for k in range(bands):
		if parts[k] != null:
			var rows: int = (parts[k] as PackedByteArray).size() / (_splat_dim.x * 2)
			splat_image.blit_rect(Image.create_from_data(_splat_dim.x, rows, false, Image.FORMAT_RG8, parts[k]), Rect2i(0, 0, _splat_dim.x, rows), Vector2i(0, k * band_h))
			parts[k] = null
	if _batch_editing:
		_batch_splat_dirty = true
	else:
		_upload_splat()

func _paint_band(segs: PackedFloat32Array, y0: int, rows: int) -> PackedByteArray:
	var w := _splat_dim.x
	var out := PackedByteArray()
	out.resize(w * rows * 2)
	for s in range(0, segs.size(), 6):
		var a := Vector2(segs[s], segs[s + 1])
		var b := Vector2(segs[s + 2], segs[s + 3])
		var reach := segs[s + 4]
		var ch := int(segs[s + 5])
		for y in range(maxi(y0, ceili(minf(a.y, b.y) - reach)), mini(y0 + rows - 1, floori(maxf(a.y, b.y) + reach)) + 1):
			for x in range(maxi(0, ceili(minf(a.x, b.x) - reach)), mini(w - 1, floori(maxf(a.x, b.x) + reach)) + 1):
				var p := Vector2(x, y)
				var d := Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p)
				if d < reach:
					var at := ((y - y0) * w + x) * 2 + ch
					out[at] = maxi(out[at], int(255.0 * (1.0 - smoothstep(reach * 0.45, reach, d))))
	return out

# surface_type: 1=animal, 2=dirt, 3=asphalt, 4=concrete
func paint_surface(wx: float, wz: float, radius: float, surface_type: int, flatten_y: float = NAN, blend_strength: float = 1.0) -> void:
	var eff_rad := maxf(radius, 3.6 if surface_type == 2 else 4.8) if is_real_tatry_map() else radius
	var to_px := Vector2(_splat_dim) / world_size
	var lo := Vector2i(((Vector2(wx - eff_rad, wz - eff_rad) + half_world) * to_px).floor()).max(Vector2i.ZERO)
	var hi := Vector2i(((Vector2(wx + eff_rad, wz + eff_rad) + half_world) * to_px).ceil()).min(_splat_dim - Vector2i.ONE)
	var real := is_real_tatry_map()

	for pz in range(lo.y, hi.y + 1):
		var world_z := -half_world.y + (pz + 0.5) / to_px.y
		for px in range(lo.x, hi.x + 1):
			var world_x := -half_world.x + (px + 0.5) / to_px.x
			var d := Vector2(world_x - wx, world_z - wz).length()
			if d > eff_rad:
				continue
			var strength := 1.0 - TerrainMath._smoothstep(eff_rad * 0.45, eff_rad, d)
			var c := splat_image.get_pixel(px, pz)
			if real:
				if surface_type >= 3:
					c.g = maxf(c.g, strength)
				else:
					c.r = maxf(c.r, strength)
			elif surface_type == 1:
				c.r = maxf(c.r, strength)
			elif surface_type == 2:
				c.g = maxf(c.g, strength)
			elif surface_type == 3:
				c.b = maxf(c.b, strength)
			elif surface_type == 4:
				c.a = maxf(c.a, strength)
			splat_image.set_pixel(px, pz, c)

	if _batch_editing:
		_batch_splat_dirty = true
	elif not day0_peek:
		splat_texture.update(splat_image)

	if not is_nan(flatten_y) and not is_real_tatry_map():
		var b_str := clampf(blend_strength, 0.0, 1.0)
		var min_ix := maxi(0, int(floor((wx - radius + TerrainMath.HALF_WORLD) / GRID_STEP)))
		var max_ix := mini(GRID_SEGMENTS, int(ceil((wx + radius + TerrainMath.HALF_WORLD) / GRID_STEP)))
		var min_iz := maxi(0, int(floor((wz - radius + TerrainMath.HALF_WORLD) / GRID_STEP)))
		var max_iz := mini(GRID_SEGMENTS, int(ceil((wz + radius + TerrainMath.HALF_WORLD) / GRID_STEP)))
		for iz in range(min_iz, max_iz + 1):
			var vz := -TerrainMath.HALF_WORLD + float(iz) * GRID_STEP
			for ix in range(min_ix, max_ix + 1):
				var vx := -TerrainMath.HALF_WORLD + float(ix) * GRID_STEP
				var d := Vector2(vx - wx, vz - wz).length()
				if d > radius:
					continue
				var blend := (1.0 - TerrainMath._smoothstep(radius * 0.45, radius, d)) * b_str
				var idx := iz * GRID_N + ix
				live_heights[idx] = lerpf(live_heights[idx], flatten_y, blend)

		_has_player_height_edits = true
		_has_live_height_changes = true
		if _batch_editing:
			_batch_h_dirty = true
			if using_terrain3d:
				var x0 := clampi(int(floor(wx - radius)) - 1, -1024, 1023)
				var x1 := clampi(int(ceil(wx + radius)) + 1, -1024, 1023)
				var z0 := clampi(int(floor(wz - radius)) - 1, -1024, 1023)
				var z1 := clampi(int(ceil(wz + radius)) + 1, -1024, 1023)
				for wz_i in range(z0, z1 + 1):
					for wx_i in range(x0, x1 + 1):
						_batch_dirty_px[Vector2i(wx_i, wz_i)] = true
			else:
				var c_x0 := clampi(min_ix / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
				var c_x1 := clampi(max_ix / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
				var c_z0 := clampi(min_iz / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
				var c_z1 := clampi(max_iz / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
				for cz in range(c_z0, c_z1 + 1):
					for cx in range(c_x0, c_x1 + 1):
						_batch_dirty_chunks[Vector2i(cx, cz)] = true
		elif using_terrain3d:
			_sync_terrain3d_rect(int(floor(wx - radius)) - 1, int(ceil(wx + radius)) + 1, int(floor(wz - radius)) - 1, int(ceil(wz + radius)) + 1, day0_peek, true)
		else:
			var c_x0 := clampi(min_ix / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
			var c_x1 := clampi(max_ix / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
			var c_z0 := clampi(min_iz / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
			var c_z1 := clampi(max_iz / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
			for cz in range(c_z0, c_z1 + 1):
				for cx in range(c_x0, c_x1 + 1):
					_rebuild_chunk(cx, cz)
					if min_ix % CHUNK_QUADS == 0 and cx > 0:
						_rebuild_chunk(cx - 1, cz)
					if min_iz % CHUNK_QUADS == 0 and cz > 0:
						_rebuild_chunk(cx, cz - 1)
		_edit_min_x = mini(_edit_min_x, int(floor(wx - radius)) - 2)
		_edit_max_x = maxi(_edit_max_x, int(ceil(wx + radius)) + 2)
		_edit_min_z = mini(_edit_min_z, int(floor(wz - radius)) - 2)
		_edit_max_z = maxi(_edit_max_z, int(ceil(wz + radius)) + 2)

func carve_animal_trail(pts: Array, tread_half_w: float = 1.05, depth: float = 0.24, is_alpine_ledge: bool = false) -> void:
	if pts.size() < 2:
		return
	_has_live_height_changes = true
	var samples: Array[Vector3] = []
	for i in range(pts.size() - 1):
		var a: Vector3 = pts[i]
		var b: Vector3 = pts[i + 1]
		var seg_d := Vector2(b.x - a.x, b.z - a.z).length()
		var sub := maxi(1, int(ceil(seg_d / 0.9)))
		for s in range(sub):
			var t := float(s) / float(sub)
			samples.append(a.lerp(b, t))
	samples.append(pts[pts.size() - 1])

	var outer_r := tread_half_w * 2.3
	var vert_recs := {} # grid_idx -> {"d": float, "cy": float}
	for sp in samples:
		var sx: float = sp.x
		var sy: float = sp.y
		var sz: float = sp.z
		var min_ix := maxi(0, int(floor((sx - outer_r + TerrainMath.HALF_WORLD) / GRID_STEP)))
		var max_ix := mini(GRID_SEGMENTS, int(ceil((sx + outer_r + TerrainMath.HALF_WORLD) / GRID_STEP)))
		var min_iz := maxi(0, int(floor((sz - outer_r + TerrainMath.HALF_WORLD) / GRID_STEP)))
		var max_iz := mini(GRID_SEGMENTS, int(ceil((sz + outer_r + TerrainMath.HALF_WORLD) / GRID_STEP)))
		for iz in range(min_iz, max_iz + 1):
			var vz := -TerrainMath.HALF_WORLD + float(iz) * GRID_STEP
			for ix in range(min_ix, max_ix + 1):
				var vx := -TerrainMath.HALF_WORLD + float(ix) * GRID_STEP
				var d := Vector2(vx - sx, vz - sz).length()
				if d > outer_r:
					continue
				var idx := iz * GRID_N + ix
				if not vert_recs.has(idx) or d < float(vert_recs[idx]["d"]):
					vert_recs[idx] = {"d": d, "cy": sy, "vx": vx, "vz": vz, "ix": ix, "iz": iz}

	var dirty_chunks := {}
	for idx_var in vert_recs.keys():
		var idx: int = int(idx_var)
		var rec: Dictionary = vert_recs[idx]
		var d: float = float(rec["d"])
		var cy: float = float(rec["cy"])
		var vx: float = float(rec["vx"])
		var vz: float = float(rec["vz"])
		var h: float = base_heights[idx]
		# Gentle sidehill benching
		var bench := (1.0 - TerrainMath._smoothstep(tread_half_w * 0.4, tread_half_w * 1.55, d)) * (0.62 if is_alpine_ledge else 0.44)
		h = lerpf(h, cy, bench)
		# Worn footpath rut
		if d < tread_half_w:
			var rut := depth * (1.0 - TerrainMath._smoothstep(0.0, tread_half_w, d)) * (0.85 + 0.3 * TerrainMath.value_noise(vx * 0.4, vz * 0.4))
			h -= rut
		# Subtle displaced soil shoulder
		elif not is_alpine_ledge and d >= tread_half_w * 1.05 and d <= tread_half_w * 2.15:
			var shoulder_t := clampf((d - tread_half_w * 1.05) / (tread_half_w * 1.10), 0.0, 1.0)
			h += depth * 0.20 * sin(shoulder_t * PI)

		base_heights[idx] = h
		live_heights[idx] = h

		var ix: int = int(rec["ix"])
		var iz: int = int(rec["iz"])
		var cx := clampi(ix / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
		var cz := clampi(iz / CHUNK_QUADS, 0, CHUNKS_PER_AXIS - 1)
		dirty_chunks[Vector2i(cx, cz)] = true
		# Also mark adjacent chunk boundary if vertex lies on a chunk edge
		if ix % CHUNK_QUADS == 0 and cx > 0:
			dirty_chunks[Vector2i(cx - 1, cz)] = true
		if iz % CHUNK_QUADS == 0 and cz > 0:
			dirty_chunks[Vector2i(cx, cz - 1)] = true

	# Paint narrow broken animal wear in splat R channel
	var paint_r := tread_half_w * 1.15
	var peak_str := 0.42 if is_alpine_ledge else 0.82
	var pix_recs := {}
	for sp in samples:
		var sx: float = sp.x
		var sz: float = sp.z
		var min_px := maxi(0, int(floor((sx - paint_r + TerrainMath.HALF_WORLD) / TerrainMath.WORLD_SIZE * SPLAT_SIZE)))
		var max_px := mini(SPLAT_SIZE - 1, int(ceil((sx + paint_r + TerrainMath.HALF_WORLD) / TerrainMath.WORLD_SIZE * SPLAT_SIZE)))
		var min_pz := maxi(0, int(floor((sz - paint_r + TerrainMath.HALF_WORLD) / TerrainMath.WORLD_SIZE * SPLAT_SIZE)))
		var max_pz := mini(SPLAT_SIZE - 1, int(ceil((sz + paint_r + TerrainMath.HALF_WORLD) / TerrainMath.WORLD_SIZE * SPLAT_SIZE)))
		for pz in range(min_pz, max_pz + 1):
			var world_z := -TerrainMath.HALF_WORLD + (float(pz) + 0.5) / SPLAT_SIZE * TerrainMath.WORLD_SIZE
			for px in range(min_px, max_px + 1):
				var world_x := -TerrainMath.HALF_WORLD + (float(px) + 0.5) / SPLAT_SIZE * TerrainMath.WORLD_SIZE
				var d := Vector2(world_x - sx, world_z - sz).length()
				if d > paint_r:
					continue
				var pk := Vector2i(px, pz)
				var s_val := (1.0 - TerrainMath._smoothstep(paint_r * 0.28, paint_r, d)) * peak_str
				if not pix_recs.has(pk) or s_val > float(pix_recs[pk]):
					pix_recs[pk] = s_val

	for pk_var in pix_recs.keys():
		var pk: Vector2i = pk_var
		var c := splat_image.get_pixel(pk.x, pk.y)
		c.r = maxf(c.r, float(pix_recs[pk]))
		splat_image.set_pixel(pk.x, pk.y, c)
	splat_texture.update(splat_image)

	if using_terrain3d:
		var touched_px := {}
		for rec_var in vert_recs.values():
			var rec: Dictionary = rec_var
			var base_wx := int(round(float(rec["vx"])))
			var base_wz := int(round(float(rec["vz"])))
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					var k := Vector2i(clampi(base_wx + dx, -1024, 1023), clampi(base_wz + dz, -1024, 1023))
					touched_px[k] = true
		for k_var in touched_px.keys():
			var k: Vector2i = k_var
			var fh := _sample_fused_height(float(k.x), float(k.y), day0_peek)
			terrain3d_data.call("set_height", Vector3(float(k.x), 0.0, float(k.y)), fh)
		terrain3d_data.call("update_maps", 0, true, false)
	else:
		for ck_var in dirty_chunks.keys():
			var ck: Vector2i = ck_var
			_rebuild_chunk(ck.x, ck.y)

func clear_player_surfaces() -> void:
	for pz in range(SPLAT_SIZE):
		for px in range(SPLAT_SIZE):
			var c := splat_image.get_pixel(px, pz)
			c.g = 0.0
			c.b = 0.0
			c.a = 0.0
			splat_image.set_pixel(px, pz, c)
	splat_texture.update(splat_image)

	for i in range(base_heights.size()):
		live_heights[i] = base_heights[i]
	var had_edits := _has_player_height_edits
	_has_player_height_edits = false
	if using_terrain3d and had_edits:
		var rx0 := _edit_min_x if _edit_min_x <= _edit_max_x else -int(TerrainMath.HALF_WORLD)
		var rx1 := _edit_max_x if _edit_min_x <= _edit_max_x else int(TerrainMath.HALF_WORLD)
		var rz0 := _edit_min_z if _edit_min_z <= _edit_max_z else -int(TerrainMath.HALF_WORLD)
		var rz1 := _edit_max_z if _edit_min_z <= _edit_max_z else int(TerrainMath.HALF_WORLD)
		_sync_terrain3d_rect(rx0, rx1, rz0, rz1, false, true)
	elif not using_terrain3d:
		for cz in range(CHUNKS_PER_AXIS):
			for cx in range(CHUNKS_PER_AXIS):
				_rebuild_chunk(cx, cz)
	_edit_min_x = 999999
	_edit_max_x = -999999
	_edit_min_z = 999999
	_edit_max_z = -999999

func set_day0_peek(enabled: bool) -> void:
	day0_peek = enabled
	if enabled:
		var day0_img := Image.create(SPLAT_SIZE, SPLAT_SIZE, false, Image.FORMAT_RGBA8)
		for pz in range(SPLAT_SIZE):
			for px in range(SPLAT_SIZE):
				var c := splat_image.get_pixel(px, pz)
				day0_img.set_pixel(px, pz, Color(c.r, 0.0, 0.0, 0.0))
		splat_texture.update(day0_img)
	else:
		splat_texture.update(splat_image)
	if using_terrain3d:
		if _has_player_height_edits:
			var rx0 := _edit_min_x if _edit_min_x <= _edit_max_x else -int(TerrainMath.HALF_WORLD)
			var rx1 := _edit_max_x if _edit_min_x <= _edit_max_x else int(TerrainMath.HALF_WORLD)
			var rz0 := _edit_min_z if _edit_min_z <= _edit_max_z else -int(TerrainMath.HALF_WORLD)
			var rz1 := _edit_max_z if _edit_min_z <= _edit_max_z else int(TerrainMath.HALF_WORLD)
			_sync_terrain3d_rect(rx0, rx1, rz0, rz1, enabled, true)
	else:
		for cz in range(CHUNKS_PER_AXIS):
			for cx in range(CHUNKS_PER_AXIS):
				_rebuild_chunk(cx, cz)

func set_slope_overlay(enabled: bool) -> void:
	slope_overlay = enabled
	_set_terrain_param("slope_overlay", enabled)
